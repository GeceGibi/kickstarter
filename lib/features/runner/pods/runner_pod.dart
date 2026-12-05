part of 'pods.dart';

/// Provider for the Kickstarter dashboard state and service lifecycle controller.
final runnerPod = NotifierProvider<RunnerPod, RunnerState>(RunnerPod.new);

/// Manages local host workers, optional containerized sandbox workers, and isolated Docker runners.
final class RunnerPod extends Notifier<RunnerState> {
  static const int _maxLogLines = 800;
  static const Duration _logFlushInterval = Duration(milliseconds: 150);

  final Map<String, Process> _hostProcesses = {};
  final Map<String, Timer> _restartTimers = {};
  final Map<String, List<String>> _pendingLogs = {};
  Timer? _logFlushTimer;
  Process? _dockerLogProcess;
  String? _dockerLogTargetId;
  Timer? _dockerSyncTimer;
  bool _syncingDocker = false;

  late final PathsRepo _pathsRepo;
  late final ProcessService _processService;
  late final DockerService _dockerService;
  late final LaunchAgentService _agentService;

  @override
  RunnerState build() {
    final baseDir = PathsRepo.resolveBaseDir();
    _pathsRepo = PathsRepo(baseDir: baseDir);
    _processService = const ProcessService();
    _dockerService = const DockerService();
    _agentService = LaunchAgentService(baseDir: baseDir);

    _dockerSyncTimer?.cancel();
    _dockerSyncTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      unawaited(syncDockerStatus());
    });

    ref.onDispose(() {
      _logFlushTimer?.cancel();
      _dockerSyncTimer?.cancel();
      for (final timer in _restartTimers.values) {
        timer.cancel();
      }
      for (final proc in _hostProcesses.values) {
        unawaited(_processService.killProcessTree(proc, gracefulRootFirst: true));
      }
      _stopDockerLogStream();
    });

    Future.microtask(reloadAll);

    return RunnerState(
      baseDir: baseDir,
      now: .now(),
      launchAgentInstalled: _agentService.isInstalled,
    );
  }

  /// Sets the active filter tab (`all`, `workers`, `runners`).
  void setFilter(ServiceFilter filter) {
    state = state.copyWith(filter: filter);
  }

  /// Reloads workers from `worker/paths.json` and runners from `runners/*`, then syncs Docker.
  Future<void> reloadAll() async {
    final configured = await _pathsRepo.readAll();
    final configuredById = {for (final item in configured) item.id: item};
    final current = Map<String, ServiceItem>.of(state.services);

    final removed = current.keys
        .where((id) => !configuredById.containsKey(id))
        .toList();
    for (final id in removed) {
      final item = current[id];
      if (item != null && item.runsOnHost) {
        await _stopHostProcessInternal(id, gracefulRootFirst: item.isHostRunner);
      }
      if (_dockerLogTargetId == id) {
        _stopDockerLogStream();
      }
      current.remove(id);
    }

    final addedHostServices = <String>[];
    for (final item in configured) {
      if (current[item.id] case final existing?) {
        current[item.id] = existing.copyWith(
          path: item.path,
          displayName: item.displayName,
          args: item.args,
          env: item.env,
          restartDelaySeconds: item.restartDelaySeconds,
          containerConfig: item.containerConfig,
          sandboxDir: item.sandboxDir,
          clearSandboxDir: item.sandboxDir == null,
          runnerConfig: item.runnerConfig,
        );
      } else {
        current[item.id] = item;
        if (item.runsOnHost) {
          addedHostServices.add(item.id);
        }
      }
    }

    final clearSelected =
        state.selectedLogId != null &&
        !current.containsKey(state.selectedLogId);
    state = state.copyWith(
      services: current,
      clearSelectedLog: clearSelected,
    );

    for (final id in addedHostServices) {
      unawaited(startService(id));
    }

    await syncDockerStatus();
  }

  /// Polls Docker daemon availability, container states, and live CPU/RAM metrics.
  Future<void> syncDockerStatus() async {
    if (_syncingDocker) return;
    _syncingDocker = true;
    try {
      final (available, version) = await _dockerService.checkDocker();
      if (!available) {
        final next = Map<String, ServiceItem>.of(state.services);
        for (final entry in next.entries) {
          if (entry.value.runsInDocker && !entry.value.busy) {
            next[entry.key] = entry.value.copyWith(
              status: .stopped,
              clearStartedAt: true,
              clearStats: true,
            );
          }
        }
        state = state.copyWith(
          dockerAvailable: false,
          clearDockerVersion: true,
          services: next,
        );
        return;
      }

      final dockerItems = state.services.values
          .where((s) => s.runsInDocker && s.dockerContainerName != null)
          .toList(growable: false);

      final statsFuture = dockerItems.isEmpty
          ? Future.value(const <String, DockerContainerStats>{})
          : _dockerService.fetchAllStats();

      final statusFutures = <String, Future<DockerContainerStatus>>{
        for (final item in dockerItems)
          item.id: _dockerService.inspectContainer(item.dockerContainerName!),
      };

      final statsMap = await statsFuture;
      final next = Map<String, ServiceItem>.of(state.services);

      for (final item in dockerItems) {
        final existing = next[item.id];
        if (existing == null || existing.busy) continue;
        final inspect = await statusFutures[item.id]!;
        final containerName = item.dockerContainerName!;
        final stats = statsMap[containerName];

        next[item.id] = existing.copyWith(
          status: inspect.status,
          startedAt: inspect.startedAt,
          clearStartedAt: inspect.startedAt == null,
          cpuPercent: stats?.cpuPercent,
          memoryUsage: stats?.memoryUsage,
          clearStats: stats == null,
        );
      }

      state = state.copyWith(
        dockerAvailable: true,
        dockerVersion: version,
        services: next,
      );
    } finally {
      _syncingDocker = false;
    }
  }

  /// Opens native macOS file picker, adds selected local worker scripts, and starts them.
  Future<void> pickAndAddWorkers() async {
    await _pathsRepo.ensureStructure();
    final picked = await _processService.pickFiles(
      defaultDir: _pathsRepo.workersDir,
    );
    if (picked.isEmpty) return;

    final current = Map<String, ServiceItem>.of(state.services);
    final added = <String>[];
    for (final path in picked) {
      if (current.containsKey(path)) continue;
      current[path] = ServiceItem(id: path, kind: .worker, path: path);
      added.add(path);
    }
    if (added.isEmpty) return;

    state = state.copyWith(services: current);
    await _pathsRepo.writeWorkers(current.values);

    for (final id in added) {
      unawaited(startService(id));
    }
  }

  /// Creates a GitHub Actions runner config (containerized or host) on disk and starts it.
  Future<String?> addRunner(RunnerConfig rawConfig) async {
    final sanitized = RunnerConfig.sanitizeName(rawConfig.name);
    if (sanitized.isEmpty) return 'Geçersiz runner adı.';
    final id = 'runner:$sanitized';
    if (state.services.containsKey(id)) {
      return '"$sanitized" adında bir runner zaten var.';
    }

    final config = rawConfig.copyWith(name: sanitized);
    final item = await _pathsRepo.writeRunner(config);

    final next = Map<String, ServiceItem>.of(state.services)..[item.id] = item;
    state = state.copyWith(services: next);
    unawaited(startService(item.id));
    return null;
  }

  /// Updates an existing runner configuration, handling container ↔ host mode switches cleanly.
  Future<String?> updateRunner(
    String id,
    RunnerConfig rawConfig,
  ) async {
    final existing = state.services[id];
    if (existing == null || !existing.isRunner) return 'Runner bulunamadı.';

    final wasContainerized = existing.isContainerizedRunner;
    final nowContainerized = rawConfig.containerized;
    final wasActive =
        existing.status == .running || existing.status == .restarting;

    if (wasContainerized && !nowContainerized) {
      if (_dockerLogTargetId == id) {
        _stopDockerLogStream();
      }
      if (existing.path.isNotEmpty &&
          File('${existing.path}/docker-compose.yml').existsSync()) {
        await _dockerService.composeDown(existing.path, removeVolumes: true);
      }
    } else if (!wasContainerized && nowContainerized) {
      await _stopHostProcessInternal(id, gracefulRootFirst: true);
    }

    final config = rawConfig.copyWith(name: existing.runnerConfig!.name);
    final updated = await _pathsRepo.writeRunner(config);

    _updateItem(
      id,
      (item) => _appendLog(
        item.copyWith(
          runnerConfig: updated.runnerConfig,
          clearStats: !nowContainerized,
        ),
        'Runner konfigürasyonu güncellendi.',
      ),
    );

    if (wasActive || wasContainerized != nowContainerized) {
      unawaited(startService(id));
    }
    return null;
  }

  /// Updates CLI args, env vars, restart delay, and optional sandbox container settings for a worker.
  Future<void> updateWorkerSettings(
    String id, {
    String? displayName,
    required List<String> args,
    required Map<String, String> env,
    required int restartDelaySeconds,
    required WorkerContainerConfig containerConfig,
  }) async {
    final existing = state.services[id];
    if (existing == null || !existing.isWorker) return;

    final cleanedArgs = args
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList(growable: false);

    final wasContainerized = existing.isContainerizedWorker;
    final nowContainerized = containerConfig.enabled;
    final wasActive =
        existing.status == .running || existing.status == .restarting;

    // Cleanly stop previous execution mode before switching modes.
    if (!wasContainerized && nowContainerized) {
      await _stopHostProcessInternal(id);
    } else if (wasContainerized && !nowContainerized) {
      if (_dockerLogTargetId == id) {
        _stopDockerLogStream();
      }
      final prevDir = existing.dockerComposeDir;
      if (prevDir.isNotEmpty && Directory(prevDir).existsSync()) {
        await _dockerService.composeDown(prevDir, removeVolumes: false);
      }
    }

    var updated = existing.copyWith(
      displayName: displayName?.trim(),
      clearDisplayName: displayName == null || displayName.trim().isEmpty,
      args: cleanedArgs,
      env: env,
      restartDelaySeconds: restartDelaySeconds.clamp(0, 3600),
      containerConfig: containerConfig,
    );

    if (nowContainerized) {
      final dir = await _pathsRepo.writeWorkerSandbox(updated);
      updated = updated.copyWith(sandboxDir: dir);
    } else {
      updated = updated.copyWith(clearSandboxDir: true, clearStats: true);
    }

    final next = Map<String, ServiceItem>.of(state.services);
    next[id] = updated;
    state = state.copyWith(services: next);
    await _pathsRepo.writeWorkers(next.values);

    if (wasActive || (!wasContainerized && nowContainerized)) {
      unawaited(startService(id));
    }
  }

  /// Starts a local host service (worker or host runner) or brings up a Docker Compose stack.
  Future<void> startService(String id) async {
    final item = state.services[id];
    if (item == null) return;
    if (item.runsInDocker) {
      if (item.isContainerizedWorker) {
        final dir = await _pathsRepo.writeWorkerSandbox(item);
        _updateItem(id, (cur) => cur.copyWith(sandboxDir: dir));
      }
      await _startDockerService(id, forceRecreate: true);
    } else if (item.isHostRunner) {
      await _startHostRunner(id);
    } else {
      await _startWorker(id);
    }
  }

  /// Stops a local host service or stops a Docker Compose stack.
  Future<void> stopService(String id) async {
    final item = state.services[id];
    if (item == null) return;
    if (item.runsInDocker) {
      await _stopDockerService(id);
    } else {
      await _stopHostProcessInternal(id, gracefulRootFirst: item.isHostRunner);
      _updateItem(id, (cur) {
        return _appendLog(
          cur.copyWith(status: .stopped, clearStartedAt: true),
          'Stopped by user.',
        );
      });
    }
  }

  /// Restarts a local host service or Docker Compose stack.
  Future<void> restartService(String id) async {
    final item = state.services[id];
    if (item == null) return;
    if (item.runsInDocker) {
      await _restartDockerService(id);
    } else if (item.isHostRunner) {
      await _startHostRunner(id);
    } else {
      await _startWorker(id);
    }
  }

  /// Pulls latest images and recreates a Docker runner or containerized worker stack.
  Future<void> pullAndUpdateDockerService(String id) async {
    final item = state.services[id];
    if (item == null || !item.runsInDocker) return;

    if (item.isContainerizedWorker) {
      final dir = await _pathsRepo.writeWorkerSandbox(item);
      _updateItem(id, (cur) => cur.copyWith(sandboxDir: dir));
    } else if (item.runnerConfig case final cfg?) {
      await _pathsRepo.writeRunner(cfg);
    }

    final composeDir = state.services[id]?.dockerComposeDir ?? '';
    if (composeDir.isEmpty) return;

    _updateItem(id, (cur) {
      return _appendLog(
        cur.copyWith(busy: true, status: .starting),
        'docker compose pull && up -d --build başlatılıyor...',
      );
    });

    final pullCode = await _dockerService.runComposeStreaming(
      workingDir: composeDir,
      args: const ['pull', '--ignore-buildable'],
      onLog: (line) => _queueLog(id, line),
    );
    var exitCode = pullCode;
    if (pullCode == 0) {
      exitCode = await _dockerService.runComposeStreaming(
        workingDir: composeDir,
        args: const ['up', '-d', '--build', '--force-recreate', '--remove-orphans'],
        onLog: (line) => _queueLog(id, line),
      );
    }
    _flushPendingLogs();

    _updateItem(
      id,
      (cur) => cur.copyWith(
        busy: false,
        status: exitCode == 0 ? .running : .error,
      ),
    );
    await syncDockerStatus();
    if (state.selectedLogId == id) {
      _attachDockerLogStream(id);
    }
  }

  /// Stops and permanently removes a worker from `paths.json` or tears down a Docker runner.
  Future<void> removeService(String id) async {
    final item = state.services[id];
    if (item == null) return;

    if (item.isWorker) {
      if (item.isContainerizedWorker) {
        if (_dockerLogTargetId == id) {
          _stopDockerLogStream();
        }
        final composeDir = item.dockerComposeDir;
        if (composeDir.isNotEmpty && Directory(composeDir).existsSync()) {
          await _dockerService.composeDown(composeDir, removeVolumes: true);
        }
        await _pathsRepo.deleteWorkerSandboxDir(item.workerSandboxSlug);
      } else {
        await _stopHostProcessInternal(id);
      }
      final next = Map<String, ServiceItem>.of(state.services)..remove(id);
      state = state.copyWith(
        services: next,
        clearSelectedLog: state.selectedLogId == id,
      );
      await _pathsRepo.writeWorkers(next.values);
      return;
    }

    _updateItem(id, (cur) {
      return _appendLog(
        cur.copyWith(busy: true),
        item.isHostRunner
            ? 'Host runner durdurulup siliniyor...'
            : 'docker compose down -v ile siliniyor...',
      );
    });

    if (item.isHostRunner) {
      await _stopHostProcessInternal(id, gracefulRootFirst: true);
    } else {
      if (_dockerLogTargetId == id) {
        _stopDockerLogStream();
      }
      await _dockerService.composeDown(
        item.dockerComposeDir,
        removeVolumes: true,
      );
    }
    if (item.runnerConfig case final cfg?) {
      await _pathsRepo.deleteRunnerDir(cfg.name);
    }

    final next = Map<String, ServiceItem>.of(state.services)..remove(id);
    state = state.copyWith(
      services: next,
      clearSelectedLog: state.selectedLogId == id,
    );
  }

  /// Selects [id] in the log panel and attaches live Docker log streaming when needed.
  void selectLog(String? id) {
    if (id == null) {
      _stopDockerLogStream();
      state = state.copyWith(clearSelectedLog: true);
      return;
    }

    state = state.copyWith(selectedLogId: id);
    final item = state.services[id];
    if (item != null && item.runsInDocker) {
      _attachDockerLogStream(id);
    } else {
      _stopDockerLogStream();
    }
  }

  /// Clears stored log lines for [id].
  void clearLogs(String id) {
    _pendingLogs.remove(id);
    _updateItem(id, (item) => item.copyWith(logs: const []));
  }

  /// Opens `~/.kickstarter` in Finder.
  Future<void> openBaseFolder() async {
    await _pathsRepo.ensureStructure();
    await _processService.openFolder(state.baseDir);
  }

  /// Installs or uninstalls the macOS login LaunchAgent.
  Future<String> toggleLaunchAgent() async {
    state = state.copyWith(busyAgent: true);
    try {
      final msg = state.launchAgentInstalled
          ? await _agentService.uninstall()
          : await _agentService.install();
      state = state.copyWith(
        launchAgentInstalled: _agentService.isInstalled,
        busyAgent: false,
      );
      return msg;
    } on Object catch (e) {
      state = state.copyWith(busyAgent: false);
      return 'LaunchAgent error: $e';
    }
  }

  Future<void> _startHostRunner(String id) async {
    final existing = state.services[id];
    if (existing == null || !existing.isHostRunner) return;

    _restartTimers.remove(id)?.cancel();
    if (_hostProcesses.remove(id) case final prevProc?) {
      await _processService.killProcessTree(prevProc, gracefulRootFirst: true);
    }

    await _pathsRepo.ensureSandboxAssets();
    _updateItem(id, (item) {
      return _appendLog(
        item.copyWith(status: .running, startedAt: .now(), clearStats: true),
        'Starting native macOS host runner: ${existing.name}',
      );
    });

    try {
      final proc = await _processService.startScript(
        path: _pathsRepo.hostRunnerScriptPath,
        args: [existing.path],
        env: {'KS_RUNNER_BIN_DIR': _pathsRepo.runnerBinDir},
        onLog: (line) => _queueLog(id, line),
      );
      if (proc == null) return;
      _hostProcesses[id] = proc;

      final code = await proc.exitCode;
      if (_hostProcesses[id] != proc) return;
      _hostProcesses.remove(id);

      final currentItem = state.services[id];
      if (currentItem == null || currentItem.status == .stopped) return;

      _updateItem(id, (item) {
        return _appendLog(
          item.copyWith(
            status: .restarting,
            clearStartedAt: true,
            lastExitCode: code,
          ),
          'Host runner exited with code $code. Restarting in 5s...',
        );
      });

      _restartTimers[id] = Timer(const Duration(seconds: 5), () {
        if (state.services[id]?.status == .restarting) {
          _updateItem(
            id,
            (item) => item.copyWith(restartCount: item.restartCount + 1),
          );
          unawaited(_startHostRunner(id));
        }
      });
    } on Object catch (e) {
      _hostProcesses.remove(id);
      _updateItem(id, (item) {
        return _appendLog(
          item.copyWith(status: .error, clearStartedAt: true),
          'Host runner start failed: $e',
        );
      });
    }
  }

  Future<void> _startWorker(String id) async {
    final existing = state.services[id];
    if (existing == null) return;

    _restartTimers.remove(id)?.cancel();
    if (_hostProcesses.remove(id) case final prevProc?) {
      await _processService.killProcessTree(prevProc);
    }

    if (!File(existing.path).existsSync()) {
      _updateItem(id, (item) {
        return _appendLog(
          item.copyWith(status: .missing, clearStartedAt: true),
          'File not found: ${existing.path}',
        );
      });
      return;
    }

    final argsSuffix = existing.args.isEmpty
        ? ''
        : ' ${existing.args.join(' ')}';
    _updateItem(id, (item) {
      return _appendLog(
        item.copyWith(status: .running, startedAt: .now()),
        'Starting: ${existing.path}$argsSuffix',
      );
    });

    try {
      final proc = await _processService.startScript(
        path: existing.path,
        args: existing.args,
        env: existing.env,
        onLog: (line) => _queueLog(id, line),
      );
      if (proc == null) return;
      _hostProcesses[id] = proc;

      final code = await proc.exitCode;
      if (_hostProcesses[id] != proc) return;
      _hostProcesses.remove(id);

      final currentItem = state.services[id];
      if (currentItem == null || currentItem.status == .stopped) return;

      final delay = currentItem.restartDelaySeconds;
      if (delay <= 0) {
        _updateItem(id, (item) {
          return _appendLog(
            item.copyWith(
              status: .stopped,
              clearStartedAt: true,
              lastExitCode: code,
            ),
            'Exited with code $code. Auto-restart disabled.',
          );
        });
        return;
      }

      _updateItem(id, (item) {
        return _appendLog(
          item.copyWith(
            status: .restarting,
            clearStartedAt: true,
            lastExitCode: code,
          ),
          'Exited with code $code. Restarting in ${delay}s...',
        );
      });

      _restartTimers[id] = Timer(Duration(seconds: delay), () {
        if (state.services[id]?.status == .restarting) {
          _updateItem(
            id,
            (item) => item.copyWith(restartCount: item.restartCount + 1),
          );
          unawaited(_startWorker(id));
        }
      });
    } on Object catch (e) {
      _hostProcesses.remove(id);
      _updateItem(id, (item) {
        return _appendLog(
          item.copyWith(status: .error, clearStartedAt: true),
          'Start failed: $e',
        );
      });
    }
  }

  Future<void> _stopHostProcessInternal(
    String id, {
    bool gracefulRootFirst = false,
  }) async {
    _restartTimers.remove(id)?.cancel();
    if (_hostProcesses.remove(id) case final proc?) {
      await _processService.killProcessTree(
        proc,
        gracefulRootFirst: gracefulRootFirst,
      );
    }
  }

  Future<void> _startDockerService(
    String id, {
    bool forceRecreate = false,
  }) async {
    final item = state.services[id];
    if (item == null) return;
    final composeDir = item.dockerComposeDir;
    if (composeDir.isEmpty) return;

    _updateItem(id, (cur) {
      return _appendLog(
        cur.copyWith(busy: true, status: .starting),
        forceRecreate
            ? 'docker compose up -d --build --force-recreate başlatılıyor...'
            : 'docker compose up -d --build başlatılıyor...',
      );
    });

    final exitCode = await _dockerService.runComposeStreaming(
      workingDir: composeDir,
      args: [
        'up',
        '-d',
        '--build',
        if (forceRecreate) '--force-recreate',
        '--remove-orphans',
      ],
      onLog: (line) => _queueLog(id, line),
    );
    _flushPendingLogs();

    _updateItem(
      id,
      (cur) => cur.copyWith(
        busy: false,
        status: exitCode == 0 ? .running : .error,
      ),
    );
    await syncDockerStatus();
    if (state.selectedLogId == id) {
      _attachDockerLogStream(id);
    }
  }

  Future<void> _stopDockerService(String id) async {
    final item = state.services[id];
    if (item == null) return;
    final composeDir = item.dockerComposeDir;
    if (composeDir.isEmpty) return;

    if (_dockerLogTargetId == id) {
      _stopDockerLogStream();
    }

    _updateItem(id, (cur) {
      return _appendLog(
        cur.copyWith(busy: true),
        'docker compose stop çalıştırılıyor...',
      );
    });

    final res = await _dockerService.composeStop(composeDir);
    _logProcessOutput(id, res);

    _updateItem(
      id,
      (cur) => cur.copyWith(
        busy: false,
        status: .stopped,
        clearStartedAt: true,
        clearStats: true,
      ),
    );
    await syncDockerStatus();
  }

  Future<void> _restartDockerService(String id) async {
    final item = state.services[id];
    if (item == null) return;
    final composeDir = item.dockerComposeDir;
    if (composeDir.isEmpty) return;

    _updateItem(id, (cur) {
      return _appendLog(
        cur.copyWith(busy: true, status: .restarting),
        'docker compose restart çalıştırılıyor...',
      );
    });

    final res = await _dockerService.composeRestart(composeDir);
    _logProcessOutput(id, res);

    _updateItem(id, (cur) => cur.copyWith(busy: false));
    await syncDockerStatus();
    if (state.selectedLogId == id) {
      _attachDockerLogStream(id);
    }
  }

  void _attachDockerLogStream(String id) {
    if (_dockerLogTargetId == id && _dockerLogProcess != null) return;
    _stopDockerLogStream();

    final item = state.services[id];
    if (item == null || !item.runsInDocker) return;
    final composeDir = item.dockerComposeDir;
    if (composeDir.isEmpty) return;

    _dockerLogTargetId = id;
    _pendingLogs.remove(id);
    _updateItem(id, (cur) => cur.copyWith(logs: const []));

    unawaited(
      _dockerService
          .startLogStream(
            workingDir: composeDir,
            serviceName: item.dockerLogServiceName,
            onLog: (line) {
              if (_dockerLogTargetId != id) return;
              _queueLog(id, line, stamped: false);
            },
          )
          .then((proc) {
            if (proc == null) return;
            if (_dockerLogTargetId != id) {
              proc.kill(.sigterm);
              return;
            }
            _dockerLogProcess = proc;
          })
          .catchError((Object e) {
            _updateItem(id, (cur) => _appendLog(cur, 'Log stream hatası: $e'));
          }),
    );
  }

  void _stopDockerLogStream() {
    _dockerLogTargetId = null;
    if (_dockerLogProcess case final proc?) {
      _dockerLogProcess = null;
      proc.kill(.sigterm);
    }
  }

  void _logProcessOutput(String id, ProcessResult res) {
    final out = (res.stdout as String).trim();
    final err = (res.stderr as String).trim();
    if (out.isNotEmpty) {
      for (final line in out.split('\n')) {
        if (line.trim().isNotEmpty) {
          _updateItem(id, (cur) => _appendLog(cur, line));
        }
      }
    }
    if (err.isNotEmpty) {
      for (final line in err.split('\n')) {
        if (line.trim().isNotEmpty) {
          _updateItem(id, (cur) => _appendLog(cur, line));
        }
      }
    }
  }

  /// Buffers incoming log lines and flushes them in batches to avoid per-line UI rebuilds.
  void _queueLog(String id, String line, {bool stamped = true}) {
    final formatted = stamped ? '[${_timestamp()}] $line' : line;
    final buf = _pendingLogs.putIfAbsent(id, () => <String>[]);
    buf.add(formatted);
    if (buf.length > _maxLogLines) {
      buf.removeRange(0, buf.length - _maxLogLines);
    }
    _logFlushTimer ??= Timer(_logFlushInterval, _flushPendingLogs);
  }

  void _flushPendingLogs() {
    _logFlushTimer?.cancel();
    _logFlushTimer = null;
    if (_pendingLogs.isEmpty) return;

    final batch = Map<String, List<String>>.of(_pendingLogs);
    _pendingLogs.clear();

    final next = Map<String, ServiceItem>.of(state.services);
    var changed = false;
    for (final entry in batch.entries) {
      final existing = next[entry.key];
      if (existing == null || entry.value.isEmpty) continue;
      final merged = [...existing.logs, ...entry.value];
      if (merged.length > _maxLogLines) {
        merged.removeRange(0, merged.length - _maxLogLines);
      }
      next[entry.key] = existing.copyWith(logs: merged);
      changed = true;
    }
    if (changed) {
      state = state.copyWith(services: next);
    }
  }

  void _updateItem(String id, ServiceItem Function(ServiceItem) updater) {
    final existing = state.services[id];
    if (existing == null) return;
    final next = Map<String, ServiceItem>.of(state.services);
    next[id] = updater(existing);
    state = state.copyWith(services: next);
  }

  ServiceItem _appendLog(
    ServiceItem item,
    String line, {
    bool stamped = true,
  }) {
    final formatted = stamped ? '[${_timestamp()}] $line' : line;
    final nextLogs = [...item.logs, formatted];
    if (nextLogs.length > _maxLogLines) {
      nextLogs.removeRange(0, nextLogs.length - _maxLogLines);
    }
    return item.copyWith(logs: nextLogs);
  }

  String _timestamp() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
  }
}

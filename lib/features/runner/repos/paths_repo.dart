part of 'repos.dart';

/// Manages `~/.kickstarter/worker/paths.json`, `~/.kickstarter/sandbox/` shared assets,
/// `~/.kickstarter/worker-sandboxes/<slug>/`, and `~/.kickstarter/runners/<name>/`.
final class PathsRepo {
  const PathsRepo({required this.baseDir});

  final String baseDir;

  static String resolveBaseDir() {
    final home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/.kickstarter';
  }

  String get workersDir => '$baseDir/worker';

  String get workersJsonPath => '$workersDir/paths.json';

  String get sandboxDir => '$baseDir/sandbox';

  String get egressBuildDir => '$sandboxDir/egress';

  String get pythonBuildDir => '$sandboxDir/python';

  String get pythonBrowserBuildDir => '$sandboxDir/python-browser';

  String get dindEntrypointPath => '$sandboxDir/dind-egress-entrypoint.sh';

  String get workerRunScriptPath => '$sandboxDir/ks-worker-run.sh';

  String get hostRunnerScriptPath => '$sandboxDir/ks-host-runner.sh';

  String get runnerBinDir => '$baseDir/runner-bin';

  String get workerSandboxesDir => '$baseDir/worker-sandboxes';

  String workerSandboxDir(String slug) => '$workerSandboxesDir/$slug';

  String workerSandboxEnvPath(String slug) => '${workerSandboxDir(slug)}/.env';

  String workerSandboxComposePath(String slug) =>
      '${workerSandboxDir(slug)}/docker-compose.yml';

  String get runnersDir => '$baseDir/runners';

  String runnerDir(String name) => '$runnersDir/$name';

  String runnerMetadataPath(String name) => '${runnerDir(name)}/runner.json';

  String runnerEnvPath(String name) => '${runnerDir(name)}/.env';

  String runnerComposePath(String name) =>
      '${runnerDir(name)}/docker-compose.yml';

  /// Ensures `~/.kickstarter/{worker,sandbox,worker-sandboxes,runners}` and shared sandbox assets exist.
  Future<void> ensureStructure() async {
    await Directory(workersDir).create(recursive: true);
    await Directory(workerSandboxesDir).create(recursive: true);
    await Directory(runnersDir).create(recursive: true);
    await ensureSandboxAssets();
    final file = File(workersJsonPath);
    if (!file.existsSync()) {
      await file.writeAsString('[]\n');
    }
  }

  /// Writes the shared egress-guard and runtime sandbox Dockerfiles/scripts under `~/.kickstarter/sandbox/`.
  Future<void> ensureSandboxAssets() async {
    await Directory(egressBuildDir).create(recursive: true);
    await Directory(pythonBuildDir).create(recursive: true);
    await Directory(pythonBrowserBuildDir).create(recursive: true);

    await _writeIfChanged(
      '$egressBuildDir/Dockerfile',
      SandboxAssets.egressDockerfile,
    );
    await _writeIfChanged(
      '$egressBuildDir/ks-egress-guard.sh',
      SandboxAssets.egressGuardScript,
      executable: true,
    );
    await _writeIfChanged(
      '$pythonBuildDir/Dockerfile',
      SandboxAssets.pythonDockerfile,
    );
    await _writeIfChanged(
      '$pythonBrowserBuildDir/Dockerfile',
      SandboxAssets.pythonBrowserDockerfile,
    );
    await _writeIfChanged(
      dindEntrypointPath,
      SandboxAssets.dindEntrypointScript,
      executable: true,
    );
    await _writeIfChanged(
      workerRunScriptPath,
      SandboxAssets.workerRunScript,
      executable: true,
    );
    await _writeIfChanged(
      hostRunnerScriptPath,
      SandboxAssets.hostRunnerScript,
      executable: true,
    );
  }

  /// Reads all configured local workers (host + containerized) and Docker runners.
  Future<List<ServiceItem>> readAll() async {
    await ensureStructure();
    final workers = await readWorkers();
    final runners = await readRunners();
    return [...workers, ...runners];
  }

  /// Reads local workers from `~/.kickstarter/worker/paths.json`.
  Future<List<ServiceItem>> readWorkers() async {
    final file = File(workersJsonPath);
    if (!file.existsSync()) return const [];

    try {
      final raw = (await file.readAsString()).trim();
      if (raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];

      final seen = <String>{};
      final items = <ServiceItem>[];
      for (final entry in decoded) {
        final parsed = _parseWorkerEntry(entry);
        if (parsed == null || !seen.add(parsed.id)) continue;
        items.add(parsed);
      }
      return items;
    } on Object {
      return const [];
    }
  }

  /// Writes all workers back to `~/.kickstarter/worker/paths.json`.
  Future<void> writeWorkers(Iterable<ServiceItem> items) async {
    await ensureStructure();
    final encoded = [
      for (final item in items)
        if (item.isWorker)
          {
            'path': item.path,
            if (item.displayName case final name? when name.trim().isNotEmpty)
              'name': name.trim(),
            if (item.args.isNotEmpty) 'args': item.args,
            if (item.env.isNotEmpty) 'env': item.env,
            if (item.restartDelaySeconds != 10)
              'restartDelaySeconds': item.restartDelaySeconds,
            if (item.containerConfig.enabled ||
                item.containerConfig.policy.allowedTargets.isNotEmpty ||
                item.containerConfig.policy.allowHostAccess)
              'container': item.containerConfig.toJson(),
          },
    ];
    const encoder = JsonEncoder.withIndent('  ');
    await File(workersJsonPath).writeAsString('${encoder.convert(encoded)}\n');
  }

  /// Generates `docker-compose.yml` and `chmod 600 .env` for a containerized local worker.
  Future<String> writeWorkerSandbox(ServiceItem item) async {
    await ensureStructure();
    final slug = item.workerSandboxSlug;
    final dir = Directory(workerSandboxDir(slug));
    await dir.create(recursive: true);

    final envFile = File(workerSandboxEnvPath(slug));
    if (!envFile.existsSync()) {
      await envFile.create(recursive: true);
    }
    await Process.run('/bin/chmod', ['600', envFile.path]);
    await envFile.writeAsString(_buildWorkerEnv(item.env));
    await Process.run('/bin/chmod', ['600', envFile.path]);

    await File(
      workerSandboxComposePath(slug),
    ).writeAsString(_buildWorkerSandboxCompose(item));

    return dir.path;
  }

  /// Removes `~/.kickstarter/worker-sandboxes/<slug>` from disk.
  Future<void> deleteWorkerSandboxDir(String slug) async {
    final dir = Directory(workerSandboxDir(slug));
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }

  /// Reads all GitHub Actions runner configurations from `~/.kickstarter/runners/*`.
  Future<List<ServiceItem>> readRunners() async {
    final root = Directory(runnersDir);
    if (!root.existsSync()) return const [];

    final items = <ServiceItem>[];
    final entries = root.listSync(followLinks: false);
    for (final entity in entries) {
      if (entity is! Directory) continue;
      final metaFile = File('${entity.path}/runner.json');
      if (!metaFile.existsSync()) continue;
      try {
        final decoded = jsonDecode(await metaFile.readAsString());
        if (decoded is! Map) continue;
        final map = decoded.map((k, v) => MapEntry(k.toString(), v));
        final cfg = RunnerConfig.fromMetadataJson(map);
        if (cfg.name.isEmpty) continue;
        items.add(
          ServiceItem(
            id: 'runner:${cfg.name}',
            kind: .runner,
            path: entity.path,
            runnerConfig: cfg,
          ),
        );
      } on Object {
        continue;
      }
    }
    return items;
  }

  /// Creates or updates a runner's `runner.json`, `.env` (`chmod 600`), and (when containerized) `docker-compose.yml`.
  Future<ServiceItem> writeRunner(RunnerConfig config) async {
    await ensureStructure();
    final dir = Directory(runnerDir(config.name));
    await dir.create(recursive: true);

    final effectiveToken = config.token.trim().isNotEmpty
        ? config.token.trim()
        : await _readExistingToken(config.name);

    const encoder = JsonEncoder.withIndent('  ');
    await File(runnerMetadataPath(config.name)).writeAsString(
      '${encoder.convert(config.toMetadataJson())}\n',
    );

    final envFile = File(runnerEnvPath(config.name));
    if (!envFile.existsSync()) {
      await envFile.create(recursive: true);
    }
    await Process.run('/bin/chmod', ['600', envFile.path]);
    await envFile.writeAsString(_buildRunnerEnv(config, effectiveToken));
    await Process.run('/bin/chmod', ['600', envFile.path]);

    final composeFile = File(runnerComposePath(config.name));
    if (config.containerized) {
      await composeFile.writeAsString(_buildRunnerCompose(config));
    } else if (composeFile.existsSync()) {
      await composeFile.delete();
    }

    return ServiceItem(
      id: 'runner:${config.name}',
      kind: .runner,
      path: dir.path,
      runnerConfig: config.copyWith(token: ''),
    );
  }

  /// Removes `~/.kickstarter/runners/<name>` from disk.
  Future<void> deleteRunnerDir(String name) async {
    final dir = Directory(runnerDir(name));
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }

  Future<void> _writeIfChanged(
    String path,
    String content, {
    bool executable = false,
  }) async {
    final file = File(path);
    final normalized = '${content.trimLeft()}\n';
    if (!file.existsSync() || await file.readAsString() != normalized) {
      await file.writeAsString(normalized);
    }
    if (executable) {
      await Process.run('/bin/chmod', ['755', file.path]);
    }
  }

  Future<String> _readExistingToken(String name) async {
    final envFile = File(runnerEnvPath(name));
    if (!envFile.existsSync()) return '';
    try {
      final lines = await envFile.readAsLines();
      for (final line in lines) {
        if (line.startsWith('ACCESS_TOKEN=')) {
          return line.substring('ACCESS_TOKEN='.length).trim();
        }
      }
    } on Object {
      // Ignore read errors.
    }
    return '';
  }

  String _buildWorkerEnv(Map<String, String> env) {
    if (env.isEmpty) return '';
    final lines = <String>[
      for (final entry in env.entries)
        if (entry.key.trim().isNotEmpty)
          '${entry.key.trim()}=${entry.value.replaceAll('\n', '')}',
    ];
    return lines.isEmpty ? '' : '${lines.join('\n')}\n';
  }

  String _buildRunnerEnv(RunnerConfig cfg, String token) {
    final lines = <String>[
      'RUNNER_SCOPE=${cfg.scope.envValue}',
      if (cfg.scope == .org)
        'ORG_NAME=${cfg.target}'
      else
        'REPO_URL=${cfg.target}',
      'ACCESS_TOKEN=$token',
      'RUNNER_NAME_PREFIX=${cfg.name}',
      'LABELS=${cfg.labels}',
      'EPHEMERAL=${cfg.ephemeral ? 'true' : 'false'}',
      if (cfg.containerized) 'REGISTRY_URL=${cfg.registry}',
    ];
    return '${lines.join('\n')}\n';
  }

  /// Emits the shared `egress` guard sidecar YAML block used by both runners and containerized workers.
  void _writeEgressService(
    StringBuffer buf, {
    required String containerName,
    required List<String> allowedTargets,
    required bool allowHostAccess,
    required bool allowDind,
    required String networkName,
  }) {
    final targetsCsv = allowedTargets.join(',');
    buf
      ..writeln('  egress:')
      ..writeln('    image: ks-egress-guard:latest')
      ..writeln('    build:')
      ..writeln('      context: ${jsonEncode(egressBuildDir)}')
      ..writeln('    container_name: $containerName')
      ..writeln('    restart: unless-stopped');
    if (allowDind) {
      buf
        ..writeln('    depends_on:')
        ..writeln('      - dind');
    }
    buf
      ..writeln('    cap_drop:')
      ..writeln('      - ALL')
      ..writeln('    cap_add:')
      ..writeln('      - NET_ADMIN')
      ..writeln('    environment:')
      ..writeln('      KS_ALLOWED_TARGETS: ${jsonEncode(targetsCsv)}')
      ..writeln('      KS_ALLOW_HOST: ${jsonEncode(allowHostAccess ? 'true' : 'false')}')
      ..writeln('      KS_ALLOW_DIND: ${jsonEncode(allowDind ? 'true' : 'false')}');

    if (allowHostAccess) {
      buf
        ..writeln('    extra_hosts:')
        ..writeln('      - "host.docker.internal:host-gateway"');
    }

    buf
      ..writeln('    healthcheck:')
      ..writeln('      test: ["CMD", "test", "-f", "/tmp/ks-egress-ready"]')
      ..writeln('      interval: 1s')
      ..writeln('      timeout: 2s')
      ..writeln('      retries: 30')
      ..writeln('    networks:')
      ..writeln('      - $networkName')
      ..writeln('    logging:')
      ..writeln('      driver: json-file')
      ..writeln('      options:')
      ..writeln('        max-size: "5m"')
      ..writeln('        max-file: "2"');
  }

  /// Generates an isolated Docker Compose stack for a containerized local worker.
  String _buildWorkerSandboxCompose(ServiceItem item) {
    final slug = item.workerSandboxSlug;
    final project = 'ks-worker-$slug';
    final egressName = '$project-egress';
    final workerName = '$project-worker';
    final cfg = item.containerConfig;
    final policy = cfg.policy;

    final file = File(item.path);
    final hostDir = file.parent.path;
    final targetFile = item.path.replaceAll('\\', '/').split('/').last;

    final (imageName, buildDir) = switch (cfg.runtime) {
      .python => ('ks-sandbox-python:latest', pythonBuildDir),
      .pythonBrowser => (
        'ks-sandbox-python-browser:latest',
        pythonBrowserBuildDir,
      ),
      .custom => (cfg.customImage.trim(), null),
    };

    final buf = StringBuffer()
      ..writeln('name: $project')
      ..writeln()
      ..writeln('services:');

    _writeEgressService(
      buf,
      containerName: egressName,
      allowedTargets: policy.allowedTargets,
      allowHostAccess: policy.allowHostAccess,
      allowDind: false,
      networkName: 'sandbox-net',
    );

    buf
      ..writeln()
      ..writeln('  worker:')
      ..writeln('    image: ${jsonEncode(imageName)}');
    if (buildDir != null) {
      buf
        ..writeln('    build:')
        ..writeln('      context: ${jsonEncode(buildDir)}');
    }
    buf
      ..writeln('    container_name: $workerName')
      ..writeln(
        '    restart: ${item.restartDelaySeconds > 0 ? 'unless-stopped' : 'no'}',
      )
      ..writeln('    depends_on:')
      ..writeln('      egress:')
      ..writeln('        condition: service_healthy')
      ..writeln('    network_mode: "service:egress"')
      ..writeln('    cap_drop:')
      ..writeln('      - ALL')
      ..writeln('    security_opt:')
      ..writeln('      - no-new-privileges:true')
      ..writeln('    working_dir: /workspace')
      ..writeln('    entrypoint: ["/ks/worker-run.sh"]')
      ..writeln('    command: ${jsonEncode(item.args)}')
      ..writeln('    env_file:')
      ..writeln('      - path: .env')
      ..writeln('        required: false')
      ..writeln('    environment:')
      ..writeln('      CONTAINERIZED: "true"')
      ..writeln('      KS_RUNTIME: ${jsonEncode(cfg.runtime.id)}')
      ..writeln('      KS_TARGET_FILE: ${jsonEncode(targetFile)}')
      ..writeln('      KS_RESTART_DELAY: ${jsonEncode('${item.restartDelaySeconds}')}');

    if (policy.memoryLimit.trim().isNotEmpty) {
      buf.writeln('    mem_limit: ${policy.memoryLimit.trim()}');
    }
    if (policy.shmSize.trim().isNotEmpty) {
      buf.writeln('    shm_size: ${policy.shmSize.trim()}');
    }

    buf
      ..writeln('    volumes:')
      ..writeln('      - ${jsonEncode('$hostDir:/workspace')}')
      ..writeln('      - worker-venv:/workspace/.venv')
      ..writeln('      - worker-cache:/var/cache/ks')
      ..writeln('      - ${jsonEncode('$workerRunScriptPath:/ks/worker-run.sh:ro')}')
      ..writeln('    logging:')
      ..writeln('      driver: json-file')
      ..writeln('      options:')
      ..writeln('        max-size: "10m"')
      ..writeln('        max-file: "3"')
      ..writeln()
      ..writeln('volumes:')
      ..writeln('  worker-venv:')
      ..writeln('  worker-cache:')
      ..writeln()
      ..writeln('networks:')
      ..writeln('  sandbox-net:')
      ..writeln('    driver: bridge');

    return buf.toString();
  }

  /// Generates a strictly isolated Docker-in-Docker runner stack protected by the shared egress guard.
  String _buildRunnerCompose(RunnerConfig cfg) {
    final targets = cfg.effectiveAllowedTargets;
    final targetsCsv = targets.join(',');
    final allowHost = cfg.policy.allowHostAccess;

    final buf = StringBuffer()
      ..writeln('name: ${cfg.composeProject}')
      ..writeln()
      ..writeln('services:');

    _writeEgressService(
      buf,
      containerName: cfg.egressContainerName,
      allowedTargets: targets,
      allowHostAccess: allowHost,
      allowDind: true,
      networkName: 'runner-net',
    );

    buf
      ..writeln()
      ..writeln('  dind:')
      ..writeln('    image: docker:27-dind')
      ..writeln('    container_name: ${cfg.dindContainerName}')
      ..writeln('    privileged: true')
      ..writeln('    restart: unless-stopped')
      ..writeln('    entrypoint: ["/ks/dind-egress-entrypoint.sh"]')
      ..writeln('    environment:')
      ..writeln('      DOCKER_TLS_CERTDIR: /certs')
      ..writeln('      KS_ALLOWED_TARGETS: ${jsonEncode(targetsCsv)}')
      ..writeln('      KS_ALLOW_HOST: ${jsonEncode(allowHost ? 'true' : 'false')}');

    if (cfg.registry.trim().isNotEmpty) {
      buf
        ..writeln('    command:')
        ..writeln('      - "--insecure-registry=\${REGISTRY_URL}"');
    }
    if (allowHost) {
      buf
        ..writeln('    extra_hosts:')
        ..writeln('      - "host.docker.internal:host-gateway"');
    }

    buf
      ..writeln('    volumes:')
      ..writeln('      - dind-certs:/certs')
      ..writeln('      - dind-storage:/var/lib/docker')
      ..writeln('      - ${jsonEncode('$dindEntrypointPath:/ks/dind-egress-entrypoint.sh:ro')}')
      ..writeln('    networks:')
      ..writeln('      runner-net:')
      ..writeln('        aliases:')
      ..writeln('          - docker')
      ..writeln()
      ..writeln('  runner:')
      ..writeln('    image: myoung34/github-runner:latest')
      ..writeln('    container_name: ${cfg.runnerContainerName}')
      ..writeln('    restart: unless-stopped')
      ..writeln('    depends_on:')
      ..writeln('      egress:')
      ..writeln('        condition: service_healthy')
      ..writeln('      dind:')
      ..writeln('        condition: service_started')
      ..writeln('    network_mode: "service:egress"')
      ..writeln('    cap_drop:')
      ..writeln('      - ALL')
      ..writeln('    cap_add:')
      ..writeln('      - CHOWN')
      ..writeln('      - DAC_OVERRIDE')
      ..writeln('      - FOWNER')
      ..writeln('      - SETUID')
      ..writeln('      - SETGID')
      ..writeln('    env_file:')
      ..writeln('      - .env')
      ..writeln('    environment:')
      ..writeln('      CONTAINERIZED: "true"')
      ..writeln('      KS_RUNTIME: "runner"')
      ..writeln('      DOCKER_HOST: tcp://docker:2376')
      ..writeln('      DOCKER_TLS_VERIFY: "1"')
      ..writeln('      DOCKER_CERT_PATH: /certs/client')
      ..writeln('      RUNNER_WORKDIR: /tmp/runner/work')
      ..writeln('      DISABLE_AUTO_UPDATE: "true"');

    if (cfg.policy.memoryLimit.trim().isNotEmpty) {
      buf.writeln('    mem_limit: ${cfg.policy.memoryLimit.trim()}');
    }

    buf
      ..writeln('    volumes:')
      ..writeln('      - dind-certs:/certs:ro')
      ..writeln('      - runner-work:/tmp/runner/work')
      ..writeln('    logging:')
      ..writeln('      driver: json-file')
      ..writeln('      options:')
      ..writeln('        max-size: "10m"')
      ..writeln('        max-file: "3"')
      ..writeln()
      ..writeln('volumes:')
      ..writeln('  dind-certs:')
      ..writeln('  dind-storage:')
      ..writeln('  runner-work:')
      ..writeln()
      ..writeln('networks:')
      ..writeln('  runner-net:')
      ..writeln('    driver: bridge');

    return buf.toString();
  }

  ServiceItem? _parseWorkerEntry(Object? entry) {
    if (entry is String) {
      final path = entry.trim();
      if (path.isEmpty) return null;
      return ServiceItem(id: path, kind: .worker, path: path);
    }
    if (entry is Map) {
      final rawPath = entry['path'];
      if (rawPath is! String || rawPath.trim().isEmpty) return null;
      final path = rawPath.trim();
      final displayName = entry['name'] is String
          ? (entry['name'] as String).trim()
          : null;
      final rawArgs = entry['args'];
      final args = switch (rawArgs) {
        final List list => [
          for (final item in list)
            if (item is String && item.trim().isNotEmpty) item.trim(),
        ],
        _ => const <String>[],
      };
      final rawEnv = entry['env'];
      final env = <String, String>{};
      if (rawEnv is Map) {
        for (final e in rawEnv.entries) {
          final k = e.key.toString().trim();
          if (k.isNotEmpty) {
            env[k] = e.value?.toString() ?? '';
          }
        }
      }
      final delay = entry['restartDelaySeconds'] is int
          ? (entry['restartDelaySeconds'] as int).clamp(0, 3600)
          : 10;
      final containerCfg = WorkerContainerConfig.fromJson(entry['container']);

      final item = ServiceItem(
        id: path,
        kind: .worker,
        path: path,
        displayName: displayName,
        args: args,
        env: env,
        restartDelaySeconds: delay,
        containerConfig: containerCfg,
      );
      return containerCfg.enabled
          ? item.copyWith(sandboxDir: workerSandboxDir(item.workerSandboxSlug))
          : item;
    }
    return null;
  }
}

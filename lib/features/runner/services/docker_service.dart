part of 'services.dart';

/// Snapshot of a Docker container's runtime state.
final class DockerContainerStatus {
  const DockerContainerStatus({
    required this.status,
    this.startedAt,
  });

  final ServiceStatus status;
  final DateTime? startedAt;
}

/// Live CPU and memory usage for a Docker container.
final class DockerContainerStats {
  const DockerContainerStats({
    required this.cpuPercent,
    required this.memoryUsage,
  });

  final String cpuPercent;
  final String memoryUsage;
}

/// Service for managing isolated Docker Compose stacks (runners and containerized workers) on macOS.
final class DockerService {
  const DockerService();

  static String? _cachedBinary;

  /// Resolves and caches the `docker` CLI binary across Homebrew, Docker Desktop, OrbStack, and PATH.
  String resolveDockerBinary() {
    if (_cachedBinary case final cached?) return cached;
    final home = Platform.environment['HOME'] ?? '';
    final candidates = [
      '/usr/local/bin/docker',
      '/opt/homebrew/bin/docker',
      '/Applications/Docker.app/Contents/Resources/bin/docker',
      if (home.isNotEmpty) '$home/.orbstack/bin/docker',
      if (home.isNotEmpty) '$home/.docker/bin/docker',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        _cachedBinary = path;
        return path;
      }
    }
    _cachedBinary = 'docker';
    return 'docker';
  }

  Map<String, String> _env() {
    final home = Platform.environment['HOME'] ?? '';
    final currentPath = Platform.environment['PATH'] ?? '';
    final extra = [
      '/usr/local/bin',
      '/opt/homebrew/bin',
      '/Applications/Docker.app/Contents/Resources/bin',
      if (home.isNotEmpty) '$home/.orbstack/bin',
      if (home.isNotEmpty) '$home/.docker/bin',
      '/usr/bin',
      '/bin',
    ].join(':');
    return {
      ...Platform.environment,
      'PATH': currentPath.isEmpty ? extra : '$extra:$currentPath',
    };
  }

  /// Checks whether the Docker daemon is reachable and returns its server version.
  Future<(bool available, String? version)> checkDocker() async {
    try {
      final res = await Process.run(
        resolveDockerBinary(),
        ['info', '--format', '{{.ServerVersion}}'],
        environment: _env(),
      ).timeout(const Duration(seconds: 4));
      if (res.exitCode == 0) {
        final version = (res.stdout as String).trim();
        return (true, version.isEmpty ? 'ready' : 'v$version');
      }
      return (false, null);
    } on Object {
      return (false, null);
    }
  }

  /// Runs a `docker compose` command while streaming stdout/stderr lines live to [onLog].
  Future<int> runComposeStreaming({
    required String workingDir,
    required List<String> args,
    required void Function(String line) onLog,
  }) async {
    final proc = await Process.start(
      resolveDockerBinary(),
      ['compose', ...args],
      workingDirectory: workingDir,
      environment: _env(),
    );

    final outDone = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.trim().isNotEmpty) onLog(line);
        })
        .asFuture<void>();

    final errDone = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.trim().isNotEmpty) onLog(line);
        })
        .asFuture<void>();

    final exitCode = await proc.exitCode;
    await Future.wait([outDone, errDone]);
    return exitCode;
  }

  /// Starts (and builds sandbox images if needed) the Docker Compose stack in [workingDir].
  Future<ProcessResult> composeUp(
    String workingDir, {
    bool forceRecreate = false,
    bool build = true,
  }) {
    return Process.run(
      resolveDockerBinary(),
      [
        'compose',
        'up',
        '-d',
        if (build) '--build',
        if (forceRecreate) '--force-recreate',
        '--remove-orphans',
      ],
      workingDirectory: workingDir,
      environment: _env(),
    );
  }

  /// Stops the Docker Compose stack in [workingDir].
  Future<ProcessResult> composeStop(String workingDir) {
    return Process.run(
      resolveDockerBinary(),
      ['compose', 'stop'],
      workingDirectory: workingDir,
      environment: _env(),
    );
  }

  /// Restarts the Docker Compose stack in [workingDir].
  Future<ProcessResult> composeRestart(String workingDir) {
    return Process.run(
      resolveDockerBinary(),
      ['compose', 'restart'],
      workingDirectory: workingDir,
      environment: _env(),
    );
  }

  /// Pulls latest base/service images and recreates the stack in [workingDir].
  Future<ProcessResult> composePullAndUp(String workingDir) async {
    final pull = await Process.run(
      resolveDockerBinary(),
      ['compose', 'pull', '--ignore-buildable'],
      workingDirectory: workingDir,
      environment: _env(),
    );
    if (pull.exitCode != 0) return pull;
    return composeUp(workingDir, forceRecreate: true, build: true);
  }

  /// Tears down containers, networks, and optionally volumes in [workingDir].
  Future<ProcessResult> composeDown(
    String workingDir, {
    bool removeVolumes = true,
  }) {
    return Process.run(
      resolveDockerBinary(),
      [
        'compose',
        'down',
        if (removeVolumes) '-v',
        '--remove-orphans',
      ],
      workingDirectory: workingDir,
      environment: _env(),
    );
  }

  /// Inspects a container directly for accurate status and StartedAt timestamp.
  Future<DockerContainerStatus> inspectContainer(String containerName) async {
    try {
      final res = await Process.run(
        resolveDockerBinary(),
        [
          'inspect',
          '--format',
          '{{.State.Status}}\t{{.State.StartedAt}}',
          containerName,
        ],
        environment: _env(),
      ).timeout(const Duration(seconds: 4));

      if (res.exitCode != 0) {
        return const DockerContainerStatus(status: .stopped);
      }

      final parts = (res.stdout as String).trim().split('\t');
      final rawState = parts.isNotEmpty ? parts[0].trim().toLowerCase() : '';
      final rawStarted = parts.length > 1 ? parts[1].trim() : '';

      final status = switch (rawState) {
        'running' => ServiceStatus.running,
        'restarting' => ServiceStatus.restarting,
        'created' => ServiceStatus.starting,
        'dead' => ServiceStatus.error,
        _ => ServiceStatus.stopped,
      };

      DateTime? startedAt;
      if (status == .running &&
          rawStarted.isNotEmpty &&
          !rawStarted.startsWith('0001-')) {
        startedAt = DateTime.tryParse(rawStarted)?.toLocal();
      }

      return DockerContainerStatus(status: status, startedAt: startedAt);
    } on Object {
      return const DockerContainerStatus(status: .stopped);
    }
  }

  /// Fetches live CPU and memory stats for all running containers in a single CLI call.
  Future<Map<String, DockerContainerStats>> fetchAllStats() async {
    try {
      final res = await Process.run(
        resolveDockerBinary(),
        [
          'stats',
          '--no-stream',
          '--format',
          '{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}',
        ],
        environment: _env(),
      ).timeout(const Duration(seconds: 5));

      if (res.exitCode != 0) return const {};

      final map = <String, DockerContainerStats>{};
      for (final line in (res.stdout as String).split('\n')) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        final parts = trimmed.split('\t');
        if (parts.length < 3) continue;
        final name = parts[0].trim();
        final cpu = parts[1].trim();
        final memRaw = parts[2].trim();
        final mem = memRaw.split('/').first.trim();
        map[name] = DockerContainerStats(cpuPercent: cpu, memoryUsage: mem);
      }
      return map;
    } on Object {
      return const {};
    }
  }

  /// Streams live logs from [serviceName] in [workingDir].
  Future<Process?> startLogStream({
    required String workingDir,
    required void Function(String line) onLog,
    String serviceName = 'runner',
  }) async {
    if (!Directory(workingDir).existsSync()) return null;
    final proc = await Process.start(
      resolveDockerBinary(),
      ['compose', 'logs', '-f', '--tail', '200', '--no-color', serviceName],
      workingDirectory: workingDir,
      environment: _env(),
    );

    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(onLog);

    proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(onLog);

    return proc;
  }
}

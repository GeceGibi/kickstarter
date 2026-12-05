part of 'models.dart';

/// Type of managed service in Kickstarter.
enum ServiceKind {
  worker,
  runner;

  String get badgeLabel => switch (this) {
    .worker => 'WORKER',
    .runner => 'RUNNER',
  };
}

/// Filter tabs for the service list.
enum ServiceFilter {
  all,
  workers,
  runners;

  String get label => switch (this) {
    .all => 'Tümü',
    .workers => 'Workers',
    .runners => 'Runners',
  };
}

/// Scope for an isolated GitHub Actions Docker runner.
enum RunnerScope {
  org,
  repo;

  String get envValue => switch (this) {
    .org => 'org',
    .repo => 'repo',
  };

  String get label => switch (this) {
    .org => 'Organization',
    .repo => 'Repository',
  };

  static RunnerScope fromString(String? raw) => switch (raw?.toLowerCase()) {
    'repo' => .repo,
    _ => .org,
  };
}

/// Lifecycle state of a managed worker or Docker runner.
enum ServiceStatus {
  stopped,
  starting,
  running,
  restarting,
  error,
  missing,
}

/// Runtime profile for an optional containerized local worker.
enum SandboxRuntime {
  python,
  pythonBrowser,
  custom;

  String get id => switch (this) {
    .python => 'python',
    .pythonBrowser => 'python-browser',
    .custom => 'custom',
  };

  String get label => switch (this) {
    .python => 'Python 3.12 (API / Hafif)',
    .pythonBrowser => 'Python 3.12 + Chromium',
    .custom => 'Custom Image',
  };

  static SandboxRuntime fromString(String? raw) => switch (raw?.toLowerCase()) {
    'python-browser' => .pythonBrowser,
    'custom' => .custom,
    _ => .python,
  };
}

/// Shared egress firewall and resource policy used by both Docker runners and containerized workers.
///
/// Public internet stays open (GitHub, PyPI, scraping). All private/LAN/Tailscale/OrbStack ranges
/// are blocked by default unless explicitly listed in [allowedTargets] or enabled via [allowHostAccess].
final class ContainerPolicy {
  const ContainerPolicy({
    this.allowedTargets = const [],
    this.allowHostAccess = false,
    this.memoryLimit = '',
    this.shmSize = '',
  });

  /// Preset internal targets commonly accessed from Mac Mini runners and workers.
  static const List<({String label, String target})> presetTargets = [
    (label: 'mn-saas Registry', target: '100.80.71.16:5000'),
    (label: 'mn-saas Postgres', target: '100.80.71.16:5432'),
    (label: 'Akaryakit WebUI', target: '100.80.71.16:24000'),
    (label: 'Akaryakit API', target: '100.80.71.16:24001'),
    (label: 'Collector API', target: '100.80.71.16:24020'),
    (label: 'isjet Registry', target: '100.84.216.95:5000'),
    (label: 'isjet API', target: '100.84.216.95:24081'),
  ];

  final List<String> allowedTargets;
  final bool allowHostAccess;
  final String memoryLimit;
  final String shmSize;

  Map<String, Object?> toJson() => {
    if (allowedTargets.isNotEmpty) 'allowedTargets': allowedTargets,
    if (allowHostAccess) 'allowHostAccess': allowHostAccess,
    if (memoryLimit.trim().isNotEmpty) 'memoryLimit': memoryLimit.trim(),
    if (shmSize.trim().isNotEmpty) 'shmSize': shmSize.trim(),
  };

  static ContainerPolicy fromJson(Object? raw) {
    if (raw is! Map) return const ContainerPolicy();
    final rawTargets = raw['allowedTargets'];
    final targets = switch (rawTargets) {
      final List list => [
        for (final entry in list)
          if (entry is String && isValidTarget(entry.trim())) entry.trim(),
      ],
      _ => const <String>[],
    };
    return ContainerPolicy(
      allowedTargets: targets,
      allowHostAccess: raw['allowHostAccess'] == true,
      memoryLimit: (raw['memoryLimit'] as String? ?? '').trim(),
      shmSize: (raw['shmSize'] as String? ?? '').trim(),
    );
  }

  ContainerPolicy copyWith({
    List<String>? allowedTargets,
    bool? allowHostAccess,
    String? memoryLimit,
    String? shmSize,
  }) {
    return ContainerPolicy(
      allowedTargets: allowedTargets ?? this.allowedTargets,
      allowHostAccess: allowHostAccess ?? this.allowHostAccess,
      memoryLimit: memoryLimit ?? this.memoryLimit,
      shmSize: shmSize ?? this.shmSize,
    );
  }

  /// Validates an `IPv4:port` target to prevent malformed iptables arguments.
  static bool isValidTarget(String raw) {
    final trimmed = raw.trim();
    final match = RegExp(
      r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3}):(\d{1,5})$',
    ).firstMatch(trimmed);
    if (match == null) return false;
    for (var i = 1; i <= 4; i++) {
      final octet = int.tryParse(match.group(i)!);
      if (octet == null || octet < 0 || octet > 255) return false;
    }
    final port = int.tryParse(match.group(5)!);
    return port != null && port >= 1 && port <= 65535;
  }

  /// Validates Docker size literals such as `512m`, `1g`, or empty.
  static bool isValidSize(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return true;
    return RegExp(r'^[0-9]+[kmgKMG]?$').hasMatch(trimmed);
  }
}

/// Optional containerized execution configuration attached to a local worker.
final class WorkerContainerConfig {
  const WorkerContainerConfig({
    this.enabled = false,
    this.runtime = .python,
    this.customImage = '',
    this.policy = const ContainerPolicy(memoryLimit: '1g', shmSize: '256m'),
  });

  final bool enabled;
  final SandboxRuntime runtime;
  final String customImage;
  final ContainerPolicy policy;

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'runtime': runtime.id,
    if (customImage.trim().isNotEmpty) 'customImage': customImage.trim(),
    'policy': policy.toJson(),
  };

  static WorkerContainerConfig fromJson(Object? raw) {
    if (raw is! Map) return const WorkerContainerConfig();
    final hasPolicy = raw['policy'] is Map;
    return WorkerContainerConfig(
      enabled: raw['enabled'] == true,
      runtime: SandboxRuntime.fromString(raw['runtime'] as String?),
      customImage: (raw['customImage'] as String? ?? '').trim(),
      policy: hasPolicy
          ? ContainerPolicy.fromJson(raw['policy'])
          : const ContainerPolicy(memoryLimit: '1g', shmSize: '256m'),
    );
  }

  WorkerContainerConfig copyWith({
    bool? enabled,
    SandboxRuntime? runtime,
    String? customImage,
    ContainerPolicy? policy,
  }) {
    return WorkerContainerConfig(
      enabled: enabled ?? this.enabled,
      runtime: runtime ?? this.runtime,
      customImage: customImage ?? this.customImage,
      policy: policy ?? this.policy,
    );
  }

  static bool isValidCustomImage(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    return RegExp(r'^[a-zA-Z0-9._/:@-]+$').hasMatch(trimmed);
  }
}

/// Configuration for a GitHub Actions runner (isolated Docker DinD container or native macOS host).
final class RunnerConfig {
  const RunnerConfig({
    required this.name,
    required this.scope,
    required this.target,
    this.token = '',
    this.labels = 'self-hosted,linux,x64',
    this.registry = '100.84.216.95:5000',
    this.containerized = true,
    this.ephemeral = true,
    this.policy = const ContainerPolicy(),
  });

  final String name;
  final RunnerScope scope;
  final String target;
  final String token;
  final String labels;
  final String registry;
  final bool containerized;
  final bool ephemeral;
  final ContainerPolicy policy;

  String get composeProject => 'ks-runner-$name';

  String get runnerContainerName => '$composeProject-runner';

  String get dindContainerName => '$composeProject-dind';

  String get egressContainerName => '$composeProject-egress';

  /// Effective allowlist merging the runner's configured registry (`IP:port`) with explicit targets.
  List<String> get effectiveAllowedTargets {
    final set = <String>{...policy.allowedTargets};
    final reg = registry
        .trim()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceAll(RegExp(r'/+$'), '');
    if (ContainerPolicy.isValidTarget(reg)) {
      set.add(reg);
    }
    return set.toList(growable: false);
  }

  /// Metadata stored in `runner.json` (never writes the secret token).
  Map<String, Object?> toMetadataJson() => {
    'name': name,
    'scope': scope.envValue,
    'target': target,
    'labels': labels,
    'containerized': containerized,
    'ephemeral': ephemeral,
    if (containerized) 'registry': registry,
    if (containerized) 'policy': policy.toJson(),
  };

  static RunnerConfig fromMetadataJson(
    Map<String, Object?> json, {
    String token = '',
  }) {
    final containerized = json['containerized'] as bool? ?? true;
    final defaultLabels = containerized
        ? 'self-hosted,linux,x64'
        : 'self-hosted,macOS,ARM64';
    return RunnerConfig(
      name: (json['name'] as String? ?? '').trim(),
      scope: RunnerScope.fromString(json['scope'] as String?),
      target: (json['target'] as String? ?? '').trim(),
      token: token,
      labels: (json['labels'] as String? ?? defaultLabels).trim(),
      registry: (json['registry'] as String? ?? '').trim(),
      containerized: containerized,
      ephemeral: json['ephemeral'] as bool? ?? true,
      policy: ContainerPolicy.fromJson(json['policy']),
    );
  }

  RunnerConfig copyWith({
    String? name,
    RunnerScope? scope,
    String? target,
    String? token,
    String? labels,
    String? registry,
    bool? containerized,
    bool? ephemeral,
    ContainerPolicy? policy,
  }) {
    return RunnerConfig(
      name: name ?? this.name,
      scope: scope ?? this.scope,
      target: target ?? this.target,
      token: token ?? this.token,
      labels: labels ?? this.labels,
      registry: registry ?? this.registry,
      containerized: containerized ?? this.containerized,
      ephemeral: ephemeral ?? this.ephemeral,
      policy: policy ?? this.policy,
    );
  }

  static String sanitizeName(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return cleaned;
  }
}

/// Represents a configured local worker (host or containerized) or Docker runner and its live status.
final class ServiceItem {
  const ServiceItem({
    required this.id,
    required this.kind,
    required this.path,
    this.displayName,
    this.args = const [],
    this.env = const {},
    this.restartDelaySeconds = 10,
    this.containerConfig = const WorkerContainerConfig(),
    this.sandboxDir,
    this.runnerConfig,
    this.status = .stopped,
    this.startedAt,
    this.restartCount = 0,
    this.lastExitCode,
    this.cpuPercent,
    this.memoryUsage,
    this.busy = false,
    this.logs = const [],
  });

  final String id;
  final ServiceKind kind;
  final String path;
  final String? displayName;
  final List<String> args;
  final Map<String, String> env;
  final int restartDelaySeconds;
  final WorkerContainerConfig containerConfig;
  final String? sandboxDir;
  final RunnerConfig? runnerConfig;
  final ServiceStatus status;
  final DateTime? startedAt;
  final int restartCount;
  final int? lastExitCode;
  final String? cpuPercent;
  final String? memoryUsage;
  final bool busy;
  final List<String> logs;

  bool get isWorker => kind == .worker;

  bool get isContainerizedWorker => isWorker && containerConfig.enabled;

  bool get isHostWorker => isWorker && !containerConfig.enabled;

  bool get isRunner => kind == .runner;

  bool get isContainerizedRunner =>
      isRunner && (runnerConfig?.containerized ?? true);

  bool get isHostRunner => isRunner && !(runnerConfig?.containerized ?? true);

  /// True for containerized Docker runners and workers currently configured to run inside a container.
  bool get runsInDocker => isContainerizedRunner || isContainerizedWorker;

  /// True for native macOS host processes (host workers and non-containerized runners).
  bool get runsOnHost => isHostWorker || isHostRunner;

  /// Deterministic slug used for a containerized worker's compose project and sandbox directory.
  String get workerSandboxSlug {
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/').where((p) => p.isNotEmpty).toList();
    final tail = parts.length >= 2
        ? '${parts[parts.length - 2]}-${parts.last}'
        : (parts.isEmpty ? 'worker' : parts.last);
    final base = RunnerConfig.sanitizeName(
      tail.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), ''),
    );
    var hash = 0x811c9dc5;
    for (final unit in normalized.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final suffix = hash.toRadixString(16).padLeft(8, '0').substring(0, 6);
    final prefix = base.isEmpty ? 'worker' : base;
    return '$prefix-$suffix';
  }

  String get dockerComposeDir => switch (kind) {
    .runner => isContainerizedRunner ? path : '',
    .worker => sandboxDir ?? '',
  };

  String? get dockerContainerName => switch (kind) {
    .runner => isContainerizedRunner ? runnerConfig?.runnerContainerName : null,
    .worker =>
      isContainerizedWorker ? 'ks-worker-$workerSandboxSlug-worker' : null,
  };

  String get dockerLogServiceName => isRunner ? 'runner' : 'worker';

  String get badgeLabel => switch (kind) {
    .runner => isHostRunner ? 'HOST RUNNER' : 'RUNNER',
    .worker => isContainerizedWorker ? 'SANDBOX' : 'WORKER',
  };

  String get name {
    if (displayName case final custom? when custom.trim().isNotEmpty) {
      return custom.trim();
    }
    if (runnerConfig case final cfg?) {
      return cfg.name;
    }
    final parts = path.split('/');
    return parts.isEmpty ? path : parts.last;
  }

  String get subtitle {
    if (runnerConfig case final cfg?) {
      final mode = cfg.ephemeral ? 'ephemeral' : 'persistent';
      if (!cfg.containerized) {
        return '${cfg.scope.envValue}: ${cfg.target}  •  macOS host  •  $mode';
      }
      final allowCount = cfg.effectiveAllowedTargets.length;
      final hostTag = cfg.policy.allowHostAccess ? '  •  host:ON' : '';
      return '${cfg.scope.envValue}: ${cfg.target}  •  allow:$allowCount  •  $mode$hostTag';
    }
    if (isContainerizedWorker) {
      final rt = containerConfig.runtime == .custom
          ? containerConfig.customImage
          : containerConfig.runtime.id;
      final allowCount = containerConfig.policy.allowedTargets.length;
      final hostTag = containerConfig.policy.allowHostAccess
          ? '  •  host:ON'
          : '';
      return '$path  •  $rt  •  allow:$allowCount$hostTag';
    }
    return path;
  }

  Duration? uptime(DateTime now) {
    final started = startedAt;
    if (status != .running || started == null) return null;
    final diff = now.difference(started);
    return diff.isNegative ? Duration.zero : diff;
  }

  ServiceItem copyWith({
    ServiceKind? kind,
    String? path,
    String? displayName,
    bool clearDisplayName = false,
    List<String>? args,
    Map<String, String>? env,
    int? restartDelaySeconds,
    WorkerContainerConfig? containerConfig,
    String? sandboxDir,
    bool clearSandboxDir = false,
    RunnerConfig? runnerConfig,
    ServiceStatus? status,
    DateTime? startedAt,
    bool clearStartedAt = false,
    int? restartCount,
    int? lastExitCode,
    String? cpuPercent,
    String? memoryUsage,
    bool clearStats = false,
    bool? busy,
    List<String>? logs,
  }) {
    return ServiceItem(
      id: id,
      kind: kind ?? this.kind,
      path: path ?? this.path,
      displayName: clearDisplayName ? null : (displayName ?? this.displayName),
      args: args ?? this.args,
      env: env ?? this.env,
      restartDelaySeconds: restartDelaySeconds ?? this.restartDelaySeconds,
      containerConfig: containerConfig ?? this.containerConfig,
      sandboxDir: clearSandboxDir ? null : (sandboxDir ?? this.sandboxDir),
      runnerConfig: runnerConfig ?? this.runnerConfig,
      status: status ?? this.status,
      startedAt: clearStartedAt ? null : (startedAt ?? this.startedAt),
      restartCount: restartCount ?? this.restartCount,
      lastExitCode: lastExitCode ?? this.lastExitCode,
      cpuPercent: clearStats ? null : (cpuPercent ?? this.cpuPercent),
      memoryUsage: clearStats ? null : (memoryUsage ?? this.memoryUsage),
      busy: busy ?? this.busy,
      logs: logs ?? this.logs,
    );
  }
}

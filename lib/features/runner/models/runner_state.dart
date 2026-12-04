part of 'models.dart';

/// Immutable state for the Kickstarter dashboard.
final class RunnerState {
  const RunnerState({
    required this.baseDir,
    required this.now,
    this.services = const {},
    this.filter = .all,
    this.selectedLogId,
    this.dockerAvailable = false,
    this.dockerVersion,
    this.launchAgentInstalled = false,
    this.busyAgent = false,
  });

  final String baseDir;
  final DateTime now;
  final Map<String, ServiceItem> services;
  final ServiceFilter filter;
  final String? selectedLogId;
  final bool dockerAvailable;
  final String? dockerVersion;
  final bool launchAgentInstalled;
  final bool busyAgent;

  List<ServiceItem> get allServices {
    final list = services.values.toList(growable: false);
    list.sort((a, b) {
      final kindOrder = a.kind.index.compareTo(b.kind.index);
      if (kindOrder != 0) return kindOrder;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  List<ServiceItem> get filteredServices => switch (filter) {
    .all => allServices,
    .workers => allServices.where((s) => s.isWorker).toList(growable: false),
    .runners => allServices
        .where((s) => s.isDockerRunner)
        .toList(growable: false),
  };

  int get workerCount => services.values.where((s) => s.isWorker).length;

  int get runnerCount => services.values.where((s) => s.isDockerRunner).length;

  int get runningCount =>
      services.values.where((s) => s.status == .running).length;

  ServiceItem? get selectedService => switch (selectedLogId) {
    final id? => services[id],
    null => null,
  };

  RunnerState copyWith({
    String? baseDir,
    DateTime? now,
    Map<String, ServiceItem>? services,
    ServiceFilter? filter,
    String? selectedLogId,
    bool clearSelectedLog = false,
    bool? dockerAvailable,
    String? dockerVersion,
    bool clearDockerVersion = false,
    bool? launchAgentInstalled,
    bool? busyAgent,
  }) {
    return RunnerState(
      baseDir: baseDir ?? this.baseDir,
      now: now ?? this.now,
      services: services ?? this.services,
      filter: filter ?? this.filter,
      selectedLogId: clearSelectedLog
          ? null
          : (selectedLogId ?? this.selectedLogId),
      dockerAvailable: dockerAvailable ?? this.dockerAvailable,
      dockerVersion: clearDockerVersion
          ? null
          : (dockerVersion ?? this.dockerVersion),
      launchAgentInstalled: launchAgentInstalled ?? this.launchAgentInstalled,
      busyAgent: busyAgent ?? this.busyAgent,
    );
  }
}

part of 'screens.dart';

/// Main Pulse-style dashboard screen displaying local/sandbox workers, isolated Docker runners, and live logs.
final class RunnerScreen extends ConsumerWidget {
  const RunnerScreen({super.key});

  Future<void> _openAddRunner(BuildContext context, WidgetRef ref) async {
    final config = await showDialog<DockerRunnerConfig>(
      context: context,
      builder: (_) => const AddRunnerDialog(),
    );
    if (config == null) return;
    final error = await ref.read(runnerPod.notifier).addDockerRunner(config);
    if (error != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error)),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(runnerPod);
    final notifier = ref.read(runnerPod.notifier);
    final services = state.filteredServices;
    final selected = state.selectedService;

    return Scaffold(
      body: Column(
        crossAxisAlignment: .stretch,
        children: [
          const HeaderBar(),
          const Divider(height: 1, color: Color(0xFF1E293B)),
          _FilterBar(
            state: state,
            onSelectFilter: notifier.setFilter,
            onOpenFolder: notifier.openBaseFolder,
          ),
          const Divider(height: 1, color: Color(0xFF1E293B)),
          Expanded(
            child: Row(
              crossAxisAlignment: .stretch,
              children: [
                Expanded(
                  flex: 5,
                  child: state.services.isEmpty
                      ? EmptyPathsView(
                          onAddWorker: notifier.pickAndAddWorkers,
                          onAddRunner: () => _openAddRunner(context, ref),
                        )
                      : services.isEmpty
                      ? const Center(
                          child: Text(
                            'Bu filtrede servis yok.',
                            style: TextStyle(
                              fontSize: 13,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const .all(16),
                          itemCount: services.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final item = services[index];
                            return ServiceRowCard(
                              item: item,
                              isSelected: state.selectedLogId == item.id,
                              onSelect: () => notifier.selectLog(item.id),
                              onStart: () => notifier.startService(item.id),
                              onStop: () => notifier.stopService(item.id),
                              onRestart: () => notifier.restartService(item.id),
                              onRemove: () => notifier.removeService(item.id),
                              onUpdateWorker: (res) =>
                                  notifier.updateWorkerSettings(
                                    item.id,
                                    displayName: res.displayName,
                                    args: res.args,
                                    env: res.env,
                                    restartDelaySeconds:
                                        res.restartDelaySeconds,
                                    containerConfig: res.containerConfig,
                                  ),
                              onEditRunner: (cfg) async {
                                final err = await notifier.updateDockerRunner(
                                  item.id,
                                  cfg,
                                );
                                if (err != null && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(err)),
                                  );
                                }
                              },
                              onPullDocker: () => notifier
                                  .pullAndUpdateDockerService(item.id),
                            );
                          },
                        ),
                ),
                if (selected != null) ...[
                  const VerticalDivider(width: 1, color: Color(0xFF1E293B)),
                  Expanded(
                    flex: 6,
                    child: LogViewerPanel(
                      item: selected,
                      onClear: () => notifier.clearLogs(selected.id),
                      onClose: () => notifier.selectLog(null),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.state,
    required this.onSelectFilter,
    required this.onOpenFolder,
  });

  final RunnerState state;
  final ValueChanged<ServiceFilter> onSelectFilter;
  final VoidCallback onOpenFolder;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF0D1424),
      child: Padding(
        padding: const .symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            _FilterChipButton(
              label: 'Tümü (${state.services.length})',
              selected: state.filter == .all,
              onTap: () => onSelectFilter(.all),
            ),
            const SizedBox(width: 8),
            _FilterChipButton(
              label: 'Workers (${state.workerCount})',
              selected: state.filter == .workers,
              onTap: () => onSelectFilter(.workers),
            ),
            const SizedBox(width: 8),
            _FilterChipButton(
              label: 'Runners (${state.runnerCount})',
              selected: state.filter == .runners,
              onTap: () => onSelectFilter(.runners),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: onOpenFolder,
              style: TextButton.styleFrom(
                visualDensity: .compact,
                foregroundColor: const Color(0xFF94A3B8),
              ),
              icon: const Icon(Icons.folder_open_rounded, size: 15),
              label: const Text(
                '~/.kickstarter',
                style: TextStyle(fontSize: 12, fontFamily: 'Menlo'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? const Color(0xFF38BDF8).withValues(alpha: 0.16)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: .circular(6),
        side: BorderSide(
          color: selected
              ? const Color(0xFF38BDF8).withValues(alpha: 0.5)
              : const Color(0xFF1E293B),
        ),
      ),
      clipBehavior: .antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const .symmetric(horizontal: 10, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? .w600 : .w500,
              color: selected
                  ? const Color(0xFF38BDF8)
                  : const Color(0xFF94A3B8),
            ),
          ),
        ),
      ),
    );
  }
}

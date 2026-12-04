part of 'widgets.dart';

/// Top Pulse-style bar with Docker status, summary pill, add buttons, reload, and LaunchAgent toggle.
final class HeaderBar extends ConsumerWidget {
  const HeaderBar({super.key});

  Future<void> _openAddRunnerDialog(BuildContext context, WidgetRef ref) async {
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

    final dockerColor = state.dockerAvailable
        ? const Color(0xFF22C55E)
        : const Color(0xFFEF4444);
    final dockerLabel = state.dockerAvailable
        ? 'Docker ${state.dockerVersion ?? 'ready'}'
        : 'Docker Offline';

    return ColoredBox(
      color: const Color(0xFF111827),
      child: Padding(
        padding: const .symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            const Icon(
              Icons.rocket_launch_rounded,
              color: Color(0xFF38BDF8),
              size: 22,
            ),
            const SizedBox(width: 10),
            const Text(
              'Kickstarter',
              style: TextStyle(
                fontSize: 18,
                fontWeight: .w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 12),
            _StatusPill(
              color: dockerColor,
              label: dockerLabel,
            ),
            const SizedBox(width: 8),
            _StatusPill(
              color: const Color(0xFF38BDF8),
              label: '${state.runningCount}/${state.services.length} running',
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Yenile & Docker senkronla',
              onPressed: notifier.reloadAll,
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
            const SizedBox(width: 6),
            OutlinedButton.icon(
              onPressed: notifier.pickAndAddWorkers,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Worker Ekle'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => _openAddRunnerDialog(context, ref),
              icon: const Icon(Icons.view_in_ar_rounded, size: 16),
              label: const Text('Runner Ekle'),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: state.launchAgentInstalled
                  ? 'LaunchAgent aktif (kaldırmak için tıkla)'
                  : 'Login’de otomatik aç (LaunchAgent kur)',
              onPressed: state.busyAgent
                  ? null
                  : () async {
                      final msg = await notifier.toggleLaunchAgent();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(msg)),
                        );
                      }
                    },
              icon: Icon(
                state.launchAgentInstalled
                    ? Icons.power_settings_new_rounded
                    : Icons.power_off_rounded,
                size: 18,
                color: state.launchAgentInstalled
                    ? const Color(0xFF22C55E)
                    : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.color,
    required this.label,
  });

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: .circular(999),
        border: .all(color: color.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const .symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: .min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: color, shape: .circle),
              child: const SizedBox(width: 7, height: 7),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: .w600,
                color: color,
                fontFamily: 'Menlo',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

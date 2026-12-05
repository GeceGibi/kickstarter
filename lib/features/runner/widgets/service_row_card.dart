part of 'widgets.dart';

/// Formats an uptime [Duration] into a concise `02h 14m 08s` string.
String formatUptime(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);
  if (hours > 0) {
    return '${hours}h ${minutes.toString().padLeft(2, '0')}m ${seconds.toString().padLeft(2, '0')}s';
  }
  if (minutes > 0) {
    return '${minutes}m ${seconds.toString().padLeft(2, '0')}s';
  }
  return '${seconds}s';
}

/// Pulse-style row card for host workers, containerized sandbox workers, and isolated Docker runners.
final class ServiceRowCard extends StatelessWidget {
  const ServiceRowCard({
    required this.item,
    required this.isSelected,
    required this.onSelect,
    required this.onStart,
    required this.onStop,
    required this.onRestart,
    required this.onRemove,
    this.onUpdateWorker,
    this.onEditRunner,
    this.onPullDocker,
    super.key,
  });

  final ServiceItem item;
  final bool isSelected;
  final VoidCallback onSelect;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onRestart;
  final VoidCallback onRemove;
  final ValueChanged<WorkerSettingsResult>? onUpdateWorker;
  final ValueChanged<RunnerConfig>? onEditRunner;
  final VoidCallback? onPullDocker;

  Future<void> _openWorkerSettings(BuildContext context) async {
    final result = await showDialog<WorkerSettingsResult>(
      context: context,
      builder: (_) => WorkerSettingsDialog(item: item),
    );
    if (result != null) {
      onUpdateWorker?.call(result);
    }
  }

  Future<void> _openRunnerEdit(BuildContext context) async {
    final cfg = item.runnerConfig;
    if (cfg == null) return;
    final result = await showDialog<RunnerConfig>(
      context: context,
      builder: (_) => AddRunnerDialog(existing: cfg),
    );
    if (result != null) {
      onEditRunner?.call(result);
    }
  }

  Future<void> _confirmRemove(BuildContext context) async {
    final title = item.isRunner
        ? 'Runner Silinsin mi?'
        : 'Worker Kaldırılsın mı?';
    final content = item.isHostRunner
        ? '${item.name} host runner’ı GitHub’dan ayrılıp çalışma dizini silinecek.'
        : item.isRunner
        ? '${item.name} containerları ve volume’ları tamamen silinecek.'
        : item.isContainerizedWorker
        ? '${item.name} sandbox container’ı kaldırılacak ve listeden çıkarılacak (kaynak dosyalar silinmez).'
        : '${item.name} listeden çıkarılacak (dosya diskten silinmez).';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111827),
        shape: RoundedRectangleBorder(
          borderRadius: .circular(12),
          side: const BorderSide(color: Color(0xFF1E293B)),
        ),
        title: Text(
          title,
          style: const TextStyle(fontSize: 15, fontWeight: .w600),
        ),
        content: Text(
          content,
          style: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('İptal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      onRemove();
    }
  }

  @override
  Widget build(BuildContext context) {
    final (badgeColor, badgeText) = switch (item.status) {
      .running => (const Color(0xFF22C55E), 'Running'),
      .starting => (const Color(0xFF38BDF8), 'Starting...'),
      .restarting => (const Color(0xFFF59E0B), 'Restarting'),
      .stopped => (const Color(0xFF64748B), 'Stopped'),
      .error => (const Color(0xFFEF4444), 'Error'),
      .missing => (const Color(0xFFEF4444), 'Missing File'),
    };

    final kindColor = item.isHostRunner
        ? const Color(0xFFF59E0B)
        : item.isRunner
        ? const Color(0xFF38BDF8)
        : item.isContainerizedWorker
        ? const Color(0xFF10B981)
        : const Color(0xFFA78BFA);

    final isActive =
        item.status == .running ||
        item.status == .restarting ||
        item.status == .starting;
    final showUptime = item.status == .running && item.startedAt != null;

    return Material(
      color: isSelected ? const Color(0xFF1E293B) : const Color(0xFF152033),
      shape: RoundedRectangleBorder(
        borderRadius: .circular(10),
        side: BorderSide(
          color: isSelected
              ? const Color(0xFF38BDF8)
              : const Color(0xFF1E293B),
        ),
      ),
      clipBehavior: .antiAlias,
      child: InkWell(
        onTap: onSelect,
        hoverColor: const Color(0xFF1E293B).withValues(alpha: 0.5),
        child: Padding(
          padding: const .symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              if (item.busy)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: badgeColor,
                    shape: .circle,
                  ),
                  child: const SizedBox(width: 10, height: 10),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Row(
                      children: [
                        _MiniTag(
                          label: item.badgeLabel,
                          color: kindColor,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            item.name,
                            overflow: .ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: .w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _MiniTag(label: badgeText, color: badgeColor),
                        if (showUptime) ...[
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.schedule_rounded,
                            size: 13,
                            color: Color(0xFF94A3B8),
                          ),
                          const SizedBox(width: 4),
                          _LiveUptimeText(startedAt: item.startedAt!),
                        ],
                        if (item.cpuPercent != null &&
                            item.memoryUsage != null) ...[
                          const SizedBox(width: 10),
                          Text(
                            'CPU ${item.cpuPercent}  •  RAM ${item.memoryUsage}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF38BDF8),
                              fontFamily: 'Menlo',
                            ),
                          ),
                        ],
                        if (item.restartCount > 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            '↻ ${item.restartCount}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.subtitle,
                      overflow: .ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF64748B),
                        fontFamily: 'Menlo',
                      ),
                    ),
                    if (item.isWorker &&
                        (item.args.isNotEmpty ||
                            item.env.isNotEmpty ||
                            item.isContainerizedWorker)) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final arg in item.args)
                            _ArgChip(text: arg, color: const Color(0xFF38BDF8)),
                          if (item.env.isNotEmpty)
                            _ArgChip(
                              text: 'ENV (${item.env.length})',
                              color: const Color(0xFFA78BFA),
                            ),
                          if (item.isContainerizedWorker)
                            _ArgChip(
                              text:
                                  'EGRESS (${item.containerConfig.policy.allowedTargets.length})',
                              color: const Color(0xFF10B981),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (item.runsInDocker)
                IconButton(
                  tooltip: 'Pull / Rebuild & Güncelle',
                  onPressed: item.busy ? null : onPullDocker,
                  icon: Icon(
                    Icons.system_update_alt_rounded,
                    size: 18,
                    color: item.isContainerizedWorker
                        ? const Color(0xFF10B981)
                        : const Color(0xFF38BDF8),
                  ),
                ),
              if (item.isRunner)
                IconButton(
                  tooltip: 'Runner Düzenle',
                  onPressed: item.busy ? null : () => _openRunnerEdit(context),
                  icon: const Icon(
                    Icons.tune_rounded,
                    size: 18,
                    color: Color(0xFF94A3B8),
                  ),
                )
              else
                OutlinedButton.icon(
                  onPressed: item.busy
                      ? null
                      : () => _openWorkerSettings(context),
                  style: OutlinedButton.styleFrom(
                    visualDensity: .compact,
                    padding: const .symmetric(horizontal: 10, vertical: 6),
                    side: BorderSide(
                      color: item.isContainerizedWorker
                          ? const Color(0xFF10B981).withValues(alpha: 0.5)
                          : (item.args.isNotEmpty || item.env.isNotEmpty)
                          ? const Color(0xFFA78BFA).withValues(alpha: 0.5)
                          : const Color(0xFF334155),
                    ),
                  ),
                  icon: Icon(
                    Icons.tune_rounded,
                    size: 14,
                    color: item.isContainerizedWorker
                        ? const Color(0xFF10B981)
                        : const Color(0xFFA78BFA),
                  ),
                  label: const Text(
                    'Ayarlar',
                    style: TextStyle(fontSize: 12, color: Color(0xFFE2E8F0)),
                  ),
                ),
              const SizedBox(width: 4),
              if (isActive)
                IconButton(
                  tooltip: 'Durdur',
                  onPressed: item.busy ? null : onStop,
                  icon: const Icon(
                    Icons.stop_circle_outlined,
                    color: Color(0xFFF87171),
                  ),
                )
              else
                IconButton(
                  tooltip: 'Başlat',
                  onPressed: item.busy ? null : onStart,
                  icon: const Icon(
                    Icons.play_circle_outline_rounded,
                    color: Color(0xFF4ADE80),
                  ),
                ),
              IconButton(
                tooltip: 'Yeniden Başlat',
                onPressed: item.busy ? null : onRestart,
                icon: const Icon(
                  Icons.restart_alt_rounded,
                  color: Color(0xFF94A3B8),
                  size: 20,
                ),
              ),
              IconButton(
                tooltip: 'Sil',
                onPressed: item.busy ? null : () => _confirmRemove(context),
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: Color(0xFF64748B),
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: .circular(6),
      ),
      child: Padding(
        padding: const .symmetric(horizontal: 7, vertical: 2),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: .w700,
            color: color,
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }
}

final class _ArgChip extends StatelessWidget {
  const _ArgChip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: .circular(4),
        border: .all(color: const Color(0xFF334155)),
      ),
      child: Padding(
        padding: const .symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            color: color,
            fontFamily: 'Menlo',
          ),
        ),
      ),
    );
  }
}

/// Self-ticking uptime label so 1-second updates stay isolated from the rest of the UI tree.
final class _LiveUptimeText extends StatefulWidget {
  const _LiveUptimeText({required this.startedAt});

  final DateTime startedAt;

  @override
  State<_LiveUptimeText> createState() => _LiveUptimeTextState();
}

final class _LiveUptimeTextState extends State<_LiveUptimeText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final diff = DateTime.now().difference(widget.startedAt);
    final safe = diff.isNegative ? Duration.zero : diff;
    return Text(
      formatUptime(safe),
      style: const TextStyle(
        fontSize: 12,
        color: Color(0xFF94A3B8),
        fontFamily: 'Menlo',
      ),
    );
  }
}

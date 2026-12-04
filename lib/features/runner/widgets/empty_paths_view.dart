part of 'widgets.dart';

/// Empty state widget displayed when no workers or Docker runners are configured.
final class EmptyPathsView extends StatelessWidget {
  const EmptyPathsView({
    required this.onAddWorker,
    required this.onAddRunner,
    super.key,
  });

  final VoidCallback onAddWorker;
  final VoidCallback onAddRunner;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: .min,
        children: [
          const Icon(
            Icons.view_in_ar_rounded,
            size: 48,
            color: Color(0xFF475569),
          ),
          const SizedBox(height: 12),
          const Text(
            'Henüz servis yok',
            style: TextStyle(
              fontSize: 16,
              fontWeight: .w600,
              color: Color(0xFFE2E8F0),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Lokal worker scripti (opsiyonel Container sandbox) veya izole Docker Runner ekle.',
            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisSize: .min,
            children: [
              OutlinedButton.icon(
                onPressed: onAddWorker,
                icon: const Icon(Icons.folder_open_rounded, size: 17),
                label: const Text('Worker Ekle'),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: onAddRunner,
                icon: const Icon(Icons.view_in_ar_rounded, size: 17),
                label: const Text('Runner Ekle'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

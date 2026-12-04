part of 'widgets.dart';

/// Side panel displaying live stdout/stderr or Docker container logs with search filter.
final class LogViewerPanel extends StatefulWidget {
  const LogViewerPanel({
    required this.item,
    required this.onClear,
    required this.onClose,
    super.key,
  });

  final ServiceItem item;
  final VoidCallback onClear;
  final VoidCallback onClose;

  @override
  State<LogViewerPanel> createState() => _LogViewerPanelState();
}

final class _LogViewerPanelState extends State<LogViewerPanel> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final filtered = _query.isEmpty
        ? item.logs
        : item.logs
              .where((l) => l.toLowerCase().contains(_query.toLowerCase()))
              .toList(growable: false);
    final emptyMessage = item.logs.isEmpty
        ? 'Henüz log çıktısı yok.'
        : 'Eşleşen satır yok.';

    return ColoredBox(
      color: const Color(0xFF0B1120),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          ColoredBox(
            color: const Color(0xFF111827),
            child: Padding(
              padding: const .symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    item.runsInDocker
                        ? Icons.view_in_ar_rounded
                        : Icons.terminal_rounded,
                    size: 16,
                    color: item.isContainerizedWorker
                        ? const Color(0xFF10B981)
                        : const Color(0xFF38BDF8),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Logs: ${item.name}',
                      overflow: .ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: .w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 160,
                    height: 28,
                    child: TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v.trim()),
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'Menlo',
                        color: Colors.white,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Filtrele...',
                        hintStyle: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF64748B),
                        ),
                        contentPadding: const .symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(
                          borderRadius: .circular(6),
                          borderSide: const BorderSide(
                            color: Color(0xFF334155),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: .circular(6),
                          borderSide: const BorderSide(
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Logları kopyala',
                    onPressed: filtered.isEmpty
                        ? null
                        : () {
                            Clipboard.setData(
                              ClipboardData(text: filtered.join('\n')),
                            );
                          },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                  ),
                  IconButton(
                    tooltip: 'Logları temizle',
                    onPressed: widget.onClear,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Kapat',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, color: Color(0xFF1E293B)),
          Expanded(
            child: filtered.isEmpty
                ? Padding(
                    padding: const .all(14),
                    child: Text(
                      emptyMessage,
                      style: const TextStyle(
                        fontFamily: 'Menlo',
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  )
                : SelectionArea(
                    child: ListView.builder(
                      reverse: true,
                      padding: const .all(14),
                      itemCount: filtered.length,
                      itemBuilder: (_, index) {
                        final line = filtered[filtered.length - 1 - index];
                        return Text(
                          line,
                          style: const TextStyle(
                            fontFamily: 'Menlo',
                            fontSize: 12,
                            height: 1.45,
                            color: Color(0xFFE2E8F0),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

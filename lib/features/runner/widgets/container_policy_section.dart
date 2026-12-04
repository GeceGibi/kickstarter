part of 'widgets.dart';

/// Shared network egress allowlist, host-access opt-in, and resource policy widget
/// reused by both [WorkerSettingsDialog] and [AddRunnerDialog].
final class ContainerPolicySection extends StatefulWidget {
  const ContainerPolicySection({
    required this.policy,
    required this.onChanged,
    this.showShmSize = true,
    this.autoIncludedTarget,
    super.key,
  });

  final ContainerPolicy policy;
  final ValueChanged<ContainerPolicy> onChanged;
  final bool showShmSize;
  final String? autoIncludedTarget;

  @override
  State<ContainerPolicySection> createState() => _ContainerPolicySectionState();
}

final class _ContainerPolicySectionState extends State<ContainerPolicySection> {
  final TextEditingController _targetController = TextEditingController();
  late final TextEditingController _memoryController;
  late final TextEditingController _shmController;
  String? _targetError;

  @override
  void initState() {
    super.initState();
    _memoryController = TextEditingController(text: widget.policy.memoryLimit);
    _shmController = TextEditingController(text: widget.policy.shmSize);
  }

  @override
  void dispose() {
    _targetController.dispose();
    _memoryController.dispose();
    _shmController.dispose();
    super.dispose();
  }

  void _togglePreset(String target) {
    final next = List<String>.of(widget.policy.allowedTargets);
    if (next.contains(target)) {
      next.remove(target);
    } else {
      next.add(target);
    }
    widget.onChanged(widget.policy.copyWith(allowedTargets: next));
  }

  void _addCustomTarget() {
    final raw = _targetController.text.trim();
    if (raw.isEmpty) return;
    if (!ContainerPolicy.isValidTarget(raw)) {
      setState(
        () => _targetError = 'Geçerli IPv4:port girin (örn. 100.80.71.16:5432).',
      );
      return;
    }
    setState(() => _targetError = null);
    if (!widget.policy.allowedTargets.contains(raw)) {
      widget.onChanged(
        widget.policy.copyWith(
          allowedTargets: [...widget.policy.allowedTargets, raw],
        ),
      );
    }
    _targetController.clear();
  }

  void _removeTarget(String target) {
    final next = widget.policy.allowedTargets
        .where((t) => t != target)
        .toList(growable: false);
    widget.onChanged(widget.policy.copyWith(allowedTargets: next));
  }

  @override
  Widget build(BuildContext context) {
    final policy = widget.policy;
    final autoTarget = widget.autoIncludedTarget?.trim();

    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF0B1220),
        borderRadius: .circular(10),
        border: .all(color: const Color(0xFF1E293B)),
      ),
      child: Padding(
        padding: const .all(12),
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 16,
                  color: Color(0xFF10B981),
                ),
                SizedBox(width: 6),
                Text(
                  'Ağ İzolasyonu & Egress İzni',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: .w600,
                    color: Color(0xFFE2E8F0),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Public internet açık (GitHub, PyPI, scraping). Tüm iç/Tailscale/LAN ağları varsayılan bloklu — yalnızca aşağıda izin verilen hedefler açılır.',
              style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 10),
            const _FieldLabel('İzin Verilen İç Hedefler (hızlı seç)'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in ContainerPolicy.presetTargets)
                  FilterChip(
                    visualDensity: .compact,
                    selected:
                        policy.allowedTargets.contains(preset.target) ||
                        autoTarget == preset.target,
                    backgroundColor: const Color(0xFF0F172A),
                    selectedColor: const Color(0xFF10B981).withValues(
                      alpha: 0.18,
                    ),
                    checkmarkColor: const Color(0xFF10B981),
                    side: BorderSide(
                      color:
                          (policy.allowedTargets.contains(preset.target) ||
                              autoTarget == preset.target)
                          ? const Color(0xFF10B981).withValues(alpha: 0.6)
                          : const Color(0xFF334155),
                    ),
                    label: Text(
                      '${preset.label} (${preset.target.split(':').last})',
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'Menlo',
                        color: Color(0xFFE2E8F0),
                      ),
                    ),
                    onSelected: autoTarget == preset.target
                        ? null
                        : (_) => _togglePreset(preset.target),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            const _FieldLabel('Özel İç Hedef Ekle (IP:port)'),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _targetController,
                    style: _monoStyle,
                    decoration: _decoration('örn. 100.80.71.16:6379'),
                    onSubmitted: (_) => _addCustomTarget(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: _addCustomTarget,
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('Ekle'),
                ),
              ],
            ),
            if (_targetError != null) ...[
              const SizedBox(height: 4),
              Text(
                _targetError!,
                style: const TextStyle(fontSize: 11, color: Color(0xFFF87171)),
              ),
            ],
            if (policy.allowedTargets.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final target in policy.allowedTargets)
                    InputChip(
                      visualDensity: .compact,
                      backgroundColor: const Color(0xFF152033),
                      side: BorderSide(
                        color: const Color(0xFF10B981).withValues(alpha: 0.5),
                      ),
                      deleteIconColor: const Color(0xFF94A3B8),
                      label: Text(
                        target,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'Menlo',
                          color: Color(0xFF34D399),
                        ),
                      ),
                      onDeleted: () => _removeTarget(target),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: .zero,
              dense: true,
              title: const Text(
                'Host Erişimi (Mac Mini / host.docker.internal)',
                style: TextStyle(fontSize: 12, color: Color(0xFFE2E8F0)),
              ),
              subtitle: const Text(
                'Varsayılan kapalı • Yalnızca Mac Mini’deki lokal servislere erişecekse aç',
                style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
              value: policy.allowHostAccess,
              onChanged: (v) =>
                  widget.onChanged(policy.copyWith(allowHostAccess: v)),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: .stretch,
                    children: [
                      const _FieldLabel('RAM Limiti (opsiyonel)'),
                      TextField(
                        controller: _memoryController,
                        style: _monoStyle,
                        decoration: _decoration('1g'),
                        onChanged: (v) => widget.onChanged(
                          policy.copyWith(memoryLimit: v.trim()),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.showShmSize) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .stretch,
                      children: [
                        const _FieldLabel('SHM Size (Chromium: 256m)'),
                        TextField(
                          controller: _shmController,
                          style: _monoStyle,
                          decoration: _decoration('256m'),
                          onChanged: (v) => widget.onChanged(
                            policy.copyWith(shmSize: v.trim()),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  TextStyle get _monoStyle => const TextStyle(
    fontSize: 12,
    fontFamily: 'Menlo',
    color: Colors.white,
  );

  InputDecoration _decoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
    isDense: true,
    filled: true,
    fillColor: const Color(0xFF0F172A),
    border: OutlineInputBorder(
      borderRadius: .circular(8),
      borderSide: const BorderSide(color: Color(0xFF334155)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: .circular(8),
      borderSide: const BorderSide(color: Color(0xFF334155)),
    ),
  );
}

part of 'widgets.dart';

/// Dialog for creating or editing a GitHub Actions runner (isolated Docker DinD container or native macOS host).
final class AddRunnerDialog extends StatefulWidget {
  const AddRunnerDialog({this.existing, super.key});

  final RunnerConfig? existing;

  @override
  State<AddRunnerDialog> createState() => _AddRunnerDialogState();
}

final class _AddRunnerDialogState extends State<AddRunnerDialog> {
  static const _defaultContainerLabels = 'self-hosted,linux,x64';
  static const _defaultHostLabels = 'self-hosted,macOS,ARM64';

  late final TextEditingController _nameController;
  late final TextEditingController _targetController;
  late final TextEditingController _tokenController;
  late final TextEditingController _labelsController;
  late final TextEditingController _registryController;

  late RunnerScope _scope;
  late bool _containerized;
  late bool _ephemeral;
  late ContainerPolicy _policy;
  bool _obscureToken = true;
  String? _error;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _containerized = e?.containerized ?? true;
    _nameController = TextEditingController(text: e?.name ?? '');
    _targetController = TextEditingController(text: e?.target ?? '');
    _tokenController = TextEditingController();
    _labelsController = TextEditingController(
      text: e?.labels ??
          (_containerized ? _defaultContainerLabels : _defaultHostLabels),
    );
    _registryController = TextEditingController(
      text: e?.registry ?? '',
    );
    _scope = e?.scope ?? .org;
    _ephemeral = e?.ephemeral ?? true;
    _policy = e?.policy ?? const ContainerPolicy();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _targetController.dispose();
    _tokenController.dispose();
    _labelsController.dispose();
    _registryController.dispose();
    super.dispose();
  }

  void _toggleContainerized(bool value) {
    setState(() {
      _containerized = value;
      final curLabels = _labelsController.text.trim();
      if (value &&
          (curLabels.isEmpty || curLabels == _defaultHostLabels)) {
        _labelsController.text = _defaultContainerLabels;
      } else if (!value &&
          (curLabels.isEmpty || curLabels == _defaultContainerLabels)) {
        _labelsController.text = _defaultHostLabels;
      }
    });
  }

  void _submit() {
    final name = RunnerConfig.sanitizeName(_nameController.text);
    final target = _targetController.text.trim();
    final token = _tokenController.text.trim();
    final labels = _labelsController.text.trim();
    final registry = _registryController.text.trim();

    if (name.isEmpty) {
      setState(() => _error = 'Runner adı zorunlu (harf/rakam/-).');
      return;
    }
    if (target.isEmpty) {
      setState(
        () => _error = _scope == .org
            ? 'GitHub Organization adı zorunlu.'
            : 'GitHub Repo URL zorunlu.',
      );
      return;
    }
    if (!_isEditing && token.isEmpty) {
      setState(() => _error = 'GitHub Token (Fine-grained PAT) zorunlu.');
      return;
    }
    if (_containerized && !ContainerPolicy.isValidSize(_policy.memoryLimit)) {
      setState(() => _error = 'Geçersiz RAM limiti (örn. 2g, 4g).');
      return;
    }

    final fallbackLabels = _containerized
        ? _defaultContainerLabels
        : _defaultHostLabels;

    Navigator.of(context).pop(
      RunnerConfig(
        name: name,
        scope: _scope,
        target: target,
        token: token,
        labels: labels.isEmpty ? fallbackLabels : labels,
        registry: _containerized ? registry : '',
        containerized: _containerized,
        ephemeral: _ephemeral,
        policy: _containerized ? _policy : const ContainerPolicy(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final registryTarget = _registryController.text
        .trim()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceAll(RegExp(r'/+$'), '');

    return AlertDialog(
      backgroundColor: const Color(0xFF111827),
      shape: RoundedRectangleBorder(
        borderRadius: .circular(12),
        side: const BorderSide(color: Color(0xFF1E293B)),
      ),
      title: Row(
        children: [
          Icon(
            _containerized
                ? Icons.view_in_ar_rounded
                : Icons.laptop_mac_rounded,
            size: 20,
            color: _containerized
                ? const Color(0xFF38BDF8)
                : const Color(0xFFF59E0B),
          ),
          const SizedBox(width: 8),
          Text(
            _isEditing ? 'Runner Düzenle' : 'GitHub Actions Runner Ekle',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: .w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            children: [
              const _FieldLabel('Runner Adı'),
              TextField(
                controller: _nameController,
                enabled: !_isEditing,
                style: _monoInputStyle,
                decoration: _inputDecoration('örn. mobile-ios-runner'),
              ),
              const SizedBox(height: 12),
              const _FieldLabel('Scope'),
              SegmentedButton<RunnerScope>(
                segments: const [
                  ButtonSegment(
                    value: .org,
                    label: Text('Organization'),
                    icon: Icon(Icons.corporate_fare_rounded, size: 16),
                  ),
                  ButtonSegment(
                    value: .repo,
                    label: Text('Repository'),
                    icon: Icon(Icons.source_rounded, size: 16),
                  ),
                ],
                selected: {_scope},
                onSelectionChanged: (set) {
                  setState(() => _scope = set.first);
                },
              ),
              const SizedBox(height: 12),
              _FieldLabel(
                _scope == .org ? 'Organization Adı' : 'Repository URL',
              ),
              TextField(
                controller: _targetController,
                style: _monoInputStyle,
                decoration: _inputDecoration(
                  _scope == .org
                      ? 'örn. my-org'
                      : 'https://github.com/org/repo',
                ),
              ),
              const SizedBox(height: 12),
              _FieldLabel(
                _isEditing
                    ? 'GitHub Token (boş bırakırsan mevcut kalır)'
                    : 'GitHub Token (Fine-grained PAT)',
              ),
              TextField(
                controller: _tokenController,
                obscureText: _obscureToken,
                style: _monoInputStyle,
                decoration: _inputDecoration('github_pat_...').copyWith(
                  suffixIcon: IconButton(
                    onPressed: () =>
                        setState(() => _obscureToken = !_obscureToken),
                    icon: Icon(
                      _obscureToken
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: const Color(0xFF94A3B8),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: .circular(8),
                  border: .all(
                    color: _containerized
                        ? const Color(0xFF38BDF8).withValues(alpha: 0.4)
                        : const Color(0xFFF59E0B).withValues(alpha: 0.4),
                  ),
                ),
                child: SwitchListTile(
                  contentPadding: const .symmetric(horizontal: 12, vertical: 2),
                  dense: true,
                  title: const Text(
                    'Container içinde çalıştır (İzole DinD)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: .w600,
                      color: Color(0xFFE2E8F0),
                    ),
                  ),
                  subtitle: Text(
                    _containerized
                        ? 'İzole Linux Docker-in-Docker + egress firewall (host erişimi kapalı)'
                        : 'Native macOS host üzerinde çalışır (Xcode / iOS / Android / Flutter build)',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                  value: _containerized,
                  onChanged: _toggleContainerized,
                ),
              ),
              const SizedBox(height: 12),
              if (_containerized)
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: .stretch,
                        children: [
                          const _FieldLabel('Labels'),
                          TextField(
                            controller: _labelsController,
                            style: _monoInputStyle,
                            decoration: _inputDecoration(_defaultContainerLabels),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: .stretch,
                        children: [
                          const _FieldLabel('Private Registry (otomatik izinli)'),
                          TextField(
                            controller: _registryController,
                            style: _monoInputStyle,
                            onChanged: (_) => setState(() {}),
                            decoration: _inputDecoration('100.x.x.x:5000'),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              else ...[
                const _FieldLabel('Labels'),
                TextField(
                  controller: _labelsController,
                  style: _monoInputStyle,
                  decoration: _inputDecoration(_defaultHostLabels),
                ),
              ],
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: .zero,
                dense: true,
                title: const Text(
                  'Ephemeral (her job sonrası sıfırlanır)',
                  style: TextStyle(fontSize: 13, color: Color(0xFFE2E8F0)),
                ),
                subtitle: Text(
                  _containerized
                      ? 'Her job sonrası temiz container state ile yeniden register olur'
                      : 'Her job sonrası çalışma dizini silinir, aynı PAT ile baştan register olur',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF64748B),
                  ),
                ),
                value: _ephemeral,
                onChanged: (v) => setState(() => _ephemeral = v),
              ),
              if (_containerized) ...[
                const SizedBox(height: 10),
                ContainerPolicySection(
                  policy: _policy,
                  showShmSize: false,
                  autoIncludedTarget:
                      ContainerPolicy.isValidTarget(registryTarget)
                      ? registryTarget
                      : null,
                  onChanged: (next) => setState(() => _policy = next),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFF87171),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('İptal'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(_isEditing ? 'Kaydet' : 'Oluştur & Başlat'),
        ),
      ],
    );
  }

  TextStyle get _monoInputStyle => const TextStyle(
    fontSize: 13,
    fontFamily: 'Menlo',
    color: Colors.white,
  );

  InputDecoration _inputDecoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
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

final class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const .only(bottom: 5),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: .w500,
          color: Color(0xFF94A3B8),
        ),
      ),
    );
  }
}

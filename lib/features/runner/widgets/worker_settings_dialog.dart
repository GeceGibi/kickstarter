part of 'widgets.dart';

/// Result returned by [WorkerSettingsDialog].
final class WorkerSettingsResult {
  const WorkerSettingsResult({
    required this.displayName,
    required this.args,
    required this.env,
    required this.restartDelaySeconds,
    required this.containerConfig,
  });

  final String? displayName;
  final List<String> args;
  final Map<String, String> env;
  final int restartDelaySeconds;
  final WorkerContainerConfig containerConfig;
}

/// Dialog for configuring a worker's display name, args, env vars, auto-restart delay,
/// and optional isolated Docker container sandbox settings.
final class WorkerSettingsDialog extends StatefulWidget {
  const WorkerSettingsDialog({required this.item, super.key});

  final ServiceItem item;

  @override
  State<WorkerSettingsDialog> createState() => _WorkerSettingsDialogState();
}

final class _WorkerSettingsDialogState extends State<WorkerSettingsDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _argController;
  late final TextEditingController _envController;
  late final TextEditingController _restartDelayController;
  late final TextEditingController _customImageController;
  late final List<String> _args;
  late WorkerContainerConfig _containerConfig;
  final FocusNode _argFocus = FocusNode();
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.item.displayName ?? '',
    );
    _argController = TextEditingController();
    _envController = TextEditingController(
      text: widget.item.env.entries
          .map((e) => '${e.key}=${e.value}')
          .join('\n'),
    );
    _restartDelayController = TextEditingController(
      text: '${widget.item.restartDelaySeconds}',
    );
    _containerConfig = widget.item.containerConfig;
    _customImageController = TextEditingController(
      text: _containerConfig.customImage,
    );
    _args = List<String>.of(widget.item.args);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _argController.dispose();
    _envController.dispose();
    _restartDelayController.dispose();
    _customImageController.dispose();
    _argFocus.dispose();
    super.dispose();
  }

  void _addCurrentArg() {
    final raw = _argController.text.trim();
    if (raw.isEmpty) return;
    final parts = _splitShellArgs(raw);
    if (parts.isEmpty) return;
    setState(() {
      _args.addAll(parts);
      _argController.clear();
    });
    _argFocus.requestFocus();
  }

  List<String> _splitShellArgs(String input) {
    final result = <String>[];
    final current = StringBuffer();
    String? quote;

    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (quote != null) {
        if (char == quote) {
          quote = null;
        } else {
          current.write(char);
        }
      } else if (char == '"' || char == "'") {
        quote = char;
      } else if (char == ' ' || char == '\t') {
        if (current.isNotEmpty) {
          result.add(current.toString());
          current.clear();
        }
      } else {
        current.write(char);
      }
    }
    if (current.isNotEmpty) {
      result.add(current.toString());
    }
    return result;
  }

  Map<String, String> _parseEnv(String raw) {
    final map = <String, String>{};
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      final key = trimmed.substring(0, eq).trim();
      final val = trimmed.substring(eq + 1).trim();
      if (key.isNotEmpty) {
        map[key] = val;
      }
    }
    return map;
  }

  void _save() {
    if (_argController.text.trim().isNotEmpty) {
      _addCurrentArg();
    }

    final finalContainerCfg = _containerConfig.copyWith(
      customImage: _customImageController.text.trim(),
    );

    if (finalContainerCfg.enabled) {
      if (finalContainerCfg.runtime == .custom &&
          !WorkerContainerConfig.isValidCustomImage(
            finalContainerCfg.customImage,
          )) {
        setState(() => _error = 'Geçerli bir custom Docker image girin.');
        return;
      }
      if (!ContainerPolicy.isValidSize(finalContainerCfg.policy.memoryLimit)) {
        setState(() => _error = 'Geçersiz RAM limiti (örn. 512m, 1g).');
        return;
      }
      if (!ContainerPolicy.isValidSize(finalContainerCfg.policy.shmSize)) {
        setState(() => _error = 'Geçersiz SHM boyutu (örn. 256m).');
        return;
      }
    }

    final delay = int.tryParse(_restartDelayController.text.trim()) ?? 10;
    Navigator.of(context).pop(
      WorkerSettingsResult(
        displayName: _nameController.text.trim().isEmpty
            ? null
            : _nameController.text.trim(),
        args: _args,
        env: _parseEnv(_envController.text),
        restartDelaySeconds: delay.clamp(0, 3600),
        containerConfig: finalContainerCfg,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF111827),
      shape: RoundedRectangleBorder(
        borderRadius: .circular(12),
        side: const BorderSide(color: Color(0xFF1E293B)),
      ),
      title: Column(
        crossAxisAlignment: .start,
        children: [
          const Text(
            'Worker Ayarları',
            style: TextStyle(
              fontSize: 16,
              fontWeight: .w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.item.path,
            overflow: .ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontFamily: 'Menlo',
              color: Color(0xFF94A3B8),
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
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: .stretch,
                      children: [
                        const _FieldLabel('Görünen Ad (opsiyonel)'),
                        TextField(
                          controller: _nameController,
                          style: _monoStyle,
                          decoration: _decoration('örn. akaryakit-worker'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: .stretch,
                      children: [
                        const _FieldLabel('Auto-Restart (sn, 0=kapalı)'),
                        TextField(
                          controller: _restartDelayController,
                          keyboardType: .number,
                          style: _monoStyle,
                          decoration: _decoration('10'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const _FieldLabel('CLI Argümanları'),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _argController,
                      focusNode: _argFocus,
                      style: _monoStyle,
                      decoration: _decoration('örn. --headless false --workers 4'),
                      onSubmitted: (_) => _addCurrentArg(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _addCurrentArg,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Ekle'),
                  ),
                ],
              ),
              if (_args.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < _args.length; i++)
                      InputChip(
                        label: Text(
                          _args[i],
                          style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'Menlo',
                            color: Color(0xFFE2E8F0),
                          ),
                        ),
                        backgroundColor: const Color(0xFF1E293B),
                        side: const BorderSide(color: Color(0xFF334155)),
                        deleteIconColor: const Color(0xFF94A3B8),
                        onDeleted: () => setState(() => _args.removeAt(i)),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              const _FieldLabel('Ortam Değişkenleri (her satırda KEY=VALUE)'),
              TextField(
                controller: _envController,
                maxLines: 4,
                minLines: 3,
                style: _monoStyle,
                decoration: _decoration('API_URL=https://...\nHEADLESS=false'),
              ),
              const SizedBox(height: 12),
              const Divider(height: 1, color: Color(0xFF1E293B)),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: .zero,
                dense: true,
                title: const Text(
                  'Containerized (İzole Docker Sandbox)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: .w600,
                    color: Colors.white,
                  ),
                ),
                subtitle: const Text(
                  'Açılırsa seçilen klasör izole container içinde çalışır; .venv ve ağ erişimi Mac Mini’den ayrılır',
                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
                value: _containerConfig.enabled,
                onChanged: (v) {
                  setState(() {
                    _containerConfig = _containerConfig.copyWith(enabled: v);
                    _error = null;
                  });
                },
              ),
              if (_containerConfig.enabled) ...[
                const SizedBox(height: 10),
                const _FieldLabel('Container Runtime'),
                SegmentedButton<SandboxRuntime>(
                  segments: const [
                    ButtonSegment(
                      value: .python,
                      label: Text('Python API'),
                    ),
                    ButtonSegment(
                      value: .pythonBrowser,
                      label: Text('Python + Chromium'),
                    ),
                    ButtonSegment(
                      value: .custom,
                      label: Text('Custom'),
                    ),
                  ],
                  selected: {_containerConfig.runtime},
                  onSelectionChanged: (set) {
                    setState(() {
                      _containerConfig = _containerConfig.copyWith(
                        runtime: set.first,
                      );
                    });
                  },
                ),
                if (_containerConfig.runtime == .custom) ...[
                  const SizedBox(height: 10),
                  const _FieldLabel('Custom Docker Image'),
                  TextField(
                    controller: _customImageController,
                    style: _monoStyle,
                    decoration: _decoration('örn. node:22-slim'),
                  ),
                ],
                const SizedBox(height: 12),
                ContainerPolicySection(
                  policy: _containerConfig.policy,
                  onChanged: (nextPolicy) {
                    setState(() {
                      _containerConfig = _containerConfig.copyWith(
                        policy: nextPolicy,
                      );
                    });
                  },
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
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
          onPressed: _save,
          child: const Text('Kaydet'),
        ),
      ],
    );
  }

  TextStyle get _monoStyle => const TextStyle(
    fontSize: 12,
    fontFamily: 'Menlo',
    color: Colors.white,
  );

  InputDecoration _decoration(String hint) => InputDecoration(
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

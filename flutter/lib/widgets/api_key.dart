import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../data/app_state.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../services/ai_vision.dart';
import 'common.dart';

/// The API key for the chosen model, with a way to check it. A tick means the provider
/// accepted the key, not just that something was typed.
class ApiKeyField extends StatefulWidget {
  const ApiKeyField({super.key, this.onChanged, this.autofocus = false});

  /// Told whether there's a key each time it changes.
  final ValueChanged<bool>? onChanged;
  final bool autofocus;

  /// Replaced in tests, which have no network.
  @visibleForTesting
  static Future<void> Function(VisionProvider provider, String key)? checkOverride;

  @override
  State<ApiKeyField> createState() => _ApiKeyFieldState();
}

class _ApiKeyFieldState extends State<ApiKeyField> {
  final _key = TextEditingController();
  VisionProvider? _provider;
  bool _obscure = true;
  bool _checking = false;
  bool _passed = false;
  String? _error;

  // Postel: tolerate pasted whitespace and quotes around the key.
  String get _clean => _key.text.trim().replaceAll(RegExp(r'''^["']|["']$'''), '');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = AppScope.of(context).visionProvider;
    if (p != _provider) {
      _provider = p;
      _load(p); // each company's key is kept separately
    }
  }

  Future<void> _load(VisionProvider p) async {
    final k = await AppScope.read(context).keys.read(p.keyName);
    if (!mounted || p != _provider) return;
    setState(() {
      _key.text = k;
      _passed = false;
      _error = null;
    });
    widget.onChanged?.call(k.isNotEmpty);
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _passed = false;
      _error = null;
    });
    final clean = _clean;
    await AppScope.read(context).keys.write(_provider!.keyName, clean);
    if (mounted) widget.onChanged?.call(clean.isNotEmpty);
  }

  Future<void> _check() async {
    final (key, provider) = (_clean, _provider!);
    setState(() {
      _checking = true;
      _error = null;
    });
    String? error;
    try {
      await (ApiKeyField.checkOverride ?? AIVisionService.checkKey)(provider, key);
    } on VisionException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    final same = key == _clean && provider == _provider;
    setState(() {
      _checking = false;
      _passed = error == null && same;
      _error = same ? error : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final provider = AppScope.of(context).visionProvider;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _key,
          autofocus: widget.autofocus,
          obscureText: _obscure,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: provider.keyLabel,
            suffixIcon: IconButton(
              tooltip: _obscure ? 'Show key' : 'Hide key',
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: BlurSwitcher(
                child: FIcon(
                  _obscure ? Symbols.visibility : Symbols.visibility_off,
                  key: ValueKey(_obscure),
                  weight: FontWeight.w500,
                ),
              ),
            ),
          ),
          onChanged: (_) => _save(),
        ),
        const SizedBox(height: S.xs),
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: _passed
                    ? Row(
                        children: [
                          FIcon(Symbols.check, size: 18, color: t.goodText, weight: FontWeight.w600),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text('This key works', style: tt.bodyMedium!.copyWith(color: t.goodText)),
                          ),
                        ],
                      )
                    : Text(
                        _error ?? (_clean.isEmpty ? 'No key yet' : 'Saved, not tested'),
                        style: tt.bodySmall!.copyWith(color: _error == null ? t.muted : t.overText),
                      ),
              ),
            ),
            const SizedBox(width: S.sm),
            TextButton(
              onPressed: _clean.isEmpty || _checking ? null : _check,
              child: Text(_checking ? 'Testing…' : 'Test key'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Makes sure there's a key before someone spends effort on a photo or a description that
/// can't be sent without one. [what] starts the sentence: "Photo estimates".
Future<bool> ensureApiKey(BuildContext context, {required String what}) async {
  final state = AppScope.read(context);
  if ((await state.keys.read(state.visionProvider.keyName)).trim().isNotEmpty) return true;
  if (!context.mounted) return false;
  final added = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: (_) => _KeySheet(what: what),
  );
  return added ?? false;
}

class _KeySheet extends StatefulWidget {
  const _KeySheet({required this.what});
  final String what;

  @override
  State<_KeySheet> createState() => _KeySheetState();
}

class _KeySheetState extends State<_KeySheet> {
  bool _typing = false;
  bool _hasKey = false;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(S.lg, 0, S.lg, S.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenTitle('${widget.what} need an API key', style: tt.headlineSmall),
            const SizedBox(height: S.sm),
            Text(
              'A key from ${AppScope.of(context).visionProvider.displayName} pays for each request on your own '
              'account. It stays on this device. You can change the model in You › Settings.',
              style: tt.bodyMedium!.copyWith(color: t.muted),
            ),
            const SizedBox(height: S.lg),
            if (_typing) ...[
              ApiKeyField(autofocus: true, onChanged: (has) => setState(() => _hasKey = has)),
              const SizedBox(height: S.md),
              FilledButton(onPressed: _hasKey ? () => Navigator.pop(context, true) : null, child: const Text('Done')),
            ] else ...[
              FilledButton(onPressed: () => setState(() => _typing = true), child: const Text('Add key')),
              const SizedBox(height: S.sm),
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
            ],
          ],
        ),
      ),
    );
  }
}

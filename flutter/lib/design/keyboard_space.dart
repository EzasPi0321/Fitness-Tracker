import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'next_field.dart';
import 'tokens.dart';
import 'visible_height_stub.dart' if (dart.library.js_interop) 'visible_height_web.dart';

/// Tells the app how much of it the on-screen keyboard covers.
///
/// Flutter works this out by itself except on a web page where it draws inside an element of its
/// own, as FitTrack does to stay inside the iPhone's safe area: there it always reports no
/// keyboard, so sheets, forms and the food search stayed underneath it.
class KeyboardSpace extends StatefulWidget {
  const KeyboardSpace({super.key, required this.child, this.visibleHeight});
  final Widget child;

  /// How much of the app's height can be seen, or null when nothing covers it. For tests; the web
  /// page reports it otherwise.
  final ValueNotifier<double?>? visibleHeight;

  @override
  State<KeyboardSpace> createState() => _KeyboardSpaceState();
}

class _KeyboardSpaceState extends State<KeyboardSpace> {
  late final ValueNotifier<double?> _visible = widget.visibleHeight ?? pageVisibleHeight();
  double _covered = 0;

  @override
  void initState() {
    super.initState();
    _visible.addListener(_changed);
    FocusManager.instance.addListener(_focusMoved);
  }

  @override
  void dispose() {
    _visible.removeListener(_changed);
    FocusManager.instance.removeListener(_focusMoved);
    super.dispose();
  }

  void _changed() => setState(() {});

  /// An iPhone's number pad has no Next or Done key, so a number field gets its own above it.
  bool _padUp = false;

  void _focusMoved() {
    final field = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();
    final pad = defaultTargetPlatform == TargetPlatform.iOS && field?.keyboardType.index == TextInputType.number.index;
    if (pad == _padUp || !mounted) return;
    setState(() => _padUp = pad);
  }

  /// Scrolls the field being typed in back into view once the page has made room.
  void _revealField() {
    if (!mounted) return;
    final box = FocusManager.instance.primaryFocus?.context;
    if (box == null || box.findAncestorWidgetOfExactType<EditableText>() == null) return;
    final field = box.findRenderObject();
    if (field is! RenderBox || !field.hasSize) return;
    field.showOnScreen(rect: (Offset.zero & field.size).inflate(20), duration: const Duration(milliseconds: 120));
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final visible = _visible.value;
    final keyboard = math.max(
      media.viewInsets.bottom,
      visible == null ? 0.0 : math.max(0.0, media.size.height - visible),
    );
    final bar = _padUp && keyboard > 0;
    final covered = keyboard + (bar ? _NextBar.height : 0);
    if (covered > _covered) WidgetsBinding.instance.addPostFrameCallback((_) => _revealField());
    _covered = covered;
    // The MediaQuery stays in the tree when nothing is covered, so the app below keeps its state.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        MediaQuery(
          data: covered <= media.viewInsets.bottom
              ? media
              : media.copyWith(
                  viewInsets: media.viewInsets.copyWith(bottom: covered),
                  padding: media.padding.copyWith(bottom: 0),
                ),
          child: widget.child,
        ),
        if (bar) Positioned(left: 0, right: 0, bottom: keyboard, height: _NextBar.height, child: const _NextBar()),
      ],
    );
  }
}

/// Next and Done, for the keyboards that have neither.
class _NextBar extends StatelessWidget {
  const _NextBar();
  static const height = 48.0;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    // Part of the field as far as focus goes, so a tap here doesn't count as leaving it.
    return TextFieldTapRegion(
      child: Material(
        color: t.raised,
        shape: Border(top: BorderSide(color: t.border)),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: () => FocusManager.instance.primaryFocus?.unfocus(), child: const Text('Done')),
              const SizedBox(width: S.xs),
              // Always there, so the bar doesn't shift; after the last field it closes the keyboard.
              const FilledButton.tonal(onPressed: nextField, child: Text('Next')),
              const SizedBox(width: S.md),
            ],
          ),
        ),
      ),
    );
  }
}

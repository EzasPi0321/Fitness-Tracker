import 'dart:math' as math;

import 'package:flutter/material.dart';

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
  }

  @override
  void dispose() {
    _visible.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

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
    final covered = visible == null ? 0.0 : math.max(0.0, media.size.height - visible);
    if (covered > _covered) WidgetsBinding.instance.addPostFrameCallback((_) => _revealField());
    _covered = covered;
    // The MediaQuery stays in the tree when nothing is covered, so the app below keeps its state.
    return MediaQuery(
      data: covered <= media.viewInsets.bottom
          ? media
          : media.copyWith(
              viewInsets: media.viewInsets.copyWith(bottom: covered),
              padding: media.padding.copyWith(bottom: 0),
            ),
      child: widget.child,
    );
  }
}

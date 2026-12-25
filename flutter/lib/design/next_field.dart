import 'package:flutter/material.dart';

/// The field after the one being typed in, top to bottom, on the same screen or sheet. Buttons and
/// steppers in between are passed over: Next means the next thing to type.
FocusNode? fieldAfterThisOne() {
  final now = FocusManager.instance.primaryFocus;
  final scope = now?.enclosingScope;
  if (now == null || scope == null || !_isField(now)) return null;
  final fields =
      [
        for (final n in scope.descendants)
          if (n.canRequestFocus && !n.skipTraversal && _isField(n)) n,
      ]..sort((a, b) {
        final dy = a.rect.top - b.rect.top;
        return dy.abs() > 4 ? dy.sign.toInt() : (a.rect.left - b.rect.left).sign.toInt();
      });
  final i = fields.indexOf(now);
  return i < 0 || i + 1 >= fields.length ? null : fields[i + 1];
}

bool _isField(FocusNode n) => n.context?.findAncestorWidgetOfExactType<EditableText>() != null;

/// What the keyboard's Next key does: on to the next field, or away with the keyboard after the last.
void nextField() {
  final next = fieldAfterThisOne();
  next == null ? FocusManager.instance.primaryFocus?.unfocus() : next.requestFocus();
}

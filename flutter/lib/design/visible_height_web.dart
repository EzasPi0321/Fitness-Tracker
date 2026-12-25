import 'dart:js_interop';

import 'package:flutter/foundation.dart';

@JS('fittrackOnVisibleHeight')
external set _onVisibleHeight(JSFunction f);

@JS('fittrackVisibleHeight')
external JSNumber? get _now;

final _height = ValueNotifier<double?>(null);

/// The part of the app above the keyboard, measured by the script in web/index.html.
ValueNotifier<double?> pageVisibleHeight() {
  _onVisibleHeight = ((JSNumber? h) => _height.value = h?.toDartDouble).toJS;
  _height.value = _now?.toDartDouble;
  return _height;
}

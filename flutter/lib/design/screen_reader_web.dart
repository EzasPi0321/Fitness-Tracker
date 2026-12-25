import 'dart:js_interop';

import 'package:flutter/semantics.dart';

@JS('localStorage')
external _Storage get _storage;

extension type _Storage._(JSObject _) implements JSObject {
  external String? getItem(String key);
  external void setItem(String key, String value);
}

const _key = 'fittrack.screenReader';
SemanticsHandle? _handle;

/// A web page can't tell whether a screen reader is on, so Flutter starts with one "Enable
/// accessibility" button. Once it's been pressed on this device, later visits start with it on.
/// It isn't on for everyone: it changes how every text field works.
void rememberScreenReader() {
  try {
    if (_storage.getItem(_key) == 'on') {
      _handle ??= SemanticsBinding.instance.ensureSemantics();
      return;
    }
    SemanticsBinding.instance.addSemanticsEnabledListener(() {
      if (!SemanticsBinding.instance.semanticsEnabled) return;
      try {
        _storage.setItem(_key, 'on');
      } catch (_) {}
    });
  } catch (_) {
    // Storage blocked: the button is there every time.
  }
}

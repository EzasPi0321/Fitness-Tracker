import 'dart:js_interop';

import 'package:shared_preferences/shared_preferences.dart';

import 'storage.dart';

@JS('localStorage')
external _Storage get _raw;

extension type _Storage._(JSObject _) implements JSObject {
  external String? getItem(String key);
}

DocumentStore createStore() => _PrefsStore();

class _PrefsStore implements DocumentStore {
  static const _key = 'fittrack.document.v2';
  static const _damagedKey = 'fittrack.document.damaged';

  @override
  Future<String?> read() async {
    try {
      final saved = (await SharedPreferences.getInstance()).get(_key);
      if (saved is String) return saved;
      // The plugin wraps the text, and calls a wrapper cut short "nothing saved". Passing on what's
      // really there lets the app see it's damaged instead of starting over the top of it.
      return _raw.getItem('flutter.$_key');
    } catch (_) {
      return null; // Storage can be blocked (private window); the app still runs in memory.
    }
  }

  // Browser storage can be full, blocked or cleared: the error goes up, so the app can warn
  // that the change is only in memory.
  @override
  Future<void> write(String json) => _set(_key, json);

  @override
  Future<void> keepDamaged(String raw) => _set(_damagedKey, raw);

  Future<void> _set(String key, String value) async {
    final ok = await (await SharedPreferences.getInstance()).setString(key, value);
    if (!ok) throw StateError('Browser storage refused the write');
  }
}

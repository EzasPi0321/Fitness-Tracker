import 'dart:js_interop';

import 'package:shared_preferences/shared_preferences.dart';

import 'storage.dart';

@JS('localStorage')
external _Storage get _raw;

extension type _Storage._(JSObject _) implements JSObject {
  external String? getItem(String key);
}

@JS('addEventListener')
external void _listen(String type, JSFunction callback);

extension type _StorageEvent._(JSObject _) implements JSObject {
  external String? get key;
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

  // The plugin remembers what it read at the start, so ask it to look again.
  @override
  Future<String?> readShared() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final saved = prefs.get(_key);
      return saved is String ? saved : null;
    } catch (_) {
      return null;
    }
  }

  // The browser sends this to every tab except the one that saved.
  @override
  void watchShared(void Function() onWrite) => _listen(
    'storage',
    ((_StorageEvent e) {
      if (e.key == 'flutter.$_key') onWrite();
    }).toJS,
  );

  @override
  Future<void> keepDamaged(String raw) => _set(_damagedKey, raw);

  Future<void> _set(String key, String value) async {
    final ok = await (await SharedPreferences.getInstance()).setString(key, value);
    if (!ok) throw StateError('Browser storage refused the write');
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'storage.dart';

DocumentStore createStore() => _FileStore();

class _FileStore implements DocumentStore {
  Future<File> _file([String name = 'fittrack.json']) async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}$name');
  }

  @override
  Future<String?> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      // Broken bytes still come back as text: the app then sees a damaged document and offers
      // to recover it, rather than an empty one it would write over.
      return utf8.decode(await f.readAsBytes(), allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  // Write to a temp file and rename, so a crash mid-write never corrupts the log.
  @override
  Future<void> write(String json) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<String?> readShared() async => null;

  @override
  void watchShared(void Function() onWrite) {}

  @override
  Future<void> keepDamaged(String raw) async => (await _file('fittrack-damaged.json')).writeAsString(raw, flush: true);
}

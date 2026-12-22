import 'storage_web.dart' if (dart.library.io) 'storage_io.dart' as impl;

/// Saves the whole app document as one JSON string: a file on phones and desktop,
/// browser storage on the web.
abstract class DocumentStore {
  factory DocumentStore() => impl.createStore();
  Future<String?> read();

  /// Throws when the document couldn't be saved, so the app can say so.
  Future<void> write(String json);

  /// Keeps a document that couldn't be opened, apart from the live one, so starting again
  /// never destroys it.
  Future<void> keepDamaged(String raw);
}

/// In-memory store for tests.
class MemoryStore implements DocumentStore {
  MemoryStore([this.value]);
  String? value;
  String? damaged;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String json) async => value = json;
  @override
  Future<void> keepDamaged(String raw) async => damaged = raw;
}

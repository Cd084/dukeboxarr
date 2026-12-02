abstract class CatalogStore {
  Future<String?> read(String name);

  /// Replaces [name] completely (never leaves half a file behind).
  Future<void> write(String name, String data);

  Future<DateTime?> modified(String name);
}

/// Keeps everything in memory (web browsers, tests).
class MemoryStore implements CatalogStore {
  final _data = <String, String>{};
  final _when = <String, DateTime>{};

  @override
  Future<String?> read(String name) async => _data[name];

  @override
  Future<void> write(String name, String data) async {
    _data[name] = data;
    _when[name] = DateTime.now();
  }

  @override
  Future<DateTime?> modified(String name) async => _when[name];
}

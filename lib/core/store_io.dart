import 'dart:io';

import 'data_dir.dart';
import 'store_api.dart';

CatalogStore defaultStore() => FileStore();

class FileStore implements CatalogStore {
  Future<File> file(String name) async => File('${await appDataDir()}/$name');

  @override
  Future<String?> read(String name) async {
    final f = await file(name);
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> write(String name, String data) async {
    final f = await file(name);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(data);
    await tmp.rename(f.path);
  }

  @override
  Future<DateTime?> modified(String name) async {
    final f = await file(name);
    return await f.exists() ? f.lastModified() : null;
  }
}

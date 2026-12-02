import 'dart:convert';
import 'dart:io';

import 'data_dir.dart';
import 'prefs_api.dart';

Future<Prefs> loadPrefs() async => FilePrefs.open(File('${await appDataDir()}/settings.json'));

/// Settings saved as JSON (the server's /data/settings.json).
class FilePrefs extends MapPrefs {
  final File file;
  FilePrefs._(this.file, super.values);

  static Future<FilePrefs> open(File f) async {
    var values = <String, Object>{};
    if (await f.exists()) {
      try {
        values = (jsonDecode(await f.readAsString()) as Map).cast<String, Object>();
      } catch (e) {
        stderr.writeln('settings file unreadable, starting fresh: $e');
      }
    }
    return FilePrefs._(f, values);
  }

  Future<void> _writing = Future.value();

  @override
  Future<void> save(String key) => _writing = _writing.then((_) async {
    // Write-then-rename so a crash never leaves half a file.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(values));
    await tmp.rename(file.path);
  });
}

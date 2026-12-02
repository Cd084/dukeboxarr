import 'dart:io';

/// DUKEBOXARR_DATA, or ./data under the folder the server was started in.
Future<String> appDataDir() async {
  final d = Directory(Platform.environment['DUKEBOXARR_DATA'] ?? 'data');
  await d.create(recursive: true);
  return d.absolute.path;
}

import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<String> appDataDir() async {
  final d = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}dukebox');
  await d.create(recursive: true);
  return d.path;
}

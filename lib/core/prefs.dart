/// Key-value settings storage: SharedPreferences in the apps, a JSON file in
/// the server's data folder.
library;

export 'prefs_api.dart';
export 'prefs_flutter.dart' if (dart.library.cli) 'prefs_dart.dart';

/// ChangeNotifier and friends: Flutter's own in the apps, a plain-Dart copy
/// in the headless server (bin/server.dart), which can't load Flutter.
library;

export 'foundation_flutter.dart' if (dart.library.cli) 'foundation_dart.dart';

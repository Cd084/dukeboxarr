/// The parts of SharedPreferences the app uses.
abstract class Prefs {
  Set<String> getKeys();
  Object? get(String key);
  String? getString(String key);
  bool? getBool(String key);
  int? getInt(String key);
  List<String>? getStringList(String key);
  Future<bool> setString(String key, String value);
  Future<bool> setBool(String key, bool value);
  Future<bool> setInt(String key, int value);
  Future<bool> setStringList(String key, List<String> value);
  Future<bool> remove(String key);
}

/// Prefs held in a map; subclasses decide where they are saved.
class MapPrefs implements Prefs {
  final Map<String, Object> values;
  MapPrefs([Map<String, Object>? values]) : values = values ?? {};

  /// Called after every change.
  Future<void> save(String key) async {}

  Future<bool> put(String key, Object? v) async {
    if (v == null) {
      values.remove(key);
    } else {
      values[key] = v;
    }
    await save(key);
    return true;
  }

  @override
  Set<String> getKeys() => values.keys.toSet();
  @override
  Object? get(String key) => values[key];
  @override
  String? getString(String key) => get(key) is String ? get(key) as String : null;
  @override
  bool? getBool(String key) => get(key) is bool ? get(key) as bool : null;
  @override
  int? getInt(String key) => get(key) is int ? get(key) as int : null;
  @override
  List<String>? getStringList(String key) => get(key) is List ? (get(key) as List).cast<String>().toList() : null;
  @override
  Future<bool> setString(String key, String value) => put(key, value);
  @override
  Future<bool> setBool(String key, bool value) => put(key, value);
  @override
  Future<bool> setInt(String key, int value) => put(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) => put(key, List<String>.of(value));
  @override
  Future<bool> remove(String key) => put(key, null);
}

import 'package:shared_preferences/shared_preferences.dart';

import 'prefs_api.dart';

Future<Prefs> loadPrefs() async => SharedPrefs(await SharedPreferences.getInstance());

class SharedPrefs implements Prefs {
  final SharedPreferences p;
  SharedPrefs(this.p);

  @override
  Set<String> getKeys() => p.getKeys();
  @override
  Object? get(String key) => p.get(key);
  @override
  String? getString(String key) => p.getString(key);
  @override
  bool? getBool(String key) => p.getBool(key);
  @override
  int? getInt(String key) => p.getInt(key);
  @override
  List<String>? getStringList(String key) => p.getStringList(key);
  @override
  Future<bool> setString(String key, String value) => p.setString(key, value);
  @override
  Future<bool> setBool(String key, bool value) => p.setBool(key, value);
  @override
  Future<bool> setInt(String key, int value) => p.setInt(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) => p.setStringList(key, value);
  @override
  Future<bool> remove(String key) => p.remove(key);
}

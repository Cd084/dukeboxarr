import '../core/prefs.dart';

/// The web console's settings: the server's own, mirrored (changes are sent
/// to the server), except for a few kept in this browser.
class ConsolePrefs extends MapPrefs {
  /// This browser's storage.
  final Prefs local;

  /// Sends a change to the server.
  void Function(String key, Object? value)? send;

  ConsolePrefs(this.local);

  /// Kept per browser: display settings and the connection to the server.
  static const localKeys = {
    'clientId',
    'cardsPerPage',
    'showInlineKeypad',
    'showSharedPlaylists',
    'fullScreen',
    'keepScreenOn',
    'screensaverMinutes',
    'jukeboxAddress',
    'jukeboxToken',
    'pairedJukeboxName',
    'wallboxName',
    'mirroredCatalog',
  };

  bool received = false;

  /// The server's settings arrived (on connect, and after every change).
  void applyServer(Map<String, dynamic> v) {
    values
      ..clear()
      ..addAll({
        for (final MapEntry(:key, :value) in v.entries)
          if (value != null && !localKeys.contains(key)) key: value as Object,
      });
    received = true;
  }

  @override
  Object? get(String key) => localKeys.contains(key) ? local.get(key) : values[key];

  @override
  Set<String> getKeys() => {...values.keys, ...local.getKeys().where(localKeys.contains)};

  @override
  Future<bool> put(String key, Object? v) async {
    if (localKeys.contains(key)) {
      return switch (v) {
        null => local.remove(key),
        final String s => local.setString(key, s),
        final bool b => local.setBool(key, b),
        final int i => local.setInt(key, i),
        final List l => local.setStringList(key, l.cast<String>()),
        _ => Future.value(false),
      };
    }
    if (v == null) {
      values.remove(key);
    } else {
      values[key] = v;
    }
    send?.call(key, v);
    return true;
  }
}

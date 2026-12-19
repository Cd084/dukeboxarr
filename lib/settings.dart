import 'dart:math';

import 'core/foundation.dart';
import 'core/prefs.dart';

class Settings extends ChangeNotifier {
  final Prefs _p;
  Settings._(this._p);

  /// The underlying store (the web console mirrors the server's).
  Prefs get prefs => _p;

  /// Loads this device's settings, or the given [prefs].
  static Future<Settings> load([Prefs? prefs]) async {
    final p = prefs ?? await loadPrefs();
    if (p.getString('clientId') == null) {
      final r = Random.secure();
      await p.setString('clientId',
          List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join());
    }
    return Settings._(p);
  }

  String get clientId => _p.getString('clientId')!;

  String get plexUrl => _p.getString('plexUrl') ?? '';
  String get plexToken => _p.getString('plexToken') ?? '';
  String get musicLibrary => _p.getString('musicLibrary') ?? 'Music';
  bool get isConfigured =>
      isWallbox ? jukeboxToken.isNotEmpty : plexUrl.isNotEmpty && plexToken.isNotEmpty;

  /// Queue control: may guests remove queued tracks / skip the current one?
  bool get allowDelete => _p.getBool('allowDelete') ?? true;
  bool get allowSkip => _p.getBool('allowSkip') ?? true;

  /// Play genre-matched random tracks when the queue runs dry.
  bool get randomWhenEmpty => _p.getBool('randomWhenEmpty') ?? true;

  /// Artists with at least this many loose singles get their own card;
  /// the rest are packed into shared "Singles" cards.
  int get artistSinglesMin => _p.getInt('artistSinglesMin') ?? 3;

  /// Tracks per shared "Singles" selection number.
  int get mixedSinglesSize => _p.getInt('mixedSinglesSize') ?? 20;

  /// Releases with fewer tracks than this count as singles/EPs.
  int get albumMinTracks => _p.getInt('albumMinTracks') ?? 4;

  int get cardsPerPage => _p.getInt('cardsPerPage') ?? 4;

  /// May guests move a queued song to the top?
  bool get allowBump => _p.getBool('allowBump') ?? true;

  /// May guests clear the whole queue?
  bool get allowClear => _p.getBool('allowClear') ?? true;

  /// Show an "Add all" button on each card that queues every song on it.
  bool get allowAddCard => _p.getBool('allowAddCard') ?? true;

  /// Re-sync the library when the cache is older than this; 0 = never.
  int get autoSyncHours => _p.getInt('autoSyncHours') ?? 24;

  // ---- AI random play (Ollama) ----
  bool get aiEnabled => _p.getBool('aiEnabled') ?? false;
  String get ollamaUrl => _p.getString('ollamaUrl') ?? 'http://localhost:11434';
  String get aiModel => _p.getString('aiModel') ?? '';

  /// Songs requested within this many hours steer the AI's picks.
  int get aiLookbackHours => _p.getInt('aiLookbackHours') ?? 3;

  Future<void> _set(String k, Object v) async {
    switch (v) {
      case bool b: await _p.setBool(k, b);
      case int i: await _p.setInt(k, i);
      case String s: await _p.setString(k, s);
    }
    notifyListeners();
  }

  /// The token you signed in with (your Plex account). Kept so you can switch
  /// between Plex Home users without signing in again. Older installs only
  /// had plexToken, which was the account token.
  String get plexAccountToken => _p.getString('plexAccountToken') ?? plexToken;

  /// The Plex Home user DukeBoxarr acts as; empty = the signed-in account.
  String get plexUserTitle => _p.getString('plexUserTitle') ?? '';
  String get plexUserUuid => _p.getString('plexUserUuid') ?? '';

  /// Token for plex.tv itself as the current Home user (finding players, which
  /// plex.tv lists per user). plexToken can't be used: for a switched user it
  /// is a server-only token. Installs switched before this was kept fall back
  /// to the account token.
  String get plexTvToken =>
      plexUserUuid.isEmpty ? plexAccountToken : (_p.getString('plexUserToken') ?? plexAccountToken);

  /// Saves the server and the token you signed in with. Resets any
  /// switched Home user back to the account itself.
  Future<void> setPlex(String url, String token, String library) async {
    final t = token.trim();
    await _p.setString('plexUrl', url.trim());
    if (t != plexAccountToken) {
      // A new sign-in: start as the account itself.
      await _p.setString('plexAccountToken', t);
      await _p.remove('plexUserTitle');
      await _p.remove('plexUserUuid');
      await _p.remove('plexUserToken');
      await _p.setString('plexToken', t);
    } else if (plexUserUuid.isEmpty) {
      await _p.setString('plexToken', t);
    } // else: same sign-in, keep the switched Home user's server token
    await _set('musicLibrary', library.trim());
  }

  /// Acts as a Plex Home user from now on, using [serverToken] for the server.
  Future<void> setPlexUser(String title, String uuid, String serverToken, {String? userToken}) async {
    if (_p.getString('plexAccountToken') == null) await _p.setString('plexAccountToken', plexToken);
    await _p.setString('plexUserTitle', title);
    await _p.setString('plexUserUuid', uuid);
    if (userToken != null && uuid.isNotEmpty) {
      await _p.setString('plexUserToken', userToken);
    } else {
      await _p.remove('plexUserToken');
    }
    await _set('plexToken', serverToken);
  }

  set allowDelete(bool v) => _set('allowDelete', v);
  set allowSkip(bool v) => _set('allowSkip', v);
  set randomWhenEmpty(bool v) => _set('randomWhenEmpty', v);
  set artistSinglesMin(int v) => _set('artistSinglesMin', v);
  set mixedSinglesSize(int v) => _set('mixedSinglesSize', v);
  set albumMinTracks(int v) => _set('albumMinTracks', v);
  set cardsPerPage(int v) => _set('cardsPerPage', v);
  /// Tell the Plex server what's playing (Dashboard, Tautulli, play counts).
  bool get reportToPlex => _p.getBool('reportToPlex') ?? true;
  set reportToPlex(bool v) => _set('reportToPlex', v);

  /// Also list other Plex Home users' playlists on the Playlists screen.
  bool get showSharedPlaylists => _p.getBool('showSharedPlaylists') ?? true;
  set showSharedPlaylists(bool v) => _set('showSharedPlaylists', v);

  /// Song overlap: start the next song this many seconds before the current
  /// one ends, fading the ending song out (0 = off). Local playback only.
  int get overlapSeconds => _p.getInt('overlapSeconds') ?? 0;
  set overlapSeconds(int v) => _set('overlapSeconds', v);

  /// Stop the screen (and the PC) going to sleep while DukeBoxarr is open.
  bool get keepScreenOn => _p.getBool('keepScreenOn') ?? true;
  set keepScreenOn(bool v) => _set('keepScreenOn', v);

  /// Minutes without a touch before the screensaver covers the screen; 0 = off.
  int get screensaverMinutes => _p.getInt('screensaverMinutes') ?? 60;
  set screensaverMinutes(int v) => _set('screensaverMinutes', v);

  /// Full-screen window (F11 toggles it when no Settings PIN is set).
  bool get fullScreen => _p.getBool('fullScreen') ?? false;
  set fullScreen(bool v) => _set('fullScreen', v);

  /// Settings lock; empty = unlocked.
  String get adminPin => _p.getString('adminPin') ?? '';
  set adminPin(String v) => _set('adminPin', v);

  /// Show a 0–9 keypad strip under the A–Z bar.
  bool get showInlineKeypad => _p.getBool('showInlineKeypad') ?? false;
  set showInlineKeypad(bool v) => _set('showInlineKeypad', v);

  /// Output: empty id = this device, otherwise a Plex player.
  String get outputId => _p.getString('outputId') ?? '';
  String get outputName => _p.getString('outputName') ?? '';
  List<String> get outputUris => _p.getStringList('outputUris') ?? const [];
  Future<void> setOutput(String id, String name, List<String> uris) async {
    await _p.setString('outputName', name);
    await _p.setStringList('outputUris', uris);
    await _set('outputId', id);
  }

  String get serverId => _p.getString('serverId') ?? '';
  set serverId(String v) => _p.setString('serverId', v);

  // ---- Jukebox + wallboxes ----
  // A jukebox plays the music and owns the queue and the settings. A wallbox
  // is another tablet/PC running DukeBoxarr that browses the same catalogue
  // and adds to the jukebox's queue over the home network.

  /// 'jukebox' (default) or 'wallbox'.
  String get role => _p.getString('role') ?? 'jukebox';
  bool get isWallbox => role == 'wallbox';
  set role(String v) => _set('role', v);

  /// Jukebox: let paired wallboxes connect.
  bool get wallboxesEnabled => _p.getBool('wallboxesEnabled') ?? false;
  set wallboxesEnabled(bool v) => _set('wallboxesEnabled', v);

  /// Jukebox: the name wallboxes see; defaults to the device name.
  String get jukeboxName => _p.getString('jukeboxName') ?? '';
  set jukeboxName(String v) => _set('jukeboxName', v.trim());

  /// Jukebox: paired wallboxes, as JSON [{id, name, token}].
  String get pairedWallboxes => _p.getString('pairedWallboxes') ?? '[]';
  set pairedWallboxes(String v) => _set('pairedWallboxes', v);

  /// Wallbox: where its jukebox is (host:port), the access token it was
  /// given when paired, and the names it was given.
  String get jukeboxAddress => _p.getString('jukeboxAddress') ?? '';
  String get jukeboxToken => _p.getString('jukeboxToken') ?? '';
  String get wallboxName => _p.getString('wallboxName') ?? '';
  String get pairedJukeboxName => _p.getString('pairedJukeboxName') ?? '';

  /// Wallbox: version of the jukebox catalogue copied to this device.
  String get mirroredCatalog => _p.getString('mirroredCatalog') ?? '';
  set mirroredCatalog(String v) => _p.setString('mirroredCatalog', v);

  /// Wallbox: remembers the pairing and the jukebox's Plex connection
  /// (used for artwork and playlists).
  Future<void> setPairing({
    required String address,
    required String token,
    required String name,
    required String jukebox,
  }) async {
    await _p.setString('jukeboxAddress', address);
    await _p.setString('jukeboxToken', token);
    await _p.setString('pairedJukeboxName', jukebox);
    await _p.remove('mirroredCatalog');
    await _p.setString('role', 'wallbox');
    await _set('wallboxName', name);
  }

  /// Wallbox: updates what the jukebox says (names, Plex connection) without
  /// notifying unless something changed.
  Future<void> applyFromJukebox({String? name, String? jukebox, String? plexUrl, String? plexToken}) async {
    var changed = false;
    Future<void> put(String k, String? v) async {
      if (v == null || _p.getString(k) == v) return;
      await _p.setString(k, v);
      changed = true;
    }

    await put('wallboxName', name);
    await put('pairedJukeboxName', jukebox);
    await put('plexUrl', plexUrl);
    await put('plexToken', plexToken);
    if (changed) notifyListeners();
  }

  /// Wallbox: copies the jukebox's queue rules and numbering, so the
  /// buttons shown here and the selection numbers match the jukebox.
  Future<void> applyRules(Map<String, dynamic> rules) async {
    var changed = false;
    for (final MapEntry(:key, :value) in rules.entries) {
      if (!_mirrored.contains(key)) continue;
      if (value is bool && _p.getBool(key) != value) {
        await _p.setBool(key, value);
        changed = true;
      } else if (value is int && _p.getInt(key) != value) {
        await _p.setInt(key, value);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Jukebox: the rules a wallbox copies.
  Map<String, Object> get rules => {
        'allowDelete': allowDelete,
        'allowSkip': allowSkip,
        'allowBump': allowBump,
        'allowClear': allowClear,
        'allowAddCard': allowAddCard,
        'randomWhenEmpty': randomWhenEmpty,
        'aiEnabled': aiEnabled,
        'albumMinTracks': albumMinTracks,
        'artistSinglesMin': artistSinglesMin,
        'mixedSinglesSize': mixedSinglesSize,
      };
  static const _mirrored = {
    'allowDelete', 'allowSkip', 'allowBump', 'allowClear', 'allowAddCard', 'randomWhenEmpty', 'aiEnabled',
    'albumMinTracks', 'artistSinglesMin', 'mixedSinglesSize',
  };

  /// Forgets the jukebox/wallbox setup and the Plex connection, back to the
  /// first-run screen. Display settings and the Settings PIN are kept.
  Future<void> resetRole(String newRole) async {
    for (final k in const [
      'jukeboxAddress', 'jukeboxToken', 'wallboxName', 'pairedJukeboxName', 'mirroredCatalog',
      'plexUrl', 'plexToken', 'plexAccountToken', 'plexUserTitle', 'plexUserUuid', 'plexUserToken', 'serverId',
    ]) {
      await _p.remove(k);
    }
    await _set('role', newRole);
  }

  // ---- Battery care (Home Assistant), this device only ----

  /// Home Assistant's address and a long-lived access token.
  String get haUrl => _p.getString('haUrl') ?? '';
  String get haToken => _p.getString('haToken') ?? '';

  /// Saves the Home Assistant connection. A different Home Assistant means
  /// registering this device there again.
  Future<void> setHomeAssistant(String url, String token) async {
    final u = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (u != haUrl) await _p.remove('haWebhookId');
    await _p.setString('haUrl', u);
    await _set('haToken', token.trim());
  }

  /// The Home Assistant switch (smart plug) this device's charger is on; empty = none.
  String get chargerPlug => _p.getString('chargerPlug') ?? '';
  set chargerPlug(String v) => _set('chargerPlug', v);

  /// Charger off at or above [chargeHigh] %, on at or below [chargeLow] %.
  int get chargeHigh => _p.getInt('chargeHigh') ?? 80;
  set chargeHigh(int v) => _set('chargeHigh', v);
  int get chargeLow => _p.getInt('chargeLow') ?? 40;
  set chargeLow(int v) => _set('chargeLow', v);

  /// Report the battery to Home Assistant every minute (for its safety automation).
  bool get reportBattery => _p.getBool('reportBattery') ?? true;
  set reportBattery(bool v) => _set('reportBattery', v);

  /// This device's Mobile App webhook in Home Assistant; saved without notifying.
  String get haWebhookId => _p.getString('haWebhookId') ?? '';
  Future<void> setHaWebhookId(String v) async => v.isEmpty ? _p.remove('haWebhookId') : _p.setString('haWebhookId', v);

  /// Look for new DukeBoxarr releases on GitHub.
  bool get checkUpdates => _p.getBool('checkUpdates') ?? true;
  set checkUpdates(bool v) => _set('checkUpdates', v);

  set allowBump(bool v) => _set('allowBump', v);
  set allowClear(bool v) => _set('allowClear', v);
  set allowAddCard(bool v) => _set('allowAddCard', v);
  set autoSyncHours(int v) => _set('autoSyncHours', v);
  set aiEnabled(bool v) => _set('aiEnabled', v);
  set ollamaUrl(String v) => _set('ollamaUrl', v.trim().replaceAll(RegExp(r'/+$'), ''));
  set aiModel(String v) => _set('aiModel', v);
  set aiLookbackHours(int v) => _set('aiLookbackHours', v);

  /// Play history (see HostJukebox); saved without notifying listeners.
  List<String> get playHistory => _p.getStringList('history2') ?? const [];
  set playHistory(List<String> v) => _p.setStringList('history2', v);

  /// Lets listeners know about a change made straight to [prefs].
  void changed() => notifyListeners();
}

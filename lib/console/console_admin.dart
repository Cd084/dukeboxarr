import '../admin.dart';
import '../core/foundation.dart';
import '../plex_client.dart';
import '../wallbox/admin.dart';
import '../wallbox/client.dart';

/// The web console's Settings actions: each runs on the server (see
/// ConsoleHost._call).
class ConsoleAdmin extends JukeboxAdmin {
  final WallboxJukebox jukebox;
  ConsoleAdmin(this.jukebox);

  @override
  bool get console => true;

  Map<String, dynamic> _host = const {};

  /// The server's {t: host} message: library status, errors, wallboxes.
  void apply(Map<String, dynamic> host) {
    _host = host;
    notifyListeners();
  }

  String get serverVersion => '${_host['version'] ?? ''}';

  @override
  LibraryStatus get library {
    final l = (_host['lib'] as Map?) ?? const {};
    final at = l['syncedAt'];
    return (
      loading: l['loading'] == true,
      status: '${l['status'] ?? ''}',
      error: l['error'] as String?,
      songs: l['songs'] as int? ?? 0,
      entries: l['entries'] as int? ?? 0,
      syncedAt: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
    );
  }

  @override
  String? get aiError => _host['aiError'] as String?;

  @override
  String? get outputError => _host['outputError'] as String?;

  Future<Object?> _call(String m, [Map<String, Object?> a = const {}]) => jukebox.call(m, a);

  @override
  Future<({int id, String code})> createPin() async {
    final r = await _call('pin') as Map;
    return (id: r['id'] as int, code: r['code'] as String);
  }

  @override
  Future<String?> checkPin(int id) async => await _call('pinCheck', {'id': id}) as String?;

  @override
  Future<({List<String> sections, String library})> connect(String url, String token, String lib) async {
    final r = await _call('connect', {'url': url, 'token': token, 'lib': lib}) as Map;
    return (sections: (r['sections'] as List).cast<String>(), library: r['library'] as String);
  }

  @override
  Future<void> sync() => _call('sync');

  @override
  Future<List<PlexHomeUser>> homeUsers() async => [
    for (final u in await _call('homeUsers') as List)
      PlexHomeUser(
        uuid: u['uuid'] as String,
        title: u['title'] as String,
        thumb: u['thumb'] as String?,
        admin: u['admin'] == true,
        protected: u['protected'] == true,
        restricted: u['restricted'] == true,
      ),
  ];

  @override
  Future<void> switchUser(PlexHomeUser user, String? pin) =>
      _call('switchUser', {'uuid': user.uuid, 'title': user.title, 'admin': user.admin, 'pin': pin});

  @override
  Future<List<PlexPlayer>> findPlayers() async => [
    for (final p in await _call('players') as List)
      PlexPlayer(p['id'] as String, p['name'] as String, p['product'] as String, (p['uris'] as List).cast<String>()),
  ];

  @override
  Future<void> chooseOutput(PlexPlayer? p) =>
      _call('output', {'id': p?.id ?? '', 'name': p?.name ?? '', 'uris': p?.uris ?? const <String>[]});

  @override
  Future<List<String>> aiModels() async => (await _call('aiModels') as List).cast<String>();

  @override
  Future<void> rebuildCatalog({bool renumber = false}) => _call('rebuild', {'renumber': renumber});
}

/// The server's wallboxes, as its web console sees them.
class ConsoleWallboxes extends WallboxAdmin {
  final WallboxJukebox jukebox;
  ConsoleWallboxes(this.jukebox);

  Map<String, dynamic> _host = const {};

  void apply(Map<String, dynamic> host) {
    _host = host;
    notifyListeners();
  }

  @override
  bool get running => _host['running'] == true;

  @override
  List<String> get addresses => [for (final a in (_host['addresses'] as List? ?? const [])) '$a'];

  int get port => _host['port'] as int? ?? 47474;

  @override
  String? get error => _host['error'] as String?;

  @override
  String? get pairingCode => _host['pairingCode'] as String?;

  List<Map> get _paired => [for (final w in (_host['paired'] as List? ?? const [])) w as Map];

  @override
  List<PairedWallbox> get paired => [for (final w in _paired) PairedWallbox('${w['id']}', '${w['name']}', '')];

  @override
  Set<String> get onlineIds => {
    for (final w in _paired)
      if (w['online'] == true) '${w['id']}',
  };

  void _call(String m, [Map<String, Object?> a = const {}]) => jukebox.call(m, a).catchError((Object e) {
    debugPrint('$m failed: $e');
    return null;
  });

  @override
  void startPairing() => _call('pairStart');
  @override
  void stopPairing() => _call('pairStop');
  @override
  void rename(String id, String newName) => _call('wbRename', {'id': id, 'name': newName});
  @override
  void remove(String id) => _call('wbRemove', {'id': id});
}

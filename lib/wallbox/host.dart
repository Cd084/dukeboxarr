import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../core/foundation.dart';
import '../jukebox.dart';
import '../library.dart';
import '../models.dart';
import '../plex_client.dart';
import '../settings.dart';
import 'admin.dart';
import 'protocol.dart';

export 'admin.dart' show PairedWallbox, WallboxAdmin;

/// Runs on the jukebox while Settings → Wallboxes is on: lets paired
/// wallboxes see the queue and add to it. See protocol.dart.
class WallboxHost extends WallboxAdmin {
  /// Android: lets Wi-Fi deliver the discovery broadcasts (set by main.dart).
  static void Function(bool on) holdMulticast = (_) {};

  final HostJukebox jukebox;
  Settings get settings => jukebox.settings;
  Library get library => jukebox.library;

  WallboxHost(this.jukebox) {
    settings.addListener(_onSettings);
    jukebox.addListener(_scheduleState);
    library.addListener(_scheduleState);
    _onSettings();
  }

  HttpServer? _http;
  RawDatagramSocket? _udp;
  final _sockets = <WebSocket, PairedWallbox>{};
  Timer? _progressTimer, _stateTimer, _codeTimer;
  bool _starting = false;

  @override
  String? error;

  @override
  bool get running => _http != null;

  /// The port actually listened on (differs from [port] when that is 0).
  int? get listeningPort => _http?.port;

  @override
  List<String> addresses = [];

  String get name => settings.jukeboxName.isNotEmpty ? settings.jukeboxName : PlexClient.deviceLabel;

  @override
  List<PairedWallbox> get paired => [
        for (final j in jsonDecode(settings.pairedWallboxes) as List) PairedWallbox.fromJson(j as Map),
      ];

  void _savePaired(List<PairedWallbox> list) =>
      settings.pairedWallboxes = jsonEncode([for (final w in list) w.toJson()]);

  @override
  Set<String> get onlineIds => {for (final w in _sockets.values) if (!w.console) w.id};

  /// Open connections (wallboxes and web consoles).
  Map<WebSocket, PairedWallbox> get sockets => _sockets;

  // ------------------------------------------------------------- pairing

  @override
  String? pairingCode;
  DateTime? pairingUntil;
  int _badTries = 0;

  @override
  void startPairing() {
    final r = Random.secure();
    pairingCode = List.generate(6, (_) => r.nextInt(10)).join();
    pairingUntil = DateTime.now().add(const Duration(minutes: 5));
    _badTries = 0;
    _codeTimer?.cancel();
    _codeTimer = Timer(const Duration(minutes: 5), stopPairing);
    _notify();
  }

  @override
  void stopPairing() {
    _codeTimer?.cancel();
    pairingCode = null;
    pairingUntil = null;
    _notify();
  }

  @override
  void rename(String id, String newName) {
    final n = newName.trim();
    if (n.isEmpty) return;
    final list = paired;
    for (final w in list) {
      if (w.id == id) w.name = n;
    }
    _savePaired(list);
    for (final MapEntry(key: ws, value: w) in _sockets.entries) {
      if (w.id == id) {
        w.name = n;
        send(ws, {'t': 'hello', ...helloFor(w)});
      }
    }
    _notify();
  }

  @override
  void remove(String id) {
    _savePaired(paired.where((w) => w.id != id).toList());
    for (final MapEntry(key: ws, value: w) in _sockets.entries.toList()) {
      if (w.id == id) ws.close(closeUnpaired, 'removed by the jukebox');
    }
    _notify();
  }

  // --------------------------------------------------------------- server

  String _lastHello = '';

  /// The server always accepts wallboxes (and serves its web console).
  bool get alwaysOn => false;

  void _onSettings() {
    final want = (alwaysOn || settings.wallboxesEnabled) && !settings.isWallbox;
    if (want && !running && !_starting) {
      _start();
    } else if (!want && running) {
      _stop();
    }
    // The Plex connection or the jukebox's name changed: tell the wallboxes.
    final hello = '${settings.plexUrl}|${settings.plexToken}|$name';
    if (hello != _lastHello) {
      _lastHello = hello;
      for (final MapEntry(key: ws, value: w) in _sockets.entries) {
        send(ws, {'t': 'hello', ...helloFor(w)});
      }
    }
    _scheduleState(); // queue rules may have changed
  }

  Future<void> _start() async {
    _starting = true;
    try {
      final http = await HttpServer.bind(InternetAddress.anyIPv4, port);
      http.autoCompress = true; // the library copy is ~10 MB of JSON
      _http = http;
      http.listen(_handle, onError: (Object e) => debugPrint('wallbox server: $e'));
      error = null;
    } catch (e) {
      error = 'Could not open port $port: $e';
      _starting = false;
      _notify();
      return;
    }
    try {
      final udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort, reuseAddress: true);
      _udp = udp;
      udp.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = udp.receive();
        if (d == null || utf8.decode(d.data, allowMalformed: true) != findMessage) return;
        udp.send(utf8.encode(jsonEncode(_info())), d.address, d.port);
      });
      holdMulticast(true); // Android drops broadcasts without it
    } catch (e) {
      debugPrint('wallbox discovery unavailable: $e'); // typing the address still works
    }
    addresses = [
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
        for (final a in i.addresses)
          if (!a.isLoopback && !a.isLinkLocal) a.address,
    ];
    _progressTimer = Timer.periodic(const Duration(seconds: 1), (_) => _sendProgress());
    _starting = false;
    _notify();
  }

  Future<void> _stop() async {
    _progressTimer?.cancel();
    for (final ws in _sockets.keys.toList()) {
      await ws.close();
    }
    _sockets.clear();
    _udp?.close();
    _udp = null;
    holdMulticast(false);
    await _http?.close(force: true);
    _http = null;
    _codeTimer?.cancel();
    pairingCode = null;
    pairingUntil = null;
    _notify();
  }

  /// The TCP port wallboxes (and the server's web console) connect to.
  int get port => wallboxPort;

  bool _disposed = false;

  // Sockets can close after dispose (when the app switches roles).
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Map<String, Object> _info() =>
      {'app': 'DukeBoxarr', 'name': name, 'port': port, 'protocol': protocolVersion};

  /// What a wallbox is told on connecting: its name and the Plex connection.
  Map<String, Object> helloFor(PairedWallbox w) => {
        'name': w.name,
        'jukebox': name,
        'plexUrl': settings.plexUrl,
        'plexToken': settings.plexToken,
      };

  /// The token from the Authorization header, or (browsers, which can't set
  /// headers on WebSockets or images) the ?token= query or the cookie.
  static String? tokenOf(HttpRequest req) {
    final h = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (h.startsWith('Bearer ')) return h.substring(7);
    if (req.uri.queryParameters['token'] case final t? when t.isNotEmpty) return t;
    for (final c in req.cookies) {
      if (c.name == sessionCookie) return c.value;
    }
    return null;
  }

  static const sessionCookie = 'dukeboxarr';

  PairedWallbox? _auth(HttpRequest req) {
    final token = tokenOf(req);
    if (token == null || token.isEmpty) return null;
    return paired.where((w) => w.token == token).firstOrNull ?? authOther(token);
  }

  /// Server: a token that isn't a paired wallbox's (the web console's).
  PairedWallbox? authOther(String token) => null;

  /// Server: other HTTP routes (the web console's files and the Plex proxy).
  /// [w] is who signed in, if anyone. Returns true if it answered.
  Future<bool> handleOther(HttpRequest req, PairedWallbox? w) async => false;

  /// Server: a console connected (send it the settings and wallbox list).
  void onConsoleOpen(WebSocket ws) {}

  /// Server: a command only the web console may send.
  void onConsoleCommand(WebSocket ws, Map m) {}

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (path == '/info') {
        _json(res, _info());
        return;
      }
      if (path == '/pair' && req.method == 'POST') return await _pair(req);

      final w = _auth(req);
      if (await handleOther(req, w)) return;
      if (w == null) {
        res.statusCode = HttpStatus.unauthorized;
        return await res.close();
      }
      switch (path) {
        case '/hello':
          _json(res, helloFor(w));
          return;
        case '/catalog/numbers':
          res.headers.contentType = ContentType.json;
          res.write('{"version":${jsonEncode(library.catalogVersion)},"numbers":${await library.numbersJson() ?? '{}'}}');
          return await res.close();
        case '/catalog/library':
          res.headers.contentType = ContentType.json;
          res.write(await library.libraryJson() ?? '{"albums":[],"songs":[],"artistGenres":{}}');
          return await res.close();
        case '/ws' when WebSocketTransformer.isUpgradeRequest(req):
          final ws = await WebSocketTransformer.upgrade(req);
          ws.pingInterval = const Duration(seconds: 5);
          _sockets[ws] = w;
          _notify();
          send(ws, {'t': 'hello', ...helloFor(w)});
          if (w.console) onConsoleOpen(ws);
          send(ws, _state());
          ws.listen((m) => _command(ws, w, m), onDone: () {
            _sockets.remove(ws);
            _notify();
          }, onError: (_) {});
          return;
      }
      res.statusCode = HttpStatus.notFound;
      await res.close();
    } catch (e) {
      debugPrint('wallbox request failed: $e');
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _pair(HttpRequest req) async {
    final res = req.response;
    final body = jsonDecode(await utf8.decodeStream(req)) as Map;
    final code = '${body['code'] ?? ''}'.trim();
    final id = '${body['id'] ?? ''}';
    String? refusal;
    if (pairingCode == null) {
      refusal = 'The jukebox isn\'t pairing right now. On the jukebox, open Settings → Wallboxes → Pair a wallbox.';
    } else if (code != pairingCode || id.isEmpty) {
      // Five wrong guesses end this code, so it can't be brute-forced.
      if (++_badTries >= 5) stopPairing();
      refusal = 'Wrong pairing code';
    }
    if (refusal != null) {
      res.statusCode = HttpStatus.forbidden;
      _json(res, {'error': refusal});
      return;
    }

    final list = paired;
    final r = Random.secure();
    final token = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    // Pairing again keeps the old name; a new wallbox gets the lowest free number.
    final old = list.where((w) => w.id == id).firstOrNull;
    var n = 1;
    while (list.any((w) => w.name == 'Wallbox $n')) {
      n++;
    }
    final w = PairedWallbox(id, old?.name ?? 'Wallbox $n', token);
    _savePaired([...list.where((x) => x.id != id), w]);
    stopPairing();
    _json(res, {'token': token, 'name': w.name, 'jukebox': name});
  }

  void _json(HttpResponse res, Object body) => sendJson(res, body);

  void sendJson(HttpResponse res, Object body) {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    res.close();
  }

  void _command(WebSocket ws, PairedWallbox w, dynamic raw) {
    if (raw is! String) return;
    final Map m;
    try {
      m = jsonDecode(raw) as Map;
    } catch (_) {
      return;
    }
    int indexOf(Object? key) => jukebox.queue.indexWhere((q) => q.song.key == key);
    switch (m['t']) {
      case 'request':
        final songs = [
          for (final j in (m['songs'] as List? ?? const []))
            if (j is Map<String, dynamic>) library.songs[j['k']] ?? Song.fromJson(j),
        ];
        // The console is the jukebox's own screen: no "from".
        jukebox.requestAll(songs, from: w.console ? null : w.name);
      // The jukebox's own Settings decide what's allowed, as on its screen.
      case 'remove':
        jukebox.removeAt(indexOf(m['k']));
      case 'bump':
        jukebox.bump(indexOf(m['k']));
      case 'clear':
        jukebox.clearSongs([for (final k in (m['k'] as List? ?? const [])) if (k is String) k]);
      case 'skip':
        // Only skip the song the wallbox saw, not one that just started.
        if (jukebox.current?.song.key == m['k']) jukebox.skip();
      case 'pause':
        jukebox.togglePause();
      default:
        if (w.console) onConsoleCommand(ws, m);
        return;
    }
    // A refused or no-op command changes nothing: resend so the wallbox
    // drops its optimistic change.
    _scheduleState();
  }

  // ---------------------------------------------------------------- state

  void _scheduleState() {
    if (_sockets.isEmpty) return;
    _stateTimer ??= Timer(const Duration(milliseconds: 50), () {
      _stateTimer = null;
      final s = _state();
      for (final ws in _sockets.keys) {
        send(ws, s);
      }
    });
  }

  Map<String, Object?> _state() {
    final (pos, dur) = jukebox.progress.value;
    return {
      't': 'state',
      'catalog': library.catalogVersion,
      'rules': settings.rules,
      'current': jukebox.current == null ? null : encodeItem(jukebox.current!),
      'playing': jukebox.playing,
      'active': jukebox.active,
      'queue': [for (final q in jukebox.queue) encodeItem(q)],
      'upcoming': [for (final q in jukebox.upcoming) encodeItem(q)],
      'aiBusy': jukebox.aiBusy,
      'error': jukebox.playbackError,
      'output': jukebox.remoteOutputName,
      'canPlay': jukebox.canPlay,
      'pos': pos.inMilliseconds,
      'dur': dur.inMilliseconds,
    };
  }

  (Duration, Duration)? _sentProgress;
  void _sendProgress() {
    if (_sockets.isEmpty || jukebox.current == null) return;
    final p = jukebox.progress.value;
    if (p == _sentProgress) return;
    _sentProgress = p;
    final msg = {'t': 'progress', 'pos': p.$1.inMilliseconds, 'dur': p.$2.inMilliseconds};
    for (final ws in _sockets.keys) {
      send(ws, msg);
    }
  }

  void send(WebSocket ws, Map<String, Object?> msg) {
    try {
      ws.add(jsonEncode(msg));
    } catch (e) {
      debugPrint('wallbox send failed: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    settings.removeListener(_onSettings);
    jukebox.removeListener(_scheduleState);
    library.removeListener(_scheduleState);
    _stateTimer?.cancel();
    _codeTimer?.cancel();
    _stop();
    super.dispose();
  }
}

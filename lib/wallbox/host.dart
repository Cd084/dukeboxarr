import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../jukebox.dart';
import '../library.dart';
import '../models.dart';
import '../plex_client.dart';
import '../power.dart';
import '../settings.dart';
import 'protocol.dart';

class PairedWallbox {
  final String id; // the wallbox's DukeBoxarr client id
  String name;
  final String token;
  PairedWallbox(this.id, this.name, this.token);

  Map<String, String> toJson() => {'id': id, 'name': name, 'token': token};
  factory PairedWallbox.fromJson(Map j) => PairedWallbox(j['id'], j['name'], j['token']);
}

/// Runs on the jukebox while Settings → Wallboxes is on: lets paired
/// wallboxes see the queue and add to it. See protocol.dart.
class WallboxHost extends ChangeNotifier {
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

  /// Why the server couldn't start (e.g. the port is in use).
  String? error;

  bool get running => _http != null;

  /// This device's network addresses, for typing into a wallbox.
  List<String> addresses = [];

  String get name => settings.jukeboxName.isNotEmpty ? settings.jukeboxName : PlexClient.deviceLabel;

  List<PairedWallbox> get paired => [
        for (final j in jsonDecode(settings.pairedWallboxes) as List) PairedWallbox.fromJson(j as Map),
      ];

  void _savePaired(List<PairedWallbox> list) =>
      settings.pairedWallboxes = jsonEncode([for (final w in list) w.toJson()]);

  Set<String> get onlineIds => {for (final w in _sockets.values) w.id};

  // ------------------------------------------------------------- pairing

  /// The 6-digit code a new wallbox must enter; null when not pairing.
  String? pairingCode;
  DateTime? pairingUntil;
  int _badTries = 0;

  void startPairing() {
    final r = Random.secure();
    pairingCode = List.generate(6, (_) => r.nextInt(10)).join();
    pairingUntil = DateTime.now().add(const Duration(minutes: 5));
    _badTries = 0;
    _codeTimer?.cancel();
    _codeTimer = Timer(const Duration(minutes: 5), stopPairing);
    _notify();
  }

  void stopPairing() {
    _codeTimer?.cancel();
    pairingCode = null;
    pairingUntil = null;
    _notify();
  }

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
        _send(ws, {'t': 'hello', ..._hello(w)});
      }
    }
    _notify();
  }

  void remove(String id) {
    _savePaired(paired.where((w) => w.id != id).toList());
    for (final MapEntry(key: ws, value: w) in _sockets.entries.toList()) {
      if (w.id == id) ws.close(closeUnpaired, 'removed by the jukebox');
    }
    _notify();
  }

  // --------------------------------------------------------------- server

  String _lastHello = '';

  void _onSettings() {
    final want = settings.wallboxesEnabled && !settings.isWallbox;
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
        _send(ws, {'t': 'hello', ..._hello(w)});
      }
    }
    _scheduleState(); // queue rules may have changed
  }

  Future<void> _start() async {
    _starting = true;
    try {
      final http = await HttpServer.bind(InternetAddress.anyIPv4, wallboxPort);
      http.autoCompress = true; // the library copy is ~10 MB of JSON
      _http = http;
      http.listen(_handle, onError: (Object e) => debugPrint('wallbox server: $e'));
      error = null;
    } catch (e) {
      error = 'Could not open port $wallboxPort: $e';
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
      Power.holdMulticast(true); // Android drops broadcasts without it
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
    Power.holdMulticast(false);
    await _http?.close(force: true);
    _http = null;
    _codeTimer?.cancel();
    pairingCode = null;
    pairingUntil = null;
    _notify();
  }

  bool _disposed = false;

  // Sockets can close after dispose (when the app switches roles).
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Map<String, Object> _info() =>
      {'app': 'DukeBoxarr', 'name': name, 'port': wallboxPort, 'protocol': protocolVersion};

  Map<String, Object> _hello(PairedWallbox w) => {
        'name': w.name,
        'jukebox': name,
        'plexUrl': settings.plexUrl,
        'plexToken': settings.plexToken,
      };

  PairedWallbox? _auth(HttpRequest req) {
    final h = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!h.startsWith('Bearer ')) return null;
    final token = h.substring(7);
    return paired.where((w) => w.token == token).firstOrNull;
  }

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
      if (w == null) {
        res.statusCode = HttpStatus.unauthorized;
        return await res.close();
      }
      switch (path) {
        case '/hello':
          _json(res, _hello(w));
          return;
        case '/catalog/numbers':
          final f = await library.numbersFile();
          res.headers.contentType = ContentType.json;
          res.write('{"version":${jsonEncode(library.catalogVersion)},"numbers":${await f.readAsString()}}');
          return await res.close();
        case '/catalog/library':
          res.headers.contentType = ContentType.json;
          await res.addStream((await library.cacheFile()).openRead());
          return await res.close();
        case '/ws' when WebSocketTransformer.isUpgradeRequest(req):
          final ws = await WebSocketTransformer.upgrade(req);
          ws.pingInterval = const Duration(seconds: 5);
          _sockets[ws] = w;
          _notify();
          _send(ws, {'t': 'hello', ..._hello(w)});
          _send(ws, _state());
          ws.listen((m) => _command(w, m), onDone: () {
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

  void _json(HttpResponse res, Object body) {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    res.close();
  }

  void _command(PairedWallbox w, dynamic raw) {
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
        jukebox.requestAll(songs, from: w.name);
      // The jukebox's own Settings decide what's allowed, as on its screen.
      case 'remove':
        jukebox.removeAt(indexOf(m['k']));
      case 'bump':
        jukebox.bump(indexOf(m['k']));
      case 'skip':
        // Only skip the song the wallbox saw, not one that just started.
        if (jukebox.current?.song.key == m['k']) jukebox.skip();
      case 'pause':
        jukebox.togglePause();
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
        _send(ws, s);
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
      _send(ws, msg);
    }
  }

  void _send(WebSocket ws, Map<String, Object?> msg) {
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

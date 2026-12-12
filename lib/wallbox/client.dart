import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/foundation.dart';
import '../jukebox.dart';
import '../library.dart';
import '../models.dart';
import '../settings.dart';
import 'protocol.dart';
import 'socket.dart';

/// A jukebox found on the network.
class FoundJukebox {
  final String name;
  final String address; // host:port
  const FoundJukebox(this.name, this.address);
}

class PairingException implements Exception {
  final String message;
  PairingException(this.message);
  @override
  String toString() => message;
}

/// Thrown when the jukebox no longer knows this wallbox.
class _Unpaired implements Exception {}

/// An error reported by the server for a console [WallboxJukebox.call].
class RemoteException implements Exception {
  final String message;
  RemoteException(this.message);
  @override
  String toString() => message;
}

/// The jukebox as seen from a wallbox: a mirror of its queue, kept up to
/// date over a WebSocket. Requests and queue changes are sent to the
/// jukebox, which applies its own rules; the change shows here at once and
/// is then confirmed (or undone) by the jukebox's next update.
class WallboxJukebox extends Jukebox {
  @override
  final Library library;
  @override
  final Settings settings;

  /// The web console: the server's own screen in a browser. Its settings
  /// mirror the server's (see [onPrefs]) instead of being copied from hello
  /// and state messages, and it may change them.
  final bool console;

  /// Console: the server's settings, sent on connect and whenever they change.
  void Function(Map<String, dynamic> values)? onPrefs;

  /// Console: the server's wallbox list and pairing state.
  void Function(Map<String, dynamic> info)? onHost;

  WallboxJukebox(this.library, this.settings, {Future<void>? ready, this.console = false}) {
    (ready ?? Future.value()).whenComplete(_connect);
  }

  @override
  final List<QueueItem> queue = [];
  @override
  QueueItem? current;
  @override
  bool playing = false;
  @override
  final List<QueueItem> upcoming = [];
  @override
  bool aiBusy = false;
  @override
  final progress = ValueNotifier<(Duration, Duration)>((Duration.zero, Duration.zero));
  @override
  String? remoteOutputName;
  @override
  bool canPlay = true;
  @override
  String? get outputError => null;

  String? _jukeboxError;
  bool connected = false;
  bool _everConnected = false;

  @override
  String? get playbackError => connected
      ? _jukeboxError
      : _everConnected || _attempts > 1
          ? 'Can\'t reach the jukebox ($jukeboxName). Trying again…'
          : 'Connecting to the jukebox ($jukeboxName)…';

  @override
  bool get acceptsRequests => connected;

  String get jukeboxName =>
      settings.pairedJukeboxName.isNotEmpty ? settings.pairedJukeboxName : settings.jukeboxAddress;

  WebSocketChannel? _ws;
  Timer? _retry;
  int _attempts = 0;
  bool _disposed = false;
  Future<void> _chain = Future.value();
  Map<String, dynamic>? _lastState;

  String get _address => settings.jukeboxAddress;
  Map<String, String> get _auth => {'Authorization': 'Bearer ${settings.jukeboxToken}'};

  /// http/ws, or https/wss for a console opened over https (reverse proxy).
  bool get _secure => kIsWeb && Uri.base.scheme == 'https';
  Uri _url(String path) => Uri.parse('${_secure ? 'https' : 'http'}://$_address$path');

  // ------------------------------------------------------------ connection

  Future<void> _connect() async {
    if (_disposed || _ws != null) return;
    _attempts++;
    try {
      final hello = await _getJson('/hello');
      if (_disposed) return;
      _applyHello(hello);
      final ws = openSocket(Uri.parse('${_secure ? 'wss' : 'ws'}://$_address/ws'), settings.jukeboxToken);
      await ws.ready.timeout(const Duration(seconds: 10));
      if (_disposed) {
        await ws.sink.close();
        return;
      }
      _ws = ws;
      connected = _everConnected = true;
      _attempts = 0;
      notifyListeners();
      ws.stream.listen(
        (m) => _chain = _chain.then((_) => _onMessage(m)).catchError((Object e) {
          debugPrint('wallbox message failed: $e');
        }),
        onDone: () => _lost(ws),
        onError: (_) {},
      );
    } on _Unpaired {
      await _unpaired();
    } catch (e) {
      debugPrint('wallbox: cannot reach the jukebox: $e');
      _lost(null);
    }
  }

  void _lost(WebSocketChannel? ws) {
    if (ws != null && ws.closeCode == closeUnpaired) {
      _unpaired();
      return;
    }
    if (ws != null && !identical(ws, _ws)) return;
    _ws = null;
    connected = false;
    for (final c in _calls.values) {
      c.completeError(Exception('Lost the connection to $jukeboxName'));
    }
    _calls.clear();
    current = null;
    queue.clear();
    upcoming.clear();
    playing = false;
    progress.value = (Duration.zero, Duration.zero);
    if (!_disposed) {
      notifyListeners();
      // Quickly at first, then every 10 s.
      _retry?.cancel();
      _retry = Timer(Duration(seconds: _attempts < 3 ? 2 : 10), _connect);
    }
  }

  /// Console: called when the server no longer accepts this browser's
  /// session (e.g. its password changed).
  void Function()? onSignedOut;

  /// The jukebox removed this wallbox: back to the setup screen.
  Future<void> _unpaired() async {
    _disposed = true;
    if (console) {
      onSignedOut?.call();
      return;
    }
    await settings.resetRole('wallbox');
  }

  void _applyHello(Map<String, dynamic> h) {
    if (console) return; // the console's settings are the server's own
    final oldUrl = settings.plexUrl, oldToken = settings.plexToken;
    final url = _fixLoopback('${h['plexUrl'] ?? ''}');
    settings.applyFromJukebox(
      name: h['name'] as String?,
      jukebox: h['jukebox'] as String?,
      plexUrl: url,
      plexToken: h['plexToken'] as String?,
    );
    if (url != oldUrl || h['plexToken'] != oldToken) library.resetClient();
  }

  /// A jukebox that is also the Plex server may reach Plex as "localhost";
  /// from here that's the jukebox's own address.
  String _fixLoopback(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return url;
    final loop = u.host == 'localhost' || u.host.startsWith('127.') || u.host == '::1';
    return loop ? u.replace(host: Uri.parse('http://$_address').host).toString() : url;
  }

  Future<void> _onMessage(dynamic raw) async {
    if (raw is! String || _disposed) return;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    switch (m['t']) {
      case 'hello':
        _applyHello(m);
      case 'prefs':
        onPrefs?.call((m['v'] as Map).cast<String, dynamic>());
      case 'host':
        onHost?.call(m);
      case 'reply':
        final c = _calls.remove(m['id']);
        if (c == null) return;
        if (m['error'] != null) {
          c.completeError(RemoteException('${m['error']}'));
        } else {
          c.complete(m['r']);
        }
      case 'state':
        // Rules first: the numbering settings shape the catalogue.
        if (!console) await settings.applyRules((m['rules'] as Map).cast<String, dynamic>());
        if (_disposed) return;
        _lastState = m;
        _applyState(m);
        _copyCatalogIfNeeded('${m['catalog'] ?? ''}');
      case 'progress':
        progress.value = (Duration(milliseconds: m['pos'] as int), Duration(milliseconds: m['dur'] as int));
    }
  }

  void _applyState(Map<String, dynamic> m) {
    List<QueueItem> items(Object? l) =>
        [for (final j in (l as List? ?? const [])) decodeItem(j as Map<String, dynamic>, library)];
    final cur = m['current'] as Map<String, dynamic>?;
    current = cur == null ? null : decodeItem(cur, library);
    queue
      ..clear()
      ..addAll(items(m['queue']));
    upcoming
      ..clear()
      ..addAll(items(m['upcoming']));
    playing = m['active'] == true;
    aiBusy = m['aiBusy'] == true;
    _jukeboxError = m['error'] as String?;
    remoteOutputName = m['output'] as String?;
    canPlay = m['canPlay'] != false; // older jukeboxes don't say
    progress.value = (Duration(milliseconds: m['pos'] as int? ?? 0), Duration(milliseconds: m['dur'] as int? ?? 0));
    notifyListeners();
  }

  // ------------------------------------------------------------- catalogue

  bool _copying = false;

  /// Copies the jukebox's library and selection numbers when they changed,
  /// so this wallbox shows the same albums under the same numbers.
  Future<void> _copyCatalogIfNeeded(String version) async {
    if (version.isEmpty || _copying) return;
    if (version == settings.mirroredCatalog && library.entries.isNotEmpty) return;
    _copying = true;
    library.setStatus(loading: true, status: 'Copying the library from $jukeboxName…');
    try {
      final numbers = await _getJson('/catalog/numbers');
      final res = await http.get(_url('/catalog/library'), headers: _auth);
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      if (_disposed) return;
      await library.importCatalog(utf8.decode(res.bodyBytes), jsonEncode(numbers['numbers']));
      settings.mirroredCatalog = '${numbers['version']}';
      // Songs in the queue can now show their selection numbers.
      if (_lastState case final s?) _applyState(s);
    } catch (e) {
      debugPrint('wallbox: catalogue copy failed: $e');
      library.setStatus(loading: false, status: '', error: 'Could not copy the library from $jukeboxName: $e');
    } finally {
      _copying = false;
    }
  }

  /// Settings → Reload library: copy it again even if it hasn't changed.
  Future<void> reloadCatalog() async {
    settings.mirroredCatalog = '';
    final v = _lastState?['catalog'];
    if (v != null) await _copyCatalogIfNeeded('$v');
  }

  // -------------------------------------------------------------- commands

  void _send(Map<String, Object?> msg) {
    final ws = _ws;
    if (ws == null) return;
    try {
      ws.sink.add(jsonEncode(msg));
    } catch (e) {
      debugPrint('wallbox send failed: $e');
    }
  }

  final _calls = <int, Completer<Object?>>{};
  int _callId = 0;

  /// Console: runs [method] on the server (see WallboxHost._call) and
  /// returns its result.
  Future<Object?> call(String method, [Map<String, Object?> args = const {}]) {
    if (_ws == null) return Future.error(RemoteException('Not connected to $jukeboxName'));
    final id = ++_callId;
    final c = _calls[id] = Completer<Object?>();
    _send({'t': 'call', 'id': id, 'm': method, 'a': args});
    return c.future;
  }

  /// Console: changes one of the server's settings (null removes it).
  void setPref(String key, Object? value) => _send({'t': 'pref', 'k': key, 'v': value});

  @override
  int requestAll(Iterable<Song> songs, {String? from}) {
    if (!connected) return 0;
    final added = <Song>[];
    for (final s in songs) {
      if (isQueued(s) || current?.song.key == s.key || added.any((a) => a.key == s.key)) continue;
      added.add(s);
    }
    if (added.isEmpty) return 0;
    // Show it at once; the jukebox's next update confirms it.
    queue.addAll(added.map((s) => QueueItem(s, library.entryOf(s), from: settings.wallboxName)));
    if (canPlay) current ??= queue.removeAt(0);
    notifyListeners();
    _send({'t': 'request', 'songs': [for (final s in added) s.toJson()]});
    return added.length;
  }

  @override
  void removeAt(int i) {
    if (!settings.allowDelete || i < 0 || i >= queue.length) return;
    final q = queue.removeAt(i);
    notifyListeners();
    _send({'t': 'remove', 'k': q.song.key});
  }

  @override
  void bump(int i) {
    if (!settings.allowBump || i <= 0 || i >= queue.length) return;
    final q = queue.removeAt(i);
    queue.insert(0, q);
    notifyListeners();
    _send({'t': 'bump', 'k': q.song.key});
  }

  @override
  void clearQueue() {
    if (!settings.allowClear || queue.isEmpty) return;
    final keys = [for (final q in queue) q.song.key];
    queue.clear();
    notifyListeners();
    _send({'t': 'clear', 'k': keys});
  }

  @override
  void skip() {
    if (settings.allowSkip && current != null) _send({'t': 'skip', 'k': current!.song.key});
  }

  @override
  Future<void> togglePause() async => _send({'t': 'pause'});

  // ----------------------------------------------------------------- http

  Future<Map<String, dynamic>> _getJson(String path) async {
    final res = await http.get(_url(path), headers: _auth).timeout(const Duration(seconds: 30));
    if (res.statusCode == 401) throw _Unpaired();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  // ------------------------------------------------------ setup (static)

  /// Asks the network for jukeboxes that accept wallboxes.
  static Future<List<FoundJukebox>> discover({Duration wait = const Duration(seconds: 2)}) async {
    final found = <String, FoundJukebox>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final s = sock;
      s.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = s.receive();
        if (d == null) return;
        try {
          final j = jsonDecode(utf8.decode(d.data)) as Map;
          if (j['app'] != 'DukeBoxarr') return;
          final addr = '${d.address.address}:${j['port'] ?? wallboxPort}';
          found[addr] = FoundJukebox('${j['name']}', addr);
        } catch (_) {}
      });
      // The general broadcast address, plus each network's x.y.z.255 (some
      // routers and Android only pass one or the other).
      final targets = {InternetAddress('255.255.255.255')};
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (a.isLoopback) continue;
          final p = a.address.split('.');
          targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
        }
      }
      for (var round = 0; round < 2; round++) {
        for (final t in targets) {
          try {
            s.send(utf8.encode(findMessage), t, discoveryPort);
          } catch (_) {}
        }
        await Future.delayed(wait ~/ 2);
      }
    } catch (e) {
      debugPrint('wallbox discovery failed: $e');
    } finally {
      sock?.close();
    }
    return found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  /// Pairs with the jukebox at [address] using the code it shows. Saves the
  /// pairing (which makes this device a wallbox) on success.
  static Future<void> pair(Settings settings, String address, String code) async {
    address = normalizeAddress(address);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    Map<String, dynamic> body;
    int status;
    try {
      final req = await client.postUrl(Uri.parse('http://$address/pair'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'code': code.trim(), 'id': settings.clientId}));
      final res = await req.close().timeout(const Duration(seconds: 10));
      status = res.statusCode;
      body = jsonDecode(await utf8.decodeStream(res)) as Map<String, dynamic>;
    } on SocketException catch (e) {
      throw PairingException('Can\'t reach a jukebox at $address (${e.osError?.message ?? e.message}). '
          'Check that Wallboxes is on in the jukebox\'s Settings and both are on the same network.');
    } on TimeoutException {
      throw PairingException('No answer from $address');
    } on FormatException {
      throw PairingException('$address is not a DukeBoxarr jukebox');
    } finally {
      client.close();
    }
    if (status != 200) throw PairingException('${body['error'] ?? 'Pairing failed (HTTP $status)'}');
    await settings.setPairing(
      address: address,
      token: body['token'] as String,
      name: body['name'] as String,
      jukebox: body['jukebox'] as String,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _ws?.sink.close();
    super.dispose();
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../admin.dart';
import '../core/foundation.dart';
import '../core/prefs.dart';
import '../plex_client.dart';
import '../wallbox/host.dart';
import '../wallbox/protocol.dart';

/// The server's wallbox host, plus what its web console needs: the web app's
/// files, signing in from a browser, a Plex proxy (so browsers never see the
/// Plex token, and artwork works without CORS), and the console's Settings
/// commands. See console/ for the browser side.
///
///   GET  /web/session   {token, name}, and a session cookie (or 401 if a
///                       password is needed)
///   POST /web/login     {password} -> as /web/session
///   GET  /plex/...      the Plex server's /..., with the token added
///   GET  anything else  the web app (build/web)
/// Console WebSocket commands (besides the wallbox ones):
///   {t: pref, k, v}           change a setting (see [_consoleKeys])
///   {t: call, id, m, a}       run method m -> {t: reply, id, r | error}
/// and the server sends {t: prefs, v} and {t: host, ...} when they change.
class ConsoleHost extends WallboxHost {
  final String webRoot;
  final String? password;
  final int _port;

  /// The address shown for pairing wallboxes (Docker hides the real one).
  final String? advertised;

  ConsoleHost(super.jukebox, {required this.webRoot, this.password, int? port, this.advertised})
    : _port = port ?? wallboxPort {
    settings.addListener(_schedulePrefs);
    library.addListener(_scheduleHost);
    jukebox.addListener(_scheduleHost);
    addListener(_scheduleHost);
    _initToken();
  }

  @override
  bool get alwaysOn => true;

  @override
  int get port => _port;

  @override
  List<String> get addresses => advertised != null ? [advertised!] : super.addresses;
  @override
  set addresses(List<String> v) => super.addresses = v;

  MapPrefs get _prefs => settings.prefs as MapPrefs;

  // ---------------------------------------------------------------- sign-in

  late String _consoleToken;

  /// One token for all browsers; a new one whenever the password changes,
  /// which signs every browser out.
  void _initToken() {
    final passHash = password == null ? '' : _fnv(password!);
    var t = _prefs.getString('consoleToken');
    if (t == null || _prefs.getString('consolePass') != passHash) {
      final r = Random.secure();
      t = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      _prefs.setString('consoleToken', t);
      _prefs.setString('consolePass', passHash);
    }
    _consoleToken = t;
  }

  static String _fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  @override
  PairedWallbox? authOther(String token) =>
      token == _consoleToken ? PairedWallbox('console', 'Web console', token, console: true) : null;

  void _session(HttpResponse res) {
    res.cookies.add(
      Cookie(WallboxHost.sessionCookie, _consoleToken)
        ..httpOnly = true
        ..path = '/'
        ..sameSite = SameSite.strict
        ..maxAge = 400 * 24 * 3600,
    );
    sendJson(res, {'token': _consoleToken, 'name': name, 'version': PlexClient.appVersion});
  }

  // ----------------------------------------------------------------- routes

  static const _wallboxPaths = {'/info', '/pair', '/hello', '/catalog/numbers', '/catalog/library', '/ws'};

  @override
  Future<bool> handleOther(HttpRequest req, PairedWallbox? w) async {
    final path = req.uri.path;
    final res = req.response;
    if (_wallboxPaths.contains(path)) return false;
    if (path == '/web/session') {
      if (password == null || (w?.console ?? false)) {
        _session(res);
      } else {
        res.statusCode = HttpStatus.unauthorized;
        sendJson(res, {'password': true});
      }
      return true;
    }
    if (path == '/web/login' && req.method == 'POST') {
      final body = jsonDecode(await utf8.decodeStream(req)) as Map;
      if (password == null || body['password'] == password) {
        _session(res);
      } else {
        await Future.delayed(const Duration(seconds: 1)); // slows guessing
        res.statusCode = HttpStatus.forbidden;
        sendJson(res, {'error': 'Wrong password'});
      }
      return true;
    }
    if (path.startsWith('/plex/')) {
      if (!(w?.console ?? false)) {
        res.statusCode = HttpStatus.unauthorized;
        await res.close();
      } else {
        await _proxy(req);
      }
      return true;
    }
    if (req.method == 'GET' || req.method == 'HEAD') {
      await _static(req);
      return true;
    }
    return false;
  }

  HttpClient? _plexHttp;

  Future<void> _proxy(HttpRequest req) async {
    final res = req.response;
    if (req.method != 'GET' && req.method != 'HEAD') {
      res.statusCode = HttpStatus.methodNotAllowed;
      return res.close();
    }
    if (settings.plexUrl.isEmpty) {
      res.statusCode = HttpStatus.serviceUnavailable;
      return res.close();
    }
    final q = Map.of(req.uri.queryParameters)
      ..remove('X-Plex-Token')
      ..remove('token');
    final base = Uri.parse(settings.plexUrl.replaceAll(RegExp(r'/+$'), ''));
    final target = base.replace(
      path: '${base.path}${req.uri.path.substring('/plex'.length)}',
      queryParameters: q.isEmpty ? null : q,
    );
    final client = _plexHttp ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      // plex.direct certificates match; a self-signed one on a LAN IP is the user's choice.
      ..badCertificateCallback = (_, host, _) => host == base.host;
    try {
      final preq = await client.openUrl(req.method, target);
      req.headers.forEach((k, v) {
        if (k.toLowerCase().startsWith('x-plex-') && k.toLowerCase() != 'x-plex-token') preq.headers.set(k, v);
      });
      preq.headers.set('Accept', req.headers.value('Accept') ?? 'application/json');
      preq.headers.set('X-Plex-Token', settings.plexToken);
      final pres = await preq.close().timeout(const Duration(seconds: 60));
      res.statusCode = pres.statusCode;
      if (pres.headers.contentType case final ct?) res.headers.contentType = ct;
      res.headers.set('Cache-Control', target.path.startsWith('/photo/') ? 'private, max-age=86400' : 'no-store');
      await res.addStream(pres);
      await res.close();
    } catch (e) {
      debugPrint('plex proxy: $e');
      try {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
      } catch (_) {}
    }
  }

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'json': 'application/json',
    'css': 'text/css',
    'png': 'image/png',
    'ico': 'image/x-icon',
    'svg': 'image/svg+xml',
    'wasm': 'application/wasm',
    'otf': 'font/otf',
    'ttf': 'font/ttf',
    'woff2': 'font/woff2',
    'bin': 'application/octet-stream',
    'txt': 'text/plain; charset=utf-8',
  };

  Future<void> _static(HttpRequest req) async {
    final res = req.response;
    final segs = req.uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs.any((s) => s == '..' || s == '.' || s.contains('\\') || s.contains(':'))) {
      res.statusCode = HttpStatus.notFound;
      return res.close();
    }
    var f = File([webRoot, ...segs].join('/'));
    if (segs.isEmpty || !await f.exists()) {
      // Paths without a file extension are app routes: serve the app.
      if (segs.isNotEmpty && segs.last.contains('.')) {
        res.statusCode = HttpStatus.notFound;
        return res.close();
      }
      f = File('$webRoot/index.html');
      if (!await f.exists()) {
        res.headers.contentType = ContentType.html;
        res.write(
          '<!doctype html><title>DukeBoxarr</title><body style="font-family:sans-serif">'
          '<h1>DukeBoxarr server</h1><p>The web app isn\'t installed (looked in $webRoot). '
          'Wallboxes can still connect.</p>',
        );
        return res.close();
      }
    }
    final modified = (await f.lastModified()).toUtc();
    final since = req.headers.ifModifiedSince;
    // Flutter's file names don't change between versions: always revalidate.
    res.headers.set('Cache-Control', 'no-cache');
    res.headers.set(HttpHeaders.lastModifiedHeader, HttpDate.format(modified));
    if (since != null && !modified.isAfter(since.add(const Duration(seconds: 1)))) {
      res.statusCode = HttpStatus.notModified;
      return res.close();
    }
    final ext = f.path.contains('.') ? f.path.substring(f.path.lastIndexOf('.') + 1).toLowerCase() : '';
    res.headers.set('Content-Type', _types[ext] ?? 'application/octet-stream');
    if (req.method == 'HEAD') return res.close();
    await res.addStream(f.openRead());
    await res.close();
  }

  // ------------------------------------------------------------- console

  Iterable<WebSocket> get _consoles => [
    for (final MapEntry(key: ws, value: w) in sockets.entries)
      if (w.console) ws,
  ];

  @override
  void onConsoleOpen(WebSocket ws) {
    send(ws, _prefsMsg());
    send(ws, _hostMsg());
  }

  Timer? _prefsTimer, _hostTimer;

  void _schedulePrefs() {
    if (_consoles.isEmpty) return;
    _prefsTimer ??= Timer(const Duration(milliseconds: 100), () {
      _prefsTimer = null;
      final m = _prefsMsg();
      for (final ws in _consoles) {
        send(ws, m);
      }
    });
    _scheduleHost();
  }

  void _scheduleHost() {
    if (_consoles.isEmpty) return;
    _hostTimer ??= Timer(const Duration(milliseconds: 200), () {
      _hostTimer = null;
      final m = _hostMsg();
      for (final ws in _consoles) {
        send(ws, m);
      }
    });
  }

  /// What the console's own Settings show. Tokens are replaced by a
  /// placeholder (the console only needs to know one is set).
  static const tokenPlaceholder = '••••••••';
  static const _hidden = {
    'history2', 'consoleToken', 'consolePass', 'pairedWallboxes', 'clientId', 'plexUserToken',
    'haToken', 'haWebhookId',
    // per-browser display settings
    'cardsPerPage', 'showInlineKeypad', 'showSharedPlaylists', 'fullScreen', 'keepScreenOn',
  };

  Map<String, Object?> _prefsMsg() => {
    't': 'prefs',
    'v': {
      for (final k in _prefs.getKeys())
        if (!_hidden.contains(k))
          k: k == 'plexToken' || k == 'plexAccountToken'
              ? ((_prefs.getString(k) ?? '').isEmpty ? '' : tokenPlaceholder)
              : _prefs.get(k),
    },
  };

  Map<String, Object?> _hostMsg() {
    final lib = LocalAdmin.libraryStatus(library);
    final online = onlineIds;
    return {
      't': 'host',
      'running': running,
      'addresses': addresses,
      'port': port,
      'error': error,
      'pairingCode': pairingCode,
      'paired': [
        for (final w in paired) {'id': w.id, 'name': w.name, 'online': online.contains(w.id)},
      ],
      'aiError': jukebox.aiError,
      'outputError': jukebox.outputError,
      'version': PlexClient.appVersion,
      'lib': {
        'loading': lib.loading,
        'status': lib.status,
        'error': lib.error,
        'songs': lib.songs,
        'entries': lib.entries,
        'syncedAt': lib.syncedAt?.millisecondsSinceEpoch,
      },
    };
  }

  /// Settings the console may change directly. Others change through calls
  /// (connect, switchUser, output) or not at all.
  static const _consoleKeys = {
    'allowDelete',
    'allowSkip',
    'allowBump',
    'allowClear',
    'allowAddCard',
    'randomWhenEmpty',
    'overlapSeconds',
    'reportToPlex',
    'aiEnabled',
    'ollamaUrl',
    'aiModel',
    'aiLookbackHours',
    'autoSyncHours',
    'albumMinTracks',
    'artistSinglesMin',
    'mixedSinglesSize',
    'jukeboxName',
    'adminPin',
    'checkUpdates',
  };

  @override
  void onConsoleCommand(WebSocket ws, Map m) {
    switch (m['t']) {
      case 'pref':
        final k = m['k'];
        final v = m['v'];
        if (k is! String || !_consoleKeys.contains(k) || (v != null && v is! String && v is! bool && v is! int)) {
          send(ws, _prefsMsg()); // undo the console's own copy of the change
          return;
        }
        _prefs.put(k, v);
        settings.changed();
      case 'call':
        final id = m['id'];
        final args = (m['a'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
        _call('${m['m']}', args).then(
          (r) => send(ws, {'t': 'reply', 'id': id, 'r': r}),
          onError: (Object e) => send(ws, {'t': 'reply', 'id': id, 'error': '$e'}),
        );
    }
  }

  /// A plex.tv sign-in waiting for "Save & connect".
  String? _pendingToken;

  Future<Object?> _call(String method, Map<String, dynamic> a) async {
    switch (method) {
      case 'pin':
        final p = await PlexClient.createPin(settings.clientId);
        return {'id': p.id, 'code': p.code};
      case 'pinCheck':
        final t = await PlexClient.checkPin(settings.clientId, a['id'] as int);
        if (t == null) return null;
        _pendingToken = t;
        return tokenPlaceholder;
      case 'connect':
        var token = '${a['token'] ?? ''}'.trim();
        if (token.isEmpty || token == tokenPlaceholder) token = _pendingToken ?? settings.plexAccountToken;
        final oldUrl = settings.plexUrl, oldToken = settings.plexAccountToken;
        final r = await LocalAdmin.connectPlex(settings, library, '${a['url']}', token, '${a['lib'] ?? ''}');
        _pendingToken = null;
        if (library.entries.isEmpty || oldUrl != settings.plexUrl || oldToken != settings.plexAccountToken) {
          unawaited(library.sync());
        }
        return {'sections': r.sections, 'library': r.library};
      case 'sync':
        unawaited(library.sync());
        return null;
      case 'homeUsers':
        final users = await PlexClient.homeUsers(settings.clientId, settings.plexAccountToken);
        return [
          for (final u in users)
            {
              'uuid': u.uuid,
              'title': u.title,
              'thumb': u.thumb,
              'admin': u.admin,
              'protected': u.protected,
              'restricted': u.restricted,
            },
        ];
      case 'switchUser':
        await LocalAdmin.switchPlexUser(
          settings,
          library,
          PlexHomeUser(uuid: '${a['uuid']}', title: '${a['title']}', admin: a['admin'] == true),
          a['pin'] as String?,
        );
        return null;
      case 'players':
        final found = await library.client.players(plexTvToken: settings.plexTvToken);
        return [
          for (final p in found) {'id': p.id, 'name': p.name, 'product': p.product, 'uris': p.uris},
        ];
      case 'output':
        await settings.setOutput('${a['id'] ?? ''}', '${a['name'] ?? ''}', [
          for (final u in (a['uris'] as List? ?? const [])) '$u',
        ]);
        await jukebox.applyOutputSetting();
        return null;
      case 'aiModels':
        return await jukebox.ai.models();
      case 'rebuild':
        await library.rebuildCatalog(renumber: a['renumber'] == true);
        return null;
      case 'pairStart':
        startPairing();
        return null;
      case 'pairStop':
        stopPairing();
        return null;
      case 'wbRename':
        rename('${a['id']}', '${a['name']}');
        return null;
      case 'wbRemove':
        remove('${a['id']}');
        return null;
    }
    throw Exception('Unknown command: $method');
  }

  @override
  void dispose() {
    settings.removeListener(_schedulePrefs);
    library.removeListener(_scheduleHost);
    jukebox.removeListener(_scheduleHost);
    _prefsTimer?.cancel();
    _hostTimer?.cancel();
    _plexHttp?.close(force: true);
    super.dispose();
  }
}

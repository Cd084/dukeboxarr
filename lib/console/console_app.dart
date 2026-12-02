import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../browse.dart';
import '../core/prefs.dart';
import '../library.dart';
import '../main.dart' show DukeBoxarrApp;
import '../plex_client.dart';
import '../settings.dart';
import '../ui/theme.dart';
import '../updates.dart';
import '../wallbox/client.dart';
import 'console_admin.dart';
import 'console_prefs.dart';

/// The web console: the DukeBoxarr server's screen, in a browser. It is a
/// wallbox of the server that also shows and changes the server's Settings.
Future<void> runConsole() async {
  PlexClient.deviceLabel = 'Web';
  runApp(_ConsoleRoot(await loadPrefs()));
}

class _ConsoleRoot extends StatefulWidget {
  final Prefs local;
  const _ConsoleRoot(this.local);

  @override
  State<_ConsoleRoot> createState() => _ConsoleRootState();
}

class _Graph {
  final ConsolePrefs prefs;
  final Settings settings;
  final Library library;
  final WallboxJukebox jukebox;
  final Browse browse;
  final ConsoleAdmin admin;
  final ConsoleWallboxes wallboxes;
  final Updates updates;
  _Graph(this.prefs, this.settings, this.library, this.jukebox, this.browse, this.admin, this.wallboxes, this.updates);

  void dispose() {
    jukebox.dispose();
    admin.dispose();
    wallboxes.dispose();
    library.dispose();
  }
}

class _ConsoleRootState extends State<_ConsoleRoot> {
  _Graph? _graph;
  bool _needPassword = false;
  String? _message;
  bool _busy = false;
  Timer? _retry;
  final _password = TextEditingController();

  Uri _api(String path) => Uri.parse('${Uri.base.origin}$path');

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _retry?.cancel();
    _graph?.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    _retry?.cancel();
    try {
      final res = await http.get(_api('/web/session')).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      if (res.statusCode == 401) {
        setState(() {
          _needPassword = true;
          _message = null;
        });
      } else if (res.statusCode == 200) {
        await _ready(jsonDecode(res.body) as Map<String, dynamic>);
      } else {
        throw Exception('HTTP ${res.statusCode}');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Can\'t reach the DukeBoxarr server ($e). Trying again…');
      _retry = Timer(const Duration(seconds: 3), _start);
    }
  }

  Future<void> _login() async {
    setState(() => _busy = true);
    try {
      final res = await http.post(
        _api('/web/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'password': _password.text}),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        _password.clear();
        await _ready(jsonDecode(res.body) as Map<String, dynamic>);
      } else {
        setState(() => _message = 'Wrong password');
      }
    } catch (e) {
      if (mounted) setState(() => _message = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ready(Map<String, dynamic> session) async {
    PlexClient.appVersion = '${session['version'] ?? PlexClient.appVersion}';
    final prefs = ConsolePrefs(widget.local);
    await prefs.put('jukeboxAddress', Uri.base.authority);
    await prefs.put('jukeboxToken', '${session['token']}');
    await prefs.put('pairedJukeboxName', '${session['name']}');
    final settings = await Settings.load(prefs);
    final library = Library(
      settings,
      mirror: true,
      clientFactory: () => PlexClient('${Uri.base.origin}/plex', '', settings.clientId),
    );
    final jukebox = WallboxJukebox(library, settings, ready: library.init(), console: true);
    final admin = ConsoleAdmin(jukebox);
    final wallboxes = ConsoleWallboxes(jukebox);
    prefs.send = jukebox.setPref;
    jukebox.onPrefs = (v) {
      final first = !prefs.received;
      prefs.applyServer(v);
      settings.changed();
      if (first && mounted) setState(() {});
    };
    jukebox.onHost = (h) {
      admin.apply(h);
      wallboxes.apply(h);
    };
    jukebox.onSignedOut = () {
      final g = _graph;
      setState(() => _graph = null);
      WidgetsBinding.instance.addPostFrameCallback((_) => g?.dispose());
      _start();
    };
    setState(() {
      _needPassword = false;
      _message = null;
      _graph = _Graph(prefs, settings, library, jukebox, Browse(library), admin, wallboxes, Updates(settings));
    });
  }

  @override
  Widget build(BuildContext context) {
    final g = _graph;
    if (g != null && g.prefs.received) {
      return AppScope(
        key: ValueKey(g),
        settings: g.settings,
        library: g.library,
        jukebox: g.jukebox,
        browse: g.browse,
        wallboxHost: g.wallboxes,
        admin: g.admin,
        updates: g.updates,
        child: const DukeBoxarrApp(),
      );
    }
    return MaterialApp(
      title: 'DukeBoxarr',
      debugShowCheckedModeBanner: false,
      theme: Jb.theme(),
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'DukeBoxarr',
                    style: TextStyle(color: Jb.neon, fontSize: 40, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 24),
                  if (_needPassword) ...[
                    TextField(
                      controller: _password,
                      obscureText: true,
                      autofocus: true,
                      style: const TextStyle(fontSize: 18),
                      decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
                      onSubmitted: (_) => _login(),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
                      onPressed: _busy ? null : _login,
                      child: const Text('SIGN IN'),
                    ),
                  ] else if (_message == null)
                    const CircularProgressIndicator(color: Jb.neon),
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _message!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _needPassword ? Colors.redAccent : Jb.chrome, fontSize: 16),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

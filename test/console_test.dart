import 'dart:convert';
import 'dart:io';

import 'package:dukebox/console/console_admin.dart';
import 'package:dukebox/console/console_prefs.dart';
import 'package:dukebox/core/prefs.dart';
import 'package:dukebox/core/store.dart';
import 'package:dukebox/jukebox.dart';
import 'package:dukebox/library.dart';
import 'package:dukebox/output.dart';
import 'package:dukebox/server/console_host.dart';
import 'package:dukebox/settings.dart';
import 'package:dukebox/wallbox/client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fakes.dart';

Future<void> until(bool Function() ok, {String? reason}) async {
  for (var i = 0; i < 750; i++) {
    if (ok()) return;
    await Future.delayed(const Duration(milliseconds: 20));
  }
  fail('timed out waiting${reason == null ? '' : ' for $reason'}');
}

/// The server (a jukebox with no speakers) and its web console, over loopback.
void main() {
  // Port 0: the system picks a free one (fixed ports can still be held by
  // the previous test on Windows).
  late int port;
  late Settings serverSettings;
  late HostJukebox jukebox;
  late ConsoleHost host;
  final open = <void Function()>[];

  Future<ConsoleHost> startHost({String? password}) async {
    final h = ConsoleHost(jukebox, webRoot: '${Directory.systemTemp.path}/no-web', password: password, port: 0);
    await until(() => h.running || h.error != null, reason: 'server start');
    expect(h.error, isNull);
    return h;
  }

  setUp(() async {
    serverSettings = await Settings.load(MapPrefs({
      'plexUrl': 'http://localhost:32400',
      'plexToken': 'secret-token',
      'plexAccountToken': 'secret-token',
      'randomWhenEmpty': false,
    }));
    final lib = Library(serverSettings, store: MemoryStore())..songs = {for (var i = 1; i <= 9; i++) '$i': song('$i')};
    jukebox = HostJukebox(lib, serverSettings, NoOutput());
    host = await startHost();
    port = host.listeningPort!;
  });

  tearDown(() async {
    for (final f in open.reversed) {
      f();
    }
    open.clear();
    host.dispose();
    jukebox.dispose();
    await Future.delayed(const Duration(milliseconds: 100));
  });

  /// A browser: the console's settings, library mirror and connection.
  Future<({ConsolePrefs prefs, Settings settings, WallboxJukebox jb, ConsoleAdmin admin, ConsoleWallboxes wb})>
      console() async {
    final session = jsonDecode((await http.get(Uri.parse('http://127.0.0.1:$port/web/session'))).body) as Map;
    final prefs = ConsolePrefs(MapPrefs());
    await prefs.put('jukeboxAddress', '127.0.0.1:$port');
    await prefs.put('jukeboxToken', '${session['token']}');
    final settings = await Settings.load(prefs);
    final lib = Library(settings, mirror: true, store: MemoryStore());
    final jb = WallboxJukebox(lib, settings, console: true);
    final admin = ConsoleAdmin(jb);
    final wb = ConsoleWallboxes(jb);
    prefs.send = jb.setPref;
    jb.onPrefs = (v) {
      prefs.applyServer(v);
      settings.changed();
    };
    jb.onHost = (h) {
      admin.apply(h);
      wb.apply(h);
    };
    open.add(jb.dispose);
    await until(() => prefs.received, reason: 'settings from the server');
    return (prefs: prefs, settings: settings, jb: jb, admin: admin, wb: wb);
  }

  test('the console mirrors the server settings without its tokens, and may change only some', () async {
    final c = await console();
    expect(c.settings.plexUrl, 'http://localhost:32400');
    expect(c.settings.plexToken, ConsoleHost.tokenPlaceholder);
    expect(c.settings.isConfigured, isTrue);
    expect(jsonEncode(c.prefs.values), isNot(contains('secret-token')));

    c.settings.allowSkip = false;
    await until(() => !serverSettings.allowSkip, reason: 'allowSkip on the server');

    // Not changeable from the console (the connection goes through connect).
    await c.prefs.put('plexUrl', 'http://elsewhere:32400');
    // Display settings stay in the browser.
    c.settings.cardsPerPage = 6;
    await Future.delayed(const Duration(milliseconds: 300));
    expect(serverSettings.plexUrl, 'http://localhost:32400');
    expect(serverSettings.cardsPerPage, 4);
    expect(c.prefs.local.getInt('cardsPerPage'), 6);
    // The server's next update puts the real value back in the mirror.
    expect(c.settings.plexUrl, 'http://localhost:32400');
  });

  test('requests wait in the queue until a Plex player is chosen', () async {
    final c = await console();
    c.jb.request(song('3'));
    await until(() => jukebox.queue.length == 1, reason: 'request on the server');
    expect(jukebox.queue.single.from, isNull, reason: 'the console is the jukebox\'s own screen');
    expect(jukebox.current, isNull);
    expect(jukebox.playbackError, HostJukebox.noOutputMessage);
    await until(() => !c.jb.canPlay && c.jb.queue.length == 1 && c.jb.current == null, reason: 'state');
  });

  test('pairing wallboxes and calls run on the server', () async {
    final c = await console();
    c.wb.startPairing();
    await until(() => host.pairingCode != null && c.wb.pairingCode == host.pairingCode, reason: 'pairing code');
    expect(c.wb.running, isTrue);

    await c.admin.rebuildCatalog();
    await expectLater(c.jb.call('nonsense'), throwsA(isA<RemoteException>()));
  });

  test('a password keeps browsers out until they sign in', () async {
    final locked = await startHost(password: 'hunter2');
    open.add(locked.dispose);
    final base = 'http://127.0.0.1:${locked.listeningPort}';
    expect((await http.get(Uri.parse('$base/web/session'))).statusCode, 401);
    expect((await http.get(Uri.parse('$base/plex/library/sections'))).statusCode, 401);
    final wrong = await http.post(Uri.parse('$base/web/login'), body: jsonEncode({'password': 'nope'}));
    expect(wrong.statusCode, 403);
    final ok = await http.post(Uri.parse('$base/web/login'), body: jsonEncode({'password': 'hunter2'}));
    expect(ok.statusCode, 200);
    final cookie = ok.headers['set-cookie']!.split(';').first;
    final again = await http.get(Uri.parse('$base/web/session'), headers: {'Cookie': cookie});
    expect(again.statusCode, 200);
  });

  test('paired wallboxes cannot change the server settings', () async {
    host.startPairing();
    final wbSettings = await Settings.load(MapPrefs({'role': 'wallbox'}));
    await WallboxJukebox.pair(wbSettings, '127.0.0.1:$port', host.pairingCode!);
    final wb = WallboxJukebox(Library(wbSettings, store: MemoryStore()), wbSettings);
    open.add(wb.dispose);
    await until(() => wb.connected, reason: 'wallbox connected');
    wb.setPref('allowSkip', false);
    await Future.delayed(const Duration(milliseconds: 300));
    expect(serverSettings.allowSkip, isTrue);
  });
}

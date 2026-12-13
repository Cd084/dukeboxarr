import 'package:dukebox/jukebox.dart';
import 'package:dukebox/library.dart';
import 'package:dukebox/settings.dart';
import 'package:dukebox/wallbox/client.dart';
import 'package:dukebox/wallbox/host.dart';
import 'package:dukebox/wallbox/protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

/// Waits (in real time) until [ok] holds.
Future<void> until(bool Function() ok, {String? reason}) async {
  for (var i = 0; i < 250; i++) {
    if (ok()) return;
    await Future.delayed(const Duration(milliseconds: 20));
  }
  fail('timed out waiting${reason == null ? '' : ' for $reason'}');
}

/// A real jukebox server and a real wallbox talking over loopback.
void main() {
  late Settings hostSettings, wbSettings;
  late HostJukebox jukebox;
  late WallboxHost host;
  late Library wbLib;
  WallboxJukebox? wallbox;

  setUp(() async {
    // Each load after setMockInitialValues gets its own SharedPreferences
    // instance, so the two devices keep separate settings.
    SharedPreferences.setMockInitialValues({
      'plexUrl': 'http://localhost:32400',
      'plexToken': 'plex-token',
      'randomWhenEmpty': false,
      'wallboxesEnabled': true,
      'jukeboxName': 'Lounge',
    });
    hostSettings = await Settings.load();
    final lib = Library(hostSettings)..songs = {for (var i = 1; i <= 9; i++) '$i': song('$i')};
    jukebox = HostJukebox(lib, hostSettings, FakeOutput());
    host = WallboxHost(jukebox);
    await until(() => host.running || host.error != null, reason: 'server start');
    expect(host.error, isNull);

    SharedPreferences.setMockInitialValues({'role': 'wallbox'});
    wbSettings = await Settings.load();
    wbLib = Library(wbSettings)..songs = {for (var i = 1; i <= 9; i++) '$i': song('$i')};
  });

  tearDown(() async {
    wallbox?.dispose();
    wallbox = null;
    host.dispose();
    jukebox.dispose();
    await Future.delayed(const Duration(milliseconds: 100)); // let the port close
  });

  Future<void> pairAndConnect() async {
    host.startPairing();
    await WallboxJukebox.pair(wbSettings, '127.0.0.1', host.pairingCode!);
    final wb = wallbox = WallboxJukebox(wbLib, wbSettings);
    await until(() => wb.connected, reason: 'connection');
  }

  test('pairing needs the code the jukebox shows, and only works once', () async {
    expect(() => WallboxJukebox.pair(wbSettings, '127.0.0.1', '123456'), throwsA(isA<PairingException>()),
        reason: 'not pairing');
    host.startPairing();
    final code = host.pairingCode!;
    final wrong = code == '000000' ? '111111' : '000000';
    await expectLater(WallboxJukebox.pair(wbSettings, '127.0.0.1', wrong), throwsA(isA<PairingException>()));
    await WallboxJukebox.pair(wbSettings, '127.0.0.1', code);
    expect(wbSettings.isConfigured, isTrue);
    expect(wbSettings.isWallbox, isTrue);
    expect(wbSettings.wallboxName, 'Wallbox 1');
    expect(wbSettings.pairedJukeboxName, 'Lounge');
    expect(wbSettings.jukeboxAddress, '127.0.0.1:$wallboxPort');
    expect(host.pairingCode, isNull, reason: 'a code works once');
  });

  test('five wrong codes end pairing', () async {
    host.startPairing();
    final wrong = host.pairingCode == '000000' ? '111111' : '000000';
    for (var i = 0; i < 5; i++) {
      await expectLater(WallboxJukebox.pair(wbSettings, '127.0.0.1', wrong), throwsA(isA<PairingException>()));
    }
    expect(host.pairingCode, isNull);
  });

  test('wallbox requests land in the jukebox queue, tagged with its name', () async {
    await pairAndConnect();
    final wb = wallbox!;
    expect(wbSettings.plexToken, 'plex-token', reason: 'gets the Plex connection for artwork');
    expect(wbSettings.plexUrl, 'http://127.0.0.1:32400', reason: 'localhost means the jukebox');

    expect(wb.requestAll([song('1'), song('2'), song('3')]), 3);
    expect(wb.current?.song.key, '1', reason: 'shown at once');
    await until(() => jukebox.queue.length == 2);
    expect(jukebox.current?.song.key, '1');
    expect(jukebox.queue.map((q) => q.from), ['Wallbox 1', 'Wallbox 1']);

    // The jukebox's own requests show on the wallbox too.
    jukebox.request(song('4'));
    await until(() => wb.queue.length == 3);
    expect(wb.queue.map((q) => q.song.key), ['2', '3', '4']);
    expect(wb.queue.last.from, isNull);
    expect(wb.requestAll([song('4')]), 0, reason: 'already queued');
  });

  test('the jukebox\'s queue rules apply on the wallbox', () async {
    hostSettings.allowBump = false;
    await pairAndConnect();
    final wb = wallbox!;
    wb.requestAll([song('1'), song('2'), song('3')]);
    await until(() => jukebox.queue.length == 2 && wb.queue.length == 2);
    await until(() => !wbSettings.allowBump, reason: 'rules copied');

    wb.bump(1);
    await Future.delayed(const Duration(milliseconds: 200));
    expect(jukebox.queue.map((q) => q.song.key), ['2', '3'], reason: 'bump not allowed');

    hostSettings.allowBump = true;
    await until(() => wbSettings.allowBump);
    wb.bump(1);
    await until(() => jukebox.queue.first.song.key == '3');

    hostSettings.allowDelete = false;
    await until(() => !wbSettings.allowDelete);
    wb.removeAt(0);
    await Future.delayed(const Duration(milliseconds: 200));
    expect(jukebox.queue.length, 2, reason: 'removing not allowed');

    wb.skip();
    await until(() => jukebox.current?.song.key == '3', reason: 'skip allowed');

    wb.requestAll([song('4'), song('5')]);
    await until(() => jukebox.queue.length == 3 && wb.queue.length == 3);
    hostSettings.allowClear = false;
    await until(() => !wbSettings.allowClear);
    wb.clearQueue();
    await Future.delayed(const Duration(milliseconds: 200));
    expect(jukebox.queue.length, 3, reason: 'clearing locked');
    hostSettings.allowClear = true;
    await until(() => wbSettings.allowClear);
    wb.clearQueue();
    await until(() => jukebox.queue.isEmpty && wb.queue.isEmpty);
    expect(jukebox.current?.song.key, '3', reason: 'current song keeps playing');
  });

  test('renaming and removing a wallbox reach it', () async {
    await pairAndConnect();
    final id = host.paired.single.id;
    await until(() => host.onlineIds.contains(id));

    host.rename(id, 'Patio');
    await until(() => wbSettings.wallboxName == 'Patio');

    host.remove(id);
    await until(() => !wbSettings.isConfigured, reason: 'unpaired');
    expect(wbSettings.isWallbox, isTrue, reason: 'back to wallbox setup');
  });

  test('normalizeAddress', () {
    expect(normalizeAddress(' 192.168.1.5 '), '192.168.1.5:$wallboxPort');
    expect(normalizeAddress('http://jukebox.local:5000/'), 'jukebox.local:5000');
  });
}

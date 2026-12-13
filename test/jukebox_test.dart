import 'package:dukebox/jukebox.dart';
import 'package:fake_async/fake_async.dart';
import 'package:dukebox/library.dart';
import 'package:dukebox/models.dart';
import 'package:dukebox/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  late HostJukebox jb;
  late FakeOutput out;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'plexUrl': 'http://x', 'plexToken': 't'});
    final settings = await Settings.load();
    final lib = Library(settings)
      ..songs = {for (var i = 1; i <= 40; i++) '$i': song('$i')};
    out = FakeOutput();
    jb = HostJukebox(lib, settings, out);
  });

  test('first request plays at once; later ones queue; duplicates skipped', () async {
    jb.request(song('1'));
    await pumpEventQueue();
    expect(jb.current?.song.key, '1');
    expect(jb.requestAll([song('2'), song('3'), song('2'), song('1')]), 2);
    expect(jb.queue.map((q) => q.song.key), ['2', '3']);
    expect(jb.nextUp?.song.key, '2');
  });

  test('bump moves a song to the front', () async {
    jb.request(song('1'));
    jb.requestAll([song('2'), song('3'), song('4')]);
    jb.bump(2);
    expect(jb.queue.map((q) => q.song.key), ['4', '2', '3']);
    jb.settings.allowBump = false;
    jb.bump(2);
    expect(jb.queue.map((q) => q.song.key), ['4', '2', '3']);
  });

  test('clear queue empties requests only when allowed', () async {
    jb.request(song('1'));
    jb.requestAll([song('2'), song('3')]);
    jb.settings.allowClear = false;
    jb.clearQueue();
    expect(jb.queue.length, 2, reason: 'clearing locked');
    jb.settings.allowClear = true;
    jb.clearQueue();
    expect(jb.queue, isEmpty);
    expect(jb.current?.song.key, '1', reason: 'current song keeps playing');
  });

  test('request waits for the current random song, then plays next', () async {
    await jb.togglePause(); // nothing queued: starts random play
    expect(jb.current?.source, Source.random);
    expect(jb.nextUp?.source, Source.random, reason: 'a random pick is lined up');
    // Not the random song that's playing (requesting that does nothing).
    final req = jb.current?.song.key == '5' ? '6' : '5';
    jb.request(song(req));
    expect(jb.current?.source, Source.random, reason: 'current song is not interrupted');
    expect(jb.nextUp?.song.key, req);
    out.finish();
    await pumpEventQueue();
    expect(jb.current?.song.key, req);
  });

  test('song overlap starts the next song before the current one ends', () async {
    jb.settings.overlapSeconds = 2;
    jb.request(song('1'));
    jb.request(song('2'));
    await pumpEventQueue();
    out.tick(const Duration(seconds: 100), const Duration(seconds: 200));
    await pumpEventQueue();
    expect(out.overlapped, isEmpty, reason: 'not yet inside the 2 s window');
    out.tick(const Duration(milliseconds: 198500), const Duration(seconds: 200));
    await pumpEventQueue();
    expect(out.overlapped, ['2']);
    expect(jb.current?.song.key, '2');
  });

  test('no overlap when it is off, or when nothing is lined up', () async {
    jb.settings.randomWhenEmpty = false;
    jb.request(song('1'));
    await pumpEventQueue();
    jb.settings.overlapSeconds = 2;
    out.tick(const Duration(milliseconds: 198500), const Duration(seconds: 200));
    await pumpEventQueue();
    expect(out.overlapped, isEmpty, reason: 'queue empty and random off');
    expect(jb.current?.song.key, '1', reason: 'the last song keeps playing to its end');
  });

  /// A jukebox built inside fake time, so its retry timers follow async.elapse.
  (HostJukebox, FakeOutput) fakeJukebox(FakeAsync async) {
    SharedPreferences.setMockInitialValues({'plexUrl': 'http://x', 'plexToken': 't', 'randomWhenEmpty': false});
    late Settings settings;
    Settings.load().then((s) => settings = s);
    async.flushMicrotasks();
    final lib = Library(settings)..songs = {for (var i = 1; i <= 5; i++) '$i': song('$i')};
    final out = FakeOutput();
    return (HostJukebox(lib, settings, out), out);
  }

  test('a failing song is retried, then playback stops without losing the queue', () {
    fakeAsync((async) {
      final (jb, out) = fakeJukebox(async);
      jb.requestAll([song('1'), song('2'), song('3')]);
      async.flushMicrotasks();
      expect(jb.current?.song.key, '1');

      // Every load fails, and the player reports two errors per failure (as mpv does).
      for (var i = 0; i < 12 && jb.current != null; i++) {
        out.fail();
        out.fail();
        async.elapse(const Duration(seconds: 10));
      }
      expect(jb.current, isNull, reason: 'stopped instead of skipping through the queue');
      expect(jb.playbackError, isNotNull);
      expect(jb.queue.map((q) => q.song.key), ['1', '2', '3'],
          reason: 'failed requests go back in front, once each; nothing is lost');
      expect(out.played.where((u) => u.contains('/p/1')).length, 4, reason: 'played once + 3 retries');
      expect(out.played.where((u) => u.contains('/p/3')), isEmpty, reason: 'gave up before trying song 3');
    });
  });

  test('a brief network blip recovers on retry without skipping', () {
    fakeAsync((async) {
      final (jb, out) = fakeJukebox(async);
      jb.requestAll([song('1'), song('2')]);
      async.flushMicrotasks();
      out.fail();
      async.elapse(const Duration(seconds: 3)); // retried
      expect(out.played.where((u) => u.contains('/p/1')).length, 2);
      out.tick(const Duration(seconds: 5), const Duration(seconds: 200)); // playing again
      async.flushMicrotasks();
      expect(jb.current?.song.key, '1');
      expect(jb.queue.map((q) => q.song.key), ['2']);
      expect(jb.playbackError, isNull);
    });
  });
}

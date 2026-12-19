import 'package:dukebox/browse.dart';
import 'package:dukebox/jukebox.dart';
import 'package:dukebox/library.dart';
import 'package:dukebox/models.dart';
import 'package:dukebox/settings.dart';
import 'package:dukebox/ui/home.dart';
import 'package:dukebox/ui/theme.dart';
import 'package:dukebox/updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  /// One album per letter, numbered A–Z.
  Future<AppScope> scope({List<String> before = const []}) async {
    SharedPreferences.setMockInitialValues({'plexUrl': 'http://x', 'plexToken': 't', 'checkUpdates': false});
    final settings = await Settings.load();
    final lib = Library(settings);
    var n = 0;
    lib.entries = [
      for (final k in before)
        Entry(id: k, kind: EntryKind.values.first, title: k, artist: k, sortKey: k, songs: [song('${++n}')])
          ..number = n,
      for (final l in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''))
        Entry(
            id: l, kind: EntryKind.values.first, title: '$l album', artist: '$l artist',
            sortKey: '${l.toLowerCase()} artist', songs: [song('${++n}')])
          ..number = n,
    ];
    return AppScope(
      settings: settings,
      library: lib,
      jukebox: HostJukebox(lib, settings, FakeOutput()),
      browse: Browse(lib),
      updates: Updates(settings),
      child: MaterialApp(theme: Jb.theme(), home: const HomeScreen()),
    );
  }

  for (final (name, size) in const [
    ('landscape tablet', Size(1280, 800)),
    ('portrait tablet', Size(800, 1280)),
    ('small portrait tablet', Size(720, 1100)),
    ('desktop', Size(1920, 1080)),
  ]) {
    testWidgets('letters can be tapped on a $name', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final app = await scope();
      await t.pumpWidget(app);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'no layout overflow');

      final m = find.text('M');
      expect(t.getSize(m).width, greaterThan(10));
      // The letter's whole button is a decent touch target.
      final button = find.ancestor(of: m, matching: find.byType(InkWell)).first;
      expect(t.getSize(button).width, greaterThanOrEqualTo(38));

      await t.tap(m);
      await t.pumpAndSettle();
      expect(app.browse.anchor?.id, 'M');
      for (final b in ['RANDOM', 'SEARCH', 'PLAYLISTS', 'KEYPAD']) {
        expect(find.text(b), findsOneWidget);
      }
      app.updates.dispose();
      (app.jukebox as HostJukebox).dispose();
    });
  }

  // A Plex artist sorted as "[unknown]" made every letter land on it: in
  // uppercase "[" comes after "Z".
  testWidgets('letters skip entries that start with a symbol', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // 4 cards a page: with two entries first, C and K start pages.
    final app = await scope(before: ['1975, the', '[unknown]']);
    await t.pumpWidget(app);
    await t.pumpAndSettle();
    await t.tap(find.text('K'));
    await t.pumpAndSettle();
    expect(app.browse.anchor?.id, 'K');
    await t.tap(find.text('C'));
    await t.pumpAndSettle();
    expect(app.browse.anchor?.id, 'C');
    await t.tap(find.text('#'));
    await t.pumpAndSettle();
    expect(app.browse.anchor?.id, '1975, the');
    app.updates.dispose();
    (app.jukebox as HostJukebox).dispose();
  });
}

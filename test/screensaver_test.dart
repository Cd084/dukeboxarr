import 'package:dukebox/browse.dart';
import 'package:dukebox/jukebox.dart';
import 'package:dukebox/library.dart';
import 'package:dukebox/settings.dart';
import 'package:dukebox/ui/screensaver.dart';
import 'package:dukebox/updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  const wake = 'Touch to open DukeBoxarr';

  Future<(AppScope, List<int>)> scope(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues({'checkUpdates': false, ...prefs});
    final settings = await Settings.load();
    final lib = Library(settings);
    final taps = <int>[];
    final app = AppScope(
      settings: settings,
      library: lib,
      jukebox: HostJukebox(lib, settings, FakeOutput()),
      browse: Browse(lib),
      updates: Updates(settings),
      child: MaterialApp(
        builder: (context, child) => Screensaver(child: child!),
        home: Scaffold(body: Center(child: ElevatedButton(onPressed: () => taps.add(1), child: const Text('PRESS')))),
      ),
    );
    return (app, taps);
  }

  void done(AppScope app) {
    app.updates.dispose();
    (app.jukebox as HostJukebox).dispose();
  }

  testWidgets('shows after the idle time and the waking touch presses nothing', (t) async {
    final (app, taps) = await scope({});
    await t.pumpWidget(app);
    await t.pump(const Duration(minutes: 59));
    expect(find.text(wake), findsNothing);

    // A touch restarts the hour.
    await t.tap(find.text('PRESS'));
    expect(taps.length, 1);
    await t.pump(const Duration(minutes: 59));
    expect(find.text(wake), findsNothing);
    await t.pump(const Duration(minutes: 1, seconds: 1));
    await t.pump();
    expect(find.text(wake), findsOneWidget);

    // The text moves.
    final a = t.getCenter(find.text(wake));
    await t.pump(const Duration(seconds: 5));
    expect(t.getCenter(find.text(wake)), isNot(a));

    await t.tap(find.text('PRESS'), warnIfMissed: false);
    await t.pump();
    expect(find.text(wake), findsNothing);
    expect(taps.length, 1, reason: 'the waking touch must not press the button');
    await t.tap(find.text('PRESS'));
    expect(taps.length, 2);
    done(app);
  });

  testWidgets('Off never shows it; Try it does', (t) async {
    final (app, _) = await scope({'screensaverMinutes': 0});
    await t.pumpWidget(app);
    await t.pump(const Duration(hours: 5));
    expect(find.text(wake), findsNothing);
    Screensaver.preview();
    await t.pump();
    expect(find.text(wake), findsOneWidget);
    done(app);
  });
}

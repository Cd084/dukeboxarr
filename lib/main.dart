import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'battery_care.dart';
import 'browse.dart';
import 'fullscreen.dart';
import 'admin.dart';
import 'console/console_app.dart';
import 'jukebox.dart';
import 'library.dart';
import 'local_output.dart';
import 'media_session.dart';
import 'plex_client.dart';
import 'power.dart';
import 'settings.dart';
import 'updates.dart';
import 'ui/home.dart';
import 'ui/screensaver.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';
import 'wallbox/client.dart';
import 'wallbox/host.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // In a browser this is the DukeBoxarr server's web console.
  if (kIsWeb) return runConsole();
  MediaKit.ensureInitialized();
  await initWindow();
  PlexClient.appVersion = (await PackageInfo.fromPlatform()).version;
  if (Platform.isAndroid) {
    final a = await DeviceInfoPlugin().androidInfo;
    PlexClient.deviceLabel = a.model.toLowerCase().startsWith(a.manufacturer.toLowerCase())
        ? a.model
        : '${a.manufacturer} ${a.model}';
  } else if (Platform.isIOS) {
    // iOS 16+ reports a generic name like "iPad" unless the app has a special entitlement.
    final i = await DeviceInfoPlugin().iosInfo;
    PlexClient.deviceLabel = i.name.isNotEmpty ? i.name : i.model;
  }

  WallboxHost.holdMulticast = Power.holdMulticast;
  final settings = await Settings.load();

  // Full screen from the start if set, and whenever the setting changes.
  var fullScreen = settings.fullScreen;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (fullScreen) applyFullScreen(true);
  });
  settings.addListener(() {
    if (settings.fullScreen != fullScreen) applyFullScreen(fullScreen = settings.fullScreen);
  });

  // Keep the screen awake while the jukebox is open (setting, default on).
  var keepOn = settings.keepScreenOn;
  WakelockPlus.toggle(enable: keepOn);
  settings.addListener(() {
    if (settings.keepScreenOn != keepOn) WakelockPlus.toggle(enable: keepOn = settings.keepScreenOn);
  });

  // Battery care: charger plug in Home Assistant (does nothing until set up).
  final batteryCare = BatteryCare(settings)..start();

  runApp(_Root(settings, Updates(settings), batteryCare));
}

/// The app's controllers for this device's role: a jukebox (plays the music)
/// or a wallbox (adds to another jukebox's queue).
class _Graph {
  final Library library;
  final Jukebox jukebox;
  final Browse browse;
  final WallboxHost? host;
  final JukeboxAdmin? admin;
  final VoidCallback _dispose;
  _Graph(this.library, this.jukebox, this.browse, this.host, this._dispose, [this.admin]);

  static JukeboxAudioHandler? _audio;

  static Future<void> _initMediaSession(HostJukebox jukebox, Settings settings) async {
    // Phones/tablets: a media session keeps playback going with the screen
    // locked (Android media service) and adds lock-screen controls.
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    if (_audio != null) return _audio!.attach(jukebox);
    try {
      _audio = await AudioService.init(
        builder: () => JukeboxAudioHandler(jukebox, settings),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'ca.dukebox.dukebox.playback',
          androidNotificationChannelName: 'DukeBoxarr playback',
          // Stay a foreground service while paused too, so Android never cuts the
          // network mid-queue. (Ongoing notifications require stop-on-pause.)
          androidNotificationOngoing: false,
          androidStopForegroundOnPause: false,
        ),
      );
    } catch (e) {
      debugPrint('media session unavailable: $e');
    }
  }

  factory _Graph.build(Settings settings) {
    final library = Library(settings);
    final browse = Browse(library);

    if (settings.isWallbox) {
      final jukebox = WallboxJukebox(library, settings, ready: library.init());
      return _Graph(library, jukebox, browse, null, () {
        jukebox.dispose();
        library.dispose();
      });
    }

    final jukebox = HostJukebox(library, settings, LocalOutput(), localOutput: LocalOutput.new);
    if (settings.isConfigured) library.init();
    library.startAutoSync();
    if (settings.outputId.isNotEmpty) jukebox.applyOutputSetting();
    _initMediaSession(jukebox, settings);

    // Android: keep the CPU and Wi-Fi awake while music is playing, so the
    // stream from Plex survives the screen turning off.
    var holding = false;
    void hold() {
      final want = jukebox.active;
      if (want != holding) Power.holdForPlayback(holding = want);
    }

    jukebox.addListener(hold);
    final host = WallboxHost(jukebox);
    final admin = LocalAdmin(settings, library, jukebox);
    return _Graph(library, jukebox, browse, host, () {
      _audio?.detach();
      if (holding) Power.holdForPlayback(false);
      admin.dispose();
      host.dispose();
      jukebox.dispose();
      library.dispose();
    }, admin);
  }

  void dispose() => _dispose();
}

/// Rebuilds everything when the device switches between jukebox and
/// wallbox, or pairs with a different jukebox.
class _Root extends StatefulWidget {
  final Settings settings;
  final Updates updates;
  final BatteryCare batteryCare;
  const _Root(this.settings, this.updates, this.batteryCare);

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  late _Graph _graph;
  late String _key;

  Settings get _s => widget.settings;
  String _keyFor() => _s.isWallbox ? 'wallbox|${_s.jukeboxAddress}|${_s.jukeboxToken}' : 'jukebox';

  @override
  void initState() {
    super.initState();
    _key = _keyFor();
    _graph = _Graph.build(_s);
    _s.addListener(_check);
  }

  void _check() {
    final k = _keyFor();
    if (k == _key) return;
    final old = _graph;
    setState(() {
      _key = k;
      _graph = _Graph.build(_s);
    });
    // Once the screens have let go of the old controllers.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  Widget build(BuildContext context) => AppScope(
        key: ValueKey(_graph),
        settings: _s,
        library: _graph.library,
        jukebox: _graph.jukebox,
        browse: _graph.browse,
        wallboxHost: _graph.host,
        admin: _graph.admin,
        updates: widget.updates,
        batteryCare: widget.batteryCare,
        child: const DukeBoxarrApp(),
      );
}

class DukeBoxarrApp extends StatelessWidget {
  const DukeBoxarrApp({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return MaterialApp(
      title: 'DukeBoxarr',
      debugShowCheckedModeBanner: false,
      theme: Jb.theme(),
      builder: (context, child) => Screensaver(child: child!),
      home: ListenableBuilder(
        listenable: app.settings,
        builder: (context, _) =>
            app.settings.isConfigured ? const HomeScreen() : const SettingsScreen(setup: true),
      ),
    );
  }
}

// DukeBoxarr server: a jukebox with no screen of its own, for Docker.
//
// It holds the queue, does random/AI play and sends each song to a Plex
// player (Settings → Output). Its screen is the web console, served on the
// same port wallboxes use (http://<host>:47474), and DukeBoxarr apps can pair
// to it as wallboxes.
//
// Build: dart compile exe bin/server.dart -o dukeboxarr-server
//        flutter build web --no-web-resources-cdn   (the console)
//
// Environment:
//   DUKEBOXARR_DATA      settings, library cache, numbers   (default ./data)
//   DUKEBOXARR_WEB       the console's files                (default ./web next to the program)
//   DUKEBOXARR_PORT      TCP port                           (default 47474)
//   DUKEBOXARR_NAME      the name wallboxes and Plex show   (default "Server")
//   DUKEBOXARR_PASSWORD  password for the web console       (default none)
//   DUKEBOXARR_ADDRESS   the address shown for pairing wallboxes, e.g. 192.168.1.5
//   PLEX_URL, PLEX_TOKEN connect to Plex on first start, instead of in the console
import 'dart:async';
import 'dart:io';

import 'package:dukebox/core/data_dir.dart';
import 'package:dukebox/jukebox.dart';
import 'package:dukebox/library.dart';
import 'package:dukebox/output.dart';
import 'package:dukebox/plex_client.dart';
import 'package:dukebox/server/console_host.dart';
import 'package:dukebox/settings.dart';

const version = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

void log(String m) => stdout.writeln('${DateTime.now().toIso8601String().substring(0, 19)} $m');

Future<void> main() async {
  final env = Platform.environment;
  String? opt(String k) => (env[k] ?? '').trim().isEmpty ? null : env[k]!.trim();

  PlexClient.appVersion = version;
  PlexClient.deviceLabel = opt('DUKEBOXARR_NAME') ?? 'Server';
  log('DukeBoxarr server $version, data in ${await appDataDir()}');

  final settings = await Settings.load();
  if (opt('DUKEBOXARR_NAME') case final n? when settings.jukeboxName.isEmpty) settings.jukeboxName = n;
  if (!settings.isConfigured && opt('PLEX_URL') != null && opt('PLEX_TOKEN') != null) {
    await settings.setPlex(opt('PLEX_URL')!, opt('PLEX_TOKEN')!, opt('PLEX_LIBRARY') ?? settings.musicLibrary);
    log('Plex connection taken from PLEX_URL/PLEX_TOKEN');
  }

  final library = Library(settings);
  final jukebox = HostJukebox(library, settings, NoOutput());
  if (settings.isConfigured) unawaited(library.init());
  library.startAutoSync();
  if (settings.outputId.isNotEmpty) unawaited(jukebox.applyOutputSetting());

  var lastStatus = '';
  library.addListener(() {
    final s = library.error ?? (library.loading ? library.status : '${library.entries.length} selections');
    if (s != lastStatus && !s.startsWith('Reading tracks')) log('library: ${lastStatus = s}');
  });

  final webRoot = opt('DUKEBOXARR_WEB') ?? '${File(Platform.resolvedExecutable).parent.path}/web';
  final host = ConsoleHost(
    jukebox,
    webRoot: webRoot,
    password: opt('DUKEBOXARR_PASSWORD'),
    port: int.tryParse(opt('DUKEBOXARR_PORT') ?? ''),
    advertised: opt('DUKEBOXARR_ADDRESS'),
  );
  var announced = false;
  host.addListener(() {
    if (host.running && !announced) {
      announced = true;
      log(
        'web console and wallboxes: http://${host.addresses.firstOrNull ?? 'localhost'}:${host.port}'
        '${host.password == null ? '' : ' (password set)'}',
      );
    } else if (host.error != null) {
      log(host.error!);
    }
  });
  if (!settings.isConfigured) log('Not connected to Plex yet: open the web console to set it up.');

  // docker stop sends SIGTERM; Ctrl+C sends SIGINT.
  final stop = Completer<void>();
  for (final sig in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm]) {
    sig.watch().listen((_) {
      if (!stop.isCompleted) stop.complete();
    });
  }
  await stop.future;
  log('stopping');
  await jukebox.output.stop();
  host.dispose();
  exit(0);
}

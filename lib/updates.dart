import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'core/foundation.dart';
import 'plex_client.dart';
import 'settings.dart';

/// Checks GitHub Releases for a newer DukeBoxarr, soon after start and then
/// twice a day. On Android it downloads the APK and hands it to Android's
/// installer (which asks for confirmation); elsewhere it opens the release
/// page to download the installer.
class Updates extends ChangeNotifier {
  static const repo = 'Cd084/dukeboxarr';
  static const _channel = MethodChannel('ca.dukebox/update');

  final Settings settings;
  Updates(this.settings) {
    _first = Timer(const Duration(seconds: 30), _auto);
    _timer = Timer.periodic(const Duration(hours: 12), (_) => _auto());
  }

  Timer? _first, _timer;

  /// Newest released version (e.g. "0.14.0"), once checked.
  String? latest;
  String? _assetUrl;
  String? _pageUrl;
  DateTime? checkedAt;
  String? error;

  /// What an install in progress is doing ("Downloading… 40%").
  String? progress;
  bool busy = false;

  bool get available => latest != null && isNewer(latest!, PlexClient.appVersion);

  /// Whether this platform can download and start the install itself.
  bool get canInstall => Platform.isAndroid && _assetUrl != null;

  void _auto() {
    // The web console comes with the server; Docker updates it.
    if (settings.checkUpdates && !kIsWeb) check();
  }

  Future<void> check() async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      const hdrs = {'Accept': 'application/vnd.github+json', 'User-Agent': 'DukeBoxarr'};
      var res = await http
          .get(Uri.parse('https://api.github.com/repos/$repo/releases/latest'), headers: hdrs)
          .timeout(const Duration(seconds: 20));
      Map<String, dynamic>? rel;
      if (res.statusCode == 200) {
        rel = jsonDecode(res.body) as Map<String, dynamic>;
      } else if (res.statusCode == 404) {
        // "latest" skips pre-releases: fall back to the newest published one.
        res = await http
            .get(Uri.parse('https://api.github.com/repos/$repo/releases?per_page=10'), headers: hdrs)
            .timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) throw HttpException('GitHub said HTTP ${res.statusCode}');
        for (final r in (jsonDecode(res.body) as List)) {
          if (r is Map<String, dynamic> && r['draft'] != true) {
            rel = r;
            break;
          }
        }
      } else {
        throw HttpException('GitHub said HTTP ${res.statusCode}');
      }
      if (rel == null) {
        // No releases yet: not an error.
        latest = null;
        checkedAt = DateTime.now();
        return;
      }
      latest = '${rel['tag_name'] ?? ''}'.replaceFirst(RegExp('^v'), '');
      _pageUrl = rel['html_url'] as String?;
      _assetUrl = null;
      for (final a in (rel['assets'] as List? ?? const [])) {
        final name = '${a['name']}'.toLowerCase();
        if (_assetFor(name)) _assetUrl = a['browser_download_url'] as String?;
      }
      checkedAt = DateTime.now();
    } catch (e) {
      error = e is HttpException ? e.message : '$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  static bool _assetFor(String name) {
    if (Platform.isAndroid) return name.endsWith('.apk');
    if (Platform.isWindows) return name.endsWith('.exe');
    if (Platform.isLinux) return name.endsWith('.deb');
    return false;
  }

  /// Android: downloads the APK and starts Android's install. Elsewhere:
  /// opens the release page in the browser.
  Future<void> install() async {
    if (!canInstall) return _openPage();
    if (busy) return;
    busy = true;
    error = null;
    progress = 'Downloading $latest…';
    notifyListeners();
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(_assetUrl!)));
      if (res.statusCode != 200) throw HttpException('download failed (HTTP ${res.statusCode})');
      final f = File('${(await getTemporaryDirectory()).path}/DukeBoxarr-update.apk');
      final sink = f.openWrite();
      final total = res.contentLength ?? 0;
      var got = 0, shown = -1;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        final pct = total > 0 ? got * 100 ~/ total : -1;
        if (pct != shown && pct % 5 == 0) {
          shown = pct;
          progress = 'Downloading $latest… $pct%';
          notifyListeners();
        }
      }
      await sink.close();
      progress = 'Confirm the install on screen';
      notifyListeners();
      await _channel.invokeMethod('install', f.path);
    } catch (e) {
      progress = null;
      error = e is HttpException ? e.message : 'Update failed: $e';
    } finally {
      client.close();
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _openPage() async {
    final url = _pageUrl ?? 'https://github.com/$repo/releases/latest';
    try {
      if (Platform.isWindows) {
        await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [url]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [url]);
      }
    } catch (e) {
      debugPrint('could not open $url: $e');
    }
  }

  /// "0.14.0" > "0.13.2"; ignores anything after a "-" or "+".
  static bool isNewer(String a, String b) {
    List<int> parts(String v) {
      final p = v.split(RegExp('[-+]')).first.split('.').map((x) => int.tryParse(x) ?? 0).toList();
      return [...p, 0, 0, 0].take(3).toList();
    }

    final x = parts(a), y = parts(b);
    for (var i = 0; i < 3; i++) {
      if (x[i] != y[i]) return x[i] > y[i];
    }
    return false;
  }

  @override
  void dispose() {
    _first?.cancel();
    _timer?.cancel();
    super.dispose();
  }
}

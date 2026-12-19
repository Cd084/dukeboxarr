import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'device_battery.dart';
import 'plex_client.dart';
import 'settings.dart';

export 'device_battery.dart' show BatteryReading;

/// Home Assistant's REST API, with a long-lived access token.
class HaApi {
  final String base;
  final String token;
  final http.Client _http;
  HaApi(String base, this.token, this._http) : base = base.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> get _headers => {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};

  Never _fail(http.Response r) => throw HaException(switch (r.statusCode) {
        401 => 'Home Assistant refused the token',
        404 => 'Home Assistant has no such entity',
        _ => 'Home Assistant answered ${r.statusCode}',
      });

  Future<dynamic> _get(String path) async {
    final r = await _http.get(Uri.parse('$base$path'), headers: _headers).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) _fail(r);
    return jsonDecode(r.body);
  }

  Future<List<Map<String, dynamic>>> states() async =>
      ((await _get('/api/states')) as List).cast<Map<String, dynamic>>();

  Future<String?> state(String entity) async => ((await _get('/api/states/$entity')) as Map)['state'] as String?;

  Future<void> call(String domain, String service, String entity) async {
    final r = await _http
        .post(Uri.parse('$base/api/services/$domain/$service'),
            headers: _headers, body: jsonEncode({'entity_id': entity}))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) _fail(r);
  }

  Future<http.Response> post(String path, Object body, {bool auth = false}) => _http
      .post(Uri.parse('$base$path'),
          headers: auth ? _headers : const {'Content-Type': 'application/json'}, body: jsonEncode(body))
      .timeout(const Duration(seconds: 15));
}

class HaException implements Exception {
  final String message;
  HaException(this.message);
  @override
  String toString() => message;
}

/// A switch Home Assistant offers for the charger plug.
typedef HaSwitch = ({String id, String name, String state});

/// Battery care: a tablet or laptop on its charger at 100% for years swells
/// its battery. With the charger on a Home Assistant smart plug, DukeBoxarr
/// keeps the battery between [Settings.chargeLow] and [Settings.chargeHigh]:
///
///  * plug OFF at or above the high mark
///  * plug ON at or below the low mark
///  * otherwise left alone, so it doesn't flick on and off
///
/// DukeBoxarr can't turn the plug back on if it isn't running, so it also
/// reports the battery to Home Assistant every minute (a sensor on a
/// "DukeBoxarr" device in the Mobile App integration, like Home Assistant's
/// phone apps). A Home Assistant automation turns the plug on when that goes
/// quiet (see the README). Same scheme as Porchlight.
class BatteryCare extends ChangeNotifier {
  final Settings settings;
  final http.Client _http;
  final Future<BatteryReading?> Function() _read;
  final DateTime Function() _now;

  BatteryCare(this.settings,
      {http.Client? client, Future<BatteryReading?> Function()? read, DateTime Function()? now})
      : _http = client ?? http.Client(),
        _read = read ?? DeviceBattery.read,
        _now = now ?? DateTime.now;

  /// Unique to this device: lets DukeBoxarr find its own sensor in Home
  /// Assistant (a jukebox and its wallboxes may all report one).
  static const _idAttribute = 'dukeboxarr_id';
  static const _sensorId = 'battery';

  BatteryReading? battery;

  /// False once a reading has shown this device has no battery.
  bool? hasBattery;

  /// The charger plug's state in Home Assistant ('on', 'off', 'unavailable'...).
  String? plugState;

  /// e.g. "14:05 turned the charger off (80%)".
  String? lastAction;

  /// Why the plug couldn't be read or switched.
  String? error;

  /// Why the battery couldn't be reported to Home Assistant.
  String? reportError;

  /// The battery sensor's entity id in Home Assistant, once found.
  String? sensorEntity;

  /// Switches found by [loadSwitches].
  List<HaSwitch> switches = const [];

  DateTime? _lastCommand;
  Timer? _timer;
  bool _ticking = false;
  bool _again = false;
  String _key = '';

  HaApi? get _api =>
      settings.haUrl.isEmpty || settings.haToken.isEmpty ? null : HaApi(settings.haUrl, settings.haToken, _http);

  void start() {
    _key = _settingsKey();
    settings.addListener(_settingsChanged);
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => tick());
    tick();
  }

  String _settingsKey() => [
        settings.haUrl, settings.haToken, settings.chargerPlug, settings.chargeLow, settings.chargeHigh,
        settings.reportBattery,
      ].join('|');

  void _settingsChanged() {
    final k = _settingsKey();
    if (k == _key) return;
    _key = k;
    tick();
  }

  /// True = plug on, false = off, null = leave it.
  static bool? decide(int? percent, int low, int high) {
    if (percent == null) return true; // can't tell: charge, to be safe
    if (percent <= low) return true;
    if (percent >= high) return false;
    return null;
  }

  /// Reads the battery, switches the plug if needed and reports to Home Assistant.
  Future<void> tick() async {
    if (_ticking) {
      _again = true;
      return;
    }
    _ticking = true;
    try {
      do {
        _again = false;
        final b = await _read();
        battery = b;
        hasBattery = b != null;
        if (b != null) {
          await _control(b);
          await _report(b);
        }
        notifyListeners();
      } while (_again);
    } finally {
      _ticking = false;
    }
  }

  Future<void> _control(BatteryReading b) async {
    final api = _api;
    final plug = settings.chargerPlug;
    if (api == null || plug.isEmpty) {
      plugState = null;
      error = null;
      return;
    }
    try {
      plugState = await api.state(plug);
      error = null;
    } catch (e) {
      plugState = null;
      error = '$e';
      return;
    }
    if (plugState != 'on' && plugState != 'off') return; // unavailable: nothing we can do
    final want = decide(b.percent, settings.chargeLow, settings.chargeHigh);
    if (want == null || (plugState == 'on') == want) return;
    // Don't repeat a command while Home Assistant catches up.
    final now = _now();
    if (_lastCommand != null && now.difference(_lastCommand!) < const Duration(seconds: 60)) return;
    _lastCommand = now;
    try {
      await api.call(plug.split('.').first, want ? 'turn_on' : 'turn_off', plug);
      plugState = want ? 'on' : 'off';
      final t = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      lastAction = '$t turned the charger ${want ? 'on' : 'off'} (${b.percent ?? '?'}%)';
      debugPrint('battery care: $lastAction');
    } catch (e) {
      error = 'Couldn\'t switch the charger: $e';
    }
  }

  Future<void> _report(BatteryReading b) async {
    final api = _api;
    if (api == null || !settings.reportBattery) {
      reportError = null;
      return;
    }
    try {
      await _send(api, b);
      reportError = null;
      if (sensorEntity == null) await _findSensor(api);
    } catch (e) {
      reportError = '$e';
    }
  }

  /// Sends the battery the way Home Assistant's companion apps do: this device
  /// is registered once in the Mobile App integration (any user may do this,
  /// no administrator needed), then each reading goes to its webhook.
  Future<void> _send(HaApi api, BatteryReading b) async {
    final hook = settings.haWebhookId.isNotEmpty ? settings.haWebhookId : await _register(api);
    final icon = b.plugged ? 'mdi:battery-charging' : 'mdi:battery';
    final attributes = {
      'charging': b.plugged,
      // Changes every time, so last_updated shows whether DukeBoxarr is still running.
      'reported_at': _now().millisecondsSinceEpoch ~/ 1000,
      _idAttribute: settings.clientId,
    };
    final r = await api.post('/api/webhook/$hook', {
      'type': 'update_sensor_states',
      'data': [
        {'type': 'sensor', 'unique_id': _sensorId, 'state': b.percent, 'icon': icon, 'attributes': attributes},
      ],
    });
    if (r.statusCode == 410) {
      await settings.setHaWebhookId('');
      throw HaException('DukeBoxarr was removed from Home Assistant; registering again next minute');
    }
    if (r.statusCode < 200 || r.statusCode > 299) throw HaException('Home Assistant answered ${r.statusCode}');
    final body = r.body.trim();
    if (body.isEmpty || body == '{}') {
      // The webhook is unknown (removed, until Home Assistant restarts). Register again.
      await settings.setHaWebhookId('');
      throw HaException('Home Assistant didn\'t recognise this device; registering again next minute');
    }
    if (body.contains('not_registered')) {
      final rr = await api.post('/api/webhook/$hook', {
        'type': 'register_sensor',
        'data': {
          'type': 'sensor', 'unique_id': _sensorId, 'name': 'Battery', 'state': b.percent,
          'device_class': 'battery', 'unit_of_measurement': '%', 'state_class': 'measurement',
          'entity_category': 'diagnostic', 'icon': icon, 'attributes': attributes,
        },
      });
      if (rr.statusCode < 200 || rr.statusCode > 299) {
        throw HaException('Home Assistant wouldn\'t add the battery sensor (${rr.statusCode})');
      }
    }
  }

  /// The name this device gets in Home Assistant.
  String get deviceName => settings.isWallbox && settings.wallboxName.isNotEmpty
      ? 'DukeBoxarr ${settings.wallboxName}'
      : 'DukeBoxarr';

  /// Adds this device to Home Assistant's Mobile App integration.
  Future<String> _register(HaApi api) async {
    final r = await api.post('/api/mobile_app/registrations', {
      'device_id': settings.clientId,
      'app_id': 'ca.dukebox.dukebox',
      'app_name': 'DukeBoxarr',
      'app_version': PlexClient.appVersion,
      'device_name': deviceName,
      'manufacturer': 'DukeBoxarr',
      'model': PlexClient.deviceLabel,
      'os_name': kIsWeb ? 'web' : Platform.operatingSystem,
      'os_version': kIsWeb ? '' : Platform.operatingSystemVersion,
      'supports_encryption': false,
      'app_data': <String, Object>{},
    }, auth: true);
    if (r.statusCode < 200 || r.statusCode > 299) {
      throw HaException(switch (r.statusCode) {
        401 => 'Home Assistant refused the token',
        404 => 'Home Assistant\'s Mobile App integration isn\'t set up (it\'s part of default_config)',
        _ => 'Home Assistant wouldn\'t register this device (${r.statusCode})',
      });
    }
    final hook = (jsonDecode(r.body) as Map)['webhook_id'] as String?;
    if (hook == null || hook.isEmpty) throw HaException('Home Assistant didn\'t return a webhook');
    await settings.setHaWebhookId(hook);
    return hook;
  }

  Future<void> _findSensor(HaApi api) async {
    try {
      for (final s in await api.states()) {
        final id = s['entity_id'] as String? ?? '';
        if (id.startsWith('sensor.') && (s['attributes'] as Map?)?[_idAttribute] == settings.clientId) {
          sensorEntity = id;
          return;
        }
      }
    } catch (_) {}
  }

  /// Lists Home Assistant's switches, for choosing the charger plug.
  /// Returns an error message, or null.
  Future<String?> loadSwitches() async {
    final api = _api;
    if (api == null) return 'Enter the Home Assistant URL and a long-lived access token first';
    try {
      final all = await api.states();
      switches = [
        for (final s in all)
          if ((s['entity_id'] as String? ?? '').startsWith('switch.'))
            (
              id: s['entity_id'] as String,
              name: ((s['attributes'] as Map?)?['friendly_name'] as String?) ?? s['entity_id'] as String,
              state: s['state'] as String? ?? '',
            ),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
      return switches.isEmpty ? 'Home Assistant has no switches' : null;
    } on SocketException catch (e) {
      return 'Couldn\'t reach Home Assistant: ${e.message}';
    } on TimeoutException {
      return 'Home Assistant didn\'t answer';
    } catch (e) {
      return '$e';
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    settings.removeListener(_settingsChanged);
    super.dispose();
  }
}

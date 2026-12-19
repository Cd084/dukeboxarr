import 'dart:convert';

import 'package:dukebox/battery_care.dart';
import 'package:dukebox/core/prefs.dart';
import 'package:dukebox/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A pretend Home Assistant: one plug, the Mobile App integration and its webhook.
class FakeHa {
  String plug = 'on';
  final calls = <String>[];
  final sensors = <String, Object?>{};
  bool registered = false;
  int registrations = 0;
  bool authOk = true;

  late final client = MockClient((r) async {
    final path = r.url.path;
    final authed = r.headers['Authorization'] == 'Bearer tok';
    if (path == '/api/states/switch.charger') {
      if (!authed || !authOk) return http.Response('', 401);
      return http.Response(jsonEncode({'entity_id': 'switch.charger', 'state': plug}), 200);
    }
    if (path == '/api/states') {
      return http.Response(
          jsonEncode([
            {'entity_id': 'switch.charger', 'state': plug, 'attributes': {'friendly_name': 'Charger'}},
            {'entity_id': 'light.porch', 'state': 'on', 'attributes': {}},
            if (registered)
              {'entity_id': 'sensor.dukeboxarr_battery', 'state': '50', 'attributes': sensors['attributes']},
          ]),
          200);
    }
    if (path.startsWith('/api/services/switch/')) {
      calls.add(path.split('/').last);
      plug = path.endsWith('turn_on') ? 'on' : 'off';
      return http.Response('[]', 200);
    }
    if (path == '/api/mobile_app/registrations') {
      if (!authed) return http.Response('', 401);
      registrations++;
      return http.Response(jsonEncode({'webhook_id': 'hook1'}), 201);
    }
    if (path == '/api/webhook/hook1') {
      final body = jsonDecode(r.body) as Map;
      if (body['type'] == 'register_sensor') {
        registered = true;
        sensors.addAll((body['data'] as Map).cast());
        return http.Response(jsonEncode({'success': true}), 201);
      }
      final data = (body['data'] as List).first as Map;
      if (!registered) {
        return http.Response(
            jsonEncode({'battery': {'success': false, 'error': {'code': 'not_registered'}}}), 200);
      }
      sensors.addAll(data.cast());
      return http.Response(jsonEncode({'battery': {'success': true}}), 200);
    }
    return http.Response('', 404);
  });
}

void main() {
  late Settings settings;
  late FakeHa ha;
  BatteryReading? reading;
  var now = DateTime(2026, 12, 18, 14, 5);

  BatteryCare care() =>
      BatteryCare(settings, client: ha.client, read: () async => reading, now: () => now);

  setUp(() async {
    settings = await Settings.load(MapPrefs());
    await settings.setHomeAssistant('http://ha.local:8123/', 'tok');
    settings.chargerPlug = 'switch.charger';
    ha = FakeHa();
    reading = const BatteryReading(50, true);
    now = DateTime(2026, 12, 18, 14, 5);
  });

  test('decide: off at the high mark, on at the low mark, otherwise leave it', () {
    expect(BatteryCare.decide(80, 40, 80), isFalse);
    expect(BatteryCare.decide(95, 40, 80), isFalse);
    expect(BatteryCare.decide(40, 40, 80), isTrue);
    expect(BatteryCare.decide(10, 40, 80), isTrue);
    expect(BatteryCare.decide(60, 40, 80), isNull);
    expect(BatteryCare.decide(null, 40, 80), isTrue);
  });

  test('turns the plug off when full and back on when low, without repeating', () async {
    final c = care();
    await c.tick();
    expect(ha.calls, isEmpty); // 50%: in between

    reading = const BatteryReading(80, true);
    await c.tick();
    expect(ha.calls, ['turn_off']);
    expect(c.lastAction, '14:05 turned the charger off (80%)');

    // Still full a minute later: nothing more to do.
    now = now.add(const Duration(minutes: 1));
    await c.tick();
    expect(ha.calls, ['turn_off']);

    reading = const BatteryReading(40, false);
    now = now.add(const Duration(minutes: 1));
    await c.tick();
    expect(ha.calls, ['turn_off', 'turn_on']);
    expect(c.plugState, 'on');
  });

  test('waits a minute before sending the same command again', () async {
    final c = care();
    reading = const BatteryReading(90, true);
    await c.tick();
    expect(ha.calls, ['turn_off']);
    ha.plug = 'on'; // Home Assistant hasn't caught up (or someone turned it back on)
    now = now.add(const Duration(seconds: 30));
    await c.tick();
    expect(ha.calls, ['turn_off']);
    now = now.add(const Duration(seconds: 31));
    await c.tick();
    expect(ha.calls, ['turn_off', 'turn_off']);
  });

  test('leaves an unavailable plug alone and shows a refused token', () async {
    final c = care();
    ha.plug = 'unavailable';
    reading = const BatteryReading(95, true);
    await c.tick();
    expect(ha.calls, isEmpty);

    ha.authOk = false;
    await c.tick();
    expect(c.error, contains('refused the token'));
  });

  test('does nothing on a device without a battery', () async {
    final c = care();
    reading = null;
    await c.tick();
    expect(c.hasBattery, isFalse);
    expect(ha.calls, isEmpty);
    expect(ha.registrations, 0);
  });

  test('registers with the Mobile App integration and reports the battery', () async {
    final c = care();
    reading = const BatteryReading(55, false);
    await c.tick();
    expect(ha.registrations, 1);
    expect(settings.haWebhookId, 'hook1');
    expect(ha.registered, isTrue);
    expect(ha.sensors['device_class'], 'battery');
    expect(c.reportError, isNull);

    reading = const BatteryReading(56, true);
    await c.tick();
    expect(ha.registrations, 1); // webhook remembered
    expect(ha.sensors['state'], 56);
    expect(ha.sensors['icon'], 'mdi:battery-charging');
    expect(c.sensorEntity, 'sensor.dukeboxarr_battery');
  });

  test('does not report when turned off', () async {
    settings.reportBattery = false;
    final c = care();
    await c.tick();
    expect(ha.registrations, 0);
  });

  test('a different Home Assistant means registering again', () async {
    await settings.setHaWebhookId('hook1');
    await settings.setHomeAssistant('http://ha.local:8123', 'tok');
    expect(settings.haWebhookId, 'hook1'); // same URL (trailing slash trimmed)
    await settings.setHomeAssistant('http://other:8123', 'tok');
    expect(settings.haWebhookId, isEmpty);
  });

  test('lists switches for the charger plug', () async {
    final c = care();
    expect(await c.loadSwitches(), isNull);
    expect(c.switches.map((s) => s.id), ['switch.charger']);
    expect(c.switches.single.name, 'Charger');
  });
}

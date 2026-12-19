import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_battery.dart';

/// Reads this device's battery. Null = the device has no battery (a desktop PC).
abstract final class DeviceBattery {
  static const _channel = MethodChannel('ca.dukebox/power');

  static Future<BatteryReading?> read() async {
    if (kIsWeb) return null;
    try {
      if (Platform.isAndroid) return await _android();
      if (Platform.isWindows) return _windows();
      if (Platform.isLinux) return _linux();
    } catch (e) {
      debugPrint('battery: $e');
    }
    return null;
  }

  static Future<BatteryReading?> _android() async {
    final m = await _channel.invokeMapMethod<String, Object?>('battery');
    if (m == null || m['present'] != true) return null;
    return BatteryReading(m['percent'] as int?, m['plugged'] == true);
  }

  /// GetSystemPowerStatus: ACLineStatus, BatteryFlag, BatteryLifePercent, ...
  static BatteryReading? _windows() {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final get = kernel.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>(
        'GetSystemPowerStatus');
    final p = calloc<Uint8>(12);
    try {
      if (get(p) == 0) return null;
      final ac = p[0], flag = p[1], percent = p[2];
      if (flag == 128) return null; // no system battery
      return BatteryReading(percent <= 100 ? percent : null, ac == 1);
    } finally {
      calloc.free(p);
    }
  }

  /// /sys/class/power_supply: BAT* has capacity/status, AC/ADP* has online.
  static BatteryReading? _linux() {
    final dir = Directory('/sys/class/power_supply');
    if (!dir.existsSync()) return null;
    String? read(Directory d, String f) {
      final file = File('${d.path}/$f');
      return file.existsSync() ? file.readAsStringSync().trim() : null;
    }

    int? percent;
    String? status;
    var battery = false;
    bool? mains;
    // Entries are links to directories; listSync follows them.
    for (final d in dir.listSync().whereType<Directory>()) {
      final type = read(d, 'type');
      if (type == 'Battery' && read(d, 'scope') != 'Device') {
        // scope=Device: a mouse or keyboard battery, not this computer's
        battery = true;
        percent ??= int.tryParse(read(d, 'capacity') ?? '');
        status ??= read(d, 'status');
      } else if (type == 'Mains') {
        mains = (mains ?? false) || read(d, 'online') == '1';
      }
    }
    if (!battery) return null;
    return BatteryReading(percent, mains ?? (status != null && status != 'Discharging'));
  }
}

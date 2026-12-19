import 'device_battery.dart';

/// A browser can't see a battery (the web console has no battery care).
abstract final class DeviceBattery {
  static Future<BatteryReading?> read() async => null;
}

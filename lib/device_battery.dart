/// Reading this device's battery. The native readers (Android, Windows,
/// Linux) aren't compiled into the web console.
library;

export 'device_battery_web.dart' if (dart.library.ffi) 'device_battery_native.dart';

/// This device's battery: percent (null if unknown) and whether power is coming in.
class BatteryReading {
  final int? percent;
  final bool plugged;
  const BatteryReading(this.percent, this.plugged);
}

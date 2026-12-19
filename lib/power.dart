import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android power handling for playback with the screen off
/// (see PlaybackLocks in MainActivity.kt). No-ops on other platforms.
abstract final class Power {
  static const _channel = MethodChannel('ca.dukebox/power');

  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// Hold a wake lock + Wi-Fi lock while music is playing, release otherwise.
  static Future<void> holdForPlayback(bool on) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('hold', on);
    } catch (e) {
      debugPrint('playback locks unavailable: $e');
    }
  }

  /// Lets Wi-Fi deliver broadcast packets (wallbox discovery) while the
  /// jukebox accepts wallboxes. Android filters them out otherwise.
  static Future<void> holdMulticast(bool on) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('multicast', on);
    } catch (e) {
      debugPrint('multicast lock unavailable: $e');
    }
  }

  /// Turns the screen's backlight right down while the screensaver shows
  /// (back to the system brightness when [on] is false).
  static Future<void> dimScreen(bool on) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('dim', on);
    } catch (e) {
      debugPrint('screen dimming unavailable: $e');
    }
  }

  /// Whether Android exempts DukeBoxarr from battery optimization
  /// ("Unrestricted"). Null if unknown.
  static Future<bool?> unrestricted() async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
    } catch (_) {
      return null;
    }
  }

  /// Opens Android's prompt to stop restricting DukeBoxarr's battery use.
  static Future<void> askUnrestricted() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (e) {
      debugPrint('battery prompt unavailable: $e');
    }
  }
}

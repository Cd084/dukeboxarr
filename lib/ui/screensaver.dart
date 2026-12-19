import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../power.dart';
import '../browse.dart' show AppScope;
import 'theme.dart';

/// Covers the whole app with a near-black screen and slowly drifting text
/// after a while without a touch, so nothing static burns into the panel.
/// The first touch only wakes the app; it never presses what's underneath.
class Screensaver extends StatefulWidget {
  final Widget child;
  const Screensaver({super.key, required this.child});

  /// Shows the screensaver right away (Settings → Display → Try it).
  static void preview() => _preview.value++;
  static final _preview = ValueNotifier(0);

  @override
  State<Screensaver> createState() => _ScreensaverState();
}

class _ScreensaverState extends State<Screensaver> {
  Timer? _timer;
  bool _on = false;
  int _minutes = -1;
  AppScope? _app;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    Screensaver._preview.addListener(_show);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!identical(app, _app)) {
      _app?.settings.removeListener(_settingsChanged);
      _app = app..settings.addListener(_settingsChanged);
      _settingsChanged();
    }
  }

  void _settingsChanged() {
    final m = _app!.settings.screensaverMinutes;
    if (m == _minutes) return;
    _minutes = m;
    _restart();
  }

  void _restart() {
    _timer?.cancel();
    if (_minutes > 0 && !_on) _timer = Timer(Duration(minutes: _minutes), _show);
  }

  void _show() {
    if (_on || !mounted) return;
    _timer?.cancel();
    setState(() => _on = true);
    Power.dimScreen(true);
  }

  void _wake() {
    if (_on) {
      setState(() => _on = false);
      Power.dimScreen(false);
    }
    _restart();
  }

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final wasOn = _on;
    _wake();
    return wasOn; // the key that wakes the app does nothing else
  }

  @override
  void dispose() {
    _timer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    Screensaver._preview.removeListener(_show);
    _app?.settings.removeListener(_settingsChanged);
    if (_on) Power.dimScreen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _wake(),
        onPointerSignal: (_) => _wake(),
        child: Stack(children: [
          widget.child,
          if (_on)
            Positioned.fill(
              // Opaque: the waking touch stops here.
              child: Listener(behavior: HitTestBehavior.opaque, onPointerDown: (_) {}, child: const _Drift()),
            ),
        ]),
      );
}

/// The screensaver itself: dim text bouncing slowly around a black screen.
class _Drift extends StatefulWidget {
  const _Drift();

  @override
  State<_Drift> createState() => _DriftState();
}

class _DriftState extends State<_Drift> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _t = Duration.zero;
  // Random start and slightly different speeds, so the path never settles
  // into the same loop and every pixel gets a rest.
  final _rnd = Random();
  late final double _x0 = _rnd.nextDouble(), _y0 = _rnd.nextDouble();
  late final double _vx = 0.021 + _rnd.nextDouble() * 0.006, _vy = 0.029 + _rnd.nextDouble() * 0.006;

  @override
  void initState() {
    super.initState();
    // About 10 updates a second is plenty for something this slow.
    _ticker = createTicker((t) {
      if ((t - _t).inMilliseconds >= 100) setState(() => _t = t);
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// Bounces between -1 and 1.
  static double _tri(double v) {
    final p = v % 2;
    return (p < 1 ? p : 2 - p) * 2 - 1;
  }

  @override
  Widget build(BuildContext context) {
    final s = _t.inMilliseconds / 1000;
    final song = AppScope.of(context).jukebox.current?.song;
    // The colour wanders slowly through warm hues, always dim.
    final hue = (30 + 40 * sin(s / 90)) % 360;
    final glow = HSVColor.fromAHSV(1, hue, 0.8, 0.45).toColor();
    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Align(
            alignment: Alignment(_tri(_x0 * 2 + s * _vx), _tri(_y0 * 2 + s * _vy)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Touch to open DukeBoxarr',
                  style: TextStyle(color: glow, fontSize: 34, fontWeight: FontWeight.w300, letterSpacing: 2)),
              if (song != null) ...[
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Text('♪  ${song.title} — ${song.artist}',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Jb.chrome.withValues(alpha: 0.3), fontSize: 18)),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

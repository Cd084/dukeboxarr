// Plain-Dart stand-ins for the parts of package:flutter/foundation.dart the
// jukebox core uses, so the server runs without Flutter.
import 'dart:async';
import 'dart:isolate';

typedef VoidCallback = void Function();

const bool kIsWeb = false;

class _VisibleForTesting {
  const _VisibleForTesting();
}

const visibleForTesting = _VisibleForTesting();

void debugPrint(String? message, {int? wrapWidth}) {
  // ignore: avoid_print
  if (message != null) print('${DateTime.now().toIso8601String().substring(0, 19)} $message');
}

Future<R> compute<M, R>(FutureOr<R> Function(M message) callback, M message, {String? debugLabel}) =>
    Isolate.run(() => callback(message));

abstract class Listenable {
  void addListener(VoidCallback listener);
  void removeListener(VoidCallback listener);
}

abstract class ValueListenable<T> extends Listenable {
  T get value;
}

class ChangeNotifier implements Listenable {
  final _listeners = <VoidCallback>[];
  bool _disposed = false;

  bool get hasListeners => _listeners.isNotEmpty;

  @override
  void addListener(VoidCallback listener) {
    if (!_disposed) _listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);

  void notifyListeners() {
    if (_disposed) return;
    for (final l in List.of(_listeners)) {
      if (_listeners.contains(l)) l();
    }
  }

  void dispose() {
    _disposed = true;
    _listeners.clear();
  }
}

class ValueNotifier<T> extends ChangeNotifier implements ValueListenable<T> {
  ValueNotifier(this._value);
  T _value;

  @override
  T get value => _value;
  set value(T v) {
    if (v == _value) return;
    _value = v;
    notifyListeners();
  }
}

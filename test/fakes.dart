import 'dart:async';

import 'package:dukebox/models.dart';
import 'package:dukebox/output.dart';

class FakeOutput extends AudioOutput {
  final played = <String>[];
  final overlapped = <String>[];
  final _done = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();
  void fail() => _errors.add('Failed to open stream');
  final _playing = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  void finish() => _done.add(true);

  /// Simulates playback progress of the current song.
  void tick(Duration pos, Duration dur) {
    _playing.add(true);
    _duration.add(dur);
    _position.add(pos);
  }

  @override
  Stream<bool> get completed => _done.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Future<void> play(Song song, String url) async => played.add(url);
  @override
  bool get supportsOverlap => true;
  @override
  Future<void> playOverlapped(Song song, String url, Duration fade) async => overlapped.add(song.key);
  @override
  String get name => 'fake';
  @override
  Future<void> togglePause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> setVolume(double percent) async {}
  @override
  Future<void> dispose() async {}
}

Song song(String k) => Song(
    key: k, title: 'T$k', artist: 'A', albumKey: 'al', albumArtistKey: 'ar',
    disc: 1, index: int.parse(k), durationMs: 1000, partKey: '/p/$k');

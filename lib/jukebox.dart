import 'dart:async';
import 'dart:math';

import 'ai_dj.dart';
import 'core/foundation.dart';
import 'library.dart';
import 'models.dart';
import 'output.dart';
import 'plex_client.dart';
import 'settings.dart';

/// What the screens need from the jukebox. On the jukebox itself this is a
/// [HostJukebox], which plays the music. On a wallbox it is a mirror of the
/// jukebox's queue that sends requests over the network (see wallbox/).
abstract class Jukebox extends ChangeNotifier {
  Library get library;
  Settings get settings;

  List<QueueItem> get queue;
  QueueItem? get current;
  bool get playing;

  /// Random/AI songs lined up for when the queue runs dry.
  List<QueueItem> get upcoming;
  bool get aiBusy;

  /// (position, duration) — separate so ticks don't rebuild the grid.
  ValueNotifier<(Duration, Duration)> get progress;

  /// Shown instead of "now playing" when nothing plays because of a problem.
  String? get playbackError;

  /// Set when a remote output failed and playback moved back to the jukebox.
  String? get outputError;

  /// The Plex player the music plays on; null = the jukebox's own speakers.
  String? get remoteOutputName;

  bool get idle => current == null;

  /// False on a wallbox that can't reach its jukebox right now.
  bool get acceptsRequests => true;

  /// False when there's nowhere to play (a server with no Plex player
  /// chosen): requests wait in the queue.
  bool get canPlay => true;

  /// What plays after the current song, if anything is lined up.
  QueueItem? get nextUp =>
      queue.firstOrNull ?? (settings.randomWhenEmpty ? upcoming.firstOrNull : null);

  bool isQueued(Song s) => queue.any((q) => q.song.key == s.key);

  /// Adds a requested track. Starts playback if nothing is playing.
  void request(Song song) => requestAll([song]);

  /// Queues [songs] in order, skipping any already queued or playing.
  /// Returns how many were added. [from] names the wallbox that asked.
  int requestAll(Iterable<Song> songs, {String? from});

  /// Removes the queued song at [i] (if Settings allow it).
  void removeAt(int i);

  /// Moves a queued song to the front so it plays next (if allowed).
  void bump(int i);

  /// Removes every queued song (if allowed). The current song keeps playing.
  void clearQueue();

  /// Skips the current song (if allowed).
  void skip();

  Future<void> togglePause();
}

/// Queue + playback logic.
///
/// Requested tracks play first-in-first-out. When the queue is empty and
/// random play is on, the next song comes from [upcoming]: songs picked ahead
/// of time by the AI DJ (steered by recent requests) or, without AI, a
/// genre-weighted random pick. A newly requested track never interrupts the
/// current song: it plays when the current (random or requested) one ends.
class HostJukebox extends Jukebox {
  @override
  final Library library;
  @override
  final Settings settings;
  AudioOutput output;
  final AiDj ai;
  final _rng = Random();

  @override
  final List<QueueItem> queue = [];
  @override
  QueueItem? current;
  @override
  bool playing = false;

  @override
  final List<QueueItem> upcoming = [];
  @override
  bool aiBusy = false;
  String? aiError;
  int _refillGen = 0;

  @override
  final progress = ValueNotifier<(Duration, Duration)>((Duration.zero, Duration.zero));

  /// Most recent first.
  final List<({String key, bool random, DateTime at})> _history = [];
  static const _historyMax = 500;

  Map<String, List<Song>>? _genreIndex;
  final _subs = <StreamSubscription>[];

  /// Makes an output for the jukebox's own speakers; null on the server,
  /// which has none and can only play on Plex players.
  final AudioOutput Function()? localOutput;

  HostJukebox(this.library, this.settings, this.output, {this.localOutput}) : ai = AiDj(settings, library) {
    library.addListener(() => _genreIndex = null);
    settings.addListener(_onSettings);
    _attach();
    _loadHistory();
    _reportTimer = Timer.periodic(const Duration(seconds: 10), (_) => _report(playing ? 'playing' : 'paused'));
  }

  Timer? _reportTimer;

  /// Tells the Plex server what's playing here, so it shows in the Dashboard
  /// and Tautulli and play counts update. Remote players report themselves.
  void _report(String state, {Song? song, bool finished = false}) {
    final s = song ?? current?.song;
    if (s == null || !settings.reportToPlex || !output.isLocal) return;
    var (pos, dur) = progress.value;
    if (dur == Duration.zero) dur = Duration(milliseconds: s.durationMs);
    // A song that played to the end is reported at its end, so Plex counts it.
    if (finished) pos = dur;
    library.client
        .reportTimeline(s.key, state, pos, dur)
        .catchError((Object e) => debugPrint('timeline report failed: $e'));
  }

  void _attach() {
    _subs.addAll([
      output.completed.listen((_) => next(finished: true)),
      output.errors.listen(_onError),
      output.playing.listen((p) {
        if (p != playing) _report(p ? 'playing' : 'paused');
        _update(() => playing = p);
      }),
      output.position.listen((p) {
        progress.value = (p, progress.value.$2);
        if (p > const Duration(seconds: 3)) _playbackHealthy();
        _maybeOverlap();
      }),
      output.duration.listen((d) => progress.value = (progress.value.$1, d)),
    ]);
  }

  /// Switches where the music plays. The current song restarts there.
  Future<void> setOutput(AudioOutput o) async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    if (current != null) _report('stopped');
    final old = output;
    output = o;
    _attach();
    await old.stop();
    await old.dispose();
    playing = false;
    notifyListeners();
    final cur = current;
    if (cur != null) {
      await output.play(cur.song, library.client.streamUrl(cur.song.partKey));
    } else if (queue.isNotEmpty && output.available && playbackError == noOutputMessage) {
      // Songs were waiting for somewhere to play.
      playbackError = null;
      await next();
    }
  }

  static const noOutputMessage = 'No Plex player chosen. Choose one in Settings → Output.';

  @override
  String? get remoteOutputName => output.isLocal || !output.available ? null : output.name;

  @override
  bool get canPlay => output.available;

  @override
  int requestAll(Iterable<Song> songs, {String? from}) {
    var added = 0;
    for (final s in songs) {
      if (isQueued(s) || current?.song.key == s.key) continue;
      queue.add(QueueItem(s, library.entryOf(s), from: from));
      added++;
    }
    if (added == 0) return 0;
    // New requests change what the AI should follow; re-pick later.
    if (settings.aiEnabled) _clearUpcoming();
    if (current == null) {
      next();
    } else {
      notifyListeners();
    }
    return added;
  }

  @override
  void removeAt(int i) {
    if (!settings.allowDelete || i < 0 || i >= queue.length) return;
    queue.removeAt(i);
    notifyListeners();
  }

  @override
  void bump(int i) {
    if (!settings.allowBump || i <= 0 || i >= queue.length) return;
    queue.insert(0, queue.removeAt(i));
    notifyListeners();
  }

  @override
  void clearQueue() => clearSongs(queue.map((q) => q.song.key).toList());

  /// Removes the queued songs whose keys are in [keys] (if allowed). A
  /// wallbox sends the queue it saw, so songs requested since then stay.
  void clearSongs(List<String> keys) {
    if (!settings.allowClear || keys.isEmpty) return;
    final n = queue.length;
    queue.removeWhere((q) => keys.contains(q.song.key));
    if (queue.length != n) notifyListeners();
  }

  @override
  void skip() {
    if (settings.allowSkip) next();
  }

  @override
  Future<void> togglePause() async {
    if (current == null) {
      playbackError = null;
      pausedByUser = false;
      await next();
    } else {
      pausedByUser = playing;
      await output.togglePause();
    }
  }

  /// True while the user has paused. Between songs the player briefly reports
  /// "not playing" too; that isn't a pause (see [active]).
  bool pausedByUser = false;

  /// Music should be playing: a song is current and the user hasn't paused.
  /// The media session uses this so Android keeps DukeBoxarr in the foreground
  /// (with network) between songs while the screen is locked.
  bool get active => current != null && !pausedByUser;

  /// Advances to the next requested track, or a random/AI one.
  /// [finished] is true when the current song played to its end.
  /// [overlap] starts the next song while the current one fades out over
  /// that time; if nothing is lined up, the current song just plays on.
  Future<void> next({bool finished = false, Duration? overlap}) async {
    if (!output.available) {
      // Nowhere to play (server with no Plex player chosen): keep the queue.
      if (current case final prev? when !prev.random) queue.insert(0, prev);
      current = null;
      playbackError = noOutputMessage;
      notifyListeners();
      return;
    }
    final item = _takeNext();
    if (overlap != null && item == null) return;
    _overlappedFrom = null;
    _retries = 0;
    pausedByUser = false;
    if (current case final prev?) _report('stopped', song: prev.song, finished: finished);
    current = item;
    progress.value = (Duration.zero, Duration.zero);
    notifyListeners();
    if (item == null) {
      await output.stop();
      return;
    }
    _remember(item);
    _refillIfNeeded();
    final url = library.client.streamUrl(item.song.partKey);
    _attempt++;
    if (overlap != null && output.supportsOverlap) {
      await output.playOverlapped(item.song, url, overlap);
    } else {
      await output.play(item.song, url);
    }
    _report('playing');
  }

  QueueItem? _takeNext() {
    if (queue.isNotEmpty) return queue.removeAt(0);
    if (!settings.randomWhenEmpty) return null;
    final recent = _recentKeys();
    // Drop look-ahead picks that have since been played.
    upcoming.removeWhere((u) => recent.contains(u.song.key));
    return upcoming.isNotEmpty ? upcoming.removeAt(0) : _randomItem();
  }

  /// Song overlap (Settings): when the current song is within the overlap
  /// time of its end, start the next one so they play together briefly.
  String? _overlappedFrom; // song key the overlap already fired for
  void _maybeOverlap() {
    final secs = settings.overlapSeconds;
    final cur = current;
    if (secs <= 0 || cur == null || !playing || !output.supportsOverlap) return;
    final (pos, dur) = progress.value;
    final overlap = Duration(seconds: secs);
    // Skip very short tracks, and wait until we're inside the overlap window.
    if (dur < overlap * 3 || dur - pos > overlap || pos == Duration.zero) return;
    if (_overlappedFrom == cur.song.key) return;
    _overlappedFrom = cur.song.key;
    next(finished: true, overlap: overlap);
  }

  @override
  String? outputError;

  /// Applies Settings' output choice (this device or a Plex player).
  Future<void> applyOutputSetting() async {
    outputError = null;
    final id = settings.outputId;
    if (id.isEmpty) {
      if (!output.isLocal) await setOutput(localOutput?.call() ?? NoOutput());
      return;
    }
    var serverId = settings.serverId;
    if (serverId.isEmpty) {
      serverId = await library.client.machineId() ?? '';
      settings.serverId = serverId;
    }
    await setOutput(PlexRemoteOutput(
        library.client, serverId, PlexPlayer(id, settings.outputName, '', settings.outputUris)));
  }

  void _onError(String e) {
    debugPrint('playback error: $e');
    if (output is PlexRemoteOutput) {
      // Don't skip through the queue on a dead player: play here instead.
      final local = localOutput;
      if (local != null) {
        outputError = '${output.name} is not responding — playing on this device';
        setOutput(local());
        return;
      }
      // The server has nowhere else to play: stop, keep the queue, and try
      // the player again when play is pressed.
      if (current case final cur? when !cur.random) queue.insert(0, cur);
      current = null;
      playbackError = '${output.name} is not responding. Press play to try again.';
      progress.value = (Duration.zero, Duration.zero);
      notifyListeners();
      return;
    }
    final cur = current;
    if (cur == null) return;
    // The player can report several errors for one failed load; count it once.
    if (_handledAttempt == _attempt) return;
    _handledAttempt = _attempt;
    // A network blip (e.g. Wi-Fi reconnecting): retry the same song first.
    if (_retries < 3) {
      _retries++;
      Future.delayed(Duration(seconds: 2 * _retries), () {
        if (!identical(current, cur)) return;
        _attempt++;
        output.play(cur.song, library.client.streamUrl(cur.song.partKey));
      });
      return;
    }
    _retries = 0;
    _failedStreak.add(cur);
    // One song that won't load may just be a broken file: skip it. Two in a
    // row means Plex is unreachable: stop and keep the queue, putting the
    // failed requests back in front, rather than skipping through it.
    if (_failedStreak.length >= 2) {
      queue.insertAll(0, _failedStreak.where((q) => !q.random));
      _failedStreak.clear();
      current = null;
      playbackError = "Can't reach Plex, so playback stopped. Press play to try again.";
      progress.value = (Duration.zero, Duration.zero);
      output.stop();
      notifyListeners();
      return;
    }
    Future.delayed(const Duration(seconds: 1), next);
  }

  /// Set when playback stopped because songs kept failing to load (e.g. Plex
  /// unreachable). The queue is kept; pressing play tries again.
  @override
  String? playbackError;
  int _retries = 0; // retries of the current song
  int _attempt = 0; // increments with every load of a song (incl. retries)
  int _handledAttempt = -1; // last attempt whose failure was handled
  final _failedStreak = <QueueItem>[]; // songs that failed in a row

  /// Called as playback progresses: a few seconds of playing means loading works again.
  void _playbackHealthy() {
    if (_retries == 0 && _failedStreak.isEmpty && playbackError == null) return;
    _retries = 0;
    _failedStreak.clear();
    if (playbackError != null) {
      playbackError = null;
      notifyListeners();
    }
  }

  void _onSettings() {
    // Switching AI or random play on/off invalidates the look-ahead.
    final wantAi = settings.aiEnabled;
    if (upcoming.isNotEmpty && upcoming.first.source != (wantAi ? Source.ai : Source.random)) {
      _clearUpcoming();
      _refillIfNeeded();
    }
  }

  void _clearUpcoming() {
    _refillGen++;
    upcoming.clear();
    aiBusy = false;
  }

  // ------------------------------------------------------- random / AI play

  /// Lines up the next random songs while the current one plays.
  void _refillIfNeeded() {
    if (!settings.randomWhenEmpty || queue.isNotEmpty || upcoming.isNotEmpty || aiBusy) return;
    if (current == null) return;
    final seeds = settings.aiEnabled ? _aiSeeds() : const <Song>[];
    if (seeds.isEmpty) {
      final r = _randomItem();
      if (r != null) upcoming.add(r);
      notifyListeners();
      return;
    }
    final gen = ++_refillGen;
    aiBusy = true;
    aiError = null;
    notifyListeners();
    final exclude = {..._recentKeys(), for (final q in queue) q.song.key, ?current?.song.key};
    ai.pick(seeds, exclude).then((songs) {
      if (gen != _refillGen) return;
      upcoming
        ..clear()
        ..addAll(songs.map((s) => QueueItem(s, library.entryOf(s), source: Source.ai)));
    }).catchError((Object e) {
      if (gen != _refillGen) return;
      debugPrint('AI DJ failed, using random: $e');
      aiError = '$e';
      final r = _randomItem();
      if (r != null) upcoming.add(r);
    }).whenComplete(() {
      if (gen != _refillGen) return;
      aiBusy = false;
      notifyListeners();
    });
  }

  /// Songs that steer the AI: those requested within the look-back window;
  /// if nobody requested anything, whatever played in that window.
  List<Song> _aiSeeds() {
    final since = DateTime.now().subtract(Duration(hours: settings.aiLookbackHours));
    final window = _history.where((h) => h.at.isAfter(since));
    final requested = window.where((h) => !h.random);
    final chosen = (requested.isNotEmpty ? requested : window).take(20);
    return [for (final h in chosen) ?library.songs[h.key]];
  }

  Set<String> _recentKeys() => {for (final h in _history.take(200)) h.key};

  QueueItem? _randomItem() {
    final s = _pickRandom();
    return s == null ? null : QueueItem(s, library.entryOf(s), source: Source.random);
  }

  Song? _pickRandom() {
    final all = library.songs.values.toList(growable: false);
    if (all.isEmpty) return null;
    final recent = _recentKeys();

    // Weight genres from the last 15 plays; tracks people chose count 3x,
    // so random play follows the room rather than drifting on its own.
    final weights = <String, double>{};
    for (final h in _history.take(15)) {
      final s = library.songs[h.key];
      if (s == null) continue;
      final g = library.genresOf(s);
      for (final name in g) {
        weights[name] = (weights[name] ?? 0) + (h.random ? 1 : 3) / g.length;
      }
    }

    List<Song> pool = all;
    if (weights.isNotEmpty) {
      final index = _genreIndex ??= _buildGenreIndex();
      var r = _rng.nextDouble() * weights.values.fold(0.0, (a, b) => a + b);
      for (final MapEntry(key: g, value: w) in weights.entries) {
        if ((r -= w) <= 0) {
          pool = index[g] ?? all;
          break;
        }
      }
    }
    for (var i = 0; i < 30; i++) {
      final s = pool[_rng.nextInt(pool.length)];
      if (!recent.contains(s.key) && !isQueued(s)) return s;
    }
    return all[_rng.nextInt(all.length)];
  }

  Map<String, List<Song>> _buildGenreIndex() {
    final idx = <String, List<Song>>{};
    for (final s in library.songs.values) {
      for (final g in library.genresOf(s)) {
        (idx[g] ??= []).add(s);
      }
    }
    return idx;
  }

  // --------------------------------------------------------------- history

  void _remember(QueueItem item) {
    _history.insert(0, (key: item.song.key, random: item.random, at: DateTime.now()));
    if (_history.length > _historyMax) _history.removeLast();
    settings.playHistory = [
      for (final h in _history) '${h.random ? 'r' : 'q'}${h.at.millisecondsSinceEpoch}:${h.key}'
    ];
  }

  void _loadHistory() {
    for (final h in settings.playHistory) {
      final colon = h.indexOf(':');
      if (colon < 2) continue;
      final ms = int.tryParse(h.substring(1, colon));
      if (ms == null) continue;
      _history.add((
        key: h.substring(colon + 1),
        random: h[0] == 'r',
        at: DateTime.fromMillisecondsSinceEpoch(ms),
      ));
    }
  }

  void _update(VoidCallback f) {
    f();
    notifyListeners();
  }

  @override
  void dispose() {
    settings.removeListener(_onSettings);
    _reportTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    output.dispose();
    super.dispose();
  }
}

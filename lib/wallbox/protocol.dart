/// What the jukebox and its wallboxes say to each other.
///
/// The jukebox runs a small HTTP server on [wallboxPort]:
///   GET  /info              who this is (no sign-in needed)
///   POST /pair              {code, id} gives {token, name, jukebox}
///   GET  /hello             the wallbox's name + the Plex connection
///   GET  /catalog/numbers   {version, numbers}: selection numbers
///   GET  /catalog/library   the Plex library cache (library.json)
///   GET  /ws                WebSocket: queue state pushed to the wallbox,
///                           commands (request, remove, bump, skip, pause)
///                           sent to the jukebox
/// Everything but /info and /pair needs an `Authorization: Bearer` token.
/// Wallboxes find jukeboxes by broadcasting [findMessage] to UDP
/// [discoveryPort]; each jukebox replies with its /info.
library;

import '../library.dart';
import '../models.dart';

const wallboxPort = 47474;
const discoveryPort = 47475;
const findMessage = 'DUKEBOXARR-FIND';
const protocolVersion = 1;

/// WebSocket close code: the jukebox removed this wallbox.
const closeUnpaired = 4001;

Map<String, dynamic> encodeItem(QueueItem q) => {
      ...q.song.toJson(),
      'src': q.source.name,
      if (q.from != null) 'from': q.from,
    };

/// Uses this device's copy of the song when it has one, so it gets its
/// selection number; otherwise the song as the jukebox sent it.
QueueItem decodeItem(Map<String, dynamic> j, Library library) {
  final s = library.songs[j['k']] ?? Song.fromJson(j);
  return QueueItem(s, library.entryOf(s),
      source: Source.values.asNameMap()[j['src']] ?? Source.request, from: j['from'] as String?);
}

/// "192.168.1.5" -> "192.168.1.5:47474"; keeps a port that was given.
String normalizeAddress(String a) {
  a = a.trim().replaceFirst(RegExp(r'^\w+://'), '').replaceAll(RegExp(r'/.*$'), '');
  if (a.isEmpty) return a;
  return RegExp(r':\d+$').hasMatch(a) ? a : '$a:$wallboxPort';
}

import 'package:flutter/material.dart';

import '../browse.dart';
import '../models.dart';

/// Queues [song] (no duplicates) and confirms with a snackbar.
void requestSong(BuildContext context, Song song) {
  final app = AppScope.of(context);
  final jb = app.jukebox;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  String msg;
  if (!jb.acceptsRequests) {
    msg = 'Not connected to the jukebox — try again in a moment';
  } else if (jb.current?.song.key == song.key) {
    msg = '“${song.title}” is playing now';
  } else if (jb.isQueued(song)) {
    msg = '“${song.title}” is already in the queue';
  } else {
    final wasIdle = jb.idle;
    jb.request(song);
    msg = !jb.canPlay
        ? '“${song.title}” added — it plays once a Plex player is chosen in Settings'
        : wasIdle
        ? 'Now playing “${song.title}”'
        : jb.current?.random == true && jb.queue.length == 1
            ? '“${song.title}” plays next'
            : '“${song.title}” added — #${jb.queue.length} in queue';
  }
  messenger.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
}

/// A card's "Add all" button. Adds straight away when there's nothing to
/// decide; otherwise asks first: this card or the whole album (when the
/// album is split across cards), and whether to add the rest when some of
/// the songs are already playing or queued.
Future<void> requestCard(BuildContext context, CardPart part) async {
  final app = AppScope.of(context);
  final jb = app.jukebox;
  final messenger = ScaffoldMessenger.of(context);
  void say(String msg) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  if (!jb.acceptsRequests) return say('Not connected to the jukebox — try again in a moment');

  bool taken(Song s) => jb.current?.song.key == s.key || jb.isQueued(s);
  final card = part.entry.songs.sublist(part.start, part.end);
  final album = part.entry.songs;
  final split = part.parts > 1;
  final cardNew = card.where((s) => !taken(s)).length;
  final albumNew = album.where((s) => !taken(s)).length;
  String songs(int n) => n == 1 ? '1 song' : '$n songs';

  List<Song>? pick;
  if (split ? albumNew == 0 : cardNew == 0) {
    return say('All of these songs are already playing or queued');
  } else if (!split && cardNew == card.length) {
    pick = card;
  } else if (!split) {
    final skip = card.length - cardNew;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Some songs are already lined up'),
        content: Text('${skip == 1 ? '1 of these ${card.length} songs is' : '$skip of these ${card.length} songs are'} '
            'already playing or queued. Add the other ${songs(cardNew)}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('ADD ${songs(cardNew).toUpperCase()}')),
        ],
      ),
    );
    if (ok == true) pick = card;
  } else {
    String detail(int fresh, int total) => fresh == 0
        ? 'All already playing or queued'
        : fresh == total
            ? 'Adds ${songs(fresh)}'
            : 'Adds ${songs(fresh)} (${total - fresh} already playing or queued)';
    Widget option(BuildContext ctx, String label, IconData icon, int fresh, List<Song> list) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 64), alignment: Alignment.centerLeft),
            onPressed: fresh == 0 ? null : () => Navigator.pop(ctx, list),
            child: Row(children: [
              Icon(icon, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  Text(detail(fresh, list.length), style: const TextStyle(fontSize: 13)),
                ]),
              ),
            ]),
          ),
        );
    pick = await showDialog<List<Song>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add “${part.entry.title}”'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('This album is spread over ${part.parts} cards.'),
            option(ctx, 'This card (${part.part} of ${part.parts})', Icons.crop_portrait, cardNew, card),
            option(ctx, 'Whole album', Icons.library_music, albumNew, album),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL'))],
      ),
    );
  }
  if (pick == null) return;

  final added = jb.requestAll(pick);
  say(added == 0
      ? 'All of these songs are already playing or queued'
      : !jb.canPlay
          ? '${songs(added)} added — they play once a Plex player is chosen in Settings'
          : '${songs(added)} added to the queue');
}

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../browse.dart';
import '../models.dart';
import 'actions.dart';
import 'album_card.dart';
import 'keypad.dart';
import 'now_playing.dart';
import 'pin.dart';
import 'playlists.dart';
import 'search.dart';
import 'settings_screen.dart';
import 'theme.dart';

const _letters = ['#', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'];

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _focus = FocusNode();
  CodeEntry? _codeEntry;
  CodeEntry get _code => _codeEntry ??= CodeEntry(AppScope.of(context).library);
  Timer? _repeat;
  int _direction = 1;

  // Memoised split of the current entries into cards.
  List<Entry>? _partsFor;
  int _partsCap = 0;
  List<CardPart> _parts = const [];

  @override
  void dispose() {
    _repeat?.cancel();
    _focus.dispose();
    _codeEntry?.dispose();
    super.dispose();
  }

  List<CardPart> _split(List<Entry> entries, int cap) {
    if (identical(entries, _partsFor) && cap == _partsCap) return _parts;
    final out = <CardPart>[];
    for (final e in entries) {
      final n = (e.songs.length / cap).ceil();
      // Spread tracks evenly so a 13-track album on 12-row cards splits 7/6, not 12/1.
      final per = (e.songs.length / n).ceil();
      for (var i = 0; i < n; i++) {
        final start = i * per;
        final end = (start + per).clamp(0, e.songs.length);
        if (start < end) out.add(CardPart(e, start, end, i + 1, n));
      }
    }
    _partsFor = entries;
    _partsCap = cap;
    return _parts = out;
  }

  /// Index of the first card on screen: the start of the anchor's page, or
  /// the anchor itself after a random pick.
  int _startOf(List<CardPart> parts, Browse b, int perPage) {
    if (b.anchor == null) return 0;
    var idx = parts.indexWhere((p) => p.entry.id == b.anchor!.id && p.part == b.anchorPart);
    if (idx < 0) idx = parts.indexWhere((p) => p.entry.id == b.anchor!.id);
    if (idx < 0) return 0;
    return b.anchorFirst ? idx : idx - idx % perPage;
  }

  void _goPage(int page, List<CardPart> parts, int perPage) {
    final pages = (parts.length / perPage).ceil();
    if (pages == 0) return;
    final p = page.clamp(0, pages - 1);
    final first = parts[p * perPage];
    AppScope.of(context).browse.setAnchor(first.entry, first.part);
  }

  final _rng = Random();

  /// Picks a random selection (from the current filter) and makes it the
  /// first card on screen; paging carries on from there.
  void _randomCard() {
    _repeat?.cancel();
    final b = AppScope.of(context).browse;
    final entries = b.entries;
    if (entries.isEmpty) return;
    final current = b.anchor;
    var e = entries[_rng.nextInt(entries.length)];
    if (entries.length > 1) {
      while (identical(e, current)) {
        e = entries[_rng.nextInt(entries.length)];
      }
    }
    _direction = 1;
    b.setAnchor(e, 1, true);
  }

  void _goLetter(String letter, List<CardPart> parts, int perPage) {
    // Sort keys are lowercase. Entries that don't start with a letter
    // ("[unknown]", "~", accents) only count for '#': in uppercase, "[" sorts
    // after "Z", which made every letter land on "[unknown]".
    final want = letter.toLowerCase();
    final idx = parts.indexWhere((p) {
      final c = p.entry.sortKey.isEmpty ? '' : p.entry.sortKey[0].toLowerCase();
      final isLetter = RegExp('[a-z]').hasMatch(c);
      return letter == '#' ? !isLetter : isLetter && c.compareTo(want) >= 0;
    });
    if (idx >= 0) {
      _direction = 1;
      _goPage(idx ~/ perPage, parts, perPage);
    }
  }

  // Latest layout, so repeating page flips read the live position.
  List<CardPart> _curParts = const [];
  int _curPerPage = 4;

  void _step(int delta) {
    final b = AppScope.of(context).browse;
    final start = _startOf(_curParts, b, _curPerPage);
    if ((delta < 0 && start == 0) || (delta > 0 && start + _curPerPage >= _curParts.length)) {
      _repeat?.cancel();
      return;
    }
    _direction = delta;
    if (!b.anchorFirst) {
      _goPage(start ~/ _curPerPage + delta, _curParts, _curPerPage);
      return;
    }
    // After a random pick, keep stepping a full page from that card.
    final next = (start + delta * _curPerPage).clamp(0, _curParts.length - 1);
    final first = _curParts[next];
    b.setAnchor(first.entry, first.part, next != 0);
  }

  void _startRepeat(VoidCallback step) {
    _repeat?.cancel();
    _repeat = Timer.periodic(const Duration(milliseconds: 120), (_) => step());
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent ev, VoidCallback prev, VoidCallback next) {
    if (ev is! KeyDownEvent) return KeyEventResult.ignored;
    final settings = AppScope.of(context).settings;
    // F11 toggles full screen, unless Settings are PIN-locked (kiosk use).
    if (ev.logicalKey == LogicalKeyboardKey.f11) {
      if (settings.adminPin.isEmpty) settings.fullScreen = !settings.fullScreen;
      return KeyEventResult.handled;
    }
    final ch = ev.character;
    if (AppScope.of(context).settings.showInlineKeypad) {
      // Typing goes straight into the on-screen keypad strip.
      final r = _code.handleKey(ev, context, onGoTo: () {
        if (_code.entry case final e?) AppScope.of(context).browse.jumpTo(e);
      });
      if (r == KeyEventResult.handled) return r;
    } else if (ch != null && RegExp(r'^\d$').hasMatch(ch)) {
      showKeypad(context, initial: ch);
      return KeyEventResult.handled;
    }
    if (ev.logicalKey == LogicalKeyboardKey.arrowLeft || ev.logicalKey == LogicalKeyboardKey.pageUp) {
      prev();
      return KeyEventResult.handled;
    }
    if (ev.logicalKey == LogicalKeyboardKey.arrowRight || ev.logicalKey == LogicalKeyboardKey.pageDown) {
      next();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            const NowPlayingBar(),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([app.browse, app.library, app.settings]),
                builder: (context, _) {
                  if (app.library.entries.isEmpty) return _emptyState(app);
                  return LayoutBuilder(builder: (context, box) => _grid(app, box));
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(AppScope app) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (app.library.loading) ...[
            const CircularProgressIndicator(color: Jb.neon),
            const SizedBox(height: 20),
            Text(app.library.status, style: const TextStyle(color: Jb.neon, fontSize: 22)),
          ] else ...[
            Text(app.library.error ?? 'No music found',
                style: const TextStyle(color: Colors.redAccent, fontSize: 20)),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => _openSettings(), child: const Text('OPEN SETTINGS')),
          ],
        ]),
      );

  Future<void> _openSettings() async {
    if (!await unlockSettings(context) || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
  }

  Widget _grid(AppScope app, BoxConstraints box) {
    const filterBar = 48.0, gap = 14.0, keypadBar = 74.0;
    final inlinePad = app.settings.showInlineKeypad;
    final bar = _BarLayout(box.maxWidth - 2 * gap, inlinePad);
    final bottomBar = bar.height;
    final perPage = app.settings.cardsPerPage;
    final landscape = box.maxWidth > box.maxHeight;
    final rows = landscape ? (perPage > 4 ? 2 : 1) : (perPage > 2 ? 2 : 1);
    final cols = (perPage / rows).ceil();
    final gridH = box.maxHeight -
        bottomBar -
        (inlinePad ? keypadBar : 0) -
        (app.browse.isFiltered ? filterBar : 0) -
        gap * (rows + 1);
    final cap = trackCapacity(gridH / rows);

    final parts = _split(app.browse.entries, cap);
    final pages = (parts.length / perPage).ceil();
    final start = _startOf(parts, app.browse, perPage);
    final page = (start / perPage).round().clamp(0, pages == 0 ? 0 : pages - 1);
    final onPage = parts.skip(start).take(perPage).toList();

    _curParts = parts;
    _curPerPage = perPage;
    void prev() => _step(-1);
    void next() => _step(1);

    final currentLetter = onPage.isEmpty
        ? ''
        : (() {
            final c = onPage.first.entry.sortKey.isEmpty ? '#' : onPage.first.entry.sortKey[0].toUpperCase();
            return RegExp('[A-Z]').hasMatch(c) ? c : '#';
          })();

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (n, e) => _onKey(n, e, prev, next),
      child: Column(
        children: [
          if (app.browse.isFiltered)
            Container(
              height: filterBar,
              color: Jb.cabinetHi,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                const Icon(Icons.filter_alt, color: Jb.neon),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${app.browse.filterLabel}  —  ${app.browse.entries.length} selections',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Jb.neon, fontSize: 18)),
                ),
                TextButton.icon(
                    onPressed: app.browse.clearFilter, icon: const Icon(Icons.close), label: const Text('CLEAR FILTER')),
              ]),
            ),
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -200) next();
                if (v > 200) prev();
              },
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, anim) {
                  final incoming = child.key == ValueKey(start);
                  final dx = (incoming ? 0.15 : -0.15) * _direction;
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(anim),
                      child: child,
                    ),
                  );
                },
                child: Padding(
                  key: ValueKey(start),
                  padding: const EdgeInsets.all(gap),
                  child: Column(
                    children: [
                      for (var r = 0; r < rows; r++) ...[
                        if (r > 0) const SizedBox(height: gap),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var c = 0; c < cols; c++) ...[
                                if (c > 0) const SizedBox(width: gap),
                                Expanded(
                                  child: r * cols + c < onPage.length
                                      ? AlbumCard(
                                          part: onPage[r * cols + c],
                                          onTrackTap: (s) => requestSong(context, s),
                                          onAddAll: app.settings.allowAddCard
                                              ? (part) => requestCard(context, part)
                                              : null,
                                        )
                                      : const SizedBox(),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: bottomBar,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(gap, 0, gap, gap),
              child: _bottomBar(app, bar, inlinePad,
                  prev: start > 0 ? prev : null,
                  next: start + perPage < parts.length ? next : null,
                  currentLetter: currentLetter,
                  onLetter: (l) => _goLetter(l, parts, perPage),
                  status: onPage.isEmpty
                      ? ''
                      : 'Page ${page + 1} of $pages   ·   ${onPage.first.entry.code}–${onPage.last.entry.code}'
                          '${app.library.syncing ? '   ·   syncing library…' : ''}'
                          '${app.settings.isWallbox ? '   ·   ${app.settings.wallboxName} → ${app.settings.pairedJukeboxName}' : ''}'),
            ),
          ),
          if (inlinePad)
            SizedBox(
              height: keypadBar,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(gap, 0, gap, gap),
                child: InlineKeypad(code: _code),
              ),
            ),
        ],
      ),
    );
  }

  /// Page arrows, the A–Z bar and the tool buttons (stacked 2×2 so the
  /// letters keep room for real touch targets on a tablet).
  Widget _bottomBar(AppScope app, _BarLayout bar, bool inlinePad,
      {required VoidCallback? prev,
      required VoidCallback? next,
      required String currentLetter,
      required ValueChanged<String> onLetter,
      required String status}) {
    const toolW = _BarLayout.toolW, toolGap = _BarLayout.toolGap, gearW = _BarLayout.gearW;
    final navW = bar.navW;
    final settingsButton = ListenableBuilder(
      listenable: app.updates,
      builder: (context, _) => Badge(
        isLabelVisible: app.updates.available,
        smallSize: 12,
        backgroundColor: Jb.neon,
        child: _toolButton(Icons.settings, inlinePad ? 'SETTINGS' : '', _openSettings),
      ),
    );
    final tools = <Widget>[
      if (!inlinePad) _toolButton(Icons.dialpad, 'KEYPAD', () => showKeypad(context)),
      _toolButton(Icons.shuffle, 'RANDOM', _randomCard),
      _toolButton(Icons.search, 'SEARCH', () => openSearch(context)),
      _toolButton(Icons.playlist_play, 'PLAYLISTS', () => openPlaylists(context)),
      if (inlinePad) settingsButton,
    ];
    final letterRows = bar.letterRows;
    final perRow = (_letters.length / letterRows).ceil();

    Widget letter(String l) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Material(
              color: l == currentLetter ? Jb.neon.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onLetter(l),
                child: Center(
                  child: FittedBox(
                    child: Text(l,
                        style: TextStyle(
                          fontSize: letterRows == 1 ? 24 : 20,
                          fontWeight: FontWeight.bold,
                          color: l == currentLetter ? Jb.neon : Jb.chrome,
                        )),
                  ),
                ),
              ),
            ),
          ),
        );

    final letterBlock = Column(children: [
      for (var r = 0; r < letterRows; r++)
        Expanded(
          child: Row(children: [
            for (final l in _letters.skip(r * perRow).take(perRow)) letter(l),
            // keep the last row's letters the same width as the others
            for (var i = _letters.skip(r * perRow).take(perRow).length; i < perRow; i++)
              const Expanded(child: SizedBox()),
          ]),
        ),
    ]);
    final statusText = Text(status,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Jb.chrome, fontSize: 13));

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: navW, child: _navButton(Icons.chevron_left, prev)),
        const SizedBox(width: 10),
        Expanded(
          child: bar.lettersAbove
              ? Center(child: statusText)
              : Column(children: [
                  Expanded(child: letterBlock),
                  Padding(padding: const EdgeInsets.only(top: 2), child: statusText),
                ]),
        ),
        const SizedBox(width: 10),
        SizedBox(width: navW, child: _navButton(Icons.chevron_right, next)),
        const SizedBox(width: 12),
        SizedBox(
          width: 2 * toolW + toolGap,
          child: Column(children: [
            for (var r = 0; r < 2; r++) ...[
              if (r > 0) const SizedBox(height: toolGap),
              Expanded(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: tools[r * 2]),
                  const SizedBox(width: toolGap),
                  Expanded(child: tools[r * 2 + 1]),
                ]),
              ),
            ],
          ]),
        ),
        if (!inlinePad) ...[
          const SizedBox(width: toolGap),
          SizedBox(width: gearW, child: settingsButton),
        ],
      ],
    );
    if (!bar.lettersAbove) return row;
    // Narrow screens (portrait tablets): the letters get the full width.
    return Column(children: [
      SizedBox(height: _BarLayout.lettersAboveH, child: letterBlock),
      const SizedBox(height: 6),
      Expanded(child: row),
    ]);
  }

  /// Tap to flip one page; hold to flip continuously.
  Widget _navButton(IconData icon, VoidCallback? onTap) => GestureDetector(
        onLongPressStart: onTap == null ? null : (_) => _startRepeat(onTap),
        onLongPressEnd: (_) => _repeat?.cancel(),
        onLongPressCancel: () => _repeat?.cancel(),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: Jb.chromeButton(),
            child: Icon(icon, size: 52, color: onTap == null ? Colors.white24 : Jb.neon),
          ),
        ),
      );

  Widget _toolButton(IconData icon, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: Jb.chromeButton(),
          child: Center(
            child: FittedBox(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: label.isEmpty ? 34 : 26, color: Jb.neon),
                if (label.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(color: Jb.neon, fontSize: 15, fontWeight: FontWeight.bold)),
                ],
              ]),
            ),
          ),
        ),
      );
}

/// Sizes of the bottom bar for a given width: the letters share the row
/// with the page arrows and tool buttons when each can still be at least
/// [minLetter] wide in two rows, otherwise they get a full-width strip above.
class _BarLayout {
  static const toolW = 128.0, toolGap = 6.0, gearW = 64.0, minLetter = 40.0, lettersAboveH = 84.0;
  static const rowH = 98.0; // plus the 14 dp gap below the bar

  final double navW;
  final bool lettersAbove;
  final int letterRows;

  factory _BarLayout(double width, bool inlinePad) {
    final navW = width < 1000 ? 72.0 : 96.0;
    final toolsW = 2 * toolW + toolGap + (inlinePad ? 0 : toolGap + gearW);
    final lettersW = width - 2 * navW - 2 * 10 - 12 - toolsW;
    final rows = (_letters.length * minLetter / lettersW).ceil();
    if (lettersW > 0 && rows <= 2) return _BarLayout._(navW, false, rows < 1 ? 1 : rows);
    final above = (_letters.length * minLetter / width).ceil().clamp(1, 2);
    return _BarLayout._(navW, true, above);
  }
  _BarLayout._(this.navW, this.lettersAbove, this.letterRows);

  double get height => rowH + 14 + (lettersAbove ? lettersAboveH + 6 : 0);
}

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../admin.dart';
import '../browse.dart';
import '../plex_client.dart';
import '../power.dart';
import '../settings.dart';
import '../wallbox/client.dart';
import '../wallbox/protocol.dart';
import '../console/console_admin.dart';
import 'pin.dart';
import 'screensaver.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  /// First-run mode: only the Plex connection, and no back button until done.
  final bool setup;
  const SettingsScreen({super.key, this.setup = false});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _url, _token, _lib, _ollama, _jbName, _addr, _pairCode, _haUrl, _haToken;
  String? _haMsg;
  bool _haBusy = false;
  List<String> _models = [];
  String? _aiMsg;
  String? _connMsg;
  bool _busy = false;
  String? _pinCode;
  Timer? _pinTimer;

  // Android: whether DukeBoxarr's battery use is unrestricted (null = unknown).
  bool? _unrestricted;
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(onResume: _checkBattery);

  @override
  void initState() {
    super.initState();
    if (Power.supported) {
      _lifecycle; // re-check when coming back from Android's battery prompt
      _checkBattery();
    }
  }

  Future<void> _checkBattery() async {
    final v = await Power.unrestricted();
    if (mounted) setState(() => _unrestricted = v);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context).settings;
    _url = TextEditingController(text: s.plexUrl.isEmpty ? 'http://' : s.plexUrl);
    _token = TextEditingController(text: s.plexAccountToken);
    _lib = TextEditingController(text: s.musicLibrary);
    _ollama = TextEditingController(text: s.ollamaUrl);
    _jbName = TextEditingController(text: s.jukeboxName);
    _addr = TextEditingController(text: s.jukeboxAddress);
    _pairCode = TextEditingController();
    _haUrl = TextEditingController(text: s.haUrl.isEmpty ? 'http://' : s.haUrl);
    _haToken = TextEditingController(text: s.haToken);
  }

  /// The jukebox's Settings actions (this screen is also used on wallboxes,
  /// which have none). In the web console they run on the server.
  JukeboxAdmin get _admin => AppScope.of(context).admin!;

  /// The web console of the DukeBoxarr server (no speakers, settings live
  /// on the server).
  bool get _console => AppScope.of(context).admin?.console ?? false;

  /// Lets you pick a Plex Home user (PIN if they have one), then re-syncs
  /// the library as that user, since restricted users see less.
  Future<void> _switchUser() async {
    final app = AppScope.of(context);
    final s = app.settings;
    final messenger = ScaffoldMessenger.of(context);
    List<PlexHomeUser> users;
    try {
      users = await _admin.homeUsers();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    if (!mounted) return;
    final user = await showDialog<PlexHomeUser>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: Jb.cabinetHi,
        title: const Text('Play as which Plex user?', style: TextStyle(color: Jb.neon)),
        children: [
          for (final u in users)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, u),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              child: Row(children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: Jb.ink,
                  // plex.tv avatars can't be shown from a web page (no CORS).
                  foregroundImage: u.thumb == null || kIsWeb ? null : NetworkImage(u.thumb!),
                  child: Text(u.title.isEmpty ? '?' : u.title[0].toUpperCase()),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(u.title,
                      style: TextStyle(
                          fontSize: 20, color: u.uuid == s.plexUserUuid ? Jb.neon : Colors.white)),
                ),
                if (u.admin) const Text('ADMIN  ', style: TextStyle(color: Jb.chrome, fontSize: 12)),
                if (u.protected) const Icon(Icons.lock, color: Jb.chrome, size: 20),
              ]),
            ),
        ],
      ),
    );
    if (user == null || !mounted) return;

    String? pin;
    if (user.protected) {
      pin = await askPin(context, 'PIN for ${user.title}');
      if (pin == null || !mounted) return;
    }
    setState(() {
      _busy = true;
      _connMsg = 'Switching to ${user.title}…';
    });
    try {
      setState(() => _connMsg = 'Switching to ${user.title} and re-syncing the library…');
      await _admin.switchUser(user, pin);
      _token.text = s.plexAccountToken;
      if (mounted) setState(() => _connMsg = 'Now playing as ${user.title}.');
    } catch (e) {
      if (mounted) setState(() => _connMsg = 'Could not switch user: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<PlexPlayer> _players = [];
  bool _scanning = false;

  /// Found players, plus the saved one even if it's offline right now.
  List<PlexPlayer> _playerChoices(Settings s) => [
        ..._players,
        if (s.outputId.isNotEmpty && !_players.any((p) => p.id == s.outputId))
          PlexPlayer(s.outputId, s.outputName, 'Not found right now', s.outputUris),
      ];

  Future<void> _findPlayers() async {
    setState(() => _scanning = true);
    List<PlexPlayer> found;
    try {
      found = await _admin.findPlayers();
    } catch (e) {
      found = const [];
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
    if (!mounted) return;
    setState(() {
      _players = found;
      _scanning = false;
    });
    if (found.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No Plex players found')));
    }
  }

  Future<void> _chooseOutput(String id) async {
    final app = AppScope.of(context);
    final p = _playerChoices(app.settings).where((p) => p.id == id).firstOrNull;
    await _admin.chooseOutput(id.isEmpty ? null : p ?? PlexPlayer(id, app.settings.outputName, '', app.settings.outputUris));
  }

  Future<void> _loadModels() async {
    final app = AppScope.of(context);
    app.settings.ollamaUrl = _ollama.text;
    setState(() => _aiMsg = 'Contacting Ollama…');
    try {
      final models = await _admin.aiModels();
      setState(() {
        _models = models;
        _aiMsg = '${models.length} models available. A small, fast model works best (e.g. a 7–9B model).';
      });
    } catch (e) {
      setState(() => _aiMsg = 'Could not reach Ollama: $e');
    }
  }

  @override
  void dispose() {
    if (Power.supported) _lifecycle.dispose();
    _pinTimer?.cancel();
    _url.dispose();
    _token.dispose();
    _lib.dispose();
    _ollama.dispose();
    _jbName.dispose();
    _addr.dispose();
    _pairCode.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final admin = _admin;
    try {
      final pin = await admin.createPin();
      setState(() => _pinCode = pin.code);
      _pinTimer?.cancel();
      var tries = 0;
      _pinTimer = Timer.periodic(const Duration(seconds: 2), (t) async {
        if (++tries > 150) {
          t.cancel();
          setState(() => _pinCode = null);
          return;
        }
        final String? token;
        try {
          token = await admin.checkPin(pin.id);
        } catch (_) {
          return; // try again on the next tick
        }
        if (token case final tok? when mounted) {
          t.cancel();
          setState(() {
            _token.text = tok;
            _pinCode = null;
            _connMsg = 'Signed in to Plex.';
          });
        }
      });
    } catch (e) {
      setState(() => _connMsg = '$e');
    }
  }

  Future<void> _connect() async {
    final admin = _admin;
    setState(() {
      _busy = true;
      _connMsg = 'Testing connection…';
    });
    try {
      final r = await admin.connect(_url.text, _token.text, _lib.text);
      _lib.text = r.library;
      setState(() => _connMsg = 'Connected. Libraries: ${r.sections.join(', ')}');
      // (The server syncs by itself when the connection changes.)
      if (widget.setup && !admin.console) {
        unawaited(admin.sync());
      }
    } catch (e) {
      setState(() => _connMsg = 'Could not connect: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.settings;
    if (s.isWallbox) return _wallboxScaffold(app);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Jb.cabinetHi,
        toolbarHeight: 72,
        automaticallyImplyLeading: !widget.setup,
        title: Text(widget.setup ? 'Welcome to DukeBoxarr — connect to Plex' : 'Settings',
            style: const TextStyle(color: Jb.neon, fontSize: 26)),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([s, app.library, app.jukebox, ?app.wallboxHost, ?app.admin]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (widget.setup && !_console) ..._roleChooser(s),
            if (_console && widget.setup)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                    'This is the DukeBoxarr server. Connect it to Plex, then choose a Plex player to play on '
                    '(Settings → Output).',
                    style: TextStyle(color: Jb.chrome, fontSize: 16)),
              ),
            _section('PLEX SERVER'),
            Row(children: [
              Expanded(flex: 3, child: _field(_url, 'Server URL', 'http://192.168.1.10:32400')),
              const SizedBox(width: 12),
              Expanded(child: _field(_lib, 'Music library', 'Music')),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _field(_token, 'Plex token', '', obscure: true)),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: _signIn,
                icon: const Icon(Icons.login),
                label: const Text('Sign in with Plex'),
              ),
            ]),
            if (_pinCode != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text.rich(TextSpan(children: [
                  const TextSpan(text: 'On any device, go to  '),
                  const TextSpan(text: 'plex.tv/link', style: TextStyle(color: Jb.neon, fontWeight: FontWeight.bold)),
                  const TextSpan(text: '  and enter  '),
                  TextSpan(
                      text: _pinCode,
                      style: const TextStyle(
                          color: Jb.neon, fontSize: 28, letterSpacing: 4, fontFamilyFallback: Jb.mono)),
                ]), style: const TextStyle(fontSize: 18)),
              ),
            const SizedBox(height: 12),
            Row(children: [
              FilledButton(onPressed: _busy ? null : _connect, child: const Text('SAVE & CONNECT')),
              const SizedBox(width: 16),
              if (_connMsg != null) Expanded(child: Text(_connMsg!, style: const TextStyle(color: Jb.chrome))),
            ]),
            if (!widget.setup || _admin.library.loading || _admin.library.entries > 0) ...[
              const SizedBox(height: 12),
              Row(children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: _admin.library.loading ? null : _admin.sync,
                  icon: const Icon(Icons.sync),
                  label: const Text('Re-sync library'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    _admin.library.loading
                        ? _admin.library.status
                        : _admin.library.error ??
                            '${_admin.library.songs} songs · ${_admin.library.entries} selections'
                                '${_admin.library.syncedAt == null ? '' : ' · synced ${_admin.library.syncedAt.toString().substring(0, 16)}'}',
                    style: TextStyle(color: _admin.library.error != null ? Colors.redAccent : Jb.chrome),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: _busy || _admin.library.loading ? null : _switchUser,
                  icon: const Icon(Icons.switch_account),
                  label: const Text('Switch user'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    s.plexUserTitle.isEmpty
                        ? 'Playing as the signed-in Plex account'
                        : 'Playing as Plex Home user: ${s.plexUserTitle}',
                    style: const TextStyle(color: Jb.chrome),
                  ),
                ),
              ]),
            ],
            if (!widget.setup) ...[
              _section('QUEUE'),
              _switch('Allow removing songs from the queue', s.allowDelete, (v) => s.allowDelete = v),
              _switch('Allow skipping the current song', s.allowSkip, (v) => s.allowSkip = v),
              _switch('Allow bumping a queued song to the top', s.allowBump, (v) => s.allowBump = v),
              _switch('Allow clearing the whole queue', s.allowClear, (v) => s.allowClear = v,
                  sub: 'Shows a Clear button on the queue. The current song keeps playing.'),
              _switch('Allow adding a whole card', s.allowAddCard, (v) => s.allowAddCard = v,
                  sub: 'Shows an "Add all" button at the top of each card. On albums split over several cards it asks: this card or the whole album.'),
              _switch('Random play when the queue is empty', s.randomWhenEmpty, (v) => s.randomWhenEmpty = v,
                  sub: 'Picks songs matching the genres of recently played tracks'),
              if (!_console) ...[
                _stepper('Song overlap (seconds)', s.overlapSeconds, 0, 12, (v) => s.overlapSeconds = v),
                const Text(
                    'The next song starts this many seconds before the current one ends, while the ending song '
                    'fades out, like radio. 0 = off; 2–3 s is a good start. Applies when playing on this device '
                    '(Plex players use their own crossfade setting). Skipping still cuts straight away.',
                    style: TextStyle(color: Jb.chrome)),
              ],
              _section('AI DJ (OLLAMA)'),
              _switch('Use AI for random play', s.aiEnabled, (v) => s.aiEnabled = v,
                  sub: 'An AI model picks songs that fit what people requested recently. '
                      'Falls back to genre-random if the AI is unavailable.'),
              Row(children: [
                Expanded(child: _field(_ollama, 'Ollama URL', 'http://192.168.1.20:11434')),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: _loadModels,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Load models'),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                const Text('Model', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 16),
                Expanded(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: s.aiModel.isEmpty ? null : s.aiModel,
                    hint: const Text('Load models, then choose one'),
                    items: [
                      for (final m in {..._models, if (s.aiModel.isNotEmpty) s.aiModel})
                        DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 18))),
                    ],
                    onChanged: (m) => s.aiModel = m ?? '',
                  ),
                ),
              ]),
              if (_aiMsg != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_aiMsg!, style: const TextStyle(color: Jb.chrome)),
                ),
              const SizedBox(height: 8),
              const Text('Follow songs requested in the last', style: TextStyle(fontSize: 18)),
              const SizedBox(height: 8),
              Wrap(spacing: 10, children: [
                for (final h in const [1, 2, 3, 6, 12, 24])
                  ChoiceChip(
                    label: Text('$h h', style: const TextStyle(fontSize: 18)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    selected: s.aiLookbackHours == h,
                    onSelected: (_) => s.aiLookbackHours = h,
                  ),
              ]),
              if (_admin.aiError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Last AI error: ${_admin.aiError}',
                      maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.redAccent)),
                ),
              _section('LIBRARY SYNC'),
              const Text('Automatically re-sync with Plex every', style: TextStyle(fontSize: 18)),
              const SizedBox(height: 8),
              Wrap(spacing: 10, children: [
                for (final (h, label) in const [(0, 'Off'), (6, '6 h'), (12, '12 h'), (24, '24 h'), (72, '3 days'), (168, '7 days')])
                  ChoiceChip(
                    label: Text(label, style: const TextStyle(fontSize: 18)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    selected: s.autoSyncHours == h,
                    onSelected: (_) => s.autoSyncHours = h,
                  ),
              ]),
              _section('OUTPUT'),
              const Text('Play music on', style: TextStyle(fontSize: 18)),
              const SizedBox(height: 4),
              RadioGroup<String>(
                groupValue: s.outputId,
                onChanged: (id) => _chooseOutput(id ?? ''),
                child: Column(children: [
                  if (_admin.hasLocalOutput)
                    const RadioListTile<String>(
                      contentPadding: EdgeInsets.zero,
                      value: '',
                      title: Text('This device', style: TextStyle(fontSize: 18)),
                      subtitle: Text('Speakers or whatever this device is plugged into'),
                    ),
                  if (!_admin.hasLocalOutput && s.outputId.isEmpty && _players.isEmpty)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('No player chosen yet: the server has no speakers of its own. '
                            'Find your Plex players and choose one.',
                            style: TextStyle(color: Colors.amberAccent, fontSize: 16)),
                      ),
                    ),
                  for (final p in _playerChoices(s))
                    RadioListTile<String>(
                      contentPadding: EdgeInsets.zero,
                      value: p.id,
                      title: Text(p.name, style: const TextStyle(fontSize: 18)),
                      subtitle: Text(p.product.isEmpty ? 'Plex player' : p.product),
                    ),
                ]),
              ),
              Row(children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: _scanning ? null : _findPlayers,
                  icon: const Icon(Icons.cast),
                  label: Text(_scanning ? 'Searching…' : 'Find Plex players'),
                ),
                const SizedBox(width: 16),
                const Expanded(
                  child: Text(
                      'Open Plex on the TV or streamer first. It must be signed in to the same Plex account '
                      'and allowed to be controlled remotely ("Advertise as player").',
                      style: TextStyle(color: Jb.chrome)),
                ),
              ]),
              if (_admin.outputError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_admin.outputError!, style: const TextStyle(color: Colors.redAccent)),
                ),
              if (!_console)
                _switch('Report playback to Plex', s.reportToPlex, (v) => s.reportToPlex = v,
                    sub: 'Shows DukeBoxarr in the Plex Dashboard and Tautulli, and updates play counts. '
                        'Plays count toward the signed-in Plex user. (Plex players report themselves.)'),
              ..._wallboxesSection(app),
              if (Power.supported) ...[
                _section('BACKGROUND PLAYBACK'),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Battery use', style: TextStyle(fontSize: 18)),
                  subtitle: Text(
                    switch (_unrestricted) {
                      true => 'Unrestricted: music keeps playing with the screen off.',
                      false => 'Restricted: Android (or the tablet maker\'s battery saver) may cut the '
                          'connection to Plex when the screen is off. Tap Allow to fix it.',
                      null => 'Checking…',
                    },
                    style: TextStyle(color: _unrestricted == false ? Colors.redAccent : Jb.chrome),
                  ),
                  trailing: _unrestricted == false
                      ? FilledButton(onPressed: Power.askUnrestricted, child: const Text('ALLOW'))
                      : const Icon(Icons.check_circle, color: Jb.neon),
                ),
                const Text(
                    'On some tablets (e.g. Samsung) also check Settings → Apps → DukeBoxarr → Battery → '
                    'Unrestricted, and that DukeBoxarr isn\'t in "Sleeping apps".',
                    style: TextStyle(color: Jb.chrome)),
              ],
              ..._batteryCareSection(app),
              ..._securitySection(s),
              ..._displaySection(s),
              _section('CATALOGUE NUMBERING'),
              _stepper('Releases with fewer tracks than this count as singles', s.albumMinTracks, 2, 8,
                  (v) => s.albumMinTracks = v, rebuild: true),
              _stepper('Artists with this many singles get their own card', s.artistSinglesMin, 1, 10,
                  (v) => s.artistSinglesMin = v, rebuild: true),
              _stepper('Songs per shared "Singles" card', s.mixedSinglesSize, 10, 40,
                  (v) => s.mixedSinglesSize = v, step: 5, rebuild: true),
              const SizedBox(height: 8),
              Row(children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: () => _confirmRenumber(context),
                  child: const Text('Renumber all albums'),
                ),
                const SizedBox(width: 16),
                const Expanded(
                  child: Text(
                      'Numbers normally stay fixed as your library grows. Renumbering puts them back in A–Z order.',
                      style: TextStyle(color: Jb.chrome)),
                ),
              ]),
              ..._aboutSection(),
            ],
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ shared parts

  /// Saves the Home Assistant connection and lists its switches.
  Future<void> _connectHa() async {
    final app = AppScope.of(context);
    setState(() {
      _haBusy = true;
      _haMsg = null;
    });
    await app.settings.setHomeAssistant(_haUrl.text, _haToken.text);
    final err = await app.batteryCare!.loadSwitches();
    if (!mounted) return;
    setState(() {
      _haBusy = false;
      _haMsg = err ?? 'Connected: ${app.batteryCare!.switches.length} switches found';
    });
  }

  /// A device with a battery (tablet or laptop): keep it between two marks
  /// with its charger on a Home Assistant smart plug.
  List<Widget> _batteryCareSection(AppScope app) {
    final care = app.batteryCare;
    if (care == null || care.hasBattery != true) return const [];
    final s = app.settings;
    return [
      _section('BATTERY CARE (HOME ASSISTANT)'),
      ListenableBuilder(
        listenable: care,
        builder: (context, _) {
          final b = care.battery;
          final plug = s.chargerPlug;
          final plugName = care.switches.where((w) => w.id == plug).firstOrNull?.name;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
                'A tablet or laptop left on its charger at 100% for years swells its battery. Put the charger on a '
                'smart plug in Home Assistant and choose it here: DukeBoxarr turns the plug off when the battery is '
                'full enough and back on when it runs low.',
                style: TextStyle(color: Jb.chrome)),
            const SizedBox(height: 8),
            Text(
                'Battery: ${b?.percent == null ? 'unknown' : '${b!.percent}%'}, '
                '${b?.plugged == true ? 'charging' : 'not charging'}',
                style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(flex: 3, child: _field(_haUrl, 'Home Assistant URL', 'http://homeassistant.local:8123')),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: _field(_haToken, 'Long-lived access token', '', obscure: true)),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: _haBusy ? null : _connectHa,
                icon: const Icon(Icons.power),
                label: Text(_haBusy ? 'Connecting…' : 'Connect'),
              ),
            ]),
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                  'Make a token in Home Assistant under your profile → Security → Long-lived access tokens. '
                  'Any Home Assistant user will do; it needn\'t be an administrator.',
                  style: TextStyle(color: Jb.chrome)),
            ),
            if (_haMsg != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_haMsg!,
                    style: TextStyle(color: _haMsg!.startsWith('Connected') ? Jb.chrome : Colors.redAccent)),
              ),
            const SizedBox(height: 12),
            Row(children: [
              const Text('Charger plug', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 16),
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: plug,
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('None (battery care off)', style: TextStyle(fontSize: 18))),
                    if (plug.isNotEmpty && plugName == null)
                      DropdownMenuItem(value: plug, child: Text(plug, style: const TextStyle(fontSize: 18))),
                    for (final w in care.switches)
                      DropdownMenuItem(
                          value: w.id, child: Text('${w.name}  (${w.id})', style: const TextStyle(fontSize: 18))),
                  ],
                  onChanged: (v) => s.chargerPlug = v ?? '',
                ),
              ),
            ]),
            if (care.switches.isEmpty && s.haToken.isNotEmpty)
              const Text('Tap Connect to list Home Assistant\'s switches.', style: TextStyle(color: Jb.chrome)),
            if (plug.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Turn the charger off at', style: TextStyle(fontSize: 18)),
              const SizedBox(height: 8),
              Wrap(spacing: 10, children: [
                for (final v in const [60, 70, 75, 80, 85, 90, 100])
                  ChoiceChip(
                    label: Text('$v%', style: const TextStyle(fontSize: 18)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    selected: s.chargeHigh == v,
                    onSelected: (_) {
                      if (s.chargeLow >= v) s.chargeLow = v - 20;
                      s.chargeHigh = v;
                    },
                  ),
              ]),
              const SizedBox(height: 8),
              const Text('Turn it back on at', style: TextStyle(fontSize: 18)),
              const SizedBox(height: 8),
              Wrap(spacing: 10, children: [
                for (final v in const [20, 25, 30, 40, 50, 60])
                  ChoiceChip(
                    label: Text('$v%', style: const TextStyle(fontSize: 18)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    selected: s.chargeLow == v,
                    onSelected: v < s.chargeHigh ? (_) => s.chargeLow = v : null,
                  ),
              ]),
              const SizedBox(height: 8),
              Text(
                  'Plug is ${care.plugState ?? 'unknown'}.'
                  '${care.lastAction == null ? '' : ' Last change: ${care.lastAction}.'}',
                  style: const TextStyle(color: Jb.chrome, fontSize: 16)),
              if (care.error != null) Text(care.error!, style: const TextStyle(color: Colors.redAccent)),
            ],
            _switch('Report the battery to Home Assistant', s.reportBattery, (v) => s.reportBattery = v,
                sub: 'As ${care.sensorEntity ?? 'a Battery sensor'} on a device called "${care.deviceName}" '
                    '(Mobile App integration), every minute. A Home Assistant automation can then turn the plug '
                    'on if DukeBoxarr stops; see the README.'),
            if (s.reportBattery && care.reportError != null && s.haToken.isNotEmpty)
              Text('Couldn\'t report: ${care.reportError}', style: const TextStyle(color: Colors.redAccent)),
          ]);
        },
      ),
    ];
  }

  List<Widget> _securitySection(Settings s) => [
        _section('SECURITY'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Settings PIN', style: TextStyle(fontSize: 18)),
          subtitle: Text(s.adminPin.isEmpty
              ? 'Off — anyone can open Settings'
              : 'On — the PIN is needed to open Settings'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: () async {
                final pin = await chooseNewPin(context);
                if (pin != null) s.adminPin = pin;
              },
              child: Text(s.adminPin.isEmpty ? 'Set PIN' : 'Change PIN'),
            ),
            if (s.adminPin.isNotEmpty) ...[
              const SizedBox(width: 8),
              TextButton(onPressed: () => s.adminPin = '', child: const Text('Remove')),
            ],
          ]),
        ),
      ];

  List<Widget> _displaySection(Settings s) => [
        _section(kIsWeb ? 'DISPLAY (THIS BROWSER)' : 'DISPLAY'),
        if (!kIsWeb) ...[
          _switch('Keep the screen on', s.keepScreenOn, (v) => s.keepScreenOn = v,
              sub: 'Stops the screen, and the computer, from going to sleep while DukeBoxarr is open'),
          _switch('Full screen', s.fullScreen, (v) => s.fullScreen = v,
              sub: 'F11 also toggles it (unless a Settings PIN is set)'),
          _screensaverTile(s),
        ],
        if (!s.isWallbox && !kIsWeb)
          _switch('Show other Plex Home users\' playlists', s.showSharedPlaylists,
              (v) => s.showSharedPlaylists = v,
              sub: 'Lists their playlists under yours on the Playlists screen. '
                  'Users with a Plex PIN (other than the account owner) are skipped.'),
        _switch('Show number keypad under the A–Z bar', s.showInlineKeypad, (v) => s.showInlineKeypad = v,
            sub: 'Enter album + track codes without opening the pop-up keypad'),
        _stepper('Album cards per screen', s.cardsPerPage, 2, 6, (v) => s.cardsPerPage = v),
      ];

  Widget _screensaverTile(Settings s) {
    const choices = [0, 5, 10, 15, 30, 60, 120, 240];
    String label(int m) => m == 0 ? 'Off' : m < 60 ? '$m min' : m == 60 ? '1 hour' : '${m ~/ 60} hours';
    final v = s.screensaverMinutes;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Screensaver', style: TextStyle(fontSize: 18)),
      subtitle: const Text('After this long without a touch, a dark screen with slowly moving text '
          'protects the display from burn-in. The first touch only wakes it.',
          style: TextStyle(color: Jb.chrome)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        DropdownButton<int>(
          value: v,
          style: const TextStyle(fontSize: 18, color: Jb.chrome),
          items: [
            for (final m in {...choices, v}.toList()..sort())
              DropdownMenuItem(value: m, child: Text(label(m))),
          ],
          onChanged: (m) {
            if (m != null) s.screensaverMinutes = m;
          },
        ),
        const SizedBox(width: 8),
        TextButton(onPressed: Screensaver.preview, child: const Text('Try it')),
      ]),
    );
  }

  List<Widget> _aboutSection() => [
        _section('ABOUT'),
        Text(_console ? 'DukeBoxarr server  v${PlexClient.appVersion}' : 'DukeBoxarr  v${PlexClient.appVersion}',
            style: const TextStyle(fontSize: 18, color: Jb.chrome)),
        const SizedBox(height: 6),
        if (_console)
          const Text('To update the server, pull the new Docker image and recreate the container.',
              style: TextStyle(color: Jb.chrome))
        else
          ListenableBuilder(listenable: AppScope.of(context).updates, builder: (context, _) => _updateRow()),
        const SizedBox(height: 6),
        const Text(
            'Copyright © 2026 Cd084. Free software under the GNU General Public License v3: you may share '
            'and change it under that licence\'s terms. It comes with no warranty. '
            'Not affiliated with or endorsed by Plex.\n'
            'Source code and licence: github.com/Cd084/dukeboxarr',
            style: TextStyle(color: Jb.chrome)),
      ];

  Widget _updateRow() {
    final app = AppScope.of(context);
    final u = app.updates;
    final s = app.settings;
    final String text;
    if (u.progress != null && u.error == null) {
      text = u.progress!;
    } else if (u.error != null) {
      text = 'Update check: ${u.error}';
    } else if (u.available) {
      text = 'Version ${u.latest} is available.'
          '${u.canInstall ? '' : ' Download the installer from GitHub.'}';
    } else if (u.checkedAt != null) {
      text = 'Up to date (checked ${u.checkedAt.toString().substring(0, 16)})';
    } else {
      text = s.checkUpdates ? 'Checks GitHub for new versions twice a day' : 'Not checking for new versions';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(text,
              style: TextStyle(
                  fontSize: 16, color: u.error != null ? Colors.redAccent : u.available ? Jb.neon : Jb.chrome)),
        ),
        const SizedBox(width: 12),
        if (u.available)
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: u.busy ? null : u.install,
            icon: Icon(u.canInstall ? Icons.system_update : Icons.open_in_new),
            label: Text(u.canInstall ? 'INSTALL ${u.latest}' : 'DOWNLOAD'),
          )
        else
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: u.busy ? null : u.check,
            child: Text(u.busy ? 'Checking…' : 'Check now'),
          ),
      ]),
      _switch('Check for new versions', s.checkUpdates, (v) => s.checkUpdates = v),
    ]);
  }

  // ------------------------------------------------------ jukebox / wallbox

  /// First run: is this device the jukebox, or a wallbox for one?
  List<Widget> _roleChooser(Settings s) => [
        _section('THIS DEVICE IS'),
        SegmentedButton<String>(
          style: SegmentedButton.styleFrom(minimumSize: const Size(0, 64)),
          segments: const [
            ButtonSegment(
                value: 'jukebox',
                icon: Icon(Icons.speaker),
                label: Text('The jukebox', style: TextStyle(fontSize: 18))),
            ButtonSegment(
                value: 'wallbox',
                icon: Icon(Icons.tablet),
                label: Text('A wallbox', style: TextStyle(fontSize: 18))),
          ],
          selected: {s.role},
          onSelectionChanged: (v) => s.role = v.first,
        ),
        const SizedBox(height: 8),
        Text(
            s.isWallbox
                ? 'A wallbox is an extra screen for a jukebox: it shows the same albums and numbers and adds '
                    'songs to the jukebox\'s queue, from another room or table. The music plays on the jukebox.'
                : 'The jukebox plays the music and holds the queue and the settings. You can add wallboxes '
                    '(other tablets or PCs running DukeBoxarr) later.',
            style: const TextStyle(color: Jb.chrome)),
      ];

  /// On the jukebox: let wallboxes connect, pair them, name and remove them.
  List<Widget> _wallboxesSection(AppScope app) {
    final s = app.settings;
    final host = app.wallboxHost;
    if (host == null) return const [];
    final online = host.onlineIds;
    return [
      _section('WALLBOXES'),
      const Text(
          'Wallboxes are other tablets or PCs running DukeBoxarr. They show this jukebox\'s albums with the '
          'same numbers and add songs to its queue, and they show the queue. The queue settings above '
          '(removing, skipping, bumping, random play) apply on them too.',
          style: TextStyle(color: Jb.chrome)),
      if (_console)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Wallboxes can connect', style: TextStyle(fontSize: 18)),
          subtitle: Text(
              'Address: ${host.addresses.isEmpty ? '?' : host.addresses.join(' or ')}'
              '  (port ${host is ConsoleWallboxes ? host.port : wallboxPort})',
              style: const TextStyle(color: Jb.chrome)),
        )
      else
        _switch('Let wallboxes connect', s.wallboxesEnabled, (v) => s.wallboxesEnabled = v,
            sub: host.running
                ? 'Address: ${host.addresses.isEmpty ? '?' : host.addresses.join(' or ')}  (port $wallboxPort)'
                : null),
      if (host.error != null) Text(host.error!, style: const TextStyle(color: Colors.redAccent)),
      if (s.wallboxesEnabled || _console) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _jbName,
              style: const TextStyle(fontSize: 18),
              decoration: InputDecoration(
                labelText: 'Jukebox name (shown on wallboxes)',
                hintText: _console ? 'Server' : PlexClient.deviceLabel,
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) => s.jukeboxName = v,
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
            onPressed: host.running ? (host.pairingCode == null ? host.startPairing : host.stopPairing) : null,
            icon: Icon(host.pairingCode == null ? Icons.add_link : Icons.close),
            label: Text(host.pairingCode == null ? 'PAIR A WALLBOX' : 'STOP PAIRING'),
          ),
        ]),
        if (host.pairingCode != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text.rich(
              TextSpan(children: [
                const TextSpan(text: 'On the new wallbox, choose "A wallbox" and enter  '),
                TextSpan(
                    text: host.pairingCode,
                    style: const TextStyle(
                        color: Jb.neon, fontSize: 32, letterSpacing: 6, fontFamilyFallback: Jb.mono)),
                const TextSpan(text: '\nThe code works once, for 5 minutes.'),
              ]),
              style: const TextStyle(fontSize: 18),
            ),
          ),
        const SizedBox(height: 8),
        if (host.paired.isEmpty)
          const Text('No wallboxes paired yet.', style: TextStyle(color: Jb.chrome))
        else
          for (final w in host.paired)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.tablet, size: 32, color: online.contains(w.id) ? Jb.neon : Colors.white24),
              title: Text(w.name, style: const TextStyle(fontSize: 18)),
              subtitle: Text(online.contains(w.id) ? 'Connected' : 'Not connected'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(
                  onPressed: () async {
                    final n = await _askName(w.name);
                    if (n != null) host.rename(w.id, n);
                  },
                  child: const Text('Rename'),
                ),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
                  onPressed: () async {
                    if (await _confirm('Remove ${w.name}?',
                        'It stops working until it is paired again with a new code.', 'Remove')) {
                      host.remove(w.id);
                    }
                  },
                  child: const Text('Remove'),
                ),
              ]),
            ),
      ],
      const SizedBox(height: 8),
      if (!_console)
        Row(children: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
          onPressed: () async {
            if (await _confirm(
                'Make this device a wallbox?',
                'It stops being a jukebox: it will add songs to another DukeBoxarr\'s queue instead of '
                    'playing them, and forgets its Plex sign-in. Display settings and the Settings PIN are kept.',
                'Make it a wallbox')) {
              await s.resetRole('wallbox');
            }
          },
          child: const Text('Make this device a wallbox'),
        ),
      ]),
    ];
  }

  Future<String?> _askName(String current) {
    final c = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Wallbox name'),
        content: TextField(
          controller: c,
          autofocus: true,
          style: const TextStyle(fontSize: 18),
          decoration: const InputDecoration(hintText: 'e.g. Bar, Patio, Table 4'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    ).whenComplete(c.dispose);
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
          ],
        ),
      ) ==
      true;

  // ------------------------------------------------------------- wallbox

  List<FoundJukebox>? _found;
  bool _searching = false;
  String? _pairMsg;

  Future<void> _search() async {
    setState(() {
      _searching = true;
      _pairMsg = null;
    });
    final found = await WallboxJukebox.discover();
    if (!mounted) return;
    setState(() {
      _found = found;
      _searching = false;
      if (found.length == 1) _addr.text = found.first.address;
    });
  }

  Future<void> _pair() async {
    final s = AppScope.of(context).settings;
    setState(() {
      _busy = true;
      _pairMsg = 'Pairing…';
    });
    try {
      await WallboxJukebox.pair(s, _addr.text, _pairCode.text);
      // Pairing rebuilds the app as a wallbox; this screen goes away.
    } catch (e) {
      if (mounted) setState(() => _pairMsg = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _wallboxScaffold(AppScope app) {
    final s = app.settings;
    final jb = app.jukebox;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Jb.cabinetHi,
        toolbarHeight: 72,
        automaticallyImplyLeading: !widget.setup,
        title: Text(widget.setup ? 'Welcome to DukeBoxarr — set up a wallbox' : 'Settings — ${s.wallboxName}',
            style: const TextStyle(color: Jb.neon, fontSize: 26)),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([s, app.library, jb]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(24),
          children: widget.setup ? _wallboxSetup(s) : _wallboxSettings(app),
        ),
      ),
    );
  }

  List<Widget> _wallboxSetup(Settings s) => [
        ..._roleChooser(s),
        _section('PAIR WITH THE JUKEBOX'),
        const Text(
            'On the jukebox, open Settings → Wallboxes, turn on "Let wallboxes connect" and press '
            '"Pair a wallbox". Then find the jukebox here and enter the code it shows.',
            style: TextStyle(color: Jb.chrome, fontSize: 16)),
        const SizedBox(height: 12),
        Row(children: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
            onPressed: _searching ? null : _search,
            icon: const Icon(Icons.wifi_find),
            label: Text(_searching ? 'Searching…' : 'Find jukeboxes'),
          ),
          const SizedBox(width: 16),
          if (_found != null && _found!.isEmpty)
            const Expanded(
              child: Text('None found. Type the address the jukebox shows under Settings → Wallboxes.',
                  style: TextStyle(color: Jb.chrome)),
            ),
        ]),
        if (_found != null && _found!.isNotEmpty)
          RadioGroup<String>(
            groupValue: normalizeAddress(_addr.text),
            onChanged: (a) => setState(() => _addr.text = a ?? ''),
            child: Column(children: [
              for (final j in _found!)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: j.address,
                  title: Text(j.name, style: const TextStyle(fontSize: 18)),
                  subtitle: Text(j.address),
                ),
            ]),
          ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(flex: 3, child: _field(_addr, 'Jukebox address', '192.168.1.20')),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: TextField(
              controller: _pairCode,
              keyboardType: TextInputType.number,
              maxLength: 6,
              style: const TextStyle(fontSize: 22, letterSpacing: 6, fontFamilyFallback: Jb.mono),
              decoration: const InputDecoration(
                  labelText: 'Pairing code', counterText: '', border: OutlineInputBorder()),
              onSubmitted: (_) => _pair(),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          FilledButton(onPressed: _busy ? null : _pair, child: const Text('PAIR')),
          const SizedBox(width: 16),
          if (_pairMsg != null) Expanded(child: Text(_pairMsg!, style: const TextStyle(color: Jb.chrome))),
        ]),
      ];

  List<Widget> _wallboxSettings(AppScope app) {
    final s = app.settings;
    final jb = app.jukebox as WallboxJukebox;
    return [
      _section('THIS WALLBOX'),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.tablet, size: 36, color: jb.connected ? Jb.neon : Colors.white24),
        title: Text(s.wallboxName, style: const TextStyle(fontSize: 20)),
        subtitle: Text(
            '${jb.connected ? 'Connected to' : 'Not connected to'} the jukebox ${s.pairedJukeboxName} '
            '(${s.jukeboxAddress}). Its name can be changed on the jukebox, under Settings → Wallboxes.'),
      ),
      const Text(
          'Queue rules (removing, skipping, bumping, random play) and album numbering come from the jukebox.',
          style: TextStyle(color: Jb.chrome)),
      const SizedBox(height: 12),
      Row(children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
          onPressed: app.library.loading || !jb.connected ? null : jb.reloadCatalog,
          icon: const Icon(Icons.sync),
          label: const Text('Reload library'),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            app.library.loading
                ? app.library.status
                : app.library.error ?? '${app.library.songs.length} songs · ${app.library.entries.length} selections',
            style: TextStyle(color: app.library.error != null ? Colors.redAccent : Jb.chrome),
          ),
        ),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 12, runSpacing: 12, children: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
          onPressed: () async {
            if (await _confirm('Pair with a different jukebox?',
                'This wallbox disconnects from ${s.pairedJukeboxName} and asks for a new pairing code.', 'Unpair')) {
              await s.resetRole('wallbox');
            }
          },
          child: const Text('Pair with a different jukebox'),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
          onPressed: () async {
            if (await _confirm(
                'Make this device the jukebox?',
                'It stops being a wallbox and will play music itself. You\'ll sign in to Plex next.',
                'Make it the jukebox')) {
              await s.resetRole('jukebox');
            }
          },
          child: const Text('Make this device the jukebox'),
        ),
      ]),
      ..._batteryCareSection(app),
      ..._securitySection(s),
      ..._displaySection(s),
      ..._aboutSection(),
    ];
  }

  Future<void> _confirmRenumber(BuildContext context) async {
    final app = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Renumber all albums?'),
        content: const Text('Every album gets a new number, so any printed or remembered codes will change.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Renumber')),
        ],
      ),
    );
    if (ok == true) await app.admin!.rebuildCatalog(renumber: true);
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.only(top: 28, bottom: 8),
        child: Text(t, style: const TextStyle(color: Jb.neon, fontSize: 18, fontWeight: FontWeight.bold, letterSpacing: 3)),
      );

  Widget _field(TextEditingController c, String label, String hint, {bool obscure = false}) => TextField(
        controller: c,
        obscureText: obscure,
        style: const TextStyle(fontSize: 18),
        decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
      );

  Widget _switch(String title, bool v, ValueChanged<bool> on, {String? sub}) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title, style: const TextStyle(fontSize: 18)),
        subtitle: sub == null ? null : Text(sub, style: const TextStyle(color: Jb.chrome)),
        value: v,
        onChanged: on,
      );

  Widget _stepper(String title, int v, int min, int max, ValueChanged<int> on,
      {int step = 1, bool rebuild = false}) {
    void set(int n) {
      on(n);
      if (rebuild) AppScope.of(context).admin?.rebuildCatalog();
    }

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: const TextStyle(fontSize: 18)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(iconSize: 32, onPressed: v - step >= min ? () => set(v - step) : null, icon: const Icon(Icons.remove_circle_outline)),
        SizedBox(width: 44, child: Text('$v', textAlign: TextAlign.center, style: const TextStyle(fontSize: 22))),
        IconButton(iconSize: 32, onPressed: v + step <= max ? () => set(v + step) : null, icon: const Icon(Icons.add_circle_outline)),
      ]),
    );
  }
}

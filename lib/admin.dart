import 'core/foundation.dart';
import 'jukebox.dart';
import 'library.dart';
import 'plex_client.dart';
import 'settings.dart';

/// The library as Settings shows it.
typedef LibraryStatus = ({bool loading, String status, String? error, int songs, int entries, DateTime? syncedAt});

/// What the jukebox's Settings screen does besides changing settings: Plex
/// sign-in, library sync, output, AI models. On the jukebox app it acts
/// directly ([LocalAdmin]); in the server's web console it asks the server
/// (ConsoleAdmin).
abstract class JukeboxAdmin extends ChangeNotifier {
  /// True in the web console: the jukebox is a server with no speakers.
  bool get console => false;

  /// Whether "This device" is an output choice.
  bool get hasLocalOutput => !console;

  LibraryStatus get library;
  String? get aiError;
  String? get outputError;

  /// Starts a plex.tv/link sign-in.
  Future<({int id, String code})> createPin();

  /// Once the code has been entered on plex.tv/link: the token to put in
  /// the token field (the console gets a placeholder; the server keeps the
  /// token). Null while still waiting.
  Future<String?> checkPin(int id);

  /// Tests the connection, then saves it. Returns the music libraries and
  /// the one chosen (the first, if [lib] doesn't exist).
  Future<({List<String> sections, String library})> connect(String url, String token, String lib);

  Future<void> sync();

  Future<List<PlexHomeUser>> homeUsers();

  /// Acts as [user] from now on (with their [pin], if they have one) and
  /// re-syncs the library, since restricted users see less.
  Future<void> switchUser(PlexHomeUser user, String? pin);

  Future<List<PlexPlayer>> findPlayers();

  /// Plays on [player]; null = this device.
  Future<void> chooseOutput(PlexPlayer? player);

  Future<List<String>> aiModels();

  Future<void> rebuildCatalog({bool renumber = false});
}

/// The jukebox app's own Settings: acts on its objects directly.
class LocalAdmin extends JukeboxAdmin {
  final Settings settings;
  final Library lib;
  final HostJukebox jukebox;

  LocalAdmin(this.settings, this.lib, this.jukebox) {
    lib.addListener(notifyListeners);
    jukebox.addListener(notifyListeners);
  }

  @override
  void dispose() {
    lib.removeListener(notifyListeners);
    jukebox.removeListener(notifyListeners);
    super.dispose();
  }

  @override
  LibraryStatus get library => libraryStatus(lib);

  static LibraryStatus libraryStatus(Library l) => (
    loading: l.loading,
    status: l.status,
    error: l.error,
    songs: l.songs.length,
    entries: l.entries.length,
    syncedAt: l.syncedAt,
  );

  @override
  String? get aiError => jukebox.aiError;

  @override
  String? get outputError => jukebox.outputError;

  @override
  Future<({int id, String code})> createPin() => PlexClient.createPin(settings.clientId);

  @override
  Future<String?> checkPin(int id) => PlexClient.checkPin(settings.clientId, id);

  @override
  Future<({List<String> sections, String library})> connect(String url, String token, String lib) =>
      connectPlex(settings, this.lib, url, token, lib);

  /// Shared with the server.
  static Future<({List<String> sections, String library})> connectPlex(
    Settings settings,
    Library library,
    String url,
    String token,
    String lib,
  ) async {
    final sections = await PlexClient(url.trim(), token.trim(), settings.clientId).musicSections();
    if (sections.isEmpty) throw PlexException('Connected, but no music libraries found');
    final chosen = sections.containsKey(lib.trim()) ? lib.trim() : sections.keys.first;
    await settings.setPlex(url, token, chosen);
    library.resetClient();
    return (sections: sections.keys.toList(), library: chosen);
  }

  @override
  Future<void> sync() => lib.sync();

  @override
  Future<List<PlexHomeUser>> homeUsers() => PlexClient.homeUsers(settings.clientId, settings.plexAccountToken);

  @override
  Future<void> switchUser(PlexHomeUser user, String? pin) => switchPlexUser(settings, lib, user, pin);

  /// Shared with the server.
  static Future<void> switchPlexUser(Settings s, Library library, PlexHomeUser user, String? pin) async {
    var serverId = s.serverId;
    if (serverId.isEmpty) {
      serverId = await library.client.machineId() ?? '';
      s.serverId = serverId;
    }
    final serverToken = await PlexClient.switchHomeUser(s.clientId, s.plexAccountToken, user.uuid, serverId, pin: pin);
    // The account's admin user is "no switched user".
    if (user.admin) {
      await s.setPlexUser('', '', serverToken);
    } else {
      await s.setPlexUser(user.title, user.uuid, serverToken, userToken: PlexClient.homeUserToken(user.uuid));
    }
    library.resetClient();
    await library.sync();
  }

  @override
  Future<List<PlexPlayer>> findPlayers() => lib.client.players(plexTvToken: settings.plexTvToken);

  @override
  Future<void> chooseOutput(PlexPlayer? p) async {
    await settings.setOutput(p?.id ?? '', p?.name ?? '', p?.uris ?? const []);
    await jukebox.applyOutputSetting();
  }

  @override
  Future<List<String>> aiModels() => jukebox.ai.models();

  @override
  Future<void> rebuildCatalog({bool renumber = false}) => lib.rebuildCatalog(renumber: renumber);
}

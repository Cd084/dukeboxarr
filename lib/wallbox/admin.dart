import '../core/foundation.dart';

class PairedWallbox {
  final String id; // the wallbox's DukeBoxarr client id
  String name;
  final String token;

  /// The server's web console (its own screen, in a browser), not a wallbox.
  final bool console;
  PairedWallbox(this.id, this.name, this.token, {this.console = false});

  Map<String, String> toJson() => {'id': id, 'name': name, 'token': token};
  factory PairedWallbox.fromJson(Map j) => PairedWallbox(j['id'], j['name'], j['token']);
}

/// What Settings → Wallboxes shows and does: the jukebox's own
/// [WallboxHost], or in the web console the server's, over the network.
abstract class WallboxAdmin extends ChangeNotifier {
  bool get running;

  /// This jukebox's network addresses, for typing into a wallbox.
  List<String> get addresses;

  /// Why the server couldn't start (e.g. the port is in use).
  String? get error;

  /// The 6-digit code a new wallbox must enter; null when not pairing.
  String? get pairingCode;

  List<PairedWallbox> get paired;
  Set<String> get onlineIds;

  void startPairing();
  void stopPairing();
  void rename(String id, String newName);
  void remove(String id);
}

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel openSocket(Uri uri, String token) => IOWebSocketChannel.connect(
      uri,
      headers: {'Authorization': 'Bearer $token'},
      pingInterval: const Duration(seconds: 5),
      connectTimeout: const Duration(seconds: 10),
    );

/// Opens the wallbox WebSocket: with an Authorization header and keep-alive
/// pings in the apps; in a browser (which can't set headers) the token goes
/// in the URL and the browser's own cookie also identifies it.
library;

export 'socket_io.dart' if (dart.library.js_interop) 'socket_web.dart';

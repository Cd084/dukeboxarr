/// Where the library cache (library.json) and selection numbers
/// (numbers.json) are kept: files in the data folder, or memory in a web
/// browser (which copies them from the server on every visit).
library;

export 'store_api.dart';
export 'store_io.dart' if (dart.library.js_interop) 'store_web.dart';

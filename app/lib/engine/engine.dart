/// The extension engine: runs the sources from repos you add (Aniyomi,
/// Mangayomi, CloudStream, Sora). Only available on the phone; the browser
/// preview gets a stand-in that reports it as unavailable.
library;

export 'engine_stub.dart' if (dart.library.io) 'engine_native.dart';

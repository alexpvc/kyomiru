/// The manga reader. Only on the phone; the browser preview has a stand-in.
library;

export 'reader_stub.dart' if (dart.library.io) 'reader_native.dart';

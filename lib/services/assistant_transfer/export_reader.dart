/// Reads an export file from disk (native) or says it cannot (web).
library;

export 'export_reader_stub.dart' if (dart.library.io) 'export_reader_io.dart';

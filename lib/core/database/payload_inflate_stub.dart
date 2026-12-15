// lib/core/database/payload_inflate_stub.dart
//
// The web has no dart:io zlib: package:archive inflates there.

import 'dart:typed_data';

/// Always null on the web; see payload_inflate_io.dart.
Uint8List? inflateRawNative(Uint8List data) => null;

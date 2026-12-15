// lib/core/database/payload_inflate_io.dart
//
// Raw deflate through the platform's zlib (dart:io), about three times
// faster than the pure-Dart `Inflate` of package:archive (CHAT-229).

import 'dart:io' as io;
import 'dart:typed_data';

/// The inflated bytes of the raw deflate stream [data], or null when zlib
/// cannot read it (the caller then tries package:archive).
Uint8List? inflateRawNative(Uint8List data) {
  try {
    final out = io.ZLibDecoder(raw: true).convert(data);
    return out is Uint8List ? out : Uint8List.fromList(out);
  } catch (_) {
    return null;
  }
}

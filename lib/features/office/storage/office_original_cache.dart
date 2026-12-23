// lib/features/office/storage/office_original_cache.dart
//
// The original bytes of Office files sent in a chat, so "In Office öffnen"
// on the file card has the real docx/xlsx/pptx and not only the Markdown
// the chat keeps (docs/OFFICE.md, "Open a chat attachment in Office").
//
// The smallest safe version: when a document attachment finished its
// conversion to Markdown, the file is copied from its local path into
// `<support>/office_originals/<key>.bin`. The key is the SHA-256 of the file
// name and the Markdown, which the message keeps too, so the card finds the
// copy again without a new field in the chat payload. Only this device has
// the copy: a chat synced to another device, or a file the AI sent, has no
// original and the card shows no Office button there.
//
// Plaintext on disk, like the image cache and the SQLite chat cache: the key
// would live on the same device (CLAUDE.md, "Local Cache Architecture").
// Files over [kOfficeMaxImportBytes] are not kept. The whole cache stays
// under [maxBytes]; the oldest kept files go first. Never logs a name or content.

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/platform/io_helper.dart' show Directory, File;
import 'package:chuk_chat/core/files/path_provider_stub.dart'
    if (dart.library.io) 'package:path_provider/path_provider.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';

class OfficeOriginalCache {
  const OfficeOriginalCache._();

  /// Upper bound for all kept originals.
  static const int maxBytes = 500 * 1024 * 1024;

  /// Test hook: a directory instead of the app support directory.
  @visibleForTesting
  static Directory? debugRootOverride;

  static Future<Directory?>? _dirFuture;

  /// The lookup key of a sent file: SHA-256 over name and Markdown, both
  /// trimmed (older messages are read back trimmed).
  static String keyFor(String fileName, String markdown) => sha256
      .convert(
        utf8.encode(
          'office-original-v1\n${fileName.trim()}\n${markdown.trim()}',
        ),
      )
      .toString();

  static Future<Directory?> _dir() {
    final Directory? override = debugRootOverride;
    if (override != null) return Future<Directory?>.value(override);
    if (kIsWeb) return Future<Directory?>.value(null);
    return _dirFuture ??= () async {
      try {
        final Directory support = await getApplicationSupportDirectory();
        final Directory dir = Directory('${support.path}/office_originals');
        if (!await dir.exists()) await dir.create(recursive: true);
        return dir;
      } catch (_) {
        return null;
      }
    }();
  }

  static Future<File?> _file(String fileName, String markdown) async {
    final Directory? dir = await _dir();
    if (dir == null) return null;
    return File('${dir.path}/${keyFor(fileName, markdown)}.bin');
  }

  /// Keeps a copy of the file at [path] for the message with [fileName]
  /// and [markdown]. Only kinds Office imports, up to 25 MB. Never throws.
  static Future<void> keepFromPath({
    required String fileName,
    required String markdown,
    required String path,
  }) async {
    if (kIsWeb || path.isEmpty || !officeCanImport(fileName)) return;
    try {
      final File source = File(path);
      if (!await source.exists()) return;
      final int length = await source.length();
      if (length == 0 || length > kOfficeMaxImportBytes) return;
      await keepBytes(
        fileName: fileName,
        markdown: markdown,
        bytes: await source.readAsBytes(),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[office] original not kept: ${e.runtimeType}');
      }
    }
  }

  /// Keeps [bytes] for the message with [fileName] and [markdown].
  static Future<void> keepBytes({
    required String fileName,
    required String markdown,
    required Uint8List bytes,
  }) async {
    if (!officeCanImport(fileName)) return;
    if (bytes.isEmpty || bytes.length > kOfficeMaxImportBytes) return;
    try {
      final File? target = await _file(fileName, markdown);
      if (target == null) return;
      final File tmp = File('${target.path}.part');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
      unawaited(_prune());
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[office] original not kept: ${e.runtimeType}');
      }
    }
  }

  /// True when this device has the original.
  static Future<bool> has(String fileName, String markdown) async {
    if (!officeCanImport(fileName)) return false;
    try {
      final File? f = await _file(fileName, markdown);
      return f != null && await f.exists();
    } catch (_) {
      return false;
    }
  }

  /// The original bytes, or null.
  static Future<Uint8List?> read(String fileName, String markdown) async {
    try {
      final File? f = await _file(fileName, markdown);
      if (f == null || !await f.exists()) return null;
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _prune() async {
    final Directory? dir = await _dir();
    if (dir == null) return;
    try {
      final List<File> files = <File>[
        await for (final Object e in dir.list())
          if (e is File && e.path.endsWith('.bin')) e,
      ];
      final List<(File, int, DateTime)> stats = <(File, int, DateTime)>[];
      int total = 0;
      for (final File f in files) {
        final int size = await f.length();
        stats.add((f, size, await f.lastModified()));
        total += size;
      }
      if (total <= maxBytes) return;
      stats.sort(
        ((File, int, DateTime) a, (File, int, DateTime) b) =>
            a.$3.compareTo(b.$3),
      );
      for (final (File f, int size, DateTime _) in stats) {
        if (total <= maxBytes) break;
        await f.delete();
        total -= size;
      }
    } catch (_) {
      // A file in use or gone: the next write tries again.
    }
  }
}

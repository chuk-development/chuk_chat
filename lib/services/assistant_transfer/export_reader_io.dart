/// Reads an export file from disk on a background isolate (CHAT-267).
///
/// The file is a ZIP (ChatGPT, Claude, Grok, Takeout, DeepSeek, a Sidekick
/// export) or a bare JSON file. Nothing is loaded whole: the ZIP's central
/// directory is read, and each wanted entry is inflated as a stream straight
/// into the JSON element reader. So a 500 MB `conversations.json` needs the
/// memory of its largest single conversation, not of the file.
///
/// Only the user's device reads the file. Nothing here sends anything.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:chuk_chat/services/assistant_transfer/export_parsers.dart';
import 'package:chuk_chat/services/assistant_transfer/json_array_stream.dart';
import 'package:chuk_chat/services/assistant_transfer/sidekick_export_format.dart';
import 'package:chuk_chat/services/assistant_transfer/transfer_models.dart';

/// Import from files is possible on this platform.
const bool kExportFilesSupported = true;

/// Parses the export at [path] on a background isolate.
Future<ParsedExport> parseExportFileInBackground(
  String path, {
  AssistantSource? expected,
  bool includeArchive = false,
  ImportCaps caps = const ImportCaps(),
}) => Isolate.run(
  () => parseExportFile(
    path,
    expected: expected,
    includeArchive: includeArchive,
    caps: caps,
  ),
  debugName: 'assistant-export-import',
);

/// The same, on the calling isolate (tests).
Future<ParsedExport> parseExportFile(
  String path, {
  AssistantSource? expected,
  bool includeArchive = false,
  ImportCaps caps = const ImportCaps(),
}) async {
  final File file = File(path);
  final RandomAccessFile raf = await file.open();
  try {
    final List<int> head = await raf.read(4);
    final bool isZip =
        head.length == 4 &&
        head[0] == 0x50 &&
        head[1] == 0x4B &&
        head[2] == 3 &&
        head[3] == 4;
    if (!isZip) {
      return await _parseJsonStream(
        name: file.uri.pathSegments.isEmpty ? path : file.uri.pathSegments.last,
        open: () => file.openRead(),
        expected: expected,
        includeArchive: includeArchive,
        caps: caps,
      );
    }
    final List<ZipEntry> entries = await readZipDirectory(raf);
    return await _parseZip(file, raf, entries, expected, includeArchive, caps);
  } finally {
    await raf.close();
  }
}

// ------------------------------------------------------------------ ZIP --

/// One file in a ZIP's central directory.
class ZipEntry {
  ZipEntry(
    this.name,
    this.method,
    this.compressedSize,
    this.size,
    this.localOffset,
  );
  final String name;

  /// 0 = stored, 8 = deflated. Other methods are not read.
  final int method;
  final int compressedSize;
  final int size;
  final int localOffset;

  String get baseName => name.split('/').last;
}

/// Reads the central directory of the ZIP open in [raf]. ZIP64 is read for
/// archives over 4 GB (Takeout).
Future<List<ZipEntry>> readZipDirectory(RandomAccessFile raf) async {
  final int length = await raf.length();
  // The end record sits in the last 64 KiB + 22 bytes.
  final int tail = length < 65557 ? length : 65557;
  await raf.setPosition(length - tail);
  final Uint8List end = await raf.read(tail);
  int eocd = -1;
  for (int i = end.length - 22; i >= 0; i--) {
    if (end[i] == 0x50 &&
        end[i + 1] == 0x4B &&
        end[i + 2] == 5 &&
        end[i + 3] == 6) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw const FormatException('not a ZIP file (no end record)');
  final ByteData e = ByteData.sublistView(end);
  int count = e.getUint16(eocd + 10, Endian.little);
  int dirSize = e.getUint32(eocd + 12, Endian.little);
  int dirOffset = e.getUint32(eocd + 16, Endian.little);
  if (dirOffset == 0xFFFFFFFF || count == 0xFFFF) {
    // ZIP64: the locator sits 20 bytes before the end record.
    final int loc = eocd - 20;
    if (loc >= 0 && e.getUint32(loc, Endian.little) == 0x07064b50) {
      final int rec64 = e.getUint64(loc + 8, Endian.little);
      await raf.setPosition(rec64);
      final ByteData r = ByteData.sublistView(await raf.read(56));
      count = r.getUint64(32, Endian.little);
      dirSize = r.getUint64(40, Endian.little);
      dirOffset = r.getUint64(48, Endian.little);
    }
  }
  await raf.setPosition(dirOffset);
  final Uint8List dir = await raf.read(dirSize);
  final ByteData d = ByteData.sublistView(dir);
  final List<ZipEntry> out = <ZipEntry>[];
  int p = 0;
  for (int i = 0; i < count && p + 46 <= dir.length; i++) {
    if (d.getUint32(p, Endian.little) != 0x02014b50) break;
    final int method = d.getUint16(p + 10, Endian.little);
    int csize = d.getUint32(p + 20, Endian.little);
    int usize = d.getUint32(p + 24, Endian.little);
    final int nameLen = d.getUint16(p + 28, Endian.little);
    final int extraLen = d.getUint16(p + 30, Endian.little);
    final int commentLen = d.getUint16(p + 32, Endian.little);
    int offset = d.getUint32(p + 42, Endian.little);
    final String name = utf8.decode(
      dir.sublist(p + 46, p + 46 + nameLen),
      allowMalformed: true,
    );
    // ZIP64 extra field (id 1): the sizes and the offset that overflowed.
    int x = p + 46 + nameLen;
    final int xEnd = x + extraLen;
    while (x + 4 <= xEnd) {
      final int id = d.getUint16(x, Endian.little);
      final int len = d.getUint16(x + 2, Endian.little);
      if (id == 1) {
        int q = x + 4;
        if (usize == 0xFFFFFFFF) {
          usize = d.getUint64(q, Endian.little);
          q += 8;
        }
        if (csize == 0xFFFFFFFF) {
          csize = d.getUint64(q, Endian.little);
          q += 8;
        }
        if (offset == 0xFFFFFFFF) offset = d.getUint64(q, Endian.little);
      }
      x += 4 + len;
    }
    out.add(ZipEntry(name, method, csize, usize, offset));
    p += 46 + nameLen + extraLen + commentLen;
  }
  return out;
}

/// The bytes of one entry, inflated as they stream. Throws on an unknown
/// compression method.
Future<Stream<List<int>>> openZipEntry(
  File file,
  RandomAccessFile raf,
  ZipEntry entry,
) async {
  await raf.setPosition(entry.localOffset);
  final ByteData h = ByteData.sublistView(await raf.read(30));
  if (h.getUint32(0, Endian.little) != 0x04034b50) {
    throw const FormatException('bad ZIP entry');
  }
  final int start =
      entry.localOffset +
      30 +
      h.getUint16(26, Endian.little) +
      h.getUint16(28, Endian.little);
  final Stream<List<int>> raw = file.openRead(
    start,
    start + entry.compressedSize,
  );
  return switch (entry.method) {
    0 => raw,
    8 => raw.transform(ZLibDecoder(raw: true)),
    _ => throw FormatException('ZIP method ${entry.method} is not supported'),
  };
}

Future<ParsedExport> _parseZip(
  File file,
  RandomAccessFile raf,
  List<ZipEntry> entries,
  AssistantSource? expected,
  bool includeArchive,
  ImportCaps caps,
) async {
  ZipEntry? named(bool Function(String base, String full) test) {
    for (final ZipEntry e in entries) {
      if (test(e.baseName.toLowerCase(), e.name.toLowerCase())) return e;
    }
    return null;
  }

  // Our own export first: it is small and has its own reader.
  final ZipEntry? sidekick = named((String b, _) => b == kSidekickJsonName);
  if (sidekick != null) {
    final List<int> bytes = await _readAll(
      await openZipEntry(file, raf, sidekick),
    );
    final SidekickExport? export = SidekickExport.fromJson(
      jsonDecode(utf8.decode(bytes)),
    );
    if (export == null) {
      throw const FormatException('this Sidekick export is from a newer app');
    }
    return export.toParsed(includeArchive: includeArchive);
  }

  final List<ZipEntry> conversations = entries.where((ZipEntry e) {
    final String b = e.baseName.toLowerCase();
    return RegExp(r'^conversations(-\d+)?\.json$').hasMatch(b);
  }).toList()..sort((ZipEntry a, ZipEntry b) => a.name.compareTo(b.name));
  final ZipEntry? grok = named((String b, _) => b == 'prod-grok-backend.json');
  // Takeout: the Gemini folder name is localized, the file name is not.
  final ZipEntry? gemini = named(
    (String b, String full) =>
        b == 'myactivity.json' &&
        (full.contains('gemini') || full.contains('bard')),
  );

  AccumulatorBox? box;
  final List<String> warnings = <String>[];
  for (final ZipEntry entry in conversations) {
    box = await _readConversations(
      () => openZipEntry(file, raf, entry),
      box,
      expected,
      includeArchive,
      caps,
    );
  }
  if (grok != null) {
    box = await _readConversations(
      () => openZipEntry(file, raf, grok),
      box,
      AssistantSource.grok,
      includeArchive,
      caps,
      arrayKey: 'conversations',
    );
  }
  if (gemini != null) {
    box = await _readConversations(
      () => openZipEntry(file, raf, gemini),
      box,
      AssistantSource.gemini,
      includeArchive,
      caps,
    );
  }
  box ??= AccumulatorBox(
    ExportAccumulator(
      source: expected ?? AssistantSource.other,
      includeArchive: includeArchive,
      caps: caps,
    ),
  );

  // Claude's memory and projects files (optional, keys not confirmed).
  final ZipEntry? memories = named((String b, _) => b == 'memories.json');
  if (memories != null && memories.size < 32 * 1024 * 1024) {
    try {
      final List<int> bytes = await _readAll(
        await openZipEntry(file, raf, memories),
      );
      box.acc.result.memoryItems.addAll(
        parseClaudeMemories(
          jsonDecode(utf8.decode(bytes, allowMalformed: true)),
        ),
      );
    } on FormatException {
      warnings.add('memories.json could not be read.');
    }
  }
  final ZipEntry? projects = named((String b, _) => b == 'projects.json');
  if (projects != null && projects.size < 32 * 1024 * 1024) {
    try {
      final List<int> bytes = await _readAll(
        await openZipEntry(file, raf, projects),
      );
      box.acc.result.memoryItems.addAll(
        parseClaudeProjects(
          jsonDecode(utf8.decode(bytes, allowMalformed: true)),
        ),
      );
    } on FormatException {
      warnings.add('projects.json could not be read.');
    }
  }
  if (conversations.isEmpty && grok == null && gemini == null) {
    warnings.add('No chats were found in this ZIP.');
  }
  final ParsedExport out = box.acc.finish();
  out.warnings.addAll(warnings);
  if (box.skipped > 0) {
    out.warnings.add(
      '${box.skipped} chats could not be read and were skipped.',
    );
  }
  if (out.archiveTruncated) {
    out.warnings.add(
      'The archive is capped at 50 MB; the rest of the chats were left out.',
    );
  }
  return out;
}

/// The accumulator and its counters while several files are read into it.
class AccumulatorBox {
  AccumulatorBox(this.acc);
  final ExportAccumulator acc;
  int skipped = 0;
}

Future<AccumulatorBox?> _readConversations(
  Future<Stream<List<int>>> Function() open,
  AccumulatorBox? box,
  AssistantSource? expected,
  bool includeArchive,
  ImportCaps caps, {
  String? arrayKey,
}) async {
  final JsonArrayStats stats = JsonArrayStats();
  AssistantSource? format = expected == AssistantSource.other ? null : expected;
  await for (final Object? element in jsonArrayElementsFromBytes(
    await open(),
    arrayKey: arrayKey,
    stats: stats,
  )) {
    if (element is! Map) continue;
    final Map<String, dynamic> m = element.map(
      (Object? k, Object? v) => MapEntry('$k', v),
    );
    // The file decides the format: a user who picked "ChatGPT" for a Claude
    // export still gets a working import.
    format = detectElementSource(m) ?? format;
    box ??= AccumulatorBox(
      ExportAccumulator(
        source: format ?? AssistantSource.other,
        includeArchive: includeArchive,
        caps: caps,
      ),
    );
    final ExportAccumulator acc = box.acc;
    if (acc.result.source == AssistantSource.other && format != null) {
      acc.result.source = format;
    }
    try {
      switch (format) {
        case AssistantSource.chatgpt:
          final ImportedConversation? c = parseChatGptConversation(
            m,
            onContext: acc.addContext,
          );
          if (c != null) acc.addConversation(c);
        case AssistantSource.claude:
          final ImportedConversation? c = parseClaudeConversation(m);
          if (c != null) acc.addConversation(c);
        case AssistantSource.grok:
          final ImportedConversation? c = parseGrokConversation(m);
          if (c != null) acc.addConversation(c);
        case AssistantSource.deepseek:
          final ImportedConversation? c = parseDeepSeekConversation(m);
          if (c != null) acc.addConversation(c);
        case AssistantSource.gemini:
          final t = parseGeminiActivity(m);
          if (t != null) acc.addGeminiTurn(t);
        case AssistantSource.sidekick || AssistantSource.other || null:
          box.skipped++;
      }
    } on Object {
      // One odd element never ends the import.
      box.skipped++;
    }
  }
  if (box != null) box.skipped += stats.skipped;
  return box;
}

Future<ParsedExport> _parseJsonStream({
  required String name,
  required Stream<List<int>> Function() open,
  required AssistantSource? expected,
  required bool includeArchive,
  required ImportCaps caps,
}) async {
  final String lower = name.toLowerCase();
  if (lower == kSidekickJsonName) {
    final List<int> bytes = await _readAll(open());
    final SidekickExport? export = SidekickExport.fromJson(
      jsonDecode(utf8.decode(bytes)),
    );
    if (export == null) throw const FormatException('not a Sidekick export');
    return export.toParsed(includeArchive: includeArchive);
  }
  if (lower == 'memories.json') {
    final List<int> bytes = await _readAll(open());
    return ParsedExport(
      source: AssistantSource.claude,
      memoryItems: parseClaudeMemories(
        jsonDecode(utf8.decode(bytes, allowMalformed: true)),
      ),
    );
  }
  // A Grok file is an object with "conversations"; everything else an array.
  final bool grok =
      lower == 'prod-grok-backend.json' ||
      (expected == AssistantSource.grok && !lower.startsWith('conversations'));
  final AccumulatorBox? box = await _readConversations(
    () async => open(),
    null,
    grok ? AssistantSource.grok : expected,
    includeArchive,
    caps,
    arrayKey: grok ? 'conversations' : null,
  );
  final ParsedExport out =
      (box?.acc ?? ExportAccumulator(source: expected ?? AssistantSource.other))
          .finish();
  if ((box?.skipped ?? 0) > 0) {
    out.warnings.add(
      '${box?.skipped} chats could not be read and were skipped.',
    );
  }
  if (out.archiveTruncated) {
    out.warnings.add(
      'The archive is capped at 50 MB; the rest of the chats were left out.',
    );
  }
  return out;
}

Future<List<int>> _readAll(Stream<List<int>> s) async {
  final BytesBuilder b = BytesBuilder(copy: false);
  await for (final List<int> chunk in s) {
    b.add(chunk);
  }
  return b.takeBytes();
}

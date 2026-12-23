import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/platform/io_helper.dart' as ioh;
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/storage/office_original_cache.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('office_originals_test');
    OfficeOriginalCache.debugRootOverride = ioh.Directory(dir.path);
  });

  tearDown(() async {
    OfficeOriginalCache.debugRootOverride = null;
    await dir.delete(recursive: true);
  });

  test('keeps a sent file under name + markdown, finds it again', () async {
    final File src = File('${dir.path}/src.docx')
      ..writeAsBytesSync(<int>[80, 75, 3, 4, 9]);
    await OfficeOriginalCache.keepFromPath(
      fileName: 'Brief.docx',
      markdown: '# Brief\n\nHallo',
      path: src.path,
    );
    expect(
      await OfficeOriginalCache.has('Brief.docx', '# Brief\n\nHallo'),
      isTrue,
    );
    // Messages read back trimmed: same key.
    expect(
      await OfficeOriginalCache.read('Brief.docx', '  # Brief\n\nHallo\n'),
      <int>[80, 75, 3, 4, 9],
    );
    expect(await OfficeOriginalCache.has('Brief.docx', 'other text'), isFalse);
    // The file name on disk says nothing about the file.
    final List<String> names = dir
        .listSync()
        .map((FileSystemEntity e) => e.uri.pathSegments.last)
        .toList();
    expect(names.where((String n) => n.contains('Brief')), isEmpty);
  });

  test('keeps nothing Office cannot open, nothing too large', () async {
    await OfficeOriginalCache.keepBytes(
      fileName: 'a.pdf',
      markdown: 'x',
      bytes: Uint8List.fromList(<int>[1]),
    );
    expect(await OfficeOriginalCache.has('a.pdf', 'x'), isFalse);
    final File big = File('${dir.path}/big.xlsx');
    final RandomAccessFile raf = big.openSync(mode: FileMode.write);
    raf.setPositionSync(kOfficeMaxImportBytes + 1);
    raf.writeByteSync(0);
    raf.closeSync();
    await OfficeOriginalCache.keepFromPath(
      fileName: 'big.xlsx',
      markdown: 'x',
      path: big.path,
    );
    expect(await OfficeOriginalCache.has('big.xlsx', 'x'), isFalse);
    // A missing source is not an error.
    await OfficeOriginalCache.keepFromPath(
      fileName: 'gone.docx',
      markdown: 'x',
      path: '${dir.path}/nope.docx',
    );
    expect(await OfficeOriginalCache.has('gone.docx', 'x'), isFalse);
  });
}

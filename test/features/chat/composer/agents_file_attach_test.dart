// A Sidekick chat takes any file: picked, dropped or shared. What it cannot
// take, it says.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/files/agents_attachment_store.dart';
import 'package:chuk_chat/features/agents/files/agents_attachments.dart';
import 'package:chuk_chat/features/chat/composer/file_attachment_handler.dart';

void main() {
  late Directory dir;
  late FileAttachmentHandler files;
  late List<String> errors;

  setUp(() {
    dir = Directory(
      'build/test_tmp/attach_${DateTime.now().microsecondsSinceEpoch}',
    )..createSync(recursive: true);
    AgentsAttachmentStore.rootOverride = () async => '${dir.path}/store';
    AgentsAttachmentStore.userOverride = () => 'user-1';
    AgentsAttachmentStore.sealOverride = (Uint8List b) async => base64Encode(b);
    AgentsAttachmentStore.openOverride = (String s) async => base64Decode(s);
    errors = <String>[];
    files = FileAttachmentHandler()
      ..isAgentsThread = (() => true)
      ..onError = errors.add;
  });
  tearDown(() {
    AgentsAttachmentStore.rootOverride = null;
    AgentsAttachmentStore.userOverride = null;
    AgentsAttachmentStore.sealOverride = null;
    AgentsAttachmentStore.openOverride = null;
    AgentsAttachmentStore.resetForTest();
    dir.deleteSync(recursive: true);
  });

  String write(String name, [int bytes = 3]) {
    final RandomAccessFile f = File('${dir.path}/$name')
        .openSync(mode: FileMode.write);
    if (bytes > 0) {
      f
        ..setPositionSync(bytes - 1)
        ..writeByteSync(1);
    }
    f.closeSync();
    return '${dir.path}/$name';
  }

  test('a dropped or picked ZIP and unknown types attach', () async {
    await files.handleDroppedFiles(<String>[
      write('export.zip'),
      write('data.sqlite'),
      write('README'),
      write('film.mkv'),
    ]);
    expect(errors, isEmpty);
    expect(files.attachedFiles.map((f) => f.fileName), <String>[
      'export.zip',
      'data.sqlite',
      'README',
      'film.mkv',
    ]);
    expect(files.attachedFiles.every((f) => !f.isUploading), isTrue);
  });

  test('a shared ZIP attaches on a phone', () async {
    await files.attachLocalFiles(<({String path, String name})>[
      (path: write('a.zip'), name: 'a.zip'),
    ], supportsImages: false);
    expect(errors, isEmpty);
    expect(files.attachedFiles.single.fileName, 'a.zip');
  });

  test('too large, empty, a folder and a lost file each say so', () async {
    Directory('${dir.path}/photos').createSync();
    await files.handleDroppedFiles(<String>[
      write('big.zip', kAgentsAttachmentMaxBytes + 1),
      write('nothing.zip', 0),
      '${dir.path}/photos',
      '${dir.path}/gone.zip',
      write('good.zip'),
    ]);
    expect(errors, <String>[
      '"big.zip" is larger than 100 MB.',
      '"nothing.zip" is empty.',
      '"photos" is a folder. Make a ZIP of it and drop that.',
      'Could not read "gone.zip".',
    ]);
    expect(files.attachedFiles.single.fileName, 'good.zip');
  });

  test('the eleventh file is refused with a reason', () async {
    await files.handleDroppedFiles(<String>[
      for (int i = 0; i < 11; i++) write('f$i.bin'),
    ]);
    expect(files.attachedFiles, hasLength(kAgentsAttachmentMaxFiles));
    expect(errors, <String>['At most 10 files per message.']);
  });
}

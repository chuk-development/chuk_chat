import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/files/agents_attachment_store.dart';
import 'package:chuk_chat/features/agents/files/agents_attachments.dart';

/// A file attached in an Agents thread is kept sealed on this device until
/// it is uploaded (docs/OFFLINE_SEND.md, "Agents").
void main() {
  late Directory root;
  final List<Uint8List> sealed = <Uint8List>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AgentsAttachmentStore.resetForTest();
    root = await Directory.systemTemp.createTemp('agents_att_store');
    AgentsAttachmentStore.rootOverride = () async => root.path;
    AgentsAttachmentStore.userOverride = () => 'u1';
    sealed.clear();
    // A stand-in cipher: reversible, and never the plaintext on disk.
    AgentsAttachmentStore.sealOverride = (Uint8List b) async {
      sealed.add(b);
      return 'sealed:${b.map((int x) => x ^ 0x5a).join(',')}';
    };
    AgentsAttachmentStore.openOverride = (String s) async => Uint8List.fromList(
      s
          .substring('sealed:'.length)
          .split(',')
          .where((String x) => x.isNotEmpty)
          .map((String x) => int.parse(x) ^ 0x5a)
          .toList(),
    );
  });

  tearDown(() async {
    AgentsAttachmentStore.resetForTest();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('put seals, read opens, meta survives a cold cache', () async {
    final Uint8List data = Uint8List.fromList('hello agent'.codeUnits);
    final String ref = await AgentsAttachmentStore.put(data, name: 'a.txt');
    expect(AgentsAttachmentStore.isRef(ref), isTrue);
    expect(ref, startsWith('agents-att://u1/'));
    // Nothing plaintext on disk.
    for (final FileSystemEntity f in root.listSync(recursive: true)) {
      if (f is File) {
        expect(f.readAsStringSync(), isNot(contains('hello agent')));
      }
    }
    final AgentsStoredAttachment? back = await AgentsAttachmentStore.read(ref);
    expect(back?.bytes, data);
    expect(back?.meta.name, 'a.txt');
    expect(back?.meta.mime, 'text/plain');
    expect(back?.meta.size, data.length);
  });

  test('delete and wipeUser remove the files', () async {
    final String a = await AgentsAttachmentStore.put(
      Uint8List.fromList(<int>[1]),
      name: 'a.bin',
    );
    final String b = await AgentsAttachmentStore.put(
      Uint8List.fromList(<int>[2]),
      name: 'b.bin',
    );
    await AgentsAttachmentStore.delete(a);
    expect(await AgentsAttachmentStore.read(a), isNull);
    expect(await AgentsAttachmentStore.read(b), isNotNull);
    await AgentsAttachmentStore.rememberBlob('blob1', b);
    expect(AgentsAttachmentStore.localPathOfBlob('blob1'), b);
    await AgentsAttachmentStore.wipeUser('u1');
    expect(await AgentsAttachmentStore.read(b), isNull);
    expect(AgentsAttachmentStore.localPathOfBlob('blob1'), isNull);
  });

  test('no user: nothing is kept', () async {
    AgentsAttachmentStore.userOverride = () => null;
    await expectLater(
      AgentsAttachmentStore.put(Uint8List(1), name: 'x'),
      throwsStateError,
    );
  });

  test('a ref with a path in it is not a ref', () {
    expect(AgentsAttachmentStore.isRef('agents-att://u1/../x'), isFalse);
    expect(AgentsAttachmentStore.isRef('offline://img/u1/x'), isFalse);
  });

  test('mime from name and from picture bytes', () {
    expect(agentsMimeForName('x.PDF'), 'application/pdf');
    expect(agentsMimeForName('noext'), 'application/octet-stream');
    expect(
      agentsSniffImageMime(Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0])),
      'image/jpeg',
    );
    expect(agentsSniffImageMime(Uint8List.fromList(<int>[1, 2, 3])), isNull);
  });

  test('a sealed copy that falls out of the blob index is deleted '
      '(review of b8e3343c, finding 6)', () async {
    AgentsAttachmentStore.outboxPaths = () async =>
        (paths: <String>{}, complete: true);
    final String gone = await AgentsAttachmentStore.put(
      Uint8List.fromList('old'.codeUnits),
      name: 'old.txt',
    );
    final String queued = await AgentsAttachmentStore.put(
      Uint8List.fromList('queued'.codeUnits),
      name: 'queued.txt',
    );
    await AgentsAttachmentStore.rememberBlob('blob-gone', gone);
    await AgentsAttachmentStore.rememberBlob('blob-queued', queued);
    // A queued prompt still names one of them.
    AgentsAttachmentStore.outboxPaths = () async =>
        (paths: <String>{queued}, complete: true);
    for (int i = 0; i < 300; i++) {
      await AgentsAttachmentStore.rememberBlob('b$i', 'offline://img/u1/$i');
    }
    expect(AgentsAttachmentStore.localPathOfBlob('blob-gone'), isNull);
    expect(await AgentsAttachmentStore.read(gone), isNull);
    expect(await AgentsAttachmentStore.read(queued), isNotNull);
    expect(await AgentsAttachmentStore.indexedRefs(), isEmpty);
    final listed = await AgentsAttachmentStore.listRefs('u1');
    expect(listed.map((f) => f.path), <String>[queued]);
  });

  test(
    'an unreadable outbox row keeps evicted copies for the sweeper',
    () async {
      final String ref = await AgentsAttachmentStore.put(
        Uint8List.fromList('x'.codeUnits),
        name: 'x.txt',
      );
      AgentsAttachmentStore.outboxPaths = () async =>
          (paths: <String>{}, complete: false);
      await AgentsAttachmentStore.rememberBlob('first', ref);
      for (int i = 0; i < 300; i++) {
        await AgentsAttachmentStore.rememberBlob('b$i', 'offline://img/u1/$i');
      }
      expect(await AgentsAttachmentStore.read(ref), isNotNull);
    },
  );

  group('large files', () {
    /// [size] bytes as a file on disk gives them: blocks, never the whole.
    Stream<List<int>> blocks(int size) async* {
      const int step = 64 * 1024 - 7; // never on a piece border
      for (int at = 0; at < size; at += step) {
        final int n = size - at < step ? size - at : step;
        yield Uint8List(n)..fillRange(0, n, (at ~/ step) & 0xff);
      }
    }

    void cheapSeal() {
      AgentsAttachmentStore.sealOverride = (Uint8List b) async {
        expect(b.length, lessThanOrEqualTo(kAgentsSealedPieceBytes));
        return base64Encode(b);
      };
      AgentsAttachmentStore.openOverride = (String s) async => base64Decode(s);
    }

    test('100 MiB is sealed and sent in pieces, never held whole', () async {
      cheapSeal();
      const int size = kAgentsAttachmentMaxBytes;
      // What the source gave and what is on disk: never far apart.
      int given = 0;
      int sealed = 0;
      int ahead = 0;
      final seal = AgentsAttachmentStore.sealOverride;
      AgentsAttachmentStore.sealOverride = (Uint8List b) async {
        sealed += b.length;
        if (given - sealed > ahead) ahead = given - sealed;
        return seal!(b);
      };
      final String ref = await AgentsAttachmentStore.putStream(
        blocks(size).map((List<int> b) {
          given += b.length;
          return b;
        }),
        name: 'export.zip',
      );
      expect(given, size);
      expect(ahead, lessThan(kAgentsSealedPieceBytes));
      int opened = 0;
      final open = AgentsAttachmentStore.openOverride;
      AgentsAttachmentStore.openOverride = (String s) {
        opened++;
        return open!(s);
      };

      final AgentsOutgoingAttachment file =
          (await AgentsAttachmentPaths.readAll(<String>[ref])).single;
      expect(file.size, size);

      // A host that checks what arrives, chunk by chunk.
      final StreamController<Map<String, dynamic>> acks =
          StreamController<Map<String, dynamic>>.broadcast();
      final Map<int, int> lengths = <int, int>{};
      final List<double> progress = <double>[];
      await AgentsAttachmentUploader(
        acks: acks.stream,
        send: (Map<String, dynamic> f) async {
          final int index = f['index'] as int;
          lengths[index] = base64Decode(f['data'] as String).length;
          // At most the chunks in flight are read before they are sent.
          final int waiting = opened - lengths.length;
          expect(waiting, lessThanOrEqualTo(kAgentsChunksInFlight));
          final bool complete = lengths.length == f['count'];
          acks.add(<String, dynamic>{
            'ok': true,
            'upload_id': f['upload_id'],
            'index': index,
            'received': lengths.length,
            'count': f['count'],
            'complete': complete,
          });
        },
      ).upload(
        file,
        sessionKey: 's',
        onProgress: (AgentsUploadProgress p) => progress.add(p.fraction),
      );
      await acks.close();
      expect(lengths, hasLength(400));
      expect(lengths.values.reduce((int a, int b) => a + b), size);
      expect(progress.last, 1);
      expect(progress.length, greaterThan(400));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('the pieces give the same bytes and the same sha256', () async {
      cheapSeal();
      const int size = 2 * kAgentsSealedPieceBytes + 11;
      final BytesBuilder whole = BytesBuilder();
      await blocks(size).forEach(whole.add);
      final Uint8List data = whole.takeBytes();
      final String ref = await AgentsAttachmentStore.putStream(
        blocks(size),
        name: 'a.bin',
      );
      final AgentsStoredAttachment? back = await AgentsAttachmentStore.read(
        ref,
      );
      expect(back?.bytes, data);
      expect(back?.meta.sha256, agentsSha256Hex(data));
      expect(await AgentsAttachmentStore.readPiece(ref, 2), hasLength(11));
      expect(await AgentsAttachmentStore.readPiece(ref, 3), isNull);
    });

    test('a source that breaks leaves nothing behind', () async {
      cheapSeal();
      await expectLater(
        AgentsAttachmentStore.putStream(() async* {
          yield Uint8List(kAgentsSealedPieceBytes + 5);
          throw const FileSystemException('gone');
        }(), name: 'a.bin'),
        throwsA(isA<FileSystemException>()),
      );
      expect(root.listSync(recursive: true).whereType<File>(), isEmpty);
    });

    test('a file sealed by an older app still opens and uploads', () async {
      cheapSeal();
      final Uint8List data = Uint8List.fromList('old'.codeUnits);
      final Directory dir = Directory('${root.path}/u1')..createSync();
      File('${dir.path}/abc.enc').writeAsStringSync(base64Encode(data));
      File('${dir.path}/abc.meta').writeAsStringSync(
        base64Encode(
          utf8.encode('{"name":"o.txt","mime":"text/plain","size":3}'),
        ),
      );
      expect(
        (await AgentsAttachmentStore.read('agents-att://u1/abc'))?.bytes,
        data,
      );
      final AgentsOutgoingAttachment out = (await AgentsAttachmentPaths.readAll(
        <String>['agents-att://u1/abc'],
      )).single;
      expect(await out.chunk(0), data);
      expect(out.sha256Hex, agentsSha256Hex(data));
    });

    test('a lost local copy fails before the upload', () async {
      cheapSeal();
      final String ref = await AgentsAttachmentStore.put(
        Uint8List(10),
        name: 'a.bin',
      );
      File('${root.path}/u1/${ref.split('/').last}.enc').deleteSync();
      await expectLater(
        AgentsAttachmentPaths.readAll(<String>[ref]),
        throwsA(
          isA<AgentsAttachmentException>().having(
            (e) => e.failure,
            'f',
            AgentsAttachmentFailure.missing,
          ),
        ),
      );
    });

    test('sent copies over the budget go, the newest stays', () async {
      cheapSeal();
      AgentsAttachmentStore.maxKeptBytes = 1500;
      AgentsAttachmentStore.outboxPaths = () async =>
          (paths: <String>{}, complete: true);
      final List<String> refs = <String>[];
      for (int i = 0; i < 3; i++) {
        refs.add(
          await AgentsAttachmentStore.put(Uint8List(1000), name: '$i.bin'),
        );
        await AgentsAttachmentStore.rememberBlob('b$i', refs.last);
      }
      expect(await AgentsAttachmentStore.read(refs[0]), isNull);
      expect(await AgentsAttachmentStore.read(refs[1]), isNull);
      expect(await AgentsAttachmentStore.read(refs[2]), isNotNull);
    });
  });
}

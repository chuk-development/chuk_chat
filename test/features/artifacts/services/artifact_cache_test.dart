import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_cache.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_rollback_lookup.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_row_lock.dart';

void main() {
  final date = DateTime.utc(2026, 12, 1);
  final doc = ArtifactDocument(
    id: 'notes',
    chatId: 'c',
    userId: 'u',
    title: 'Notes',
    type: ArtifactType.typst,
    content: 'v2',
    version: 2,
    createdAt: date,
    updatedAt: date,
    updatedAtStamp: 'v2-stamp',
    attachmentPath: 'v2.pdf',
  );

  test(
    'rollback to a version without a PDF clears the cached path and stamp',
    () {
      final cache = ArtifactCache()..storeChat('c', [doc]);
      cache.put(
        doc.withStoredVersion(
          content: 'v1',
          version: 1,
          updatedAt: date,
          attachmentPath: null,
          updatedAtStamp: null,
        ),
      );
      final restored = cache.chat('c')?.single;
      expect(restored?.version, 1);
      expect(restored?.attachmentPath, isNull);
      expect(restored?.updatedAtStamp, isNull);
      expect(restored?.type, ArtifactType.typst);
      expect(doc.attachmentPath, 'v2.pdf');
    },
  );

  test('rekey moves the document, index and history together', () {
    final cache = ArtifactCache()
      ..installIndex({})
      ..put(doc);
    expect(cache.chat('c'), isNull);
    cache.versionsByRowId['notes'] = [];
    cache.rekey('notes', 'new-id');
    expect(cache.find('notes')?.rowId, 'new-id');
    expect(cache.findByRowId('notes')?.rowId, 'new-id');
    expect(cache.indexByRowId?.keys, ['new-id']);
    expect(cache.versionsByRowId.keys, ['new-id']);
    expect(cache.isSameRow(doc, 'new-id'), isTrue);
    cache.clear();
    expect(cache.find('notes'), isNull);
    expect(cache.versionsByRowId, isEmpty);
    expect(cache.resealSeen, isEmpty);
    expect(cache.isSameRow(doc, 'new-id'), isFalse);
  });

  test(
    'a complete list supersedes loose rows and isolates caller mutations',
    () {
      final cache = ArtifactCache()..put(doc);
      final input = [doc.copyWith(id: 'another', rowId: 'another')];
      cache.storeChat('c', input);
      input.clear();
      cache.chat('c')?.clear();
      expect(cache.find('notes'), isNull);
      expect(cache.chat('c')?.single.id, 'another');
      expect(cache.forget('another'), {'c'});
      expect(cache.chat('c'), isEmpty);
    },
  );

  test('rollback groups versions by row and skips malformed timestamps', () {
    final grouped = ArtifactRollbackLookup.groupByRow([
      {'artifact_id': ' a ', 'version': 3},
      {'artifact_id': 'a', 'version': 4},
      {'artifact_id': ''},
      {'artifact_id': null},
    ]);
    expect(grouped.keys, ['a']);
    expect(grouped['a']?.map((row) => row['version']), [3, 4]);
    expect(
      ArtifactRollbackLookup.computeOrphanBrackets(
        discardedStamps: [
          {'chat_id': 'a', 'created_at': 7},
        ],
        nextStampedEvents: [],
      ),
      isEmpty,
    );
  });

  test(
    'nested reads are reentrant while reseal workers wait for release',
    () async {
      final lock = ArtifactRowLock();
      final order = <String>[];
      late Future<void> worker;
      await lock.run(() async {
        lock.runOutside(() {
          worker = lock.run(() async => order.add('worker'));
        });
        await lock.run(() async => order.add('nested'));
        order.add('released');
      });
      await worker;
      expect(order, ['nested', 'released', 'worker']);
    },
  );
}

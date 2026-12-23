import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

class _MemoryStore implements OfficeIndexStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Reversible stand-in for the chat key: base64 with a marker.
class _FakeCipher implements OfficeIndexCipher {
  _FakeCipher({this.ready = true});

  @override
  bool ready;

  @override
  Future<String> seal(String plaintext) async =>
      'sealed:${base64.encode(utf8.encode(plaintext))}';

  @override
  Future<String> open(String sealed) async {
    if (!sealed.startsWith('sealed:')) throw StateError('wrong key');
    return utf8.decode(base64.decode(sealed.substring(7)));
  }
}

OfficeDocumentRef _doc(String id, {String? title, DateTime? at}) =>
    OfficeDocumentRef(
      docId: id,
      app: OfficeApp.docs,
      keys: OfficeDocKeys(docKey: 'dk-$id', verifyKey: 'vk-$id'),
      title: title,
      openedAt: at,
    );

void main() {
  test('keeps documents sealed: no key in the stored text', () async {
    final _MemoryStore store = _MemoryStore();
    final OfficeDocumentIndex index = OfficeDocumentIndex(
      userId: 'u1',
      store: store,
      cipher: _FakeCipher(),
      persist: true,
    );
    await index.remember(_doc('a', title: 'Brief'));
    final String stored =
        store.values[OfficeDocumentIndex.storageKeyFor('u1')] ?? '';
    expect(stored, startsWith('sealed:'));
    expect(stored, isNot(contains('dk-a')));

    final OfficeDocumentIndex again = OfficeDocumentIndex(
      userId: 'u1',
      store: store,
      cipher: _FakeCipher(),
      persist: true,
    );
    await again.load();
    final OfficeDocumentRef? back = again.lookup('a');
    expect(back?.title, 'Brief');
    expect(back?.keys.docKey, 'dk-a');
  });

  test('rename, order and forget', () async {
    final _MemoryStore store = _MemoryStore();
    final OfficeDocumentIndex index = OfficeDocumentIndex(
      userId: 'u1',
      store: store,
      cipher: _FakeCipher(),
      persist: true,
    );
    await index.remember(_doc('old', at: DateTime.utc(2026, 1, 1)));
    await index.remember(_doc('new', at: DateTime.utc(2026, 6, 1)));
    expect(index.documents.map((OfficeDocumentRef d) => d.docId), <String>[
      'new',
      'old',
    ]);
    await index.rename('old', 'Umbenannt');
    expect(index.lookup('old')?.title, 'Umbenannt');
    await index.forget('old');
    await index.forget('new');
    expect(index.documents, isEmpty);
    expect(store.values, isEmpty, reason: 'an empty list deletes the row');
  });

  test('without a chat key or a user nothing is written', () async {
    final _MemoryStore store = _MemoryStore();
    final OfficeDocumentIndex locked = OfficeDocumentIndex(
      userId: 'u1',
      store: store,
      cipher: _FakeCipher(ready: false),
      persist: true,
    );
    await locked.remember(_doc('a'));
    expect(locked.lookup('a'), isNotNull, reason: 'kept in memory');
    expect(store.values, isEmpty);

    final OfficeDocumentIndex anonymous = OfficeDocumentIndex(
      userId: null,
      store: store,
      cipher: _FakeCipher(),
      persist: true,
    );
    await anonymous.remember(_doc('b'));
    expect(store.values, isEmpty);
  });

  test('a blob that does not open is ignored, not deleted', () async {
    final _MemoryStore store = _MemoryStore()
      ..values[OfficeDocumentIndex.storageKeyFor('u1')] = 'other-key-blob';
    final OfficeDocumentIndex index = OfficeDocumentIndex(
      userId: 'u1',
      store: store,
      cipher: _FakeCipher(),
      persist: true,
    );
    await index.load();
    expect(index.documents, isEmpty);
    expect(store.values, isNotEmpty);
  });

  test('ref JSON round trip, toString redacts', () {
    final OfficeDocumentRef ref = _doc('a', title: 'T', at: DateTime.utc(2026));
    final OfficeDocumentRef? back = OfficeDocumentRef.fromJson(
      jsonDecode(jsonEncode(ref.toJson())),
    );
    expect(back?.docId, 'a');
    expect(back?.openedAt, DateTime.utc(2026));
    expect('$ref', isNot(contains('dk-a')));
    expect(OfficeDocumentRef.fromJson(<String, Object?>{'docId': 'x'}), isNull);
  });
}

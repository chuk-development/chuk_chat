// SEC-03: a link or openDocument never takes the owner's keys away.
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

const OfficeDocKeys owner = OfficeDocKeys(
  docKey: 'dk',
  verifyKey: 'vk',
  signKey: 'sk',
);
const OfficeDocKeys viewSame = OfficeDocKeys(docKey: 'dk', verifyKey: 'vk');
const OfficeDocKeys viewOther = OfficeDocKeys(docKey: 'evil', verifyKey: 'ev');
const OfficeDocKeys rotated = OfficeDocKeys(
  docKey: 'dk2',
  verifyKey: 'vk2',
  signKey: 'sk2',
);

OfficeDocumentRef ref(OfficeDocKeys keys, {String? title}) => OfficeDocumentRef(
  docId: 'd1',
  app: OfficeApp.docs,
  keys: keys,
  title: title,
);

void main() {
  group('mergeOfficeKeys', () {
    test('first keys are taken', () {
      expect(mergeOfficeKeys(null, viewSame).keys, viewSame);
    });

    test('a weaker set of the same keys keeps the sign key', () {
      expect(mergeOfficeKeys(owner, viewSame).keys, owner);
    });

    test('the same keys gain a sign key', () {
      expect(mergeOfficeKeys(viewSame, owner).keys, owner);
    });

    test('other, weaker keys are dropped', () {
      final merged = mergeOfficeKeys(owner, viewOther);
      expect(merged.keys, owner);
      expect(merged.previous, isNull);
    });

    test('a rotation is taken and the old set kept', () {
      final merged = mergeOfficeKeys(owner, rotated);
      expect(merged.keys, rotated);
      expect(merged.previous, owner);
    });
  });

  group('index', () {
    test('openDocument with a view link keeps the owner keys', () async {
      final OfficeDocumentIndex index = OfficeDocumentIndex(userId: null);
      await index.remember(ref(owner, title: 'Vertrag'));
      final OfficeDocumentRef opened = await index.remember(ref(viewOther));
      expect(opened.keys, owner);
      expect(index.lookup('d1')!.keys, owner);
      expect(index.lookup('d1')!.title, 'Vertrag');
    });

    test('documentKeys from the page never weaken the stored set', () async {
      final OfficeDocumentIndex index = OfficeDocumentIndex(userId: null);
      await index.rememberKeys(ref(owner));
      await index.rememberKeys(ref(viewSame));
      expect(index.lookup('d1')!.keys, owner);
      await index.rememberKeys(ref(rotated));
      expect(index.lookup('d1')!.keys, rotated);
      expect(index.lookup('d1')!.previousKeys, owner);
    });

    test('the previous keys survive the sealed round trip', () {
      final OfficeDocumentRef r = OfficeDocumentRef(
        docId: 'd1',
        app: OfficeApp.docs,
        keys: rotated,
        previousKeys: owner,
      );
      final OfficeDocumentRef back = OfficeDocumentRef.fromJson(r.toJson())!;
      expect(back.previousKeys, owner);
      // The page only ever gets the current set.
      expect(r.toOpenCommand().data['keys'], rotated.toJson());
    });
  });
}

// test/features/chat/composer/follow_up_parking_service_test.dart
//
// Follow-ups typed while a reply streams survive a kill: they are parked per
// chat and user, sealed at rest, and removed on sign-out.

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/composer/composer_draft_store.dart';
import 'package:chuk_chat/features/chat/composer/follow_up_parking_service.dart';
import 'package:chuk_chat/features/chat/offline/offline_outbox_cipher.dart';

void main() {
  final disk = <String, String>{};

  setUp(() {
    disk.clear();
    OutboxCipher.useFake(userId: 'u1');
    FollowUpParkingService.debugCache.read = (k) async => disk[k];
    FollowUpParkingService.debugCache.write = (k, v) async => disk[k] = v;
    FollowUpParkingService.debugCache.delete = (k) async => disk.remove(k);
    FollowUpParkingService.debugCache.keys = (prefix) async =>
        disk.keys.where((k) => k.startsWith(prefix)).toList();
  });

  tearDown(() {
    OutboxCipher.reset();
    FollowUpParkingService.resetSeams();
  });

  test('save + load round trip, sealed at rest', () async {
    await FollowUpParkingService.save('c1', ['one', 'two']);
    expect(disk.values.single, isNot(contains('one')));
    expect(await FollowUpParkingService.load('c1'), ['one', 'two']);
    expect(await FollowUpParkingService.load('c2'), isEmpty);
  });

  test(
    'drafts and parked lists keep their own cache and wire format',
    () async {
      final drafts = <String, String>{};
      addTearDown(ComposerDraftStore.resetSeams);
      ComposerDraftStore.debugCache.read = (key) async => drafts[key];
      ComposerDraftStore.debugCache.write = (key, value) async =>
          drafts[key] = value;
      OutboxCipher.useFake(userId: 'u1', withKey: false);
      await ComposerDraftStore.save('c1', '[1]');
      await FollowUpParkingService.save('c1', ['one']);
      expect(drafts, {'composer.draft.u1.c1': '{"plain":"[1]"}'});
      expect(disk, {'outbox.followups.u1.c1': '{"plain":["one"]}'});
      OutboxCipher.useFake(userId: 'u1');
      expect(await ComposerDraftStore.load('c1'), '[1]');
      expect(await FollowUpParkingService.load('c1'), ['one']);
      await ComposerDraftStore.save('c1', '[1]');
      expect(drafts.values.single, isNot(contains('[1]')));
      expect(await ComposerDraftStore.load('c1'), '[1]');
      ComposerDraftStore.resetSeams();
      expect(await FollowUpParkingService.load('c1'), ['one']);
    },
  );

  test('an empty list deletes the entry', () async {
    await FollowUpParkingService.save('c1', ['one']);
    await FollowUpParkingService.save('c1', []);
    expect(disk, isEmpty);
  });

  test('wipeUser removes only that user', () async {
    await FollowUpParkingService.save('c1', ['mine']);
    OutboxCipher.useFake(userId: 'u2');
    await FollowUpParkingService.save('c1', ['theirs']);
    await FollowUpParkingService.wipeUser('u1');
    expect(disk, hasLength(1));
    expect(await FollowUpParkingService.load('c1'), ['theirs']);
  });
}

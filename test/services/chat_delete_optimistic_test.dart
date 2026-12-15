// Deleting a chat (CHAT-247): the chat leaves the list before the first
// network call; a failed row delete puts it back and throws; the images go
// afterwards in one batched Storage call, and paths whose removal fails stay
// queued, on disk, per user, until a later drain removes them.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/storage/chat_dirty_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_crud.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/media/services/image_delete_queue.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';

import '../support/kv_cache_test_env.dart';

class _Backend extends ChatDeleteBackend {
  _Backend({this.paths = const <String>[], this.failRow = false});
  final List<String> paths;
  bool failRow;
  final Completer<void> rowGate = Completer<void>();
  int rowCalls = 0;

  @override
  Future<List<String>> imagePaths(String userId, String chatId) async => paths;

  @override
  Future<void> deleteRow(String userId, String chatId) async {
    rowCalls++;
    await rowGate.future;
    if (failRow) throw const SocketException('offline');
  }
}

StoredChat _chat(String id) => StoredChat.forSidebar(
  id: id,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026, 1, 2),
  isStarred: false,
  title: 'Chat $id',
);

void main() {
  late Directory dir;
  late Map<String, String> kv;
  late List<List<String>> removed;
  late bool removeFails;

  // One database for the file: a delete leaves unawaited cache writes (the
  // title list, the local row) that must not meet a closed database.
  setUpAll(() async => dir = await useTempKvCache());
  tearDownAll(() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await disposeTempKvCache(dir);
  });

  setUp(() async {
    ChatDirtyStore.reset();
    ImageDeleteQueue.reset();
    ChatStorageState.chatsById.clear();
    ChatStorageState.recentlyDeletedChats.clear();
    kv = <String, String>{};
    removed = <List<String>>[];
    removeFails = false;
    ChatDirtyStore.readKv = (k) async => kv[k];
    ChatDirtyStore.writeKv = (k, v) async => kv[k] = v;
    ImageDeleteQueue.readKv = (k) async => kv[k];
    ImageDeleteQueue.writeKv = (k, v) async => kv[k] = v;
    ImageDeleteQueue.remove = (paths) async {
      if (removeFails) throw const SocketException('offline');
      removed.add(List<String>.of(paths));
    };
    ChatStorageState.chatsById['a'] = _chat('a');
    ChatStorageState.chatsById['b'] = _chat('b');
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    ChatDirtyStore.readKv = LocalChatCacheService.kvGet;
    ChatDirtyStore.writeKv = LocalChatCacheService.kvSet;
    ChatStorageCrud.deleteBackend = const SupabaseChatDeleteBackend();
    ImageDeleteQueue.reset();
    ChatStorageState.chatsById.clear();
    ChatStorageState.recentlyDeletedChats.clear();
  });

  test('the chat leaves the list before any network call returns', () async {
    final _Backend backend = _Backend(paths: <String>['u/1.enc', 'u/2.enc']);
    ChatStorageCrud.deleteBackend = backend;
    final List<String?> events = <String?>[];
    final StreamSubscription<String?> sub = ChatStorageState.changes.listen(
      events.add,
    );

    final Future<void> done = ChatStorageCrud.deleteChatFor('u', 'a');
    // Synchronously: gone from the list, tombstoned.
    expect(ChatStorageService.savedChats.map((c) => c.id), <String>['b']);
    expect(ChatStorageState.wasRecentlyDeleted('a'), isTrue);
    await Future<void>.delayed(Duration.zero);
    // The event is not debounced.
    expect(events, <String?>['a']);

    backend.rowGate.complete();
    await done;
    await Future<void>.delayed(Duration.zero);
    expect(removed, <List<String>>[
      <String>['u/1.enc', 'u/2.enc'],
    ]);
    expect(ImageDeleteQueue.pending, isEmpty);
    await sub.cancel();
  });

  test('a failed row delete puts the chat back and throws', () async {
    final _Backend backend = _Backend(
      paths: <String>['u/1.enc'],
      failRow: true,
    );
    ChatStorageCrud.deleteBackend = backend;
    final Future<void> done = ChatStorageCrud.deleteChatFor('u', 'a');
    expect(ChatStorageService.getChatById('a'), isNull);
    backend.rowGate.complete();
    await expectLater(done, throwsA(isA<SocketException>()));
    expect(ChatStorageService.getChatById('a')?.title, 'Chat a');
    expect(ChatStorageState.wasRecentlyDeleted('a'), isFalse);
    expect(ChatStorageService.savedChats.length, 2);
    // Nothing of a chat that still exists is deleted.
    expect(removed, isEmpty);
    expect(ImageDeleteQueue.pending, isEmpty);
  });

  test('failed image removal stays queued on disk and drains later', () async {
    removeFails = true;
    final _Backend backend = _Backend(paths: <String>['u/1.enc', 'u/2.enc']);
    backend.rowGate.complete();
    ChatStorageCrud.deleteBackend = backend;
    await ChatStorageCrud.deleteChatFor('u', 'a');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(ImageDeleteQueue.pending, <String>{'u/1.enc', 'u/2.enc'});
    expect(kv['image_delete_queue_v1_u'], contains('u/1.enc'));

    // An app restart: memory is gone, the disk copy is not.
    ImageDeleteQueue.reset();
    removeFails = false;
    await ImageDeleteQueue.drain('u');
    expect(removed.single.toSet(), <String>{'u/1.enc', 'u/2.enc'});
    expect(ImageDeleteQueue.pending, isEmpty);
    expect(kv['image_delete_queue_v1_u'], '[]');
  });

  test('the queue is per user', () async {
    removeFails = true;
    await ImageDeleteQueue.enqueue('u1', <String>['u1/x.enc']);
    await Future<void>.delayed(Duration.zero);
    removeFails = false;
    // Another account signs in: its drain must not touch u1's paths.
    await ImageDeleteQueue.drain('u2');
    expect(removed, isEmpty);
    await ImageDeleteQueue.drain('u1');
    expect(removed.single, <String>['u1/x.enc']);
  });

  test('a failed batch is tried again after the first retry delay', () async {
    final List<Duration> delays = ImageDeleteQueue.retryDelays;
    ImageDeleteQueue.retryDelays = const <Duration>[Duration(milliseconds: 20)];
    addTearDown(() => ImageDeleteQueue.retryDelays = delays);
    removeFails = true;
    await ImageDeleteQueue.enqueue('u', <String>['u/r.enc']);
    await Future<void>.delayed(Duration.zero);
    expect(ImageDeleteQueue.pending, <String>{'u/r.enc'});
    removeFails = false;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(removed.single, <String>['u/r.enc']);
    expect(ImageDeleteQueue.pending, isEmpty);
  });
}

// ChatStorageState.savedChats keeps its sorted list until the chats change
// (CHAT-247). Every kind of write must drop it: a put, a remove, a clear, an
// Agents claim, the Agents flag.
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

StoredChat _chat(String id, int minute) => StoredChat.forSidebar(
  id: id,
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1, 0, minute),
  isStarred: false,
  title: id,
);

List<String> _ids() => ChatStorageState.savedChats.map((c) => c.id).toList();

void main() {
  setUp(() {
    ChatOrigin.reset();
    ChatStorageState.chatsById.clear();
  });
  tearDown(() {
    ChatOrigin.reset();
    ChatStorageState.chatsById.clear();
  });

  test('same list object while nothing changes', () {
    ChatStorageState.chatsById['a'] = _chat('a', 1);
    ChatStorageState.chatsById['b'] = _chat('b', 2);
    final List<StoredChat> first = ChatStorageState.savedChats;
    expect(identical(first, ChatStorageState.savedChats), isTrue);
    expect(_ids(), <String>['b', 'a']);
    expect(() => first.add(_chat('x', 0)), throwsUnsupportedError);
  });

  test('a put, a remove and a clear each drop the cached order', () {
    ChatStorageState.chatsById['a'] = _chat('a', 1);
    ChatStorageState.chatsById['b'] = _chat('b', 2);
    expect(_ids(), <String>['b', 'a']);

    ChatStorageState.chatsById['a'] = _chat('a', 3);
    expect(_ids(), <String>['a', 'b']);

    ChatStorageState.chatsById.remove('a');
    expect(_ids(), <String>['b']);

    ChatStorageState.chatsById.putIfAbsent('c', () => _chat('c', 9));
    expect(_ids(), <String>['c', 'b']);

    ChatStorageState.chatsById.removeWhere((id, _) => id == 'c');
    expect(_ids(), <String>['b']);

    ChatStorageState.chatsById.clear();
    expect(_ids(), isEmpty);
  });

  test('a remove of a missing id keeps the cache', () {
    ChatStorageState.chatsById['a'] = _chat('a', 1);
    final List<StoredChat> first = ChatStorageState.savedChats;
    ChatStorageState.chatsById.remove('nope');
    expect(identical(first, ChatStorageState.savedChats), isTrue);
  });

  test('Agents threads follow the flag and the claims', () {
    ChatStorageState.chatsById['a1b2c3d4-0000-4000-8000-000000000001'] = _chat(
      'a1b2c3d4-0000-4000-8000-000000000001',
      1,
    );
    ChatStorageState.chatsById['amber-otter-2'] = _chat('amber-otter-2', 2);
    expect(_ids().length, 2);

    ChatOrigin.agentsEnabled = true;
    expect(_ids(), <String>['a1b2c3d4-0000-4000-8000-000000000001']);

    // A UUID-shaped key the Agents code claims leaves the list too.
    ChatOrigin.claimAgentsThread('a1b2c3d4-0000-4000-8000-000000000001');
    expect(_ids(), isEmpty);

    ChatOrigin.reset();
    expect(_ids().length, 2);
  });

  test('the map reads like a plain map', () {
    final ChatMapWithVersion map = ChatStorageState.chatsById;
    final int v0 = map.version;
    map['a'] = _chat('a', 1);
    expect(map.version, greaterThan(v0));
    expect(map.containsKey('a'), isTrue);
    expect(map.length, 1);
    expect(map.keys, <String>['a']);
    expect(map.values.single.id, 'a');
    expect(map.entries.single.key, 'a');
    final int v1 = map.version;
    map.clear();
    map.clear();
    expect(map.version, v1 + 1);
  });
}

// The change check of a chat save (CHAT-226): the mapping memo and the
// chained digest must see every real change and no false one.
//
// The old check hashed `jsonEncode({'messages': [...toJson], 'customName'})`
// of the whole chat on every save. The new one reuses unchanged messages and
// chains per-message hashes. Two saves must compare equal under the new
// digest exactly when they did under the old one.

import 'dart:convert';
import 'dart:math';

import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/storage/chat_dirty_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_save_digest.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_crud.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const String chatId = '0a1b2c3d-0000-4000-8000-0000000d1650';
const String otherChatId = '0a1b2c3d-0000-4000-8000-0000000d1651';

/// The digest before CHAT-226, kept here as the reference.
String oldDigest(List<ChatMessage> messages, String? customName) => sha256
    .convert(
      utf8.encode(
        jsonEncode({
          'messages': messages.map((m) => m.toJson()).toList(),
          'customName': ?customName,
        }),
      ),
    )
    .toString();

StoredChat storedChat({String? customName}) => StoredChat(
  id: chatId,
  messages: [
    ChatMessage(
      role: 'user',
      text: 'Wie ist das Wetter in Kiel?',
      sentAt: '2026-12-01T10:00:00.000001Z',
    ),
    ChatMessage(
      role: 'assistant',
      text: 'In Kiel sind es 14 Grad.',
      reasoning: 'The user asks for the weather.',
      modelId: 'deepseek/deepseek-v4.1-flash-1017',
      provider: 'fireworks',
      toolCalls: '[{"name":"weather","arguments":{"city":"Kiel"}}]',
      contentBlocks: '[{"type":"text","text":"x"}]',
      messageId: 'm-2',
      status: ChatMessageStatus.sent,
    ),
    ChatMessage(
      role: 'user',
      text: 'Und morgen?',
      sentAt: '2026-12-01T10:01:00.000001Z',
    ),
    ChatMessage(
      role: 'assistant',
      text: 'Morgen wird es sonnig.',
      modelId: 'deepseek/deepseek-v4.1-flash-1017',
      messageId: 'm-4',
    ),
  ],
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1, 10, 2),
  isStarred: false,
  customName: customName,
  title: customName ?? 'Wie ist das Wetter in Kiel?',
);

List<Map<String, String>> uiMaps(StoredChat chat) => chat.messages
    .map<Map<String, String>>(ChatUiHelpers.messageToRawMap)
    .toList();

List<Map<String, String>> copy(List<Map<String, String>> maps) =>
    maps.map((m) => Map<String, String>.from(m)).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> kv;

  setUp(() async {
    await ChatStorageService.reset();
    PromptContextLedger.clearForTesting();
    kv = <String, String>{};
    ChatDirtyStore.readKv = (key) async => kv[key];
    ChatDirtyStore.writeKv = (key, value) async => kv[key] = value;
    await ChatDirtyStore.load('user-1');
    ChatStorageState.chatsById[chatId] = storedChat();
  });

  tearDown(() async {
    ChatDirtyStore.readKv = LocalChatCacheService.kvGet;
    ChatDirtyStore.writeKv = LocalChatCacheService.kvSet;
    PromptContextLedger.clearForTesting();
    await ChatStorageService.reset();
  });

  group('save change check', () {
    test('the same maps, many times, are unchanged', () {
      final base = uiMaps(storedChat());
      for (var i = 0; i < 5; i++) {
        expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isTrue);
      }
    });

    test('a change to any field of any message is seen, and undone '
        'it is unchanged again', () {
      final base = uiMaps(storedChat());
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isTrue);
      for (var index = 0; index < base.length; index++) {
        final keys = <String>{
          ...base[index].keys,
          'images',
          'attachments',
          'usage',
          'variants',
          'activeVariant',
          'inputMode',
          'replyContext',
        };
        final isUser = base[index]['sender'] == 'user';
        // Fields the save does not store for this role (unchanged before
        // CHAT-226 too): a user message keeps no usage, an answer no sentAt.
        keys.removeAll(
          isUser ? const {'usage'} : const {'sentAt', 'startedAt'},
        );
        for (final key in keys) {
          final changed = copy(base);
          final old = changed[index][key];
          changed[index][key] = key == 'activeVariant'
              ? '1'
              : key == 'sender'
              ? (old == 'user' ? 'ai' : 'user')
              : '${old ?? ''}x';
          expect(
            ChatStorageCrud.isUnchangedSave(chatId, changed),
            isFalse,
            reason: 'message $index, field $key',
          );
          expect(
            ChatStorageCrud.isUnchangedSave(chatId, copy(base)),
            isTrue,
            reason: 'message $index, field $key undone',
          );
        }
      }
    });

    test('a map changed in place between two saves is seen', () {
      final maps = copy(uiMaps(storedChat()));
      expect(ChatStorageCrud.isUnchangedSave(chatId, maps), isTrue);
      maps.last['text'] = '${maps.last['text']} Und windig.';
      expect(ChatStorageCrud.isUnchangedSave(chatId, maps), isFalse);
    });

    test('appended, removed and reordered messages are seen', () {
      final base = uiMaps(storedChat());
      expect(
        ChatStorageCrud.isUnchangedSave(chatId, [
          ...copy(base),
          {'sender': 'user', 'text': 'Danke'},
        ]),
        isFalse,
      );
      expect(
        ChatStorageCrud.isUnchangedSave(chatId, copy(base)..removeLast()),
        isFalse,
      );
      final swapped = copy(base);
      final first = swapped.removeAt(0);
      swapped.insert(2, first);
      expect(ChatStorageCrud.isUnchangedSave(chatId, swapped), isFalse);
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isTrue);
    });

    test('a "Thinking..." placeholder is skipped as before', () {
      final base = uiMaps(storedChat());
      final withPlaceholder = [
        ...copy(base),
        {'sender': 'ai', 'text': 'Thinking...'},
      ];
      expect(ChatStorageCrud.isUnchangedSave(chatId, withPlaceholder), isTrue);
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isTrue);
    });

    test('a new prompt context in the ledger is a change', () {
      final base = uiMaps(storedChat());
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isTrue);
      PromptContextLedger.put(
        base.first['sentAt'],
        TurnPromptContext(notes: <String>['remember Kiel']),
      );
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isFalse);
    });

    test('two chats with the same maps keep their own memo', () {
      ChatStorageState.chatsById[otherChatId] = storedChat();
      final base = uiMaps(storedChat());
      final changed = copy(base)..last['text'] = 'Anders.';
      expect(ChatStorageCrud.isUnchangedSave(otherChatId, changed), isFalse);
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isTrue);
      expect(ChatStorageCrud.isUnchangedSave(otherChatId, copy(base)), isTrue);
    });

    test('a rename is a change', () {
      final base = uiMaps(storedChat());
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isTrue);
      // The known digest stays the one of the chat without a name.
      ChatStorageState.chatsById[chatId] = storedChat(customName: 'Wetter');
      ChatStorageState.chatsById[chatId] = ChatStorageState.chatsById[chatId]!
          .copyWith(updatedAt: storedChat().updatedAt);
      expect(ChatStorageCrud.isUnchangedSave(chatId, copy(base)), isFalse);
    });
  });

  group('chained digest', () {
    test('equal exactly when the old full-JSON digest is equal', () {
      final r = Random(226);
      ChatMessage randomMessage() => ChatMessage(
        role: r.nextBool() ? 'user' : 'assistant',
        text: ['a', 'b', 'ab', '', 'ä'][r.nextInt(5)],
        reasoning: r.nextBool() ? null : ['', 'r', 'ab'][r.nextInt(3)],
        modelId: r.nextBool() ? null : 'm${r.nextInt(2)}',
        activeVariant: r.nextBool() ? null : r.nextInt(2),
      );
      final chats = <(List<ChatMessage>, String?)>[
        for (var i = 0; i < 300; i++)
          (
            List.generate(r.nextInt(4), (_) => randomMessage()),
            [null, 'n', 'ab'][r.nextInt(3)],
          ),
      ];
      // Fresh objects with equal content must give equal digests too.
      List<ChatMessage> clone(List<ChatMessage> ms) =>
          ms.map((m) => ChatMessage.fromJson(m.toJson())).toList();
      for (var i = 0; i < chats.length; i++) {
        for (var j = 0; j < chats.length; j++) {
          final a = chats[i];
          final b = chats[j];
          final oldEqual = oldDigest(a.$1, a.$2) == oldDigest(b.$1, b.$2);
          final newEqual =
              ChatSaveDigest.digest(a.$1, a.$2) ==
              ChatSaveDigest.digest(clone(b.$1), b.$2);
          expect(newEqual, oldEqual, reason: 'chats $i and $j');
        }
      }
    });

    test('message boundaries and the name count', () {
      final ab = [ChatMessage(role: 'user', text: 'ab')];
      final aAndB = [
        ChatMessage(role: 'user', text: 'a'),
        ChatMessage(role: 'user', text: 'b'),
      ];
      expect(
        ChatSaveDigest.digest(ab, null),
        isNot(ChatSaveDigest.digest(aAndB, null)),
      );
      expect(
        ChatSaveDigest.digest(ab, null),
        isNot(ChatSaveDigest.digest(ab, '')),
      );
      expect(
        ChatSaveDigest.digest(ab, 'x'),
        isNot(ChatSaveDigest.digest(ab, 'y')),
      );
      expect(
        ChatSaveDigest.digest(const [], null),
        isNot(ChatSaveDigest.digest(const [], '')),
      );
    });

    test('the same message object in two chains keeps both right', () {
      final shared = ChatMessage(role: 'assistant', text: 'shared');
      final a = [ChatMessage(role: 'user', text: 'a'), shared];
      final b = [ChatMessage(role: 'user', text: 'b'), shared];
      for (var i = 0; i < 3; i++) {
        expect(ChatSaveDigest.digest(a, null), oldDigestKey(a));
        expect(ChatSaveDigest.digest(b, null), oldDigestKey(b));
      }
      expect(
        ChatSaveDigest.digest(a, null),
        isNot(ChatSaveDigest.digest(b, null)),
      );
    });
  });

  group('tool-call strip fast path', () {
    test('text without `<` or the Mistral marker is only trimmed', () {
      expect(
        stripToolCallBlocksForDisplay('  Hallo **Welt** [link](x)\n\n'),
        'Hallo **Welt** [link](x)',
      );
    });

    test('the Mistral marker without any `<` is still cut', () {
      expect(
        stripToolCallBlocksForDisplay(
          'Moment. [tool_calls] [{"name":"x","arguments":{}}]',
        ),
        'Moment.',
      );
    });
  });
}

/// The new digest of a fresh copy of [ms]: the reference for a chain whose
/// message objects are shared with another chain.
String oldDigestKey(List<ChatMessage> ms) => ChatSaveDigest.digest(
  ms.map((m) => ChatMessage.fromJson(m.toJson())).toList(),
  null,
);

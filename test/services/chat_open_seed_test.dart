// The save seed of an opened chat (CHAT-229): a chat opened from the cache
// gets its stored digest, mapping memo and digest links built on another
// isolate. The first save after the open must see exactly the changes it
// saw before, when it computed all of that itself.

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/storage/chat_dirty_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_payload_codec.dart';
import 'package:chuk_chat/features/chat/storage/chat_save_digest.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_crud.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_sync.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/core/database/payload_compression.dart';
import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:flutter_test/flutter_test.dart';

const String chatId = '0a1b2c3d-0000-4000-8000-0000000c2290';

List<ChatMessage> sampleMessages() => [
  ChatMessage(
    role: 'user',
    text: 'Wie ist das Wetter in Kiel?',
    sentAt: '2026-12-01T10:00:00.000001Z',
    modelContext: '{"notes":["Kiel"]}',
  ),
  ChatMessage(
    role: 'assistant',
    // A `<` takes the strip's full path; the stored text keeps it.
    text: 'In Kiel sind es 14 Grad. Use `List<int>` here.',
    reasoning: 'The user asks for the weather.',
    modelId: 'deepseek/deepseek-v4.1-flash-1017',
    provider: 'fireworks',
    toolCalls: '[{"name":"weather","arguments":{"city":"Kiel"}}]',
    contentBlocks: '[{"type":"text","text":"x"}]',
    messageId: 'm-2',
    status: ChatMessageStatus.sent,
    usage: '{"prompt":10,"completion":3}',
  ),
  ChatMessage(
    role: 'user',
    text: 'Und morgen?',
    sentAt: '2026-12-01T10:01:00.000001Z',
    status: ChatMessageStatus.pending,
    queueId: 'q-1',
  ),
  ChatMessage(
    role: 'assistant',
    // Stored with surrounding space, which the save's strip trims.
    text: '  Morgen wird es sonnig.  ',
    modelId: 'deepseek/deepseek-v4.1-flash-1017',
    messageId: 'm-4',
    // The chat screen's map has no reply context: this message maps to
    // other JSON for the save than for the stored digest.
    replyContext: 'Antwort auf: Wetter',
    variants: '[{"text":"a"},{"text":"b"}]',
    activeVariant: 1,
  ),
];

/// The cache row of a chat with [messages], as `loadStoredById` gives it.
Map<String, dynamic> cacheRow(List<ChatMessage> messages, {String? name}) => {
  'id': chatId,
  'created_at': '2026-12-01T00:00:00.000Z',
  'updated_at': '2026-12-01T10:02:00.000Z',
  'is_starred': false,
  'payload': compressPayloadFast(
    encodeChatPayload(
      messages.map((m) => m.toJson()).toList(),
      customName: name,
    ),
  ),
};

/// Opens [row] and waits for its seed.
Future<StoredChat> openSeeded(Map<String, dynamic> row) async {
  final chat = await ChatStorageCrud.openCachedRow(row);
  await ChatStorageCrud.pendingSeed(chatId);
  return chat;
}

/// The same chat in memory without a seed: the save path computes all.
StoredChat openUnseeded(Map<String, dynamic> row) {
  final payload = decodeStoredChat(row['payload'] as Object);
  final chat = StoredChat.fromRow(
    row,
    payload.messages,
    customName: payload.customName,
  );
  ChatStorageState.chatsById[chatId] = chat;
  return chat;
}

List<Map<String, String>> uiMaps(StoredChat chat) =>
    chat.messages.map(ChatUiHelpers.messageToRawMap).toList();

List<Map<String, String>> copy(List<Map<String, String>> maps) =>
    maps.map((m) => Map<String, String>.from(m)).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await ChatStorageService.reset();
    PromptContextLedger.clearForTesting();
    final kv = <String, String>{};
    ChatDirtyStore.readKv = (key) async => kv[key];
    ChatDirtyStore.writeKv = (key, value) async => kv[key] = value;
    await ChatDirtyStore.load('user-1');
  });

  tearDown(() async {
    ChatDirtyStore.readKv = LocalChatCacheService.kvGet;
    ChatDirtyStore.writeKv = LocalChatCacheService.kvSet;
    PromptContextLedger.clearForTesting();
    ChatOrigin.agentsEnabled = false;
    await ChatStorageService.reset();
  });

  /// [saves] run in order on a seeded and on an unseeded open of [row];
  /// every answer of the save check must be the same.
  Future<void> sameAnswers(
    Map<String, dynamic> row,
    List<List<Map<String, String>> Function(StoredChat chat)> saves, {
    void Function()? afterOpen,
  }) async {
    final seeded = <bool>[];
    final chat = await openSeeded(row);
    expect(
      ChatSaveDigest.seededDigest(chatId, chat, ChatOrigin.agentsEnabled),
      isNotNull,
    );
    afterOpen?.call();
    for (final save in saves) {
      seeded.add(ChatStorageCrud.isUnchangedSave(chatId, save(chat)));
    }

    await ChatStorageService.reset();
    final unseededChat = openUnseeded(row);
    afterOpen?.call();
    final unseeded = <bool>[
      for (final save in saves)
        ChatStorageCrud.isUnchangedSave(chatId, save(unseededChat)),
    ];
    expect(seeded, unseeded);
  }

  test('decodeStoredChat reads every stored form the same', () {
    final messages = sampleMessages();
    final json = encodeChatPayload(
      messages.map((m) => m.toJson()).toList(),
      customName: 'Wetter',
    );
    final forms = <Object>[
      json,
      compressPayloadFast(json),
      compressPayloadStrong(json),
      GZipEncoder().encodeBytes(utf8.encode(json)),
      utf8.encode(json),
    ];
    for (final form in forms) {
      final decoded = decodeStoredChat(form);
      expect(decoded.customName, 'Wetter');
      expect(
        decoded.messages.map((m) => jsonEncode(m.toJson())).toList(),
        messages.map((m) => jsonEncode(m.toJson())).toList(),
        reason: form.runtimeType.toString(),
      );
    }
  });

  test(
    'the opened chat\'s own maps are unchanged, as without a seed',
    () async {
      final row = cacheRow(
        sampleMessages().sublist(0, 3), // no trimmed text: unchanged
      );
      await sameAnswers(row, [(c) => copy(uiMaps(c)), (c) => copy(uiMaps(c))]);
      final chat = await openSeeded(row);
      expect(ChatStorageCrud.isUnchangedSave(chatId, uiMaps(chat)), isTrue);
    },
  );

  test('a stored text the strip trims and a field the screen drops', () async {
    await sameAnswers(cacheRow(sampleMessages()), [
      (c) => copy(uiMaps(c)),
      (c) => copy(uiMaps(c)),
    ]);
  });

  test('every field change is seen, and undone is unchanged again', () async {
    final row = cacheRow(sampleMessages().sublist(0, 3), name: 'Wetter');
    final probe = openUnseeded(row);
    final base = uiMaps(probe);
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
        'modelContext',
      };
      for (final key in keys) {
        List<Map<String, String>> changed(StoredChat c) {
          final maps = copy(uiMaps(c));
          final old = maps[index][key];
          maps[index][key] = key == 'activeVariant'
              ? '1'
              : key == 'sender'
              ? (old == 'user' ? 'ai' : 'user')
              : '${old ?? ''}x';
          return maps;
        }

        await ChatStorageService.reset();
        await sameAnswers(row, [changed, (c) => copy(uiMaps(c)), changed]);
      }
    }
  });

  test('appended, removed, reordered and placeholder maps', () async {
    final row = cacheRow(sampleMessages().sublist(0, 3));
    await sameAnswers(row, [
      (c) => [
        ...copy(uiMaps(c)),
        {'sender': 'ai', 'text': 'Thinking...'},
      ],
      (c) => [
        ...copy(uiMaps(c)),
        {'sender': 'user', 'text': 'Danke'},
      ],
      (c) => copy(uiMaps(c))..removeLast(),
      (c) {
        final maps = copy(uiMaps(c));
        maps.insert(2, maps.removeAt(0));
        return maps;
      },
      (c) => copy(uiMaps(c)),
    ]);
  });

  test('a ledger entry for a stored user message voids the seed', () async {
    final row = cacheRow(sampleMessages().sublist(0, 3));
    await sameAnswers(
      row,
      [(c) => copy(uiMaps(c)), (c) => copy(uiMaps(c))],
      afterOpen: () => PromptContextLedger.put(
        '2026-12-01T10:00:00.000001Z',
        TurnPromptContext(notes: <String>['resent']),
      ),
    );
  });

  test('the Agents build maps with its own flag', () async {
    ChatOrigin.agentsEnabled = true;
    final messages = [
      ...sampleMessages().sublist(0, 3),
      ChatMessage(
        role: 'assistant',
        text: 'Fertig.',
        sentAt: '2026-12-01T10:03:00Z',
        startedAt: '2026-12-01T10:02:00Z',
        generationMs: '900',
        hostMid: '42',
      ),
    ];
    await sameAnswers(cacheRow(messages), [
      (c) => copy(uiMaps(c)),
      (c) => copy(uiMaps(c))..last['generationMs'] = '901',
    ]);
    // A flag flipped after the open voids the stored digest.
    final chat = ChatStorageState.chatsById[chatId]!;
    ChatOrigin.agentsEnabled = false;
    expect(ChatSaveDigest.seededDigest(chatId, chat, false), isNull);
  });

  test('a chat replaced before its seed is ready gets no seed', () async {
    final row = cacheRow(sampleMessages().sublist(0, 3));
    final chat = await ChatStorageCrud.openCachedRow(row);
    final replaced = chat.copyWith(updatedAt: DateTime.utc(2026, 12, 2));
    ChatStorageState.chatsById[chatId] = replaced;
    await ChatStorageCrud.pendingSeed(chatId);
    expect(ChatSaveDigest.seededDigest(chatId, chat, false), isNull);
    expect(ChatSaveDigest.seededDigest(chatId, replaced, false), isNull);
  });

  test('the seed digest is the digest the save path computes', () async {
    final row = cacheRow(sampleMessages(), name: '  Wetter ');
    await openSeeded(row);
    final seeded = ChatStorageCrud.knownLocalDigest(chatId)!.digest;
    await ChatStorageService.reset();
    openUnseeded(row);
    expect(ChatStorageCrud.knownLocalDigest(chatId)!.digest, seeded);
  });

  test('reset (sign-out) and delete drop the seed', () async {
    final row = cacheRow(sampleMessages().sublist(0, 3));
    var chat = await openSeeded(row);
    await ChatStorageService.reset();
    expect(ChatSaveDigest.seededDigest(chatId, chat, false), isNull);
    chat = await openSeeded(row);
    ChatStorageState.markDeleted(chatId);
    expect(ChatSaveDigest.seededDigest(chatId, chat, false), isNull);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/storage/chat_payload_codec.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_mutations.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 12);
  StoredChat chat(String id, {List<ChatMessage>? messages}) => StoredChat(
    id: id,
    createdAt: createdAt,
    isStarred: false,
    messages: messages,
  );

  test(
    'export keeps order, Unicode and cached names, and reports missing chats',
    () async {
      final message = ChatMessage(role: 'user', text: 'Grüße 👋, "JSON"');
      final loaded = chat('first', messages: [message]);
      final reads = <String>[];
      final result = await ChatStorageMutations.encodeArchive(
        [chat('missing'), loaded, chat('empty'), chat('last')],
        (id) async {
          reads.add(id);
          if (id == 'missing') return null;
          if (id == 'empty') return '';
          return encodeChatPayload([message.toJson()], customName: 'Küste');
        },
      );
      expect(reads, ['missing', 'empty', 'last']);
      expect(result.missing, 2);
      final decoded = jsonDecode(result.json) as List;
      expect(decoded, hasLength(2));
      expect(decoded.first, {
        'id': 'first',
        'createdAt': createdAt.toIso8601String(),
        'messages': [message.toJson()],
      });
      expect(decoded.last['id'], 'last');
      expect(decoded.last['customName'], 'Küste');
      expect(decoded.last['messages'].single['text'], message.text);
    },
  );

  test('distinguishes an empty account from an unavailable archive', () async {
    for (final chats in [
      <StoredChat>[],
      [chat('missing')],
    ]) {
      final result = await ChatStorageMutations.encodeArchive(
        chats,
        (_) async => null,
      );
      expect(result.json, '[]');
      expect(result.missing, chats.length);
    }
  });
}

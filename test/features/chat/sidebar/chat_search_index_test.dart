// The desktop sidebar search index (CHAT-247) finds exactly what the old
// per-keystroke filter found, in the same order: a chat matches when its
// lower-cased title or one of its lower-cased messages holds the lower-cased
// query.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/sidebar/chat_search_index.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_common.dart';

/// The filter before CHAT-247.
List<String> _reference(List<StoredChat> chats, String query) {
  final String lower = query.toLowerCase();
  return chats
      .where((chat) {
        if (deriveSidebarChatTitle(chat).toLowerCase().contains(lower)) {
          return true;
        }
        return (chat.messagesOrNull ?? const []).any(
          (m) => m.text.toLowerCase().contains(lower),
        );
      })
      .map((c) => c.id)
      .toList();
}

List<String> _indexed(
  ChatSearchIndex index,
  List<StoredChat> chats,
  String q,
) => index.filter(chats, q.toLowerCase()).map((c) => c.id).toList();

const List<String> _alphabet = <String>[
  'a',
  'b',
  'c',
  'e',
  'k',
  'l',
  'n',
  'r',
  ' ',
  '\n',
  'Ä',
  'ä',
  'ß',
  'Σ',
  'σ',
  'ς',
  'İ',
  'i',
  'K',
  'E',
  '😀',
  '.',
  'ü',
  'Ü',
  '\u0000',
];

String _random(Random r, int length) => List<String>.generate(
  length,
  (_) => _alphabet[r.nextInt(_alphabet.length)],
).join();

StoredChat _chat(Random r, int i) => StoredChat(
  id: 'c$i',
  messages: i % 7 == 0
      ? null
      : <ChatMessage>[
          for (int m = 0; m < r.nextInt(6); m++)
            ChatMessage(role: 'user', text: _random(r, r.nextInt(40))),
        ],
  createdAt: DateTime.utc(2026),
  isStarred: false,
  title: i % 3 == 0 ? null : _random(r, 8),
  customName: i % 11 == 0 ? _random(r, 5) : null,
);

void main() {
  test('same hits and order as the old filter, random text', () {
    final Random r = Random(247);
    final List<StoredChat> chats = <StoredChat>[
      for (int i = 0; i < 120; i++) _chat(r, i),
    ];
    final ChatSearchIndex index = ChatSearchIndex(
      titleOf: deriveSidebarChatTitle,
    );
    for (int q = 0; q < 3000; q++) {
      final String query = _random(r, 1 + r.nextInt(4));
      expect(
        _indexed(index, chats, query),
        _reference(chats, query),
        reason: 'query ${query.codeUnits}',
      );
    }
  });

  test('query across two messages does not match', () {
    final StoredChat chat = StoredChat(
      id: 'x',
      messages: <ChatMessage>[
        ChatMessage(role: 'user', text: 'abc'),
        ChatMessage(role: 'assistant', text: 'def'),
      ],
      createdAt: DateTime.utc(2026),
      isStarred: false,
      title: 'title',
    );
    final ChatSearchIndex index = ChatSearchIndex(
      titleOf: deriveSidebarChatTitle,
    );
    expect(_indexed(index, [chat], 'cd'), isEmpty);
    expect(_indexed(index, [chat], 'c\u0000d'), isEmpty);
    expect(_indexed(index, [chat], 'DEF'), <String>['x']);
  });

  test('a new chat object rebuilds only its own entry', () {
    final Random r = Random(1);
    final List<StoredChat> chats = <StoredChat>[
      for (int i = 1; i < 30; i++) _chat(r, i),
    ];
    final ChatSearchIndex index = ChatSearchIndex(
      titleOf: deriveSidebarChatTitle,
    );
    index.filter(chats, 'a');
    final int built = index.builtCount;
    index.filter(chats, 'b');
    expect(index.builtCount, built);

    chats[4] = chats[4].copyWith(
      messages: <ChatMessage>[ChatMessage(role: 'user', text: 'kernel')],
    );
    expect(_indexed(index, chats, 'kern'), _reference(chats, 'kern'));
    expect(index.builtCount, built + 1);
  });

  test('warm-up builds every entry', () async {
    final Random r = Random(2);
    final List<StoredChat> chats = <StoredChat>[
      for (int i = 1; i < 40; i++) _chat(r, i),
    ];
    final ChatSearchIndex index = ChatSearchIndex(
      titleOf: deriveSidebarChatTitle,
    );
    await index.warmUp(chats, slice: Duration.zero);
    expect(index.builtCount, chats.length);
    index.filter(chats, 'a');
    expect(index.builtCount, chats.length);
  });
}

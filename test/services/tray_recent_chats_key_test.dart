// The tray rebuilds its native menu only when [trayRecentChatsKey] changes
// (CHAT-247): new message text in a chat that keeps its title does not.
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/app/desktop/tray_menu_model.dart';

StoredChat _chat(String id, String? title, {String text = ''}) => StoredChat(
  id: id,
  messages: <ChatMessage>[ChatMessage(role: 'assistant', text: text)],
  createdAt: DateTime.utc(2026),
  isStarred: false,
  title: title,
);

void main() {
  test('message text does not change the key; a title does', () {
    final List<StoredChat> before = <StoredChat>[
      for (int i = 0; i < 8; i++) _chat('c$i', 'Title $i'),
    ];
    final List<StoredChat> streamed = List<StoredChat>.of(before)
      ..[0] = before[0].copyWith(
        messages: <ChatMessage>[
          ChatMessage(role: 'assistant', text: 'many new tokens'),
        ],
        updatedAt: DateTime.utc(2027),
      );
    expect(trayRecentChatsKey(streamed), trayRecentChatsKey(before));
    expect(trayRecentChatsKey(before).length, kTrayRecentChatCount);

    final List<StoredChat> renamed = List<StoredChat>.of(before)
      ..[1] = before[1].copyWith(customName: 'Renamed');
    expect(trayRecentChatsKey(renamed), isNot(trayRecentChatsKey(before)));

    // A chat outside the five listed does not matter.
    final List<StoredChat> farRename = List<StoredChat>.of(before)
      ..[7] = before[7].copyWith(customName: 'Renamed');
    expect(trayRecentChatsKey(farRename), trayRecentChatsKey(before));

    // A reorder among the five does.
    final List<StoredChat> reordered = <StoredChat>[
      before[1],
      before[0],
      ...before.skip(2),
    ];
    expect(trayRecentChatsKey(reordered), isNot(trayRecentChatsKey(before)));
  });

  test('the key lists what the menu lists', () {
    final List<StoredChat> chats = <StoredChat>[
      _chat('a', 'Alpha'),
      _chat('b', null),
      _chat('c', 'Gamma'),
    ];
    expect(trayRecentChatsKey(chats), <(String, String)>[
      ('a', 'Alpha'),
      ('c', 'Gamma'),
    ]);
  });
}

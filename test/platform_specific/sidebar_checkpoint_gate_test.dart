// The desktop sidebar rebuilds on a chat change only when something it shows
// changed (CHAT-247): a stream checkpoint with new text does not rebuild it;
// a new title, a pin, a new minute in the date line and a reorder do. While a
// search is on, new text is searched again.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_desktop.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';

final DateTime _at = DateTime(2026, 12, 10, 12, 0, 10);

void _seed() {
  ChatStorageState.chatsById.clear();
  ChatStorageState.chatsById['a'] = StoredChat(
    id: 'a',
    messages: <ChatMessage>[ChatMessage(role: 'user', text: 'hello')],
    createdAt: _at,
    updatedAt: _at,
    isStarred: false,
    title: 'Alpha chat',
  );
  ChatStorageState.chatsById['b'] = StoredChat.forSidebar(
    id: 'b',
    createdAt: _at.subtract(const Duration(days: 3)),
    updatedAt: _at.subtract(const Duration(days: 3)),
    isStarred: false,
    title: 'Beta chat',
  );
}

Future<void> _pumpSidebar(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Scaffold(
        body: SizedBox(
          width: 320,
          child: SidebarDesktop(
            onChatSelected: (_) {},
            onSettingsTapped: () {},
            onWorkspacesTapped: () {},
            onMediaTapped: () {},
            onNewChatTapped: () {},
            selectedChatId: null,
            isCompactMode: false,
            showWorkspacesButton: true,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Replace chat a and send its change event through the debounce.
Future<void> _change(
  WidgetTester tester,
  StoredChat Function(StoredChat a) edit,
) async {
  ChatStorageState.chatsById['a'] = edit(ChatStorageState.chatsById['a']!);
  ChatStorageState.notifyChanges('a');
  await tester.pump(const Duration(milliseconds: 150));
}

Object _firstTile(WidgetTester tester) =>
    tester.widgetList(find.byType(SbChatTile)).first;

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  setUp(() {
    // An earlier file in the same bundle may leave the Agents flag on; then
    // the short test ids would count as Agents threads.
    ChatOrigin.reset();
    ChatStorageState.selectedChatId = null;
    _seed();
  });
  tearDown(ChatStorageState.chatsById.clear);

  testWidgets('new text in the same minute does not rebuild the list', (
    tester,
  ) async {
    await _pumpSidebar(tester);
    final Object before = _firstTile(tester);
    for (int i = 1; i <= 5; i++) {
      await _change(
        tester,
        (a) => a.copyWith(
          messages: <ChatMessage>[
            ...a.messages,
            ChatMessage(role: 'assistant', text: 'token $i'),
          ],
          updatedAt: _at.add(Duration(seconds: 2 * i)),
        ),
      );
    }
    expect(identical(_firstTile(tester), before), isTrue);
    await _settle(tester);
  });

  testWidgets('title, pin, minute and order each rebuild it', (tester) async {
    await _pumpSidebar(tester);
    Object last = _firstTile(tester);

    Future<void> expectRebuilt(String what) async {
      final Object now = _firstTile(tester);
      expect(identical(now, last), isFalse, reason: what);
      last = now;
    }

    await _change(tester, (a) => a.copyWith(title: 'Alpha renamed'));
    await expectRebuilt('title');
    expect(find.text('Alpha renamed'), findsOneWidget);

    await _change(tester, (a) => a.copyWith(isStarred: true));
    await expectRebuilt('pin');

    await _change(
      tester,
      (a) => a.copyWith(updatedAt: _at.add(const Duration(minutes: 1))),
    );
    await expectRebuilt('minute');

    // b moves above a.
    ChatStorageState.chatsById['b'] = ChatStorageState.chatsById['b']!.copyWith(
      updatedAt: _at.add(const Duration(hours: 1)),
    );
    ChatStorageState.notifyChanges('b');
    await tester.pump(const Duration(milliseconds: 150));
    await expectRebuilt('order');
    await _settle(tester);
  });

  testWidgets('while searching, new text is searched again', (tester) async {
    await _pumpSidebar(tester);
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'kernel');
    await tester.pump();
    expect(find.text('Alpha chat'), findsNothing);

    await _change(
      tester,
      (a) => a.copyWith(
        messages: <ChatMessage>[
          ...a.messages,
          ChatMessage(role: 'assistant', text: 'the Kernel panics'),
        ],
      ),
    );
    expect(find.text('Alpha chat'), findsOneWidget);
    expect(find.text('Beta chat'), findsNothing);
    await _settle(tester);
  });

  testWidgets('typing searches the first key at once and the last key once '
      'the burst ends', (tester) async {
    await _pumpSidebar(tester);
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'B');
    await tester.pump();
    // "B" is in "Beta chat" only... and in no Alpha text.
    expect(find.text('Alpha chat'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Al');
    await tester.pump();
    // Inside the throttle window: still the old result.
    expect(find.text('Alpha chat'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Alpha chat'), findsOneWidget);
    expect(find.text('Beta chat'), findsNothing);
    await _settle(tester);
  });
}

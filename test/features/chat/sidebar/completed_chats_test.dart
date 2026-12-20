import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_common.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_desktop.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_mobile.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/storage/completed_chats.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';

import '../../../support/kv_cache_test_env.dart';
import '../../../support/test_app.dart';

void _seed(String id, {bool pinned = false, int days = 0}) {
  final date = DateTime.now().subtract(Duration(days: days));
  ChatStorageState.chatsById[id] = StoredChat.forSidebar(
    id: id,
    createdAt: date,
    updatedAt: date,
    isStarred: pinned,
    title: id,
  );
}

Future<void> _pump(
  WidgetTester tester, {
  bool phone = false,
  ValueChanged<String?>? select,
}) async {
  tester.view.physicalSize = const Size(360, 960);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  void noop() {}
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: phone
            ? SidebarMobile(
                onChatSelected: select ?? (_) {},
                onSettingsTapped: noop,
                onWorkspacesTapped: noop,
                onMediaTapped: noop,
                onNewChatTapped: noop,
                selectedChatId: null,
                isCompactMode: false,
              )
            : SidebarDesktop(
                onChatSelected: select ?? (_) {},
                onSettingsTapped: noop,
                onWorkspacesTapped: noop,
                onMediaTapped: noop,
                onNewChatTapped: noop,
                selectedChatId: 'Alpha',
                isCompactMode: false,
                showWorkspacesButton: false,
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    ChatOrigin.reset();
    ChatStorageState.chatsById.clear();
    ChatStorageState.completedChats.reset();
  });
  tearDown(() {
    ChatStorageState.chatsById.clear();
    ChatStorageState.completedChats.reset();
  });

  test(
    'marks survive reloads, stay per account and are forgotten on deletion',
    () async {
      final dir = await useTempKvCache();
      addTearDown(() => disposeTempKvCache(dir));
      final marks = CompletedChats();
      await marks.load('first');
      await Future.wait([
        marks.setCompleted('a', true),
        marks.setCompleted('b', true),
      ]);
      await marks.load('second');
      expect(marks.contains('a'), isFalse);
      await marks.load('first');
      expect(marks.contains('a'), isTrue);
      expect(marks.contains('b'), isTrue);
      await marks.setCompleted('a', false);
      await marks.forget('b');
      marks.reset();
      await marks.load('first');
      expect(marks.contains('a'), isFalse);
      expect(marks.contains('b'), isFalse);
    },
  );

  testWidgets(
    'hover check moves a pin below older chats and Undo restores it',
    (tester) async {
      _seed('Alpha', pinned: true);
      _seed('Older', days: 65);
      final original = ChatStorageState.chatsById['Alpha'];
      final selected = <String?>[];
      await _pump(tester, select: selected.add);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(find.text('Alpha')));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(SbChatTile, 'Alpha');
      final check = find.descendant(
        of: tile,
        matching: find.byTooltip('Mark as done'),
      );
      final glyph = tester.widget<HugeIcon>(
        find.descendant(of: check, matching: find.byType(HugeIcon)),
      );
      expect(glyph.icon, HugeIcons.tickBold);
      expect(glyph.size, 19);
      await _tap(
        tester,
        find.descendant(of: tile, matching: find.byTooltip('Mark as done')),
      );
      expect(selected, isEmpty);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Pinned'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Done')).dy,
        greaterThan(tester.getTopLeft(find.text('Older')).dy),
      );
      expect(ChatStorageState.chatsById['Alpha'], same(original));
      await _tap(tester, find.text('Undo'));
      expect(find.text('Pinned'), findsOneWidget);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      await mouse.removePointer();
    },
  );

  testWidgets('search reveals a completed chat without unfolding history', (
    tester,
  ) async {
    _seed('Alpha');
    await ChatStorageState.completedChats.setCompleted('Alpha', true);
    final selected = <String?>[];
    await _pump(tester, select: selected.add);
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('No recent chats yet.'), findsNothing);
    await _tap(tester, find.text('Search'));
    await tester.enterText(find.byType(TextField), 'alp');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Alpha'));
    expect(selected, ['Alpha']);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsNothing);
    await _tap(tester, find.text('Done'));
    await _tap(tester, find.byTooltip('Chat options'));
    await _tap(tester, find.text('Mark as active'));
    expect(find.text('Done'), findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('phone long press completes and restores the last active chat', (
    tester,
  ) async {
    _seed('Alpha');
    await _pump(tester, phone: true);
    await tester.longPress(find.text('Alpha'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Mark as done'));
    expect(find.text('Alpha'), findsNothing);
    await _tap(tester, find.text('Done'));
    await tester.longPress(find.text('Alpha'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Mark as active'));
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
  });

  testWidgets('a page of completed pins can scroll to the very last chat', (
    tester,
  ) async {
    for (var i = 0; i <= kSidebarPageSize; i++) {
      _seed('Chat $i', pinned: true, days: i);
      await ChatStorageState.completedChats.setCompleted('Chat $i', true);
    }
    await _pump(tester);
    expect(
      tester.widget<SbGroupHeader>(find.byType(SbGroupHeader)).count,
      kSidebarPageSize + 1,
    );
    await _tap(tester, find.text('Done'));
    await tester.scrollUntilVisible(
      find.text('Chat $kSidebarPageSize'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Chat $kSidebarPageSize'), findsOneWidget);
  });
}

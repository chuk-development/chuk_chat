// RootWrapperMobile with `swipeNavigation: true`: the Agents build's phone
// layout for the Chats half (owner, 2026-11-05). No drawer, no bottom bar; a
// top bar with the switch and a title strip; a sideways swipe on the chat
// moves to the next or the previous chat in the same chat view.
//
// The real ChukChatUIMobile is pumped. The seeded chats carry no messages
// and there is no Supabase client, so opening one only reads an empty
// local cache.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/screens/chat_ui_mobile.dart';
import 'package:chuk_chat/features/chat/screens/chat_title_strip.dart';
import 'package:chuk_chat/features/chat/screens/swipe_chat_pager.dart';
import 'package:chuk_chat/app/shell/root_wrapper_mobile.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_mobile.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';

import 'mobile/mobile_support.dart' show findId;
import '../support/shell_config.dart';
import '../support/test_app.dart';

const Size _kPhone = Size(360, 800);
const ValueKey<String> _kSwitchKey = ValueKey<String>('test-mode-switch');

/// A chat that is already fully loaded (an empty transcript), so opening it
/// does not go to the backend for its messages.
StoredChat _chat(String id, String title, DateTime at) => StoredChat(
  id: id,
  messages: const <ChatMessage>[],
  createdAt: at,
  updatedAt: at,
  isStarred: false,
  title: title,
);

void _seed() {
  ChatStorageState.chatsById.clear();
  final DateTime now = DateTime.now();
  ChatStorageState.chatsById['a'] = _chat(
    'a',
    'Alpha chat',
    now.subtract(const Duration(minutes: 1)),
  );
  ChatStorageState.chatsById['b'] = _chat(
    'b',
    'Beta chat',
    now.subtract(const Duration(days: 2)),
  );
}

/// Route names pushed on the app's navigator.
class _Routes extends NavigatorObserver {
  final List<String?> pushed = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route.settings.name);
  }
}

Future<void> _pump(WidgetTester tester, {_Routes? routes}) async {
  tester.view.physicalSize = _kPhone;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 24);
  tester.view.viewPadding = const FakeViewPadding(top: 24);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      navigatorObservers: <NavigatorObserver>[?routes],
      home: RootWrapperMobile(
        config: testShellConfig(),
        swipeNavigation: true,
        headerCenter: const SizedBox(
          key: _kSwitchKey,
          width: 120,
          height: 40,
          child: Text('Chats | Agents'),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// The wrapper schedules deferred work at 2 s and 8 s, and a chat view that
/// had a chat open leaves the chat socket a 60 s idle-close timer.
Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 61));
}

/// Runs [body] and swallows the one error a test without a backend must
/// see: opening a chat asks ArtifactStorageService for the chat's artifacts
/// (unawaited, as in the plain build), and that reads the Supabase client.
/// Every other error fails the test.
Future<void> _withoutBackend(Future<void> Function() body) async {
  final Completer<void> done = Completer<void>();
  runZonedGuarded(
    () async {
      await body();
      if (!done.isCompleted) done.complete();
    },
    (Object error, StackTrace stack) {
      if (error is StateError &&
          error.message.contains('SupabaseService.initialize()')) {
        return;
      }
      if (!done.isCompleted) done.completeError(error, stack);
    },
  );
  await done.future;
}

String? _stripSelected(WidgetTester tester) =>
    tester.widget<ChatTitleStrip>(find.byType(ChatTitleStrip)).selectedId;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ChatStorageService.selectedChatId = null;
    _seed();
  });
  tearDown(() {
    ChatStorageService.selectedChatId = null;
    ChatStorageState.chatsById.clear();
  });

  testWidgets('the switch on top, the title strip under it; the menu chip '
      'opens the sidebar', (tester) async {
    await _pump(tester);

    // Closed: the sidebar is not in the tree.
    expect(find.byType(SidebarMobile, skipOffstage: false), findsNothing);
    // The plain build's floating bar and its sidebar toggle are gone.
    expect(findId('menu_button'), findsNothing);
    expect(findId('mobile_menu_button'), findsOneWidget);
    // There is no "..." chip: Settings are in the sidebar.
    expect(findId('mobile_more_button'), findsNothing);
    // The switch is in the top row, the strip in the row under it, over
    // the full width.
    final Rect menu = tester.getRect(findId('mobile_menu_button'));
    final Rect add = tester.getRect(findId('mobile_add_button'));
    final Rect pill = tester.getRect(find.byType(ChatTitleStrip));
    final Rect modeSwitch = tester.getRect(find.byKey(_kSwitchKey));
    expect(
      modeSwitch.center.dy,
      moreOrLessEquals(menu.center.dy, epsilon: 0.5),
    );
    expect(pill.top, greaterThanOrEqualTo(menu.bottom));
    expect(pill.right, greaterThan(add.left));

    await tester.tap(findId('mobile_menu_button'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SidebarMobile), findsOneWidget);
    // The switch is not in the sidebar.
    expect(
      find.descendant(
        of: find.byType(SidebarMobile),
        matching: find.byKey(_kSwitchKey),
      ),
      findsNothing,
    );
    // Android back closes it and stays in the app.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SidebarMobile, skipOffstage: false), findsNothing);
    expect(find.byType(RootWrapperMobile), findsOneWidget);

    final ChatTitleStrip strip = tester.widget(find.byType(ChatTitleStrip));
    expect(strip.selectedId, '__new__');
    expect(strip.entries.map((SwipeChatEntry e) => e.id).toList(), <String>[
      '__new__',
      'a',
      'b',
    ]);
    expect(
      find.descendant(
        of: find.byType(ChatTitleStrip),
        matching: find.text('New chat'),
      ),
      findsOneWidget,
    );

    // A sideways drag on the chat is the pager's, it does not open the
    // sidebar: on the "New chat" page there is nothing to the left, so it
    // springs back.
    await tester.flingFrom(const Offset(10, 500), const Offset(300, 0), 1500);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SidebarMobile), findsNothing);
    expect(_stripSelected(tester), '__new__');
    await _drain(tester);
  });

  testWidgets('the list follows the store: a new chat shows up live', (
    tester,
  ) async {
    await _pump(tester);
    ChatStorageState.chatsById['c'] = _chat('c', 'Gamma chat', DateTime.now());
    ChatStorageState.notifyChangesImmediate('c');
    // The broadcast stream hands the event over in a microtask, and
    // pump() only draws a frame that was scheduled before it was called.
    // Deliver the event first (the wrapper's listener calls setState and so
    // schedules the frame), then draw. Without this the test passed only
    // when an earlier test in the same isolate left a frame scheduled, and
    // failed when CI's test-level sharding ran it on its own.
    await tester.idle();
    await tester.pump();
    expect(
      tester
          .widget<ChatTitleStrip>(find.byType(ChatTitleStrip))
          .entries
          .map((SwipeChatEntry e) => e.id)
          .toList(),
      <String>['__new__', 'c', 'a', 'b'],
    );
    await _drain(tester);
  });

  testWidgets('a swipe left from "New chat" opens the newest chat in the '
      'same chat view', (tester) async {
    await _pump(tester);
    final ChukChatUIMobileState before = tester.state(
      find.byType(ChukChatUIMobile),
    );

    await _withoutBackend(() async {
      await tester.flingFrom(
        const Offset(300, 500),
        const Offset(-250, 0),
        1500,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    });

    expect(ChatStorageService.selectedChatId, 'a');
    expect(_stripSelected(tester), 'a');
    expect(
      find.descendant(
        of: find.byType(ChatTitleStrip),
        matching: find.text('Alpha chat'),
      ),
      findsOneWidget,
    );
    final ChukChatUIMobileState after = tester.state(
      find.byType(ChukChatUIMobile),
    );
    expect(identical(before, after), isTrue);
    expect(
      tester
          .widget<ChukChatUIMobile>(find.byType(ChukChatUIMobile))
          .selectedChatId,
      'a',
    );

    // And back to the right: the "New chat" page again.
    await tester.flingFrom(const Offset(60, 500), const Offset(250, 0), 1500);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_stripSelected(tester), '__new__');
    expect(ChatStorageService.selectedChatId, isNull);
    expect(
      identical(before, tester.state(find.byType(ChukChatUIMobile))),
      isTrue,
    );
    await _drain(tester);
  });

  testWidgets('a tap on the strip opens no sheet and no list', (tester) async {
    final _Routes routes = _Routes();
    await _pump(tester, routes: routes);
    final int before = routes.pushed.length;
    await tester.tap(find.byType(ChatTitleStrip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(routes.pushed.length, before);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Search chats'), findsNothing);
    expect(_stripSelected(tester), '__new__');
    await _drain(tester);
  });
}

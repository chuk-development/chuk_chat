// Benchmark: what one streaming checkpoint save costs the chat list
// (CHAT-247, audit item 2).
//
// A streamed answer saves its chat every 2 s
// (`ChatStorageState.notifyChanges(id)`). Each save used to make the desktop
// sidebar copy and sort every chat and rebuild, and the phone root (swipe
// mode) rebuild the whole wrapper, although only message text changed.
//
// This file streams one 60 s answer (30 checkpoints, the first one moves
// the chat to the top) into a list of 500 chats and counts:
// - desktop sidebar rebuilds (a new `SbChatTile` object for the top row);
// - phone root rebuilds (a new `SwipeChatPager` object);
// and times each checkpoint's pump. It only uses APIs that also exist before
// CHAT-247, so the same file runs on the old commit for the "before" numbers.
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/stream_checkpoint_rebuild_bench.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/screens/swipe_chat_pager.dart';
import 'package:chuk_chat/app/shell/root_wrapper_mobile.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_desktop.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';

import '../support/shell_config.dart';
import '../support/test_app.dart';

const int kChats = 500;
const int kCheckpoints = 30;
const String kStreamId = 'chat-0000';

/// 500 chats, newest first, no messages in memory, except the one that
/// streams: it is the second newest, so its first save moves it to the top.
void _seed(DateTime start) {
  ChatStorageState.chatsById.clear();
  for (int i = 0; i < kChats; i++) {
    final String id = 'chat-${i.toString().padLeft(4, '0')}';
    final DateTime at = start.subtract(Duration(minutes: 5 + i * 37));
    ChatStorageState.chatsById[id] = id == kStreamId
        ? StoredChat(
            id: id,
            messages: <ChatMessage>[
              ChatMessage(role: 'user', text: 'Explain the scheduler'),
              ChatMessage(role: 'assistant', text: ''),
            ],
            createdAt: at.subtract(const Duration(hours: 1)),
            updatedAt: start.subtract(const Duration(days: 1)),
            isStarred: false,
            title: 'Explain the scheduler',
          )
        : StoredChat.forSidebar(
            id: id,
            createdAt: at,
            updatedAt: at,
            isStarred: false,
            title: 'Chat number $i about topic ${i % 17}',
          );
  }
}

/// One checkpoint: the answer grew by a few tokens, updatedAt is the save
/// time. This is what `saveLocal` stores before it calls notifyChanges.
void _checkpoint(int n, DateTime at) {
  final StoredChat chat = ChatStorageState.chatsById[kStreamId]!;
  final List<ChatMessage> messages = chat.messages;
  final ChatMessage last = messages.last;
  ChatStorageState.chatsById[kStreamId] = chat.copyWith(
    messages: <ChatMessage>[
      ...messages.take(messages.length - 1),
      ChatMessage(
        role: 'assistant',
        text: '${last.text} token$n token$n token$n',
      ),
    ],
    updatedAt: at,
  );
  ChatStorageState.notifyChanges(kStreamId);
}

class _Result {
  _Result(this.rebuilds, this.pumpMicros);
  final int rebuilds;
  final List<int> pumpMicros;

  String describe(String name) {
    final List<int> sorted = List<int>.of(pumpMicros)..sort();
    final int total = pumpMicros.fold(0, (a, b) => a + b);
    return '$name: rebuilds $rebuilds/${pumpMicros.length} checkpoints, '
        'pump total ${(total / 1000).toStringAsFixed(1)} ms, '
        'median ${(sorted[sorted.length ~/ 2] / 1000).toStringAsFixed(2)} ms, '
        'max ${(sorted.last / 1000).toStringAsFixed(2)} ms';
  }
}

/// A start time 30 s into a minute: the 60 s answer crosses one minute
/// boundary, as a real one mostly does.
DateTime _start() {
  final DateTime now = DateTime.now();
  return DateTime(now.year, now.month, now.day, now.hour, now.minute, 30);
}

Future<_Result> _stream(
  WidgetTester tester,
  Object? Function() probe,
  DateTime start,
) async {
  int rebuilds = 0;
  final List<int> micros = <int>[];
  Object? last = probe();
  for (int i = 0; i < kCheckpoints; i++) {
    _checkpoint(i, start.add(Duration(seconds: 2 * i + 1)));
    final Stopwatch watch = Stopwatch()..start();
    // The store debounces events by 100 ms; the pump runs that timer, the
    // listeners and the frame.
    await tester.pump(const Duration(milliseconds: 120));
    watch.stop();
    micros.add(watch.elapsedMicroseconds);
    final Object? now = probe();
    if (!identical(now, last)) rebuilds++;
    last = now;
  }
  return _Result(rebuilds, micros);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ChatStorageService.selectedChatId = null;
  });
  tearDown(ChatStorageState.chatsById.clear);

  testWidgets('desktop sidebar, 500 chats, 30 checkpoints', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final DateTime start = _start();
    _seed(start);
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

    final _Result result = await _stream(
      tester,
      () => tester.widgetList(find.byType(SbChatTile)).first,
      start,
    );
    // ignore: avoid_print
    print(result.describe('[bench] desktop sidebar'));
    expect(
      tester.widgetList<SbChatTile>(find.byType(SbChatTile)).first.title,
      'Explain the scheduler',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('phone root (swipe), 500 chats, 30 checkpoints', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final DateTime start = _start();
    _seed(start);
    final Completer<void> done = Completer<void>();
    // Opening the wrapper without a backend asks Supabase once for
    // artifacts; that one error is expected (see the swipe test).
    runZonedGuarded(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RootWrapperMobile(
              config: testShellConfig(),
              swipeNavigation: true,
              headerCenter: const SizedBox(width: 120, height: 40),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final _Result result = await _stream(
          tester,
          () => tester.widget(find.byType(SwipeChatPager)),
          start,
        );
        // ignore: avoid_print
        print(result.describe('[bench] phone root'));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 61));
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
  });
}

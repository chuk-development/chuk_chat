// CHAT-274: with the desktop sidebar FOLDED, scrolling the chat must be as
// smooth as with it open.
//
// The Agents build's shell (`MessengerShell`, Chats half in front) with a
// 330-row chat in a tiled-window size (1000x900). There the message rail
// (`ChatTurnRail`) shows persistently only while the sidebar is folded: open,
// the chat pane is too narrow for its gutter. Its strips change on every
// scroll frame, and before the fix each of those frames repainted the whole
// window. Guarded here:
//
//  * the rail paints on its own layer (a repaint boundary right above it);
//  * open -> folded -> wheel: the list moves on every frame of the glide,
//    its length (maxScrollExtent) does not change, and no frame repaints the
//    window around the rail (at most the rail and the rows on screen);
//  * the folded sidebar costs no more painting per frame than ~the rail.
//
// Also: SidebarFrame holds squeezed content to the slot's RIGHT edge, so a
// pane docked at the content's right end does not slide while the sidebar
// folds.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/app/shell/messenger_shell.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/app/shell/root_wrapper_desktop.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/rooms/room_source.dart';
import 'package:chuk_chat/app/shell/app_mode_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/sidebar/desktop_sidebar_state.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/shared/components/sidebar_frame.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';
import 'package:chuk_chat/features/chat/messages/chat_turn_rail.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';

import '../support/fake_relay_controller.dart';
import '../support/shell_config.dart';
import '../support/test_app.dart';
import 'chat_desktop_perf_fixture.dart';
import 'chat_scroll_screen_fixture.dart';
import 'perf_support.dart';

class _MemoryStore implements AgentsSecureKeyValueStore {
  final Map<String, String> map = <String, String>{};
  @override
  Future<String?> read(String key) async => map[key];
  @override
  Future<void> write(String key, String value) async => map[key] = value;
  @override
  Future<void> delete(String key) async => map.remove(key);
}

class _Session implements AccountSessionSource {
  const _Session();
  @override
  AccountSession? current() => const AccountSession(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    userId: 'user-1',
  );
  @override
  Future<AccountSession?> refresh() async => current();
}

/// A chuk chat id (a UUID), so the shell keeps it in the Chats half.
const String _chatId = '11111111-2222-4333-8444-555555555555';

/// Wheel-scrolls up for [frames] frames (a 53 px notch every 3rd) and
/// returns, per frame, how many render objects painted.
Future<List<int>> _wheel(WidgetTester tester, Offset at, int frames) async {
  final TestPointer mouse = TestPointer(7, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(mouse.hover(at));
  final List<int> painted = <int>[];
  for (int f = 0; f < frames; f++) {
    if (f % 3 == 0) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -53)));
    }
    int n = 0;
    debugOnProfilePaint = (RenderObject _) => n++;
    debugProfilePaintsEnabled = true;
    await tester.pump(const Duration(milliseconds: 16));
    debugProfilePaintsEnabled = false;
    debugOnProfilePaint = null;
    painted.add(n);
  }
  return painted;
}

void main() {
  setUp(() async {
    debugAgentsChatCoreOverride = true;
    await resetScreenWorld();
    MessageRenderCache.debugClearShared();
    MarkdownMessage.clearCaches();
  });
  tearDown(() async {
    debugProfilePaintsEnabled = false;
    debugOnProfilePaint = null;
    debugAgentsChatCoreOverride = null;
    ChatStorageState.chatsById.remove(_chatId);
    await MultiplexSession.shutdown();
    await resetScreenWorld();
  });

  testWidgets('folded sidebar: the chat scrolls smoothly and the rail '
      'repaints alone', (tester) async {
    silenceUnrelatedPlugins(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{
      DesktopSidebarState.prefsKey: true,
    });
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ChatStorageState.chatsById[_chatId] = StoredChat(
      id: _chatId,
      createdAt: DateTime.utc(2026, 11, 19),
      isStarred: false,
      messages: desktopPerfMessages(),
    );
    final AppModeService mode = AppModeService(initial: AppMode.chats)
      ..show(AppMode.chats);
    await tester.pumpWidget(
      testApp(
        MessengerShell(
          appMode: mode,
          shellConfig: testShellConfig(),
          relayControllerBuilder: () async => FakeRelayController(),
          sessionSource: const _Session(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: LocalAgentRosterSource()..addAgent(name: 'amber'),
          roomSource: LocalRoomSource(),
          onSignOut: () {},
        ),
      ),
    );
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    ChatStorageService.selectedChatId = _chatId;
    tester.element(find.byType(RootWrapperDesktop)).markNeedsBuild();
    for (int i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Open: the rail has no gutter at this width.
    final ScrollPosition position = desktopChatPosition(tester);
    final Finder list = find.byKey(
      const ValueKey<String>('desktop-chat-message-list'),
    );
    final List<int> openPaint = await _wheel(
      tester,
      tester.getCenter(list),
      60,
    );

    // Fold it, as the owner does, and scroll again.
    final DesktopSidebarState state = tester
        .widget<RootWrapperDesktop>(find.byType(RootWrapperDesktop))
        .sidebarState!;
    state.setExpanded(false);
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getRect(find.byType(ChukChatUIDesktop)).left, 0);

    // The rail is drawn on its own layer.
    final RenderObject rail = tester.renderObject(
      find
          .descendant(
            of: find.byType(ChatTurnRail),
            matching: find.byType(LayoutBuilder),
          )
          .first,
    );
    expect(rail.parent, isA<RenderRepaintBoundary>());

    final double maxBefore = position.maxScrollExtent;
    final OffsetSampler sampler = OffsetSampler(position)..start();
    final double start = position.pixels;
    final List<int> closedPaint = await _wheel(
      tester,
      tester.getCenter(list),
      120,
    );
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    sampler.stop();
    final smooth = wheelSmoothness(sampler.steps);

    // It moved, in small steps on (nearly) every frame, and the list kept
    // its length.
    expect(start - position.pixels, greaterThan(1500));
    expect(smooth.maxStep, lessThan(30));
    expect(smooth.stillShare, lessThan(0.1));
    expect(position.maxScrollExtent, maxBefore);

    // Frames that repaint the window: before the fix every frame in which
    // the rail's strips changed painted the rail, the composer, the chrome
    // and the rows around them (730-980 objects); now the rail paints alone
    // (~510), and only a frame that builds new rows goes past 600.
    int heavy(List<int> p) => p.where((int n) => n > 600).length;
    debugPrint(
      'CHAT-274 frames >600 painted: open ${heavy(openPaint)}/${openPaint.length}, '
      'folded ${heavy(closedPaint)}/${closedPaint.length}',
    );
    expect(heavy(closedPaint), lessThan(closedPaint.length ~/ 8));

    // Wheel-scrolling in the wide side margin (outside the centered 760 px
    // message column) must also scroll the chat smoothly when the sidebar is
    // folded.
    final double marginBefore = position.pixels;
    final Offset rightMargin = Offset(
      tester.getRect(list).right - 24,
      tester.getCenter(list).dy,
    );
    await _wheel(tester, rightMargin, 30);
    expect(marginBefore - position.pixels, greaterThan(200));

    expect(tester.takeException(), isNull);

    await releaseIdleTimers(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('Sidekick scrolls up across the thread when both panes close', (
    tester,
  ) async {
    silenceUnrelatedPlugins(tester);
    tester.view.physicalSize = const Size(2560, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ScrollableState transcript = await mountRealScreenThread(
      tester,
      FakeDisk(),
    );
    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    final Finder right = find.byKey(const ValueKey<String>('desk-right-pane'));
    await shortcut(LogicalKeyboardKey.period);
    expect(right, findsOneWidget);
    await shortcut(LogicalKeyboardKey.keyB);
    await shortcut(LogicalKeyboardKey.period);
    expect(right, findsNothing);
    expect(
      find.byKey(const ValueKey<String>('desk-roster-rail')),
      findsOneWidget,
    );

    // Measure against the thread, so a list narrowed to the message column
    // would fail too. The left edge includes the rail and its hover card.
    final Rect pane = tester.getRect(find.byType(AgentsThreadView));
    for (final point in <Offset>[
      pane.center,
      pane.centerRight - const Offset(24, 0),
      pane.centerLeft + const Offset(kChatTurnRailColumnCentre, 0),
    ]) {
      final double start = transcript.position.pixels;
      await _wheel(tester, point, 30);
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        start - transcript.position.pixels,
        closeTo(530, 1),
        reason: 'wheel at $point in $pane',
      );
    }

    final Offset card = tester.getCenter(
      find.byKey(const ValueKey<String>('turn-rail-preview')),
    );
    final double before = transcript.position.pixels;
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(card);
    for (int i = 1; i <= 8; i++) {
      await pad.panZoomUpdate(card, pan: Offset(0, i * 8.0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pad.panZoomEnd();
    expect(before - transcript.position.pixels, closeTo(64, 1));

    // The pointer that just folded the right pane rests on the header's
    // toggle. The header floats over the transcript: a wheel there scrolls
    // the chat too, across its whole width (the "frozen" Sidekick).
    for (final point in <Offset>[
      pane.topRight + const Offset(-24, 24),
      pane.topCenter + const Offset(0, 24),
      pane.topLeft + const Offset(120, 24),
    ]) {
      final start = transcript.position.pixels;
      await _wheel(tester, point, 1);
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        start - transcript.position.pixels,
        closeTo(53, 1),
        reason: 'header at $point',
      );
    }

    // A wheel glide never makes the rows ignore the pointer: with it, the
    // whole chat stopped reacting to hover and clicks while it ran.
    final TestPointer probe = TestPointer(9, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(probe.hover(pane.center));
    await tester.sendEventToBinding(probe.scroll(const Offset(0, -120)));
    await tester.pump(const Duration(milliseconds: 16));
    final ScrollPosition glide = transcript.position;
    expect(glide.isScrollingNotifier.value, isTrue);
    expect(
      // ignore: invalid_use_of_protected_member
      glide.activity?.shouldIgnorePointer,
      isFalse,
    );
    for (int i = 0; i < 60 && glide.isScrollingNotifier.value; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(glide.isScrollingNotifier.value, isFalse);

    // Folding both sidebars puts the floating controls under the pointer
    // on a wide monitor. The controls must not swallow a wheel notch.
    for (final key in [
      'desktop-chat-input-area',
      'desktop-chat-scroll-to-bottom',
    ]) {
      final point = tester.getCenter(find.byKey(ValueKey<String>(key)));
      final start = transcript.position.pixels;
      await _wheel(tester, point, 1);
      await tester.pump(const Duration(milliseconds: 350));
      expect(start - transcript.position.pixels, closeTo(53, 1), reason: key);
    }

    await releaseIdleTimers(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  // At the owner's half-screen width the message rail shows only while both
  // sidebars are folded, and it asks for one more frame after each scroll
  // step. That frame ran the "stay at the bottom" jump, which still called
  // a list a few pixels up "at the bottom": small wheel steps never moved it.
  for (final double step in <double>[2, 5, 6.625, 10, 53]) {
    testWidgets('Sidekick leaves the bottom in ${step}px wheel steps, '
        'sidebars open or folded', (tester) async {
      silenceUnrelatedPlugins(tester);
      tester.view.physicalSize = const Size(1271, 1035);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ScrollableState transcript = await mountRealScreenThread(
        tester,
        FakeDisk(),
      );
      Future<void> shortcut(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        for (int i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      final Finder right = find.byKey(
        const ValueKey<String>('desk-right-pane'),
      );
      final Finder rail = find.byKey(
        const ValueKey<String>('desk-roster-rail'),
      );
      for (final (bool left, bool details) in <(bool, bool)>[
        (true, false),
        (false, true),
        (false, false),
      ]) {
        if (rail.evaluate().isEmpty != left) {
          await shortcut(LogicalKeyboardKey.keyB);
        }
        if (right.evaluate().isNotEmpty != details) {
          await shortcut(LogicalKeyboardKey.period);
        }
        final ScrollPosition position = transcript.position;
        position.jumpTo(position.maxScrollExtent);
        for (int i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final TestPointer mouse = TestPointer(11, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(
          mouse.hover(tester.getCenter(find.byType(AgentsThreadView))),
        );
        final double start = position.pixels;
        for (int i = 0; i < 12; i++) {
          await tester.sendEventToBinding(mouse.scroll(Offset(0, -step)));
          for (int f = 0; f < 6; f++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
        }
        for (int f = 0; f < 45; f++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(
          start - position.pixels,
          closeTo(12 * step, 1),
          reason: 'left sidebar open: $left, details open: $details',
        );
      }
      await releaseIdleTimers(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('a squeezed SidebarFrame keeps a right-docked pane in place '
      'while the sidebar folds', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget frame(bool expanded) => MaterialApp(
      home: SidebarFrame(
        expanded: expanded,
        panelWidth: 320,
        collapsedInset: 56,
        // As the Agents layout: the width the content ends up with.
        contentMinWidth: 1200 - (expanded ? 320 : 56),
        panel: const SizedBox.expand(),
        content: const Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(child: SizedBox()),
            SizedBox(key: ValueKey<String>('right-pane'), width: 360),
          ],
        ),
      ),
    );
    await tester.pumpWidget(frame(true));
    await tester.pumpAndSettle();
    final Finder pane = find.byKey(const ValueKey<String>('right-pane'));
    expect(tester.getRect(pane).right, closeTo(1200, 0.01));

    await tester.pumpWidget(frame(false));
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      // Every frame of the fold: the pane stays docked at the right edge.
      expect(tester.getRect(pane).left, closeTo(1200 - 360, 0.01));
    }
    await tester.pumpAndSettle();
    expect(tester.getRect(pane).left, closeTo(1200 - 360, 0.01));
  });
}

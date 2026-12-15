// The desktop sidebar's open and close is ONE mechanism: SidebarFrame.
//
// The Chats half (RootWrapperDesktop) and the Agents half (the roster in
// MessengerShell) both draw their sidebar through it, so both glide the same
// way: 300 ms, easeInOutCubic, the panel fading at its full width while the
// content's left edge moves with it. Halfway through, the content stands
// between its folded and its open place, never at one of the two ends.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/app/shell/messenger_shell.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/app/shell/root_wrapper_desktop.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_desktop.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/rooms/room_source.dart';
import 'package:chuk_chat/features/agents/roster/roster_pins.dart';
import 'package:chuk_chat/app/shell/app_mode_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/core/notifications/notification_router.dart';
import 'package:chuk_chat/shared/components/sidebar_frame.dart';
import 'package:chuk_chat/features/agents/widgets/agent_roster_view.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_metrics.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';

import '../helpers/icon_finder.dart';
import '../support/fake_relay_controller.dart';
import '../support/shell_config.dart';
import '../support/test_app.dart';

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

const Duration _half = Duration(milliseconds: 150);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          (_) async => null,
        );
    ChatStorageState.chatsById.clear();
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    RosterPins.instance.reset();
  });
  tearDown(() {
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    NotificationRouter.instance.reset();
    RosterPins.instance.reset();
  });

  void window(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> drain(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }

  test('one duration and one curve for every sidebar', () {
    expect(SidebarFrame.duration, const Duration(milliseconds: 300));
    expect(SidebarFrame.curve, Curves.easeInOutCubic);
  });

  testWidgets('the frame glides the content and fades the panel', (
    tester,
  ) async {
    window(tester, const Size(1000, 600));
    Widget frame(bool expanded) => MaterialApp(
      home: SidebarFrame(
        expanded: expanded,
        panelWidth: 300,
        collapsedInset: 50,
        panel: const ColoredBox(
          key: ValueKey<String>('panel'),
          color: Colors.black,
        ),
        content: const ColoredBox(
          key: ValueKey<String>('content'),
          color: Colors.white,
        ),
      ),
    );
    final Finder content = find.byKey(const ValueKey<String>('content'));
    final Finder panel = find.byKey(const ValueKey<String>('panel'));

    await tester.pumpWidget(frame(false));
    // Built on the first open, not before.
    expect(panel, findsNothing);
    expect(tester.getRect(content).left, 50);

    await tester.pumpWidget(frame(true));
    await tester.pump(_half);
    final double mid = tester.getRect(content).left;
    expect(mid, greaterThan(50));
    expect(mid, lessThan(300));
    // easeInOutCubic is symmetric: halfway in time is about halfway in
    // place (within 5 % of the travel: the first frame takes a tick).
    expect(mid, closeTo(175, 12.5));
    final FadeTransition fade = tester.widget<FadeTransition>(
      find.ancestor(of: panel, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, closeTo(0.5, 0.05));
    expect(tester.getRect(panel).width, 300);

    await tester.pumpAndSettle();
    expect(tester.getRect(content).left, 300);

    await tester.pumpWidget(frame(false));
    await tester.pump(_half);
    expect(tester.getRect(content).left, closeTo(175, 12.5));
    // Still on stage while it fades out.
    expect(panel, findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.getRect(content).left, 50);
    // Off stage once the close has run, but kept mounted.
    expect(panel, findsNothing);
    expect(
      find.byKey(const ValueKey<String>('panel'), skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('Chats: the sidebar opens and closes through SidebarFrame', (
    tester,
  ) async {
    window(tester, const Size(1200, 800));
    await tester.pumpWidget(
      testApp(RootWrapperDesktop(config: testShellConfig())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(SidebarFrame), findsOneWidget);
    double chatLeft() => tester.getRect(find.byType(ChukChatUIDesktop)).left;
    expect(chatLeft(), 0);

    await tester.tap(findIcon(Icons.menu_rounded).first);
    await tester.pump();
    await tester.pump(_half);
    // The panel is the frame's.
    expect(
      find.descendant(
        of: find.byType(SidebarFrame),
        matching: find.byType(SidebarDesktop),
      ),
      findsOneWidget,
    );
    expect(chatLeft(), greaterThan(0));
    expect(chatLeft(), lessThan(kDesktopSidebarWidth));
    expect(chatLeft(), closeTo(kDesktopSidebarWidth / 2, 16));

    await tester.pump(const Duration(milliseconds: 400));
    expect(chatLeft(), kDesktopSidebarWidth);

    await tester.tap(findIcon(Icons.menu_rounded).first);
    await tester.pump();
    await tester.pump(_half);
    expect(chatLeft(), closeTo(kDesktopSidebarWidth / 2, 16));
    await tester.pump(const Duration(milliseconds: 400));
    expect(chatLeft(), 0);
    expect(tester.takeException(), isNull);
    await drain(tester);
  });

  testWidgets('Agents: the roster folds and opens through SidebarFrame, '
      'with the same glide', (tester) async {
    window(tester, const Size(1400, 900));
    final LocalAgentRosterSource roster = LocalAgentRosterSource()
      ..addAgent(name: 'amber')
      ..addAgent(name: 'cobalt');
    await tester.pumpWidget(
      testApp(
        MessengerShell(
          appMode: AppModeService(initial: AppMode.agents)
            ..show(AppMode.agents),
          relayControllerBuilder: () async => FakeRelayController(),
          sessionSource: const _Session(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          roomSource: LocalRoomSource(),
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    expect(find.byType(SidebarFrame), findsOneWidget);
    // The open roster is the frame's panel.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('sidebar-frame-panel')),
        matching: find.byType(AgentRosterView),
      ),
      findsOneWidget,
    );
    double threadLeft() => tester.getRect(find.byType(AgentsThreadView)).left;
    expect(threadLeft(), kDeskRosterWidth);
    const double middle =
        kDeskRailWidth + (kDeskRosterWidth - kDeskRailWidth) / 2;

    Future<void> ctrlB() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    // Fold: the thread glides left, it does not jump.
    await ctrlB();
    await tester.pump();
    await tester.pump(_half);
    expect(threadLeft(), lessThan(kDeskRosterWidth));
    expect(threadLeft(), greaterThan(kDeskRailWidth));
    expect(threadLeft(), closeTo(middle, 13.2));
    await tester.pumpAndSettle();
    expect(threadLeft(), kDeskRailWidth);

    // Open again: the same glide back.
    await ctrlB();
    await tester.pump();
    await tester.pump(_half);
    expect(threadLeft(), closeTo(middle, 13.2));
    await tester.pumpAndSettle();
    expect(threadLeft(), kDeskRosterWidth);
    expect(tester.takeException(), isNull);
  });
}

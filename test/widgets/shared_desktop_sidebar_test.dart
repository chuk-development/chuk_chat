// CHAT-262: the desktop sidebar has ONE open/closed state for both halves
// of the Agents build. Opened in Chats, the Agents roster is open after the
// switch; folded in Agents, chuk's Chats sidebar is folded after the switch.
// The half switched to is already in place on its first frame (no glide),
// and the value survives a restart.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/app/shell/messenger_shell.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/rooms/room_source.dart';
import 'package:chuk_chat/features/agents/roster/roster_pins.dart';
import 'package:chuk_chat/app/shell/app_mode_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/sidebar/desktop_sidebar_state.dart';
import 'package:chuk_chat/core/notifications/notification_router.dart';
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

  group('DesktopSidebarState', () {
    test('starts open, toggles, and stores the value', () async {
      final DesktopSidebarState state = DesktopSidebarState();
      addTearDown(state.dispose);
      expect(state.value, DesktopSidebarState.defaultExpanded);
      state.setExpanded(false);
      await Future<void>.delayed(Duration.zero);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(DesktopSidebarState.prefsKey), isFalse);

      // A restart reads it back.
      final DesktopSidebarState next = DesktopSidebarState();
      addTearDown(next.dispose);
      await next.load();
      expect(next.value, isFalse);
    });

    test("takes the Agents roster's old collapsed entry once", () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        DesktopSidebarState.legacyAgentsPanesKey: '{"collapsed":true}',
      });
      final DesktopSidebarState state = DesktopSidebarState();
      addTearDown(state.dispose);
      await state.load();
      expect(state.value, isFalse);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(DesktopSidebarState.prefsKey), isFalse);
    });

    test('a change before the load finishes wins', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        DesktopSidebarState.prefsKey: false,
      });
      final DesktopSidebarState state = DesktopSidebarState();
      addTearDown(state.dispose);
      final Future<void> loading = state.load();
      state.setExpanded(true);
      await loading;
      expect(state.value, isTrue);
    });
  });

  group('Chats and Agents share one sidebar', () {
    // The Agents build: chuk's chat screens mount in both halves.
    setUp(() => debugAgentsChatCoreOverride = true);
    tearDown(() => debugAgentsChatCoreOverride = null);

    void window(WidgetTester tester) {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<AppModeService> pumpShell(
      WidgetTester tester, {
      AppMode initial = AppMode.chats,
    }) async {
      final AppModeService mode = AppModeService(initial: initial)
        ..show(initial);
      final LocalAgentRosterSource roster = LocalAgentRosterSource()
        ..addAgent(name: 'amber');
      await tester.pumpWidget(
        testApp(
          MessengerShell(
            appMode: mode,
            shellConfig: testShellConfig(),
            relayControllerBuilder: () async => FakeRelayController(),
            sessionSource: const _Session(),
            pairingStore: AgentsPairingStore(backend: _MemoryStore()),
            rosterSource: roster,
            roomSource: LocalRoomSource(),
            onSignOut: () {},
          ),
        ),
      );
      // The stored state loads after the first frame; let its glide run.
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 10));
      });
      return mode;
    }

    double chatLeft(WidgetTester tester) =>
        tester.getRect(find.byType(ChukChatUIDesktop)).left;
    double threadLeft(WidgetTester tester) =>
        tester.getRect(find.byType(AgentsThreadView)).left;

    Future<void> ctrlB(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    testWidgets('expanded in Chats: Sidekicks is expanded after the switch, '
        'with no glide', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        DesktopSidebarState.prefsKey: false,
      });
      window(tester);
      final AppModeService mode = await pumpShell(tester);

      // Fresh start, folded in Chats.
      expect(chatLeft(tester), 0);
      await tester.tap(findIcon(Icons.menu_rounded).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(chatLeft(tester), kDesktopSidebarWidth);

      mode.show(AppMode.agents);
      await tester.pump();
      // Already open on the first frame: the roster did not glide.
      expect(threadLeft(tester), kDeskRosterWidth);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a switch right after the toggle shows the other half in '
        'place, not mid-glide', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        DesktopSidebarState.prefsKey: false,
      });
      window(tester);
      final AppModeService mode = await pumpShell(tester);
      expect(chatLeft(tester), 0);

      await tester.tap(findIcon(Icons.menu_rounded).first);
      await tester.pump();
      mode.show(AppMode.agents);
      await tester.pump();
      expect(threadLeft(tester), kDeskRosterWidth);
      expect(tester.takeException(), isNull);
    });

    testWidgets('folded in Sidekicks and switched at once: Chats shows '
        'folded, not mid-glide', (tester) async {
      window(tester);
      final AppModeService mode = await pumpShell(
        tester,
        initial: AppMode.agents,
      );
      // Chats has been shown once, so its sidebar frame is mounted.
      mode.show(AppMode.chats);
      await tester.pump();
      expect(chatLeft(tester), kDesktopSidebarWidth);
      mode.show(AppMode.agents);
      await tester.pump();

      await ctrlB(tester);
      await tester.pump();
      mode.show(AppMode.chats);
      await tester.pump();
      expect(chatLeft(tester), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('collapsed in Sidekicks: Chats is collapsed after the switch', (
      tester,
    ) async {
      window(tester);
      final AppModeService mode = await pumpShell(
        tester,
        initial: AppMode.agents,
      );

      // The default is open, in both halves.
      expect(threadLeft(tester), kDeskRosterWidth);
      await ctrlB(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(threadLeft(tester), kDeskRailWidth);

      mode.show(AppMode.chats);
      await tester.pump();
      await tester.pump();
      expect(chatLeft(tester), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the state survives a restart', (tester) async {
      window(tester);
      final AppModeService mode = await pumpShell(tester);
      // Open by default: fold it in Chats.
      expect(chatLeft(tester), kDesktopSidebarWidth);
      await tester.tap(findIcon(Icons.menu_rounded).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(chatLeft(tester), 0);
      mode.show(AppMode.chats);

      // Restart: a new shell reads the stored value.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      final AppModeService again = await pumpShell(
        tester,
        initial: AppMode.agents,
      );
      expect(threadLeft(tester), kDeskRailWidth);
      again.show(AppMode.chats);
      await tester.pump();
      await tester.pump();
      expect(chatLeft(tester), 0);
      expect(tester.takeException(), isNull);
    });
  });
}

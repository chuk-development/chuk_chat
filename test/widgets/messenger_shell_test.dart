import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chuk_chat/features/settings/widgets/settings_surface.dart';

import 'package:chuk_chat/app/shell/app_mode_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

import '../support/icon_finder.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/thread/agents_status_panel.dart';
import 'package:chuk_chat/app/shell/messenger_shell.dart';
import 'package:chuk_chat/features/agents/screens/mobile_agents_settings_page.dart';
import 'package:chuk_chat/features/agents/screens/agent_host_activity_page.dart';
import 'package:chuk_chat/features/agents/screens/agent_profile_edit_page.dart';
import 'package:chuk_chat/features/automations/screens/automations_page.dart';
import 'package:chuk_chat/features/chat/documents/chat_documents_panel.dart';
import 'package:chuk_chat/features/agents/models/agents_agent.dart'
    show AgentActivity;
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/agents/rooms/room_create_sheet.dart';
import 'package:chuk_chat/features/agents/rooms/room_details_panel.dart';
import 'package:chuk_chat/features/agents/roster/agent_profile_store.dart';
import 'package:chuk_chat/features/agents/roster/agent_templates.dart';
import 'package:chuk_chat/features/agents/widgets/agent_template_picker.dart';
import 'package:chuk_chat/features/agents/rooms/room_list_view.dart';
import 'package:chuk_chat/features/agents/rooms/room_thread_view.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/roster/agent_control_source.dart';
import 'package:chuk_chat/features/agents/thread/agent_read_marks.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/browser/browser_presence.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/widgets/agent_roster_view.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/browser/browser_view_page.dart';
import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/features/agents/rooms/room_source.dart';
import 'package:chuk_chat/core/notifications/notification_router.dart';
import 'package:chuk_chat/features/agents/mobile/mobile_agent_list.dart';
import 'package:chuk_chat/features/chat/screens/mobile_chat_chrome.dart';
import 'package:chuk_chat/app/shell/app_mode_switch.dart';
import 'package:chuk_chat/features/chat/screens/chat_title_strip.dart';
import 'package:chuk_chat/features/chat/composer/mobile_home_composer.dart';
import 'package:chuk_chat/features/media/screens/mobile_media_page.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_composer.dart';
import 'package:chuk_chat/features/agents/services/main_agent_launcher.dart';
import 'package:chuk_chat/features/agents/roster/roster_pins.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_top_bar.dart';
import 'package:chuk_chat/features/chat/screens/swipe_chat_pager.dart';
import 'package:chuk_chat/features/settings/screens/settings_page.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_header.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_metrics.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/shared/icons/brand_wordmark.dart';

import '../perf/perf_support.dart' show silenceUnrelatedPlugins;
import '../support/test_app.dart';
import '../platform_specific/mobile/mobile_support.dart' show findId;

class _MemoryStore implements AgentsSecureKeyValueStore {
  final Map<String, String> map = <String, String>{};

  @override
  Future<String?> read(String key) async => map[key];

  @override
  Future<void> write(String key, String value) async => map[key] = value;

  @override
  Future<void> delete(String key) async => map.remove(key);
}

/// A controller the test drives: it can report itself paired, and it records
/// which session key each task went to.
class _FakeRelayController implements AgentsRelayController {
  final ValueNotifier<AgentsRelayState> _state =
      ValueNotifier<AgentsRelayState>(
        const AgentsRelayState(phase: AgentsRelayPhase.idle),
      );
  final StreamController<AgentsRelayInbound> _inbound =
      StreamController<AgentsRelayInbound>.broadcast();

  final List<String> sessionKeys = <String>[];

  @override
  ValueListenable<AgentsRelayState> get state => _state;

  @override
  Stream<AgentsRelayInbound> get inbound => _inbound.stream;

  @override
  Future<void> connect({
    required Uri hostUrl,
    required String pairingCode,
  }) async {}

  @override
  Future<void> reconnect({
    required Uri hostUrl,
    required AgentsStoredPairing pairing,
  }) async {
    pair();
  }

  @override
  AgentsStoredPairing? get establishedTrust => null;

  @override
  Future<void> provisionAccount(AccountSession session) async {}

  @override
  Future<void> sendTask(
    String prompt, {
    String sessionKey = 'default',
    String? modelId,
    String? providerSlug,
    String? reasoningEffort,
    bool debug = false,
    bool regenerate = false,
    String? taskId,
    bool budgetOverride = false,
    List<String> attachments = const <String>[],
  }) async => sessionKeys.add(sessionKey);

  final List<(String, String)> roomTasks = <(String, String)>[];
  final List<String> createdRooms = <String>[];
  final List<bool> createdRoomPolicies = <bool>[];
  final List<(String, bool)> agentToAgentSets = <(String, bool)>[];

  @override
  Future<void> createRoom(
    String roomId,
    String name,
    List<Map<String, String>> members, {
    bool agentToAgent = true,
    Map<String, Object?> settings = const <String, Object?>{},
  }) async {
    createdRooms.add(roomId);
    createdRoomPolicies.add(agentToAgent);
    createdRoomSettings.add(settings);
  }

  final List<Map<String, Object?>> createdRoomSettings =
      <Map<String, Object?>>[];
  final List<(String, Map<String, Object?>)> roomSettings =
      <(String, Map<String, Object?>)>[];
  int roomListRequests = 0;
  final List<String> stoppedRooms = <String>[];

  @override
  Future<void> setRoomAgentToAgent(String roomId, bool enabled) async =>
      agentToAgentSets.add((roomId, enabled));

  @override
  Future<void> setRoomSettings(
    String roomId,
    Map<String, Object?> settings,
  ) async => roomSettings.add((roomId, settings));

  @override
  Future<void> requestRoomList() async => roomListRequests++;

  @override
  Future<void> stopRoom(String roomId) async => stoppedRooms.add(roomId);

  @override
  Future<void> sendRoomTask(String roomId, String message) async =>
      roomTasks.add((roomId, message));

  final List<String> historyRequests = <String>[];
  final List<String> deletedRooms = <String>[];

  @override
  Future<void> requestRoomHistory(String roomId) async =>
      historyRequests.add(roomId);

  @override
  Future<void> deleteRoom(String roomId) async => deletedRooms.add(roomId);

  final List<(String, String)> renamedRooms = <(String, String)>[];

  @override
  Future<void> renameRoom(String roomId, String name) async =>
      renamedRooms.add((roomId, name));

  final List<(String, String)> createdAgents = <(String, String)>[];
  final List<(String, String)> renamedAgents = <(String, String)>[];

  /// The `template` object of each `agent_create`, by agent id.
  final Map<String, Map<String, Object?>> createdTemplates =
      <String, Map<String, Object?>>{};

  @override
  Future<void> createAgent(
    String agentId,
    String name, {
    Map<String, Object?>? template,
  }) async {
    createdAgents.add((agentId, name));
    if (template != null) createdTemplates[agentId] = template;
  }

  @override
  Future<void> renameAgent(String agentId, String name) async =>
      renamedAgents.add((agentId, name));

  int agentListRequests = 0;

  @override
  Future<void> requestAgentList() async => agentListRequests++;

  final List<(String, String)> removedMembers = <(String, String)>[];

  @override
  Future<void> addRoomMember(
    String roomId,
    String agentId,
    String handle, {
    String? hostId,
  }) async {}

  @override
  Future<void> removeRoomMember(String roomId, String agentId) async =>
      removedMembers.add((roomId, agentId));

  @override
  Future<void> requestStop({String sessionKey = 'default'}) async {}

  @override
  Future<void> requestReplay({
    String sessionKey = 'default',
    int afterId = 0,
    int beforeId = 0,
    int limit = 0,
  }) async {}

  @override
  Future<void> sendRunAck(String runId) async {}

  @override
  Future<void> startBrowserView({String? sessionKey}) async {}

  @override
  Future<void> stopBrowserView() async {}

  @override
  Future<void> sendBrowserData(Uint8List bytes) async {}

  @override
  Future<void> sendApprovalDecision({
    required String approvalId,
    required bool approved,
    String? scope,
  }) async {}

  @override
  Future<void> sendSecrets({
    required Map<String, String> values,
    required int revision,
    String? requestId,
  }) async {}

  @override
  Future<void> dispose() async {
    if (!_inbound.isClosed) await _inbound.close();
    _state.dispose();
  }

  void pair() => _state.value = const AgentsRelayState(
    phase: AgentsRelayPhase.paired,
    peerDeviceId: 'cowork-host',
  );

  void emit(AgentsRelayInbound event) => _inbound.add(event);
}

class _FakeSessionSource implements AccountSessionSource {
  const _FakeSessionSource();

  @override
  AccountSession? current() => const AccountSession(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    userId: 'user-1',
  );

  @override
  Future<AccountSession?> refresh() async => current();
}

/// Pump a few frames without waiting for the tree to go quiet.
///
/// The imported chat screen keeps an animation running while a run is in
/// flight (the streaming indicator), so `pumpAndSettle` never returns once a
/// run is on the ledger. A bounded pump is what a test wants there anyway: it
/// asserts on a state, not on the end of every animation.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  // The relay link, the run ledger and the replay loader are process-wide
  // singletons; a test must not inherit the previous one's run.
  //
  // Preferences are process-wide too, and the roster is cached in them now
  // (`cowork_agent_roster_v1`, bead cowork-91pn): without this reset a shell
  // would start with the agents an earlier test created, which is exactly
  // the cold start the cache is for — and exactly what a test must not inherit.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
  });
  tearDown(() {
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    NotificationRouter.instance.reset();
  });

  /// How often the shell asked for a transport. The thread view builds its
  /// controller once per mount, so this is the mount count of the socket owner.
  int controllerBuilds = 0;
  setUp(() => controllerBuilds = 0);

  Future<(_FakeRelayController, LocalAgentRosterSource)> pumpShell(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    AgentsPairingStore? store,
    AgentControlSource? controlSource,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _FakeRelayController();
    final roster = LocalAgentRosterSource();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async {
            controllerBuilds++;
            return controller;
          },
          sessionSource: const _FakeSessionSource(),
          pairingStore: store ?? AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          controlSource: controlSource,
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The desktop roster is a docked pane now (docs/DESIGN.md §14.1): it is
    // open from the first frame, there is no hamburger to open it with.
    return (controller, roster);
  }

  /// The one thread view, wherever the layout put it. `skipOffstage: false`
  /// because chuk's compact mode and the phone inbox keep it mounted but off
  /// stage, and that is exactly what these tests assert.
  final Finder threadView = find.byType(AgentsThreadView, skipOffstage: false);

  /// Whether the one thread view is currently off stage (chuk's compact mode
  /// hides the chat under the open sidebar; it is never unmounted).
  bool threadOffstage(WidgetTester tester) {
    final offstage = find.ancestor(
      of: threadView,
      matching: find.byType(Offstage, skipOffstage: false),
    );
    return tester.widget<Offstage>(offstage.first).offstage;
  }

  /// Presses the primary modifier with [key] (Ctrl here; the tests run on
  /// Linux), optionally with Shift, and lets the layout settle.
  Future<void> sendShortcut(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  /// Opens Control Rooms from the roster: its card in the open pane, its
  /// icon in the folded rail. The thread header no longer carries it.
  Finder controlRoomsEntry() {
    final Finder rail = find.byTooltip('Groups');
    if (rail.evaluate().isNotEmpty) return rail;
    // The navigation card, not the lid of the roster's groups.
    return find.descendant(
      of: find.byType(SbNavCard),
      matching: find.text('Groups'),
    );
  }

  /// Runs one of the thread's actions: Control Rooms from the roster, the
  /// rest from the thread header's "…" menu.
  Future<void> tapThreadAction(WidgetTester tester, String label) async {
    if (label == 'Control Rooms') {
      await tester.tap(controlRoomsEntry());
      await tester.pumpAndSettle();
      return;
    }
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  /// Resizes the window and lets the layout settle.
  Future<void> resize(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    await tester.pumpAndSettle();
  }

  /// The conversation on stage on a phone: the thread view, not off stage
  /// behind Home.
  final Finder conversation = find.byType(AgentsThreadView);

  /// On a phone: a tap on the agent's name opens its settings page, the
  /// one place for everything about the agent. Then taps the row [label].
  /// 'Agent profile' is the page itself.
  Future<void> tapPhoneMenu(WidgetTester tester, String label) async {
    if (find.byType(MobileAgentsSettingsPage).evaluate().isEmpty) {
      await tester.tap(
        find.byKey(const ValueKey<String>('phone-agents-strip')),
      );
      await tester.pumpAndSettle();
    }
    if (label == 'Agent profile') return;
    final Finder row = find.descendant(
      of: find.byType(MobileAgentsSettingsPage),
      matching: find.text(label),
    );
    final Finder advanced = find.byKey(
      const ValueKey<String>('settings_Advanced'),
    );
    if (row.evaluate().isEmpty && advanced.evaluate().isNotEmpty) {
      // The rarely used rows are folded behind Advanced. Into the middle:
      // at the bottom edge the page's bottom chrome covers it.
      await Scrollable.ensureVisible(tester.element(advanced), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(advanced);
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find
          .descendant(
            of: find.byType(MobileAgentsSettingsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
    'a wide window docks the roster beside the thread, with no floating chrome',
    (tester) async {
      await pumpShell(tester);

      // chuk's desktop with agents in it: the roster is chuk's sidebar,
      // docked from the first frame, with chuk's menu button folding it.
      expect(find.byType(AgentRosterView), findsOneWidget);
      expect(find.byType(AgentsThreadView), findsOneWidget);
      expect(threadOffstage(tester), isFalse);
      expect(find.byType(BrandWordmark), findsOneWidget);
      expect(find.text('No agents yet.'), findsOneWidget);
      expect(findIcon(Icons.menu_rounded), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      // The roster sits left of the thread, side by side.
      final Rect roster = tester.getRect(find.byType(AgentRosterView));
      final Rect thread = tester.getRect(find.byType(AgentsThreadView));
      expect(roster.width, kDesktopSidebarWidth);
      expect(thread.left, roster.right);
      expect(thread.right, 1200);
      // Nothing sits on top of the chat: the connection is not the user's job.
      expect(find.textContaining('Connected to'), findsNothing);
      expect(findIcon(Icons.link_off), findsNothing);
    },
  );

  testWidgets('the thread header: the agent on the left, one sidebar chip on '
      'the right; screen, files, model and the actions are in the sidebar', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();

    final Finder header = find.byType(AgentsThreadHeader);
    // The agent: face, name and status, at the left of the header.
    final String name = roster.agents.single.name;
    expect(
      find.descendant(of: header, matching: find.byType(AgentChromePill)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text(name)),
      findsOneWidget,
    );
    // One chip on the right: the sidebar, the counterpart of the menu
    // button. No Documents, Screen or "…" up here any more.
    expect(
      find.descendant(of: header, matching: find.byType(ChromeChip)),
      findsOneWidget,
    );
    for (final String tooltip in <String>[
      'Documents',
      'No screen open right now',
      'More actions',
    ]) {
      expect(find.byTooltip(tooltip), findsNothing, reason: tooltip);
    }
    expect(
      tester.getSize(
        find.descendant(of: header, matching: find.byType(ChromeChip)),
      ),
      const Size(48, 48),
    );
    // Control Rooms is the roster's, not the header's.
    expect(
      find.descendant(of: header, matching: find.byTooltip('Groups')),
      findsNothing,
    );
    // The header has a band: the page colour behind the row and a fade.
    expect(tester.getSize(header).height, AgentsThreadHeader.height);
    // The rest is in the sidebar.
    await tester.tap(find.byTooltip('Show details'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('details-screen')),
      findsOneWidget,
    );
    // The model is in the settings, under "Advanced" (CHAT-152).
    expect(find.byKey(const ValueKey<String>('details-model')), findsNothing);
    expect(find.byKey(const ValueKey<String>('details-files')), findsOneWidget);
    expect(find.text('Copy full chat'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    // The pane's pages use the settings header (FloatingAppBar); the thread
    // header has no Material AppBar.
    expect(
      find.descendant(of: header, matching: find.byType(AppBar)),
      findsNothing,
    );
    // The composer's "More models" way out is wired.
    final view = tester.widget<AgentsThreadView>(find.byType(AgentsThreadView));
    expect(view.onOpenModelScreen, isNotNull);
    expect(roster.agents.single.onHost, isTrue);
  });

  testWidgets('Ctrl+B folds the roster to the rail of faces and back', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();
    final String agentId = roster.agents.single.id;
    expect(find.byType(BrandWordmark).hitTestable(), findsOneWidget);

    await sendShortcut(tester, LogicalKeyboardKey.keyB);

    // The rail: 56 px of faces, no wordmark, the thread keeps its place.
    expect(find.byType(BrandWordmark), findsNothing);
    expect(tester.getSize(find.byType(AgentRosterView)).width, kDeskRailWidth);
    expect(find.byKey(ValueKey<String>('rail-agent-$agentId')), findsOneWidget);
    expect(find.byTooltip('Expand sidebar (Ctrl+B)'), findsOneWidget);
    expect(threadOffstage(tester), isFalse);

    // The rail's own button unfolds it again.
    await tester.tap(find.byTooltip('Expand sidebar (Ctrl+B)'));
    await tester.pumpAndSettle();
    expect(find.byType(BrandWordmark).hitTestable(), findsOneWidget);
    expect(
      tester.getSize(find.byType(AgentRosterView)).width,
      kDesktopSidebarWidth,
    );
  });

  testWidgets(
    "the agent's screen unlocks in the sidebar only once it opened one, "
    'and opens as a full-screen route',
    (tester) async {
      final (controller, roster) = await pumpShell(tester);
      controller.pair();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show details'));
      await tester.pumpAndSettle();
      expect(roster.agents.single.name, isNotEmpty);
      final Finder box = find.byKey(const ValueKey<String>('details-screen'));
      // A live box says "Open screen"; a parked one is only the glyph.
      final Finder live = find.descendant(
        of: box,
        matching: find.text('Open screen'),
      );
      final Finder parked = box;
      expect(live, findsNothing);
      expect(parked, findsOneWidget);

      // History must not expose a stale browser. Explicit VNC capability does.
      controller.emit(
        const AgentsRelayTool(
          'mcp__playwright__browser_navigate',
          status: 'completed',
          replay: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(live, findsNothing);
      controller.emit(
        const AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
      );
      await tester.pumpAndSettle();
      expect(live, findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('details-screen')));
      // Not pumpAndSettle: the page's spinner animates until the executor's
      // `started` event, which this test never sends.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // The frame fills the route immediately, with a direct close control.
      expect(find.byType(BrowserViewPage), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Agent browser'), findsNothing);
      expect(
        find.byKey(const Key('browser_view_exit_fullscreen')),
        findsOneWidget,
      );
      final route = ModalRoute.of(tester.element(find.byType(BrowserViewPage)));
      expect((route as MaterialPageRoute).fullscreenDialog, isTrue);

      // A full-screen dialog closes with an X, not a back arrow.
      await tester.tap(find.byKey(const Key('browser_view_close')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BrowserViewPage), findsNothing);

      // Finishing the run leaves the screen there: the agent ends its turn
      // with "the browser is open, you can take it over", and that is the
      // moment the user reaches for it (bead cowork-tf1u).
      controller.emit(const AgentsRelayDone());
      await tester.pumpAndSettle();
      expect(live, findsOneWidget);

      // Only a close for the selected thread can park its screen.
      void closeBrowser(String sessionKey) => controller.emit(
        AgentsRelayRunState(
          sessionKey: sessionKey,
          state: 'idle',
          browserOpen: false,
          vncAvailable: false,
        ),
      );
      closeBrowser('another-thread');
      await tester.pumpAndSettle();
      expect(live, findsOneWidget);

      closeBrowser(roster.agents.single.threads.single.key);
      await tester.pumpAndSettle();
      expect(live, findsNothing);
      expect(parked, findsOneWidget);
    },
  );

  testWidgets('one socket across a wide, tablet and phone resize', (
    tester,
  ) async {
    final (controller, _) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();
    expect(controllerBuilds, 1);

    // The thread view moves between chuk\'s desktop stack and the phone layer;
    // it is never rebuilt, so the transport is built exactly once.
    await resize(tester, const Size(660, 900));
    expect(threadView, findsOneWidget);
    await resize(tester, const Size(420, 900));
    expect(threadView, findsOneWidget);
    await resize(tester, const Size(1200, 800));
    expect(threadView, findsOneWidget);
    expect(controllerBuilds, 1);
  });

  testWidgets('Android: a tablet keeps the wide layout in both orientations, '
      'a phone keeps the phone layout in landscape (CHAT-150)', (tester) async {
    // The chat screen's recorder asks a plugin; a shot runs real async.
    silenceUnrelatedPlugins(tester);
    final (controller, _) = await pumpShell(
      tester,
      size: const Size(1280, 800),
    );
    controller.pair();
    await tester.pumpAndSettle();
    // CHUK_TABLET_SHOT=<dir> also writes a PNG of each tablet layout.
    final String shotDir = Platform.environment['CHUK_TABLET_SHOT'] ?? '';
    Future<void> shot(String name) async {
      if (shotDir.isEmpty) return;
      final Element shell = find.byType(MessengerShell).evaluate().single;
      await tester.runAsync(() async {
        final ui.Image image = await captureImage(shell);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) return;
        await File('$shotDir/$name.png')
            .writeAsBytes(data.buffer.asUint8List());
      });
    }

    const Key pager = ValueKey<String>('phone-agents-pager');
    expect(find.byType(AgentRosterView), findsOneWidget);
    expect(find.byKey(pager), findsNothing);
    await shot('agents_landscape');

    // Tablet portrait (800 dp wide): still the wide layout, same socket.
    await resize(tester, const Size(800, 1280));
    expect(find.byType(AgentRosterView), findsOneWidget);
    expect(find.byKey(pager), findsNothing);
    await shot('agents_portrait');

    // A phone in landscape: 844 dp wide, but its shortest side is 390 dp.
    await resize(tester, const Size(844, 390));
    expect(find.byKey(pager, skipOffstage: false), findsOneWidget);
    await resize(tester, const Size(390, 844));
    expect(find.byKey(pager, skipOffstage: false), findsOneWidget);

    await resize(tester, const Size(1280, 800));
    expect(find.byKey(pager), findsNothing);
    expect(threadView, findsOneWidget);
    expect(controllerBuilds, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a tapped notification selects the thread it names (WS-7)', (
    tester,
  ) async {
    // Two agents; the host's thread is selected on pairing, the other one
    // is what the toast names.
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();
    final other = roster.addAgent(name: 'jade-heron');
    await tester.pumpAndSettle();
    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      roster.agents.first.threads.single.key,
    );

    NotificationRouter.instance.open(
      NotificationTarget(sessionKey: other.threads.single.key),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      other.threads.single.key,
    );
    // Taken, not left pending: a second shell would not re-open it.
    expect(NotificationRouter.instance.pending.value, isNull);

    // Re-pairing must not create a new chat or switch back to the host agent.
    controller.pair();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      other.threads.single.key,
    );
    expect(roster.byId(other.id)?.threads, hasLength(1));
  });

  testWidgets(
    'a tap that lands before its thread is listed opens it once it is',
    (tester) async {
      // Bead chuk_chat-kl8x: a cold start from the toast reaches the router
      // before the roster has the agent. The tap used to be taken and
      // dropped; now it waits for the roster.
      final bool wasAgents = ChatOrigin.agentsEnabled;
      ChatOrigin.agentsEnabled = true;
      addTearDown(() => ChatOrigin.agentsEnabled = wasAgents);
      final (controller, roster) = await pumpShell(tester);
      controller.pair();
      await tester.pumpAndSettle();
      const String key = 'host:late-host';

      NotificationRouter.instance.open(
        const NotificationTarget(sessionKey: key),
      );
      await tester.pumpAndSettle();
      expect(NotificationRouter.instance.pending.value?.sessionKey, key);

      final late = roster.ensureHostAgent('late-host', label: 'Late host');
      await tester.pumpAndSettle();

      expect(tester.widget<AgentsThreadView>(threadView).threadKey, key);
      expect(late.threads.single.key, key);
      expect(NotificationRouter.instance.pending.value, isNull);
      // The Agents build arms its own timers; let them run out.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    },
  );

  testWidgets(
    'a tap whose thread is never listed is dropped after the expiry',
    (tester) async {
      // A pending tap must not open a thread out of nowhere much later.
      final bool wasAgents = ChatOrigin.agentsEnabled;
      ChatOrigin.agentsEnabled = true;
      addTearDown(() => ChatOrigin.agentsEnabled = wasAgents);
      final (controller, roster) = await pumpShell(tester);
      controller.pair();
      await tester.pumpAndSettle();
      const String key = 'host:gone-host';

      NotificationRouter.instance.open(
        const NotificationTarget(sessionKey: key),
      );
      await tester.pumpAndSettle();
      expect(NotificationRouter.instance.pending.value?.sessionKey, key);

      await tester.pump(
        AgentsShellHost.pendingNotificationTapExpiry -
            const Duration(seconds: 1),
      );
      expect(
        NotificationRouter.instance.pending.value?.sessionKey,
        key,
        reason: 'still waiting inside the window',
      );

      await tester.pump(const Duration(seconds: 2));
      expect(NotificationRouter.instance.pending.value, isNull);

      // The thread shows up later: nothing opens it any more.
      final String threadBefore = tester
          .widget<AgentsThreadView>(threadView)
          .threadKey;
      roster.ensureHostAgent('gone-host', label: 'Gone host');
      await tester.pumpAndSettle();
      expect(
        tester.widget<AgentsThreadView>(threadView).threadKey,
        threadBefore,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    },
  );

  testWidgets('Control Rooms opens in the right pane and closes again', (
    tester,
  ) async {
    await pumpShell(tester);

    await tester.tap(controlRoomsEntry());
    await tester.pumpAndSettle();

    expect(find.byType(RoomListView), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    // The chat stays mounted next to the pane, which pushes it.
    expect(find.byType(AgentsThreadView), findsOneWidget);
    expect(threadOffstage(tester), isFalse);
    final Rect pane = tester.getRect(
      find.byKey(const ValueKey<String>('desk-right-pane')),
    );
    expect(
      tester.getRect(find.byType(AgentsThreadView)).right,
      lessThanOrEqualTo(pane.left),
    );

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(RoomListView), findsNothing);
  });

  testWidgets('legacy cached sessions are preserved without a history picker', (
    tester,
  ) async {
    ChatStorageState.chatsById['default'] = StoredChat.forSidebar(
      id: 'default',
      createdAt: DateTime(2026, 8, 12),
      isStarred: false,
      title: 'Earlier conversation',
    );
    addTearDown(() => ChatStorageState.chatsById.clear());
    final (controller, _) = await pumpShell(tester);
    expect(find.text('Earlier conversation'), findsNothing);
    expect(find.text('Chat history'), findsNothing);
    controller.pair();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      'host:cowork-host',
    );
    expect(ChatStorageState.chatsById.containsKey('default'), isTrue);
    await resize(tester, const Size(420, 900));
    expect(find.text('Earlier conversation'), findsNothing);
    expect(find.text('Chat history'), findsNothing);
  });

  testWidgets('unknown notification cannot open a subchat under an agent', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();
    final permanentKey = roster.agents.single.threads.single.key;
    NotificationRouter.instance.open(
      const NotificationTarget(sessionKey: 'unowned-legacy-session'),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<AgentsThreadView>(threadView).threadKey, permanentKey);

    // Even a stale callback with a valid agent but different session is refused.
    tester
        .widget<AgentRosterView>(find.byType(AgentRosterView))
        .onSelect(roster.agents.single.id, 'unowned-legacy-session');
    await tester.pumpAndSettle();
    expect(tester.widget<AgentsThreadView>(threadView).threadKey, permanentKey);
  });

  testWidgets('pairing lists the agent that really runs on the host', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);

    controller.pair();
    await tester.pumpAndSettle();

    // A name a person reads, not the host's raw device id; marked as living
    // there. The id keeps the device id.
    expect(find.text('Your computer'), findsWidgets);
    expect(find.text('cowork-host'), findsNothing);
    expect(roster.agents.single.id, 'host:cowork-host');
    expect(roster.agents.single.onHost, isTrue);
    // One permanent thread, keyed by the stable agent id.
    expect(roster.agents.single.threads, hasLength(1));
    expect(roster.agents.single.threads.single.key, roster.agents.single.id);
  });

  // ── templates ──
  testWidgets('New agent opens the template picker; Blank agent adds the '
      'agent, tells the host and opens the thread', (tester) async {
    final (controller, roster) = await pumpShell(tester);

    await sendShortcut(tester, LogicalKeyboardKey.keyN);
    // First the templates, with the blank agent on top.
    expect(find.byType(AgentTemplatePicker), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('tpl-blank')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('tpl-blank')));
    await tester.pumpAndSettle();

    final nameField = find.byKey(const ValueKey<String>('tpl-name'));
    expect(nameField, findsOneWidget);
    // The blank agent is pre-filled with a suggested adjective-noun name.
    expect(tester.widget<TextField>(nameField).controller!.text, isNotEmpty);

    await tester.enterText(nameField, '  Crypto Desk ');
    await tester.tap(find.byKey(const ValueKey<String>('tpl-create')));
    await tester.pumpAndSettle();

    expect(find.byType(AgentTemplatePicker), findsNothing);
    expect(roster.agents, hasLength(1));
    expect(roster.agents.single.name, 'Crypto Desk');
    // An app-created agent is never claimed to be installed on the host.
    expect(roster.agents.single.onHost, isFalse);
    // The host was told, so the name outlives this install; no template.
    expect(controller.createdAgents, [
      (roster.agents.single.id, 'Crypto Desk'),
    ]);
    expect(controller.createdTemplates, isEmpty);
    // Its thread is selected: the one thread view points at it, and the
    // roster lists it by name.
    final view = tester.widget<AgentsThreadView>(find.byType(AgentsThreadView));
    expect(view.threadKey, roster.agents.single.threads.single.key);
    expect(find.text('Crypto Desk'), findsWidgets);
    expect(controller.sessionKeys, isEmpty);
  });

  testWidgets('A template creates its agent with the persona on the wire, '
      'its face in the profile store and its name as the default', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);

    await sendShortcut(tester, LogicalKeyboardKey.keyN);
    await tester.tap(find.byKey(const ValueKey<String>('tpl-research')));
    await tester.pumpAndSettle();
    final nameField = find.byKey(const ValueKey<String>('tpl-name'));
    expect(
      tester.widget<TextField>(nameField).controller!.text,
      'Research assistant',
    );
    await tester.tap(find.byKey(const ValueKey<String>('tpl-create')));
    await tester.pumpAndSettle();

    final agent = roster.agents.single;
    expect(agent.name, 'Research assistant');
    // The name says the job already, so no role line repeats it.
    expect(agent.role, isNull);
    expect(controller.createdAgents, [(agent.id, 'Research assistant')]);
    final template = agentTemplateById('research')!;
    expect(controller.createdTemplates[agent.id], <String, Object?>{
      'id': 'research',
      'persona': template.persona,
    });
    final profile = AgentProfileStore.instance.profileOf(agent.id);
    expect(profile.colorValue, template.accent);
    expect(profile.shape, template.shape);
  });

  testWidgets('Cancel in the template picker adds nothing', (tester) async {
    final (controller, roster) = await pumpShell(tester);

    await sendShortcut(tester, LogicalKeyboardKey.keyN);
    await tester.tap(find.widgetWithText(ExpressiveButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(AgentTemplatePicker), findsNothing);
    expect(roster.agents, isEmpty);
    expect(controller.createdAgents, isEmpty);
  });
  // ── end templates ──

  testWidgets('Rename from the row menu renames locally and on the host', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);
    final agent = roster.addAgent(name: 'amber');
    await tester.pumpAndSettle();

    // A right click on the row opens its context menu (§14.3).
    await tester.tap(
      find.byKey(ValueKey<String>('agent-tile-${agent.id}')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    final nameField = find.descendant(
      of: find.byType(AgentNameDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(nameField).controller!.text, 'amber');
    await tester.enterText(nameField, 'Amber Desk');
    await tester.tap(find.widgetWithText(ExpressiveButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(roster.byId(agent.id)?.name, 'Amber Desk');
    // The id and the thread key are untouched: a name is a label.
    expect(roster.byId(agent.id)?.threads.single.key, agent.threads.single.key);
    expect(controller.renamedAgents, [(agent.id, 'Amber Desk')]);
    expect(find.text('Amber Desk'), findsWidgets);
  });

  testWidgets('phone chat renames the selected agent locally and on the host', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(
      tester,
      size: const Size(420, 900),
    );
    controller.pair();
    await tester.pumpAndSettle();
    final agent = roster.agents.single;
    expect(find.byTooltip('More'), findsNothing);
    await tapPhoneMenu(tester, 'Agent profile');
    await tester.pumpAndSettle();
    expect(find.byType(MobileAgentsSettingsPage), findsOneWidget);
    await tester.tap(find.byTooltip('Edit agent'));
    await tester.pumpAndSettle();
    final field = find
        .descendant(
          of: find.byType(AgentProfileEditPage),
          matching: find.byType(TextField),
        )
        .first;
    await tester.ensureVisible(field);
    await tester.enterText(field, '  Research Assistant  ');
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(roster.byId(agent.id)?.name, 'Research Assistant');
    expect(controller.renamedAgents, [(agent.id, 'Research Assistant')]);
    expect(roster.byId(agent.id)?.threads.single.key, agent.threads.single.key);
  });

  testWidgets('the host\'s agent_list names the host row, adds the agents '
      'it keeps and skips one deleted here', (tester) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();
    final hostId = roster.agents.single.id;
    // Pairing asks the host for its names once.
    expect(controller.agentListRequests, 1);
    final gone = roster.addAgent(name: 'gone-soon');
    await tester.pumpAndSettle();

    // Delete through the row menu, so the shell records the id.
    await tester.tap(
      find.byKey(ValueKey<String>('agent-tile-${gone.id}')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    // A delete asks first, in a centred dialog.
    expect(roster.byId(gone.id), isNotNull);
    await tester.tap(
      find.byKey(const ValueKey<String>('agents-confirm-button')),
    );
    await tester.pumpAndSettle();
    expect(roster.byId(gone.id), isNull);

    controller.emit(
      AgentsRelayAgentList(
        agents: [
          const AgentsHostAgentName(
            agentId: 'host:ignored',
            name: 'Laptop Bot',
            host: true,
          ),
          const AgentsHostAgentName(
            agentId: 'local:phone:2:7',
            name: 'From Phone',
          ),
          AgentsHostAgentName(agentId: gone.id, name: 'gone-soon'),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(roster.byId(hostId)?.name, 'Laptop Bot');
    expect(roster.byId('local:phone:2:7')?.name, 'From Phone');
    expect(roster.byId(gone.id), isNull);
    expect(find.text('Laptop Bot'), findsWidgets);
    expect(find.text('From Phone'), findsWidgets);
  });

  testWidgets('an agent the host lists as deleted leaves the roster', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();
    final hostId = roster.agents.single.id;
    final test = roster.addAgent(name: 'r2-p1');
    final keep = roster.addAgent(name: 'Mail');
    await tester.pumpAndSettle();

    controller.emit(
      AgentsRelayAgentList(
        agents: [AgentsHostAgentName(agentId: keep.id, name: 'Mail')],
        // The host agent can never be deleted; an unknown id is ignored.
        deleted: [test.id, hostId, 'local:never:9:9'],
      ),
    );
    await tester.pumpAndSettle();

    expect(roster.byId(test.id), isNull);
    expect(roster.byId(keep.id), isNotNull);
    expect(roster.byId(hostId), isNotNull);
    expect(find.text('r2-p1'), findsNothing);

    // A later list that names the deleted id again does not bring it back.
    controller.emit(
      AgentsRelayAgentList(
        agents: [AgentsHostAgentName(agentId: test.id, name: 'r2-p1')],
      ),
    );
    await tester.pumpAndSettle();
    expect(roster.byId(test.id), isNull);
  });

  test('agent_list reads the deleted ids and skips bad entries', () {
    final list = AgentsRelayAgentList.fromPayload(<String, dynamic>{
      'type': 'agent_list',
      'agents': <Object?>[],
      'deleted': <Object?>['local:a:1:1', '', 7, null, 'local:b:2:2'],
    });
    expect(list.deleted, ['local:a:1:1', 'local:b:2:2']);
    final old = AgentsRelayAgentList.fromPayload(<String, dynamic>{
      'type': 'agent_list',
      'agents': <Object?>[],
    });
    expect(old.deleted, isEmpty);
  });

  testWidgets('a host run of an app-made agent marks it as running on '
      'the host (bead chuk_chat-89vl)', (tester) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();
    final made = roster.addAgent(name: 'Wahlradar');
    await tester.pumpAndSettle();
    expect(roster.byId(made.id)?.runsOnHost, isFalse);

    // A replayed terminal is a run the host has stored for this thread.
    controller.emit(
      AgentsRelayDone(
        sessionKey: made.threads.single.key,
        finalAnswer: 'ok',
        replay: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(roster.byId(made.id)?.runsOnHost, isTrue);
    expect(roster.byId(made.id)?.onHost, isFalse);
  });

  testWidgets(
    'a screen nobody confirms goes back to parked before the user taps it',
    (tester) async {
      // Bead cowork-8ptj. The host pushes `opened` / `closed` once per change,
      // so a container, an MCP server or a Chromium that goes away leaves the
      // last `true` standing. The target has to tell the truth BEFORE the tap,
      // not through the error page behind it.
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      expect(roster.agents, isNotEmpty);
      controller.emit(
        const AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
      );
      await tester.pumpAndSettle();

      await tester.pump(kBrowserPresenceFreshness + const Duration(minutes: 1));
      await tester.pumpAndSettle();
      // Parked, not dead: the menu's screen row says what happened to the
      // screen it offered.
      await tapPhoneMenu(tester, 'Open screen');
      expect(find.byType(BrowserViewPage), findsNothing);
      expect(find.textContaining('No word about the screen'), findsOneWidget);

      // And when the host is the one that says no, the tap repeats ITS reason
      // (bead cowork-qp5i) instead of telling the user to ask for a page.
      controller.emit(
        const AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
      );
      await tester.pumpAndSettle();
      controller.emit(
        const AgentsRelayBrowserView(
          status: 'error',
          message: 'could not start the VNC server',
          reason: 'vnc_start_failed',
        ),
      );
      await tester.pumpAndSettle();
      await tapPhoneMenu(tester, 'Open screen');
      expect(find.byType(BrowserViewPage), findsNothing);
      expect(
        find.textContaining('screen server would not start'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'phone screen requires live presence and files use selected chat',
    (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final agent = roster.agents.single;
      // No screen yet: the row is parked, not dead. Tapping it says why
      // (bead cowork-egrg).
      await tapPhoneMenu(tester, 'Open screen');
      expect(find.byType(BrowserViewPage), findsNothing);
      expect(find.textContaining('No screen yet'), findsOneWidget);

      // A screen that opened and closed again opens nothing.
      controller.emit(
        const AgentsRelayBrowserView(status: 'opened', vncAvailable: true),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('You can take over'), findsNothing);
      controller.emit(const AgentsRelayBrowserView(status: 'closed'));
      await tester.pumpAndSettle();
      await tapPhoneMenu(tester, 'Open screen');
      await tester.pumpAndSettle();
      expect(find.byType(BrowserViewPage), findsNothing);

      await tapPhoneMenu(tester, 'Documents & pages');
      await tester.pumpAndSettle();
      final explorer = tester.widget<ChatDocumentsPanel>(
        find.byType(ChatDocumentsPanel),
      );
      expect(explorer.fullPage, isTrue);
      expect(explorer.sessionKey, agent.threads.single.key);
      expect(explorer.agentName, agent.name);
    },
  );

  testWidgets(
    "phone screen chip: another thread's browser target leaves this one alone",
    (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final agent = roster.agents.single;
      final String selected = agent.threads.single.key;
      const String ownBrowser = 'works in your own browser';
      Future<bool> usesUserBrowser() async {
        await tapPhoneMenu(tester, 'Open screen');
        final bool said = find.textContaining(ownBrowser).evaluate().isNotEmpty;
        ScaffoldMessenger.of(
          tester.element(find.byType(MobileAgentsSettingsPage)),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        return said;
      }

      expect(await usesUserBrowser(), isFalse);

      // Another agent's header says it works in the user's browser: the
      // selected thread's row does not change.
      controller.emit(
        AgentsRelayRunState(
          sessionKey: '$selected-other',
          state: 'running',
          browserTarget: kBrowserTargetUserBrowser,
        ),
      );
      await tester.pumpAndSettle();
      expect(await usesUserBrowser(), isFalse);

      // The selected thread's own header does.
      controller.emit(
        AgentsRelayRunState(
          sessionKey: selected,
          state: 'running',
          browserTarget: kBrowserTargetUserBrowser,
        ),
      );
      await tester.pumpAndSettle();
      expect(await usesUserBrowser(), isTrue);

      // And another thread back on the sandbox leaves it in the browser.
      controller.emit(
        AgentsRelayRunState(
          sessionKey: '$selected-other',
          state: 'idle',
          browserTarget: kBrowserTargetSandbox,
        ),
      );
      await tester.pumpAndSettle();
      expect(await usesUserBrowser(), isTrue);
    },
  );

  testWidgets(
    'phone profile scopes model settings and automations to its own chat',
    (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final agent = roster.agents.single;
      await tapPhoneMenu(tester, 'Agent profile');
      await tester.pumpAndSettle();
      final profile = tester.widget<MobileAgentsSettingsPage>(
        find.byType(MobileAgentsSettingsPage),
      );
      expect(profile.chatId, agent.threads.single.key);
      profile.onAutomations();
      await tester.pumpAndSettle();
      final page = tester.widget<AutomationsPage>(find.byType(AutomationsPage));
      expect(page.sessionKey, agent.threads.single.key);
      expect(page.chatName, agent.name);
    },
  );

  testWidgets('an agent has one permanent thread and no way to open a second', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();

    // The "new thread" affordance is gone: one permanent session per bot.
    expect(findIcon(Icons.add_comment_outlined), findsNothing);
    expect(roster.agents.single.threads, hasLength(1));
    final stableKey = roster.agents.single.id;
    expect(roster.agents.single.threads.single.key, stableKey);

    // The shell's whole job here is to point one thread view at that one key.
    // Everything downstream of it — the imported composer, the transport
    // adapter, the executor session — reads the key from these two places, and
    // both are asserted end to end in agents_thread_view_test /
    // websocket_chat_service_test.
    final view = tester.widget<AgentsThreadView>(find.byType(AgentsThreadView));
    expect(view.threadKey, stableKey);
    expect(AgentsRelayLink.instance.sessionKey.value, stableKey);
    // Still exactly one thread: there is no way to open a second.
    expect(roster.agents.single.threads, hasLength(1));
  });

  testWidgets('a run marks the agent as working and back to waiting', (
    tester,
  ) async {
    final (controller, roster) = await pumpShell(tester);
    controller.pair();
    await tester.pumpAndSettle();

    // Run state is read off AgentsRunLedger now — the one place that knows a
    // run is in flight whether this client started it or adopted it from the
    // host's `run_state` header after a reconnect.
    final threadKey = roster.agents.single.threads.single.key;
    AgentsRunLedger.instance.begin(threadKey);
    await tester.pump();

    // The agent is working; its row carries no working mark, the face's
    // animation says it (CHAT-74).
    SbChatTile row() => tester.widget<SbChatTile>(
      find.byKey(ValueKey<String>('agent-tile-${roster.agents.single.id}')),
    );
    expect(roster.agents.single.activity, AgentActivity.working);
    expect(row().streaming, isFalse);

    AgentsRunLedger.instance.finish(threadKey, reason: 'finished');
    await tester.pump();

    expect(roster.agents.single.activity, isNot(AgentActivity.working));
    expect(row().streaming, isFalse);
    // The row is a messenger row: it dates the last MESSAGE, not the run.
    // Nothing was said in this thread, so no time and an empty line.
    expect(roster.agents.single.lastActivity, isNotNull);
    expect(row().preview, '');
    expect(row().timeLabel, '');
  });

  testWidgets(
    'the details toggle opens the docked pane, which asks the host about '
    'this agent',
    (tester) async {
      final (controller, _) = await pumpShell(tester);
      controller.pair();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Show details'));
      await tester.pumpAndSettle();

      // A docked pane, not an overlay drawer: it pushes the thread.
      expect(find.byType(Drawer), findsNothing);
      final Rect pane = tester.getRect(
        find.byKey(const ValueKey<String>('desk-right-pane')),
      );
      expect(pane.width, kDeskDetailsDefault);
      expect(pane.right, 1200);
      expect(
        tester.getRect(find.byType(AgentsThreadView)).right,
        lessThanOrEqualTo(pane.left),
      );
      // The first page is the screen and the routines; the gear opens the
      // Settings page: the same agent settings the phone page shows. Its
      // "Host & activity" row opens the host's blocks.
      await tester.tap(
        find.byKey(const ValueKey<String>('desk-details-settings')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('desk-right-pane')),
          matching: find.byType(AgentSettingsView),
        ),
        findsOneWidget,
      );
      // The row sits in the closed "Advanced" fold (bead chuk_chat-pjom).
      final Finder advanced = find.byKey(
        const ValueKey<String>('settings_Advanced'),
      );
      await tester.ensureVisible(advanced);
      await tester.pumpAndSettle();
      await tester.tap(advanced);
      await tester.pumpAndSettle();
      final Finder host = find.byKey(
        const ValueKey<String>('settings_Host & activity'),
      );
      await tester.ensureVisible(host);
      await tester.pumpAndSettle();
      await tester.tap(host);
      await tester.pumpAndSettle();
      expect(find.byType(AgentHostActivityPage), findsOneWidget);
      // Every block the host can fill has a heading; the schedule field and the
      // integrations list are gone, because nothing ever filled them.
      expect(find.text('Last run'), findsOneWidget);
      expect(find.text('Token use'), findsOneWidget);
      expect(find.text('Session runtime'), findsOneWidget);
      expect(find.text('Sandbox'), findsOneWidget);
      // Skills are one row that opens the Skills page, not a second list.
      expect(
        find.byKey(const ValueKey<String>('panel-skills-row')),
        findsOneWidget,
      );
      expect(find.text('Schedule'), findsNothing);
      expect(find.text('Integrations'), findsNothing);
      // Nothing is paired in this test, so the panel says so instead of
      // showing a figure it does not have.
      expect(find.text('Not paired with a host.'), findsNWidgets(4));
      // A row of the agent's settings opens its page inside the right pane
      // (CHAT-54, docs/DESIGN.md §2), not in the centred modal.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('desk-right-pane')),
          matching: find.byType(AgentHostActivityPage),
        ),
        findsOneWidget,
      );
      expect(find.byType(SettingsModalFrame), findsNothing);
      // Its header's close chip closes the pane.
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-surface-close')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('desk-right-pane')),
        findsNothing,
      );
    },
  );

  testWidgets('a 660px window folds the roster to the rail on its own', (
    tester,
  ) async {
    final (controller, _) = await pumpShell(tester, size: const Size(660, 900));
    controller.pair();
    await tester.pumpAndSettle();

    // Roster (264) and thread (at least 420) do not share 660 px: the roster
    // is the rail, the thread keeps the rest, nothing is covered.
    expect(find.byType(BrandWordmark), findsNothing);
    expect(tester.getSize(find.byType(AgentRosterView)).width, kDeskRailWidth);
    expect(threadView, findsOneWidget);
    expect(threadOffstage(tester), isFalse);
    expect(find.byType(AppBar), findsNothing);
    // A wider window gives the roster back, without the user asking.
    await resize(tester, const Size(1200, 900));
    expect(find.byType(BrandWordmark).hitTestable(), findsOneWidget);
    expect(threadOffstage(tester), isFalse);
  });

  group('phone: the swipe pager', () {
    setUp(RosterPins.instance.reset);
    tearDown(() {
      RosterPins.instance.reset();
      AgentsThreadComposer.reset();
      MainAgentLauncher.instance.reset();
    });

    // Off stage too: a pushed route (a room) covers the shell.
    ChatTitleStrip strip(WidgetTester tester) => tester.widget<ChatTitleStrip>(
      find.byType(ChatTitleStrip, skipOffstage: false),
    );

    String shownThread(WidgetTester tester) =>
        tester.widget<AgentsThreadView>(threadView).threadKey;

    testWidgets('the top bar and the strip, agents only (Home is no swipe '
        'page); no drawer, no bottom bar; the chat starts under the strip', (
      tester,
    ) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();

      final String agentId = roster.agents.single.id;
      expect(find.byType(MobileTopBar), findsOneWidget);
      final ChatTitleStrip bar = strip(tester);
      expect(bar.entries.map((SwipeChatEntry e) => e.id).toList(), <String>[
        agentId,
      ]);
      expect(bar.selectedId, agentId);
      expect(conversation, findsOneWidget);
      expect(find.byType(MobileHomeComposer), findsNothing);

      final Scaffold shell = tester.widget<Scaffold>(
        find.ancestor(of: threadView, matching: find.byType(Scaffold)).first,
      );
      expect(shell.endDrawer, isNull);
      expect(shell.drawer, isNull);
      expect(shell.bottomNavigationBar, isNull);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(BottomNavigationBar), findsNothing);
      expect(find.text('Media'), findsNothing, reason: 'no tab bar');
      // Without a Chats half there is no Chats | Agents switch.
      expect(find.byType(AppModeSwitch), findsNothing);
      // The first message starts under the strip.
      expect(
        tester.widget<AgentsThreadView>(threadView).topInset,
        tester.view.viewPadding.top + kMobileTopBarHeight,
      );
      // A fling across the chat never opens a drawer.
      await tester.flingFrom(
        const Offset(416, 400),
        const Offset(-230, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
    });

    testWidgets('the swipe runs over the agents only and stops at the main '
        'agent; the thread view keeps its State', (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final host = roster.agents.single;
      final main = roster.addAgent(name: 'jade-heron');
      RosterPins.instance.setMainAgent(main.id);
      await tester.pumpAndSettle();
      // The main agent, then the host. No Home.
      expect(
        strip(tester).entries.map((SwipeChatEntry e) => e.id).toList(),
        <String>[main.id, host.id],
      );
      expect(shownThread(tester), host.threads.single.key);
      final State threadState = tester.state(threadView);

      // From the host: one swipe right to the main agent.
      await tester.fling(
        find.byType(SwipeChatPager),
        const Offset(300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(shownThread(tester), main.threads.single.key);
      expect(strip(tester).selectedId, main.id);

      // One more swipe right: nothing is left of the main agent, Home is
      // not a page of the swipe. It springs back.
      await tester.fling(
        find.byType(SwipeChatPager),
        const Offset(300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(strip(tester).selectedId, main.id);
      expect(conversation, findsOneWidget);
      expect(find.byType(MobileHomeComposer), findsNothing);

      // And left again: the host, in the same thread view.
      await tester.fling(
        find.byType(SwipeChatPager),
        const Offset(-300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(strip(tester).selectedId, host.id);
      expect(shownThread(tester), host.threads.single.key);
      expect(tester.state(threadView), same(threadState));
      expect(controllerBuilds, 1);
    });

    testWidgets('a tap on the strip opens the agent\'s settings; a drag on '
        'the strip selects the next agent', (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final host = roster.agents.single;
      final other = roster.addAgent(name: 'jade-heron');
      await tester.pumpAndSettle();
      expect(
        strip(tester).entries.map((SwipeChatEntry e) => e.id).toList(),
        <String>[host.id, other.id],
      );
      expect(strip(tester).selectedId, host.id);
      // The next agent does not peek in: only the name in view shows.
      expect(
        find.byKey(ValueKey<String>('chat_title_strip_${other.id}')),
        findsNothing,
      );

      final Rect bar = tester.getRect(find.byType(ChatTitleStrip));
      await tester.tapAt(bar.center);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester
            .widget<MobileAgentsSettingsPage>(
              find.byType(MobileAgentsSettingsPage),
            )
            .agentId,
        host.id,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(strip(tester).selectedId, host.id);

      await tester.timedDrag(
        find.byType(ChatTitleStrip),
        const Offset(-200, 0),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect(shownThread(tester), other.threads.single.key);
      expect(strip(tester).selectedId, other.id);
      expect(controllerBuilds, 1);
    });

    testWidgets('a group opens in place of the thread, like a Sidekick; '
        'back goes to Home', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rooms = LocalRoomSource();
      final room = rooms.addRoom(
        const AgentsRoomDraft(
          name: 'launch',
          members: [
            AgentsRoomMember(agentId: 'a', handle: 'amber'),
            AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
          ],
        ),
      );
      final roster = LocalAgentRosterSource()..addAgent(name: 'amber');
      final controller = _FakeRelayController();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MessengerShell(
            appMode: _agentsInFront(),
            relayControllerBuilder: () async => controller,
            sessionSource: const _FakeSessionSource(),
            pairingStore: AgentsPairingStore(backend: _MemoryStore()),
            rosterSource: roster,
            roomSource: rooms,
            onSignOut: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final String agentId = strip(tester).selectedId!;
      expect(agentId, isNot(AgentsHalfPage.homeId));
      expect(strip(tester).entries.last.id, room.id);

      // The room is the next place: a drag on the strip opens it.
      await tester.timedDrag(
        find.byType(ChatTitleStrip),
        const Offset(-200, 0),
        const Duration(milliseconds: 500),
      );
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(RoomThreadView), findsOneWidget);
      expect(strip(tester).selectedId, room.id);
      // No route of its own (CHAT-286): the group sits in the shell's body,
      // under the same top bar and strip as a Sidekick.
      expect(
        ModalRoute.of(tester.element(find.byType(RoomThreadView)))!.isFirst,
        isTrue,
      );
      expect(find.byType(MobileTopBar), findsOneWidget);
      expect(conversation, findsNothing, reason: 'the thread is off stage');

      // Back from the strip: the agent again, in the same thread view.
      await tester.timedDrag(
        find.byType(ChatTitleStrip),
        const Offset(200, 0),
        const Duration(milliseconds: 500),
      );
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(RoomThreadView), findsNothing);
      expect(strip(tester).selectedId, agentId);
      expect(conversation, findsOneWidget);
    });

    testWidgets('the menu chip opens the sidebar: every Sidekick in one '
        'list; a tap opens that one and closes the sidebar', (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final other = roster.addAgent(name: 'jade-heron');
      await tester.pumpAndSettle();

      // Closed: the list is off stage, the conversation is in front.
      expect(find.byType(AgentRosterView), findsNothing);
      expect(conversation, findsOneWidget);
      final String before = strip(tester).selectedId!;
      expect(before, isNot(other.id));

      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      expect(find.byType(AgentRosterView), findsOneWidget);
      // The whole screen is the list: the conversation moved out.
      expect(
        tester.getRect(find.byType(AgentRosterView)),
        const Rect.fromLTWH(0, 0, 420, 900),
      );
      expect(tester.getRect(conversation).left, 420);
      // The socket owner did not remount.
      expect(controllerBuilds, 1);
      // It is chuk's sidebar design: the same parts as the Chats sidebar.
      expect(find.byType(SbBlock), findsWidgets);

      await tester.tap(
        find.descendant(
          of: find.byType(AgentRosterView),
          matching: find.text('jade-heron'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AgentRosterView), findsNothing);
      expect(strip(tester).selectedId, other.id);
      expect(tester.getRect(conversation).left, 0);
      expect(controllerBuilds, 1);
    });

    testWidgets('Android back closes the open sidebar first, then goes to '
        'Home', (tester) async {
      final (controller, _) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      expect(find.byType(AgentRosterView), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AgentRosterView), findsNothing);
      expect(conversation, findsOneWidget);
      expect(find.byType(MobileHomeComposer), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MobileHomeComposer), findsOneWidget);
    });

    testWidgets('the menu chip carries a dot while a Sidekick has unread '
        'news', (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final Finder badge = find.byKey(
        const ValueKey<String>('mobile_menu_badge'),
      );
      expect(
        tester.widget<MobileTopBar>(find.byType(MobileTopBar)).menuBadge,
        isFalse,
      );
      expect(badge, findsNothing);

      // Another Sidekick says something while this one is in view.
      final other = roster.addAgent(name: 'jade-heron');
      roster.markActivity(other.id, other.threads.single.key, DateTime.now());
      await tester.pumpAndSettle();
      expect(badge, findsOneWidget);

      // Opening it reads it: the dot goes.
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AgentRosterView),
          matching: find.text('jade-heron'),
        ),
      );
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
    });

    testWidgets('Android back on an agent goes to Home', (tester) async {
      final (controller, _) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      expect(conversation, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // Home: the top bar has no strip and the pager stands still.
      expect(find.byType(ChatTitleStrip), findsNothing);
      expect(
        tester.widget<MobileTopBar>(find.byType(MobileTopBar)).strip,
        isNull,
      );
      expect(
        tester.widget<SwipeChatPager>(find.byType(SwipeChatPager)).enabled,
        isFalse,
      );
      expect(find.byType(MobileHomeComposer), findsOneWidget);
      expect(conversation, findsNothing);
      expect(find.byType(MessengerShell), findsOneWidget);
    });

    testWidgets('a tap on the agent opens its settings, with Media and '
        'Control Rooms in them', (tester) async {
      final (controller, _) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();

      // A tap on the agent's name opens its settings page; there is no
      // "..." chip.
      expect(find.byTooltip('More actions'), findsNothing);
      await tapPhoneMenu(tester, 'Agent profile');
      expect(find.byType(MobileAgentsSettingsPage), findsOneWidget);
      expect(find.byType(SettingsPage), findsNothing);

      await tapPhoneMenu(tester, 'Media');
      await tester.pumpAndSettle();
      expect(find.byType(MobileMediaPage), findsOneWidget);
      Navigator.of(tester.element(find.byType(MobileMediaPage))).pop();
      await tester.pumpAndSettle();

      await tapPhoneMenu(tester, 'Groups');
      await tester.pumpAndSettle();
      expect(find.byType(RoomListView), findsOneWidget);
    });

    testWidgets("Home's composer sends to the main agent", (tester) async {
      final (controller, roster) = await pumpShell(
        tester,
        size: const Size(420, 900),
      );
      controller.pair();
      await tester.pumpAndSettle();
      final main = roster.addAgent(name: 'jade-heron');
      RosterPins.instance.setMainAgent(main.id);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MobileHomeComposer), findsOneWidget);
      expect(find.text('Ask jade-heron…'), findsOneWidget);
      // Stands in for the chat screen's send path (its own tests cover it).
      final List<(String, String)> sent = <(String, String)>[];
      bool fakeSender(String chatId, String text) {
        if (shownThread(tester) != chatId) return false;
        sent.add((chatId, text));
        return true;
      }

      AgentsThreadComposer.attach(fakeSender);
      addTearDown(() => AgentsThreadComposer.detach(fakeSender));

      await tester.enterText(
        find.descendant(
          of: find.byType(MobileHomeComposer),
          matching: find.byType(TextField),
        ),
        'log 10 push-ups',
      );
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(MobileHomeComposer),
          matching: find.byKey(const ValueKey<String>('composer-send-target')),
        ),
      );
      // The thread view's composer is the one that sends; it answers for
      // the thread it shows. The shell hands the text to it once the main
      // agent's thread is the one on screen.
      await settle(tester);
      await settle(tester);

      expect(conversation, findsOneWidget);
      expect(shownThread(tester), main.threads.single.key);
      expect(sent, <(String, String)>[
        (main.threads.single.key, 'log 10 push-ups'),
      ]);
      expect(
        AgentsThreadComposer.takePrefill(main.threads.single.key),
        isNull,
        reason: 'sent, not left in the composer',
      );
    });
  });

  testWidgets('the Rooms button opens the rooms screen and lists rooms', (
    tester,
  ) async {
    final rooms = LocalRoomSource();
    final room = rooms.addRoom(
      const AgentsRoomDraft(
        name: 'launch',
        members: [
          AgentsRoomMember(agentId: 'a', handle: 'amber'),
          AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
        ],
      ),
    );
    final controller = _FakeRelayController();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: LocalAgentRosterSource(),
          roomSource: rooms,
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapThreadAction(tester, 'Control Rooms');

    // The room list is the right panel (chuk's Workspaces slot); at 800 px
    // the sidebar folds to make room for it.
    expect(find.byType(RoomListView), findsOneWidget);
    // The pane's own header names it; at 800 px the roster folded to the
    // rail to make room.
    expect(find.text('Groups'), findsWidgets);
    // Listed in the pane (and in the roster when it is open).
    expect(find.text('launch'), findsWidgets);
    expect(find.text('2 members'), findsOneWidget);

    // Opening a room shows it in the centre pane, the thread kept mounted
    // behind it. The fake controller is live (the thread view handed it up),
    // so the room streams over that same socket. The room renders a running
    // spinner, so advance frames with pump, not pumpAndSettle.
    await tester.tap(
      find.descendant(
        of: find.byType(RoomListView),
        matching: find.text('launch'),
      ),
    );
    await tester.pump(); // start the route
    await tester.pump(
      const Duration(milliseconds: 400),
    ); // finish the transition
    expect(find.text('Message the group to start.'), findsOneWidget);
    // Opening the room re-syncs it to the host (idempotent) and asks for its
    // stored history.
    expect(controller.historyRequests, [room.id]);
    expect(controller.createdRooms, contains(room.id));

    // A room_turn for this room streams into the open page.
    controller.emit(
      AgentsRelayRoomTurn(
        roomId: room.id,
        round: 1,
        agentId: 'a',
        handle: 'amber',
        text: 'ship it',
      ),
    );
    await tester.pump();
    // "@amber" appears both in the member strip and the turn, so assert on the
    // unique turn text.
    expect(find.text('@amber'), findsWidgets);
    expect(find.text('ship it'), findsOneWidget);

    // While the group runs, Stop takes the send target's place and sends
    // room_stop for this group.
    await tester.tap(findIcon(Icons.stop_rounded));
    await tester.pump();
    expect(controller.stoppedRooms, [room.id]);
    controller.emit(AgentsRelayRoomDone(roomId: room.id, reason: 'stopped'));
    await tester.pump();
    // The target cross-fades from stop back to send.
    await tester.pump(const Duration(milliseconds: 200));

    // The composer routes to sendRoomTask with the room id.
    await tester.enterText(find.byType(TextField).last, 'kick off');
    // The room composer is the Sidekick's composer, so its send glyph is the
    // Sidekick's own (CHAT-286).
    await tester.tap(findIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    expect(controller.roomTasks, [(room.id, 'kick off')]);

    // The group's details chip (a Sidekick's, CHAT-286) puts its details in
    // the right pane.
    await tester.tap(find.byTooltip('Show details'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RoomDetailsPanel), findsOneWidget);
  });

  testWidgets('a connect asks for the host\'s groups; room_list adds the '
      'missing ones and updates the known ones', (tester) async {
    final rooms = LocalRoomSource();
    final local = rooms.addRoom(
      const AgentsRoomDraft(
        name: 'old name',
        members: [
          AgentsRoomMember(agentId: 'a', handle: 'amber'),
          AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
        ],
      ),
    );
    final controller = _FakeRelayController();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: LocalAgentRosterSource(),
          roomSource: rooms,
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.roomListRequests, greaterThanOrEqualTo(1));

    controller.emit(
      AgentsRelayRoomList(
        rooms: <AgentsRelayRoomListEntry>[
          AgentsRelayRoomListEntry(<String, Object?>{
            'room_id': local.id,
            'name': 'host name',
            'members': <Object?>[
              <String, Object?>{'agent_id': 'a', 'handle': 'amber'},
              <String, Object?>{'agent_id': 'b', 'handle': 'cobalt'},
            ],
            'responder': 'auto',
            'bulletin': 'be brief',
          }),
          const AgentsRelayRoomListEntry(<String, Object?>{
            'room_id': 'room:host',
            'name': 'made on the laptop',
            'members': <Object?>[
              <String, Object?>{'agent_id': 'a', 'handle': 'amber'},
              <String, Object?>{'agent_id': 'c', 'handle': 'jade'},
            ],
          }),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(rooms.rooms, hasLength(2));
    expect(rooms.byId(local.id)?.name, 'host name');
    expect(rooms.byId(local.id)?.responder, AgentsRoomResponder.auto);
    expect(rooms.byId(local.id)?.bulletin, 'be brief');
    expect(rooms.byId('room:host')?.name, 'made on the laptop');
  });

  testWidgets('creating a room from the shell adds it to the source', (
    tester,
  ) async {
    final rooms = LocalRoomSource();
    final roster = LocalAgentRosterSource()
      ..addAgent(name: 'amber')
      ..addAgent(name: 'cobalt');
    final controller = _FakeRelayController();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          roomSource: rooms,
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapThreadAction(tester, 'Control Rooms');
    // Empty -> the New room button is offered.
    await tester.tap(find.widgetWithText(FilledButton, 'New group'));
    await tester.pumpAndSettle();

    // Scope to the sheet: the room list is a panel next to the chat now, so
    // the chat's own field is on stage too.
    await tester.enterText(
      find.descendant(
        of: find.byType(RoomCreateSheet),
        matching: find.byKey(const ValueKey<String>('room-create-name')),
      ),
      'planning',
    );
    // The roster lists the same names; pick the members inside the sheet.
    Finder inSheet(String name) => find.descendant(
      of: find.byType(RoomCreateSheet),
      matching: find.text(name),
    );
    await tester.tap(inSheet('amber'));
    await tester.tap(inSheet('cobalt'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(rooms.rooms, hasLength(1));
    expect(rooms.rooms.single.name, 'planning');
    // The room was pushed to the host so a later message can drive it, with
    // its settings (who answers) on the same frame.
    expect(controller.createdRooms, [rooms.rooms.single.id]);
    expect(controller.createdRoomSettings.single['responder'], 'everyone');
    // Back on the rooms list (and in the roster), the new room shows.
    expect(
      find.descendant(
        of: find.byType(RoomListView),
        matching: find.text('planning'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the front page lists rooms beside the agents', (tester) async {
    // A room is a conversation, so it is a row on the home screen and not only
    // behind Control Rooms. Checked on both front pages the shell has.
    final rooms = LocalRoomSource();
    final room = rooms.addRoom(
      const AgentsRoomDraft(
        name: 'launch',
        members: [
          AgentsRoomMember(agentId: 'a', handle: 'amber'),
          AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
        ],
      ),
    );
    final roster = LocalAgentRosterSource()..addAgent(name: 'amber');
    final controller = _FakeRelayController();

    Future<void> pumpAt(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MessengerShell(
            // These tests are about the Agents half: it is in front.
            appMode: _agentsInFront(),
            relayControllerBuilder: () async => controller,
            sessionSource: const _FakeSessionSource(),
            pairingStore: AgentsPairingStore(backend: _MemoryStore()),
            rosterSource: roster,
            roomSource: rooms,
            onSignOut: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // The phone: the room is a place of the swipe, after the agent, not a
    // row in a second list. The strip names only the place in view, so the
    // room is in its entries but not on screen (owner, 2026-11-05).
    await pumpAt(const Size(360, 900));
    expect(find.byType(MobileAgentList), findsNothing);
    final ChatTitleStrip strip = tester.widget<ChatTitleStrip>(
      find.byType(ChatTitleStrip),
    );
    expect(strip.entries.last.id, room.id);
    expect(strip.entries.last.title, 'launch');
    expect(
      find.byKey(ValueKey<String>('chat_title_strip_${room.id}')),
      findsNothing,
    );

    // The desktop roster: same room, under its own quiet label, and Control
    // Rooms is still in the rail — this is a second way in, not a move.
    await pumpAt(const Size(1200, 800));
    expect(find.byType(AgentRosterView), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('room-tile-${room.id}')),
      findsOneWidget,
    );
    // The group's lid and the Groups card of the navigation block.
    expect(find.text('Groups'), findsNWidgets(2));
  });

  testWidgets('deleting an agent syncs its rooms to the host', (tester) async {
    final roster = LocalAgentRosterSource()..addAgent(name: 'amber');
    final amberId = roster.agents.single.id; // local agent -> Delete offered
    final rooms = LocalRoomSource();
    // Room A survives amber's removal (3 -> 2); room B is deleted (2 -> 1).
    final a = rooms.addRoom(
      AgentsRoomDraft(
        name: 'A',
        members: [
          AgentsRoomMember(agentId: amberId, handle: 'amber'),
          const AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
          const AgentsRoomMember(agentId: 'c', handle: 'jade'),
        ],
      ),
    );
    final b = rooms.addRoom(
      AgentsRoomDraft(
        name: 'B',
        members: [
          AgentsRoomMember(agentId: amberId, handle: 'amber'),
          const AgentsRoomMember(agentId: 'd', handle: 'onyx'),
        ],
      ),
    );
    final controller = _FakeRelayController();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          roomSource: rooms,
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Delete amber via its roster row's context menu (a right click), then
    // confirm in the dialog.
    await tester.tap(
      find.byKey(ValueKey<String>('agent-tile-$amberId')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('agents-confirm-button')),
    );
    await tester.pumpAndSettle();

    // Room B fell below two members -> deleted on the host; room A survived ->
    // amber removed from it on the host.
    expect(controller.deletedRooms, [b.id]);
    expect(controller.removedMembers, [(a.id, amberId)]);
    expect(rooms.byId(b.id), isNull);
    expect(rooms.byId(a.id)?.members.length, 2);
    // amber was the only agent: the pane falls to the empty state instead of
    // still showing the deleted agent's chat.
    expect(find.byType(AgentsStatusPanel), findsOneWidget);
  });

  testWidgets('removing a member from the sheet syncs removeRoomMember', (
    tester,
  ) async {
    final roster = LocalAgentRosterSource();
    final rooms = LocalRoomSource();
    // Three members, so Remove is enabled (it disables at two).
    final room = rooms.addRoom(
      const AgentsRoomDraft(
        name: 'trio',
        members: [
          AgentsRoomMember(agentId: 'a', handle: 'amber'),
          AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
          AgentsRoomMember(agentId: 'c', handle: 'jade'),
        ],
      ),
    );
    final controller = _FakeRelayController();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          roomSource: rooms,
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tapThreadAction(tester, 'Control Rooms');
    await tester.tap(findIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage members'));
    await tester.pumpAndSettle();

    // Remove the first member: the room survives (3 -> 2), host told to drop it.
    await tester.tap(findIcon(Icons.remove_circle_outline).first);
    await tester.pumpAndSettle();

    expect(rooms.byId(room.id)?.members.length, 2);
    expect(controller.removedMembers, [(room.id, 'a')]);
    expect(controller.deletedRooms, isEmpty);
  });

  testWidgets(
    'a room deleted while offline is flushed to the host on connect',
    (tester) async {
      final rooms = LocalRoomSource();
      final room = rooms.addRoom(
        const AgentsRoomDraft(
          name: 'gone',
          members: [
            AgentsRoomMember(agentId: 'a', handle: 'amber'),
            AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
          ],
        ),
      );
      final controller = _FakeRelayController();
      // The transport is not ready yet: its builder waits on this completer, so
      // _controller.value stays null and a delete must be queued.
      final gate = Completer<AgentsRelayController>();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MessengerShell(
            // These tests are about the Agents half: it is in front.
            appMode: _agentsInFront(),
            relayControllerBuilder: () => gate.future,
            sessionSource: const _FakeSessionSource(),
            pairingStore: AgentsPairingStore(backend: _MemoryStore()),
            rosterSource: LocalAgentRosterSource(),
            roomSource: rooms,
            onSignOut: () {},
          ),
        ),
      );
      await tester.pump();

      // Delete the room while offline (via the room panel's menu). Bounded
      // pumps: the thread view animates while its transport is still pending,
      // and the panel sits next to it now instead of behind a route that muted
      // its ticker.
      await tester.tap(controlRoomsEntry());
      await settle(tester);
      await tester.tap(findIcon(Icons.more_vert));
      await settle(tester);
      await tester.tap(find.text('Delete group'));
      await settle(tester);

      expect(rooms.byId(room.id), isNull);
      expect(controller.deletedRooms, isEmpty); // not sent yet — offline

      // The transport arrives: the queued delete flushes.
      gate.complete(controller);
      await tester.pumpAndSettle();
      expect(controller.deletedRooms, [room.id]);
    },
  );

  testWidgets('"Copy full chat" over the thread exports the thread', (
    tester,
  ) async {
    final List<String> exported = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => _FakeRelayController(),
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: LocalAgentRosterSource(),
          roomSource: LocalRoomSource(),
          onSignOut: () {},
          chatDebugExport: (threadKey) async {
            exported.add(threadKey);
            return 'debug chat copied';
          },
        ),
      ),
    );
    await tester.pump();

    await tapThreadAction(tester, 'Copy full chat');

    // Nothing is selected: no pairing, no stored roster, no remembered pick,
    // so this shell has no conversation. The export names no thread rather
    // than a made-up one — a placeholder key would mint a replay cursor and a
    // cache row for a conversation that does not exist (bead cowork-91pn).
    expect(exported, ['']);
    expect(find.text('debug chat copied'), findsOneWidget);
  });

  testWidgets('Copy full chat uses the real clipboard export by default', (
    tester,
  ) async {
    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => _FakeRelayController(),
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: LocalAgentRosterSource(),
          roomSource: LocalRoomSource(),
          onSignOut: () {},
        ),
      ),
    );
    await tester.pump();
    await tapThreadAction(tester, 'Copy full chat');

    expect(clipboardText, isNotNull);
    final payload = jsonDecode(clipboardText!) as Map<String, dynamic>;
    expect(payload['kind'], 'cowork_full_chat_debug');
    // No agent, so no thread — see the note on the test above.
    expect(payload['thread_key'], '');
    expect(find.text('debug chat copied'), findsOneWidget);
    expect(find.text('could not copy the chat'), findsNothing);
  });

  testWidgets('a failed "Copy full chat" says so instead of staying silent', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => _FakeRelayController(),
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: LocalAgentRosterSource(),
          roomSource: LocalRoomSource(),
          onSignOut: () {},
          chatDebugExport: (threadKey) async => throw StateError('no cache'),
        ),
      ),
    );
    await tester.pump();

    await tapThreadAction(tester, 'Copy full chat');

    expect(find.text('could not copy the chat'), findsOneWidget);
  });

  // --- where the app opens (bead cowork-8yb) ---------------------------------

  /// Pumps a shell over a roster the test built, so the remembered ids are
  /// known before the first frame.
  Future<_FakeRelayController> pumpShellOver(
    WidgetTester tester,
    LocalAgentRosterSource roster,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _FakeRelayController();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          roomSource: LocalRoomSource(),
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('the app opens on the thread the last session left off in', (
    tester,
  ) async {
    final roster = LocalAgentRosterSource()
      ..addAgent(name: 'amber')
      ..addAgent(name: 'cobalt');
    final remembered = roster.agents.last;
    SharedPreferences.setMockInitialValues(<String, Object>{
      'cowork.last_agent_id': remembered.id,
      'cowork.last_thread_key': remembered.threads.single.key,
    });

    await pumpShellOver(tester, roster);

    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      remembered.threads.single.key,
    );
  });

  testWidgets('the one-key pick wins over the two old keys, and a switch '
      'writes it once the reader stops clicking', (tester) async {
    final roster = LocalAgentRosterSource()
      ..addAgent(name: 'amber')
      ..addAgent(name: 'cobalt');
    final amber = roster.agents.first;
    final cobalt = roster.agents.last;
    SharedPreferences.setMockInitialValues(<String, Object>{
      'cowork.last_agent_id': amber.id,
      'cowork.last_thread_key': amber.threads.single.key,
      'cowork.last_pick_v2': jsonEncode(<String>[
        cobalt.id,
        cobalt.threads.single.key,
      ]),
    });

    await pumpShellOver(tester, roster);
    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      cobalt.threads.single.key,
    );

    await tester.tap(find.text('amber'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    // Not on the switch itself: the write waits for the reader to settle.
    expect(
      prefs.getString('cowork.last_pick_v2'),
      jsonEncode(<String>[cobalt.id, cobalt.threads.single.key]),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(
      prefs.getString('cowork.last_pick_v2'),
      jsonEncode(<String>[amber.id, amber.threads.single.key]),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('with nothing remembered the app opens the top agent', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final roster = LocalAgentRosterSource()
      ..addAgent(name: 'amber')
      ..addAgent(name: 'cobalt');

    await pumpShellOver(tester, roster);

    // Never the empty 'default' thread: the reader lands in a real
    // conversation, the way every other messenger opens.
    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      roster.visibleAgents.first.threads.single.key,
    );
  });

  testWidgets('a remembered agent that the host lists late is opened', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'cowork.last_agent_id': 'remote:jade',
      'cowork.last_thread_key': 'remote:jade',
    });
    // On the first frame the roster does not have it yet — the host sends its
    // names only after the pairing.
    final roster = LocalAgentRosterSource()..addAgent(name: 'amber');
    await pumpShellOver(tester, roster);
    final String fallback = roster.visibleAgents.first.threads.single.key;
    expect(tester.widget<AgentsThreadView>(threadView).threadKey, fallback);

    roster.applyHostNames(const <AgentsHostAgentName>[
      AgentsHostAgentName(agentId: 'remote:jade', name: 'jade'),
    ], peerDeviceId: null);
    await tester.pumpAndSettle();

    expect(
      tester.widget<AgentsThreadView>(threadView).threadKey,
      'remote:jade',
    );
    // The switch reuses the mounted chat screen, which loads the new thread
    // in place and hands the composer its focus on a zero-length timer once
    // the load lands. Let that land before the tree is torn down.
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('an agent the user picked survives the late host list', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'cowork.last_agent_id': 'remote:jade',
      'cowork.last_thread_key': 'remote:jade',
    });
    final roster = LocalAgentRosterSource()
      ..addAgent(name: 'amber')
      ..addAgent(name: 'cobalt');
    await pumpShellOver(tester, roster);
    await tester.tap(find.text('cobalt'));
    await tester.pumpAndSettle();
    final picked = roster.agents.last.threads.single.key;
    expect(tester.widget<AgentsThreadView>(threadView).threadKey, picked);

    roster.applyHostNames(const <AgentsHostAgentName>[
      AgentsHostAgentName(agentId: 'remote:jade', name: 'jade'),
    ], peerDeviceId: null);
    await tester.pumpAndSettle();

    // The user's own pick is never moved out from under them.
    expect(tester.widget<AgentsThreadView>(threadView).threadKey, picked);
  });

  testWidgets('the open conversation does not raise the keyboard by itself', (
    tester,
  ) async {
    // The conversation is the Agents page. The composer is on screen, and it
    // must not take the focus: a keyboard at start-up covers the thread.
    final (controller, _) = await pumpShell(tester, size: const Size(420, 900));
    controller.pair();
    await tester.pumpAndSettle();

    expect(find.byType(MobileAgentList), findsNothing);
    expect(conversation, findsOneWidget);
    expect(
      tester.testTextInput.isVisible,
      isFalse,
      reason: 'the composer waits for a tap',
    );
  });

  testWidgets('the composer rides the keyboard: a bottom view inset lifts the '
      'chat layer instead of hiding it', (tester) async {
    final (controller, _) = await pumpShell(tester, size: const Size(420, 900));
    controller.pair();
    await tester.pumpAndSettle();

    final Finder chat = conversation;
    expect(tester.getRect(chat).bottom, 900);
    final double composerBefore = tester
        .getRect(findId('message_input'))
        .bottom;
    expect(composerBefore, lessThanOrEqualTo(900));

    // The keyboard: the platform reports it as a bottom view inset, and the
    // shell's Scaffold turns that into a shorter body. The chat layer has to
    // be laid out in THAT height — laid out at the full screen height it keeps
    // its composer under the keyboard, which is what the phone showed.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    expect(
      tester.getRect(chat).bottom,
      moreOrLessEquals(600, epsilon: 1),
      reason: 'the chat layer stops above the keyboard',
    );
    expect(
      tester.getRect(findId('message_input')).bottom,
      lessThanOrEqualTo(601),
      reason: 'the composer travels up with it',
    );

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.getRect(chat).bottom, 900);
    expect(
      tester.getRect(findId('message_input')).bottom,
      moreOrLessEquals(composerBefore, epsilon: 1),
    );
  });

  testWidgets('pending read marks and roster activity are written when the '
      'app goes to the background and when the shell closes', (tester) async {
    final marks = _CountingReadMarks();
    final roster = _CountingRoster();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          // These tests are about the Agents half: it is in front.
          appMode: _agentsInFront(),
          relayControllerBuilder: () async => _FakeRelayController(),
          sessionSource: const _FakeSessionSource(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          readMarks: marks,
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(marks.flushes, 0);
    expect(roster.flushes, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(marks.flushes, 1);
    expect(roster.flushes, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(marks.flushes, 2);
    expect(roster.flushes, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    final int marksBefore = marks.flushes;
    final int rosterBefore = roster.flushes;
    await tester.pumpWidget(const SizedBox.shrink());
    expect(marks.flushes, marksBefore + 1);
    expect(roster.flushes, rosterBefore + 1);
  });
}

class _CountingReadMarks extends AgentReadMarks {
  int flushes = 0;

  @override
  Future<void> flush() {
    flushes++;
    return super.flush();
  }
}

class _CountingRoster extends LocalAgentRosterSource {
  int flushes = 0;

  @override
  void flushPendingPersist() {
    flushes++;
    super.flushPendingPersist();
  }
}

/// The Agents half in front, whatever the device would default to (Chats
/// without a pairing). Shown, so the shell's own load does not move it.
AppModeService _agentsInFront() =>
    AppModeService(initial: AppMode.agents)..show(AppMode.agents);

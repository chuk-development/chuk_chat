// CHAT-256: a running Agents turn shows the typing dots for its whole run on
// the desktop screen, and they are there again right after the reader
// switched to another thread and back. The dots come from the run state
// (the run ledger), not from the screen's own stream, which a switch drops.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/models/chat_message.dart';
import 'package:chuk_chat/models/stored_chat.dart';
import 'package:chuk_chat/platform_specific/chat/chat_ui_desktop.dart';
import 'package:chuk_chat/services/agents/agents_chat_core.dart';
import 'package:chuk_chat/services/agents/agents_relay_client.dart';
import 'package:chuk_chat/services/agents/agents_relay_link.dart';
import 'package:chuk_chat/services/agents/agents_run_ledger.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/chat_storage_state.dart';
import 'package:chuk_chat/services/storage/chat_origin.dart';

import '../../support/fake_relay_controller.dart';

const String _cloud = 'chat256-cloud-computer';
const String _agent = 'chat256-agent-mail';

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: const <LocalizationsDelegate<Object>>[
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

void _silenceRecorder(WidgetTester tester) {
  const MethodChannel record = MethodChannel('com.llfbandit.record/messages');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    record,
    (MethodCall call) async => null,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      record,
      null,
    ),
  );
}

void _seed(String id, List<ChatMessage> messages) {
  ChatOrigin.claimAgentsThread(id);
  ChatStorageState.chatsById[id] = StoredChat(
    id: id,
    createdAt: DateTime.utc(2026, 12, 11),
    isStarred: false,
    messages: messages,
  );
}

void main() {
  final AgentsRunLedger ledger = AgentsRunLedger.instance;
  final ValueNotifier<String> open = ValueNotifier<String>(_cloud);

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugAgentsChatCoreOverride = true;
    await ChatStorageService.reset();
    ledger.reset();
    AgentsRelayLink.instance.reset();
    final FakeRelayController controller = FakeRelayController()
      ..set(
        const AgentsRelayState(
          phase: AgentsRelayPhase.paired,
          peerDeviceId: 'host',
        ),
      );
    AgentsRelayLink.instance.bind(controller);
    open.value = _cloud;
    _seed(_cloud, <ChatMessage>[
      ChatMessage(role: 'user', text: 'hi'),
      ChatMessage(role: 'assistant', text: 'Verstanden, ich schaue nach.'),
    ]);
    _seed(_agent, <ChatMessage>[
      ChatMessage(role: 'user', text: 'Check my mail'),
      ChatMessage(role: 'assistant', text: 'Two new mails.'),
    ]);
  });

  tearDown(() async {
    ledger.reset();
    AgentsRelayLink.instance.reset();
    ChatStorageState.chatsById.remove(_cloud);
    ChatStorageState.chatsById.remove(_agent);
    await ChatStorageService.reset();
    ChatOrigin.reset();
  });

  /// The desktop chat the way the Agents thread view drives it: one screen,
  /// its chat switched in place, `hostRunActive` read from the ledger.
  Future<void> pumpScreen(WidgetTester tester) async {
    _silenceRecorder(tester);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[ledger, open]),
          builder: (BuildContext context, _) => ChukChatUIDesktop(
            onToggleSidebar: () {},
            selectedChatId: open.value,
            onChatIdChanged: (_) {},
            isSidebarExpanded: false,
            isCompactMode: false,
            showReasoningTokens: false,
            showModelInfo: false,
            showTps: false,
            showToolCalls: false,
            toolCallingEnabled: false,
            toolDiscoveryMode: false,
            agentsThread: true,
            hostRunActive: ledger.isRunning(open.value),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  final Finder typing = find.byKey(const ValueKey<String>('host-run-typing'));
  final Finder pill = find.byKey(
    const ValueKey<String>('messenger-typing-pill'),
  );

  /// Off the tree, and the screen's own delayed work run out.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 2));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('the dots stand below the last answer while the run goes on', (
    tester,
  ) async {
    ledger.begin(_cloud);
    await pumpScreen(tester);

    expect(typing, findsOneWidget);
    expect(find.descendant(of: typing, matching: pill), findsOneWidget);
    expect(
      tester.getTopLeft(typing).dy,
      greaterThan(
        tester.getBottomLeft(find.text('Verstanden, ich schaue nach.')).dy,
      ),
    );
    await unmount(tester);
  });

  testWidgets('run in progress, switch away and back: the dots are there', (
    tester,
  ) async {
    ledger.begin(_cloud);
    await pumpScreen(tester);
    expect(typing, findsOneWidget);

    // To the agent's thread: nothing runs there, no dots.
    open.value = _agent;
    await settle(tester);
    expect(find.text('Two new mails.'), findsOneWidget);
    expect(typing, findsNothing);
    expect(pill, findsNothing);

    // Back to the Cloud Computer: its run still goes on.
    open.value = _cloud;
    await settle(tester);
    expect(find.text('Verstanden, ich schaue nach.'), findsOneWidget);
    expect(typing, findsOneWidget);
    expect(find.descendant(of: typing, matching: pill), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the run ends: the dots go', (tester) async {
    ledger.begin(_cloud);
    await pumpScreen(tester);
    expect(typing, findsOneWidget);

    open.value = _agent;
    await settle(tester);
    // It ends while another thread is open.
    ledger.finish(_cloud, reason: 'finished');
    open.value = _cloud;
    await settle(tester);
    expect(typing, findsNothing);
    expect(pill, findsNothing);
    await unmount(tester);
  });

  testWidgets('a plain chuk_chat screen never draws them', (tester) async {
    ledger.begin(_cloud);
    _silenceRecorder(tester);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        ChukChatUIDesktop(
          onToggleSidebar: () {},
          selectedChatId: _cloud,
          onChatIdChanged: (_) {},
          isSidebarExpanded: false,
          isCompactMode: false,
          showReasoningTokens: false,
          showModelInfo: false,
          showTps: false,
          hostRunActive: true,
        ),
      ),
    );
    await settle(tester);
    expect(typing, findsNothing);
    await unmount(tester);
  });
}

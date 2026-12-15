import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/screens/mobile_agents_settings_page.dart';
import 'package:chuk_chat/features/agents/screens/agent_model_page.dart';
import 'package:chuk_chat/features/agents/roster/agent_profile_store.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/roster/agent_model.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_capabilities_service.dart';
import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/features/agents/widgets/agent_model_tile.dart';

import '../support/fake_relay_controller.dart';
import '../support/kv_cache_test_env.dart';
import '../support/test_app.dart';

/// The one agent settings content, as a page, with every destination a
/// no-op: these tests read what the page draws.
Widget _page(
  String agentId,
  AgentRosterSource source,
  AgentProfileStore store,
) {
  void none() {}
  return MobileAgentsSettingsPage(
    agentId: agentId,
    chatId: source.byId(agentId)?.threads.firstOrNull?.key,
    source: source,
    profiles: store,
    onEdit: none,
    onControls: none,
    onModel: none,
    onAutomations: none,
    onSkills: none,
    onConnectors: none,
    onSecrets: none,
    onRooms: none,
    onSettings: none,
  );
}

void main() {
  // The page runs under chuk's floating header. The header band grows by the
  // status bar, so the face must clear the band at every status-bar height,
  // not only at the zero a test gets by default.
  for (final double statusBar in <double>[0, 24, 48]) {
    testWidgets('the floating header does not cover the face with a '
        '${statusBar.toInt()} px status bar', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(top: statusBar);
      tester.view.viewPadding = FakeViewPadding(top: statusBar);
      addTearDown(tester.view.reset);
      final store = AgentProfileStore();
      final source = LocalAgentRosterSource(
        seed: <AgentsAgent>[
          const AgentsAgent(id: 'alex', name: 'Alex', threads: []),
        ],
      );
      addTearDown(store.dispose);
      addTearDown(source.dispose);

      await tester.pumpWidget(testApp(_page('alex', source, store)));
      await tester.pumpAndSettle();

      final Rect header = tester.getRect(find.byType(AppBar));
      final Rect face = tester.getRect(find.byType(AgentFace));
      expect(header.bottom, 62 + statusBar);
      expect(face.top, greaterThanOrEqualTo(header.bottom));
      expect(tester.takeException(), isNull);
    });
  }

  group('model', () {
    late Directory kv;
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      ChatModelSelectionService.instance.clearMemoryForTesting();
      AgentModel.debugCatalogue = () async => const <AgentCatalogueModel>[
        AgentCatalogueModel(
          id: 'z-ai/glm-5.3-flash',
          name: 'Z.ai: GLM 5.3 Flash',
          providers: <AgentProvider>[
            AgentProvider(slug: 'runanywhere/serverless', name: 'RunAnywhere'),
          ],
        ),
      ];
      kv = await useTempKvCache();
      await ModelCapabilitiesService.initialize();
    });
    tearDown(() async {
      AgentModel.debugCatalogue = null;
      await disposeTempKvCache(kv);
    });

    testWidgets('the settings name what the agent runs on and open its '
        'model page', (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await ChatModelSelectionService.instance.save(
        'host:alex',
        const ChatModelSelection(
          modelId: 'z-ai/glm-5.3-flash',
          providerSlug: 'runanywhere/serverless',
          reasoningEffort: 'low',
        ),
      );
      final store = AgentProfileStore();
      final source = LocalAgentRosterSource(
        seed: <AgentsAgent>[
          const AgentsAgent(
            id: 'alex',
            name: 'Alex',
            threads: <AgentsThreadInfo>[
              AgentsThreadInfo(key: 'host:alex', title: 'General'),
            ],
          ),
        ],
      );
      addTearDown(store.dispose);
      addTearDown(source.dispose);

      await tester.pumpWidget(testApp(_page('alex', source, store)));
      await tester.pumpAndSettle();
      // The model is a rare setting: it sits in "Advanced" (CHAT-152).
      await openAdvanced(tester);

      final Finder tile = find.byKey(const ValueKey<String>('settings_Model'));
      expect(tile, findsOneWidget);
      expect(
        find.descendant(
          of: tile,
          matching: find.text('RunAnywhere · Reasoning low'),
        ),
        findsOneWidget,
      );
      // Into the middle: at the top it would sit under the floating header.
      await Scrollable.ensureVisible(tester.element(tile), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byType(AgentModelPage), findsOneWidget);
    });

    testWidgets('an agent without a thread shows no model tile', (
      tester,
    ) async {
      final store = AgentProfileStore();
      final source = LocalAgentRosterSource(
        seed: <AgentsAgent>[
          const AgentsAgent(id: 'alex', name: 'Alex', threads: []),
        ],
      );
      addTearDown(store.dispose);
      addTearDown(source.dispose);
      await tester.pumpWidget(testApp(_page('alex', source, store)));
      await tester.pumpAndSettle();
      await openAdvanced(tester);
      // A plain row that runs the shell's action, not the model tile: there
      // is no thread to store a choice under.
      expect(
        find.byKey(const ValueKey<String>('settings_Model')),
        findsOneWidget,
      );
      expect(find.byType(AgentModelTile), findsNothing);
    });
  });

  // Bead chuk_chat-89vl: the row said "it lives in this app only" for an
  // agent created in the app that the host keeps and runs (Wahlradar).
  group('runs on the host', () {
    const String localId = 'local:brisk-heron:2:116636868';
    late FakeRelayController controller;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      AgentsRelayLink.instance.reset();
      controller = FakeRelayController();
    });

    tearDown(() async {
      AgentsRelayLink.instance.reset();
      await controller.dispose();
    });

    void paired() {
      controller.set(
        const AgentsRelayState(
          phase: AgentsRelayPhase.paired,
          peerDeviceId: 'laptop',
        ),
      );
      AgentsRelayLink.instance.bind(controller);
    }

    Future<String> hostRow(WidgetTester tester, AgentsAgent agent) async {
      tester.view.physicalSize = const Size(400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = AgentProfileStore();
      final source = LocalAgentRosterSource(seed: <AgentsAgent>[agent]);
      addTearDown(store.dispose);
      addTearDown(source.dispose);
      await tester.pumpWidget(testApp(_page(agent.id, source, store)));
      await tester.pumpAndSettle();
      // The host row sits in the closed "Advanced" fold (chuk_chat-pjom).
      final Finder toggle = find.byKey(
        const ValueKey<String>('settings_Advanced'),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final Finder row = find.byKey(
        const ValueKey<String>('agent_profile_host'),
      );
      expect(row, findsOneWidget);
      return find
          .descendant(of: row, matching: find.byType(Text))
          .evaluate()
          .map((Element e) => (e.widget as Text).data ?? '')
          .join(' | ');
    }

    AgentsAgent wahlradar({bool knownToHost = false}) => AgentsAgent(
      id: localId,
      name: 'Wahlradar',
      knownToHost: knownToHost,
      threads: const <AgentsThreadInfo>[
        AgentsThreadInfo(key: localId, title: 'General'),
      ],
    );

    testWidgets('an app-made agent the host keeps runs on the host', (
      tester,
    ) async {
      paired();
      final String text = await hostRow(tester, wahlradar(knownToHost: true));
      expect(text, contains('runs on the paired host'));
      expect(text, isNot(contains('this app only')));
    });

    testWidgets('the host offline is said, not "app only"', (tester) async {
      // No controller bound: the link is down.
      final String text = await hostRow(tester, wahlradar(knownToHost: true));
      expect(text, contains('offline right now'));
      expect(text, isNot(contains('this app only')));
    });

    testWidgets('a link that is not paired counts as offline', (tester) async {
      AgentsRelayLink.instance.bind(controller); // idle, not paired
      final String text = await hostRow(tester, wahlradar());
      expect(text, contains('Not confirmed'));
      expect(text, isNot(contains('this app only')));
    });

    testWidgets('"this app only" only while the host is up and does not '
        'know it', (tester) async {
      paired();
      final String text = await hostRow(tester, wahlradar());
      expect(text, contains('lives in this app only'));
    });

    testWidgets('the row follows the link going down', (tester) async {
      paired();
      expect(
        await hostRow(tester, wahlradar(knownToHost: true)),
        contains('runs on the paired host'),
      );
      controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
      await tester.pumpAndSettle();
      expect(find.textContaining('offline right now'), findsOneWidget);
    });

    test('the host listing an agent marks it as known to the host', () {
      final source = LocalAgentRosterSource(seed: <AgentsAgent>[wahlradar()]);
      addTearDown(source.dispose);
      source.applyHostNames(const <AgentsHostAgentName>[
        AgentsHostAgentName(agentId: localId, name: 'Wahlradar'),
      ], peerDeviceId: 'laptop');
      final AgentsAgent agent = source.byId(localId)!;
      expect(agent.knownToHost, isTrue);
      expect(agent.runsOnHost, isTrue);
      // Still not the host's own agent: delete stays available.
      expect(agent.onHost, isFalse);
    });

    test('a host run marks the agent as known to the host', () {
      final source = LocalAgentRosterSource(seed: <AgentsAgent>[wahlradar()]);
      addTearDown(source.dispose);
      var notified = 0;
      source.addListener(() => notified++);
      source.markKnownToHost(localId);
      source.markKnownToHost(localId);
      expect(source.byId(localId)!.runsOnHost, isTrue);
      expect(notified, 1);
    });
  });
}

/// Opens the closed "Advanced" fold of the agent settings.
Future<void> openAdvanced(WidgetTester tester) async {
  final Finder toggle = find.byKey(const ValueKey<String>('settings_Advanced'));
  await tester.ensureVisible(toggle);
  await tester.pumpAndSettle();
  await tester.tap(toggle);
  await tester.pumpAndSettle();
}

// WS-7, app side: the thread view feeds the notification layer.
//
//  * a LIVE done while the app is in the background → one local toast;
//  * a live done in the foreground → nothing (the user is watching);
//  * a REPLAYED done with `while_away` → the host's row is consumed and the
//    OS toast for the thread is cleared.
//
// The plugin and Supabase are faked through the services' seams; nothing
// here touches a platform channel.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/core/notifications/agents_notifications.dart';
import 'package:chuk_chat/core/notifications/local_notifications.dart';
import 'package:chuk_chat/core/notifications/run_notifications.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

import '../core/notifications/local_notifications_test.dart' show FakeBackend;
import '../support/fake_relay_controller.dart';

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

/// A controller that speaks the visible-ack frame (F1/F2).
class _SeenAckController extends FakeRelayController
    implements AgentsSeenAckControl {
  final List<Map<String, Object?>> seenAcks = <Map<String, Object?>>[];

  @override
  Future<void> sendSeenAck({
    String? runId,
    String? approvalId,
    String? secretRequestId,
    required bool visible,
  }) async {
    seenAcks.add(<String, Object?>{
      'run': runId,
      'approval': approvalId,
      'secret': secretRequestId,
      'visible': visible,
    });
  }
}

void main() {
  // The Agents chat core (host-run tools, relay transport), selected for this
  // flag-off test process.
  setUp(() => debugAgentsChatCoreOverride = true);
  tearDown(() => debugAgentsChatCoreOverride = null);
  // These tests model the Agents build: Agents threads take the Agents
  // store and queue (ChatOrigin). Tests run with FEATURE_AGENTS off.
  ChatOrigin.agentsEnabled = true;
  late FakeBackend backend;
  late List<String?> consumedSessions;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await VerboseService.instance.setEnabled(false);
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();

    AgentsNotifications.instance.reset();
    LocalNotifications.instance.reset();
    backend = FakeBackend();
    consumedSessions = <String?>[];
    RunNotifications.instance.configure(
      userId: () => 'user-1',
      writer: ({
        required String userId,
        String? sessionKey,
        String? runId,
        required String consumedAt,
      }) async => consumedSessions.add(sessionKey),
    );
    await AgentsNotifications.instance.initialize(
      localBackend: backend,
      startPush: false,
    );
    AgentsNotifications.instance.threadLabel = (String key) => 'Chief of Staff';
  });

  tearDown(() async {
    RunNotifications.instance.configure();
    AgentsNotifications.instance.reset();
    LocalNotifications.instance.reset();
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();
    await VerboseService.instance.setEnabled(false);
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<FakeRelayController> pumpPaired(
    WidgetTester tester, {
    FakeRelayController? use,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = use ?? FakeRelayController();
    await tester.pumpWidget(
      _app(
        AgentsThreadView(
          controllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          threadKey: 'thread-1',
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.paired,
        peerDeviceId: 'cowork-host',
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets(
    'a live done while backgrounded, preview off: one content-free toast',
    (tester) async {
      await tester.runAsync(
        () => LocalNotifications.setAnswerPreviewEnabled(false),
      );
      final controller = await pumpPaired(tester);
      AgentsNotifications.instance.lifecycleOverride = AppLifecycleState.paused;

      controller.emit(
        const AgentsRelayDone(
          reason: 'finished',
          runId: 'run-1',
          finalAnswer: 'Die Recherche ist fertig: drei Quellen.',
        ),
      );
      await tester.pumpAndSettle();

      expect(backend.shown, hasLength(1));
      expect(backend.shown.single['title'], 'Chief of Staff');
      expect(backend.shown.single['body'], LocalNotifications.defaultBody);
    },
  );

  testWidgets('a live done while backgrounded, preview on (default): one '
      'toast with a preview', (tester) async {
    final controller = await pumpPaired(tester);
    AgentsNotifications.instance.lifecycleOverride = AppLifecycleState.paused;

    controller.emit(
      const AgentsRelayDone(
        reason: 'finished',
        runId: 'run-1',
        finalAnswer: 'Die Recherche ist fertig: drei Quellen.',
      ),
    );
    await tester.pumpAndSettle();

    expect(backend.shown, hasLength(1));
    expect(backend.shown.single['title'], 'Chief of Staff');
    expect(
      backend.shown.single['body'],
      'Die Recherche ist fertig: drei Quellen.',
    );
    expect(backend.shown.single['tag'], 'thread-1');
    expect(controller.ackedRunIds, <String>['run-1'], reason: 'ack still sent');
  });

  testWidgets('a live done in the foreground shows nothing', (tester) async {
    final controller = await pumpPaired(tester);
    AgentsNotifications.instance.lifecycleOverride = AppLifecycleState.resumed;

    controller.emit(const AgentsRelayDone(reason: 'finished', runId: 'run-2'));
    await tester.pumpAndSettle();

    expect(backend.shown, isEmpty);
  });

  testWidgets(
    'a replayed while_away done consumes the row and clears the toast',
    (tester) async {
      final controller = await pumpPaired(tester);
      // The user sees the thread: the answer is on screen (CHAT-382 clears
      // only then; the background case is the next test).
      AgentsNotifications.instance.lifecycleOverride =
          AppLifecycleState.resumed;
      AgentsNotifications.instance.threadOnScreen = (String key) =>
          key == 'thread-1';

      controller.emit(
        const AgentsRelayDone(
          reason: 'finished',
          replay: true,
          whileAway: true,
          runId: 'run-old',
        ),
      );
      controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
      await tester.pumpAndSettle();

      expect(backend.shown, isEmpty, reason: 'a replay is never toasted');
      expect(consumedSessions, <String?>['thread-1']);
      expect(backend.cancelled.map((c) => c.$2), contains('thread-1'));
      final cancelledBefore = backend.cancelled.length;

      // Acted on once (review F8): a later loader change — here the host's
      // run_state — must not consume or cancel again, or a fresh toast for the
      // NEXT run would be cancelled on sight.
      controller.emit(
        const AgentsRelayRunState(sessionKey: 'thread-1', state: 'idle'),
      );
      await tester.pumpAndSettle();
      expect(consumedSessions, <String?>['thread-1']);
      expect(backend.cancelled, hasLength(cancelledBefore));
    },
  );

  testWidgets(
    'CHAT-382: a while_away replay in the background keeps the toast until '
    'the thread is on screen',
    (tester) async {
      final controller = await pumpPaired(tester);
      bool onScreen = false;
      AgentsNotifications.instance.threadOnScreen = (String key) =>
          onScreen && key == 'thread-1';
      AgentsNotifications.instance.lifecycleOverride = AppLifecycleState.paused;

      // A push woke the relay; the run replays while the app is away.
      controller.emit(
        const AgentsRelayDone(
          reason: 'finished',
          replay: true,
          whileAway: true,
          runId: 'run-old',
        ),
      );
      controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
      await tester.pumpAndSettle();

      expect(backend.shown, isEmpty, reason: 'a replay is never toasted');
      expect(consumedSessions, isEmpty);
      expect(backend.cancelled, isEmpty);
      expect(AgentsNotifications.instance.isClearPending('thread-1'), isTrue);

      // Back in front with this thread shown: now the row and toast go.
      AgentsNotifications.instance.lifecycleOverride =
          AppLifecycleState.resumed;
      onScreen = true;
      await tester.runAsync(AgentsNotifications.instance.flushPending);
      await tester.pumpAndSettle();
      expect(consumedSessions, <String?>['thread-1']);
      expect(backend.cancelled.map((c) => c.$2), contains('thread-1'));
      expect(AgentsNotifications.instance.isClearPending('thread-1'), isFalse);
    },
  );

  testWidgets(
    'F1: a done the user does not see sends no ack until the thread is seen',
    (tester) async {
      final controller = _SeenAckController();
      await pumpPaired(tester, use: controller);
      bool onScreen = false;
      AgentsNotifications.instance.threadOnScreen = (String key) => onScreen;
      AgentsNotifications.instance.lifecycleOverride =
          AppLifecycleState.resumed;

      controller.emit(
        const AgentsRelayDone(reason: 'finished', runId: 'run-9'),
      );
      await tester.pump();
      expect(controller.seenAcks, isEmpty, reason: 'not on screen: no ack');
      expect(controller.ackedRunIds, isEmpty);

      onScreen = true;
      await tester.pump(const Duration(seconds: 2));
      expect(controller.seenAcks, <Map<String, Object?>>[
        <String, Object?>{
          'run': 'run-9',
          'approval': null,
          'secret': null,
          'visible': true,
        },
      ]);
      await tester.pump(const Duration(seconds: 20));
      expect(controller.seenAcks, hasLength(1));
    },
  );

  testWidgets('F1: a done that is not seen in time is never acked', (
    tester,
  ) async {
    final controller = _SeenAckController();
    await pumpPaired(tester, use: controller);
    AgentsNotifications.instance.threadOnScreen = (String key) => false;
    controller.emit(const AgentsRelayDone(reason: 'finished', runId: 'run-8'));
    await tester.pump(const Duration(seconds: 16));
    AgentsNotifications.instance.threadOnScreen = (String key) => true;
    await tester.pump(const Duration(seconds: 2));
    expect(controller.seenAcks, isEmpty);
  });
}

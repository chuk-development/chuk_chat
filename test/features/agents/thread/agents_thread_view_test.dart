import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_mobile.dart';
import 'package:chuk_chat/features/settings/services/mobile_chat_preferences.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/chat/services/chat_reaction_service.dart';
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart';
import 'package:chuk_chat/features/agents/pairing/agents_device_keys.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/thread/agents_queued_marks.dart';
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';
import 'package:chuk_chat/features/chat/offline/offline_retry_manager.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/settings/services/app_theme_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/ask_user_card.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart'
    show MessageBubble;
import 'package:chuk_chat/features/agents/thread/agents_thread_header.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_modes.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

import '../../../support/fake_relay_controller.dart';

/// In-memory secure backend so the store round-trips with no platform channel.
class _MemoryStore implements AgentsSecureKeyValueStore {
  final Map<String, String> map = <String, String>{};

  @override
  Future<String?> read(String key) async => map[key];

  @override
  Future<void> write(String key, String value) async => map[key] = value;

  @override
  Future<void> delete(String key) async => map.remove(key);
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

/// The app shell the imported chat screen expects around it: localisations and
/// a desktop-sized window.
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

void main() {
  // The Agents chat core (host-run tools, relay transport), selected for this
  // flag-off test process.
  setUp(() => debugAgentsChatCoreOverride = true);
  tearDown(() => debugAgentsChatCoreOverride = null);
  // These tests model the Agents build: Agents threads take the Agents
  // store and queue (ChatOrigin). Tests run with FEATURE_AGENTS off.
  ChatOrigin.agentsEnabled = true;
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await VerboseService.instance.setEnabled(false);
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();
  });

  tearDown(() async {
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();
    await VerboseService.instance.setEnabled(false);
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<FakeRelayController> pumpView(
    WidgetTester tester, {
    String threadKey = 'default',
    Size size = const Size(1400, 900),
    List<bool>? runStates,
    VoidCallback? onOpenModelScreen,
    bool phoneLayout = false,
    String devHostUrl = '',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = FakeRelayController();
    await tester.pumpWidget(
      _app(
        AgentsThreadView(
          phoneLayout: phoneLayout,
          devHostUrl: devHostUrl,
          controllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          threadKey: threadKey,
          onOpenModelScreen: onOpenModelScreen,
          onRunStateChanged: runStates == null
              ? null
              : (threadKey, running) => runStates.add(running),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  // ==========================================================================
  // Pairing / connect / reconnect — the transport half.
  // ==========================================================================

  testWidgets('only this thread’s questions replace the composer', (
    tester,
  ) async {
    final modes = AgentsThreadModes.instance;
    modes.reset();
    addTearDown(modes.reset);
    await pumpView(tester, threadKey: 'here');
    final chat = find.byType(ChukChatUIDesktop);
    final before = tester.widget<ChukChatUIDesktop>(chat);

    void ask(String key) => modes.ingest(<String, dynamic>{
      'type': 'question_request',
      'question_id': 'ask-$key',
      'session_key': key,
      'questions': [
        {
          'id': 'choice',
          'question': 'Which colour?',
          'options': [
            {'label': 'Red'},
            {'label': 'Blue'},
          ],
        },
      ],
    });

    ask('other');
    await tester.pump();
    expect(tester.widget<ChukChatUIDesktop>(chat), same(before));
    expect(find.text('Which colour?'), findsNothing);

    ask('here');
    await tester.pump();
    expect(find.text('Which colour?'), findsOneWidget);

    modes.ingest(<String, dynamic>{'type': 'done', 'session_key': 'here'});
    await tester.pump();
    expect(find.text('Which colour?'), findsNothing);
  });

  testWidgets('phone chat never displays the bottom transport form', (
    tester,
  ) async {
    final controller = await pumpView(
      tester,
      phoneLayout: true,
      size: const Size(390, 844),
    );
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
    await tester.pump();
    expect(find.text('Forget'), findsNothing);
    expect(find.text('Reconnect'), findsNothing);
    expect(find.byType(ChukChatUIMobile), findsOneWidget);
  });

  testWidgets('chat mounts before controller initialization finishes', (
    tester,
  ) async {
    final ready = Completer<AgentsRelayController>();
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        AgentsThreadView(
          controllerBuilder: () => ready.future,
          sessionSource: const _FakeSessionSource(),
        ),
      ),
    );
    // Two pumps, not one: the chat area waits for the local chat cache to be
    // read once before it mounts the screen, or the screen would look its
    // thread up, miss, and drop the history for good (bead cowork-8yb). What
    // the test is about is unchanged — that is still well before the
    // controller is ready.
    await tester.pump();
    await tester.pump();
    expect(find.byType(ChukChatUIDesktop), findsOneWidget);
    final chatState = tester.state(find.byType(ChukChatUIDesktop));
    ready.complete(FakeRelayController());
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(ChukChatUIDesktop)), same(chatState));
  });

  testWidgets('shows the connect affordance when disconnected', (tester) async {
    await pumpView(tester);

    // The one product path is the QR code. No address, no port, no code
    // field and no transport wording.
    expect(
      find.byKey(const ValueKey<String>('agents-add-computer')),
      findsOneWidget,
    );
    expect(find.text('Add your computer to start chatting.'), findsOneWidget);
    expect(find.textContaining('ws://'), findsNothing);
    expect(find.textContaining('127.0.0.1'), findsNothing);
    expect(find.widgetWithText(TextField, 'Host'), findsNothing);
    expect(find.widgetWithText(TextField, 'Pairing code'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
    // Local history remains readable before a host is available.
    expect(find.byType(ChukChatUIDesktop), findsOneWidget);
  });

  testWidgets('the manual host fields exist only behind the dev define', (
    tester,
  ) async {
    await pumpView(tester, devHostUrl: 'ws://127.0.0.1:8787');

    expect(find.text('ws://127.0.0.1:8787'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Pairing code'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Connect'), findsOneWidget);
  });

  testWidgets('connecting shows nothing but the header dot', (tester) async {
    final controller = await pumpView(tester);
    controller.set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.connecting,
        detail: 'Connecting…',
      ),
    );
    await tester.pump();

    // The app always reconnects on its own, so a connect in flight is not news:
    // no progress bar, no status line. The whole state is the dot in the
    // header (bead cowork-y6q).
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Connecting…'), findsNothing);
  });

  testWidgets('error phase surfaces the failure detail on the connect bar', (
    tester,
  ) async {
    final controller = await pumpView(tester);
    controller.set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.error,
        detail: 'Pairing failed (macMismatch)',
      ),
    );
    await tester.pump();

    // A sentence a person can act on, never the relay's raw detail.
    expect(
      find.text('Pairing did not work. Scan the code on your computer again.'),
      findsOneWidget,
    );
    expect(find.textContaining('macMismatch'), findsNothing);
  });

  testWidgets('a raw transport error never reaches the screen', (tester) async {
    final controller = await pumpView(tester);
    controller.set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.closed,
        detail: 'Bad state: Host closed the connection during pairing',
      ),
    );
    await tester.pump();

    expect(find.textContaining('Bad state'), findsNothing);
    expect(find.textContaining('Host closed'), findsNothing);
  });

  testWidgets('tapping Connect runs connect, provisions, and shows the chat', (
    tester,
  ) async {
    final controller = await pumpView(
      tester,
      devHostUrl: 'ws://127.0.0.1:8787',
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Pairing code'),
      'chan1234-428913',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();

    expect(controller.connectCalls, 1);
    expect(controller.provisioned, isTrue);
    expect(find.byType(ChukChatUIDesktop), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
    // Nothing sits on top of the chat.
    expect(find.textContaining('Connected to'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('a paired transport reports the host device id once', (
    tester,
  ) async {
    final peers = <String>[];
    final controller = FakeRelayController();
    await tester.pumpWidget(
      _app(
        AgentsThreadView(
          controllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          onPaired: peers.add,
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

    expect(peers, <String>['cowork-host']);
  });

  group('persistent pairing', () {
    Future<AgentsPairingStore> seededStore() async {
      final store = AgentsPairingStore(backend: _MemoryStore());
      final hostPub = await (await AgentsDeviceKeys.generate())
          .extractPublicKey();
      await store.savePairing(
        AgentsStoredPairing(
          hostUrl: Uri.parse('ws://10.0.0.9:8787'),
          channelId: 'cowork00deadbeef',
          channelKey: Uint8List(32),
          peerDeviceId: 'cowork-host',
          peerPublicKey: hostPub,
        ),
      );
      return store;
    }

    /// [hostAway] makes every reconnect fail, so the view keeps trying and
    /// keeps missing — the only way the reconnect bar is supposed to come back.
    Future<(List<FakeRelayController>, AgentsPairingStore)> pumpPersistent(
      WidgetTester tester, {
      bool hostAway = false,
      bool? linkAnswers,
      bool probeThrows = false,
    }) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = await seededStore();
      final controllers = <FakeRelayController>[];
      await tester.pumpWidget(
        _app(
          AgentsThreadView(
            controllerBuilder: () async {
              final c =
                  (linkAnswers == null
                        ? FakeRelayController()
                        : _ProbingRelayController(
                            linkAnswers,
                            throws: probeThrows,
                          ))
                    ..reconnectFails = hostAway;
              controllers.add(c);
              return c;
            },
            sessionSource: const _FakeSessionSource(),
            pairingStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (controllers, store);
    }

    /// Lets the view's own reconnect loop run against a host that is not
    /// answering, long enough for it to give up and put the way out back on
    /// screen. The bar counts failures, not drops: one drop is a hiccup the
    /// app fixes by itself.
    Future<void> letTheReconnectsFail(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 10));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('resume replaces a suspended paired socket immediately', (
      tester,
    ) async {
      final (controllers, _) = await pumpPersistent(tester);
      final before = controllers.length;
      final state = tester.state<AgentsThreadViewState>(
        find.byType(AgentsThreadView),
      );
      state.didChangeAppLifecycleState(AppLifecycleState.paused);
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(controllers.length, before + 1);
      expect(controllers.last.reconnectCalls, 1);
    });

    // Bead chuk_chat-kl8x: the way back from the background must not throw a
    // live socket away. The run's final answer is on it (or still buffered on
    // it); a new dial, sign-in, handshake and replay is what made the reader
    // wait about five seconds on the old screen.
    testWidgets(
      'resume keeps a socket that still answers and only reconciles',
      (tester) async {
        final (controllers, _) = await pumpPersistent(
          tester,
          linkAnswers: true,
        );
        final live = controllers.single as _ProbingRelayController;
        final reconnectsBefore = live.reconnectCalls;
        final replaysBefore = live.replayRequests.length;
        final state = tester.state<AgentsThreadViewState>(
          find.byType(AgentsThreadView),
        );
        state.didChangeAppLifecycleState(AppLifecycleState.paused);
        state.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pump();

        expect(live.probes, 1);
        expect(controllers, hasLength(1), reason: 'no second controller');
        expect(live.reconnectCalls, reconnectsBefore, reason: 'no new dial');
        expect(
          live.replayRequests.length,
          replaysBefore + 1,
          reason: 'a delta replay reconciles in the background',
        );
        expect(AgentsRelayLink.instance.controller.value, same(live));

        // The host answers the replay: the socket is confirmed end to end,
        // and the probation timer must not replace it later.
        live.emit(
          const AgentsRelayRunState(sessionKey: 'default', state: 'idle'),
        );
        await tester.pump(AgentsThreadViewState.resumeHostAnswerTimeout * 2);
        await tester.pump();
        expect(controllers, hasLength(1), reason: 'host answered, kept');
        expect(live.reconnectCalls, reconnectsBefore);
      },
    );

    // The relay answers the probe itself, so a pong does not prove the host.
    // A host that restarted while the app was away (and signed in to the
    // relay again under the same device id) drops the sealed replay. With no
    // host answer in time, the kept socket is replaced after all.
    testWidgets(
      'resume replaces a kept socket when the host does not answer the replay',
      (tester) async {
        final (controllers, _) = await pumpPersistent(
          tester,
          linkAnswers: true,
        );
        final live = controllers.single as _ProbingRelayController;
        final state = tester.state<AgentsThreadViewState>(
          find.byType(AgentsThreadView),
        );
        state.didChangeAppLifecycleState(AppLifecycleState.paused);
        state.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pump();
        expect(controllers, hasLength(1), reason: 'kept at first');

        // Not yet: the fallback waits out its timeout, it does not block.
        await tester.pump(
          AgentsThreadViewState.resumeHostAnswerTimeout -
              const Duration(milliseconds: 100),
        );
        expect(controllers, hasLength(1));

        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        await tester.pump();
        expect(live.probes, 1);
        expect(controllers, hasLength(2), reason: 'forced reconnect');
        expect(controllers.last.reconnectCalls, 1);
      },
    );

    testWidgets('resume replaces a socket that does not answer', (
      tester,
    ) async {
      final (controllers, _) = await pumpPersistent(tester, linkAnswers: false);
      final dead = controllers.single as _ProbingRelayController;
      final state = tester.state<AgentsThreadViewState>(
        find.byType(AgentsThreadView),
      );
      state.didChangeAppLifecycleState(AppLifecycleState.paused);
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(dead.probes, 1);
      expect(controllers, hasLength(2));
      expect(controllers.last.reconnectCalls, 1);
    });

    testWidgets('resume replaces a socket whose probe throws', (tester) async {
      final (controllers, _) = await pumpPersistent(
        tester,
        linkAnswers: true,
        probeThrows: true,
      );
      final dead = controllers.single as _ProbingRelayController;
      final state = tester.state<AgentsThreadViewState>(
        find.byType(AgentsThreadView),
      );
      state.didChangeAppLifecycleState(AppLifecycleState.paused);
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(dead.probes, 1);
      expect(controllers, hasLength(2));
      expect(controllers.last.reconnectCalls, 1);
    });

    testWidgets('a stored pairing auto-reconnects with no code form', (
      tester,
    ) async {
      final (controllers, _) = await pumpPersistent(tester);

      // No code form; it reconnected on its own and provisioned the account.
      expect(controllers.single.reconnectCalls, 1);
      expect(controllers.single.provisioned, isTrue);
      expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
      expect(find.widgetWithText(TextField, 'Host'), findsNothing);
      expect(find.byType(ChukChatUIDesktop), findsOneWidget);
      // Nothing on top: the connection is not the user's business.
      expect(find.textContaining('Connected to'), findsNothing);
    });

    testWidgets(
      'one dropped connection says nothing and comes back by itself',
      (tester) async {
        final (controllers, _) = await pumpPersistent(tester);

        // The socket drops on its own — no user action, and no button to press.
        final chatState = tester.state(find.byType(ChukChatUIDesktop));
        controllers.single.set(
          const AgentsRelayState(
            phase: AgentsRelayPhase.closed,
            detail: 'Host closed the connection',
          ),
        );
        await tester.pump();

        // Nothing appears. A bar that shows up for a second on every hiccup
        // reads as breakage in an app that is already fixing itself
        // (bead cowork-y6q); the header dot carries the state.
        expect(find.widgetWithText(FilledButton, 'Reconnect'), findsNothing);
        expect(find.widgetWithText(TextButton, 'Forget'), findsNothing);
        expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
        expect(find.widgetWithText(TextField, 'Pairing code'), findsNothing);
        expect(tester.state(find.byType(ChukChatUIDesktop)), same(chatState));

        // And it comes back by itself after the backoff — a fresh controller
        // reconnects with no code and no tap.
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(controllers.length, greaterThan(1));
        expect(controllers.last.reconnectCalls, 1);
        expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
        expect(tester.state(find.byType(ChukChatUIDesktop)), same(chatState));
      },
    );

    testWidgets(
      'a host that stays away brings the reconnect bar back, never a code form',
      (tester) async {
        final (_, _) = await pumpPersistent(tester, hostAway: true);
        final chatState = tester.state(find.byType(ChukChatUIDesktop));

        // Nothing while it is still trying.
        expect(find.widgetWithText(FilledButton, 'Reconnect'), findsNothing);

        // It keeps missing: this is no longer a hiccup, so the user gets the
        // way out again.
        await letTheReconnectsFail(tester);

        // Still paired (stored), so the code form stays gone; the bottom bar
        // offers Reconnect. Removing the computer is one step away, in the
        // overflow menu, never a button beside Reconnect.
        expect(find.widgetWithText(FilledButton, 'Reconnect'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('agents-reconnect-spinner')),
          findsOneWidget,
        );
        expect(find.widgetWithText(TextButton, 'Forget'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('agents-reconnect-more')),
          findsOneWidget,
        );
        expect(find.widgetWithText(FilledButton, 'Connect'), findsNothing);
        expect(find.widgetWithText(TextField, 'Pairing code'), findsNothing);
        // The conversation was never disturbed by any of it.
        expect(tester.state(find.byType(ChukChatUIDesktop)), same(chatState));
      },
    );

    testWidgets(
      'a view disposed while its reconnect rebuilds the transport stays quiet '
      '(F6)',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = await seededStore();
        final first = FakeRelayController();
        // The rebuilt transport takes a while (a real client generates a key).
        final gate = Completer<AgentsRelayController>();
        var builds = 0;
        await tester.pumpWidget(
          _app(
            AgentsThreadView(
              controllerBuilder: () => ++builds == 1
                  ? Future<AgentsRelayController>.value(first)
                  : gate.future,
              sessionSource: const _FakeSessionSource(),
              pairingStore: store,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(first.reconnectCalls, 1);

        // The socket drops; the backoff timer fires and the rebuild starts.
        first.set(
          const AgentsRelayState(
            phase: AgentsRelayPhase.closed,
            detail: 'Host closed the connection',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(builds, 2);

        // The view goes away mid-await (the user navigated on). When the
        // transport finally arrives, no setState may land on a disposed state —
        // that would fail this test with a FlutterError.
        await tester.pumpWidget(const SizedBox.shrink());
        gate.complete(FakeRelayController());
        await tester.pumpAndSettle();
      },
    );

    // CHAT-220, requirement 1: the redial half of the 10 s bar. The socket
    // half (how fast a drop becomes a close) is in
    // test/services/agents/agents_relay_rejoin_test.dart.
    testWidgets('a dropped link (own socket, relay redeploy) is dialled again '
        'within half a second', (tester) async {
      final (controllers, _) = await pumpPersistent(tester);
      controllers.single.set(
        const AgentsRelayState(phase: AgentsRelayPhase.closed),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(controllers, hasLength(2));
      expect(controllers.last.reconnectCalls, 1);
      expect(controllers.last.state.value.phase, AgentsRelayPhase.paired);
    });

    // CHAT-444: a link that was up is dialled again with no wait.
    testWidgets('a settled link that drops is dialled again at once', (
      tester,
    ) async {
      final (controllers, _) = await pumpPersistent(tester);
      await tester.pump(const Duration(seconds: 8)); // A watchdog tick.
      controllers.single.set(
        const AgentsRelayState(phase: AgentsRelayPhase.closed),
      );
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(controllers, hasLength(2));
      expect(controllers.last.state.value.phase, AgentsRelayPhase.paired);
    });

    // CHAT-444: the view dialled the computer used last while the shell was
    // still restoring the selection. The switch to the other computer came in
    // the middle of that dial and was dropped, so the open Sidekick stayed on
    // "Connecting…" with a link to a computer it does not live on.
    testWidgets('a switch to another computer in the middle of a dial is '
        'followed at once', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await seededStore();
      final hostPub = await (await AgentsDeviceKeys.generate())
          .extractPublicKey();
      await store.savePairing(
        AgentsStoredPairing(
          hostUrl: Uri.parse('ws://10.0.0.10:8787'),
          channelId: 'cowork00cafecafe',
          channelKey: Uint8List(32),
          peerDeviceId: 'cowork-host',
          peerPublicKey: hostPub,
        ),
      );
      const String second = 'local:cowork00cafecafe';
      final controllers = <_GatedRelayController>[];
      Widget view(String? hostId) => _app(
        AgentsThreadView(
          controllerBuilder: () async {
            final c = _GatedRelayController(open: controllers.isNotEmpty);
            controllers.add(c);
            return c;
          },
          sessionSource: const _FakeSessionSource(),
          pairingStore: store,
          hostId: hostId,
        ),
      );
      await tester.pumpWidget(view(null));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(controllers.single.dialled.single.channelId, 'cowork00deadbeef');

      await tester.pumpWidget(view(second));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(controllers, hasLength(2));
      expect(controllers.last.dialled.single.hostId, second);
      expect(controllers.last.state.value.isPaired, isTrue);

      // The first dial ends late. It changes nothing any more.
      controllers.first.gate.completeError(StateError('replaced'));
      await tester.pumpAndSettle();
      expect(controllers, hasLength(2));
      expect(AgentsRelayLink.instance.controller.value, same(controllers.last));
      expect(AgentsRelayLinks.instance.primaryHostId, second);
    });

    testWidgets('while the relay is down, dials come at most ~4 s apart, and '
        'the link is back within 5 s of the relay', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await seededStore();
      var relayDown = false;
      final controllers = <FakeRelayController>[];
      await tester.pumpWidget(
        _app(
          AgentsThreadView(
            controllerBuilder: () async {
              final c = FakeRelayController()..reconnectFails = relayDown;
              controllers.add(c);
              return c;
            },
            sessionSource: const _FakeSessionSource(),
            pairingStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The relay goes away for a minute (a redeploy that takes long).
      relayDown = true;
      controllers.last.set(
        const AgentsRelayState(phase: AgentsRelayPhase.closed),
      );
      final int before = controllers.length;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      final int dials = controllers.length - before;
      // Capped backoff: at least one dial per ~4.25 s, and no spam either.
      expect(dials, inInclusiveRange(60 ~/ 5, 60));

      // The relay is back: the next dial lands within the cap.
      relayDown = false;
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(controllers.last.state.value.phase, AgentsRelayPhase.paired);
      // A dial that failed on the network never says "offline".
      expect(find.textContaining('are offline'), findsNothing);
    });

    testWidgets('only the relay saying so makes the bar say "offline"', (
      tester,
    ) async {
      addTearDown(() => AgentsCloudRelaySocket.debugSetOfflineHosts({}));
      final (_, _) = await pumpPersistent(tester, hostAway: true);
      await letTheReconnectsFail(tester);
      expect(find.text('Connecting…'), findsWidgets);
      expect(find.textContaining('are offline'), findsNothing);

      AgentsCloudRelaySocket.debugSetOfflineHosts(<String>{'cowork-host'});
      await tester.pump();
      expect(
        find.text(
          'Your Sidekicks are offline. They connect again when your computer '
          'is on.',
        ),
        findsOneWidget,
      );
      AgentsCloudRelaySocket.debugSetOfflineHosts(<String>{});
      await tester.pump();
      expect(find.textContaining('are offline'), findsNothing);
    });

    testWidgets('a dropped connection does NOT end a run on the host', (
      tester,
    ) async {
      final (controllers, _) = await pumpPersistent(tester);
      // A run is in flight on the host, adopted or started by this client.
      AgentsRunLedger.instance.begin('default');

      controllers.single.set(
        const AgentsRelayState(phase: AgentsRelayPhase.closed),
      );
      await tester.pump();

      // A run belongs to the host process, not to the socket.
      expect(AgentsRunLedger.instance.isRunning('default'), isTrue);
    });

    testWidgets('cancelling "Remove this computer" keeps the pairing', (
      tester,
    ) async {
      final (_, store) = await pumpPersistent(tester, hostAway: true);
      await letTheReconnectsFail(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('agents-reconnect-more')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove this computer…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(await store.loadPairing(), isNotNull);
    });

    testWidgets('confirmed removal deletes the pairing and returns to the '
        'code form', (tester) async {
      final (_, store) = await pumpPersistent(tester, hostAway: true);
      // The menu lives on the bar, and the bar only comes back once the app
      // has tried and failed to reconnect on its own.
      await letTheReconnectsFail(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('agents-reconnect-more')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove this computer…'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('agents-remove-computer-confirm')),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      // The trust is gone and the way to add the computer is back.
      expect(await store.loadPairing(), isNull);
      expect(
        find.byKey(const ValueKey<String>('agents-add-computer')),
        findsOneWidget,
      );
      expect(find.text('Add your computer to start chatting.'), findsOneWidget);
    });
  });

  // ==========================================================================
  // The window: the imported chat UI, live on the relay.
  // ==========================================================================

  group('the imported chat, live', () {
    testWidgets(
      'host typing survives phone remount and reconnect until host idle',
      (tester) async {
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        var controller = await pumpView(
          tester,
          phoneLayout: true,
          threadKey: 'host-typing',
          size: const Size(420, 900),
        );
        expect(find.byKey(const ValueKey('host-run-typing')), findsNothing);
        controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
        await tester.pumpAndSettle();
        controller.emit(
          const AgentsRelayRunState(
            sessionKey: 'host-typing',
            state: 'running',
            prompt: 'Still working',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('host-run-typing')), findsOneWidget);
        controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('host-run-typing')), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await _flushIdleTimers(tester);
        controller = await pumpView(
          tester,
          phoneLayout: true,
          threadKey: 'host-typing',
          size: const Size(420, 900),
        );
        expect(find.byKey(const ValueKey('host-run-typing')), findsOneWidget);
        controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
        await tester.pumpAndSettle();
        controller.emit(
          const AgentsRelayRunState(sessionKey: 'host-typing', state: 'idle'),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('host-run-typing')), findsNothing);
        expect(AgentsRunLedger.instance.isRunning('host-typing'), isFalse);
        controller.emit(
          const AgentsRelayRunState(
            sessionKey: 'host-typing',
            state: 'running',
            prompt: 'Next run',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('host-run-typing')), findsOneWidget);
        final replayCount = controller.replayRequests.length;
        controller.emit(
          const AgentsRelayDone(
            sessionKey: 'host-typing',
            finalAnswer: 'Finished',
            reason: 'finished',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('host-run-typing')), findsNothing);
        expect(AgentsRunLedger.instance.isRunning('host-typing'), isFalse);
        expect(controller.replayRequests.length, greaterThan(replayCount));
        await tester.pumpWidget(const SizedBox.shrink());
        await _flushIdleTimers(tester);
      },
    );

    testWidgets('phone reaction survives transcript remount and toggles off', (
      tester,
    ) async {
      final reactions = ChatReactionService.instance;
      reactions.clearMemoryForTesting();
      final controller = await pumpView(
        tester,
        phoneLayout: true,
        threadKey: 'reaction-chat',
        size: const Size(420, 900),
      );
      controller.set(
        const AgentsRelayState(
          phase: AgentsRelayPhase.paired,
          peerDeviceId: 'cowork-host',
        ),
      );
      await tester.pumpAndSettle();
      controller.emit(
        const AgentsRelayRunState(sessionKey: 'reaction-chat', state: 'idle'),
      );
      controller.emit(
        const AgentsRelayUser('A message worth reacting to', mid: 1),
      );
      controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
      await tester.pumpAndSettle();
      MessageBubble bubble() => tester
          .widgetList<MessageBubble>(find.byType(MessageBubble))
          .firstWhere((b) => b.message == 'A message worth reacting to');
      expect(bubble().onReaction, isNotNull);
      bubble().onReaction!('❤️');
      await tester.pumpAndSettle();
      expect(bubble().reaction, '❤️');
      await tester.pumpWidget(const SizedBox.shrink());
      await _flushIdleTimers(tester);
      reactions.clearMemoryForTesting();
      await pumpView(
        tester,
        phoneLayout: true,
        threadKey: 'reaction-chat',
        size: const Size(420, 900),
      );
      await tester.pumpAndSettle();
      expect(bubble().reaction, '❤️');
      bubble().onReaction!('❤️');
      await tester.pumpAndSettle();
      expect(bubble().reaction, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await _flushIdleTimers(tester);
      reactions.clearMemoryForTesting();
    });

    testWidgets(
      'mobile restores and refreshes this chats provider independently',
      (tester) async {
        final store = ChatModelSelectionService.instance;
        store.clearMemoryForTesting();
        await store.save(
          'scope-a',
          const ChatModelSelection(modelId: 'same-model', providerSlug: 'one'),
        );
        await store.save(
          'scope-b',
          const ChatModelSelection(modelId: 'same-model', providerSlug: 'two'),
        );
        await pumpView(
          tester,
          phoneLayout: true,
          threadKey: 'scope-a',
          size: const Size(420, 900),
        );
        ChukChatUIMobileState screen() =>
            tester.state<ChukChatUIMobileState>(find.byType(ChukChatUIMobile));
        expect(screen().debugModelId, 'same-model');
        expect(screen().debugProviderSlug, 'one');
        await store.save(
          'scope-a',
          const ChatModelSelection(
            modelId: 'same-model',
            providerSlug: 'three',
          ),
        );
        await tester.pumpAndSettle();
        expect(screen().debugProviderSlug, 'three');
        expect((await store.load('scope-b'))!.providerSlug, 'two');
        await tester.pumpWidget(const SizedBox.shrink());
        store.clearMemoryForTesting();
      },
    );

    testWidgets('phone transcript starts quiet and updates details live', (
      tester,
    ) async {
      final preferences = MobileChatPreferences.instance;
      // This integration checks the presentation listener, not disk writes.
      // Persistence has separate service tests; a process-wide pending prefs
      // future can otherwise belong to an earlier widget test's FakeAsync.
      void update({bool thinking = false, bool activity = false}) {
        preferences.showThinking = thinking;
        preferences.showActivity = activity;
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        preferences.notifyListeners();
      }

      update();
      addTearDown(() {
        preferences.showThinking = false;
        preferences.showActivity = false;
      });
      await pumpView(tester, phoneLayout: true, size: const Size(420, 900));
      ChukChatUIMobile screen() =>
          tester.widget<ChukChatUIMobile>(find.byType(ChukChatUIMobile));
      expect(screen().messengerMode, isTrue);
      expect(screen().showReasoningTokens, isFalse);
      expect(screen().showToolCalls, isFalse);
      expect(screen().showModelInfo, isFalse);
      expect(screen().showTps, isFalse);
      expect(screen().toolCallingEnabled, isFalse);

      update(activity: true);
      await tester.pumpAndSettle();
      expect(screen().showToolCalls, isTrue);
      expect(screen().showReasoningTokens, isFalse);
      update(thinking: true, activity: true);
      await tester.pumpAndSettle();
      expect(screen().showReasoningTokens, isTrue);
      expect(screen().toolCallingEnabled, isFalse);
    });

    Future<FakeRelayController> pumpPaired(
      WidgetTester tester, {
      String threadKey = 'thread-1',
      List<bool>? runStates,
    }) async {
      final controller = await pumpView(
        tester,
        threadKey: threadKey,
        runStates: runStates,
      );
      controller.set(
        const AgentsRelayState(
          phase: AgentsRelayPhase.paired,
          peerDeviceId: 'cowork-host',
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    testWidgets('the paired body IS the imported chat screen, on this thread', (
      tester,
    ) async {
      await pumpPaired(tester);

      final screen = tester.widget<ChukChatUIDesktop>(
        find.byType(ChukChatUIDesktop),
      );
      // One id: the screen's chat id, the executor's session key, the cache row.
      expect(screen.selectedChatId, 'thread-1');
      // The host runs every tool; the client must never dispatch one.
      expect(screen.toolCallingEnabled, isFalse);
      expect(screen.toolDiscoveryMode, isFalse);
      // Quiet by default (§ "quiet by default, full log on demand").
      expect(screen.showToolCalls, isFalse);
      expect(screen.showTps, isFalse);
      // The thinking block is part of verbose: the quiet view shows only the
      // answer (owner, 2026-12-07).
      expect(screen.showReasoningTokens, isFalse);
      // The first message starts below the header's band, fade included, so
      // neither a chip nor the fade ever covers it.
      expect(screen.topInset, kAgentsThreadHeaderInset);
      expect(
        kAgentsThreadHeaderInset,
        greaterThanOrEqualTo(
          tester.getRect(find.byType(AgentsThreadHeader)).bottom -
              tester.getRect(find.byType(ChukChatUIDesktop)).top,
        ),
      );
      // And the link now points at this thread, for a caller with no chat id.
      expect(AgentsRelayLink.instance.sessionKey.value, 'thread-1');
      expect(AgentsRelayLink.instance.controller.value, isNotNull);
    });

    testWidgets('the verbose toggle turns the full log on live', (
      tester,
    ) async {
      await pumpPaired(tester);
      await VerboseService.instance.setEnabled(true);
      await tester.pumpAndSettle();

      final screen = tester.widget<ChukChatUIDesktop>(
        find.byType(ChukChatUIDesktop),
      );
      expect(screen.showToolCalls, isTrue);
      expect(screen.showReasoningTokens, isTrue);
      // CHAT-256: Sidekick answers show the duration only, never tok/s.
      expect(screen.showTps, isFalse);
    });

    testWidgets(
      'the thinking block follows verbose, not the "show reasoning" setting',
      (tester) async {
        // Owner, 2026-12-07: the Agents chat shows only the answer. chuk's
        // "show reasoning" setting (on by default) must not bring the
        // thoughts back; only the verbose view shows them. The setting is
        // flipped through the persisted preference, as the Customization
        // page writes it (the setter debounces a Supabase sync).
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('showReasoningTokens', true);
        await AppThemeService.instance.loadFromPrefs();
        await pumpPaired(tester);

        ChukChatUIDesktop screen() =>
            tester.widget<ChukChatUIDesktop>(find.byType(ChukChatUIDesktop));

        expect(AppThemeService.instance.showReasoningTokens, isTrue);
        expect(screen().showReasoningTokens, isFalse);

        await VerboseService.instance.setEnabled(true);
        await tester.pumpAndSettle();
        expect(screen().showReasoningTokens, isTrue);
      },
    );

    testWidgets('"More models" is wired to the shell', (tester) async {
      var opened = 0;
      final controller = await pumpView(
        tester,
        threadKey: 'thread-1',
        onOpenModelScreen: () => opened++,
      );
      controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
      await tester.pumpAndSettle();

      final screen = tester.widget<ChukChatUIDesktop>(
        find.byType(ChukChatUIDesktop),
      );
      expect(screen.onOpenModelSettings, isNotNull);
      await screen.onOpenModelSettings!();
      expect(opened, 1);
    });

    group('the outbox', () {
      late Map<String, String> disk;

      setUp(() {
        disk = <String, String>{};
        AgentsTaskOutbox.resetForTest();
        AgentsTaskOutbox.read = (key) async => disk[key];
        AgentsTaskOutbox.write = (key, value) async => disk[key] = value;
        AgentsTaskOutbox.delete = (key) async => disk.remove(key);
        // flushAll finds the queued threads through the key listing; the
        // real one needs SQLite, which this test has none of.
        AgentsTaskOutbox.readKeys = (prefix) async => <String>[
          for (final String key in disk.keys)
            if (key.startsWith(prefix)) key,
        ];
        // The queue mark goes to a map, not to the real chat store: this test
        // has no Supabase and no SQLite behind it.
        AgentsQueuedMarks.readRows = (_) => null;
        AgentsQueuedMarks.writeRows = (_, _) async {};
        OfflineRetryManager.instance.debugReset();
      });

      tearDown(() {
        AgentsTaskOutbox.read = null;
        AgentsTaskOutbox.write = null;
        AgentsTaskOutbox.delete = null;
        AgentsTaskOutbox.readKeys = null;
        AgentsQueuedMarks.readRows = null;
        AgentsQueuedMarks.writeRows = null;
        OfflineRetryManager.instance.debugReset();
      });

      testWidgets('pairing sends what was typed while the host was away', (
        tester,
      ) async {
        await AgentsTaskOutbox.enqueue(
          sessionKey: 'thread-1',
          prompt: 'im flugmodus getippt',
        );

        final controller = await pumpPaired(tester);
        await tester.pumpAndSettle();

        expect(controller.tasks, contains('im flugmodus getippt'));
        expect(await AgentsTaskOutbox.pendingFor('thread-1'), isEmpty);
      });

      testWidgets('Retry with a host on the line flushes instead of '
          'reconnecting', (tester) async {
        final controller = await pumpPaired(tester);
        await tester.pumpAndSettle();
        final int reconnectsBefore = controller.reconnectCalls;

        // Typed after pairing, and the socket refused it.
        await AgentsTaskOutbox.enqueue(
          sessionKey: 'thread-1',
          prompt: 'nochmal bitte',
        );
        // Not awaited: a bare await inside a widget test does not pump, and
        // the flush needs frames to settle.
        unawaited(OfflineRetryManager.instance.retryNow());
        await tester.pumpAndSettle();

        expect(controller.tasks, contains('nochmal bitte'));
        expect(controller.reconnectCalls, reconnectsBefore);
      });

      testWidgets('a flushed prompt stays tracked until the host acks it', (
        tester,
      ) async {
        final controller = await pumpPaired(tester);
        await tester.pumpAndSettle();
        await AgentsTaskOutbox.enqueue(
          sessionKey: 'thread-1',
          prompt: 'erst nach dem ack weg',
        );
        unawaited(OfflineRetryManager.instance.retryNow());
        await tester.pumpAndSettle();

        expect(controller.tasks, contains('erst nach dem ack weg'));
        final String? taskId = controller.taskIds.last;
        expect(taskId, isNotNull, reason: 'a flush names its task');
        expect(await AgentsTaskOutbox.pendingFor('thread-1'), isEmpty);
        // Written to the socket is not delivered: still recorded for a
        // re-send until the host says it holds the task.
        expect(
          (await AgentsPendingTasks.pendingFor('thread-1'))
              .map((PendingTask t) => t.taskId),
          contains(taskId),
        );

        controller.emit(
          AgentsRelayTaskAck(
            taskId: taskId!,
            status: 'accepted',
            sessionKey: 'thread-1',
          ),
        );
        await tester.pumpAndSettle();
        expect(await AgentsPendingTasks.pendingFor('thread-1'), isEmpty);
      });

      testWidgets('a resume on a kept socket sends the backlog only after the '
          'host answered', (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final store = AgentsPairingStore(backend: _MemoryStore());
        final hostPub = await (await AgentsDeviceKeys.generate())
            .extractPublicKey();
        await store.savePairing(
          AgentsStoredPairing(
            hostUrl: Uri.parse('ws://10.0.0.9:8787'),
            channelId: 'cowork00deadbeef',
            channelKey: Uint8List(32),
            peerDeviceId: 'cowork-host',
            peerPublicKey: hostPub,
          ),
        );
        final controllers = <_ProbingRelayController>[];
        await tester.pumpWidget(
          _app(
            AgentsThreadView(
              threadKey: 'thread-1',
              controllerBuilder: () async {
                final c = _ProbingRelayController(true);
                controllers.add(c);
                return c;
              },
              sessionSource: const _FakeSessionSource(),
              pairingStore: store,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final live = controllers.single;
        await AgentsTaskOutbox.enqueue(
          sessionKey: 'thread-1',
          prompt: 'nach der antwort',
        );

        final state = tester.state<AgentsThreadViewState>(
          find.byType(AgentsThreadView),
        );
        state.didChangeAppLifecycleState(AppLifecycleState.paused);
        state.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pump();
        expect(live.tasks, isNot(contains('nach der antwort')));

        live.emit(
          const AgentsRelayRunState(sessionKey: 'thread-1', state: 'idle'),
        );
        await tester.pumpAndSettle();
        expect(live.tasks, contains('nach der antwort'));
        expect(controllers, hasLength(1));
      });

      testWidgets('an app resume sends the backlog too, not only a pairing', (
        tester,
      ) async {
        final controller = await pumpPaired(tester);
        await tester.pumpAndSettle();
        await AgentsTaskOutbox.enqueue(
          sessionKey: 'thread-1',
          prompt: 'waehrend der pause getippt',
        );

        final state = tester.state<AgentsThreadViewState>(
          find.byType(AgentsThreadView),
        );
        state.didChangeAppLifecycleState(AppLifecycleState.paused);
        state.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(controller.tasks, contains('waehrend der pause getippt'));
      });
    });

    testWidgets('pairing asks the host to replay this thread from the cursor', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);

      expect(controller.replayRequests, <(String, int)>[('thread-1', 0)]);
    });

    testWidgets('a stored cursor rides the replay request', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        '${kReplayCursorPrefix}thread-1': 42,
        '${kReplayTimestampCursorPrefix}thread-1': true,
        '${kReplayRunMetaCursorPrefix}thread-1': true,
      });
      await AgentsReplayLoader.instance.load();

      final controller = await pumpPaired(tester);
      expect(controller.replayRequests, <(String, int)>[('thread-1', 42)]);
    });

    testWidgets(
      'switching agent repoints the link and replays the new thread',
      (tester) async {
        final controller = FakeRelayController();
        Widget build(String threadKey) => _app(
          AgentsThreadView(
            controllerBuilder: () async => controller,
            sessionSource: const _FakeSessionSource(),
            threadKey: threadKey,
          ),
        );
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(build('amber-otter-1'));
        await tester.pumpAndSettle();
        controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
        await tester.pumpAndSettle();

        await tester.pumpWidget(build('amber-otter-2'));
        await tester.pumpAndSettle();

        expect(controller.replaySessionKeys, <String>[
          'amber-otter-1',
          'amber-otter-2',
        ]);
        expect(AgentsRelayLink.instance.sessionKey.value, 'amber-otter-2');
        final screen = tester.widget<ChukChatUIDesktop>(
          find.byType(ChukChatUIDesktop),
        );
        expect(screen.selectedChatId, 'amber-otter-2');

        await _flushIdleTimers(tester);
      },
    );

    for (final bool phone in <bool>[false, true]) {
      testWidgets(
        'a thread switch leaves no draft behind (${phone ? 'phone' : 'desktop'})',
        (tester) async {
          final controller = FakeRelayController();
          Widget build(String threadKey) => _app(
            AgentsThreadView(
              phoneLayout: phone,
              controllerBuilder: () async => controller,
              sessionSource: const _FakeSessionSource(),
              threadKey: threadKey,
            ),
          );
          tester.view.physicalSize = phone
              ? const Size(412, 915)
              : const Size(1400, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(build('draft-a'));
          await tester.pumpAndSettle();
          final Type screenType = phone ? ChukChatUIMobile : ChukChatUIDesktop;
          final State before = tester.state(find.byType(screenType));

          String composerText() => tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text;
          await tester.enterText(
            find.byType(TextField).first,
            'half a thought',
          );
          await tester.pump();
          expect(composerText(), 'half a thought');

          await tester.pumpWidget(build('draft-b'));
          await tester.pumpAndSettle();
          // The same screen, not a remount: the reset is what cleared it.
          expect(tester.state(find.byType(screenType)), same(before));
          expect(composerText(), isEmpty);

          // Back to the first thread: clean, as the original app's remount
          // left it.
          await tester.pumpWidget(build('draft-a'));
          await tester.pumpAndSettle();
          expect(composerText(), isEmpty);

          await _flushIdleTimers(tester);
        },
      );
    }

    testWidgets('the replayed transcript paints in the imported message list', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);
      expect(controller.replayRequests, isNotEmpty);

      // The host answers the replay with the stored thread.
      controller.emit(
        const AgentsRelayRunState(sessionKey: 'thread-1', state: 'idle'),
      );
      controller.emit(const AgentsRelayUser('do the thing', mid: 1));
      controller.emit(const AgentsRelayDelta('all set', replay: true, mid: 2));
      controller.emit(const AgentsRelayDelta('done', replay: true, mid: 3));
      controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
      await tester.pumpAndSettle();

      // Server truth -> local cache -> the imported renderer, with no edit to
      // a single imported file.
      expect(find.byType(MessageBubble), findsWidgets);
      expect(find.textContaining('do the thing'), findsWidgets);
      expect(find.textContaining('all set'), findsWidgets);
      // And the cursor advanced, so the next replay is a delta.
      expect(AgentsReplayLoader.instance.cursorFor('thread-1'), 3);

      // The remount left the imported screen's own idle-close timer behind.
      await _flushIdleTimers(tester);
    });

    // --- the desktop transcript and composer: chuk_chat's (AGENTS_UI_UNIFY) ---

    testWidgets('message actions are chuk\'s action bars, no hover toolbar', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);
      controller.emit(
        const AgentsRelayRunState(sessionKey: 'thread-1', state: 'idle'),
      );
      controller.emit(const AgentsRelayUser('do the thing', mid: 1));
      controller.emit(const AgentsRelayDelta('all set', replay: true, mid: 2));
      controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('message-hover-toolbar')),
        findsNothing,
      );
      final MessageBubble answer = tester.widget<MessageBubble>(
        find
            .ancestor(
              of: find.textContaining('all set').first,
              matching: find.byType(MessageBubble),
            )
            .first,
      );
      // The bubble draws its own action bar, as in chuk_chat.
      expect(answer.actions, isNotEmpty);
      await _flushIdleTimers(tester);
    });

    testWidgets('Up in an empty composer edits the last own message', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);
      controller.emit(
        const AgentsRelayRunState(sessionKey: 'thread-1', state: 'idle'),
      );
      controller.emit(const AgentsRelayUser('do the thing', mid: 1));
      controller.emit(const AgentsRelayDelta('all set', replay: true, mid: 2));
      controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
      await tester.pumpAndSettle();

      final Finder field = find.descendant(
        of: find.byKey(const ValueKey<String>('desktop-chat-input-area')),
        matching: find.byType(TextField),
      );
      await tester.tap(field);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(field).controller!.text, 'do the thing');
      expect(find.textContaining('Editing message'), findsOneWidget);
      // Esc leaves the edit again.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.textContaining('Editing message'), findsNothing);
      await _flushIdleTimers(tester);
    });

    testWidgets('the desktop thread uses chuk\'s composer: centred on an '
        'empty chat, chuk\'s hint and AI notice', (tester) async {
      await pumpPaired(tester);

      expect(
        find.byKey(const ValueKey<String>('agents-desktop-composer')),
        findsNothing,
      );
      expect(
        find.text('Enter to send · Shift+Enter for a new line'),
        findsNothing,
      );
      final Finder input = find.byKey(
        const ValueKey<String>('desktop-chat-input-area'),
      );
      expect(input, findsOneWidget);
      expect(
        find.descendant(of: input, matching: find.text('Ask me anything')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: input,
          matching: find.textContaining("You're chatting with an AI/LLM"),
        ),
        findsOneWidget,
      );
      // An empty chat centres the composer in the pane, as in chuk_chat.
      final Rect pane = tester.getRect(find.byType(ChukChatUIDesktop));
      final Rect rect = tester.getRect(
        find.descendant(of: input, matching: find.byType(TextField)),
      );
      expect(rect.width, lessThanOrEqualTo(760));
      expect(rect.bottom, lessThan(pane.bottom - 100));
      await _flushIdleTimers(tester);
    });

    testWidgets('a replay that lands mid-run does not tear the screen down', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);
      // A run is in flight for this thread.
      AgentsRunLedger.instance.begin('thread-1');
      await tester.pump();

      controller.emit(
        const AgentsRelayRunState(sessionKey: 'thread-1', state: 'idle'),
      );
      controller.emit(const AgentsRelayUser('older turn', mid: 1));
      controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
      await tester.pumpAndSettle();

      // Nothing repainted yet: remounting would throw away the answer that is
      // streaming into the screen right now.
      expect(find.textContaining('older turn'), findsNothing);

      // The run ends, and the pending replay is adopted.
      AgentsRunLedger.instance.finish('thread-1', reason: 'finished');
      await tester.pumpAndSettle();
      expect(find.textContaining('older turn'), findsWidgets);

      await _flushIdleTimers(tester);
    });

    testWidgets('a here.now approval is answered through the AskUserCard', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);

      controller.emit(
        const AgentsRelayApprovalRequest(
          approvalId: 'ap-1',
          action: 'herenow_publish',
          path: 'site',
          name: 'My Page',
          fileCount: 2,
          totalBytes: 2048,
          baseUrl: 'https://here.now',
          public: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Publish to the web?'), findsOneWidget);
      expect(find.textContaining('My Page · 2 files · 2.0 KB'), findsOneWidget);
      expect(find.byType(AskUserCard), findsOneWidget);

      await tester.tap(find.text('1. Publish'));
      await tester.pumpAndSettle();

      expect(controller.approvalDecisions, <(String, bool)>[('ap-1', true)]);
      // The card resolves: the answer is sent exactly once.
      expect(find.text('Published'), findsOneWidget);
      expect(find.byType(AskUserCard), findsNothing);
    });

    testWidgets(
      'an approval that names another thread is left to that thread\'s view '
      '(F9)',
      (tester) async {
        final controller = await pumpPaired(tester);

        controller.emit(
          const AgentsRelayApprovalRequest(
            approvalId: 'ap-other',
            action: 'herenow_publish',
            path: 'site',
            name: 'Elsewhere',
            fileCount: 1,
            totalBytes: 10,
            baseUrl: 'https://here.now',
            public: true,
            sessionKey: 'other-thread',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Publish to the web?'), findsNothing);

        // Named for this thread: prompted as before.
        controller.emit(
          const AgentsRelayApprovalRequest(
            approvalId: 'ap-mine',
            action: 'herenow_publish',
            path: 'site',
            name: 'Mine',
            fileCount: 1,
            totalBytes: 10,
            baseUrl: 'https://here.now',
            public: true,
            sessionKey: 'thread-1',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Publish to the web?'), findsOneWidget);
        expect(find.textContaining('Mine'), findsWidgets);
      },
    );

    testWidgets('denying an approval sends deny and marks it denied', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);

      controller.emit(
        const AgentsRelayApprovalRequest(
          approvalId: 'ap-2',
          action: 'herenow_publish',
          path: 'site',
          name: 'Draft',
          fileCount: 1,
          totalBytes: 10,
          baseUrl: 'https://here.now',
          public: true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('2. Deny'));
      await tester.pumpAndSettle();

      expect(controller.approvalDecisions, <(String, bool)>[('ap-2', false)]);
      expect(find.text('Denied'), findsOneWidget);
    });

    testWidgets('a live done is acknowledged to the host, exactly once', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);

      controller.emit(
        const AgentsRelayDone(reason: 'finished', runId: 'run-9'),
      );
      controller.emit(
        const AgentsRelayDone(reason: 'finished', runId: 'run-9'),
      );
      await tester.pumpAndSettle();

      expect(controller.ackedRunIds, <String>['run-9']);
    });

    testWidgets('automatic completion replays only its own thread', (
      tester,
    ) async {
      final controller = await pumpPaired(tester);
      final before = controller.replayRequests.length;
      controller.emit(
        const AgentsRelayDone(
          reason: 'finished',
          runId: 'other-auto',
          sessionKey: 'other-thread',
          hostNotified: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.replayRequests.length, before);
      controller.emit(
        const AgentsRelayDone(
          reason: 'finished',
          runId: 'own-auto',
          sessionKey: 'thread-1',
          hostNotified: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.replayRequests.length, before + 1);
      expect(controller.ackedRunIds, isEmpty);
    });

    testWidgets('a replayed done is never acknowledged', (tester) async {
      final controller = await pumpPaired(tester);

      controller.emit(
        const AgentsRelayDone(
          reason: 'finished',
          replay: true,
          whileAway: true,
          runId: 'run-old',
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.ackedRunIds, isEmpty);
    });

    testWidgets('the roster follows the run off the ledger', (tester) async {
      final runStates = <bool>[];
      await pumpPaired(tester, runStates: runStates);

      AgentsRunLedger.instance.begin('thread-1');
      await tester.pump();
      expect(runStates, <bool>[true]);

      AgentsRunLedger.instance.finish('thread-1', reason: 'finished');
      await tester.pump();
      expect(runStates, <bool>[true, false]);
    });
  });
}

/// The imported chat screen schedules a 60 s idle-close timer for its
/// multiplex socket when it is disposed. A test that replaces the screen while
/// it runs (a replay remount, an agent switch) has to clear it, or the harness
/// fails the test for a pending timer that is not its business.
Future<void> _flushIdleTimers(WidgetTester tester) async {
  await MultiplexSession.shutdown();
  await tester.pumpAndSettle();
}

/// A fake whose dial waits for the test, unless it is [open].
class _GatedRelayController extends FakeRelayController {
  _GatedRelayController({required this.open});

  final bool open;
  final Completer<void> gate = Completer<void>();
  final List<AgentsStoredPairing> dialled = <AgentsStoredPairing>[];

  @override
  Future<void> reconnect({
    required Uri hostUrl,
    required AgentsStoredPairing pairing,
  }) async {
    dialled.add(pairing);
    if (!open) await gate.future;
    await super.reconnect(hostUrl: hostUrl, pairing: pairing);
  }
}

/// A fake whose socket can be asked whether it still answers.
class _ProbingRelayController extends FakeRelayController
    implements AgentsLinkProbe {
  _ProbingRelayController(this.answers, {this.throws = false});

  final bool answers;

  /// The probe fails with an error, as a send on a closed socket does.
  final bool throws;
  int probes = 0;

  @override
  Future<bool> probeLink({
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    probes++;
    if (throws) throw StateError('socket closed');
    return answers;
  }
}

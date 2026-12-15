// CHAT-256: the sidebar does not lie about a run. The thread view reports
// every thread whose run starts or ends, also while another thread is open.
// And a run's frames reach its stream after the reader opened a thread of
// another computer (the primary link moved there).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/files/agent_file_saver.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';

import '../../support/fake_relay_controller.dart';

class _NoopSaver implements AgentFileSaver {
  @override
  Future<String> save(AgentsRelayFile file) async => '/dev/null/${file.name}';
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

void main() {
  final AgentsRunLedger ledger = AgentsRunLedger.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugAgentsChatCoreOverride = true;
    await VerboseService.instance.setEnabled(false);
    AgentsRelayLinks.instance.reset();
    ledger.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();
  });

  tearDown(() async {
    AgentsRelayLinks.instance.reset();
    ledger.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();
    ChatOrigin.reset();
  });

  group('run state reports', () {
    void silenceRecorder(WidgetTester tester) {
      const MethodChannel record = MethodChannel(
        'com.llfbandit.record/messages',
      );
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

    Widget view(String key, List<(String, bool)> reports) => MaterialApp(
      localizationsDelegates: const <LocalizationsDelegate<Object>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: AgentsThreadView(
          key: const ValueKey<String>('thread-view'),
          phoneLayout: false,
          controllerBuilder: () async => FakeRelayController(),
          sessionSource: const _FakeSessionSource(),
          threadKey: key,
          fileSaver: _NoopSaver(),
          onRunStateChanged: (String k, bool running) =>
              reports.add((k, running)),
        ),
      ),
    );

    testWidgets('a run that ends while another thread is open is reported', (
      tester,
    ) async {
      silenceRecorder(tester);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final List<(String, bool)> reports = <(String, bool)>[];
      await tester.pumpWidget(view('cloud-thread', reports));
      await tester.pump(const Duration(milliseconds: 100));

      ledger.begin('cloud-thread');
      await tester.pump();
      expect(reports, contains(('cloud-thread', true)));

      // The reader opens the agent's thread; the cloud run goes on.
      await tester.pumpWidget(view('agent-thread', reports));
      await tester.pump(const Duration(milliseconds: 100));
      reports.clear();

      // It ends there, off screen: the sidebar must hear it.
      ledger.finish('cloud-thread', reason: 'finished');
      await tester.pump();
      expect(reports, <(String, bool)>[('cloud-thread', false)]);

      // A run that starts in a thread that is not open is reported too.
      ledger.begin('third-thread');
      await tester.pump();
      expect(reports.last, ('third-thread', true));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 2));
    });
  });

  group('a run keeps hearing its own computer', () {
    test('after the primary link moved to another computer', () async {
      final AgentsRelayLinks links = AgentsRelayLinks.instance;
      links.setPrimaryHost('pc');
      final FakeRelayController pc = FakeRelayController();
      links.primary.bind(pc);

      final List<AgentsRelayInbound> heard = <AgentsRelayInbound>[];
      final StreamSubscription<AgentsRelayInbound> sub = links
          .inboundFor('pc')
          .listen(heard.add);

      pc.emit(const AgentsRelayHeartbeat(sessionKey: 'agent', seq: 1));
      expect(heard, hasLength(1));

      // The reader opens the Cloud Computer: it becomes the primary, and
      // the PC's socket moves to its own (secondary) link.
      final FakeRelayController cloud = FakeRelayController();
      links.setPrimaryHost('cloud');
      links.primary.bind(cloud);
      links.linkFor('pc').bind(pc);

      pc.emit(const AgentsRelayHeartbeat(sessionKey: 'agent', seq: 2));
      cloud.emit(const AgentsRelayHeartbeat(sessionKey: 'cloud', seq: 9));
      expect(heard, hasLength(2));
      expect((heard.last as AgentsRelayHeartbeat).seq, 2);

      // And back: the PC is the primary again.
      links.setPrimaryHost('pc');
      links.primary.bind(pc);
      pc.emit(const AgentsRelayHeartbeat(sessionKey: 'agent', seq: 3));
      expect(heard, hasLength(3));
      await sub.cancel();
    });

    test('no computer known: the primary link alone', () async {
      final FakeRelayController only = FakeRelayController();
      AgentsRelayLinks.instance.primary.bind(only);
      final List<AgentsRelayInbound> heard = <AgentsRelayInbound>[];
      final StreamSubscription<AgentsRelayInbound> sub = AgentsRelayLinks
          .instance
          .inboundFor(null)
          .listen(heard.add);
      only.emit(const AgentsRelayHeartbeat(sessionKey: 'a', seq: 1));
      expect(heard, hasLength(1));
      await sub.cancel();
    });
  });
}

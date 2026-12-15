import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/files/agent_file_saver.dart';
import 'package:chuk_chat/features/agents/files/agents_attachments.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';

import '../support/fake_relay_controller.dart';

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

/// CHAT-198: the "Sending files to your computer" strip sits directly above
/// the composer that sent the files, on the phone and on the desktop, not
/// above the chat.
void main() {
  const String threadKey = 'thread-up';

  setUp(() async {
    debugAgentsChatCoreOverride = true;
    ChatOrigin.agentsEnabled = true;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await VerboseService.instance.setEnabled(false);
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();
  });

  tearDown(() async {
    AgentsUploadTracker.instance.clear(threadKey);
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsReplayLoader.instance.reset();
    await ChatStorageService.reset();
    debugAgentsChatCoreOverride = null;
    ChatOrigin.reset();
  });

  Future<void> pumpUploading(
    WidgetTester tester, {
    required Size size,
    required bool phone,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final FakeRelayController controller = FakeRelayController();
    await tester.pumpWidget(
      _app(
        AgentsThreadView(
          phoneLayout: phone,
          controllerBuilder: () async => controller,
          sessionSource: const _FakeSessionSource(),
          threadKey: threadKey,
          fileSaver: _NoopSaver(),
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
    AgentsUploadTracker.instance.set(
      threadKey,
      0,
      const AgentsUploadProgress(name: 'photo.jpg', received: 1, count: 4),
    );
    await tester.pumpAndSettle();
  }

  void expectRightAboveComposer(
    WidgetTester tester,
    Size size, {
    bool desktop = false,
  }) {
    final Finder strip = find.byKey(
      const ValueKey<String>('agents-upload-strip'),
    );
    expect(strip, findsOneWidget);
    final Finder send = find.byKey(
      const ValueKey<String>('composer-send-target'),
    );
    expect(send, findsWidgets);
    final Rect stripRect = tester.getRect(strip);
    final Rect sendRect = tester.getRect(send.first);
    if (desktop) {
      // Part of the composer block (an empty desktop chat centres it).
      expect(
        find.ancestor(
          of: strip,
          matching: find.byKey(
            const ValueKey<String>('desktop-chat-input-area'),
          ),
        ),
        findsOneWidget,
      );
    } else {
      // Below the transcript, not at the top of the thread.
      expect(stripRect.top, greaterThan(size.height / 2));
    }
    // Directly above the composer: nothing tall in between.
    expect(stripRect.bottom, lessThanOrEqualTo(sendRect.top));
    expect(sendRect.top - stripRect.bottom, lessThan(80));
    // Inside the screen's width.
    expect(stripRect.left, greaterThanOrEqualTo(0));
    expect(stripRect.right, lessThanOrEqualTo(size.width));
    expect(tester.takeException(), isNull);
  }

  testWidgets('phone, 360 px: the strip sits on the composer', (
    WidgetTester tester,
  ) async {
    const Size size = Size(360, 780);
    await pumpUploading(tester, size: size, phone: true);
    expectRightAboveComposer(tester, size);
  });

  testWidgets('desktop: the strip sits on the composer', (
    WidgetTester tester,
  ) async {
    const Size size = Size(1400, 900);
    await pumpUploading(tester, size: size, phone: false);
    expectRightAboveComposer(tester, size, desktop: true);
  });

  testWidgets('no upload, no strip', (WidgetTester tester) async {
    await pumpUploading(tester, size: const Size(360, 780), phone: true);
    AgentsUploadTracker.instance.clear(threadKey);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('agents-upload-strip')),
      findsNothing,
    );
  });
}

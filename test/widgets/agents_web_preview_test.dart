import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rfb/flutter_rfb.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/browser/browser_presence.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/agents/desktop/web_preview.dart';
import 'package:chuk_chat/shared/browser/browser_view_page.dart';

import '../support/fake_relay_controller.dart';

class _Keys extends RemoteFrameBufferController {
  final pressed = <(bool, int)>[];

  @override
  void key({required bool down, required int key}) => pressed.add((down, key));
}

class _Controller extends FakeRelayController {
  final streams = <String?>[];
  int stops = 0;

  @override
  Future<void> startBrowserView({String? sessionKey}) async =>
      streams.add(sessionKey);

  @override
  Future<void> stopBrowserView() async => stops++;
}

void main() {
  late _Controller controller;
  late BrowserPresence presence;
  late List<(String, String)> drafts;
  late VoidCallback unbind;
  const session = 'sidekick-project';
  const open = AgentsRelayBrowserView(status: 'opened', vncAvailable: true);

  setUp(() {
    controller = _Controller()
      ..set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
    presence = BrowserPresence(controller);
    drafts = [];
    unbind = PreviewActions.bindDraft((key, text, {selector}) {
      drafts.add((key, text));
      return true;
    });
  });
  tearDown(() async {
    unbind();
    presence.dispose();
    await controller.dispose();
  });

  testWidgets('typing in the chat never reaches an embedded browser', (
    tester,
  ) async {
    final keys = _Keys();
    addTearDown(keys.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const TextField(),
              RemoteFrameBufferKeyboard(
                controller: keys,
                child: const ColoredBox(
                  color: Colors.black,
                  child: SizedBox(width: 300, height: 200),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    expect(keys.pressed, isEmpty);
    await tester.tap(find.byType(RemoteFrameBufferKeyboard));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    expect(keys.pressed.map((value) => value.$1), [true, false]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(keys.pressed.last, (false, 0xffe1));
    final last = keys.pressed.length;
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    expect(keys.pressed, hasLength(last));
  });

  Future<void> pumpPreview(WidgetTester tester, {double width = 480}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: AgentWebPreview(
              chatId: session,
              presence: presence,
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a URL or project action only prepares the matching chat draft', (
    tester,
  ) async {
    await pumpPreview(tester, width: 240);
    final field = find.byType(TextField);
    for (final address in [
      'file:///etc/hosts',
      'javascript:alert(1)',
      'https://name:secret@example.com',
      'http://127.0.0.1.other/',
      'http://192.168.1.1',
    ]) {
      await tester.enterText(field, address);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(drafts, isEmpty);
    }
    await tester.enterText(field, 'localhost:3000/home');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    expect(drafts.single.$1, session);
    expect(drafts.single.$2, contains('<http://localhost:3000/home>'));
    await tester.enterText(field, 'https://example.com');
    await tester.tap(find.byTooltip('Add address to draft'));
    await tester.pump();
    expect(drafts.last.$2, contains('<https://example.com>'));
    await tester.tap(find.text('Start server'));
    await tester.pump();
    expect(drafts.last.$2, contains('127.0.0.1'));
    expect(drafts.last.$2, contains('run_command'));
    await tester.tap(find.text('Stop server'));
    await tester.pump();
    expect(drafts.last.$2, contains('job_cancel'));
    expect(drafts.every((item) => item.$1 == session), isTrue);
    expect(controller.tasks, isEmpty);
    expect(controller.streams, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'one screen is bound to the selected sandbox and torn down on unpair',
    (tester) async {
      await pumpPreview(tester);
      controller.emit(open);
      await tester.pump();
      expect(
        tester.widget<BrowserViewPage>(find.byType(BrowserViewPage)).embedded,
        isTrue,
      );
      expect(controller.streams, [session]);
      await tester.pump(const Duration(minutes: 6));
      expect(controller.streams, [session]);
      expect(controller.stops, 0);
      controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
      await tester.pump();
      expect(find.byType(BrowserViewPage), findsNothing);
      expect(controller.stops, 1);
      expect(find.byType(TextField), findsNothing);
    },
  );

  testWidgets(
    'an extension browser never opens a VNC viewer or server launcher',
    (tester) async {
      controller.emit(
        const AgentsRelayRunState(
          sessionKey: session,
          state: 'idle',
          browserTarget: kBrowserTargetUserBrowser,
        ),
      );
      controller.emit(open);
      await pumpPreview(tester);
      expect(find.textContaining('your own browser'), findsOneWidget);
      expect(controller.streams, isEmpty);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Start server'), findsNothing);
    },
  );
}

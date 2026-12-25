// A failed Agents turn that goes on by itself (agents_turn_auto_resume.dart):
// the answer is never glued to the old failure line, and the row offers no
// Retry and no "Continue generation", only one quiet paused line.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/thread/agents_turn_auto_resume.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/streaming/desktop_turn.dart';

import '../../../support/agents_build.dart';
import '../../../support/test_app.dart';

const String _chat = 'agent:chief:main';
const String _note =
    'This model is unavailable right now because of an upstream problem. '
    'Please pick another model or try again later.';

List<Map<String, String>> _rows(String aiText) => <Map<String, String>>[
  <String, String>{'sender': 'user', 'text': 'Is that right?'},
  <String, String>{'sender': 'ai', 'text': aiText, 'status': 'interrupted'},
];

void main() {
  final AgentsTurnAutoResume resumes = AgentsTurnAutoResume.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    resumes.reset();
  });
  tearDown(() {
    resumes.reset();
    ChatOrigin.reset();
  });

  group('no glue', () {
    test('an Agents answer is its own paragraph after what was kept', () {
      final DesktopTurnOutput output = DesktopTurnOutput(
        priorText: 'I looked at your inbox.',
        agentsThread: true,
      );
      expect(
        output.liveText('Berechtigter Einwand – mache ich.'),
        'I looked at your inbox.\n\nBerechtigter Einwand – mache ich.',
      );
    });

    test('a plain chuk_chat continue still goes on mid-text', () {
      final DesktopTurnOutput output = DesktopTurnOutput(priorText: 'Half a');
      expect(output.liveText('nswer.'), 'Half answer.');
    });

    test('asked again from the start, the failed line is not kept', () {
      useAgentsBuild();
      resumes.noteFailure(
        _chat,
        const AgentsTurnFailure(prompt: 'Is that right?', note: _note),
      );
      final ChatContinuationRequest request = ChatUiHelpers.prepareContinuation(
        messages: _rows(_note),
        messageIndex: 1,
        fallbackModelId: 'm',
        fallbackProvider: null,
        chatId: _chat,
      )!;
      expect(request.priorText, isEmpty);
      expect(request.priorContentBlocksJson, isNull);
      // The answer stands alone.
      final DesktopTurnOutput output = DesktopTurnOutput(
        priorText: request.priorText,
        agentsThread: true,
      );
      expect(
        output.liveText('Berechtigter Einwand – mache ich.'),
        'Berechtigter Einwand – mache ich.',
      );
    });

    test('after work, the work stays and only the failed line goes', () {
      useAgentsBuild();
      resumes.noteFailure(
        _chat,
        const AgentsTurnFailure(
          prompt: 'Is that right?',
          note: _note,
          didWork: true,
        ),
      );
      final ChatContinuationRequest request = ChatUiHelpers.prepareContinuation(
        messages: _rows('I read the report.\n\n$_note'),
        messageIndex: 1,
        fallbackModelId: 'm',
        fallbackProvider: null,
        chatId: _chat,
      )!;
      expect(request.priorText, 'I read the report.');
      final DesktopTurnOutput output = DesktopTurnOutput(
        priorText: request.priorText,
        agentsThread: true,
      );
      expect(
        output.liveText('Berechtigter Einwand – mache ich.'),
        'I read the report.\n\nBerechtigter Einwand – mache ich.',
      );
    });
  });

  group('no buttons', () {
    Widget bubble({required VoidCallback onContinue}) => MaterialApp(
      localizationsDelegates: kTestLocalizationsDelegates,
      home: Scaffold(
        body: MessageBubble(
          message: _note,
          isUser: false,
          chatId: _chat,
          messageId: 'row-1',
          maxWidth: 360,
          status: ChatMessageStatus.interrupted,
          onContinueGeneration: onContinue,
        ),
      ),
    );

    testWidgets('a failed Agents turn has no Continue generation', (
      WidgetTester tester,
    ) async {
      useAgentsBuild();
      await tester.pumpWidget(bubble(onContinue: () {}));
      await tester.pump();
      expect(find.text('Continue generation'), findsNothing);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('while it waits to go on, the row says paused, no error', (
      WidgetTester tester,
    ) async {
      useAgentsBuild();
      resumes.noteFailure(
        _chat,
        const AgentsTurnFailure(prompt: 'Is that right?', note: _note),
      );
      resumes.offer(
        _chat,
        AgentsResumeBinding(
          rowKey: 'row-1',
          readiness: () => AgentsResumeReadiness.ready,
          resume: () async {},
        ),
      );
      await tester.pumpWidget(bubble(onContinue: () {}));
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('agents-paused-turn-line')),
        findsOneWidget,
      );
      expect(find.text('Paused, continues automatically'), findsOneWidget);
      expect(find.text(_note), findsNothing);
      expect(find.text('Continue generation'), findsNothing);
      resumes.reset();
    });

    testWidgets('a plain chat keeps its Continue generation', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Scaffold(
            body: MessageBubble(
              message: 'Half an answer',
              isUser: false,
              chatId: '00000000-0000-0000-0000-000000000001',
              maxWidth: 360,
              status: ChatMessageStatus.interrupted,
              onContinueGeneration: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Continue generation'), findsOneWidget);
    });
  });
}

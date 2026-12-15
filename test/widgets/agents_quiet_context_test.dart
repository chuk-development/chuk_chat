// 2026-12-07: a "hi" to an Agents agent showed a "Skill" chip above the
// answer. The quiet chat shows only the answer; the agent's own machinery
// (skill, plan rules, subagent, review, clock) shows only in the debug
// view (VerboseService), on the phone as on the desktop; the phone's "Show
// activity" switch no longer brings it back (CHAT-287).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/messages/chat_message_list_item.dart';
import 'package:chuk_chat/features/agents/thread/agents_context_rows.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/agents/thread/agents_context_chip.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';

Widget _item({
  required Map<String, String> row,
  required MessageRenderData data,
  required bool verbose,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ChatMessageListItem(
        messages: <Map<String, String>>[row],
        index: 0,
        data: data,
        uuid: const Uuid(),
        maxWidth: 500,
        activeChatId: null,
        flyInKey: null,
        messengerMode: true,
        showToolCalls: verbose,
        showReasoningTokens: false,
        showModelInfo: false,
        showTps: false,
        isEditing: false,
        actions: const <MessageBubbleAction>[],
        userMessageActions: const <MessageBubbleAction>[],
        onSwitchVariant: (_) {},
        onContinueGeneration: () {},
      ),
    ),
  );
}

ToolCall _context(String source, String text) {
  final DateTime at = DateTime(2026, 12, 7);
  return ToolCall(
    name: kAgentsContextToolName,
    arguments: <String, dynamic>{'source': source, 'text': text},
    status: ToolCallStatus.completed,
    startedAt: at,
  )..completedAt = at;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => VerboseService.instance.setEnabled(false));

  test('only the agent machinery is quiet', () {
    for (final String source in kAgentsInternalSources) {
      expect(agentsShowsContextRow(source, verbose: false), isFalse);
      expect(agentsShowsContextRow(source, verbose: true), isTrue);
    }
    for (final String source in <String>['goal', 'mail', 'answer', 'x']) {
      expect(
        agentsShowsContextRow(source, verbose: false),
        isTrue,
        reason: source,
      );
    }
  });

  for (final bool verbose in <bool>[false, true]) {
    testWidgets('a skill row on the answer: chip only when verbose=$verbose', (
      tester,
    ) async {
      await VerboseService.instance.setEnabled(verbose);
      await tester.pumpWidget(
        _item(
          row: <String, String>{'sender': 'ai', 'text': 'Hallo!'},
          data: MessageRenderData(
            sender: 'ai',
            displayText: 'Hallo!',
            reasoning: '',
            isReasoningStreaming: false,
            toolCalls: <ToolCall>[
              _context('skill', 'song-identify'),
              _context('mail', 'from Anna'),
            ],
          ),
          verbose: verbose,
        ),
      );
      await tester.pump();

      final List<String> sources = tester
          .widgetList<AgentsContextChip>(find.byType(AgentsContextChip))
          .map((AgentsContextChip c) => c.source)
          .toList();
      expect(sources, verbose ? <String>['skill', 'mail'] : <String>['mail']);
      expect(find.byType(MessageBubble), findsOneWidget);
    });

    testWidgets('a skill user row: drawn only when verbose=$verbose', (
      tester,
    ) async {
      await VerboseService.instance.setEnabled(verbose);
      await tester.pumpWidget(
        _item(
          row: <String, String>{
            'sender': 'user',
            'text': 'loaded song-identify',
            'inputMode': '${kAgentsSourceInputModePrefix}skill',
          },
          data: const MessageRenderData(
            sender: 'user',
            displayText: 'loaded song-identify',
            reasoning: '',
            isReasoningStreaming: false,
          ),
          verbose: verbose,
        ),
      );
      await tester.pump();

      expect(
        find.byType(AgentsContextChip),
        verbose ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('"Show activity" alone does not show the skill row (CHAT-287)', (
    tester,
  ) async {
    await VerboseService.instance.setEnabled(false);
    await tester.pumpWidget(
      _item(
        row: <String, String>{'sender': 'ai', 'text': 'Hallo!'},
        data: MessageRenderData(
          sender: 'ai',
          displayText: 'Hallo!',
          reasoning: '',
          isReasoningStreaming: false,
          toolCalls: <ToolCall>[_context('skill', '# Skills')],
        ),
        verbose: true,
      ),
    );
    await tester.pump();
    expect(find.byType(AgentsContextChip), findsNothing);
  });
}

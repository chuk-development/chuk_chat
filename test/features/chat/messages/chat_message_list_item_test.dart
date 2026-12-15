import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/messages/chat_message_list_item.dart';
import 'package:chuk_chat/features/chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/agents/thread/agent_thread_accent.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/voice_call_summary.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_record_card.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'consecutive calls have the user gap, theme fill and right edge',
    (tester) async {
      final rows = [
        for (int i = 0; i < 2; i++)
          voiceCallRow(
            VoiceCallRecord(
              chatId: 'c',
              mode: VoiceCallMode.chat,
              startedAt: DateTime.utc(2026, 12, 15, 10, i),
              endedAt: DateTime.utc(2026, 12, 15, 10, i, 11),
              turns: const [],
            ),
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int i = 0; i < rows.length; i++)
                  ChatMessageListItem(
                    messages: rows,
                    index: i,
                    data: const MessageRenderData(
                      sender: 'user',
                      displayText: '',
                      reasoning: '',
                      isReasoningStreaming: false,
                    ),
                    uuid: const Uuid(),
                    maxWidth: 500,
                    activeChatId: null,
                    flyInKey: null,
                    showToolCalls: false,
                    showReasoningTokens: false,
                    showModelInfo: false,
                    showTps: false,
                    isEditing: false,
                    actions: const [],
                    userMessageActions: const [],
                    onSwitchVariant: (_) {},
                  ),
              ],
            ),
          ),
        ),
      );
      final cards = find.byType(VoiceCallRecordCard);
      expect(cards, findsNWidgets(2));
      final first = tester.getRect(cards.first);
      final second = tester.getRect(cards.last);
      expect(second.top - first.bottom, 4);
      final expected = Theme.of(tester.element(cards.first)).m3.userBubble;
      final fill = find
          .descendant(
            of: cards.first,
            matching: find.byWidgetPredicate(
              (w) => w is Material && w.color == expected,
            ),
          )
          .first;
      expect(tester.getRect(fill).right, 800);
      expect(tester.getSize(fill).width, lessThan(300));
    },
  );

  testWidgets(
    'voice call follows the active Sidekick accent and its contrast',
    (tester) async {
      final record = VoiceCallRecord(
        chatId: 'c',
        mode: VoiceCallMode.agents,
        startedAt: DateTime.utc(2026),
        endedAt: DateTime.utc(2026, 1, 1, 0, 0, 11),
        turns: const [],
      );
      final fills = <Color>{};
      for (final id in ['chief', 'assistant', 'research', 'writer']) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AgentThreadAccent(
                agentId: id,
                child: VoiceCallRecordCard(record),
              ),
            ),
          ),
        );
        final label = find.text('Voice Call · 00:11');
        final color = agentAccent(tester.element(label), id);
        fills.add(color);
        final material = find
            .ancestor(of: label, matching: find.byType(Material))
            .first;
        expect(tester.widget<Material>(material).color, color);
        expect(
          tester.widget<Text>(label).style?.color,
          readableOnFill(color, Colors.white),
        );
      }
      expect(fills.length, greaterThan(1));
    },
  );

  testWidgets('maps shared row data, grouping, and variant navigation', (
    tester,
  ) async {
    final messages = <Map<String, String>>[
      {'sender': 'user', 'text': 'question'},
      {'sender': 'ai', 'text': 'first answer', 'messageId': 'answer-1'},
      {'sender': 'ai', 'text': 'second answer', 'messageId': 'answer-2'},
    ];
    final switchedTo = <int>[];
    var continued = false;
    const data = MessageRenderData(
      sender: 'ai',
      displayText: 'first answer',
      reasoning: 'because',
      isReasoningStreaming: false,
      modelLabel: 'Model',
      modelProvider: 'provider',
      tps: 42,
      variantIndex: 1,
      variantCount: 3,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageListItem(
            messages: messages,
            index: 1,
            data: data,
            uuid: const Uuid(),
            maxWidth: 500,
            activeChatId: null,
            flyInKey: null,
            showToolCalls: true,
            showReasoningTokens: true,
            showModelInfo: true,
            showTps: true,
            isEditing: false,
            actions: const <MessageBubbleAction>[],
            userMessageActions: const <MessageBubbleAction>[],
            onSwitchVariant: switchedTo.add,
            onContinueGeneration: () => continued = true,
          ),
        ),
      ),
    );
    await tester.pump();

    final bubble = tester.widget<MessageBubble>(find.byType(MessageBubble));
    expect(bubble.message, 'first answer');
    expect(bubble.reasoning, 'because');
    expect(bubble.startsNewGroup, isTrue);
    expect(bubble.endsGroup, isFalse);
    expect(bubble.maxWidth, 500);
    expect(bubble.modelLabel, 'Model');
    expect(bubble.tps, 42);
    expect(bubble.useSharedSelectionArea, isTrue);

    bubble.onPrevVariant!();
    bubble.onNextVariant!();
    bubble.onContinueGeneration!();
    expect(switchedTo, [0, 2]);
    expect(continued, isTrue);
  });

  testWidgets('rebuilds only the active assistant row from live stream data', (
    tester,
  ) async {
    final runtime = ChatRuntimeRegistry.instance.get('chat-1');
    runtime.beginStream(placeholderIndex: 0, modelId: 'model');
    runtime.pushStreamingText(
      index: 0,
      text: 'live first',
      reasoning: 'thinking first',
    );
    final messages = <Map<String, String>>[
      {'sender': 'ai', 'text': 'stale', 'messageId': 'answer-1'},
    ];

    Widget item() => MaterialApp(
      home: Scaffold(
        body: ChatMessageListItem(
          messages: messages,
          index: 0,
          data: const MessageRenderData(
            sender: 'ai',
            displayText: 'stale',
            reasoning: '',
            isReasoningStreaming: true,
            isStreamingMessage: true,
          ),
          uuid: const Uuid(),
          maxWidth: 500,
          activeChatId: 'chat-1',
          flyInKey: null,
          showToolCalls: true,
          showReasoningTokens: true,
          showModelInfo: true,
          showTps: true,
          isEditing: false,
          actions: const <MessageBubbleAction>[],
          userMessageActions: const <MessageBubbleAction>[],
          onSwitchVariant: (_) {},
        ),
      ),
    );

    await tester.pumpWidget(item());
    await tester.pump();
    expect(
      tester.widget<MessageBubble>(find.byType(MessageBubble)).message,
      'live first',
    );

    runtime.pushStreamingText(
      index: 0,
      text: 'live second',
      reasoning: 'thinking second',
    );
    await tester.pump();
    final bubble = tester.widget<MessageBubble>(find.byType(MessageBubble));
    expect(bubble.message, 'live second');
    expect(bubble.reasoning, 'thinking second');

    await tester.pumpWidget(const SizedBox());
    runtime.endStream();
    expect(ChatRuntimeRegistry.instance.release('chat-1'), isTrue);
  });
}

// Signed reasoning blocks end to end on the client (CHAT-207): the server
// frame is bound to the request digest, stored on the tool round and on the
// answer, persisted with the payload, and replayed only to the same model
// after the same prefix. A chat without blocks sends the same bytes as
// before.

import 'dart:convert';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/services/chat_history_builder.dart';
import 'package:chuk_chat/features/chat/storage/chat_payload_codec.dart';
import 'package:chuk_chat/features/chat/services/chat_turn_stats.dart';
import 'package:chuk_chat/features/chat/prompt_cache/reasoning_replay.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _model = 'anthropic/claude-test';
const String _system = 'You are helpful.';
const List<Map<String, dynamic>> _tools = <Map<String, dynamic>>[
  {
    'type': 'function',
    'function': {'name': 'calculate', 'parameters': <String, dynamic>{}},
  },
];

final List<Map<String, dynamic>> _blocks = <Map<String, dynamic>>[
  {
    'type': 'reasoning.text',
    'text': 'think',
    'signature': 'sig-abc',
    'format': 'anthropic-claude-v1',
    'index': 0,
  },
];

Map<String, dynamic> _frame({String model = _model}) => <String, dynamic>{
  'model': model,
  'provider': 'anthropic',
  'blocks': _blocks,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  // Request 1: history H + message m. Its answer comes with blocks.
  final firstHistory = <Map<String, dynamic>>[
    {'role': 'user', 'content': 'earlier'},
    {'role': 'assistant', 'content': 'earlier answer'},
  ];
  const firstMessage = 'what now?';
  final record = signedReasoningFromFrame(
    _frame(),
    requestDigestFor(
      systemPrompt: _system,
      tools: _tools,
      history: firstHistory,
      message: firstMessage,
    ),
  )!;

  // Request 2: the same prefix, then the stored answer, then a new turn.
  List<Map<String, dynamic>> nextHistory({String system = _system}) => [
    ...firstHistory,
    {'role': 'user', 'content': firstMessage},
    {
      'role': 'assistant',
      'content': 'the answer',
      kSignedReasoningField: record.toJson(),
    },
    {'role': 'user', 'content': 'and then?'},
  ];

  group('applyReasoningReplay', () {
    test('same model and same prefix: the blocks go back', () {
      final out = applyReasoningReplay(
        nextHistory(),
        systemPrompt: _system,
        tools: _tools,
        modelId: _model,
      );
      expect(out[3][kReasoningDetailsField], _blocks);
      expect(out.any((e) => e.containsKey(kSignedReasoningField)), isFalse);
      // Every other entry is sent as it was.
      expect(
        jsonEncode(out.sublist(0, 3)),
        jsonEncode(nextHistory().sublist(0, 3)),
      );
      expect(
        jsonEncode(out[3]..remove(kReasoningDetailsField)),
        jsonEncode({'role': 'assistant', 'content': 'the answer'}),
      );
    });

    test('model switch: the blocks are dropped', () {
      final out = applyReasoningReplay(
        nextHistory(),
        systemPrompt: _system,
        tools: _tools,
        modelId: 'openai/gpt-test',
      );
      expect(out.any((e) => e.containsKey(kReasoningDetailsField)), isFalse);
      expect(out.any((e) => e.containsKey(kSignedReasoningField)), isFalse);
    });

    test('changed prefix (system prompt, earlier message): dropped', () {
      final otherSystem = applyReasoningReplay(
        nextHistory(),
        systemPrompt: 'Other system',
        tools: _tools,
        modelId: _model,
      );
      expect(
        otherSystem.any((e) => e.containsKey(kReasoningDetailsField)),
        isFalse,
      );
      final compacted = nextHistory()..[0] = {'role': 'user', 'content': 'x'};
      final out = applyReasoningReplay(
        compacted,
        systemPrompt: _system,
        tools: _tools,
        modelId: _model,
      );
      expect(out.any((e) => e.containsKey(kReasoningDetailsField)), isFalse);
    });

    test('a history without stored blocks is the same list', () {
      final plain = <Map<String, dynamic>>[
        {'role': 'user', 'content': 'q'},
        {'role': 'assistant', 'content': 'a'},
      ];
      expect(
        identical(
          applyReasoningReplay(
            plain,
            systemPrompt: _system,
            tools: _tools,
            modelId: _model,
          ),
          plain,
        ),
        isTrue,
      );
      expect(identical(withoutStoredReasoning(plain), plain), isTrue);
    });

    test('a stale replayed field from an earlier send never leaks', () {
      final history = nextHistory();
      history[1] = {...history[1], kReasoningDetailsField: _blocks};
      final out = applyReasoningReplay(
        history,
        systemPrompt: _system,
        tools: _tools,
        modelId: 'openai/gpt-test',
      );
      expect(out.any((e) => e.containsKey(kReasoningDetailsField)), isFalse);
    });
  });

  test('bindSignedReasoning: the frame meta gets the request digest', () async {
    final events = await WebSocketChatService.bindSignedReasoning(
      Stream<ChatStreamEvent>.fromIterable([
        const ChatStreamEvent.content('hi'),
        ChatStreamEvent.meta({kReasoningDetailsField: _frame()}),
        const ChatStreamEvent.meta({kReasoningDetailsField: 'broken'}),
        const ChatStreamEvent.done(),
      ]),
      () => 'digest-1',
    ).toList();
    final metas = events.whereType<MetaEvent>().toList();
    expect(metas, hasLength(1), reason: 'the malformed frame is dropped');
    final stored = SignedReasoning.fromJson(
      metas.single.meta[kReasoningDetailsField],
    )!;
    expect(stored.modelId, _model);
    expect(stored.prefixDigest, 'digest-1');
    expect(stored.blocks, _blocks);
    expect(events.first, isA<ContentEvent>());
    expect(events.last, isA<DoneEvent>());
  });

  group('tool loop', () {
    ToolLoopSession newSession(ToolCallHandler handler) =>
        handler.createSession(
          initialUserMessage: 'what is 2+2',
          history: const [],
          accessToken: 'test-token',
          toolCallingEnabled: true,
          discoveryMode: false,
          nativeToolCalling: true,
        );
    final call = NativeToolCall(
      id: 'c-1',
      name: 'calculate',
      arguments: jsonEncode({'expression': '2+2'}),
    );

    test(
      'a round with signed blocks stores them on its assistant entry',
      () async {
        final handler = ToolCallHandler();
        final session = newSession(handler);
        final result = await handler.processAssistantResponse(
          session: session,
          content: '',
          reasoning: 'think',
          turnSignals: ToolTurnSignals.fromMeta({
            'finish_reason': 'tool_calls',
            kReasoningDetailsField: record.toJson(),
          }),
          nativeToolCalls: [call],
        );
        final assistant = result.nextStep!.history.firstWhere(
          (m) => m['tool_calls'] != null,
        );
        expect(
          SignedReasoning.fromJson(assistant[kSignedReasoningField])!.blocks,
          _blocks,
        );
      },
    );

    test('a round without blocks keeps the old entry shape', () async {
      final handler = ToolCallHandler();
      final session = newSession(handler);
      final result = await handler.processAssistantResponse(
        session: session,
        content: '',
        reasoning: '',
        turnSignals: ToolTurnSignals.fromMeta({'finish_reason': 'tool_calls'}),
        nativeToolCalls: [call],
      );
      final assistant = result.nextStep!.history.firstWhere(
        (m) => m['tool_calls'] != null,
      );
      expect(assistant.keys.toList(), ['role', 'content', 'tool_calls']);
    });
  });

  group('the answer', () {
    setUp(ChatTurnStats.instance.debugReset);

    test('stamped from the last pass, cleared for a pass without blocks', () {
      final stats = ChatTurnStats.instance;
      stats.recordSignedReasoning('chat-1', record.toJson());
      final message = <String, String>{'sender': 'ai', 'text': 'a'};
      stats.stampSignedReasoning(message, 'chat-1');
      expect(decodeSignedReasoning(message[kSignedReasoningField]), isNotNull);
      stats.clearSignedReasoning('chat-1');
      stats.stampSignedReasoning(message, 'chat-1');
      expect(message.containsKey(kSignedReasoningField), isFalse);
    });

    test('payload round trip keeps the field; old messages have none', () {
      final encoded = jsonEncode(record.toJson());
      final message = ChatMessage(
        role: 'assistant',
        text: 'the answer',
        signedReasoning: encoded,
      );
      final payload = encodeChatPayload([
        ChatMessage(role: 'user', text: 'q').toJson(),
        message.toJson(),
      ]);
      final decoded = decodeChatPayload(payload);
      final back = ChatMessage.fromJson(decoded.messages[1]);
      expect(back.signedReasoning, encoded);
      expect(ChatMessage.fromJson(decoded.messages[0]).signedReasoning, isNull);
      // The UI map carries it on to the history builder.
      expect(
        ChatUiHelpers.messageToRawMap(back)[kSignedReasoningField],
        encoded,
      );
    });

    test('history builder: the field only on answers that have one', () async {
      final history = await ChatHistoryBuilder.build(
        messages: [
          {'sender': 'user', 'text': 'q1'},
          {'sender': 'ai', 'text': 'a1'},
          {'sender': 'user', 'text': 'q2'},
          {
            'sender': 'ai',
            'text': 'a2',
            kSignedReasoningField: jsonEncode(record.toJson()),
          },
        ],
        pendingUserText: 'q3',
      );
      final answers = history.where((e) => e['role'] == 'assistant').toList();
      expect(answers.first.keys.toList(), ['role', 'content']);
      expect(
        SignedReasoning.fromJson(answers.last[kSignedReasoningField])!.modelId,
        _model,
      );
    });
  });
}

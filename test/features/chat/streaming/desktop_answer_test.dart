import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/streaming/desktop_answer.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';

void main() {
  test(
    'the continuation prefix appears once in flat and rich answers',
    () async {
      final pending = ToolCall(name: 'test');
      final nested = ToolCall(name: 'nested', status: ToolCallStatus.running);
      final answer = await completeDesktopAnswer(
        chatId: 'A',
        result: ToolLoopResult.finalAnswer(
          content: 'end',
          reasoning: '',
          toolCalls: [pending],
          producedBlocks: [const ContentBlock.text('result')],
        ),
        content: 'end',
        prefix: 'start ',
        blocks: [
          const ContentBlock.text('start '),
          ContentBlock.toolCalls([nested]),
        ],
      );
      expect(answer.text, 'start end');
      expect(answer.calls.single.status, ToolCallStatus.error);
      expect(nested.status, ToolCallStatus.error);
      final blocks = (jsonDecode(answer.blocksJson!) as List).cast<Map>();
      expect(blocks.map((b) => b['text']), ['start ', null, 'result', 'end']);
    },
  );

  test('plain answers stay flat', () async {
    final answer = await completeDesktopAnswer(
      chatId: 'A',
      result: ToolLoopResult.finalAnswer(content: 'hello', reasoning: ''),
      content: 'hello',
      prefix: '',
      blocks: [],
    );
    expect(answer.text, 'hello');
    expect(answer.calls, isEmpty);
    expect(answer.blocksJson, isNull);
  });
}

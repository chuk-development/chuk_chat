import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/services/tool_enforcer.dart';
import 'package:chuk_chat/features/tools/services/tool_loop.dart';
import 'package:chuk_chat/features/tools/services/tool_response_parsing.dart';
import 'package:chuk_chat/features/tools/services/tool_turn_signals.dart';

void main() {
  test('only leading or intervening prose needs interleaved rendering', () {
    final first = ToolCall(name: 'weather');
    final last = ToolCall(name: 'calculate');
    const tag = '<tool_call>{}</tool_call>';
    final calls = [first, last];
    expect(splitInterleavedSegments('$tag $tag summary', calls), isEmpty);
    expect(splitInterleavedSegments('intro $tag', calls), isEmpty);
    final segments = splitInterleavedSegments(
      'intro $tag between $tag end',
      calls,
    );
    expect(segments.map((s) => s.toolCall ?? s.text), [
      'intro',
      first,
      'between',
      last,
      'end',
    ]);
  });

  test(
    'bad JSON and non-object input are marked while empty args stay valid',
    () {
      final session = ToolLoopSession(
        latestUserMessage: 'hello',
        history: [],
        accessToken: '',
        enforcer: ToolEnforcer(),
        toolCallingEnabled: true,
        discoveryMode: false,
      );
      final calls = nativeCallsToParsed(session, [
        for (final raw in ['[]', '{', '', '{}', '{"x":2}'])
          NativeToolCall(id: 'one', name: 'test', arguments: raw),
      ]);
      expect(calls.map((call) => call['id']).toSet(), hasLength(5));
      expect(calls.map((call) => call['arguments']), [
        {kMalformedArgumentsKey: '[]'},
        {kMalformedArgumentsKey: '{'},
        <String, dynamic>{},
        <String, dynamic>{},
        {'x': 2},
      ]);
    },
  );

  test('provider reasons ignore malformed metadata and keep precedence', () {
    final signals = ToolTurnSignals.fromMeta({
      'stop_reason': '  ',
      'finish_reason': ' STOP ',
      'response': {'stop_reason': false},
      'provider': {'finish_reason': 'length'},
      'choice': 42,
      'choices': [
        {'stop_reason': ' Tool_Use '},
      ],
    });
    expect(signals.stopReason, 'tool_use');
    expect(signals.finishReason, 'stop');
    expect(ToolTurnSignals.fromMeta({'choices': []}).stopReason, isNull);
  });
}

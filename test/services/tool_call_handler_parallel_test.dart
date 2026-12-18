// Parallel tool calls (CHAT-340): read-only calls of one round run at the
// same time, a call that writes is a barrier, results keep the call order.

import 'dart:async';
import 'dart:convert';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart'
    show NativeToolCall;
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/features/tools/services/tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  ToolLoopSession newSession(ToolCallHandler handler) => handler.createSession(
    initialUserMessage: 'several things',
    history: const [],
    accessToken: 'test-token',
    toolCallingEnabled: true,
    discoveryMode: false,
    nativeToolCalling: true,
  );

  NativeToolCall call(String id, String name, Map<String, dynamic> args) =>
      NativeToolCall(id: id, name: name, arguments: jsonEncode(args));

  test('read-only calls overlap, a write runs alone between them', () async {
    final handler = ToolCallHandler();
    final executor = handler.toolExecutor;
    final events = <String>[];
    var running = 0;
    var peak = 0;
    executor.debugRunOverride = (name, args) async {
      final tag = '$name:${args['expression'] ?? args['action']}';
      events.add('start $tag');
      running++;
      if (running > peak) peak = running;
      // Let every call that was started together get going.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      running--;
      events.add('end $tag');
      return ToolExecutionResult(output: 'ok $tag', isError: false);
    };
    addTearDown(() => executor.debugRunOverride = null);

    final session = newSession(handler);
    final result = await handler.processAssistantResponse(
      session: session,
      content: '',
      reasoning: '',
      nativeToolCalls: [
        call('a', 'calculate', {'expression': '1+1'}),
        call('b', 'calculate', {'expression': '2+2'}),
        call('w', 'notes', {'action': 'list'}),
        call('c', 'calculate', {'expression': '3+3'}),
        call('d', 'calculate', {'expression': '4+4'}),
      ],
    );

    expect(result.shouldContinue, isTrue);
    // a and b start together, before either ends.
    expect(events.sublist(0, 2), [
      'start calculate:1+1',
      'start calculate:2+2',
    ]);
    // The write starts only after both reads ended, and ends before c and d.
    final wStart = events.indexOf('start notes:list');
    final wEnd = events.indexOf('end notes:list');
    expect(wStart, greaterThan(events.indexOf('end calculate:1+1')));
    expect(wStart, greaterThan(events.indexOf('end calculate:2+2')));
    expect(events.indexOf('start calculate:3+3'), greaterThan(wEnd));
    expect(events.indexOf('start calculate:4+4'), greaterThan(wEnd));
    // c and d overlap again.
    expect(
      events.indexOf('start calculate:4+4'),
      lessThan(events.indexOf('end calculate:3+3')),
    );
    expect(peak, 2);

    // The model gets every result in the order of the calls.
    final results = result.nextStep!.history
        .where((m) => m['role'] == 'tool')
        .toList();
    expect(results.map((m) => m['tool_call_id']), ['a', 'b', 'w', 'c', 'd']);
    expect(results[3]['content'], contains('ok calculate:3+3'));
  });

  test('a read-only call that throws becomes its error result', () async {
    final handler = ToolCallHandler();
    final executor = handler.toolExecutor;
    executor.debugRunOverride = (name, args) async {
      if (args['expression'] == 'boom') throw StateError('broken');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return ToolExecutionResult(
        output: 'ok ${args['expression']}',
        isError: false,
      );
    };
    addTearDown(() => executor.debugRunOverride = null);

    final session = newSession(handler);
    final result = await handler.processAssistantResponse(
      session: session,
      content: '',
      reasoning: '',
      nativeToolCalls: [
        call('a', 'calculate', {'expression': '1+1'}),
        call('b', 'calculate', {'expression': 'boom'}),
      ],
    );

    final results = result.nextStep!.history
        .where((m) => m['role'] == 'tool')
        .toList();
    expect(results[0]['content'], contains('ok 1+1'));
    expect(results[1]['content'], contains('broken'));
  });
}

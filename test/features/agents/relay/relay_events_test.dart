import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/relay/relay_events.dart';

void main() {
  test('interleaved events retain their own route and replay cursor', () {
    final first = decodeAgentsRelayEvent({
      'type': 'delta',
      'session_key': 'a',
      'run_id': 'one',
      'replay': true,
      'mid': '41',
      'content': 'answer',
    }) as AgentsRelayDelta;
    final second = decodeAgentsRelayEvent({
      'type': 'reaction',
      'session_key': 'b',
      'run_id': 'two',
      'emoji': ' 👋 ',
      'mid': 42,
    }) as AgentsRelayReaction;
    final unscoped = decodeAgentsRelayEvent({
      'type': 'done',
      'session_key': '',
      'run_id': 3,
    }) as AgentsRelayDone;

    expect(agentsRelayRoute(first), (sessionKey: 'a', runId: 'one'));
    expect(first.replay, isTrue);
    expect(first.mid, 41);
    expect(first.text, 'answer');
    expect(agentsRelayRoute(second), (sessionKey: 'b', runId: 'two'));
    expect(second.emoji, '👋');
    expect(second.replay, isFalse);
    expect(second.mid, 42);
    expect(agentsRelayRoute(unscoped), (sessionKey: null, runId: null));
  });

  test('control frames and invalid events do not create transcript rows', () {
    for (final payload in <Map<String, dynamic>>[
      {'type': 'host_route'},
      {'type': 'unknown'},
      {'type': 'user_saved', 'user_mid': 1, 'replay': true},
      {'type': 'message', 'text': '  '},
      {'type': 'room_turn', 'room_id': 'a'},
      {'type': 'browser_data', 'data': '??'},
    ]) {
      expect(decodeAgentsRelayEvent(payload), isNull);
    }
  });

  test('invalid file bodies keep their replay metadata and discard bytes', () {
    for (final body in [null, '??', 'AQI=']) {
      final file = decodeAgentsRelayEvent({
        'type': 'file',
        'name': ' example ',
        'mime_type': 'text/plain',
        'size': 3,
        'data': body,
        'replay': true,
        'mid': '18',
      }) as AgentsRelayFile;
      expect(file.isValid, isFalse);
      expect(file.bytes, isNull);
      expect(file.error, isNotEmpty);
      expect(file.name, 'example');
      expect(file.mimeType, 'text/plain');
      expect(file.declaredSize, 3);
      expect(file.replay, isTrue);
      expect(file.mid, 18);
    }
  });

  test('room history uses the live parser and skips malformed turns', () {
    final turn = {'agent_id': 'a', 'handle': 'agent', 'round': '2'};
    final live = decodeAgentsRelayEvent({
      'type': 'room_turn',
      'room_id': 'r',
      ...turn,
    }) as AgentsRelayRoomTurn;
    final history = decodeAgentsRelayEvent({
      'type': 'room_history',
      'room_id': 'r',
      'turns': [
        null,
        {},
        turn,
        {'kind': 'user', 'text': 'hello'},
      ],
    }) as AgentsRelayRoomHistory;
    expect(history.turns, hasLength(2));
    expect(history.turns.first.roomId, live.roomId);
    expect(history.turns.first.agentId, live.agentId);
    expect(history.turns.first.round, live.round);
    expect(history.turns.last.round, 0);
    expect(history.turns.last.text, 'hello');
  });
}

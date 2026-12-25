import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/network/client_request_ids.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/streaming/desktop_turn.dart';
import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';

void main() {
  const chat = '00000000-0000-0000-0000-000000000001';
  DesktopTurn turn(
    DesktopTurnKind kind, {
    String input = '',
    String chatId = chat,
  }) => DesktopTurn(
    kind: kind,
    input: input,
    chatId: chatId,
    history: [
      {'text': 'prior'},
      {'text': 'reply'},
    ],
    user: kind == DesktopTurnKind.continuation
        ? null
        : {'messageId': 'question'},
  );

  tearDown(() {
    ClientRequestIds.debugReset();
    ChatOrigin.reset();
  });

  test('navigation and later edits cannot change the turn being retried', () {
    final question = {'sentAt': 'time', 'messageId': 'id'};
    final history = [
      {'text': 'first'},
    ];
    final pending = DesktopTurn(
      kind: DesktopTurnKind.edit,
      chatId: chat,
      input: '',
      user: question,
      history: history,
    );
    question.clear();
    history.first['text'] = 'another chat';
    history.clear();
    expect(pending.rows.single['text'], 'first');
    expect(pending.sentAt, 'time');
    expect(pending.messageKey, 'messageId:id');
  });

  test('only the first pass of a regenerate replaces a host answer', () {
    for (final kind in DesktopTurnKind.values) {
      final current = turn(kind);
      expect(current.regenerateAt(0), kind == DesktopTurnKind.regenerate);
      expect(current.regenerateAt(1), isFalse);
      expect(current.madeAt, kind == DesktopTurnKind.continuation ? 1 : 2);
      expect(
        current.retryKind,
        kind == DesktopTurnKind.continuation ? 'continue' : null,
      );
    }
    expect(
      turn(DesktopTurnKind.continuation, input: 'Continue').retryKind,
      isNull,
    );
  });

  test('replay prefers outbox ids, then the original unacknowledged turn', () {
    final original = turn(DesktopTurnKind.send);
    original.keepForRetry(StreamErrorCodes.connectionLost, 'pending');
    ClientRequestIds.arm(chat, 'outbox');
    expect(turn(DesktopTurnKind.edit).takeRequestBase(), 'outbox');
    expect(turn(DesktopTurnKind.send).takeRequestBase(), isNot('pending'));
    expect(turn(DesktopTurnKind.regenerate).takeRequestBase(), 'pending');
    expect(turn(DesktopTurnKind.edit).takeRequestBase(), isNot('pending'));
  });

  test(
    'only recoverable hosted requests can reuse an id, within the retry limit',
    () {
      ChatOrigin.agentsEnabled = true;
      final host = turn(DesktopTurnKind.send, chatId: 'assistant-thread');
      final hosted = turn(DesktopTurnKind.send);
      expect(
        hosted.retryPassOnSameId(StreamErrorCodes.requestPending, 0),
        isTrue,
      );
      expect(
        hosted.retryPassOnSameId(
          StreamErrorCodes.connectionLost,
          ClientRequestIds.maxPassResends,
        ),
        isFalse,
      );
      expect(hosted.retryPassOnSameId(StreamErrorCodes.billing, 0), isFalse);
      expect(
        host.retryPassOnSameId(StreamErrorCodes.connectionLost, 0),
        isFalse,
      );
      host.keepForRetry(StreamErrorCodes.requestPending, 'host');
      hosted.keepForRetry(StreamErrorCodes.billing, 'billing');
      for (final current in [host, hosted]) {
        expect(
          ClientRequestIds.takeForRetry(current.chatId, current.messageKey),
          isNull,
        );
      }
    },
  );

  test('live answer keeps the prefix while tool output stays private', () {
    final prior = [const ContentBlock.text('answer')];
    final output = DesktopTurnOutput(priorText: 'answer ', priorBlocks: prior);
    prior.clear();
    expect(output.liveText('!'), 'answer!');
    expect(output.liveText('hidden <tool_call>'), 'answer');
    output.blocks.add(const ContentBlock.text('working'));
    expect(output.liveText('hidden'), 'answer');
    output.previousToolCallCount = 2;
    expect(output.retryEmpty('', hasArtifacts: true), isFalse);
    expect(output.retryEmpty('answer', hasArtifacts: false), isFalse);
    expect(output.blocks, hasLength(2));
    expect(output.retryEmpty(' ', hasArtifacts: false), isTrue);
    expect(output.previousToolCallCount, 0);
    expect(output.blocks.single.text, 'answer');
    expect(output.liveText('!'), 'answer!');
    expect(output.retryEmpty('', hasArtifacts: false), isFalse);
  });

  test(
    'a cut answer includes the interruption once in both representations',
    () {
      final output = DesktopTurnOutput(priorText: 'begin');
      final note = turnErrorNote('timeout');
      final (text, blocks) = output.interruption(
        'ning<tool_call>hidden',
        'timeout',
      );
      expect(text, 'beginning\n\n$note');
      expect(jsonDecode(blocks!), [
        {'type': 'text', 'text': 'begin'},
        {'type': 'text', 'text': 'ning\n\n$note'},
      ]);
      expect(output.blocks.single.text, 'begin');
      expect(DesktopTurnOutput().interruption(null, 'timeout'), (note, null));
      expect(DesktopTurnOutput().interruption('cut', 'timeout'), (
        'cut\n\n$note',
        null,
      ));
      // A transport failure never shows its raw text (CHAT-434).
      final (raw, _) = DesktopTurnOutput().interruption(
        null,
        'WebSocket connection failed: SocketException: Failed host lookup',
      );
      expect(raw, isNot(contains('SocketException')));
      expect(
        DesktopTurnOutput().interruption(
          null,
          'Error: boom',
          agentsThread: true,
        ),
        ('boom', null),
      );
    },
  );

  test('an Agents retry that fails again shows the host error once', () {
    const String why = 'This model is unavailable right now.';
    final output = DesktopTurnOutput(
      priorText: 'Checking.\n\n$why',
      priorBlocks: const <ContentBlock>[ContentBlock.text('Checking.\n\n$why')],
    );
    final (text, blocks) = output.interruption(null, why, agentsThread: true);
    expect(text, 'Checking.\n\n$why');
    expect(RegExp(RegExp.escape(why)).allMatches(blocks!), hasLength(1));
  });
}

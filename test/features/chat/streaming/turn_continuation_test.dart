import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/chat_failure_codes.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/streaming/turn_continuation.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';
import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';
import 'package:chuk_chat/features/chat/composer/continue_dock.dart';

List<Map<String, String>> _chat({
  String? code,
  String status = 'interrupted',
  String answer = 'Roses are red,',
  String userStatus = '',
  String userText = 'write a poem',
}) => <Map<String, String>>[
  <String, String>{
    'sender': 'user',
    'text': userText,
    if (userStatus.isNotEmpty) 'status': userStatus,
  },
  <String, String>{
    'sender': 'ai',
    'text': answer,
    if (status.isNotEmpty) 'status': status,
    TurnContinuation.failureCodeKey: ?code,
  },
];

bool _eligible(
  List<Map<String, String>> messages, {
  bool busy = false,
  bool hasDraft = false,
  bool hasAttachments = false,
  bool hasQueued = false,
  bool agentsThread = false,
}) => TurnContinuation.eligible(
  messages: messages,
  busy: busy,
  hasDraft: hasDraft,
  hasAttachments: hasAttachments,
  hasQueued: hasQueued,
  agentsThread: agentsThread,
);

void main() {
  group('TurnContinuation.eligible', () {
    test('a cut answer after a transient failure is continuable', () {
      for (final String code in <String>[
        StreamErrorCodes.upstreamInterrupted,
        StreamErrorCodes.streamInterrupted,
        StreamErrorCodes.idleTimeout,
        StreamErrorCodes.upstreamNetwork,
        StreamErrorCodes.upstreamNoStream,
        StreamErrorCodes.upstreamFirstByteTimeout,
        'rate_limited',
        'upstream_no_output',
        ChatFailureCodes.invalidToolArguments,
      ]) {
        expect(_eligible(_chat(code: code)), isTrue, reason: code);
      }
    });

    test('a row with no code (loaded after a restart) is continuable', () {
      expect(_eligible(_chat()), isTrue);
    });

    test('rejections and billing are not continuable', () {
      for (final String code in <String>[
        StreamErrorCodes.billing,
        'upstream_rejected',
        'model_unavailable',
        'invalid_payload',
        StreamErrorCodes.duplicateUnavailable,
        'some_unknown_code',
      ]) {
        expect(_eligible(_chat(code: code)), isFalse, reason: code);
      }
    });

    test('hidden while anything else waits', () {
      final List<Map<String, String>> chat = _chat(
        code: StreamErrorCodes.upstreamInterrupted,
      );
      expect(_eligible(chat, busy: true), isFalse);
      expect(_eligible(chat, hasDraft: true), isFalse);
      expect(_eligible(chat, hasAttachments: true), isFalse);
      expect(_eligible(chat, hasQueued: true), isFalse);
      expect(_eligible(chat, agentsThread: true), isFalse);
    });

    test('needs an interrupted answer as the last row', () {
      expect(_eligible(_chat(status: '')), isFalse);
      expect(_eligible(<Map<String, String>>[]), isFalse);
      final List<Map<String, String>> userLast = _chat()
        ..add(<String, String>{'sender': 'user', 'text': 'more'});
      expect(_eligible(userLast), isFalse);
    });

    test('needs admitted user input before the answer', () {
      expect(_eligible(_chat(userStatus: 'pending')), isFalse);
      expect(_eligible(_chat(userStatus: 'failed')), isFalse);
      expect(_eligible(_chat(userText: '  ')), isFalse);
      expect(
        _eligible(<Map<String, String>>[
          <String, String>{
            'sender': 'ai',
            'text': 'hello',
            'status': 'interrupted',
          },
        ]),
        isFalse,
      );
    });

    test('needs something to go on from', () {
      expect(_eligible(_chat(answer: '')), isFalse);
      expect(_eligible(_chat(answer: kConnectionErrorNotice)), isFalse);
    });

    test('a finalize that succeeds clears the code', () {
      final Map<String, String> row = TurnContinuation.withFailureCode(
        <String, String>{'sender': 'ai'},
        'rate_limited',
      );
      expect(row[TurnContinuation.failureCodeKey], 'rate_limited');
      markTurnError(row, failed: false);
      expect(row.containsKey(TurnContinuation.failureCodeKey), isFalse);
    });
  });

  group('ChatFailureCodes', () {
    test('every code is listed once', () {
      final List<String> codes = ChatFailureCodes.all
          .map((ChatFailureCode c) => c.code)
          .toList();
      expect(codes.toSet().length, codes.length);
    });

    test('every client error code is in the table', () {
      for (final String code in <String>{
        ...StreamErrorCodes.retryable,
        ...StreamErrorCodes.resendSameId,
        StreamErrorCodes.upstreamStatus,
        StreamErrorCodes.billing,
        StreamErrorCodes.duplicateInFlight,
        StreamErrorCodes.clientRequestIdConflict,
        StreamErrorCodes.invalidClientRequestId,
        StreamErrorCodes.duplicateUnavailable,
      }) {
        expect(ChatFailureCodes.of(code), isNotNull, reason: code);
      }
    });

    test('status codes follow the upstream class when there is one', () {
      expect(
        ChatFailureCodes.continuable('upstream_status', errorClass: 'server'),
        isTrue,
      );
      expect(
        ChatFailureCodes.continuable(
          'upstream_status',
          errorClass: 'invalid_request',
        ),
        isFalse,
      );
      expect(ChatFailureCodes.continuable('upstream_status'), isTrue);
      expect(ChatFailureCodes.continuable('upstream_rejected'), isFalse);
      expect(ChatFailureCodes.continuable(null), isFalse);
    });
  });

  group('request meta', () {
    test('a continue is marked in x_chuk, nothing else changes', () {
      final Map<String, dynamic> plain = WebSocketChatService.requestMeta(
        chatId: 'c1',
        requestPass: 1,
      );
      final Map<String, dynamic> cont = WebSocketChatService.requestMeta(
        chatId: 'c1',
        requestPass: 1,
        retryKind: TurnContinuation.retryKind,
      );
      expect(plain.containsKey('retry'), isFalse);
      expect(cont['retry'], 'continue');
      expect(Map<String, dynamic>.from(cont)..remove('retry'), plain);
    });

    test('a chuk_chat chat sends no written continue request', () {
      expect(TurnContinuation.inputFor('some-chat'), isEmpty);
    });
  });

  group('ContinueDock', () {
    testWidgets('shows one Continue button and calls back', (tester) async {
      int taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ContinueDock(visible: true, onContinue: () => taps++),
          ),
        ),
      );
      expect(find.text('Continue'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('composer-continue-button')));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('draws nothing when hidden', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ContinueDock(visible: false, onContinue: () {})),
        ),
      );
      expect(
        find.byKey(const ValueKey('composer-continue-dock')),
        findsNothing,
      );
    });
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:chuk_chat/core/platform/permission_handler_stub.dart'
    if (dart.library.io) 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/assistant/assistant_overlay.dart';
import 'package:chuk_chat/features/assistant/assistant_session.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';

Uint8List _frame(int amplitude) {
  final data = ByteData(640);
  for (var i = 0; i < 320; i++) {
    data.setInt16(i * 2, i.isEven ? amplitude : -amplitude, Endian.little);
  }
  return data.buffer.asUint8List();
}

class _Input {
  final audio = StreamController<Uint8List>.broadcast(sync: true);
  final account = Completer<String?>();
  var permission = PermissionStatus.granted;
  late final session = AssistantSession(
    accessToken: () => account.future,
    permission: () async => permission,
    audio: () => audio.stream,
  );

  void question() {
    for (var i = 0; i < 14; i++) {
      audio.add(_frame(500));
    }
    for (var i = 0; i < 28; i++) {
      audio.add(_frame(0));
    }
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => WebSocketChatService.debugHostedSend = null);

  testWidgets('cold gesture buffers the first word through slow auth, shows '
      'the transcript, executes a tool and listens again', (tester) async {
    final input = _Input();
    var uploads = 0;
    var passes = 0;
    final answer = StreamController<ChatStreamEvent>();
    WebSocketChatService.debugHostedSend = (_) {
      passes++;
      if (passes == 1) {
        return Stream.value(
          const ChatStreamEvent.toolCalls([
            NativeToolCall(id: 'call', name: 'get_time', arguments: '{}'),
          ]),
        );
      }
      return answer.stream;
    };
    await http.runWithClient(
      () async {
        await tester.pumpWidget(AssistantOverlayApp(session: input.session));
        await tester.pump();
        expect(input.audio.hasListener, isTrue);
        final page = tester.element(find.byType(AssistantOverlayPage));
        expect(Navigator.canPop(page), isFalse);
        expect(ModalRoute.of(page)?.settings.name, assistantOverlayRouteName);
        input.audio.add(_frame(0));
        await tester.pump();
        expect(find.text('Ich höre zu'), findsOneWidget);
        final wave = find.byType(AssistantWaveform);
        expect(tester.getSize(wave).width, greaterThan(100));
        expect(tester.widget<AssistantWaveform>(wave).level, 0);
        input.audio.add(_frame(1200));
        await tester.pump();
        expect(tester.widget<AssistantWaveform>(wave).level, greaterThan(.1));
        input.question();
        await tester.pump(const Duration(seconds: 8));
        expect(input.session.phase, AssistantPhase.transcribing);
        expect(input.audio.hasListener, isFalse);
        expect(input.session.error, isEmpty);
        expect(uploads, 0);
        input.account.complete('test-token');
        await tester.pump();
        await tester.pump();
        expect(uploads, 1);
        expect(passes, 2);
        expect(input.session.tools.single.done, isTrue);
        expect(find.textContaining('Wie spät ist es?'), findsOneWidget);
        answer.add(const ChatStreamEvent.content('Teil'));
        answer.add(const ChatStreamEvent.finalContent('Kurz nach vier.'));
        unawaited(answer.close());
        await tester.pump();
        input.audio.add(_frame(0));
        await tester.pump();
        expect(input.session.listening, isTrue);
        expect(find.text('Kurz nach vier.'), findsOneWidget);
        expect(uploads, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(input.audio.hasListener, isFalse);
      },
      () => MockClient((request) async {
        uploads++;
        expect(request.url.path, '/v1/ai/transcribe-audio');
        expect(request.headers['Authorization'], 'Bearer test-token');
        final body = latin1.decode(request.bodyBytes);
        expect(body, contains('name="language"\r\n\r\nde'));
        final start = body.indexOf('RIFF');
        expect(start, greaterThan(0));
        final wav = ByteData.sublistView(request.bodyBytes, start);
        expect(wav.getUint32(40, Endian.little), (1 + 1 + 14 + 28) * 640);
        expect(wav.getInt16(44 + 640, Endian.little), 1200);
        return http.Response.bytes(
          utf8.encode('{"text":"Wie spät ist es?"}'),
          200,
        );
      }),
    );
  });

  testWidgets('pause releases capture, resume starts a clean utterance', (
    tester,
  ) async {
    final input = _Input();
    await input.session.start();
    input.audio.add(_frame(5000));
    await input.session.toggleMute();
    expect(input.audio.hasListener, isFalse);
    expect(input.session.level.value, 0);
    input.question();
    await input.session.toggleMute();
    input.audio.add(_frame(0));
    expect(input.session.listening, isTrue);
    input.session.dispose();
  });

  testWidgets('denied permission and a missing first frame are recoverable', (
    tester,
  ) async {
    final input = _Input()..permission = PermissionStatus.denied;
    await input.session.start();
    expect(input.session.error, contains('Mikrofon'));
    expect(input.audio.hasListener, isFalse);
    input.permission = PermissionStatus.granted;
    await input.session.toggleMute();
    await tester.pump(const Duration(seconds: 5));
    expect(input.session.phase, AssistantPhase.error);
    expect(input.audio.hasListener, isFalse);
    await input.session.toggleMute();
    input.audio.add(_frame(1));
    expect(input.session.listening, isTrue);
    input.audio.addError(StateError('interrupted'));
    expect(input.session.phase, AssistantPhase.error);
    expect(input.audio.hasListener, isFalse);
    input.session.dispose();
  });

  testWidgets('sign-out is reported only after speech, never uploads', (
    tester,
  ) async {
    final input = _Input();
    input.account.complete(null);
    await input.session.start();
    input.audio.add(_frame(0));
    expect(input.session.listening, isTrue);
    input.question();
    await tester.pump();
    expect(input.session.error, contains('melde dich an'));
    expect(input.session.canRetryAudio, isFalse);
    expect(input.audio.hasListener, isFalse);
    input.session.dispose();
  });

  testWidgets('closing during recovery prevents late upload', (tester) async {
    final input = _Input();
    var sent = false;
    await http.runWithClient(
      () async {
        await input.session.start();
        input.question();
        input.session.dispose();
        input.account.complete('late');
        await tester.pump();
        expect(sent, isFalse);
      },
      () => MockClient((_) async {
        sent = true;
        return http.Response('{}', 200);
      }),
    );
  });

  testWidgets(
    'transient failure retains exactly one recording for explicit retry',
    (tester) async {
      final input = _Input();
      input.account.complete('valid');
      final uploads = <String>[];
      await http.runWithClient(
        () async {
          await input.session.start();
          input.question();
          await tester.pump();
          expect(input.session.canRetryAudio, isTrue);
          expect(input.audio.hasListener, isFalse);
          await input.session.toggleMute();
          expect(uploads, hasLength(2));
          expect(uploads.first, uploads.last);
          expect(input.audio.hasListener, isTrue);
          input.session.dispose();
        },
        () => MockClient((request) async {
          final body = latin1.decode(request.bodyBytes);
          uploads.add(
            body.substring(body.indexOf('RIFF'), body.lastIndexOf('\r\n--')),
          );
          return uploads.length == 1
              ? http.Response('{}', 503)
              : http.Response('{"text":""}', 200);
        }),
      );
    },
  );
  testWidgets('401 retries once with a newly rotated launcher token', (
    tester,
  ) async {
    final input = _Input();
    var token = 'first';
    final seen = <String?>[];
    final session = AssistantSession(
      accessToken: () async => token,
      permission: () async => PermissionStatus.granted,
      audio: () => input.audio.stream,
    );
    await http.runWithClient(
      () async {
        await session.start();
        input.question();
        await tester.pump();
        expect(seen, ['Bearer first', 'Bearer second']);
        expect(session.error, isEmpty);
        session.dispose();
      },
      () => MockClient((request) async {
        seen.add(request.headers['Authorization']);
        token = 'second';
        return seen.length == 1
            ? http.Response('{}', 401)
            : http.Response('{"text":""}', 200);
      }),
    );
  });

  testWidgets(
    'closing during transcription prevents all model and tool calls',
    (tester) async {
      final input = _Input();
      input.account.complete('test-token');
      final response = Completer<http.Response>();
      var modelCalls = 0;
      WebSocketChatService.debugHostedSend = (_) {
        modelCalls++;
        return const Stream.empty();
      };
      await http.runWithClient(() async {
        await input.session.start();
        input.question();
        await tester.pump();
        input.session.dispose();
        response.complete(http.Response('{"text":"Wie viel Uhr?"}', 200));
        await tester.pump();
        expect(modelCalls, 0);
        expect(input.audio.hasListener, isFalse);
      }, () => MockClient((_) => response.future));
    },
  );
}

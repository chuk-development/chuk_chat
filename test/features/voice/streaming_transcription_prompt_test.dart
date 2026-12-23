// The names for a live dictation: only a server that says it uses them gets
// to transcribe with the socket. Today's server ignores the field.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/voice/services/streaming_transcription_service.dart';

void main() {
  late HttpServer server;
  late List<Map<String, dynamic>> hellos;
  late Map<String, dynamic> ready;

  setUp(() async {
    hellos = <Map<String, dynamic>>[];
    ready = <String, dynamic>{'status': 'ready'};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest q) async {
      final WebSocket socket = await WebSocketTransformer.upgrade(q);
      socket.listen((Object? m) {
        hellos.add(jsonDecode('$m') as Map<String, dynamic>);
        socket.add(jsonEncode(ready));
      });
    });
    StreamingTranscriptionService.debugUrl = Uri.parse(
      'ws://127.0.0.1:${server.port}/',
    );
  });
  tearDown(() async {
    StreamingTranscriptionService.debugUrl = null;
    StreamingTranscriptionService.serverIgnoresPrompt = false;
    await server.close(force: true);
  });

  Future<StreamingTranscriptionService> connect(String? prompt) async {
    final StreamingTranscriptionService s = StreamingTranscriptionService();
    addTearDown(s.dispose);
    expect(await s.connect(accessToken: 't', prompt: prompt), isTrue);
    return s;
  }

  test('without names nothing changes', () async {
    final StreamingTranscriptionService s = await connect(null);
    expect(hellos.single['config'], isNot(contains('prompt')));
    expect(s.takesPrompt, isFalse);
    expect(StreamingTranscriptionService.serverIgnoresPrompt, isFalse);
  });

  test('a server that ignores the names is remembered', () async {
    final StreamingTranscriptionService s = await connect('Anna');
    expect((hellos.single['config'] as Map<String, dynamic>)['prompt'], 'Anna');
    expect(s.takesPrompt, isFalse);
    expect(StreamingTranscriptionService.serverIgnoresPrompt, isTrue);
  });

  test('a server that takes them keeps the live socket', () async {
    ready['prompt'] = true;
    final StreamingTranscriptionService s = await connect('Anna');
    expect(s.takesPrompt, isTrue);
    expect(StreamingTranscriptionService.serverIgnoresPrompt, isFalse);
  });
}

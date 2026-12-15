import 'dart:convert';
import 'dart:io' show Directory;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/chat/services/chat_api_service.dart';
import 'package:chuk_chat/core/platform/io_helper.dart' show File;

void main() {
  test(
    'web and native text uploads preserve UTF-8 and report completion once',
    () async {
      final dir = await Directory.systemTemp.createTemp('text-attachment');
      addTearDown(() => dir.delete(recursive: true));
      const text = 'Grüße aus Köln 👋 世界';
      final bytes = utf8.encode('\uFEFF$text');
      final file = await File('${dir.path}/note.TXT').writeAsBytes(bytes);
      final events = <(String, bool, String?, String?)>[];
      final api = ChatApiService(
        onUploadStatusUpdate: (id, markdown, uploading, error, {pageImages}) =>
            events.add((id, uploading, markdown, error)),
      );
      await api.performFileUpload(file, 'note.TXT', 'native');
      await api.performFileUploadFromBytes(bytes, 'note.TXT', 'web');
      const markdown = '**File: note.TXT**\n\n```txt\n$text\n```';
      expect(events, [
        ('native', true, null, null),
        ('native', false, markdown, null),
        ('web', true, null, null),
        ('web', false, markdown, null),
      ]);
    },
  );

  Future<TranscriptionResult> transcribe(http.Response response) =>
      http.runWithClient(
        () => ChatApiService().transcribeAudioBytes(
          bytes: Uint8List(4),
          filename: 'recording.wav',
          accessToken: 'test',
        ),
        () => MockClient((_) async => response),
      );

  test(
    'transcription decodes UTF-8 JSON even without a content type',
    () async {
      final result = await transcribe(
        http.Response.bytes(
          utf8.encode('{"text":"Grüße 👋","x_groq":{"id":"a"}}'),
          200,
        ),
      );
      expect(result.text, 'Grüße 👋');
      expect(result.metadata, {'id': 'a'});
    },
  );

  test(
    'transcription retains the status and the first validation error',
    () async {
      await expectLater(
        transcribe(http.Response('{"detail":[{"msg":"bad audio"}]}', 422)),
        throwsA(
          isA<TranscriptionException>()
              .having((e) => e.statusCode, 'status', 422)
              .having((e) => e.message, 'message', 'bad audio'),
        ),
      );
    },
  );
}

// lib/features/chat/services/chat_api_service.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:chuk_chat/core/files/file_constants.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/core/files/file_conversion_service.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/network/exponential_backoff.dart';
import 'package:chuk_chat/core/platform/io_helper.dart';
import 'package:chuk_chat/core/errors/user_error.dart';

/// A service for handling chat-related API interactions,
/// such as file uploads.
class ChatApiService {
  // Callback for UI updates: (fileId, markdownContent, isUploading, snackBarMessage)
  // `pageImages` carries the rendered pages of a scanned PDF as image data
  // URLs — the document has no text layer, so the model reads the pages.
  final void Function(
    String fileId,
    String? markdownContent,
    bool isUploading,
    String? snackBarMessage, {
    List<String>? pageImages,
  })?
  onUploadStatusUpdate;

  const ChatApiService({this.onUploadStatusUpdate});

  Future<void> performFileUpload(File file, String fileName, String fileId) =>
      _upload(
        fileName,
        fileId,
        readText: () => file.readAsString(),
        convert: (token) => FileConversionService.convertFile(
          filePath: file.path,
          accessToken: token,
        ),
      );

  Future<void> performFileUploadFromBytes(
    Uint8List bytes,
    String fileName,
    String fileId,
  ) => _upload(
    fileName,
    fileId,
    readText: () async => utf8.decode(bytes),
    convert: (token) => FileConversionService.convertFileFromBytes(
      bytes: bytes,
      fileName: fileName,
      accessToken: token,
    ),
  );

  /// Plain text stays local. Only a binary conversion needs a session.
  Future<void> _upload(
    String fileName,
    String fileId, {
    required Future<String> Function() readText,
    required Future<FileConversionResult> Function(String) convert,
  }) async {
    onUploadStatusUpdate?.call(fileId, null, true, null);
    String? markdown;
    String? error;
    List<String>? pageImages;
    try {
      final extension = fileName.contains('.')
          ? fileName.split('.').last.toLowerCase()
          : '';
      if (FileConstants.isPlainText(extension)) {
        final content = await readText();
        markdown = '**File: $fileName**\n\n```$extension\n$content\n```';
      } else {
        final session =
            await SupabaseService.refreshSession() ??
            SupabaseService.auth.currentSession;
        if (session == null || session.accessToken.isEmpty) {
          error = 'You were signed out. Sign in again, then attach the file.';
        } else {
          final result = await convert(session.accessToken);
          markdown = result.markdown;
          pageImages = result.pageImages;
          if (result.error != null) {
            error = '"$fileName" was not attached. ${result.error}';
          }
        }
      }
    } on FormatException {
      error = '"$fileName" was not attached: its text could not be read.';
    } catch (e) {
      if (kDebugMode) debugPrint('File processing failed: ${e.runtimeType}');
      error = '"$fileName" was not attached. Attach it again.';
    }
    onUploadStatusUpdate?.call(
      fileId,
      markdown,
      false,
      error,
      pageImages: pageImages,
    );
  }

  /// Transcribe audio from raw bytes (used on web where file paths are unavailable)
  ///
  /// [prompt] holds names in their right spelling. It must never cost a
  /// recording: when the service refuses the request, one more goes out
  /// without it.
  Future<TranscriptionResult> transcribeAudioBytes({
    required Uint8List bytes,
    required String filename,
    required String accessToken,
    String? language,
    String? prompt,
  }) async {
    Future<TranscriptionResult> run(String? prompt) => _transcribe(
      bytes: bytes,
      filename: filename,
      accessToken: accessToken,
      language: language,
      prompt: prompt,
    );
    if (prompt == null || prompt.isEmpty) return run(null);
    try {
      return await run(prompt);
    } on TranscriptionException catch (e) {
      // The API answers 502 for whatever the transcription service refuses.
      if (!const <int>{400, 422, 502}.contains(e.statusCode)) rethrow;
      return run(null);
    }
  }

  Future<TranscriptionResult> _transcribe({
    required Uint8List bytes,
    required String filename,
    required String accessToken,
    required String? language,
    required String? prompt,
  }) async {
    final Uri endpoint = Uri.parse(
      '${ApiConfigService.apiBaseUrl}/v1/ai/transcribe-audio',
    );
    final http.MultipartRequest request =
        http.MultipartRequest('POST', endpoint)
          ..headers['Authorization'] = 'Bearer $accessToken'
          ..files.add(
            http.MultipartFile.fromBytes(
              'audio_file',
              bytes,
              filename: filename,
            ),
          );

    if (language != null && language.isNotEmpty) {
      request.fields['language'] = language;
    }
    if (prompt != null) request.fields['prompt'] = prompt;
    final client = http.Client();
    try {
      // The deadline includes reading the body, even if headers arrive early.
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 60));
      Map<String, dynamic>? decoded;
      try {
        final parsed = jsonDecode(utf8.decode(response.bodyBytes));
        if (parsed is Map<String, dynamic>) decoded = parsed;
      } on FormatException {
        // A proxy can return HTML. Preserve the HTTP status for retry/refresh.
      }
      if (response.statusCode != 200) {
        throw TranscriptionException(
          _messageFromErrorPayload(decoded) ??
              'Transcription failed with status ${response.statusCode}.',
          statusCode: response.statusCode,
        );
      }
      final text = decoded?['text'];
      if (text is! String) {
        // An invalid response must not be interpreted as silence. That
        // would discard the saved recording instead of retrying it.
        throw const TranscriptionException(
          'Invalid transcription response.',
          retryable: true,
          userMessage: 'The reply of the speech service could not be read.',
        );
      }
      final metadata = decoded?['x_groq'];
      return TranscriptionResult(
        text: text,
        metadata: metadata is Map<String, dynamic> ? metadata : null,
      );
    } on TimeoutException {
      throw const TranscriptionException(
        'Transcription request timed out. Please try again.',
        retryable: true,
        userMessage: 'The speech service took too long to answer.',
      );
    } on SocketException {
      throw const TranscriptionException(
        'Network error',
        retryable: true,
        userMessage: 'There is no internet connection.',
      );
    } on http.ClientException {
      throw const TranscriptionException(
        'Network error',
        retryable: true,
        userMessage: 'There is no internet connection.',
      );
    } finally {
      client.close();
    }
  }

  String? _messageFromErrorPayload(Map<String, dynamic>? payload) {
    if (payload == null || payload.isEmpty) return null;
    final dynamic detail = payload['detail'];
    if (detail is String && detail.isNotEmpty) return detail;
    if (detail is List && detail.isNotEmpty) {
      final dynamic first = detail.first;
      if (first is Map<String, dynamic>) {
        final dynamic msg = first['msg'];
        if (msg is String && msg.isNotEmpty) return msg;
      } else if (first is String && first.isNotEmpty) {
        return first;
      }
    }
    final dynamic message = payload['message'];
    if (message is String && message.isNotEmpty) return message;
    return null;
  }
}

class TranscriptionResult {
  const TranscriptionResult({required this.text, this.metadata});

  final String text;
  final Map<String, dynamic>? metadata;
}

/// [message] is for the log; it can hold the server's own text. The
/// screen shows [userMessage] when set, else a sentence picked by
/// [statusCode] (CHAT-434).
class TranscriptionException
    implements UserFacingException, HttpStatusException {
  const TranscriptionException(
    this.message, {
    this.statusCode,
    this.retryable = false,
    this.userMessage = '',
  });

  final bool retryable;

  /// A plain sentence for people, or empty when the status code decides.
  @override
  final String userMessage;

  /// Live dictation and the offline outbox must agree on when to retry.
  static bool shouldRetry(Object error) {
    if (error is TranscriptionException) {
      if (error.retryable) return true;
      final code = error.statusCode;
      if (code != null) return code == 408 || code == 429 || code >= 500;
    }
    return error is TimeoutException ||
        error is SocketException ||
        NetworkStatusService.isNetworkError(error) ||
        ExponentialBackoff.shouldRetryError(error);
  }

  final String message;
  @override
  final int? statusCode;

  @override
  String toString() {
    if (statusCode != null) {
      return 'TranscriptionException($statusCode): $message';
    }
    return 'TranscriptionException: $message';
  }
}

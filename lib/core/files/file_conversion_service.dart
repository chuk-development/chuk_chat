import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/files/file_constants.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/core/network/api_rate_limiter.dart';
import 'package:chuk_chat/core/network/certificate_pinning.dart';
import 'package:chuk_chat/core/files/file_upload_validator.dart';
import 'package:chuk_chat/core/platform/io_helper.dart';
import 'package:chuk_chat/core/encryption/secure_token_handler.dart';
import 'package:chuk_chat/core/network/upload_rate_limiter.dart';

class FileConversionResult {
  const FileConversionResult.success(String text, {this.pageImages})
    : markdown = text,
      error = null,
      tooLarge = false;

  const FileConversionResult.failure(String message, {this.tooLarge = false})
    : markdown = null,
      pageImages = null,
      error = message;

  final String? markdown;
  final List<String>? pageImages;
  final String? error;
  final bool tooLarge;
}

/// Binary document conversion shared by chat attachments and workspaces.
abstract final class FileConversionService {
  static const _endpoint = '/v1/ai/convert-file';
  static const int maxTokensPerFile = 40000;
  static const int maxCharsPerFile = maxTokensPerFile * 4;

  static String sizeError(int length) =>
      'File is too large (~${(length / 4).round()} tokens). Maximum allowed '
      'is $maxTokensPerFile tokens. Try a smaller file.';

  static Future<FileConversionResult> convertFile({
    required String filePath,
    required String accessToken,
    String? userId,
  }) async {
    final validation = await FileUploadValidator.validateFile(filePath);
    if (!validation.isValid) {
      return FileConversionResult.failure(
        validation.errorMessage ?? 'File validation failed',
      );
    }
    final name = filePath.split(Platform.pathSeparator).last;
    return _convert(
      name,
      accessToken,
      () => MultipartFile.fromFile(filePath, filename: name),
      userId: userId,
    );
  }

  static Future<FileConversionResult> convertFileFromBytes({
    required Uint8List bytes,
    required String fileName,
    required String accessToken,
  }) => _convert(
    fileName,
    accessToken,
    () => MultipartFile.fromBytes(bytes, filename: fileName),
  );

  static Future<FileConversionResult> _convert(
    String name,
    String accessToken,
    FutureOr<MultipartFile> Function() part, {
    String? userId,
  }) async {
    final extension = name.split('.').last.toLowerCase();
    if (!FileConstants.allowedExtensions.contains(extension)) {
      return FileConversionResult.failure('Unsupported file type: .$extension');
    }
    final tokenError = SecureTokenHandler.validateTokenForRequest(
      accessToken,
      context: 'File conversion',
    );
    if (tokenError != null) return FileConversionResult.failure(tokenError);

    // Check and reserve the slot together, after asynchronous validation.
    if (userId != null) {
      final uploads = UploadRateLimiter();
      if (!uploads.isUploadAllowed(userId)) {
        final seconds = uploads.getTimeUntilReset(userId) ?? 300;
        return FileConversionResult.failure(
          'Too many uploads. Please wait ${(seconds / 60).ceil()} minute(s) before trying again.',
        );
      }
      final api = ApiRateLimiter();
      final limit = api.checkRateLimit(
        endpoint: _endpoint,
        userId: userId,
        config: RateLimitConfig.fileConversion,
      );
      if (!limit.allowed) {
        return FileConversionResult.failure(
          limit.errorMessage ?? 'Rate limit exceeded',
        );
      }
      uploads.recordUpload(userId);
      api.recordRequest(endpoint: _endpoint, userId: userId);
    }

    Dio? dio;
    try {
      dio = CertificatePinning.createSecureDio(
        baseUrl: ApiConfigService.apiBaseUrl,
        headers: {'Authorization': 'Bearer $accessToken'},
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 5),
        sendTimeout: const Duration(minutes: 5),
      );
      final response = await dio.post(
        _endpoint,
        data: FormData.fromMap({'file': await part()}),
      );
      return parseResponse(response.data);
    } on DioException catch (error) {
      return FileConversionResult.failure(_errorMessage(error, accessToken));
    } catch (error) {
      if (kDebugMode) {
        debugPrint('File conversion failed: ${error.runtimeType}');
      }
      return const FileConversionResult.failure('File conversion failed');
    } finally {
      dio?.close();
    }
  }

  @visibleForTesting
  static FileConversionResult parseResponse(Object? data) {
    final markdown = data is Map ? data['markdown'] : null;
    if (markdown is! String || markdown.isEmpty) {
      return const FileConversionResult.failure(
        'No markdown content returned from API',
      );
    }
    if (markdown.length > maxCharsPerFile) {
      return FileConversionResult.failure(
        sizeError(markdown.length),
        tooLarge: true,
      );
    }
    return FileConversionResult.success(
      markdown,
      pageImages: extractPageImages(data),
    );
  }

  /// A scanned PDF carries the rendered pages as image data URLs.
  @visibleForTesting
  static List<String>? extractPageImages(Object? data) {
    final raw = data is Map ? data['images'] : null;
    if (raw is! List) return null;
    final urls = raw
        .whereType<String>()
        .where((s) => s.startsWith('data:image/'))
        .toList();
    return urls.isEmpty ? null : urls;
  }

  static String _errorMessage(DioException error, String accessToken) {
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return 'Request timed out. The file may be too large.';
    }
    final response = error.response;
    if (response == null) return 'File conversion failed';
    switch (response.statusCode) {
      case 413:
        return 'File is too large (max 10MB)';
      case 401:
        return 'Authentication failed. Please sign in again.';
      case 415:
        return 'Unsupported file type';
    }
    final data = response.data;
    final detail = data is Map ? data['detail'] ?? data['error'] : null;
    if (detail is String && detail.isNotEmpty) {
      return SecureTokenHandler.createSafeErrorMessage(
        detail,
        token: accessToken,
      );
    }
    return 'Server error: ${response.statusCode}';
  }
}

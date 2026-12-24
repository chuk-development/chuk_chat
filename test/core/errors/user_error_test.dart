import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/core/platform/io_helper.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_chat_service.dart';
import 'package:chuk_chat/l10n/strings_de.dart';
import 'package:chuk_chat/l10n/strings_en.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';

class _Described implements UserFacingException {
  const _Described(this.userMessage);
  @override
  final String userMessage;
}

DioException _dioStatus(int status) => DioException(
  requestOptions: RequestOptions(path: '/x'),
  type: DioExceptionType.badResponse,
  response: Response<dynamic>(
    requestOptions: RequestOptions(path: '/x'),
    statusCode: status,
  ),
);

UserErrorKind kindOf(Object e) => classifyError(e).kind;

void main() {
  group('classifyError', () {
    test('network failures read as offline', () {
      expect(
        kindOf(const SocketException('Failed host lookup')),
        UserErrorKind.offline,
      );
      expect(kindOf(http.ClientException('boom')), UserErrorKind.offline);
      expect(
        kindOf(
          DioException(
            requestOptions: RequestOptions(path: '/x'),
            type: DioExceptionType.connectionError,
          ),
        ),
        UserErrorKind.offline,
      );
      expect(kindOf(AuthRetryableFetchException()), UserErrorKind.offline);
    });

    test('timeouts', () {
      expect(kindOf(TimeoutException('t')), UserErrorKind.timeout);
      expect(
        kindOf(
          DioException(
            requestOptions: RequestOptions(path: '/x'),
            type: DioExceptionType.receiveTimeout,
          ),
        ),
        UserErrorKind.timeout,
      );
    });

    test('status codes pick the sentence', () {
      expect(kindOf(_dioStatus(401)), UserErrorKind.signedOut);
      expect(kindOf(_dioStatus(402)), UserErrorKind.noCredit);
      expect(kindOf(_dioStatus(403)), UserErrorKind.forbidden);
      expect(kindOf(_dioStatus(404)), UserErrorKind.notFound);
      expect(kindOf(_dioStatus(413)), UserErrorKind.tooLarge);
      expect(kindOf(_dioStatus(429)), UserErrorKind.rateLimited);
      expect(kindOf(_dioStatus(503)), UserErrorKind.serverDown);
      expect(
        kindOf(const StreamingChatException('x', statusCode: 402)),
        UserErrorKind.noCredit,
      );
    });

    test('auth codes', () {
      expect(
        kindOf(const AuthException('x', code: 'invalid_credentials')),
        UserErrorKind.wrongCredentials,
      );
      expect(
        kindOf(const AuthException('x', code: 'email_not_confirmed')),
        UserErrorKind.emailNotConfirmed,
      );
      expect(
        kindOf(const AuthException('x', code: 'weak_password')),
        UserErrorKind.weakPassword,
      );
      expect(
        kindOf(const AuthException('x', code: 'user_already_exists')),
        UserErrorKind.emailTaken,
      );
    });

    test('postgrest and storage', () {
      expect(
        kindOf(const PostgrestException(message: 'x', code: '42501')),
        UserErrorKind.forbidden,
      );
      expect(
        kindOf(const PostgrestException(message: 'x', code: 'PGRST301')),
        UserErrorKind.signedOut,
      );
      expect(
        kindOf(const StorageException('x', statusCode: '413')),
        UserErrorKind.tooLarge,
      );
    });

    test('an app sentence is kept as written', () {
      final UserError e = classifyError(
        const _Described('The file is too big.'),
      );
      expect(e.kind, UserErrorKind.described);
      expect(e.detail, 'The file is too big.');
    });

    test('anything else is unknown, not raw text', () {
      expect(
        kindOf(StateError('Bad state: null check')),
        UserErrorKind.unknown,
      );
      expect(kindOf(Exception('500 Internal')), UserErrorKind.unknown);
    });
  });

  group('describeUserError', () {
    test('no sentence leaks a code, a type name or "something went wrong"', () {
      for (final UserErrorKind kind in UserErrorKind.values) {
        if (kind == UserErrorKind.described) continue;
        final String s = describeUserError(null, UserError(kind));
        expect(s, isNotEmpty, reason: '$kind');
        expect(RegExp(r'\d{3}').hasMatch(s), isFalse, reason: s);
        expect(s.toLowerCase().contains('something went wrong'), isFalse);
        expect(s.contains('Exception'), isFalse);
      }
    });

    test('every key exists in English and German', () {
      final List<String> keys = stringsEn.keys
          .where((String k) => k.startsWith('err') && k.length > 3)
          .where((String k) => k[3] == k[3].toUpperCase())
          .toList();
      expect(keys.length, greaterThanOrEqualTo(18));
      for (final String k in keys) {
        expect(stringsDe.containsKey(k), isTrue, reason: k);
      }
    });

    test('retry only where it can help', () {
      expect(const UserError(UserErrorKind.offline).canRetry, isTrue);
      expect(const UserError(UserErrorKind.wrongCredentials).canRetry, isFalse);
      expect(const UserError(UserErrorKind.noCredit).canRetry, isFalse);
    });
  });
}

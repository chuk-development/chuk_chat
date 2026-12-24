// lib/core/errors/user_error.dart
//
// Turns any caught error into what a person can read: one sentence that
// says what happened, and the next step as a button label.
//
// The rules (CHAT-434):
// 1. Never "Something went wrong". Say what actually happened.
// 2. Never show an error code, a status number or an exception text. Those
//    are for developers: they go to the debug log, not to the screen.
// 3. The button says what to do next ("Try again", "Sign in", "Add credit"),
//    not "OK".
// 4. The caller never clears what the user typed when an action fails.
//
// Classification works on types and status codes only, never on the text of
// a message (see feedback_no_text_heuristics).

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/core/platform/io_helper.dart';

/// An exception whose [userMessage] was written for people.
///
/// Implement it on an app exception whose message is already a plain
/// sentence ("This file is larger than 20 MB."). [describeError] then shows
/// that sentence as it is.
abstract interface class UserFacingException implements Exception {
  /// One plain sentence: what happened. No codes, no type names.
  String get userMessage;
}

/// An exception that carries the HTTP status of the reply that caused it.
///
/// The status is never shown; it only picks the sentence.
abstract interface class HttpStatusException implements Exception {
  int? get statusCode;
}

/// What happened, in categories a person understands.
enum UserErrorKind {
  /// No internet, or the server cannot be reached.
  offline,

  /// The server took too long to answer.
  timeout,

  /// The session ended; the user must sign in again.
  signedOut,

  /// Not enough credit or no plan for this.
  noCredit,

  /// The account may not do this.
  forbidden,

  /// The thing is gone (deleted, or never existed).
  notFound,

  /// A file or message is too large.
  tooLarge,

  /// Too many requests in a short time.
  rateLimited,

  /// The server has a problem on its side.
  serverDown,

  /// Email or password is wrong.
  wrongCredentials,

  /// The email address is not confirmed yet.
  emailNotConfirmed,

  /// An account with this email exists already.
  emailTaken,

  /// The new password is too weak.
  weakPassword,

  /// The data could not be read (broken file or reply).
  unreadable,

  /// The app has a [UserFacingException] with its own sentence.
  described,

  /// Nothing more specific is known.
  unknown,
}

/// A classified error. [detail] is only set for [UserErrorKind.described].
@immutable
class UserError {
  const UserError(this.kind, {this.detail});

  final UserErrorKind kind;
  final String? detail;

  /// Whether trying the same thing again can help.
  bool get canRetry => switch (kind) {
    UserErrorKind.offline ||
    UserErrorKind.timeout ||
    UserErrorKind.rateLimited ||
    UserErrorKind.serverDown ||
    UserErrorKind.unknown => true,
    _ => false,
  };
}

/// Sorts [error] into a [UserErrorKind]. Pure; safe in tests.
UserError classifyError(Object error) {
  if (error is UserFacingException) {
    final String text = error.userMessage.trim();
    if (text.isNotEmpty) {
      return UserError(UserErrorKind.described, detail: text);
    }
  }
  if (error is TimeoutException) return const UserError(UserErrorKind.timeout);
  if (error is SocketException) return const UserError(UserErrorKind.offline);
  if (error is http.ClientException) {
    return const UserError(UserErrorKind.offline);
  }
  if (error is HttpException) return const UserError(UserErrorKind.offline);
  if (error is FormatException) {
    return const UserError(UserErrorKind.unreadable);
  }

  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const UserError(UserErrorKind.timeout);
      case DioExceptionType.connectionError:
        return const UserError(UserErrorKind.offline);
      case DioExceptionType.badResponse:
        return UserError(_kindForStatus(error.response?.statusCode));
      case DioExceptionType.badCertificate:
      case DioExceptionType.cancel:
      case DioExceptionType.unknown:
        final Object? inner = error.error;
        if (inner != null && inner is! DioException) {
          final UserError nested = classifyError(inner);
          if (nested.kind != UserErrorKind.unknown) return nested;
        }
        return const UserError(UserErrorKind.unknown);
    }
  }

  if (error is AuthException) {
    switch (error.code) {
      case 'invalid_credentials':
        return const UserError(UserErrorKind.wrongCredentials);
      case 'email_not_confirmed':
        return const UserError(UserErrorKind.emailNotConfirmed);
      case 'user_already_exists':
      case 'email_exists':
        return const UserError(UserErrorKind.emailTaken);
      case 'weak_password':
        return const UserError(UserErrorKind.weakPassword);
      case 'over_request_rate_limit':
      case 'over_email_send_rate_limit':
      case 'over_sms_send_rate_limit':
        return const UserError(UserErrorKind.rateLimited);
      case 'session_expired':
      case 'session_not_found':
      case 'refresh_token_not_found':
      case 'refresh_token_already_used':
      case 'bad_jwt':
        return const UserError(UserErrorKind.signedOut);
    }
    if (error is AuthRetryableFetchException) {
      return const UserError(UserErrorKind.offline);
    }
    return UserError(_kindForStatus(int.tryParse(error.statusCode ?? '')));
  }

  if (error is PostgrestException) {
    final int? status = int.tryParse(error.code ?? '');
    if (status != null && status >= 100 && status < 600) {
      return UserError(_kindForStatus(status));
    }
    switch (error.code) {
      case 'PGRST301': // JWT expired
      case 'PGRST302':
        return const UserError(UserErrorKind.signedOut);
      case '42501': // RLS denied
        return const UserError(UserErrorKind.forbidden);
      case 'PGRST116': // no row
        return const UserError(UserErrorKind.notFound);
    }
    return const UserError(UserErrorKind.serverDown);
  }

  if (error is StorageException) {
    return UserError(_kindForStatus(int.tryParse(error.statusCode ?? '')));
  }

  if (error is HttpStatusException) {
    return UserError(_kindForStatus(error.statusCode));
  }

  return const UserError(UserErrorKind.unknown);
}

UserErrorKind _kindForStatus(int? status) {
  if (status == null) return UserErrorKind.unknown;
  if (status == 401) return UserErrorKind.signedOut;
  if (status == 402) return UserErrorKind.noCredit;
  if (status == 403) return UserErrorKind.forbidden;
  if (status == 404 || status == 410) return UserErrorKind.notFound;
  if (status == 408 || status == 504) return UserErrorKind.timeout;
  if (status == 413) return UserErrorKind.tooLarge;
  if (status == 429) return UserErrorKind.rateLimited;
  if (status >= 500) return UserErrorKind.serverDown;
  return UserErrorKind.unknown;
}

/// Writes the raw error to the debug log. Never in release builds, never
/// on screen.
void logUserError(Object error, [StackTrace? stack, String? where]) {
  if (kDebugMode) {
    final String prefix = where == null ? '' : '[$where] ';
    debugPrint('$prefix${error.runtimeType}: $error');
    if (stack != null) debugPrint(stack.toString());
  }
}

// lib/core/network/http_status_error.dart
//
// A reply with a status that was not expected. The status picks the sentence
// the user sees (`classifyError`); it is never shown itself (CHAT-434).

import 'package:chuk_chat/core/errors/user_error.dart';

/// A request that came back with [statusCode] instead of a success.
///
/// [where] names the request for the debug log only. The reply body is not
/// kept: it can hold server text that must not reach the screen.
class HttpStatusError implements HttpStatusException {
  const HttpStatusError(this.statusCode, {this.where});

  @override
  final int? statusCode;

  /// The request, e.g. "checkout session". Debug log only.
  final String? where;

  @override
  String toString() =>
      'HttpStatusError($statusCode${where == null ? '' : ', $where'})';
}

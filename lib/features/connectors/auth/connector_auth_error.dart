// lib/features/connectors/auth/connector_auth_error.dart
//
// What a connector sign-in (GitHub, Google, Slack) throws when it fails, in
// words a person can read (CHAT-434). The raw reason (the provider's error
// code, a status) is kept for the debug log only.

import 'package:chuk_chat/core/errors/user_error.dart';

/// A connector sign-in failed for a reason the app can name.
class ConnectorAuthException implements UserFacingException {
  const ConnectorAuthException(this.userMessage, {this.detail});

  /// Access was refused on the provider's page. [code] is the provider's
  /// `error` value, for the log only.
  const ConnectorAuthException.denied(String code)
    : userMessage = 'Access was not granted in the browser.',
      detail = code;

  /// The answer in the browser did not belong to this sign-in.
  const ConnectorAuthException.mismatch()
    : userMessage =
          'The answer from the browser did not belong to this sign-in. '
          'Start the connection again.',
      detail = 'state mismatch';

  /// Nobody finished the sign-in in the browser in time.
  const ConnectorAuthException.timedOut()
    : userMessage = 'The sign-in in the browser took too long.',
      detail = 'timeout';

  /// The browser could not be opened.
  const ConnectorAuthException.noBrowser()
    : userMessage = 'The browser did not open.',
      detail = null;

  /// The app is not set up for this provider.
  const ConnectorAuthException.notConfigured(String service)
    : userMessage = '$service cannot be connected in this version of the app.',
      detail = null;

  @override
  final String userMessage;

  /// Technical detail for the debug log. Never shown.
  final String? detail;

  @override
  String toString() =>
      'ConnectorAuthException: $userMessage${detail == null ? '' : ' ($detail)'}';
}

/// A provider or backend reply that was not a success. Only the status is
/// kept; it picks the sentence ([classifyError]).
class ConnectorHttpException implements HttpStatusException {
  const ConnectorHttpException(this.statusCode, [this.where]);

  @override
  final int? statusCode;

  /// Which call failed, for the debug log.
  final String? where;

  @override
  String toString() => 'ConnectorHttpException($statusCode) ${where ?? ''}';
}

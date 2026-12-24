// lib/shared/feedback/error_feedback.dart
//
// The one way to tell the user that something failed (CHAT-434).
//
//   } catch (e, st) {
//     showErrorNotice(context, e, stack: st, what: l10n.profileNotSaved,
//         onRetry: _save);
//   }
//
// The notice says what happened in plain words, never shows a code or an
// exception text, and offers the next step as its button. The caller keeps
// everything the user typed: never clear a field in a catch block.

import 'package:flutter/material.dart';

import 'package:chuk_chat/core/errors/user_error.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/l10n/strings_en.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

export 'package:chuk_chat/core/errors/user_error.dart';

/// The sentence for [error], in the user's language.
///
/// Use it where a text slot needs the reason, e.g. an inline error under a
/// form field or the body of an empty state.
String describeError(BuildContext context, Object error) =>
    describeUserError(AppLocalizations.of(context), classifyError(error));

/// The sentence for an already classified [error]. [l10n] may be null in
/// tests or before the app's localizations load; English is used then.
String describeUserError(AppLocalizations? l10n, UserError error) {
  String t(String key, String Function(AppLocalizations) pick) =>
      l10n != null ? pick(l10n) : (stringsEn[key] ?? key);
  return switch (error.kind) {
    UserErrorKind.described => error.detail ?? '',
    UserErrorKind.offline => t('errOffline', (l) => l.errOffline),
    UserErrorKind.timeout => t('errTimeout', (l) => l.errTimeout),
    UserErrorKind.signedOut => t('errSignedOut', (l) => l.errSignedOut),
    UserErrorKind.noCredit => t('errNoCredit', (l) => l.errNoCredit),
    UserErrorKind.forbidden => t('errForbidden', (l) => l.errForbidden),
    UserErrorKind.notFound => t('errNotFound', (l) => l.errNotFound),
    UserErrorKind.tooLarge => t('errTooLarge', (l) => l.errTooLarge),
    UserErrorKind.rateLimited => t('errRateLimited', (l) => l.errRateLimited),
    UserErrorKind.serverDown => t('errServerDown', (l) => l.errServerDown),
    UserErrorKind.wrongCredentials => t(
      'errWrongCredentials',
      (l) => l.errWrongCredentials,
    ),
    UserErrorKind.emailNotConfirmed => t(
      'errEmailNotConfirmed',
      (l) => l.errEmailNotConfirmed,
    ),
    UserErrorKind.emailTaken => t('errEmailTaken', (l) => l.errEmailTaken),
    UserErrorKind.weakPassword => t(
      'errWeakPassword',
      (l) => l.errWeakPassword,
    ),
    UserErrorKind.unreadable => t('errUnreadable', (l) => l.errUnreadable),
    UserErrorKind.unknown => t('errUnknown', (l) => l.errUnknown),
  };
}

/// Joins what failed ("The profile was not saved.") and why
/// ("There is no internet connection.") into one message.
String errorMessageFor(BuildContext context, Object error, {String? what}) {
  final String why = describeError(context, error);
  final String head = what?.trim() ?? '';
  if (head.isEmpty) return why;
  return '$head $why';
}

/// Shows the failure as the app's error pill.
///
/// [what] names what did not happen, as a full sentence ("The chat was not
/// deleted."). [onRetry] adds a "Try again" button when trying again can
/// help. [actionLabel]/[onAction] replace it with a specific next step
/// ("Add credit", "Use another file").
void showErrorNotice(
  BuildContext context,
  Object error, {
  StackTrace? stack,
  String? what,
  VoidCallback? onRetry,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  logUserError(error, stack, what);
  if (!context.mounted) return;
  final UserError classified = classifyError(error);
  final AppLocalizations? l10n = AppLocalizations.of(context);
  final String why = describeUserError(l10n, classified);
  final String head = what?.trim() ?? '';
  final String message = head.isEmpty ? why : '$head $why';

  String? label = actionLabel;
  VoidCallback? action = onAction;
  if (label == null && onRetry != null && classified.canRetry) {
    label = l10n?.errActionTryAgain ?? stringsEn['errActionTryAgain'];
    action = onRetry;
  }
  AppNotifications.error(
    context,
    message,
    duration: Duration(seconds: label == null ? 5 : 7),
    actionLabel: label,
    onAction: action,
  );
}

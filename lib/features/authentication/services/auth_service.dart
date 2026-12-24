import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/core/errors/user_error.dart';

import 'package:chuk_chat/features/agents/mail/agent_mail_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/connectors/chukdoo/chukdoo_connector.dart';
import 'package:chuk_chat/features/agents/services/agents_login_vault.dart';
import 'package:chuk_chat/features/agents/services/agents_checkpoints.dart'
    show AgentsLiveUserMids;
import 'package:chuk_chat/features/agents/thread/agents_thread_modes.dart';
import 'package:chuk_chat/features/agents/services/agents_webhook_url_store.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/chat/offline/offline_send_coordinator.dart';
import 'package:chuk_chat/features/authentication/services/password_revision_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/authentication/services/user_status_service.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';

class AuthService {
  const AuthService();

  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    try {
      await SupabaseService.auth.signInWithPassword(
        email: email,
        password: password,
      );
    } on AuthException catch (error) {
      throw AuthServiceException(cause: error);
    } catch (error) {
      throw AuthServiceException(cause: error);
    }
  }

  Future<void> signUpWithPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    try {
      final response = await SupabaseService.auth.signUp(
        email: email,
        password: password,
        data: {
          if (displayName != null && displayName.trim().isNotEmpty)
            'display_name': displayName,
        },
      );
      // Supabase returns a fake user with empty identities when the email
      // already exists (email enumeration protection). Detect and surface it.
      if (response.user != null &&
          (response.user!.identities == null ||
              response.user!.identities!.isEmpty)) {
        throw const AuthServiceException(
          message: 'An account with this email already exists. Try signing in instead.',
          code: AuthServiceException.codeEmailAlreadyRegistered,
        );
      }
    } on AuthServiceException {
      rethrow;
    } on AuthException catch (error) {
      final message = error.message;
      final normalized = message.toLowerCase();
      if (normalized.contains('already registered') ||
          normalized.contains('already been registered')) {
        throw AuthServiceException(
          message: 'An account with this email already exists. Try signing in instead.',
          code: AuthServiceException.codeEmailAlreadyRegistered,
          cause: error,
        );
      }
      throw AuthServiceException(cause: error);
    } catch (error) {
      throw AuthServiceException(cause: error);
    }
  }

  /// Verifies the 6-digit signup confirmation code emailed to [email].
  /// On success the user is signed in with an active session.
  Future<void> verifySignupOtp({
    required String email,
    required String token,
  }) async {
    await _verifyEmailOtp(email: email, token: token, type: OtpType.signup);
  }

  /// Verifies the 6-digit password recovery code emailed to [email].
  /// On success the user holds a recovery session and may set a new password.
  Future<void> verifyRecoveryOtp({
    required String email,
    required String token,
  }) async {
    await _verifyEmailOtp(email: email, token: token, type: OtpType.recovery);
  }

  Future<void> _verifyEmailOtp({
    required String email,
    required String token,
    required OtpType type,
  }) async {
    try {
      await SupabaseService.auth.verifyOTP(
        email: email,
        token: token.trim(),
        type: type,
      );
    } on AuthException catch (error) {
      throw _mapOtpException(error);
    } catch (error) {
      throw AuthServiceException(cause: error);
    }
  }

  /// Re-sends the signup confirmation code. Recovery codes are re-sent via
  /// [SupabaseService.auth.resetPasswordForEmail] instead (gotrue's `resend`
  /// only supports signup/emailChange).
  Future<void> resendSignupOtp({required String email}) async {
    try {
      await SupabaseService.auth.resend(email: email, type: OtpType.signup);
    } on AuthException catch (error) {
      throw _mapOtpException(error);
    } catch (error) {
      throw AuthServiceException(cause: error);
    }
  }

  /// Maps gotrue auth errors for OTP verification/resend into distinct
  /// [AuthServiceException] codes so the UI can show targeted messages.
  AuthServiceException _mapOtpException(AuthException error) {
    final code = error.code;
    final normalized = error.message.toLowerCase();

    if (code == 'otp_expired' ||
        normalized.contains('expired') ||
        normalized.contains('invalid')) {
      return AuthServiceException(
        code: AuthServiceException.codeOtpInvalidOrExpired,
        cause: error,
      );
    }
    if (code == 'over_email_send_rate_limit' ||
        code == 'over_request_rate_limit' ||
        normalized.contains('rate limit') ||
        normalized.contains('too many')) {
      return AuthServiceException(
        code: AuthServiceException.codeOtpRateLimited,
        cause: error,
      );
    }
    return AuthServiceException(cause: error);
  }

  Future<void> signOut() async {
    try {
      final userId = SupabaseService.auth.currentUser?.id;
      if (userId != null) {
        await PasswordRevisionService.clearCachedRevision(userId: userId);
      }
      // Chats saved only on this device (a turn whose cloud write failed)
      // get one last try while the session still exists. Bounded: an offline
      // sign-out must not hang, and the marks stay on disk for the next
      // sign-in of this account.
      await ChatStorageService.flushDirty().timeout(
        const Duration(seconds: 5),
        onTimeout: () {},
      );
      await SupabaseService.auth.signOut();
      // The parsed message texts (plaintext) kept for fast rebuilds belong
      // to the user who just left. Cleared first, so a failing teardown
      // below cannot leave them behind.
      MarkdownMessage.clearCaches();
      // So is the Chukdoo connector's local copy (device token and the
      // chukdoo data key). The encrypted cloud copy stays and comes back
      // with the next sign-in.
      await ChukdooConnector.instance.forgetLocal(userId);
      // So is the opened mail key (docs/AGENT_MAIL.md §3.1).
      AgentMailService.instance.forgetKey();
      // So are the messages still waiting in the offline outbox, with their
      // voice recordings and offline images (docs/OFFLINE_SEND.md).
      if (userId != null) {
        await OfflineSendCoordinator.wipeUser(userId);
      }
      // Tear down the multiplexed /v2/ws connection so the new user (or
      // re-auth) gets a fresh socket with their token. Best-effort —
      // never blocks signOut on a hung socket teardown.
      await MultiplexSession.shutdown();
      // The cached plan belongs to the user who just left.
      UserStatusService.clear();
      // So do the Agents wait labels kept in the preferences (keyed by user).
      await AgentsThreadModes.instance.clearForSignOut(userId);
      // The host's login list (origins and user names, never a password).
      AgentsLoginVault.instance.clear();
      // The live row ids of the messages just sent (CHAT-200).
      AgentsLiveUserMids.instance.clear();
      // The sealed webhook URL copies of this user (CHAT-199).
      if (userId != null) await AgentsWebhookUrlStore.wipeUser(userId);
      // Web: drop the local plaintext chat cache on logout. The next login
      // (e.g. after a password reset) then starts clean, so chats encrypted
      // with an old key correctly surface as locked. Native intentionally
      // keeps the cache — it's the user's own device and preserves access.
      if (kIsWeb && userId != null) {
        await LocalChatCacheService.clear(userId);
      }
      await EncryptionService.clearKey();
    } on AuthException catch (error) {
      throw AuthServiceException(cause: error);
    } catch (error) {
      throw AuthServiceException(cause: error);
    }
  }
}

/// A failed sign-in, sign-up, code check or sign-out.
///
/// [message] is a sentence written for people, or empty. When it is empty,
/// the screen describes [cause] instead ([reason]); the raw text of [cause]
/// is never shown (CHAT-434).
class AuthServiceException implements UserFacingException {
  const AuthServiceException({this.message = '', this.code, this.cause});

  final String message;
  final String? code;

  /// The original error (often a Supabase [AuthException]). For the
  /// sentence and the debug log only.
  final Object? cause;

  @override
  String get userMessage => message;

  /// What to hand to `describeError`: this exception when it has its own
  /// sentence, else the error that caused it.
  Object get reason => message.trim().isNotEmpty ? this : (cause ?? this);

  static const String codeEmailAlreadyRegistered = 'email_already_registered';
  static const String codeOtpInvalidOrExpired = 'otp_invalid_or_expired';
  static const String codeOtpRateLimited = 'otp_rate_limited';

  @override
  String toString() => message.isNotEmpty
      ? message
      : 'AuthServiceException(code: $code, cause: $cause)';
}

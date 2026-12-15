import 'dart:async';

import 'package:flutter/services.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/authentication/services/session_recovery.dart';
import 'package:chuk_chat/features/authentication/services/session_refresh_scheduler.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';

/// The assist activity has its own Dart isolate. Never let it rotate the
/// launcher's single-use refresh token while that engine owns the session.
final class AssistantAccount {
  AssistantAccount({this.overlay = false});

  static AssistantAccount current = AssistantAccount();
  final bool overlay;
  static const _channel = MethodChannel('chuk/assistant/account');
  Future<String?>? _pending;

  static void serveLauncher() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'token') throw MissingPluginException();
      // Empty means signed out. Native null means no launcher engine exists.
      return await current.token() ?? '';
    });
  }

  static void useOverlayEngine() {
    current = AssistantAccount(overlay: true);
    MultiplexSession.externalTokenProvider = current.token;
  }

  Future<String?> token() =>
      _pending ??= _read().whenComplete(() => _pending = null);

  Future<String?> _read() async {
    if (overlay && !SupabaseService.isInitialized) {
      final launcher = await _channel
          .invokeMethod<String>('token')
          .timeout(const Duration(seconds: 30));
      if (launcher != null) return launcher.isEmpty ? null : launcher;

      if (kFeatureAgents) await SessionStash.setAsideExpiredSession();
      await SupabaseService.initialize();
    }

    if (!SupabaseService.isInitialized) {
      throw StateError('Account unavailable');
    }
    await SessionRecovery.inFlight;
    final stash = SessionStash.pending;
    if (stash != null && SupabaseService.auth.currentSession == null) {
      // In the launcher AuthGate owns recovery. The gesture has no AuthGate.
      if (!overlay) throw StateError('Account recovering');
      final result = await SessionRecovery.recoverThroughHost(stash);
      if (result.keepStash) throw StateError('Recovery unavailable');
      if (identical(SessionStash.pending, stash)) {
        SessionStash.pending = null;
        await SessionStash.clearPersisted();
      }
    }
    const source = SupabaseAccountSession();
    if (kFeatureAgents) {
      // A paired host can hold a newer token. Give the scheduler the same
      // opportunity to reconnect and adopt it that a normal chat gets.
      await SessionRefreshScheduler.instance.refreshIfDue();
    }
    final session = kFeatureAgents ? source.current() : await source.refresh();
    if (session == null) return null;
    final expiry = session.expiresAt;
    if (expiry != null &&
        expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000) {
      throw StateError('Refresh unavailable');
    }
    return session.accessToken;
  }
}

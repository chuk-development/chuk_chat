/// The device's sealed copy of each webhook URL (CHAT-199;
/// docs/WIRE_CONTRACT.md, "Inbound webhooks", App work 1: "The app may keep
/// the URL in its encrypted store to show it again").
///
/// The server returns a webhook's URL once, when it is made. The URL is the
/// credential: anyone who has it can start the task. This store keeps it on
/// this device only, sealed with the user's chat key
/// ([EncryptionService.encrypt], AES-256-GCM), keyed by the webhook id, so the
/// Automations page can show and copy it again. It never goes to Supabase,
/// the host or a log.
///
/// A copy goes when its webhook is deleted, and all copies of a user go at
/// sign-out ([wipeUser]).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';

class AgentsWebhookUrlStore {
  AgentsWebhookUrlStore({
    String? Function()? user,
    Future<String> Function(String plain)? seal,
    Future<String> Function(String sealed)? open,
  }) : _userOverride = user,
       _seal = seal ?? EncryptionService.encrypt,
       _open = open ?? EncryptionService.decrypt;

  static final AgentsWebhookUrlStore instance = AgentsWebhookUrlStore();

  /// Small: at most 50 webhooks per user on the server.
  static const String _prefix = 'agents_webhook_urls_';

  final String? Function()? _userOverride;
  final Future<String> Function(String plain) _seal;
  final Future<String> Function(String sealed) _open;

  String? _user() {
    final String? Function()? override = _userOverride;
    if (override != null) return override();
    try {
      return SupabaseService.isInitialized
          ? SupabaseService.auth.currentUser?.id
          : null;
    } catch (_) {
      return null;
    }
  }

  static String _key(String userId) => '$_prefix$userId';

  Future<Map<String, String>> _load(
    SharedPreferences prefs,
    String user,
  ) async {
    final String? raw = prefs.getString(_key(user));
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final Object? data = jsonDecode(raw);
      if (data is! Map) return <String, String>{};
      return <String, String>{
        for (final MapEntry<Object?, Object?> e in data.entries)
          if (e case MapEntry(key: final String k, value: final String v)) k: v,
      };
    } catch (_) {
      return <String, String>{};
    }
  }

  /// Keeps [url] for [webhookId], sealed. False when it cannot be sealed
  /// (no user, no key): then nothing is written, never the plain URL.
  Future<bool> save(String webhookId, String url) async {
    final String? user = _user();
    final String id = webhookId.toLowerCase();
    if (user == null || id.isEmpty || url.isEmpty) return false;
    try {
      final String sealed = await _seal(url);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final Map<String, String> all = await _load(prefs, user);
      all[id] = sealed;
      await prefs.setString(_key(user), jsonEncode(all));
      return true;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[webhook-urls] save failed (${error.runtimeType})');
      }
      return false;
    }
  }

  /// The URL of [webhookId], or null when this device has no copy (made on
  /// another device, before CHAT-199, or the key changed).
  Future<String?> read(String webhookId) async {
    final String? user = _user();
    if (user == null) return null;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? sealed = (await _load(
        prefs,
        user,
      ))[webhookId.toLowerCase()];
      if (sealed == null) return null;
      return await _open(sealed);
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[webhook-urls] read failed (${error.runtimeType})');
      }
      return null;
    }
  }

  /// The webhook ids this device has a copy for.
  Future<Set<String>> ids() async {
    final String? user = _user();
    if (user == null) return <String>{};
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      return (await _load(prefs, user)).keys.toSet();
    } catch (_) {
      return <String>{};
    }
  }

  /// The webhook was deleted: its copy goes.
  Future<void> remove(String webhookId) async {
    final String? user = _user();
    if (user == null) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final Map<String, String> all = await _load(prefs, user);
      if (all.remove(webhookId.toLowerCase()) == null) return;
      if (all.isEmpty) {
        await prefs.remove(_key(user));
      } else {
        await prefs.setString(_key(user), jsonEncode(all));
      }
    } catch (_) {}
  }

  /// Sign-out: every copy of [userId] goes.
  static Future<void> wipeUser(String userId) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(userId));
    } catch (_) {}
  }
}

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/offline/offline_outbox_cipher.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';

/// One user-scoped KV namespace. Drafts and parked lists have independent
/// storage hooks and keep their original wire formats, including legacy rows
/// written before a key was available.
class ComposerCache {
  ComposerCache(this.prefix);

  final String prefix;
  Future<String?> Function(String) read = LocalChatCacheService.kvGet;
  Future<void> Function(String, String) write = LocalChatCacheService.kvSet;
  Future<void> Function(String) delete = LocalChatCacheService.kvDelete;
  Future<List<String>> Function(String) keys = LocalChatCacheService.kvKeys;

  String _key(String chat) =>
      '$prefix${OutboxCipher.currentUserId() ?? 'anon'}.$chat';

  /// Drafts seal raw text, while follow-ups seal a JSON array. Both keep
  /// the original value in the plain envelope if the key isn't loaded.
  Future<void> save(String chat, Object? value) async {
    try {
      final key = _key(chat);
      if (value == null) {
        await delete(key);
        return;
      }
      final sealed = await OutboxCipher.seal(
        value is String ? value : jsonEncode(value),
      );
      await write(
        key,
        jsonEncode(sealed == null ? {'plain': value} : {'sealed': sealed}),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ComposerCache] save failed: ${e.runtimeType}');
      }
    }
  }

  Future<Object?> load(String chat, {bool jsonList = false}) async {
    try {
      final raw = await read(_key(chat));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final sealed = decoded['sealed'];
      if (sealed is! String) return decoded['plain'];
      final text = await OutboxCipher.open(sealed);
      return jsonList ? jsonDecode(text) : text;
    } catch (e) {
      // Keep unreadable rows for a later attempt with the correct key.
      if (kDebugMode) {
        debugPrint('[ComposerCache] load failed: ${e.runtimeType}');
      }
      return null;
    }
  }

  Future<void> wipeUser(String userId) async {
    try {
      for (final key in await keys('$prefix$userId.')) {
        await delete(key);
      }
    } catch (_) {}
  }
}

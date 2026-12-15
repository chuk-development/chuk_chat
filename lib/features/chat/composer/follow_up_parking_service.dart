// lib/features/chat/composer/follow_up_parking_service.dart
//
// Follow-up messages the user typed while a reply was still streaming. The
// chat screen keeps them in memory and sends them when the turn ends. If the
// app is killed in between (or the user switches to another thread), they
// used to be lost. They are parked here, per chat, sealed with the chat key
// ([OutboxCipher]), in the SQLite `kv_cache` table, and restored the next
// time the chat is open (docs/OFFLINE_SEND.md).

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/composer/composer_cache.dart';
import 'package:chuk_chat/features/chat/offline/offline_outbox_cipher.dart';

abstract final class FollowUpParkingService {
  static const String prefix = 'outbox.followups.';

  static ComposerCache _cache = ComposerCache(prefix);

  @visibleForTesting
  static ComposerCache get debugCache => _cache;

  @visibleForTesting
  static void resetSeams() => _cache = ComposerCache(prefix);

  /// Replaces the parked list of [chatId]. An empty list deletes it.
  static Future<void> save(String chatId, List<String> texts) =>
      _cache.save(chatId, texts.isEmpty ? null : texts);

  /// Parked messages, oldest first. An unreadable value stays on disk.
  static Future<List<String>> load(String chatId) async {
    final list = await _cache.load(chatId, jsonList: true);
    return list is List ? list.whereType<String>().toList() : const <String>[];
  }

  /// The chats of the signed-in user that have parked follow-ups.
  static Future<List<String>> parkedChats() async {
    final user = OutboxCipher.currentUserId();
    if (user == null) return const <String>[];
    final head = '$prefix$user.';
    try {
      return <String>[
        for (final k in await _cache.keys(head))
          if (k.length > head.length) k.substring(head.length),
      ];
    } catch (_) {
      return const <String>[];
    }
  }

  /// Sign-out: deletes every parked list of [userId].
  static Future<void> wipeUser(String userId) => _cache.wipeUser(userId);
}

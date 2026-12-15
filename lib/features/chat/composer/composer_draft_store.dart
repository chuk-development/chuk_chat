// lib/features/chat/composer/composer_draft_store.dart
//
// The composer draft of each chat, kept on disk (deepseek-harness idea 114,
// docs/OFFLINE_SEND.md "Drafts"). A draft survives a chat switch and an app
// kill: it is sealed with the chat key ([OutboxCipher]) in the SQLite
// `kv_cache` table, the same way as the parked follow-ups, and comes back
// when the chat is open again with an empty composer.
//
// [ComposerDraftAutosave] connects one composer to the store: it writes
// while the user types (debounced), writes the final text when the user
// leaves a chat, and deletes the draft when a send went out.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/features/chat/offline/offline_outbox_cipher.dart';

abstract final class ComposerDraftStore {
  static const String prefix = 'composer.draft.';

  /// The key part of a chat that has no id yet (a new chat).
  static const String newChatKey = 'new';

  /// A draft longer than this is cut: a draft is a message being written,
  /// not a file store.
  static const int maxChars = 100000;

  // Test seams for the key-value store.
  @visibleForTesting
  static Future<String?> Function(String key) read =
      LocalChatCacheService.kvGet;
  @visibleForTesting
  static Future<void> Function(String key, String value) write =
      LocalChatCacheService.kvSet;
  @visibleForTesting
  static Future<void> Function(String key) delete =
      LocalChatCacheService.kvDelete;
  @visibleForTesting
  static Future<List<String>> Function(String prefix) keys =
      LocalChatCacheService.kvKeys;

  @visibleForTesting
  static void resetSeams() {
    read = LocalChatCacheService.kvGet;
    write = LocalChatCacheService.kvSet;
    delete = LocalChatCacheService.kvDelete;
    keys = LocalChatCacheService.kvKeys;
  }

  static String chatKey(String? chatId) =>
      chatId == null || chatId.isEmpty ? newChatKey : chatId;

  static String _key(String? chatId) {
    final String user = OutboxCipher.currentUserId() ?? 'anon';
    return '$prefix$user.${chatKey(chatId)}';
  }

  /// Keeps [text] as the draft of [chatId]. Blank text deletes it.
  static Future<void> save(String? chatId, String text) async {
    try {
      final String key = _key(chatId);
      if (text.trim().isEmpty) {
        await delete(key);
        return;
      }
      final String kept = text.length > maxChars
          ? text.substring(0, maxChars)
          : text;
      final String? sealed = await OutboxCipher.seal(kept);
      await write(
        key,
        jsonEncode(
          sealed == null
              ? <String, Object>{'plain': kept}
              : <String, Object>{'sealed': sealed},
        ),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[ComposerDraft] save failed: $e');
    }
  }

  /// The draft of [chatId], or null when there is none or it cannot be
  /// opened (it is kept for a later try).
  static Future<String?> load(String? chatId) async {
    try {
      final String? raw = await read(_key(chatId));
      if (raw == null || raw.isEmpty) return null;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final Object? sealed = decoded['sealed'];
      if (sealed is String) return await OutboxCipher.open(sealed);
      final Object? plain = decoded['plain'];
      return plain is String ? plain : null;
    } catch (e) {
      if (kDebugMode) debugPrint('[ComposerDraft] load failed: $e');
      return null;
    }
  }

  /// Deletes the draft of [chatId].
  static Future<void> clear(String? chatId) async {
    try {
      await delete(_key(chatId));
    } catch (_) {}
  }

  /// Sign-out: deletes every draft of [userId].
  static Future<void> wipeUser(String userId) async {
    try {
      for (final String k in await keys('$prefix$userId.')) {
        await delete(k);
      }
    } catch (_) {}
  }
}

/// One composer's connection to [ComposerDraftStore].
///
/// The screen calls [enter] when a chat is on screen, [typed] on every text
/// change, [leave] before it clears the composer for another chat, and
/// [sent] when a send took the text. A text change of a chat that was left
/// and not entered again (the clear of a chat switch) writes nothing, so a
/// switch never deletes the draft it just kept.
class ComposerDraftAutosave {
  ComposerDraftAutosave({
    this.delay = const Duration(milliseconds: 600),
    Future<void> Function(String? chatId, String text)? save,
    Future<void> Function(String? chatId)? clear,
  }) : _save = save ?? ComposerDraftStore.save,
       _clear = clear ?? ComposerDraftStore.clear;

  final Duration delay;
  final Future<void> Function(String? chatId, String text) _save;
  final Future<void> Function(String? chatId) _clear;

  Timer? _timer;
  String? _pendingChat;
  String? _pendingText;
  bool _hasPending = false;

  /// The chat whose text changes are written; null key = a new chat.
  String? _current;
  bool _entered = false;

  @visibleForTesting
  bool get hasPending => _hasPending;

  /// The chat [chatId] is on screen now.
  void enter(String? chatId) {
    _current = chatId;
    _entered = true;
  }

  /// The composer text of the chat on screen changed to [text].
  void typed(String? chatId, String text) {
    if (!_entered) return;
    // A new chat that just got its id (its first send) is the same chat.
    if (_current == null && chatId != null && chatId.isNotEmpty) {
      _current = chatId;
    }
    if (ComposerDraftStore.chatKey(chatId) !=
        ComposerDraftStore.chatKey(_current)) {
      return;
    }
    _pendingChat = chatId;
    _pendingText = text;
    _hasPending = true;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(flush()));
  }

  /// Writes a pending change now.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (!_hasPending) return;
    _hasPending = false;
    await _save(_pendingChat, _pendingText ?? '');
  }

  /// The user leaves [chatId] with [text] in the composer. Writes it at
  /// once (blank deletes) and ignores the composer until [enter].
  Future<void> leave(String? chatId, String text) async {
    _timer?.cancel();
    _timer = null;
    _hasPending = false;
    _entered = false;
    await _save(chatId, text);
  }

  /// A send of [chatId] took the composer text: no draft is left. The new
  /// chat's key goes too, because a first send gives the chat its id.
  Future<void> sent(String? chatId) async {
    _timer?.cancel();
    _timer = null;
    _hasPending = false;
    await _clear(chatId);
    if (chatId != null && chatId.isNotEmpty) await _clear(null);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

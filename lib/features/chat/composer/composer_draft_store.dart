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

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/composer/composer_cache.dart';

abstract final class ComposerDraftStore {
  static const String prefix = 'composer.draft.';

  /// The key part of a chat that has no id yet (a new chat).
  static const String newChatKey = 'new';

  /// A draft longer than this is cut: a draft is a message being written,
  /// not a file store.
  static const int maxChars = 100000;

  static ComposerCache _cache = ComposerCache(prefix);

  @visibleForTesting
  static ComposerCache get debugCache => _cache;

  @visibleForTesting
  static void resetSeams() => _cache = ComposerCache(prefix);

  static String chatKey(String? chatId) =>
      chatId == null || chatId.isEmpty ? newChatKey : chatId;

  /// Keeps [text] as the draft of [chatId]. Blank text deletes it.
  static Future<void> save(String? chatId, String text) {
    if (text.trim().isEmpty) return clear(chatId);
    return _cache.save(
      chatKey(chatId),
      text.length > maxChars ? text.substring(0, maxChars) : text,
    );
  }

  static Future<String?> load(String? chatId) async {
    final value = await _cache.load(chatKey(chatId));
    return value is String ? value : null;
  }

  static Future<void> clear(String? chatId) =>
      _cache.save(chatKey(chatId), null);

  static Future<void> wipeUser(String userId) => _cache.wipeUser(userId);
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

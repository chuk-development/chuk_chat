import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';

/// One per mounted screen. Only the most recent selection may replace its
/// transcript, including when a user goes A -> B -> A before A finishes.
class ChatSelectionLoader {
  ChatSelectionLoader({
    this.lookup = ChatStorageService.getChatById,
    this.fetch = ChatStorageService.loadFullChat,
  });

  final StoredChat? Function(String) lookup;
  final Future<StoredChat?> Function(String) fetch;
  int _revision = 0;

  void cancel() => _revision++;

  /// Cached transcripts and blank chats land synchronously. A lazy load can
  /// also yield while the desktop prepares a long list, so it gets a guard
  /// to recheck after each yield.
  Future<void> select(
    String? id, {
    required void Function(StoredChat) onCached,
    required VoidCallback onEmpty,
    required VoidCallback onLoading,
    required FutureOr<void> Function(StoredChat, bool Function()) onFetched,
  }) async {
    final revision = ++_revision;
    bool current() => revision == _revision;
    final cached = id == null ? null : lookup(id);
    if (cached == null || id == null || cached.id != id) {
      onEmpty();
      return;
    }
    if (cached.isFullyLoaded) {
      onCached(cached);
      return;
    }
    onLoading();
    StoredChat? chat;
    try {
      chat = await fetch(id);
    } on Exception catch (error) {
      if (kDebugMode) {
        debugPrint('Chat load failed: ${error.runtimeType}');
      }
    }
    if (!current()) return;
    if (chat == null || chat.id != id || !chat.isFullyLoaded) {
      onEmpty();
      return;
    }
    await onFetched(chat, current);
  }
}

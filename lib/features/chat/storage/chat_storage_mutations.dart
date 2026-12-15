// lib/features/chat/storage/chat_storage_mutations.dart

import 'dart:async';
import 'dart:convert';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/storage/chat_preload_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_sync.dart'
    show deserializePayloadAsync, encodeChatPayloadPair;
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:flutter/foundation.dart';

/// Handles chat mutations: star, rename, re-encrypt, export
class ChatStorageMutations {
  ChatStorageMutations._();

  /// Set chat starred status
  static Future<void> setChatStarred(String chatId, bool isStarred) async {
    final user = SupabaseService.auth.currentUser;
    if (user == null) {
      throw StateError('User must be signed in to update chat favorites.');
    }

    final updatedRows = await SupabaseService.client
        .from('encrypted_chats')
        .update({'is_starred': isStarred})
        .eq('id', chatId)
        .eq('user_id', user.id)
        .select('is_starred');

    if (updatedRows.isEmpty) {
      throw StateError('Chat was not found or access is denied.');
    }

    final remoteStar = updatedRows.first['is_starred'] as bool;
    final existingChat = ChatStorageState.getChatById(chatId);
    if (existingChat != null) {
      ChatStorageState.chatsById[chatId] = existingChat.copyWith(
        isStarred: remoteStar,
      );
      ChatStorageState.notifyChanges(chatId);
    }

    unawaited(LocalChatCacheService.updateStarred(user.id, chatId, remoteStar));
  }

  /// Rename a chat (requires full chat to be loaded)
  static Future<void> renameChat(String chatId, String newName) async {
    final user = SupabaseService.auth.currentUser;
    if (user == null) {
      throw StateError('User must be signed in to rename chats.');
    }

    final chat = ChatStorageState.getChatById(chatId);
    if (chat == null) {
      throw StateError('Chat not found.');
    }

    if (!chat.isFullyLoaded) {
      throw StateError(
        'Chat must be fully loaded to rename. Call loadFullChat first.',
      );
    }

    final updatedChat = chat.copyWith(customName: newName, title: newName);
    // The cloud copy is neutralized; the cache keeps the outbox state.
    final payloads = await encodeChatPayloadPair(updatedChat.messages, newName);
    final payload = payloads.local;

    // Encrypt BOTH payload AND title (title is used for fast sidebar loading)
    final encryptedPayload = await EncryptionService.encryptChatPayload(
      payloads.cloud,
    );
    final encryptedTitle = await EncryptionService.encrypt(newName);

    final updatedRows = await SupabaseService.client
        .from('encrypted_chats')
        .update({
          'encrypted_payload': encryptedPayload,
          'encrypted_title': encryptedTitle,
        })
        .eq('id', chatId)
        .eq('user_id', user.id)
        .select('id, created_at, is_starred, updated_at, encrypted_title');

    if (updatedRows.isEmpty) {
      throw StateError('Chat was not found or access is denied.');
    }

    // Get the new updated_at from Supabase response
    final updatedRow = updatedRows.first;
    final newUpdatedAt = updatedRow['updated_at'] != null
        ? DateTime.parse(updatedRow['updated_at'] as String)
        : DateTime.now();

    // Update in-memory state with new title AND new timestamp
    ChatStorageState.chatsById[chatId] = updatedChat.copyWith(
      updatedAt: newUpdatedAt,
    );
    ChatStorageState.notifyChanges(chatId);

    // Update local cache with plaintext row (not encrypted Supabase row)
    await LocalChatCacheService.upsert(
      user.id,
      LocalChatCacheService.buildPlaintextRow(
        id: chatId,
        payload: payload,
        createdAt: updatedRow['created_at'] as String,
        isStarred: (updatedRow['is_starred'] as bool?) ?? false,
        updatedAt: updatedRow['updated_at'] as String?,
        title: newName,
      ),
    );

    // Also update the title cache for sidebar persistence
    await saveTitlesToCache(
      user.id,
      ChatStorageState.chatsById.values.toList(),
    );
    if (kDebugMode) {
      debugPrint(
        '✅ [ChatStorage] Renamed chat $chatId to "$newName" (updatedAt: $newUpdatedAt)',
      );
    }
  }

  /// Re-encrypt all chats with stored chat data
  static Future<void> reencryptChats(List<StoredChat> chats) async {
    final user = SupabaseService.auth.currentUser;
    if (user == null) return;

    for (final chat in chats) {
      // The cloud copy is neutralized; the cache keeps the outbox state.
      final payloads = await encodeChatPayloadPair(
        chat.messages,
        chat.customName,
      );
      final payload = payloads.local;
      final encryptedPayload = await EncryptionService.encryptChatPayload(
        payloads.cloud,
      );

      final updatedRows = await SupabaseService.client
          .from('encrypted_chats')
          .update({'encrypted_payload': encryptedPayload})
          .eq('id', chat.id)
          .eq('user_id', user.id)
          .select('id, created_at, is_starred, updated_at');

      if (updatedRows.isNotEmpty) {
        final updatedRow = updatedRows.first;
        ChatStorageState.chatsById[chat.id] = StoredChat.fromRow(
          updatedRow,
          chat.messages,
          customName: chat.customName,
        );

        // Update local cache with plaintext row
        unawaited(
          LocalChatCacheService.upsert(
            user.id,
            LocalChatCacheService.buildPlaintextRow(
              id: chat.id,
              payload: payload,
              createdAt: updatedRow['created_at'] as String,
              isStarred: (updatedRow['is_starred'] as bool?) ?? false,
              updatedAt: updatedRow['updated_at'] as String?,
              title: chat.title,
            ),
          ),
        );
      }
    }
    ChatStorageState.notifyChanges();
  }

  static Future<String> exportChats() async {
    await ChatStorageState.loadingCompleter?.future;
    await ChatPreloadService.awaitPreload();
    final user = SupabaseService.auth.currentUser;
    if (user == null) {
      throw StateError('User must be signed in to export chats.');
    }
    final archive = await encodeArchive(ChatStorageState.savedChats, (
      id,
    ) async {
      final row = await LocalChatCacheService.loadById(user.id, id);
      final payload = row?['payload'];
      return payload is String ? payload : null;
    });
    if (kDebugMode && archive.missing > 0) {
      debugPrint('Chat export skipped ${archive.missing} uncached chats.');
    }
    return archive.json;
  }

  /// Keep only the encoded text while reading the next chat from the cache.
  @visibleForTesting
  static Future<({String json, int missing})> encodeArchive(
    Iterable<StoredChat> chats,
    Future<String?> Function(String id) readPayload,
  ) async {
    final output = StringBuffer('[');
    var missing = 0;
    for (final chat in chats) {
      String? customName = chat.customName;
      final List<ChatMessage> messages;
      if (chat.isFullyLoaded) {
        messages = chat.messages;
      } else {
        final payload = await readPayload(chat.id);
        if (payload == null || payload.isEmpty) {
          missing++;
          continue;
        }
        final decoded = await deserializePayloadAsync(payload);
        messages = decoded.messages;
        customName ??= decoded.customName;
      }
      if (output.length > 1) output.write(',');
      output.write(
        jsonEncode({
          'id': chat.id,
          'createdAt': chat.createdAt.toIso8601String(),
          'messages': messages.map((m) => m.toJson()).toList(),
          'customName': ?customName,
        }),
      );
    }
    output.write(']');
    return (json: output.toString(), missing: missing);
  }
}

/// Save decrypted titles to local cache for instant loading.
/// Shared by mutations and sidebar modules.
///
/// The title list (~175 KB for a mature account) used to live in
/// SharedPreferences; that bloated the prefs file the legacy plugin re-parses
/// on every getInstance() (startup path) and rewrites whole on every write.
/// It now lives in the SQLite kv_cache under [chatTitlesCacheKey].
/// From this many titles on, [saveTitlesToCache] encodes in an isolate.
const int _kTitlesEncodeInBackgroundAt = 200;

String _encodeTitles(List<Map<String, Object>> data) => jsonEncode(data);

Future<void> saveTitlesToCache(String userId, List<StoredChat> chats) async {
  final cacheKey = chatTitlesCacheKey(userId);

  final data = chats
      .map(
        (chat) => {
          'id': chat.id,
          'title': chat.title ?? chat.previewText,
          'created_at': chat.createdAt.toIso8601String(),
          'is_starred': chat.isStarred,
          if (chat.updatedAt != null)
            'updated_at': chat.updatedAt!.toIso8601String(),
        },
      )
      .toList();

  // A few hundred titles make a string of 100 KB and more; encode a list
  // that long off the UI isolate so a sync tick does not drop frames.
  final String encoded = data.length >= _kTitlesEncodeInBackgroundAt
      ? await compute(_encodeTitles, data)
      : jsonEncode(data);
  await LocalChatCacheService.kvSet(cacheKey, encoded);
  if (kDebugMode) {
    final withTimestamp = chats.where((c) => c.updatedAt != null).length;
    debugPrint(
      '💾 [ChatStorage] Saved ${chats.length} titles to cache ($withTimestamp with updatedAt)',
    );
  }
}

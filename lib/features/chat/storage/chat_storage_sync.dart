// lib/features/chat/storage/chat_storage_sync.dart

import 'dart:async';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/storage/chat_dirty_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_payload_codec.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_mutations.dart'
    show saveTitlesToCache;
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/core/database/payload_compression.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// Internal class for deserialize results from isolate
class DeserializeResult {
  DeserializeResult(this.messages, {this.customName});
  final List<Map<String, dynamic>> messages;
  final String? customName;
}

/// Top-level function for background JSON deserialization
/// Must be top-level (not a class method) to work with compute()
/// Reads every payload version (v1, v2, v3) into v2-shaped message maps.
DeserializeResult deserializePayloadIsolate(String json) {
  final decoded = decodeChatPayload(json);
  return DeserializeResult(decoded.messages, customName: decoded.customName);
}

/// Internal class for chat payload
class ChatPayload {
  ChatPayload(this.messages, {this.customName});
  final List<ChatMessage> messages;
  final String? customName;
}

/// Deserialize chat payload in background isolate to avoid UI blocking.
/// The messages are built there too ([decodeStoredChatAsync]).
Future<ChatPayload> deserializePayloadAsync(String json) =>
    decodeStoredChatAsync(json);

/// A chat payload as the cache stores it ([stored]: the frame or gzip bytes
/// of the SQLite cache, or the JSON text of the web cache and the cloud),
/// read into messages on a background isolate (CHAT-229).
///
/// Inflating, parsing and building every [ChatMessage] all happen there, and
/// the result comes back by `Isolate.exit` without a copy: opening a long
/// chat costs the UI isolate no work in proportion to its length. (Before,
/// the frame was inflated and every message built here, ~30 ms for 1000
/// messages, plus a copy of the JSON text into the isolate.)
Future<ChatPayload> decodeStoredChatAsync(Object stored) =>
    compute(decodeStoredChat, stored);

/// [decodeStoredChatAsync] on the calling isolate. Top-level for [compute].
ChatPayload decodeStoredChat(Object stored) {
  final DecodedChatPayload decoded = switch (stored) {
    String json => decodeChatPayload(json),
    List<int> bytes => decodeChatPayloadUtf8(decodeStoredPayloadUtf8(bytes)),
    _ => throw StateError(
      'Unsupported payload storage type: ${stored.runtimeType}',
    ),
  };
  return ChatPayload([
    for (final m in decoded.messages) ChatMessage.fromJson(m),
  ], customName: decoded.customName);
}

/// Top-level function for batch deserialization in a single isolate.
/// Performs ALL work in the isolate — JSON parsing AND ChatMessage construction
/// — so the main thread receives ready-to-use objects with zero processing.
List<ChatPayload?> _deserializeBatchIsolate(List<String> jsonPayloads) {
  final results = <ChatPayload?>[];
  for (final json in jsonPayloads) {
    try {
      final result = deserializePayloadIsolate(json);
      final messages = result.messages
          .map((m) => ChatMessage.fromJson(m))
          .toList();
      results.add(ChatPayload(messages, customName: result.customName));
    } catch (_) {
      results.add(null);
    }
  }
  return results;
}

/// Batch deserialize multiple payloads in a single isolate (much faster
/// than one compute() call per chat). All JSON parsing and ChatMessage
/// construction happens in the isolate — main thread gets ready objects.
Future<List<ChatPayload?>> deserializePayloadBatchAsync(
  List<String> jsonPayloads,
) async {
  if (jsonPayloads.isEmpty) return [];
  return await compute(_deserializeBatchIsolate, jsonPayloads);
}

/// The title a chat gets when nobody named it: its first user message,
/// truncated to 100 characters.
String chatTitleFromMessages(List<ChatMessage> messages) {
  if (messages.isEmpty) return '';
  for (final msg in messages) {
    if (msg.role == 'user' && msg.text.isNotEmpty) {
      return msg.text.length > 100
          ? '${msg.text.substring(0, 100)}...'
          : msg.text;
    }
  }
  final first = messages.first.text;
  return first.length > 100 ? '${first.substring(0, 100)}...' : first;
}

/// Payload JSON shorter than this is encoded on the calling isolate.
const int _backgroundEncodeMinChars = 32 * 1024;

String _encodeChatPayloadIsolate(_EncodeArgs args) =>
    encodeChatPayload(args.messages, customName: args.customName);

class _EncodeArgs {
  const _EncodeArgs(this.messages, this.customName);
  final List<Map<String, dynamic>> messages;
  final String? customName;
}

/// The v3 payload JSON of [messages], encoded off the UI isolate when the
/// chat is long. The one encoding for the cloud, the cache and the digests
/// that compare them.
///
/// [forCloud]: the copy for `encrypted_chats`. A user message still in the
/// offline outbox (`pending`/`failed`) loses its status and queue id there,
/// so other devices see a plain message instead of one they cannot send
/// (docs/OFFLINE_SEND.md). The local cache keeps the real state.
Future<String> encodeChatPayloadAsync(
  List<ChatMessage> messages,
  String? customName, {
  bool forCloud = false,
}) async {
  final maps = messages.map((m) => m.toJson()).toList();
  if (forCloud) neutralizeOutboxState(maps);
  var chars = 0;
  for (final m in messages) {
    chars +=
        m.text.length +
        (m.reasoning?.length ?? 0) +
        (m.toolCalls?.length ?? 0) +
        (m.contentBlocks?.length ?? 0);
    if (chars >= _backgroundEncodeMinChars) break;
  }
  if (chars < _backgroundEncodeMinChars) {
    return encodeChatPayload(maps, customName: customName);
  }
  return compute(_encodeChatPayloadIsolate, _EncodeArgs(maps, customName));
}

/// The two copies of a chat's payload: [local] for the cache, with the
/// outbox state, and [cloud] for `encrypted_chats`, with it neutralized
/// ([encodeChatPayloadAsync] `forCloud`). They are one string when no user
/// message waits in the outbox. A cloud write must never put the [cloud]
/// copy into the cache: the waiting bubbles would lose their queue id.
Future<({String local, String cloud})> encodeChatPayloadPair(
  List<ChatMessage> messages,
  String? customName,
) async {
  final String local = await encodeChatPayloadAsync(messages, customName);
  if (!hasOutboxState(messages)) return (local: local, cloud: local);
  final String cloud = await encodeChatPayloadAsync(
    messages,
    customName,
    forCloud: true,
  );
  return (local: local, cloud: cloud);
}

/// Whether a user message in [messages] waits in the offline outbox
/// (`pending` or `failed`), so its cloud copy differs from the local one.
bool hasOutboxState(List<ChatMessage> messages) => messages.any(
  (m) =>
      m.role == 'user' &&
      (m.status == ChatMessageStatus.pending ||
          m.status == ChatMessageStatus.failed),
);

/// Strips the outbox state from user messages in [maps] (in place): a
/// `pending` or `failed` user message becomes a plain message. Old clients
/// read that as a sent message, which is what they did before the outbox.
void neutralizeOutboxState(List<Map<String, dynamic>> maps) {
  for (final m in maps) {
    final role = m['role'] ?? m['sender'];
    if (role != 'user') continue;
    final status = m['status'];
    if (status == 'pending' || status == 'failed') {
      m
        ..remove('status')
        ..remove('queueId')
        ..remove('lastError');
    }
  }
}

/// [json] (a payload of any version) as a v3 payload JSON. A v3 input is
/// returned at once; an older one is converted off the UI isolate.
Future<String> toChatPayloadV3Async(String json) async {
  if (peekChatPayloadVersion(json) == kChatPayloadVersion) return json;
  if (json.length < _backgroundEncodeMinChars) return toChatPayloadV3(json);
  return compute(toChatPayloadV3, json);
}

/// Handles chat synchronization from cloud to local state.
/// Called by ChatSyncService when new or updated chats are detected.
class ChatStorageSync {
  ChatStorageSync._();

  /// Merge a synced chat from cloud into local state.
  /// IMPORTANT: Uses background decryption to avoid blocking UI.
  static Future<void> mergeSyncedChat(Map<String, dynamic> row) async {
    final chatId = row['id'] as String;

    // Skip if this chat was recently deleted locally
    if (ChatStorageState.wasRecentlyDeleted(chatId)) {
      if (kDebugMode) {
        debugPrint(
          '⏭️ [ChatStorage] Skipping sync for recently deleted chat: $chatId',
        );
      }
      return;
    }

    // Skip if the local copy is ahead of the cloud: the cloud row is older.
    if (ChatDirtyStore.isDirty(chatId)) return;

    // Skip if we're currently saving this chat (to avoid conflicts)
    if (ChatStorageState.savingChats.contains(chatId)) {
      if (kDebugMode) {
        debugPrint(
          '⏭️ [ChatStorage] Skipping sync for chat being saved: $chatId',
        );
      }
      return;
    }

    // Skip if there's a pending save operation
    if (ChatStorageState.pendingSaves.containsKey(chatId)) {
      if (kDebugMode) {
        debugPrint(
          '⏭️ [ChatStorage] Skipping sync for chat with pending save: $chatId',
        );
      }
      return;
    }

    final encryptedPayload = row['encrypted_payload'] as String?;
    if (encryptedPayload == null || encryptedPayload.isEmpty) return;

    try {
      // Use background decryption to avoid blocking UI thread
      final decrypted = await EncryptionService.decryptInBackground(
        encryptedPayload,
      );
      // Use async deserialization to avoid blocking UI thread
      final chatPayload = await deserializePayloadAsync(decrypted);
      final chat = StoredChat.fromRow(
        row,
        chatPayload.messages,
        customName: chatPayload.customName,
      );

      final existingChat = ChatStorageState.chatsById[chatId];
      final user = SupabaseService.auth.currentUser;

      if (existingChat != null) {
        // Only update if the synced version is actually newer
        final existingUpdatedAt =
            existingChat.updatedAt ?? existingChat.createdAt;
        final syncedUpdatedAt = chat.updatedAt ?? chat.createdAt;

        if (syncedUpdatedAt.isAfter(existingUpdatedAt)) {
          if (kDebugMode) {
            debugPrint('🔄 [ChatStorage] Updating chat from sync: $chatId');
          }
          ChatStorageState.chatsById[chatId] = chat;
          ChatStorageState.notifyChanges(chatId);
          // Cache plaintext row (not encrypted Supabase row)
          if (user != null) {
            unawaited(
              _upsertPlaintextCache(user.id, chatId, row, chatPayload, chat),
            );
          }
        }
      } else {
        // New chat from another device
        if (kDebugMode) {
          debugPrint('➕ [ChatStorage] Adding new chat from sync: $chatId');
        }
        ChatStorageState.chatsById[chatId] = chat;
        ChatStorageState.notifyChanges(chatId);
        // Cache plaintext row (not encrypted Supabase row)
        if (user != null) {
          unawaited(
            _upsertPlaintextCache(user.id, chatId, row, chatPayload, chat),
          );
        }
      }
    } on SecretBoxAuthenticationError {
      if (kDebugMode) {
        debugPrint('🔐 [ChatStorage] Failed to decrypt synced chat: $chatId');
      }
    } on FormatException catch (e) {
      if (kDebugMode) {
        debugPrint(
          '📄 [ChatStorage] Invalid format for synced chat: $chatId - $e',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('❌ [ChatStorage] Error merging synced chat: $chatId - $e');
      }
    }
  }

  /// Upsert a plaintext cache row from decrypted Supabase data.
  static Future<void> _upsertPlaintextCache(
    String userId,
    String chatId,
    Map<String, dynamic> row,
    ChatPayload chatPayload,
    StoredChat chat,
  ) async {
    final title = chat.title ?? chatTitleFromMessages(chatPayload.messages);
    final payload = await encodeChatPayloadAsync(
      chatPayload.messages,
      chatPayload.customName,
    );
    await LocalChatCacheService.upsert(
      userId,
      LocalChatCacheService.buildPlaintextRow(
        id: chatId,
        payload: payload,
        createdAt: row['created_at'] as String,
        isStarred: (row['is_starred'] as bool?) ?? false,
        updatedAt: row['updated_at'] as String?,
        title: title.isNotEmpty ? title : null,
      ),
    );
  }

  /// Batch merge multiple synced chats efficiently.
  /// Uses batch decryption in a single isolate to avoid UI blocking.
  static Future<void> mergeSyncedChatsBatch(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return;

    // Filter out chats that are recently deleted, currently saving, or have pending saves
    final validRows = rows.where((row) {
      final chatId = row['id'] as String;
      if (ChatStorageState.wasRecentlyDeleted(chatId)) {
        if (kDebugMode) {
          debugPrint(
            '⏭️ [ChatStorage] Skipping sync for recently deleted chat: $chatId',
          );
        }
        return false;
      }
      if (ChatDirtyStore.isDirty(chatId)) return false;
      if (ChatStorageState.savingChats.contains(chatId)) {
        if (kDebugMode) {
          debugPrint(
            '⏭️ [ChatStorage] Skipping sync for chat being saved: $chatId',
          );
        }
        return false;
      }
      if (ChatStorageState.pendingSaves.containsKey(chatId)) {
        if (kDebugMode) {
          debugPrint(
            '⏭️ [ChatStorage] Skipping sync for chat with pending save: $chatId',
          );
        }
        return false;
      }
      final payload = row['encrypted_payload'] as String?;
      return payload != null && payload.isNotEmpty;
    }).toList();

    if (validRows.isEmpty) return;

    if (kDebugMode) {
      debugPrint('🔄 [ChatStorage] Batch merging ${validRows.length} chats...');
    }

    // Extract payloads for batch decryption
    final payloads = validRows
        .map((r) => r['encrypted_payload'] as String)
        .toList();

    try {
      // Batch decrypt all payloads in a single isolate (much faster!)
      final decryptedList = await EncryptionService.decryptBatchInBackground(
        payloads,
      );

      // Batch deserialize all non-null payloads in a single isolate instead of
      // spawning one isolate per chat.
      final decryptedPayloads = <String>[];
      final decryptedIndices = <int>[];
      for (int i = 0; i < validRows.length; i++) {
        final decrypted = decryptedList[i];
        if (decrypted != null) {
          decryptedPayloads.add(decrypted);
          decryptedIndices.add(i);
        }
      }
      final parsedBatch = await deserializePayloadBatchAsync(decryptedPayloads);
      final parsedByRowIndex = <int, ChatPayload>{
        for (int k = 0; k < decryptedIndices.length; k++)
          decryptedIndices[k]: ?parsedBatch[k],
      };

      final user = SupabaseService.auth.currentUser;
      final cacheRowsToUpsert = <Map<String, dynamic>>[];
      int addedCount = 0;
      int updatedCount = 0;

      for (int i = 0; i < validRows.length; i++) {
        final row = validRows[i];
        final decrypted = decryptedList[i];
        final chatId = row['id'] as String;

        // Chat failed to decrypt — create a locked placeholder
        if (decrypted == null) {
          try {
            final encPayload = payloads[i];
            final kv = EncryptionService.extractKeyVersion(encPayload);
            if (!ChatStorageState.chatsById.containsKey(chatId)) {
              ChatStorageState.chatsById[chatId] = StoredChat.forSidebar(
                id: chatId,
                createdAt: DateTime.parse(row['created_at'] as String),
                updatedAt: row['updated_at'] != null
                    ? DateTime.parse(row['updated_at'] as String)
                    : null,
                isStarred: (row['is_starred'] as bool?) ?? false,
                keyVersion: kv,
                isLocked: true,
              );
              addedCount++;
            }
          } catch (e) {
            if (kDebugMode) {
              debugPrint(
                '🔐 [ChatStorage] Failed to create locked placeholder for $chatId: $e',
              );
            }
          }
          continue;
        }

        final chatPayload = parsedByRowIndex[i];
        if (chatPayload == null) continue;

        try {
          final chat = StoredChat.fromRow(
            row,
            chatPayload.messages,
            customName: chatPayload.customName,
          );

          final existingChat = ChatStorageState.chatsById[chatId];
          final bool shouldCache;

          if (existingChat != null) {
            final existingUpdatedAt =
                existingChat.updatedAt ?? existingChat.createdAt;
            final syncedUpdatedAt = chat.updatedAt ?? chat.createdAt;

            if (syncedUpdatedAt.isAfter(existingUpdatedAt)) {
              ChatStorageState.chatsById[chatId] = chat;
              updatedCount++;
              shouldCache = true;
            } else {
              shouldCache = false;
            }
          } else {
            ChatStorageState.chatsById[chatId] = chat;
            addedCount++;
            shouldCache = true;
          }

          if (shouldCache && user != null) {
            final title =
                chat.title ?? chatTitleFromMessages(chatPayload.messages);
            cacheRowsToUpsert.add(
              LocalChatCacheService.buildPlaintextRow(
                id: chatId,
                payload: await toChatPayloadV3Async(decrypted),
                createdAt: row['created_at'] as String,
                isStarred: (row['is_starred'] as bool?) ?? false,
                updatedAt: row['updated_at'] as String?,
                title: title.isNotEmpty ? title : null,
              ),
            );
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint(
              '❌ [ChatStorage] Error processing synced chat $chatId: $e',
            );
          }
        }
      }

      if (user != null && cacheRowsToUpsert.isNotEmpty) {
        unawaited(
          LocalChatCacheService.upsertBatch(user.id, cacheRowsToUpsert),
        );
      }

      // Single notification after all chats processed
      if (addedCount > 0 || updatedCount > 0) {
        ChatStorageState.notifyChanges();
        if (kDebugMode) {
          debugPrint(
            '✅ [ChatStorage] Batch sync complete: $addedCount added, $updatedCount updated',
          );
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('❌ [ChatStorage] Batch merge failed: $e');
      }
      // Fall back to individual processing
      for (final row in validRows) {
        await mergeSyncedChat(row);
      }
    }
  }

  /// Remove a chat from local state only (without database operation).
  /// Called by ChatSyncService when a chat was deleted on another device.
  ///
  /// A dirty chat is kept: the cloud may not hold it yet, or not its newest
  /// messages, and the next flush writes it.
  static void removeChatLocally(String chatId) {
    removeChatsLocally(<String>[chatId]);
  }

  /// Batch variant of [removeChatLocally]: removes every non-dirty chat in
  /// [chatIds], sends one cache delete batch, and writes the title cache once.
  static void removeChatsLocally(Iterable<String> chatIds) {
    final removed = <String>[];
    for (final chatId in chatIds) {
      if (!ChatStorageState.chatsById.containsKey(chatId)) continue;
      if (ChatDirtyStore.isDirty(chatId)) continue;

      if (kDebugMode) {
        debugPrint('🗑️ [ChatStorage] Removing locally deleted chat: $chatId');
      }

      unawaited(ChatStorageState.completedChats.forget(chatId));
      ChatStorageState.markDeleted(chatId);
      ChatStorageState.chatsById.remove(chatId);
      ChatStorageState.savingChats.remove(chatId);
      ChatStorageState.pendingSaves.remove(chatId);

      if (ChatStorageState.selectedChatId == chatId) {
        ChatStorageState.selectedChatId = null;
      }
      removed.add(chatId);
    }

    if (removed.isEmpty) return;

    if (removed.length == 1) {
      ChatStorageState.notifyChanges(removed.first);
    } else {
      ChatStorageState.notifyChanges();
    }

    final user = SupabaseService.auth.currentUser;
    if (user != null) {
      unawaited(LocalChatCacheService.deleteBatch(user.id, removed));
      unawaited(
        saveTitlesToCache(user.id, ChatStorageState.chatsById.values.toList()),
      );
    }
  }
}

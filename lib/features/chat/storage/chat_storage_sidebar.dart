// lib/features/chat/storage/chat_storage_sidebar.dart

import 'dart:async';
import 'dart:convert';

import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/storage/chat_dirty_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_mutations.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _kSidebarApplyChunkSize = 250;
const int _kSidebarIsolateParseThresholdChars = 12000;

/// Parse cached sidebar title JSON into a typed list.
/// Top-level for [compute] isolate usage.
List<Map<String, Object?>> _parseSidebarTitleCache(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! List) return const <Map<String, Object?>>[];

  final parsed = <Map<String, Object?>>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    final id = item['id'];
    if (id is! String || id.isEmpty) continue;

    parsed.add(<String, Object?>{
      'id': id,
      'created_at': item['created_at'] is String ? item['created_at'] : null,
      'is_starred': item['is_starred'] == true,
      'title': item['title'] is String ? item['title'] : null,
      'updated_at': item['updated_at'] is String ? item['updated_at'] : null,
    });
  }
  return parsed;
}

/// Handles sidebar-specific chat loading and title caching.
/// Optimized for fast sidebar display with lazy loading of full chat content.
class ChatStorageSidebar {
  ChatStorageSidebar._();

  /// Load chats for sidebar - title-only for instant display.
  /// This is the main entry point for loading chats on startup.
  /// Strategy: Load from cache FIRST (instant), then let ChatSyncService handle network sync.
  static Future<void> loadSavedChatsForSidebar() async {
    final user = SupabaseService.auth.currentUser;
    if (user == null) {
      ChatStorageState.completedChats.reset();
      ChatStorageState.chatsById.clear();
      ChatStorageState.notifyChangesImmediate();
      return;
    }

    // Prevent concurrent loads - return existing future if already loading
    if (ChatStorageState.isLoading) {
      if (kDebugMode) {
        debugPrint(
          '⏳ [ChatStorage] Sidebar load already in progress, waiting...',
        );
      }
      return ChatStorageState.loadingCompleter!.future;
    }

    // Already loaded from cache - nothing to do
    if (ChatStorageState.cacheLoaded) {
      if (kDebugMode) {
        debugPrint('✅ [ChatStorage] Cache already loaded, skipping');
      }
      return;
    }

    ChatStorageState.loadingCompleter = Completer<void>();

    try {
      // Load from local cache FIRST (instant UI)
      // ChatSyncService will handle network sync after this completes
      await Future.wait([
        ChatStorageState.completedChats.load(user.id),
        _loadTitlesFromCache(user.id),
      ]);

      // Notify UI immediately WITHOUT debounce - critical for instant sidebar
      ChatStorageState.notifyChangesImmediate();
      ChatStorageState.cacheLoaded = true;

      if (kDebugMode) {
        debugPrint(
          '✅ [ChatStorage] Sidebar ready (${ChatStorageState.chatsById.length} chats, UI notified)',
        );
      }

      // Mark initial load complete - ChatSyncService can now start syncing
      ChatStorageState.initialSyncComplete = true;

      // No eager hydration needed — individual chats load instantly from
      // plaintext cache when tapped (cache-first loadFullChat). Full preload
      // only runs on-demand for search/export via awaitPreload().
    } catch (e) {
      if (kDebugMode) {
        debugPrint('❌ [ChatStorage] Sidebar load failed: $e');
      }
      rethrow;
    } finally {
      ChatStorageState.loadingCompleter?.complete();
      ChatStorageState.loadingCompleter = null;
    }
  }

  /// Sync titles from network (public API for ChatSyncService).
  /// Returns the fetched `id -> updated_at` map so the first sync cycle can
  /// reuse it instead of querying `encrypted_chats` a second time.
  static Future<Map<String, DateTime>?> syncTitlesFromNetwork() async {
    final user = SupabaseService.auth.currentUser;
    if (user == null) return null;
    return _syncTitlesFromNetwork(user.id);
  }

  /// Load titles from the local kv_cache (instant, no network, no decryption).
  static Future<void> _loadTitlesFromCache(String userId) async {
    final stopwatch = Stopwatch()..start();

    final cacheKey = chatTitlesCacheKey(userId);
    // Titles live in the SQLite kv_cache now. Fall back to the old prefs key
    // once and migrate it over, so an account written by an older build keeps
    // its instant sidebar and the prefs file shrinks on this launch.
    var raw = await LocalChatCacheService.kvGet(cacheKey);
    if (raw == null) {
      final prefs =
          sharedPrefsInstance ?? await SharedPreferences.getInstance();
      final old = prefs.getString(cacheKey);
      if (old != null) {
        await LocalChatCacheService.kvSet(cacheKey, old);
        await prefs.remove(cacheKey);
        raw = old;
      }
    }
    final prefsTime = stopwatch.elapsedMilliseconds;

    if (raw == null || raw.isEmpty) {
      if (kDebugMode) {
        debugPrint(
          '📦 [ChatStorage] No title cache found (prefs: ${prefsTime}ms), trying encrypted cache...',
        );
      }
      // Fallback: build sidebar entries from LocalChatCacheService
      // This handles the case where the app has full encrypted payloads
      // but the lightweight title cache was never written (e.g., first
      // online session was killed before sync finished, or user goes
      // offline before the first title sync completes).
      await _loadSidebarFromCache(userId);
      return;
    }

    try {
      final decoded = raw.length < _kSidebarIsolateParseThresholdChars
          ? _parseSidebarTitleCache(raw)
          : await compute(_parseSidebarTitleCache, raw);
      final parseTime = stopwatch.elapsedMilliseconds;
      var applied = 0;

      for (final item in decoded) {
        final id = item['id'] as String?;
        if (id == null) continue;

        // Skip if we already have a fully loaded version
        final existing = ChatStorageState.chatsById[id];
        if (existing != null && existing.isFullyLoaded) continue;

        ChatStorageState.chatsById[id] = StoredChat.forSidebar(
          id: id,
          createdAt:
              DateTime.tryParse(item['created_at'] as String? ?? '') ??
              DateTime.now(),
          isStarred: item['is_starred'] as bool? ?? false,
          title: item['title'] as String?,
          updatedAt: item['updated_at'] != null
              ? DateTime.tryParse(item['updated_at'] as String)
              : null,
        );

        applied += 1;
        if (applied % _kSidebarApplyChunkSize == 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      stopwatch.stop();
      if (kDebugMode) {
        debugPrint(
          '📦 [ChatStorage] Cache: prefs=${prefsTime}ms, parse=${parseTime - prefsTime}ms, objects=${stopwatch.elapsedMilliseconds - parseTime}ms, loaded=${ChatStorageState.chatsById.length} chats',
        );
      }
      // Debug: show sample of cached updatedAt values
      if (kDebugMode) {
        final sample = ChatStorageState.chatsById.values
            .take(3)
            .map((c) => '${c.id.substring(0, 8)}: updatedAt=${c.updatedAt}')
            .join(', ');
        debugPrint('📦 [ChatStorage] Sample cache timestamps: $sample');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('⚠️ [ChatStorage] Failed to parse title cache: $e');
      }
    }
  }

  /// The chats in memory that the `encrypted_chats` title list no longer
  /// names, which the title sync then removes.
  ///
  /// An Agents thread never has a row in `encrypted_chats` (it lives in
  /// `cowork_chats` and on the host), so it is never "gone" here. Treating it
  /// as gone dropped the open thread from memory every 30 s: switching back to
  /// it showed an empty conversation, and the store's removal watcher threw
  /// its replay cursor away with it. `ChatStorageService.removeChatLocally`
  /// already keeps Agents threads for the full sync; this is the same rule for
  /// the title sync. A dirty chat is not gone either: the cloud may not
  /// hold it yet, and the next flush writes it.
  @visibleForTesting
  static Set<String> idsGoneFromServer(
    Iterable<String> localIds,
    Set<String> serverIds,
  ) => <String>{
    for (final id in localIds)
      if (!serverIds.contains(id) &&
          !ChatOrigin.isAgentsThread(id) &&
          !ChatDirtyStore.isDirty(id))
        id,
  };

  /// Sync titles from network and update cache (runs in background)
  /// Only notifies UI if there are actual changes to prevent unnecessary rebuilds.
  /// Optimized: Only decrypts titles that are new or changed (based on updated_at).
  static Future<Map<String, DateTime>?> _syncTitlesFromNetwork(
    String userId,
  ) async {
    final stopwatch = Stopwatch()..start();
    bool hasChanges = false;

    try {
      if (kDebugMode) {
        debugPrint('🔄 [ChatStorage] Syncing titles from network...');
      }

      final rows = await SupabaseService.client
          // MERGE NOTE: scripts/import_chat_ui.sh rewrote this table name to
          // 'cowork_chats' for the standalone Agents build. Reverted: a
          // chuk_chat chat lives in 'encrypted_chats'.
          .from('encrypted_chats')
          .select('id, encrypted_title, created_at, is_starred, updated_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false);

      if (kDebugMode) {
        debugPrint(
          '📦 [ChatStorage] Fetched ${rows.length} chat metadata (${stopwatch.elapsedMilliseconds}ms)',
        );
      }

      final cloudTimestamps = <String, DateTime>{};
      for (final row in rows) {
        final id = row['id'] as String?;
        final updatedAtRaw = row['updated_at'] as String?;
        if (id != null && updatedAtRaw != null) {
          final parsed = DateTime.tryParse(updatedAtRaw);
          if (parsed != null) cloudTimestamps[id] = parsed;
        }
      }

      if (rows.isEmpty) {
        final gone = idsGoneFromServer(
          ChatStorageState.chatsById.keys,
          const <String>{},
        );
        if (gone.isNotEmpty) {
          for (final id in gone) {
            ChatStorageState.chatsById.remove(id);
            unawaited(ChatStorageState.completedChats.forget(id));
          }
          hasChanges = true;
        }
        if (hasChanges) ChatStorageState.notifyChanges();
        await saveTitlesToCache(
          userId,
          ChatStorageState.chatsById.values.toList(),
        );
        return cloudTimestamps;
      }

      // Track existing IDs for deletion detection
      final oldIds = ChatStorageState.chatsById.keys.toSet();
      final newIds = <String>{};

      // Split rows into: needs decryption vs can use cached title
      final rowsNeedingDecryption = <Map<String, dynamic>>[];
      final rowsWithCachedTitle = <Map<String, dynamic>>[];

      for (final row in rows) {
        final id = row['id'] as String?;
        if (id == null) continue;

        // Skip recently deleted chats to prevent resurrection
        if (ChatStorageState.wasRecentlyDeleted(id)) continue;

        newIds.add(id);

        final existing = ChatStorageState.chatsById[id];
        final rowUpdatedAt = row['updated_at'] != null
            ? DateTime.tryParse(row['updated_at'] as String)
            : null;

        // Check if we need to decrypt this title
        bool needsDecryption = false;
        String? reason;
        if (existing == null) {
          // New chat - needs decryption
          needsDecryption = true;
          reason = 'new';
        } else if (existing.title == null) {
          // No cached title - needs decryption
          needsDecryption = true;
          reason = 'no_title';
        } else if (rowUpdatedAt != null) {
          // Server has updated_at - check if newer than cache
          if (existing.updatedAt == null) {
            // Cache has no timestamp but server does - use cache (title exists)
            needsDecryption = false;
          } else if (rowUpdatedAt.isAfter(existing.updatedAt!)) {
            // Server is newer - needs decryption
            needsDecryption = true;
            reason =
                'updated (server: $rowUpdatedAt, cache: ${existing.updatedAt})';
          }
        }
        // If server has no updated_at and we have a cached title, use cache

        if (needsDecryption) {
          if (kDebugMode) {
            debugPrint('🔓 [ChatStorage] Decrypt needed for $id: $reason');
          }
          rowsNeedingDecryption.add(row);
        } else {
          rowsWithCachedTitle.add(row);
        }
      }

      if (kDebugMode) {
        debugPrint(
          '📦 [ChatStorage] ${rowsNeedingDecryption.length} need decryption, ${rowsWithCachedTitle.length} using cache',
        );
      }

      // Only decrypt titles that need it
      final decryptedChats = await _decryptTitlesBatch(rowsNeedingDecryption);

      // Process decrypted chats
      for (final chat in decryptedChats) {
        if (chat == null) continue;
        // The local copy is ahead of this cloud row, title included.
        if (ChatDirtyStore.isDirty(chat.id)) continue;
        final existing = ChatStorageState.chatsById[chat.id];

        if (existing == null) {
          ChatStorageState.chatsById[chat.id] = chat;
          hasChanges = true;
        } else if (existing.isStarred != chat.isStarred ||
            existing.title != chat.title) {
          if (existing.isFullyLoaded) {
            // Keep local payload's updatedAt so _performSync sees server is
            // newer and fetches the full payload. Title-only sync must not
            // mask a stale payload.
            ChatStorageState.chatsById[chat.id] = existing.copyWith(
              isStarred: chat.isStarred,
              title: chat.title,
            );
          } else {
            ChatStorageState.chatsById[chat.id] = chat;
          }
          hasChanges = true;
        } else {
          // Title and isStarred unchanged. For fully loaded chats, DO NOT
          // bump updatedAt — the payload in memory is still the old one.
          // _performSync must see local < cloud to re-fetch the payload.
          if (!existing.isFullyLoaded) {
            ChatStorageState.chatsById[chat.id] = chat;
          }
        }
      }

      // Process cached chats (just update is_starred if changed)
      for (final row in rowsWithCachedTitle) {
        final id = row['id'] as String;
        final isStarred = row['is_starred'] as bool? ?? false;
        final existing = ChatStorageState.chatsById[id];

        if (existing != null && existing.isStarred != isStarred) {
          ChatStorageState.chatsById[id] = existing.copyWith(
            isStarred: isStarred,
          );
          hasChanges = true;
        }
      }

      // Remove deleted chats
      final deletedIds = idsGoneFromServer(oldIds, newIds);
      if (deletedIds.isNotEmpty) {
        for (final id in deletedIds) {
          unawaited(ChatStorageState.completedChats.forget(id));
          ChatStorageState.chatsById.remove(id);
        }
        hasChanges = true;
      }

      // Only notify if something changed
      if (hasChanges) {
        if (kDebugMode) {
          debugPrint('🔔 [ChatStorage] Changes detected, notifying UI');
        }
        ChatStorageState.notifyChanges();
      } else {
        if (kDebugMode) {
          debugPrint('✓ [ChatStorage] No changes detected, skipping UI notify');
        }
      }

      // Always update cache (timestamps might have changed)
      await saveTitlesToCache(
        userId,
        ChatStorageState.chatsById.values.toList(),
      );

      stopwatch.stop();
      if (kDebugMode) {
        debugPrint(
          '✅ [ChatStorage] Network sync complete (${stopwatch.elapsedMilliseconds}ms)',
        );
      }
      return cloudTimestamps;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('⚠️ [ChatStorage] Network sync failed: $e');
      }
      return null;
    }
  }

  /// Decrypt title-only batch for sidebar (much faster than full payloads)
  static Future<List<StoredChat?>> _decryptTitlesBatch(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return [];

    // Extract encrypted titles
    final encryptedTitles = <String>[];
    final validIndices = <int>[];

    for (int i = 0; i < rows.length; i++) {
      final encryptedTitle = rows[i]['encrypted_title'] as String?;
      if (encryptedTitle != null && encryptedTitle.isNotEmpty) {
        encryptedTitles.add(encryptedTitle);
        validIndices.add(i);
      }
    }

    // Initialize results with title-only chats (no decryption needed for those without encrypted_title)
    final results = List<StoredChat?>.filled(rows.length, null);

    // Create title-only chats for ALL rows first (even those without encrypted_title)
    for (int i = 0; i < rows.length; i++) {
      results[i] = StoredChat.fromRowTitleOnly(rows[i]);
    }

    // If we have encrypted titles, batch decrypt them
    // BUT only if encryption key is already loaded - don't block waiting for it!
    if (encryptedTitles.isNotEmpty) {
      if (!EncryptionService.hasKey) {
        if (kDebugMode) {
          debugPrint(
            '⏭️ [ChatStorage] Skipping title decryption - key not loaded yet',
          );
        }
        // Keep using cached/fallback titles - decryption will happen on next sync
        return results;
      }

      try {
        final decryptedTitles =
            await EncryptionService.decryptBatchInBackground(encryptedTitles);

        for (int j = 0; j < validIndices.length; j++) {
          final i = validIndices[j];
          final decryptedTitle = decryptedTitles[j];
          if (decryptedTitle != null) {
            results[i] = StoredChat.fromRowTitleOnly(
              rows[i],
              title: decryptedTitle,
            );
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('⚠️ [ChatStorage] Title batch decryption failed: $e');
        }
        // Continue with title-less chats
      }
    }

    return results;
  }

  /// Fallback: build sidebar entries from the plaintext cache.
  /// This is used when the lightweight title cache is empty but
  /// LocalChatCacheService has plaintext payloads (e.g., from a
  /// previous session's preload/sync).
  ///
  /// Reads metadata only. The sidebar shows titles and timestamps, and
  /// pulling the payload column here made startup move the entire cache
  /// across the platform channel at once.
  static Future<void> _loadSidebarFromCache(String userId) async {
    try {
      final rows = await LocalChatCacheService.loadMeta(userId);
      if (rows.isEmpty) {
        if (kDebugMode) {
          debugPrint('📦 [ChatStorage] Cache also empty');
        }
        return;
      }

      if (kDebugMode) {
        debugPrint(
          '📦 [ChatStorage] Building sidebar from ${rows.length} cache entries',
        );
      }

      // Build sidebar entries using the plaintext `title` field directly
      // (no decryption needed — cache is plaintext).
      for (int i = 0; i < rows.length; i++) {
        final row = rows[i];
        final id = row['id'] as String?;
        if (id == null) continue;

        // Skip if we already have this chat
        final existing = ChatStorageState.chatsById[id];
        if (existing != null && existing.isFullyLoaded) continue;

        ChatStorageState.chatsById[id] = StoredChat.forSidebar(
          id: id,
          createdAt:
              DateTime.tryParse(row['created_at'] as String? ?? '') ??
              DateTime.now(),
          isStarred: (row['is_starred'] as bool?) ?? false,
          title: row['title'] as String?,
          updatedAt: row['updated_at'] != null
              ? DateTime.tryParse(row['updated_at'] as String)
              : null,
        );
      }

      if (kDebugMode) {
        debugPrint(
          '✅ [ChatStorage] Built ${ChatStorageState.chatsById.length} sidebar entries from cache',
        );
      }

      // Also write the title cache so subsequent startups are instant
      await saveTitlesToCache(
        userId,
        ChatStorageState.chatsById.values.toList(),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('❌ [ChatStorage] Cache fallback failed: $e');
      }
    }
  }
}

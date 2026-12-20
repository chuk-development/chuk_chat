// lib/features/chat/storage/chat_storage_state.dart

import 'dart:async';
import 'dart:collection';

import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/storage/chat_dirty_store.dart';
import 'package:chuk_chat/features/chat/storage/completed_chats.dart';
import 'package:chuk_chat/features/chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/features/chat/storage/chat_save_digest.dart';
import 'package:chuk_chat/features/chat/storage/chat_titles_prefs_cleanup.dart';
import 'package:chuk_chat/features/media/services/image_delete_queue.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_store.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Pre-cached SharedPreferences instance for fast access
SharedPreferences? sharedPrefsInstance;

/// Pre-initialize SharedPreferences at app startup for instant cache access
Future<void> initChatStorageCache() async {
  sharedPrefsInstance ??= await SharedPreferences.getInstance();
  _scheduleLegacyPrefsCleanup();
}

bool _legacyPrefsCleanupScheduled = false;

/// Delay before the one-time prefs cleanup runs, so it stays off the startup
/// path (the first frame, the auth restore, the sidebar load).
const Duration _kLegacyPrefsCleanupDelay = Duration(seconds: 3);

/// Move the two big blobs that used to live in SharedPreferences into the
/// SQLite kv_cache, once, in every build: the per-account sidebar title lists
/// and the MCP connection list. On Linux the prefs file is rewritten whole and
/// synchronously on every setX, so each byte left there is paid on every
/// settings write. Both steps are a cheap in-memory check once nothing is
/// left to move, and neither throws.
void _scheduleLegacyPrefsCleanup() {
  if (_legacyPrefsCleanupScheduled) return;
  _legacyPrefsCleanupScheduled = true;
  unawaited(
    Future<void>.delayed(_kLegacyPrefsCleanupDelay, () async {
      await ChatTitlesPrefsCleanup.run(prefs: sharedPrefsInstance);
      await McpStore.migrateLegacyPrefs();
    }),
  );
}

/// kv_cache key holding the sidebar title list for [userId].
///
/// The titles moved out of SharedPreferences (where the ~175 KB blob bloated
/// the prefs file the legacy plugin re-parses on every getInstance) into the
/// SQLite kv_cache. The key string is unchanged so a one-time migration can
/// look the old prefs value up under the same name.
String chatTitlesCacheKey(String userId) => 'chat_titles_v1_$userId';

/// Central state management for chat storage.
/// Provides the single source of truth for all chats and notification handling.
///
/// Note: Internal state is exposed via getters for use by other chat_storage_* modules.
/// These should not be accessed directly from outside the chat storage module group.
class ChatStorageState {
  static final completedChats = CompletedChats();

  // SINGLE SOURCE OF TRUTH - all chats stored here
  // Exposed for internal module access
  //
  // The map counts its writes, so [savedChats] can keep its sorted list until
  // the chats change (CHAT-247). Every write goes through `[]=`, `remove` or
  // `clear`, also the ones from tests and the Agents store, so no write path
  // has to remember to drop the cache.
  static final ChatMapWithVersion chatsById = ChatMapWithVersion();

  /// Stream controller that emits the changed chat ID, or null for bulk changes.
  /// This allows listeners to only rebuild affected items instead of everything.
  static final StreamController<String?> changesController =
      StreamController<String?>.broadcast();

  // Debounce for notifyChanges to prevent rapid-fire UI rebuilds
  static Timer? _notifyDebounceTimer;
  static final Set<String?> _pendingNotifications = <String?>{};
  static const Duration _notifyDebounceDelay = Duration(milliseconds: 100);

  /// Track if initial sync has completed (for ChatSyncService coordination)
  static bool initialSyncComplete = false;

  /// ID-BASED SELECTION: The currently selected chat ID.
  /// null = new chat (no chat selected yet)
  /// This is the primary source of truth for which chat is active.
  /// ValueNotifier for reactive selectedChatId updates
  static final ValueNotifier<String?> selectedChatIdNotifier =
      ValueNotifier<String?>(null);

  static String? get selectedChatId => selectedChatIdNotifier.value;
  static set selectedChatId(String? value) {
    if (selectedChatIdNotifier.value != value) {
      if (kDebugMode) {
        debugPrint(
          '📍 [SELECTED-CHAT-ID] ${selectedChatIdNotifier.value} → $value',
        );
      }
      selectedChatIdNotifier.value = value;
    }
  }

  /// Whether ANY chat currently has a send / stream in flight.
  ///
  /// Derived from [ChatRuntimeRegistry.isAnyStreaming] so that parallel
  /// streams across multiple chats are reflected correctly. The legacy
  /// setter is kept as a no-op for backward compatibility with the ~20
  /// existing write sites — those calls are now redundant since the
  /// flag is computed from per-chat runtime state. Write sites are
  /// being deleted incrementally; do not add new ones.
  static bool get isMessageOperationInProgress =>
      ChatRuntimeRegistry.instance.isAnyStreaming ||
      _legacyIsMessageOperationInProgress;

  static set isMessageOperationInProgress(bool value) {
    // The legacy field is preserved so existing callers that rely on
    // "set true before await, set false after" semantics during a brief
    // window before the runtime flips its own flags continue to work.
    // Once the send / streaming handlers are fully migrated to the
    // runtime the legacy field can be deleted entirely.
    _legacyIsMessageOperationInProgress = value;
  }

  static bool _legacyIsMessageOperationInProgress = false;

  /// The chat ID currently being worked on during a message operation.
  /// Used to verify we don't accidentally switch away from an active chat.
  static String? activeMessageChatId;

  /// LOADING LOCK: Prevents rapid chat switching while a chat is loading.
  /// Set to true when _loadChatById starts, cleared when loading completes.
  /// Sidebar should check this before allowing chat selection.
  static bool isLoadingChat = false;

  // UUID generator for chat IDs
  static const Uuid uuid = Uuid();

  // Track chats we're currently saving to ignore realtime events for them
  static final Set<String> savingChats = <String>{};

  // Prevent concurrent save operations
  static final Map<String, Completer<StoredChat?>> pendingSaves =
      <String, Completer<StoredChat?>>{};

  /// Newest update requested per chat, with the outcome its caller gets.
  /// An update that finds a newer one queued behind it skips its own write
  /// and hands its caller the newer one's outcome: the newer one carries the
  /// newer messages. Every write rewrites the whole encrypted payload in
  /// Postgres, so a tool turn that saves once per round burned the Disk IO
  /// budget.
  static final Map<String, ({int seq, Completer<StoredChat?> outcome})>
  latestUpdate = <String, ({int seq, Completer<StoredChat?> outcome})>{};
  static int _updateSeq = 0;
  static int nextUpdateSeq() => ++_updateSeq;

  /// SHA-256 of the plaintext payload this device last wrote per chat, and
  /// the `updated_at` that write returned. A save with the same digest while
  /// the stored chat still carries that `updated_at` changes nothing; once
  /// anything else replaces the chat, its `updated_at` differs and the save
  /// is written.
  static final Map<String, ({String digest, DateTime? updatedAt})> lastWrite =
      <String, ({String digest, DateTime? updatedAt})>{};

  /// SHA-256 of the plaintext payload of the copy in [chatsById] per chat,
  /// and that copy's `updated_at`, as a local save or a cloud write left it.
  /// A local save of the same payload while the chat still carries that
  /// `updated_at` changes nothing and is skipped.
  static final Map<String, ({String digest, DateTime? updatedAt})> localDigest =
      <String, ({String digest, DateTime? updatedAt})>{};

  /// Track recently deleted chat IDs to prevent sync/persist from resurrecting them.
  /// Entries are auto-cleared after [_deletedChatTtl] to avoid unbounded growth.
  static final Set<String> recentlyDeletedChats = <String>{};
  static final Map<String, Timer> _deletedChatTimers = <String, Timer>{};
  static const Duration _deletedChatTtl = Duration(minutes: 2);

  /// Undo [markDeleted] for a delete that failed: the chat is back, so sync
  /// and saves may touch it again.
  static void unmarkDeleted(String chatId) {
    recentlyDeletedChats.remove(chatId);
    _deletedChatTimers.remove(chatId)?.cancel();
  }

  /// Mark a chat as recently deleted (prevents sync from re-adding it).
  static void markDeleted(String chatId) {
    recentlyDeletedChats.add(chatId);
    lastWrite.remove(chatId);
    localDigest.remove(chatId);
    ChatSaveDigest.forget(chatId);
    _deletedChatTimers[chatId]?.cancel();
    _deletedChatTimers[chatId] = Timer(_deletedChatTtl, () {
      recentlyDeletedChats.remove(chatId);
      _deletedChatTimers.remove(chatId);
    });
  }

  /// Check if a chat was recently deleted.
  static bool wasRecentlyDeleted(String chatId) =>
      recentlyDeletedChats.contains(chatId);

  // Cache-first loading: track if cache has been loaded
  static bool cacheLoaded = false;

  // Prevent concurrent loadChats() calls
  static Completer<void>? loadingCompleter;
  static bool get isLoading =>
      loadingCompleter != null && !loadingCompleter!.isCompleted;

  // Get chats as a sorted list (most recent activity first).
  //
  // Sort by last activity (updatedAt), not createdAt: a chat that just
  // finished a turn — including one that completed in the background while
  // the user was in another chat — must float to the top, matching the
  // time buckets in the sidebar which also key off updatedAt. Opening a chat
  // does not touch updatedAt, so only a real update re-orders it.
  //
  // AGENTS: an Agents thread shares [chatsById] (and the SQLite cache) with
  // chuk_chat's chats but is not one of them. It is left out here, so the
  // chuk_chat sidebar, the export, the password reset counts and the
  // password change snapshot only ever see chuk_chat chats. With the Agents
  // flag off [ChatOrigin.isAgentsThread] is always false: upstream's list.
  //
  // The sorted list is kept until [chatsById] or the Agents routing changes
  // (CHAT-247): the sidebar, the phone root and the tray read it on every
  // build, and sorting a few hundred chats each time was wasted work.
  static List<StoredChat> get savedChats {
    final int version = chatsById.version;
    final bool agents = ChatOrigin.agentsEnabled;
    final int origin = ChatOrigin.generation;
    final List<StoredChat>? cached = _savedChatsCache;
    if (cached != null &&
        _savedChatsVersion == version &&
        _savedChatsAgents == agents &&
        _savedChatsOrigin == origin) {
      return cached;
    }
    final list = chatsById.values
        .where((chat) => !ChatOrigin.isAgentsThread(chat.id))
        .toList();
    list.sort((a, b) {
      final aTime = a.updatedAt ?? a.createdAt;
      final bTime = b.updatedAt ?? b.createdAt;
      return bTime.compareTo(aTime);
    });
    _savedChatsVersion = version;
    _savedChatsAgents = agents;
    _savedChatsOrigin = origin;
    return _savedChatsCache = List.unmodifiable(list);
  }

  static List<StoredChat>? _savedChatsCache;
  static int _savedChatsVersion = -1;
  static bool _savedChatsAgents = false;
  static int _savedChatsOrigin = -1;

  /// Get a chat by its ID (returns null if not found)
  static StoredChat? getChatById(String chatId) {
    return chatsById[chatId];
  }

  /// Stream of chat changes. Emits the changed chat ID, or null for bulk changes.
  /// Listeners can use this to only rebuild affected items.
  static Stream<String?> get changes => changesController.stream;

  /// Notify listeners of a change. Pass chatId for single-chat updates,
  /// or null for bulk changes (e.g., initial load, sync).
  /// Uses debouncing to prevent rapid-fire UI rebuilds during sync operations.
  static void notifyChanges([String? chatId]) {
    if (changesController.isClosed) return;

    // Collect pending notifications
    _pendingNotifications.add(chatId);

    // Cancel existing timer
    _notifyDebounceTimer?.cancel();

    // Start new debounce timer
    _notifyDebounceTimer = Timer(_notifyDebounceDelay, () {
      if (changesController.isClosed) return;

      // If any notification is null (bulk change), just emit null once
      if (_pendingNotifications.contains(null)) {
        changesController.add(null);
      } else {
        // Emit individual chat IDs
        for (final id in _pendingNotifications) {
          changesController.add(id);
        }
      }
      _pendingNotifications.clear();
    });
  }

  /// Notify immediately without debounce (for critical updates like cache load)
  static void notifyChangesImmediate([String? chatId]) {
    if (!changesController.isClosed) {
      changesController.add(chatId);
    }
  }

  /// Check network status for offline handling
  static Future<bool> checkNetworkStatus() async {
    try {
      return await NetworkStatusService.hasInternetConnection(
        timeout: const Duration(seconds: 2),
      );
    } catch (_) {
      return false;
    }
  }

  /// Get a map of chat IDs to their updated_at timestamps for sync comparison.
  static Map<String, DateTime> getChatTimestamps() {
    final timestamps = <String, DateTime>{};
    for (final chat in chatsById.values) {
      timestamps[chat.id] = chat.updatedAt ?? chat.createdAt;
    }
    return timestamps;
  }

  /// Reset all state
  static Future<void> reset() async {
    chatsById.clear();
    selectedChatIdNotifier.value = null;
    isMessageOperationInProgress = false;
    activeMessageChatId = null;
    savingChats.clear();
    pendingSaves.clear();
    latestUpdate.clear();
    lastWrite.clear();
    localDigest.clear();
    ChatSaveDigest.clear();
    completedChats.reset();
    ChatDirtyStore.reset();
    ImageDeleteQueue.reset();
    for (final timer in _deletedChatTimers.values) {
      timer.cancel();
    }
    _deletedChatTimers.clear();
    recentlyDeletedChats.clear();
    cacheLoaded = false;
    initialSyncComplete = false;
    loadingCompleter = null;
    _notifyDebounceTimer?.cancel();
    _pendingNotifications.clear();
    notifyChangesImmediate();
  }
}

/// The chat map of [ChatStorageState.chatsById]: a plain map that adds one to
/// [version] on every write. A reader that keeps a view of the chats (the
/// sorted [ChatStorageState.savedChats]) compares the version to know when the
/// view is stale.
class ChatMapWithVersion extends MapBase<String, StoredChat> {
  final Map<String, StoredChat> _chats = <String, StoredChat>{};

  /// Goes up by one on every write. Never goes down.
  int get version => _version;
  int _version = 0;

  @override
  StoredChat? operator [](Object? key) => _chats[key];

  @override
  void operator []=(String key, StoredChat value) {
    _chats[key] = value;
    _version++;
  }

  @override
  StoredChat? remove(Object? key) {
    if (!_chats.containsKey(key)) return null;
    _version++;
    return _chats.remove(key);
  }

  @override
  void clear() {
    if (_chats.isEmpty) return;
    _chats.clear();
    _version++;
  }

  // MapBase builds these from `keys` and `[]`; the inner map does them in
  // constant time.
  @override
  Iterable<String> get keys => _chats.keys;
  @override
  Iterable<StoredChat> get values => _chats.values;
  @override
  Iterable<MapEntry<String, StoredChat>> get entries => _chats.entries;
  @override
  int get length => _chats.length;
  @override
  bool get isEmpty => _chats.isEmpty;
  @override
  bool get isNotEmpty => _chats.isNotEmpty;
  @override
  bool containsKey(Object? key) => _chats.containsKey(key);
  @override
  void forEach(void Function(String key, StoredChat value) action) =>
      _chats.forEach(action);
}

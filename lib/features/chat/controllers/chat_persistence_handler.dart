// lib/features/chat/controllers/chat_persistence_handler.dart
import 'package:chuk_chat/features/chat/services/chat_turn_stats.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';

/// Handles chat persistence and storage
/// Whether [stored] holds more than [patch] would write, i.e. the patch
/// would shrink or empty it. Used to keep a late, stale stream tick from
/// erasing a finished message.
@visibleForTesting
bool keepsMoreThanPatch(String? stored, String? patch) {
  if (patch == null) return false;
  final current = stored ?? '';
  if (current.isEmpty) return false;
  return patch.trim().isEmpty;
}

class ChatPersistenceHandler {
  static const Duration _backgroundUpdateDebounce = Duration(milliseconds: 700);

  /// How often a patch that could not be written yet is retried, and how
  /// many times, before it is finally given up on.
  static const Duration _backgroundRetryDelay = Duration(seconds: 1);
  static const int _maxBackgroundRetries = 5;

  // Callbacks
  Function(String)? onShowSnackBar;
  Function(String chatId)? onChatIdAssigned;

  final Map<String, _PendingBackgroundUpdate> _pendingBackgroundUpdates =
      <String, _PendingBackgroundUpdate>{};
  final Map<String, Timer> _backgroundUpdateTimers = <String, Timer>{};

  void dispose() {
    for (final timer in _backgroundUpdateTimers.values) {
      timer.cancel();
    }
    _backgroundUpdateTimers.clear();

    // Best-effort flush so pending background stream/tool-call updates are not
    // lost when the widget tree is disposed while a response is still running.
    unawaited(flushPending());
  }

  /// Write every pending patch now. With [chatId] only that chat's patches.
  Future<void> flushPending({String? chatId}) async {
    final keys = _pendingBackgroundUpdates.keys
        .where((key) => chatId == null || key.startsWith('$chatId:'))
        .toList(growable: false);
    for (final key in keys) {
      await _flushBackgroundUpdate(key);
    }
  }

  /// Save or update chat in storage
  ///
  /// [silent] - If true, don't call onChatIdAssigned callback.
  /// Use silent=true when persisting an old chat in the background while
  /// user has already moved to a new chat (e.g., in newChat()).
  ///
  /// [commit] - Whether this save also goes to the cloud. Every save lands
  /// on this device first (memory + SQLite). Pass false for a checkpoint
  /// inside a running turn (a tool round, an auto-save tick): the turn's
  /// last save, with [commit] true, writes the chat to the cloud once.
  /// A user action outside a turn keeps the default.
  Future<StoredChat?> persistChat({
    required List<Map<String, String>> messages,
    String? chatId,
    bool waitForCompletion = false,
    bool isOffline = false,
    bool silent = false,
    bool commit = true,
  }) async {
    if (messages.isEmpty) return null;

    // Stamp the live maps, before the copy. Stamping the copy instead wrote
    // the number only into what went to storage, so the answer on screen had
    // no duration until the chat was closed and reopened — which is exactly
    // the "it is counted but never shown" the reader sees.
    stampWorkedFor(
      messages,
      stored: chatId == null
          ? null
          : ChatStorageState.chatsById[chatId]?.messagesOrNull,
    );

    // Never persist "Thinking..." placeholders — they are UI-only
    final messagesCopy = messages
        .where((message) => message['text'] != 'Thinking...')
        .map((message) => Map<String, String>.from(message))
        .toList(growable: false);

    if (messagesCopy.isEmpty) return null;

    // Land any pending per-message patch first. Otherwise a debounced patch
    // written afterwards can overwrite this full save with what it knew a
    // moment ago — which is how a finished answer lost its text.
    if (chatId != null) await flushPending(chatId: chatId);

    final operation = _persistChatInternal(
      messagesCopy,
      chatId,
      isOffline: isOffline,
      silent: silent,
      commit: commit,
    );

    if (waitForCompletion) {
      return await operation;
    } else {
      // Start the operation but don't wait for it
      operation
          .then((result) {
            // We don't use the result here since we're not waiting
          })
          .catchError((error) {
            if (kDebugMode) {
              debugPrint(
                '⚠️ [ChatPersistence] Background operation failed: $error',
              );
            }
          });
      return null;
    }
  }

  /// Write down how long each answer took, so a reopened chat shows the
  /// same number it showed while it ran.
  ///
  /// The turn's start is stamped on the placeholder; the end is this save,
  /// which follows the last token closely enough for a number shown in
  /// whole seconds. Only the newest answer may be restamped: a turn that
  /// runs tools is saved once per round, and each of those saves is a
  /// better estimate than the one before — but an older message must keep
  /// the number it settled on, or every later save would inflate it.
  ///
  /// The newest answer has settled too once [stored] (the chat's saved
  /// messages) holds it unchanged: an old chat that is opened and left again
  /// is saved, and restamping its last answer then wrote the days since the
  /// request as its duration. That changed the payload, so the save moved
  /// `updatedAt` and the chat jumped to the top of the sidebar.
  @visibleForTesting
  static void stampWorkedFor(
    List<Map<String, String>> messages, {
    List<ChatMessage>? stored,
  }) {
    final now = DateTime.now();
    // "Thinking..." is a placeholder the UI owns; it is not an answer and it
    // must not count as the newest one, or the answer above it would be
    // frozen at the number it already had.
    final int newest = messages.lastIndexWhere(
      (message) => message['text'] != 'Thinking...',
    );
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      if (message['text'] == 'Thinking...') continue;
      final isAssistant =
          message['sender'] == 'ai' || message['role'] == 'assistant';
      if (!isAssistant) continue;

      final startedAt = DateTime.tryParse(message['startedAt'] ?? '');
      if (startedAt == null) continue;

      final isNewest = i == newest;
      if (message['generationMs'] != null &&
          (!isNewest || _isStoredUnchanged(message, i, stored))) {
        continue;
      }

      final elapsed = now.difference(startedAt).inMilliseconds;
      if (elapsed >= 0) message['generationMs'] = '$elapsed';
    }
  }

  /// Whether [stored] holds the answer [message] (at [index] in the live
  /// list) with the same duration and the same content: matched by its
  /// message id, else by its position.
  static bool _isStoredUnchanged(
    Map<String, String> message,
    int index,
    List<ChatMessage>? stored,
  ) {
    if (stored == null) return false;
    final id = message['messageId'];
    ChatMessage? saved;
    if (id != null && id.isNotEmpty) {
      for (final candidate in stored) {
        if (candidate.messageId == id) {
          saved = candidate;
          break;
        }
      }
    } else if (index < stored.length) {
      saved = stored[index];
    }
    if (saved == null || saved.role != 'assistant') return false;
    String clean(String? value) => value ?? '';
    return saved.generationMs == message['generationMs'] &&
        clean(saved.text) ==
            stripToolCallBlocksForDisplay(clean(message['text'])) &&
        clean(saved.reasoning) == clean(message['reasoning']) &&
        clean(saved.toolCalls) == clean(message['toolCalls']) &&
        clean(saved.contentBlocks) == clean(message['contentBlocks']);
  }

  Future<StoredChat?> _persistChatInternal(
    List<Map<String, String>> messagesCopy,
    String? chatId, {
    required bool isOffline,
    bool silent = false,
    bool commit = true,
  }) async {
    // CRITICAL: Capture chatId at the start to prevent race conditions
    final String? chatIdAtStart = chatId;

    // CRITICAL: Never persist a recently deleted chat — it would resurrect it
    if (chatId != null && ChatStorageState.wasRecentlyDeleted(chatId)) {
      if (kDebugMode) {
        debugPrint(
          '🚫 [ChatPersistence] Skipping persist for deleted chat: $chatId',
        );
      }
      return null;
    }

    final StoredChat? local;
    try {
      local = await ChatStorageService.saveLocal(messagesCopy, chatId: chatId);
    } catch (error) {
      _reportSaveError(error, isOffline: isOffline);
      return null;
    }
    if (local == null) return null;
    DebugTrace.saved(local.id, cloud: false);

    // Notify about chat ID assignment (unless silent mode). The id exists
    // from the local save on, whether or not the cloud write below lands.
    // Silent mode is used when persisting old chat in background after user moved to new chat
    if (!silent && (chatIdAtStart == null || chatIdAtStart != local.id)) {
      // The reply's tok/s and usage were recorded under the id the stream
      // ran with; the stats row reads the chat's real id from now on.
      if (chatIdAtStart != null) {
        ChatTurnStats.instance.rename(chatIdAtStart, local.id);
        DebugTrace.renameChat(chatIdAtStart, local.id);
      }
      onChatIdAssigned?.call(local.id);
    }

    if (!commit) return local;

    try {
      final StoredChat? synced = await ChatStorageService.syncChat(
        local.id,
        messagesCopy,
      );
      DebugTrace.saved(local.id, cloud: true);
      return synced ?? local;
    } catch (error) {
      DebugTrace.error(local.id, 'cloud save failed', '$error');
      // The chat is saved on this device and stays dirty: the next flush
      // (app start, background, network back) writes it.
      _reportSaveError(error, isOffline: isOffline);
      return local;
    }
  }

  void _reportSaveError(Object error, {required bool isOffline}) {
    final String errorStr = error.toString().toLowerCase();
    if (kDebugMode) {
      debugPrint('❌ [ChatPersistence] Exception: $error');
    }

    // Don't show errors for network issues or when offline
    if (NetworkStatusService.isNetworkError(error) || isOffline) {
      if (kDebugMode) {
        debugPrint(
          '🌐 [ChatPersistence] Network/offline error (expected when offline)',
        );
      }
      // Silently fail - the chat is dirty and syncs when back online
      return;
    }

    // Check if it's a permission/auth error
    if (errorStr.contains('permission') ||
        errorStr.contains('access') ||
        errorStr.contains('denied') ||
        errorStr.contains('unauthorized')) {
      if (kDebugMode) {
        debugPrint('🔒 [ChatPersistence] Permission/auth error');
      }

      // Check if we actually have a valid session
      final session = SupabaseService.auth.currentSession;
      if (session == null) {
        if (kDebugMode) {
          debugPrint('❌ [ChatPersistence] No session found');
        }
        onShowSnackBar?.call('Please sign in to save chats');
      } else {
        if (kDebugMode) {
          debugPrint(
            '⚠️ [ChatPersistence] Has session but permission denied - RLS policy issue?',
          );
        }
      }
      return;
    }

    // Check if it's an encryption error
    if (errorStr.contains('encryption') || errorStr.contains('key')) {
      if (kDebugMode) {
        debugPrint('🔐 [ChatPersistence] Encryption error');
      }
      onShowSnackBar?.call(
        'The chat was not saved to your account. Your messages are still '
        'here on this device.',
      );
      return;
    }

    // For other errors, log but don't show to user (too disruptive)
    if (kDebugMode) {
      debugPrint('⚠️ [ChatPersistence] Unknown error type: $errorStr');
    }
  }

  /// Update a specific message in storage for a background chat.
  ///
  /// These patches are stream checkpoints, so they are saved on this device
  /// only. Pass [commit] true for the patch that ends a turn: the chat then
  /// also goes to the cloud, once.
  Future<void> updateBackgroundChatMessage({
    required String chatId,
    required int messageIndex,
    String? content,
    String? reasoning,
    String? toolCallsJson,
    String? contentBlocksJson,
    String? images,
    String? imageMetas,
    String? imageCostEur,
    String? imageGeneratedAt,
    String? tps,
    String? status,
    bool immediate = false,
    bool commit = false,
  }) async {
    final key = '$chatId:$messageIndex';
    final existing =
        _pendingBackgroundUpdates[key] ??
        _PendingBackgroundUpdate(chatId: chatId, messageIndex: messageIndex);

    existing
      ..content = content ?? existing.content
      ..reasoning = reasoning ?? existing.reasoning
      ..toolCallsJson = toolCallsJson ?? existing.toolCallsJson
      ..contentBlocksJson = contentBlocksJson ?? existing.contentBlocksJson
      ..images = images ?? existing.images
      ..imageMetas = imageMetas ?? existing.imageMetas
      ..imageCostEur = imageCostEur ?? existing.imageCostEur
      ..imageGeneratedAt = imageGeneratedAt ?? existing.imageGeneratedAt
      ..tps = tps ?? existing.tps
      ..status = status ?? existing.status
      ..commit = existing.commit || commit;

    _pendingBackgroundUpdates[key] = existing;

    if (immediate) {
      _backgroundUpdateTimers.remove(key)?.cancel();
      await _flushBackgroundUpdate(key);
      return;
    }

    _backgroundUpdateTimers.remove(key)?.cancel();
    _backgroundUpdateTimers[key] = Timer(_backgroundUpdateDebounce, () {
      unawaited(_flushBackgroundUpdate(key));
    });
  }

  Future<void> _flushBackgroundUpdate(String key) async {
    final pending = _pendingBackgroundUpdates.remove(key);
    _backgroundUpdateTimers.remove(key)?.cancel();
    if (pending == null) {
      return;
    }

    /// Put the patch back and try again shortly. Every early return below
    /// used to drop it, and a dropped patch is a lost answer.
    void retry() {
      if (pending.attempts >= _maxBackgroundRetries) return;
      pending.attempts++;
      final queued = _pendingBackgroundUpdates.putIfAbsent(key, () => pending);
      // A newer patch took the slot meanwhile: it must still end the turn.
      queued.commit = queued.commit || pending.commit;
      _backgroundUpdateTimers.remove(key)?.cancel();
      _backgroundUpdateTimers[key] = Timer(
        _backgroundRetryDelay,
        () => unawaited(_flushBackgroundUpdate(key)),
      );
    }

    try {
      // Skip if chat was recently deleted
      if (ChatStorageState.wasRecentlyDeleted(pending.chatId)) {
        if (kDebugMode) {
          debugPrint(
            '🚫 [ChatPersistence] Skipping background update for deleted chat: ${pending.chatId}',
          );
        }
        return;
      }

      // Looked up by id, not in `savedChats`: that list leaves Agents threads
      // out, and a patch for one would otherwise retry until it is dropped.
      final chat = ChatStorageService.getChatById(pending.chatId);
      if (chat == null) {
        retry();
        return;
      }

      if (!chat.isFullyLoaded) {
        final loaded = await ChatStorageService.loadFullChat(pending.chatId);
        if (loaded == null || !loaded.isFullyLoaded) {
          retry();
          return;
        }
      }

      final refreshed = ChatStorageService.getChatById(pending.chatId);
      if (refreshed == null || !refreshed.isFullyLoaded) {
        retry();
        return;
      }

      final messages = refreshed.messages.map((m) => m.toJson()).toList();
      if (pending.messageIndex < 0 || pending.messageIndex >= messages.length) {
        retry();
        return;
      }

      // A patch may only add to what is stored, never empty it. A tick that
      // was queued before the final text arrived would otherwise overwrite
      // the finished answer with the nothing it knew at the time.
      if (keepsMoreThanPatch(
        messages[pending.messageIndex]['text'],
        pending.content,
      )) {
        pending.content = null;
      }
      if (keepsMoreThanPatch(
        messages[pending.messageIndex]['contentBlocks'],
        pending.contentBlocksJson,
      )) {
        pending.contentBlocksJson = null;
      }

      if (pending.content != null) {
        messages[pending.messageIndex]['text'] = pending.content;
      }
      if (pending.reasoning != null) {
        messages[pending.messageIndex]['reasoning'] = pending.reasoning;
      }
      if (pending.toolCallsJson != null) {
        messages[pending.messageIndex]['toolCalls'] = pending.toolCallsJson;
      }
      if (pending.contentBlocksJson != null) {
        messages[pending.messageIndex]['contentBlocks'] =
            pending.contentBlocksJson;
      }
      if (pending.images != null) {
        messages[pending.messageIndex]['images'] = pending.images;
      }
      if (pending.imageMetas != null) {
        messages[pending.messageIndex]['imageMetas'] = pending.imageMetas;
      }
      if (pending.imageCostEur != null) {
        messages[pending.messageIndex]['imageCostEur'] = pending.imageCostEur;
      }
      if (pending.imageGeneratedAt != null) {
        messages[pending.messageIndex]['imageGeneratedAt'] =
            pending.imageGeneratedAt;
      }
      if (pending.tps != null) {
        messages[pending.messageIndex]['tps'] = pending.tps;
      }
      final String? usage = ChatTurnStats.instance
          .usageOf(pending.chatId)
          ?.encode();
      if (usage != null) messages[pending.messageIndex]['usage'] = usage;
      // The answer's signed reasoning (reasoning_replay.dart).
      ChatTurnStats.instance.stampSignedReasoning(
        messages[pending.messageIndex],
        pending.chatId,
      );
      if (pending.status != null) {
        messages[pending.messageIndex]['status'] = pending.status;
      }

      final local = await ChatStorageService.saveLocal(
        messages,
        chatId: pending.chatId,
      );
      if (pending.commit && local != null) {
        // A failed cloud write leaves the chat dirty for the next flush.
        await ChatStorageService.syncChat(local.id, messages);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('⚠️ [ChatPersistence] Background update failed: $e');
      }
    }
  }
}

class _PendingBackgroundUpdate {
  _PendingBackgroundUpdate({required this.chatId, required this.messageIndex});

  final String chatId;
  final int messageIndex;
  String? content;
  String? reasoning;
  String? toolCallsJson;
  String? contentBlocksJson;
  String? images;
  String? imageMetas;
  String? imageCostEur;
  String? imageGeneratedAt;
  String? tps;
  int attempts = 0;
  String? status;
  bool commit = false;
}

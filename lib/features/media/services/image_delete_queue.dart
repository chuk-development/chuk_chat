// lib/features/media/services/image_delete_queue.dart
//
// Images of deleted chats that still have to leave Supabase Storage
// (CHAT-247).
//
// Deleting a chat used to wait for one Storage call per image before the
// chat left the list, and an image whose call failed was forgotten: it stayed
// in the bucket for ever. Now the chat row goes first, and its image paths
// land here. The queue removes them in one batched call in the background,
// tries again after a short wait, and keeps what is still left in the SQLite
// kv_cache, per user, so a crash, a kill or a long offline spell loses
// nothing. [ChatStorageCrud.flushDirty] drains it again at the same moments
// the dirty chats are sent: app start after sign-in, app to background,
// network back.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';

class ImageDeleteQueue {
  ImageDeleteQueue._();

  /// Paths still to delete, of [_owner].
  static final Set<String> _pending = <String>{};
  static String? _owner;
  static bool _loaded = false;
  static Future<void>? _loading;
  static Future<void>? _draining;
  static Timer? _retry;
  static int _failures = 0;

  /// Waits between tries after a failed batch. After the last one the queue
  /// waits for the next [drain] call (the next dirty flush).
  @visibleForTesting
  static List<Duration> retryDelays = const <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 10),
    Duration(seconds: 60),
  ];

  /// Test seams.
  @visibleForTesting
  static Future<String?> Function(String key) readKv =
      LocalChatCacheService.kvGet;
  @visibleForTesting
  static Future<void> Function(String key, String value) writeKv =
      LocalChatCacheService.kvSet;
  @visibleForTesting
  static Future<void> Function(List<String> paths) remove =
      ImageStorageService.deleteEncryptedImages;

  static String _key(String userId) => 'image_delete_queue_v1_$userId';

  /// Paths waiting to be deleted. For tests.
  @visibleForTesting
  static Set<String> get pending => Set<String>.of(_pending);

  /// Queue [paths] of [userId] and start removing them. Returns once the
  /// paths are on disk; the removal runs on its own.
  static Future<void> enqueue(String userId, Iterable<String> paths) async {
    final List<String> list = paths.where((p) => p.isNotEmpty).toList();
    if (list.isEmpty) return;
    await _load(userId);
    if (_owner != userId) return;
    _pending.addAll(list);
    await _persist(userId);
    unawaited(drain(userId));
  }

  /// Remove every queued path of [userId] with one batched call. A failure
  /// keeps the paths and schedules the next try. Never throws.
  static Future<void> drain(String userId) {
    return _draining ??= _drain(userId).whenComplete(() => _draining = null);
  }

  static Future<void> _drain(String userId) async {
    try {
      await _load(userId);
      // Paths queued while a batch was out are taken by the next round.
      while (_owner == userId && _pending.isNotEmpty) {
        if (!await _removeBatch(userId)) return;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('⚠️ [ImageDeleteQueue] Drain failed: ${e.runtimeType}');
      }
    }
  }

  /// One batched removal of everything queued now. False when it failed (a
  /// retry is scheduled) or the account changed.
  static Future<bool> _removeBatch(String userId) async {
    _retry?.cancel();
    _retry = null;
    final List<String> batch = _pending.toList();
    try {
      await remove(batch);
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ [ImageDeleteQueue] ${batch.length} images not deleted yet: '
          '${e.runtimeType}',
        );
      }
      if (_owner != userId) return false;
      if (_failures < retryDelays.length) {
        final Duration wait = retryDelays[_failures];
        _failures++;
        _retry = Timer(wait, () {
          _retry = null;
          unawaited(drain(userId));
        });
      }
      return false;
    }
    if (_owner != userId) return false;
    _failures = 0;
    _pending.removeAll(batch);
    await _persist(userId);
    if (kDebugMode) {
      debugPrint('🗑️ [ImageDeleteQueue] Deleted ${batch.length} images');
    }
    return true;
  }

  /// Read the persisted queue of [userId] once. Paths of another account are
  /// dropped from memory; their own key keeps them on disk.
  static Future<void> _load(String userId) {
    if (_owner != userId) {
      _owner = userId;
      _loaded = false;
      _loading = null;
      _pending.clear();
      _retry?.cancel();
      _retry = null;
      _failures = 0;
    }
    if (_loaded) return Future<void>.value();
    return _loading ??= () async {
      try {
        final String? raw = await readKv(_key(userId));
        if (_owner != userId) return;
        if (raw != null && raw.isNotEmpty) {
          final Object? decoded = jsonDecode(raw);
          if (decoded is List) {
            _pending.addAll(decoded.whereType<String>());
          }
        }
        _loaded = true;
      } catch (_) {
        // Tried again by the next call; nothing is written back until a
        // read succeeded, so a partial queue never replaces the one on disk.
      } finally {
        _loading = null;
      }
    }();
  }

  static Future<void> _persist(String userId) async {
    if (!_loaded || _owner != userId) return;
    try {
      await writeKv(_key(userId), jsonEncode(_pending.toList()));
    } catch (_) {
      // The paths stay in memory and are written with the next change.
    }
  }

  /// Forget the in-memory queue (sign-out). The disk copy stays per user.
  static void reset() {
    _retry?.cancel();
    _retry = null;
    _pending.clear();
    _owner = null;
    _loaded = false;
    _loading = null;
    _failures = 0;
  }
}

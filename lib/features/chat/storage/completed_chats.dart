import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';

/// Device-local sidebar marks, independent of chat contents, pins and dates.
/// One key per chat lets overlapping taps persist independently.
class CompletedChats extends ChangeNotifier {
  final Set<String> _ids = {};
  String? _prefix;
  int _generation = 0;

  bool contains(String id) => _ids.contains(id);

  void reset() {
    _generation++;
    _prefix = null;
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
  }

  Future<void> load(String userId) async {
    final prefix = 'completed_chat_v1:$userId:';
    if (_prefix == prefix) return;
    reset();
    final generation = _generation;
    _prefix = prefix;
    try {
      final keys = await LocalChatCacheService.kvKeys(prefix);
      if (generation != _generation) return;
      _ids.addAll(keys.map((key) => key.substring(prefix.length)));
      if (keys.isNotEmpty) notifyListeners();
    } catch (_) {
      // A cache read failure must never prevent access to the chats.
    }
  }

  Future<void> setCompleted(String id, bool completed) async {
    if (contains(id) == completed) return;
    final generation = _generation;
    final prefix = _prefix;
    _update(id, completed);
    if (prefix == null) return;
    try {
      if (completed) {
        await LocalChatCacheService.kvSet('$prefix$id', '1');
      } else {
        await LocalChatCacheService.kvDelete('$prefix$id');
      }
    } catch (_) {
      if (generation == _generation && contains(id) == completed) {
        _update(id, !completed);
      }
      rethrow;
    }
  }

  void _update(String id, bool completed) {
    if (completed) {
      _ids.add(id);
    } else {
      _ids.remove(id);
    }
    notifyListeners();
  }

  /// Cleanup follows a confirmed deletion. It cannot undo that deletion.
  Future<void> forget(String id) async {
    if (!_ids.remove(id)) return;
    final prefix = _prefix;
    if (prefix == null) return;
    try {
      await LocalChatCacheService.kvDelete('$prefix$id');
    } catch (_) {
      // A stale key has no corresponding chat to display.
    }
  }
}

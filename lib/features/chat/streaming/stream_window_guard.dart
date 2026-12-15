// lib/features/chat/streaming/stream_window_guard.dart
//
// Rebuild the chat window when a stream delta cannot be applied
// (deepseek-harness idea 113, docs/OFFLINE_SEND.md "Stream window rebuild").
//
// A streamed delta names its answer row by index. After a reconnect, a
// reload or a sync, the visible list can have moved under the stream: the
// index points past the end, or at a user message. Writing there gives a
// broken bubble (or overwrites the question). Instead the screen rebuilds
// the whole window from the stream's own snapshot
// (`StreamingManagerBase.getBackgroundMessages`): the list as the turn
// started plus the live text, the same frame the stream's indexes refer to.
// Later deltas, tool calls and the finalize land on the right row again.
import 'package:flutter/foundation.dart';

abstract final class StreamWindowGuard {
  /// At most one rebuild per chat in this time, so a list that keeps moving
  /// never makes the screen rebuild on every token.
  static const Duration minGap = Duration(seconds: 2);

  static final Map<String, DateTime> _lastRebuild = <String, DateTime>{};

  /// The first failed update since start, for the debug log.
  static String? _firstError;
  static String? get firstError => _firstError;

  /// Whether a delta for row [index] can be written: the row exists and is
  /// an answer row.
  static bool canApply(List<Map<String, String>> rows, int index) =>
      index >= 0 && index < rows.length && rows[index]['sender'] == 'ai';

  /// The window rebuilt from the stream's [snapshot], or null when the
  /// snapshot cannot help (none taken, or its row [index] is not an answer
  /// either). Values are made strings, as the screens keep them.
  static List<Map<String, String>>? rebuildFrom(
    List<Map<String, dynamic>>? snapshot,
    int index,
  ) {
    if (snapshot == null) return null;
    final List<Map<String, String>> rows = <Map<String, String>>[
      for (final Map<String, dynamic> m in snapshot)
        <String, String>{
          for (final MapEntry<String, dynamic> e in m.entries)
            if (e.value != null) e.key: e.value.toString(),
        },
    ];
    return canApply(rows, index) ? rows : null;
  }

  /// Whether [chatId] may rebuild now (see [minGap]). Records the attempt
  /// and keeps the first [reason] for the report.
  static bool mayRebuild(String chatId, String reason, {DateTime? now}) {
    _firstError ??= reason;
    final DateTime at = now ?? DateTime.now();
    final DateTime? last = _lastRebuild[chatId];
    if (last != null && at.difference(last) < minGap) return false;
    _lastRebuild[chatId] = at;
    if (kDebugMode) {
      debugPrint('[StreamWindowGuard] rebuild window: $reason');
    }
    return true;
  }

  @visibleForTesting
  static void resetForTesting() {
    _lastRebuild.clear();
    _firstError = null;
  }
}

import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_manager_base.dart';

/// A live snapshot can contain a newer answer, including a placeholder the
/// local cache deliberately omits. Only consume completed data once applied.
/// [turnRunning] includes the gaps between mobile tool passes.
bool restoreTranscript(
  List<Map<String, String>> rows, {
  required StreamingManagerBase streams,
  required String chatId,
  required bool turnRunning,
}) {
  final completed = streams.hasCompletedStream(chatId);
  if (!turnRunning && !completed) {
    var recovered = false;
    for (final row in rows) {
      if (ChatUiHelpers.finalizeStaleToolCallsInRawMessage(row)) {
        recovered = true;
      }
    }
    return recovered;
  }
  final snapshot = streams.getBackgroundMessages(chatId);
  if (snapshot != null && snapshot.isNotEmpty) {
    rows
      ..clear()
      ..addAll(snapshot.map(transcriptRow));
  } else {
    final index = streams.getStreamingMessageIndex(chatId);
    if (index == null || index < 0 || index >= rows.length) return false;
    final content = streams.getBufferedContent(chatId);
    if (content == null) return false;
    rows[index] = {
      ...rows[index],
      'text': content,
      'reasoning': streams.getBufferedReasoning(chatId) ?? '',
    };
  }
  if (completed) streams.consumeCompletedStream(chatId);
  return false;
}

/// Convert platform stream snapshots without turning absent fields into "null".
Map<String, String> transcriptRow(Map<String, dynamic> row) => {
  for (final entry in row.entries)
    if (entry.value != null) entry.key: entry.value.toString(),
};

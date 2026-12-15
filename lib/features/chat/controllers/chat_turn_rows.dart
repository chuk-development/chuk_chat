import 'dart:convert';

import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/features/chat/composer/dictation_tracker.dart';

/// Build the bubble once. The outbox reuses its encoded attachments even
/// after the composer clears. Prepared images can differ from stored paths.
Map<String, String> userTurnRow({
  required String text,
  required String modelId,
  required String provider,
  required List<AttachedFile> files,
  required List<String>? images,
  required bool fromComposer,
  bool recordStart = false,
}) {
  final sent = DateTime.now().toIso8601String();
  final row = <String, String>{
    'sender': 'user',
    'text': text,
    'reasoning': '',
    'modelId': modelId,
    'provider': provider,
    'sentAt': sent,
    if (recordStart) 'startedAt': sent,
    if (fromComposer) ...DictationTracker.instance.takeFor(text),
  };
  ChatUiHelpers.writeAttachmentsToMessage(row, files);
  if (images == null || images.isEmpty) {
    row.remove('images');
  } else {
    row['images'] = jsonEncode(images);
  }
  return row;
}

/// Shared cancellation marker. Replace the map so row memoization sees it.
void markAnswerCancelled(List<Map<String, String>> rows) {
  if (rows.isEmpty) return;
  final last = rows.last;
  if (last['sender'] != 'ai' && last['sender'] != 'assistant') return;
  final text = last['text'] ?? '';
  if (text.contains('[Response cancelled]')) return;
  rows.last = {
    ...last,
    'text': text.isEmpty || text == 'Thinking...' || text == '[Cancelled]'
        ? '[Cancelled]'
        : '$text\n\n[Response cancelled]',
  };
}

/// Cut the discarded rows synchronously so the pager can first capture
/// the old variant and the caller can snapshot the remaining conversation.
class DiscardedTurns {
  final Set<String> messageIds = {};
  final Set<String> artifactIds = {};

  DiscardedTurns.cut(
    List<Map<String, String>> rows,
    int index, {
    required bool clearMessagesBelow,
    required bool removeFollowingAssistant,
  }) {
    final start = index + 1;
    if (start >= rows.length || index < 0) return;
    if (!clearMessagesBelow &&
        (!removeFollowingAssistant || rows[start]['sender'] != 'ai')) {
      return;
    }
    final end = clearMessagesBelow ? rows.length : start + 1;
    for (final row in rows.getRange(start, end)) {
      if (row['sender'] != 'ai') continue;
      artifactIds.addAll(ChatUiHelpers.extractArtifactIdsFromRawMessage(row));
      final id = row['messageId'];
      if (id != null && id.isNotEmpty) messageIds.add(id);
    }
    rows.removeRange(start, end);
  }

  bool get needsRollback => messageIds.isNotEmpty || artifactIds.isNotEmpty;

  /// Restore version history first, then prune legacy artifacts. Await
  /// both operations before the next prompt reads the artifact cache.
  Future<void> rollback() async {
    if (messageIds.isNotEmpty) {
      await ArtifactStorageService.rollbackArtifactsForMessages(messageIds);
    }
    if (artifactIds.isNotEmpty) {
      await ArtifactStorageService.deleteArtifactsByIds(artifactIds);
    }
  }
}

/// A replacement answer can only be appended to the edit that started it.
/// The same chat can have been reloaded or edited again during an await.
class EditTarget {
  EditTarget(this.chatId, this.index, List<Map<String, String>> rows)
    : _row = rows[index],
      _text = rows[index]['text'],
      _length = rows.length;

  final String? chatId;
  final int index;
  final Map<String, String> _row;
  final String? _text;
  final int _length;

  bool stillCurrent(String? currentChatId, List<Map<String, String>> rows) =>
      currentChatId == chatId &&
      rows.length == _length &&
      identical(rows[index], _row) &&
      rows[index]['text'] == _text;
}

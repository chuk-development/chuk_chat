// lib/features/chat/streaming/turn_continuation.dart
//
// "Continue generating" in the composer (deepseek-harness idea 108,
// docs/OFFLINE_SEND.md "Continue generating"). When the last turn ended on a
// transient failure after the user's input was admitted, the composer shows
// one Continue button. It sends an empty retry of the same turn
// (`x_chuk.retry = "continue"`): no "please continue" text goes into the
// history, the cut answer stays and the new text goes on after it, and the
// tool work of the turn is kept.
//
// This is not Regenerate: Regenerate asks the same question again and makes a
// new answer variant; Continue goes on with the answer that is there.
import 'package:chuk_chat/features/chat/models/chat_failure_codes.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

abstract final class TurnContinuation {
  /// Row key (on the answer row, in memory only, never stored) of the
  /// failure code the turn ended on. A row loaded from storage has none.
  static const String failureCodeKey = kTurnErrorCodeKey;

  /// The `x_chuk.retry` value of a continue request.
  static const String retryKind = 'continue';

  /// The user text a continue of [chatId] sends: none for a chuk_chat
  /// chat (the request is marked [retryKind] instead), the old written
  /// request for an Agents thread, whose host does not read `x_chuk`.
  static String inputFor(String? chatId) => ChatOrigin.isAgentsThread(chatId)
      ? ChatUiHelpers.continueGenerationPrompt
      : '';

  /// Whether the composer offers "Continue generating" for [messages].
  ///
  /// - Nothing else waits: no turn runs ([busy]), no draft, no attachment,
  ///   no queued follow-up. The user's own next message wins.
  /// - Not in an Agents thread (the host owns the run there).
  /// - The last row is an answer marked `interrupted`.
  /// - Its failure code, when the turn ended on one, is continuable
  ///   ([ChatFailureCodes.continuable]). A row with no code (loaded after a
  ///   restart, or stopped by a teardown) counts as continuable: only an
  ///   interrupted turn carries the mark.
  /// - Real user input was admitted before it: the nearest user row is a
  ///   delivered message (not waiting in the outbox, not failed).
  /// - There is something to go on from ([ChatUiHelpers.prepareContinuation]).
  static bool eligible({
    required List<Map<String, String>> messages,
    required bool busy,
    required bool hasDraft,
    required bool hasAttachments,
    required bool hasQueued,
    bool agentsThread = false,
  }) {
    if (busy || hasDraft || hasAttachments || hasQueued || agentsThread) {
      return false;
    }
    if (messages.isEmpty) return false;
    final int last = messages.length - 1;
    final Map<String, String> answer = messages[last];
    if (answer['sender'] != 'ai' || answer['status'] != 'interrupted') {
      return false;
    }
    final String? code = answer[failureCodeKey];
    if (code != null &&
        code.isNotEmpty &&
        !ChatFailureCodes.continuable(code)) {
      return false;
    }
    if (!_admittedUserInputBefore(messages, last)) return false;
    return ChatUiHelpers.prepareContinuation(
          messages: messages,
          messageIndex: last,
          fallbackModelId: '',
          fallbackProvider: null,
        ) !=
        null;
  }

  static bool _admittedUserInputBefore(
    List<Map<String, String>> messages,
    int answerIndex,
  ) {
    for (int i = answerIndex - 1; i >= 0; i--) {
      final Map<String, String> row = messages[i];
      if (row['sender'] != 'user') continue;
      final String status = row['status'] ?? '';
      if (status == 'pending' || status == 'failed') return false;
      final bool hasText = (row['text'] ?? '').trim().isNotEmpty;
      final bool hasImages = (row['images'] ?? '').trim().length > 2;
      final bool hasFiles = (row['attachments'] ?? '').trim().length > 2;
      return hasText || hasImages || hasFiles;
    }
    return false;
  }

  /// Puts [code] on the answer row of a failed turn (a new map, so the row
  /// memo sees the change). [code] null clears it.
  static Map<String, String> withFailureCode(
    Map<String, String> row,
    String? code,
  ) {
    final Map<String, String> next = Map<String, String>.from(row);
    if (code == null || code.isEmpty) {
      next.remove(failureCodeKey);
    } else {
      next[failureCodeKey] = code;
    }
    return next;
  }
}

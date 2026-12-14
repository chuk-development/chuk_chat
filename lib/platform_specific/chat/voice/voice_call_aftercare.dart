// lib/platform_specific/chat/voice/voice_call_aftercare.dart
//
// What happens in the chat when a call ends (docs/VOICE_CALL_LAYER.md):
//
//  1. The call becomes ONE row in its chat (the call card). The spoken
//     turns never enter the chat history; the chat model reads the row's
//     text, which is the summary, not the transcript.
//  2. When the user said anything, the small model summarizes the call
//     (what was said, what was done or handed over, what is still open).
//     It waits for the tasks the call handed over first, so their results
//     are in the summary.
//  3. When requests are still open, one message hands them to the chat
//     model through the chat's own send path. When the chat is not on
//     screen, the row keeps them and the card offers to send them.
//
// The three effects are hooks, so the flow is tested without a screen,
// a store or a model.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/voice/voice_call_models.dart';
import 'package:chuk_chat/voice/voice_call_summary.dart';

/// Writes (inserts or replaces, by `messageId`) the call row of [chatId].
typedef VoiceCallRowWriter = Future<void> Function(
  String chatId,
  Map<String, String> row,
);

/// Summarizes a call. Null when it failed.
typedef VoiceCallSummarizer = Future<VoiceCallSummary?> Function(
  VoiceCallRecord record,
  List<VoiceDelegatedTask> tasks,
);

/// Sends [text] into [chatId] as a user message. True when the message went
/// out (or waits in the chat's offline queue); false when it could not be
/// sent (the chat is not on screen, stayed busy, ...).
typedef VoiceTakeoverSender = Future<bool> Function(String chatId, String text);

/// A task handed to the chat during a call, while it runs.
class VoiceTaskLogEntry {
  VoiceTaskLogEntry(this.task, this.outcome);

  final String task;

  /// Completes with (ok, final text) when the turn ended.
  final Future<(bool, String)> outcome;
  (bool, String)? _done;

  VoiceDelegatedTask get snapshot =>
      VoiceDelegatedTask(task: task, ok: _done?.$1, result: _done?.$2);
}

class VoiceCallAftercare {
  VoiceCallAftercare({
    required this.writeRow,
    required this.summarize,
    required this.takeOver,
    this.taskWait = const Duration(minutes: 3),
  });

  final VoiceCallRowWriter writeRow;
  final VoiceCallSummarizer summarize;
  final VoiceTakeoverSender takeOver;

  /// How long the summary waits for handed-over tasks to finish.
  final Duration taskWait;

  final Map<String, List<VoiceTaskLogEntry>> _tasks =
      <String, List<VoiceTaskLogEntry>>{};
  final Set<String> _handled = <String>{};

  /// A call for [chatId] starts: its task log starts empty.
  void beginCall(String chatId) => _tasks[chatId] = <VoiceTaskLogEntry>[];

  /// The call of [chatId] handed [task] to the chat.
  void logTask(String chatId, String task, Future<(bool, String)> outcome) {
    final VoiceTaskLogEntry entry = VoiceTaskLogEntry(task, outcome);
    (_tasks[chatId] ??= <VoiceTaskLogEntry>[]).add(entry);
    unawaited(
      outcome.then(
        (v) => entry._done = v,
        onError: (Object _) => entry._done = (false, 'The task failed.'),
      ),
    );
  }

  /// The call [record] ended. Runs once per call, whichever screen reports
  /// it first. Never throws.
  Future<void> handle(VoiceCallRecord record) async {
    final String key = '${record.chatId}|${voiceCallMessageId(record)}';
    if (record.chatId.isEmpty || !_handled.add(key)) return;
    final List<VoiceTaskLogEntry> tasks =
        _tasks.remove(record.chatId) ?? const <VoiceTaskLogEntry>[];
    final bool summarizes = voiceCallHasUserTurn(record);
    VoiceCallRecord current = record.copyWith(
      summaryState: summarizes
          ? VoiceSummaryState.pending
          : VoiceSummaryState.none,
    );
    try {
      await _write(current);
      if (!summarizes) return;
      await _settle(tasks);
      VoiceCallSummary? summary;
      try {
        summary = await summarize(current, <VoiceDelegatedTask>[
          for (final VoiceTaskLogEntry t in tasks) t.snapshot,
        ]);
      } catch (e) {
        if (kDebugMode) debugPrint('[VoiceAftercare] ${e.runtimeType}');
      }
      current = summary == null
          ? current.copyWith(summaryState: VoiceSummaryState.failed)
          : current.copyWith(
              summaryState: VoiceSummaryState.done,
              summary: summary.summary,
              openTasks: summary.openTasks,
              takeover: summary.openTasks.isEmpty
                  ? VoiceTakeoverState.none
                  : VoiceTakeoverState.pending,
            );
      await _write(current);
      if (current.takeover == VoiceTakeoverState.pending) {
        await sendTakeover(current);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceAftercare] failed: ${e.runtimeType}');
    }
  }

  /// Hands the open requests of [record] to the chat model now, with
  /// [sender] (default: [takeOver]). The row says "sent" before the send, so
  /// a second tap cannot send twice; it goes back to "pending" when the
  /// message did not go out. Returns whether it went out.
  Future<bool> sendTakeover(
    VoiceCallRecord record, {
    VoiceTakeoverSender? sender,
  }) async {
    final String? text = voiceTakeoverMessageText(record);
    if (text == null || record.takeover == VoiceTakeoverState.sent) {
      return false;
    }
    final VoiceCallRecord sent = record.copyWith(
      takeover: VoiceTakeoverState.sent,
    );
    await _write(sent);
    bool ok = false;
    try {
      ok = await (sender ?? takeOver)(record.chatId, text);
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceAftercare] send: ${e.runtimeType}');
    }
    if (!ok) {
      await _write(sent.copyWith(takeover: VoiceTakeoverState.pending));
    }
    return ok;
  }

  Future<void> _write(VoiceCallRecord record) =>
      writeRow(record.chatId, voiceCallRow(record));

  Future<void> _settle(List<VoiceTaskLogEntry> tasks) async {
    if (tasks.isEmpty) return;
    await Future.wait<Object?>(<Future<Object?>>[
      for (final VoiceTaskLogEntry t in tasks)
        t.outcome.then<Object?>((_) => null, onError: (Object _) => null),
    ]).timeout(taskWait, onTimeout: () => const <Object?>[]);
  }
}

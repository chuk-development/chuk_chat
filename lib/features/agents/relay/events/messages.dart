part of '../relay_events.dart';

/// The host stored the prompt row of a task (wire `user_saved`, CHAT-200;
/// docs/WIRE_CONTRACT.md, "Checkpoints, rewind and fork"). [userMid] is the
/// `mid` the replay gives that row later: the app writes it on the message it
/// just sent, so "Fork from here" works before the next replay.
class AgentsRelayUserSaved extends AgentsRelayInbound {
  const AgentsRelayUserSaved({
    required this.userMid,
    this.sessionKey,
    this.runId,
  });

  final int userMid;
  final String? sessionKey;
  final String? runId;
}

/// A chat message the agent sent while it keeps working (wire `message`,
/// CHAT-79, `send_message`). The thread draws it as its own bubble; it is
/// never part of the run's answer.
class AgentsRelayMessage extends AgentsRelayInbound {
  const AgentsRelayMessage(
    this.text, {
    this.replay = false,
    this.mid,
    this.sentAt,
    this.sessionKey,
    this.runId,
  });

  final String text;
  final bool replay;
  final int? mid;
  final DateTime? sentAt;
  final String? sessionKey;
  final String? runId;
}

/// The agent reacted to the user's message of run [runId] with [emoji]
/// (wire `reaction`, docs/REACTIONS.md, CHAT-288). Stored as an event row
/// on the host, so a replay brings it back ([replay] true).
class AgentsRelayReaction extends AgentsRelayInbound {
  const AgentsRelayReaction(
    this.emoji, {
    this.replay = false,
    this.mid,
    this.sessionKey,
    this.runId,
  });

  final String emoji;
  final bool replay;
  final int? mid;
  final String? sessionKey;
  final String? runId;

  /// The frame `{"type": "reaction", "emoji", "target": "user", "session_key",
  /// "run_id", "sent_at", "mid"?, "replay"?}`, or null without an emoji.
  static AgentsRelayReaction? fromPayload(Map<String, dynamic> payload) {
    final Object? emoji = payload['emoji'];
    if (emoji is! String || emoji.trim().isEmpty) return null;
    final Object? key = payload['session_key'];
    final Object? run = payload['run_id'];
    return AgentsRelayReaction(
      emoji.trim(),
      replay: payload['replay'] == true,
      mid: relayWireInt(payload['mid']),
      sessionKey: _nonEmptyString(key),
      runId: _nonEmptyString(run),
    );
  }
}

/// An assistant text delta.
class AgentsRelayDelta extends AgentsRelayInbound {
  const AgentsRelayDelta(
    this.text, {
    this.replay = false,
    this.mid,
    this.sentAt,
  });
  final String text;
  final DateTime? sentAt;

  /// True when this delta is part of a transcript replay, not a live run. The
  /// UI renders it as history: no streaming caret, no running spinner.
  final bool replay;

  /// The message-store row id of this event, the replay cursor. Every replayed
  /// event carries one; a live event may. The app keeps the highest [mid] it
  /// saw per session and sends it back as `after_id` on the next replay, so the
  /// host only re-streams what the app is missing. Null on a host too old to
  /// report it, and on live events that carry none.
  final int? mid;
}

/// A user turn, only ever produced by a transcript replay (the server is the
/// truth). A live run never streams the user's own message back, because the
/// live client wrote it locally; a reconnecting or reinstalled client did not,
/// so replay must carry both sides of the thread. [replay] is always true here.
class AgentsRelayUser extends AgentsRelayInbound {
  const AgentsRelayUser(
    this.text, {
    this.replay = true,
    this.mid,
    this.sentAt,
    this.source,
    this.answerToPendingQuestion,
    this.attachments,
  });
  final String text;
  final DateTime? sentAt;

  /// The files the user sent with this row, as the host stored them
  /// (`[{blob_id, name, mime, size, kind, path}]`). Null when none.
  final List<Map<String, dynamic>>? attachments;

  /// Who wrote this row when the user did not (docs/WIRE_CONTRACT.md, "Typed
  /// source on synthetic rows"): `goal`, `schedule`, `job`, `mail`, ... Null
  /// for a prompt the user typed.
  final String? source;

  /// The pending question this row answers (`answer_to_pending_question`),
  /// when the user answered after the wait ran out.
  final String? answerToPendingQuestion;

  /// True when nobody typed this row: it renders as a chip.
  bool get isSynthetic => source != null;

  /// Always true: a user event exists only in a replay stream.
  final bool replay;

  /// The message-store row id of this turn — the replay cursor. See
  /// [AgentsRelayDelta.mid].
  final int? mid;
}

/// A runtime row with a typed source (docs/WIRE_CONTRACT.md, "Typed source
/// on synthetic rows"): the plan rules, a loaded skill, a settled subagent,
/// a goal wrap-up. Live while a run writes it, and replayed in order.
class AgentsRelayContext extends AgentsRelayInbound {
  const AgentsRelayContext({
    required this.source,
    required this.text,
    this.sessionKey,
    this.replay = false,
    this.mid,
    this.sentAt,
  });

  /// `goal`, `schedule`, `job`, `skill`, `mail`, `subagent`, `review`,
  /// `plan` (and `time`, which the host neither replays nor streams).
  final String source;
  final String text;
  final String? sessionKey;
  final bool replay;
  final int? mid;
  final DateTime? sentAt;

  /// Null when the frame names no source: there would be nothing to label.
  static AgentsRelayContext? fromPayload(Map<String, dynamic> payload) {
    final Object? source = payload['source'];
    if (source is! String || source.isEmpty) return null;
    final Object? text = payload['text'] ?? payload['content'];
    final Object? key = payload['session_key'];
    return AgentsRelayContext(
      source: source,
      text: text is String ? text : '',
      sessionKey: _nonEmptyString(key),
      replay: payload['replay'] == true,
      mid: relayWireInt(payload['mid']),
      sentAt: epochSecondsToDateTime(payload['created_at']),
    );
  }
}

/// A reasoning delta — the model's thinking, which is a separate channel from
/// the answer and is rendered separately (never folded into the reply text).
///
/// The host emits it live and in a replay (`{"type":"reasoning"}`, docs/
/// WIRE_CONTRACT.md; landed by session b5,
/// docs/notes/archived/2026-09-05-handover-reasoning-toolframes.md) whenever the model's reasoning effort is on.
class AgentsRelayReasoning extends AgentsRelayInbound {
  const AgentsRelayReasoning(
    this.text, {
    this.replay = false,
    this.mid,
    this.sentAt,
  });
  final String text;
  final DateTime? sentAt;

  /// True when this is a stored turn re-streamed by a replay, not the model
  /// thinking right now. Without it the adapter cannot tell the two apart and
  /// a replayed thought would render as a live one.
  final bool replay;

  /// The replay cursor of the row this came from, when the host sent one.
  final int? mid;
}

/// The executor reported an error.
class AgentsRelayRunError extends AgentsRelayInbound {
  const AgentsRelayRunError(
    this.message, {
    this.sessionKey,
    this.runId,
    this.retry,
  });
  final String message;

  /// The host keeps the task and runs it again by itself (wire
  /// `error.retry`, the shape of `heartbeat.retry`). The app then sends no
  /// copy of its own: the thread shows the paused line and waits for the
  /// host's run. Null on a host that gives up on the task.
  final AgentsHostRetry? retry;

  /// The thread whose run this error ended. A host that names none (an old
  /// one, or a refused control frame) ended no run the app can point at.
  final String? sessionKey;

  /// The run it ended, when the host said.
  final String? runId;
}

/// The raw context the executor sent to the model for one round, echoed back
/// only when the task was sent with `debug: true` (the developer "capture model
/// context" toggle). It is a developer aid: the thread keeps the latest one per
/// session so it can be copied to the clipboard, and it never renders in the
/// conversation. [payload] is the whole decoded event, so nothing is lost — the
/// named fields are the ones the copy button reads first.
class AgentsRelayDebugContext extends AgentsRelayInbound {
  const AgentsRelayDebugContext({
    required this.sessionKey,
    required this.payload,
    this.round,
  });

  /// The session the context belongs to — the same key the task was sent with.
  final String sessionKey;

  /// Which round of the run this context is for, when the host reported one.
  final int? round;

  /// The whole decoded `debug_context` payload (messages, stats, everything),
  /// kept verbatim so the copy button has the full picture.
  final Map<String, dynamic> payload;
}

/// The replayed `user.attachments`, entries that are maps only. Null when
/// the row has none.
List<Map<String, dynamic>>? _userAttachments(Object? raw) {
  if (raw is! List || raw.isEmpty) return null;
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[
    for (final Object? e in raw)
      if (e is Map) e.map((Object? k, Object? v) => MapEntry('$k', v)),
  ];
  return out.isEmpty ? null : out;
}

/// The run ledger: what a host run *did*, in the shapes the imported chat
/// renderer already knows how to draw.
///
/// Agents's transport speaks [AgentsRelayInbound]; chuk_chat's `MessageBubble`
/// speaks [ToolCall] and [ContentBlock]. The adapter
/// (`features/agents/thread/agents_chat_transport.dart`) turns the *text* channels into
/// `ChatStreamEvent`s; everything else — a tool that ran, a child agent, a file
/// the agent handed over, an approval the user answered — has no place in that
/// stream, because emitting it would mean emitting a `ToolCallsEvent`, and a
/// `ToolCallsEvent` is exactly what would wake the client-side tool loop back
/// up. So those events land here instead, keyed by session, and the fold
/// (`features/agents/thread/agents_tool_call_handler.dart`) hands the finished pile
/// to the renderer as `ToolLoopResult.toolCalls` / `.producedBlocks` when the
/// turn completes.
///
/// The ledger is a [ChangeNotifier] so the thread view can drive "this agent
/// is working" off it instead of re-deriving run state from the raw stream.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/automations/services/automation_ledger.dart';
import 'package:chuk_chat/features/agents/thread/agents_context_rows.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_cost.dart'; // F1: cost
import 'package:chuk_chat/features/agents/thread/agents_tool_row_info.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';

/// The renderer's shape of one host `tool` frame.
///
/// ONE mapping for both paths: the live ledger ([AgentsRunLedger.recordTool])
/// and the replay loader call this, so a frame draws the same card whether it
/// arrived during the run or came back from the host's transcript (beads
/// cowork-b45 / cowork-al2, docs/WIRE_CONTRACT.md "Tool events and
/// timestamps"). The host's clock is used when the frame carries it; [now]
/// (default [DateTime.now]) stands in on an old host.
ToolCall toolCallFromRelay(AgentsRelayTool event, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  final arguments = <String, dynamic>{
    if (event.argumentMap != null)
      ...event.argumentMap!
    else if (event.arguments != null && event.arguments!.isNotEmpty)
      'command': event.arguments,
    if (event.exitCode != null) 'exit_code': event.exitCode,
  };
  // The model's label for the call, when the host sent it at the top level
  // only (`description`, research item 40).
  final Object? description = event.raw['description'];
  if (description is String &&
      description.trim().isNotEmpty &&
      arguments['description'] == null) {
    arguments['description'] = description.trim();
  }
  // `+a -r` of a file edit: the `ui` block is live only, so the counts are
  // kept on the call.
  final diff = toolUiDiffStat(event.raw['ui']);
  if (diff != null) {
    arguments[kToolDiffAddedKey] = diff.added;
    arguments[kToolDiffRemovedKey] = diff.removed;
  }
  final startedAt = event.startedAt ?? clock;
  final duration = event.duration;
  final completedAt =
      event.completedAt ?? (duration != null ? startedAt.add(duration) : clock);
  final call = ToolCall(
    id: event.callId,
    name: event.name,
    arguments: arguments,
    status: event.failed ? ToolCallStatus.error : ToolCallStatus.completed,
    result: event.detail ?? event.result,
    startedAt: startedAt,
  );
  call.completedAt = completedAt;
  return call;
}

/// How a run ended, once it is over.
///
/// The thread needs to tell "stopped" from "still thinking" and from "it
/// answered" — a run that ends with nothing to show must still say so
/// (bead cowork-gnr8). [answered] is the ordinary end; the other three are the
/// ends that leave the thread empty.
enum AgentsRunOutcome {
  /// The host sent a terminal and it carried an answer.
  answered,

  /// The user's stop, the ESTOP file, or the host's wall-clock guard.
  stopped,

  /// An error terminal, or a transport that failed under the run.
  failed,

  /// No terminal ever came and the run went quiet: the app lost it.
  lost,

  /// The task frame never reached the host. There is no run to lose: the app
  /// sent it, got no `task_ack`, no heartbeat and no run, and re-sent it until
  /// it ran out of attempts. This is the only outcome that means "nothing at
  /// all happened", and the user has to be told so instead of watching the
  /// typing dots for ever.
  notDelivered,
}

/// The calm line for a message that has not gone out yet.
const String kAgentsNotSentNotice =
    'Not sent yet. The app sends it again on its own when your Sidekicks '
    'answer.';

/// The line of a run whose connection dropped while it ran. The run goes on
/// on the computer; the reconnect's replay brings its answer back.
const String kAgentsConnectionDroppedNotice =
    'The connection to your Sidekicks dropped. The answer comes back when '
    'they are reachable again.';

/// The reason of a run that never started because the message waits in the
/// outbox: the link was down when it was sent. It is not a failure. The
/// stream already said, in calm words, that the app sends it on its own, so
/// the thread writes no second line for it.
const String kAgentsQueuedReason = 'queued';

/// What a run terminal means for the thread, from the two fields that say it.
///
/// A terminal that carries an answer is an answer whatever its reason says; one
/// that carries none is a stop (`estop` / `interrupted` / `timeout`, see
/// [AgentsRelayDone.wasStopped]) or a failure, and either way the thread has to
/// say so instead of leaving the reader with the working dots.
AgentsRunOutcome agentsRunOutcomeFor({String? reason, String? finalAnswer}) {
  if (finalAnswer != null && finalAnswer.trim().isNotEmpty) {
    return AgentsRunOutcome.answered;
  }
  if (reason == kAgentsQueuedReason) return AgentsRunOutcome.notDelivered;
  if (reason == 'estop' || reason == 'interrupted' || reason == 'timeout') {
    return AgentsRunOutcome.stopped;
  }
  // A terminal that says the run finished IS the run finishing, even with an
  // empty answer field: the answer was streamed, or there was nothing to say.
  // `lost` is reserved for a run that produced no terminal at all.
  if (reason == null || reason == 'finished') return AgentsRunOutcome.answered;
  // A message steered into a running run (docs/WIRE_CONTRACT.md,
  // "Steering"): that run's own terminal says how it ended. This one is no
  // failure and writes no line of its own.
  if (reason == kAgentsSteeredReason) return AgentsRunOutcome.answered;
  return AgentsRunOutcome.failed;
}

/// `done.reason` of a message the host steered into the run that was
/// already working (docs/WIRE_CONTRACT.md, "Steering"). Live, the `done`
/// carries the reason of that run and `steered_into`; this word comes back
/// only on a resent `done` (`resent: true`).
const String kAgentsSteeredReason = 'steered';

/// The one quiet line a run that produced nothing leaves in the thread. Null
/// for a run that answered — that one speaks for itself.
///
/// ONE wording for both paths, like every other live/replay mapping in this
/// file: the live thread writes it when the terminal lands, and the replay
/// loader writes it when the same run comes back from the host's transcript.
///
/// [error] is the host's own reason for a failed run ("Your credits are used
/// up ...", "This model is not available right now ..."): when it came, the
/// line is that reason, so the thread and the roster preview say what went
/// wrong instead of a generic "failed" (CHAT-84).
///
/// [reason] is the run's `done.reason`: a host that restarted or was shut
/// down under the run says so in its own line (#116). [inputReturned] is
/// `done.input_returned` (#107): a stopped or failed run that kept the
/// user's message says that the message goes with the next one.
String? agentsRunEndNotice(
  AgentsRunOutcome outcome, {
  String? error,
  String? reason,
  bool inputReturned = false,
}) {
  final String? line = _runEndLine(outcome, error: error, reason: reason);
  if (line == null) return null;
  if (inputReturned &&
      (outcome == AgentsRunOutcome.stopped ||
          outcome == AgentsRunOutcome.failed)) {
    return '$line$kAgentsInputReturnedNotice';
  }
  return line;
}

String? _runEndLine(AgentsRunOutcome outcome, {String? error, String? reason}) {
  if (outcome == AgentsRunOutcome.answered ||
      outcome == AgentsRunOutcome.notDelivered) {
    return _plainRunEndNotice(outcome);
  }
  if (reason == kAgentsHostRestartedReason) return kAgentsHostRestartedNotice;
  if (reason == kAgentsHostShutdownReason) return kAgentsHostShutdownNotice;
  final String text = (error ?? '').trim();
  if (outcome == AgentsRunOutcome.failed && text.isNotEmpty) {
    return _clipNotice(text);
  }
  return _plainRunEndNotice(outcome);
}

/// `done.reason` of a run that was in flight when the host process
/// restarted (#116). A replayed, failed run with no error text.
const String kAgentsHostRestartedReason = 'host_restarted';

/// `done.reason` of a run that was in flight when the host was stopped.
const String kAgentsHostShutdownReason = 'host_shutdown';

/// The line of a run the host's restart ended.
const String kAgentsHostRestartedNotice =
    'Your computer restarted the Sidekicks host while this ran. No answer '
    'was written.';

/// The line of a run the host's shutdown ended.
const String kAgentsHostShutdownNotice =
    'The Sidekicks host was shut down while this ran. No answer was written.';

/// Added to the end line of a stopped or failed run that kept the user's
/// message (`done.input_returned`, #107).
const String kAgentsInputReturnedNotice =
    ' Your message is kept and goes with your next one.';

String? _plainRunEndNotice(AgentsRunOutcome outcome) => switch (outcome) {
  AgentsRunOutcome.answered => null,
  AgentsRunOutcome.stopped => 'Stopped. No answer was written.',
  AgentsRunOutcome.failed => 'This run failed. No answer was written.',
  AgentsRunOutcome.lost => 'Lost this run. No answer came back.',
  AgentsRunOutcome.notDelivered => kAgentsNotSentNotice,
};

String _clipNotice(String text) =>
    text.length <= 300 ? text : '${text.substring(0, 299)}…';

/// The row key that marks an answer row written by the app as a run's end
/// notice ([agentsRunEndNotice]). The thread draws such a row as one quiet
/// status line, not as an answer bubble (CHAT-68).
const String kAgentsNoticeKey = 'agentsNotice';

/// Whether [row] is a run's end notice: marked by [kAgentsNoticeKey], or, for
/// rows written before the mark, an `interrupted` row whose text is exactly
/// one of the app's own notices.
bool isAgentsRunNoticeRow(Map<String, String> row) {
  if (row[kAgentsNoticeKey] == '1') return true;
  if (row['status'] != 'interrupted') return false;
  final String text = (row['text'] ?? '').trim();
  if (text.isEmpty) return false;
  for (final AgentsRunOutcome outcome in AgentsRunOutcome.values) {
    if (agentsRunEndNotice(outcome) == text) return true;
  }
  return false;
}

/// The kind of the newest frame that folded into a run: what the agent
/// was doing the last time it said anything. The live status line reads it
/// (`agents_turn_phase.dart`), so a run that wrote a line and then went into a
/// long tool does not keep saying "Writing".
enum AgentsRunSignal {
  /// Nothing has arrived yet.
  none,

  /// Answer tokens.
  writing,

  /// Model reasoning.
  thinking,

  /// A tool line, a child agent, a file or an approval.
  tool,
}

/// Everything one run produced, in renderer shapes.
class AgentsRun {
  /// The host's reason when the run failed (CHAT-84), for the end notice.
  String? error;

  /// The host kept the user's message for the next one (`done.input_returned`,
  /// #107), for the end notice.
  bool inputReturned = false;

  /// This run's one quiet end line ([agentsRunEndNotice]), or null.
  String? get endNotice {
    final AgentsRunOutcome? ended = outcome;
    if (ended == null) return null;
    return agentsRunEndNotice(
      ended,
      error: error,
      reason: reason,
      inputReturned: inputReturned,
    );
  }

  AgentsRun(this.sessionKey);

  /// The executor session (thread) this run belongs to.
  final String sessionKey;

  /// Tool calls in the order the host reported them, including the synthetic
  /// `subagent` and `ask_user` ones.
  final List<ToolCall> toolCalls = <ToolCall>[];

  /// Side-effect blocks — today only `sandboxArtifact`, one per relayed file.
  final List<ContentBlock> blocks = <ContentBlock>[];

  /// The model's own thinking, accumulated across the run.
  final StringBuffer _modelReasoningBuffer = StringBuffer();
  String get modelReasoning => _modelReasoningBuffer.toString();
  set modelReasoning(String value) {
    _modelReasoningBuffer
      ..clear()
      ..write(value);
  }

  /// What the run has shown in the chat so far, one entry per message, in
  /// order: each finished pass of the answer and each note the agent sent
  /// while it worked (`send_message`). The live stream writes them all into
  /// one text; these entries tell the bubble where one message ends, so it
  /// draws each as its own bubble (CHAT-287).
  final List<String> liveMessages = <String>[];

  /// The final answer the host reported on `done`, when it sent one.
  String? finalAnswer;

  /// Why the run ended, as the host said it (`finished`, `estop`, …).
  String? reason;

  int? iterations;
  int? tokensSpent;

  // ── F1: approvals + cost ──
  /// What the run cost, from the live `done`. Also on [toolCalls] as the
  /// answer's [kAgentsRunMetaTool] call, which is what the thread keeps.
  AgentsRunCost? cost;
  // ── end F1 ──

  /// The host's id for this run, echoed back with `run_ack`.
  String? runId;

  /// The latest `debug_context` payload for this session, for the copy button.
  Map<String, dynamic>? debugContext;

  /// True between [AgentsRunLedger.begin] and [AgentsRunLedger.finish].
  bool running = false;

  /// True while a chat stream ([AgentsChatTransport]) is open on this run.
  /// That stream ends the run itself when the host's idle header comes: it
  /// reads the run's answer out of the replay that follows the header
  /// (CHAT-122). [AgentsRunLedger.reconcileIdle] leaves such a run alone.
  bool streamOpen = false;

  /// A host running header confirmed this turn; distinguishes it from a newly
  /// submitted local request racing an older replay's idle header.
  bool hostObserved = false;

  /// When the run started, for an elapsed readout. The host's clock once a
  /// `run_state` or a `done` carried it, else this client's.
  DateTime startedAt = DateTime.now();

  /// When the host said the run ended (`done.finished_at`). Null while it
  /// runs, and on an old host.
  DateTime? finishedAt;

  /// The run's length as the host measured it, when it sent both clocks.
  Duration? get workedFor {
    final finished = finishedAt;
    if (finished == null || !hostStamped) return null;
    final elapsed = finished.difference(startedAt);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  /// True once [startedAt] is the host's clock, not this client's.
  bool hostStamped = false;

  /// The message rows of this run (`done.first_mid` / `last_mid`).
  int? firstMid;
  int? lastMid;

  /// The prompt the host says an already-in-flight run is working on, learned
  /// from a `run_state` header. Null for a run this client started itself.
  String? detachedPrompt;

  /// How this run ended. Null while it runs.
  AgentsRunOutcome? outcome;

  /// When the user pressed Stop and the frame went out. The terminal is
  /// expected; until it lands the thread already knows the run is on its way
  /// out. Null while nobody asked.
  DateTime? stopRequestedAt;

  /// True once the user's stop for this run is on the wire.
  bool get stopRequested => stopRequestedAt != null;

  /// When the app last asked the host what happened to a silent run. Cleared
  /// by any sign of life; [AgentsRunLedger.ceilingGrace] after it, with still
  /// nothing, the run counts as lost.
  DateTime? probedAt;

  /// The last time this run produced anything at all — a token, a tool event,
  /// a child agent, a host header. The ceiling is measured from here, so a run
  /// that keeps working is never declared lost.
  DateTime lastActivity = DateTime.now();

  /// Anything at all arrived for this run — a token, a tool event, a child
  /// agent. A run that produced something left a visible trace in the thread,
  /// so it needs no line of its own even when it ended badly.
  bool producedOutput = false;

  /// The app's `task_id` for the send this run was started by, once that send
  /// recorded it ([AgentsRunLedger.taskSent]). Null for a run this client
  /// did not start — one adopted from a `run_state` header — and for a send
  /// that carried no id, and the pre-run rule below leaves both alone.
  String? taskId;

  /// When the newest attempt of [taskId] went to the socket. The pre-run
  /// window is measured from here, NOT from [startedAt]: a re-send restarts
  /// the wait for the ack it is asking for.
  DateTime? taskSentAt;

  /// How many re-sends the pre-run window has asked for. Counted HERE and
  /// nowhere else: [AgentsRunLedger.taskSent] only restarts the window, or the
  /// sweep and the re-send it triggers would each count the same attempt and
  /// the run would be given up on after one try instead of three.
  int taskWaits = 0;

  /// The host answered `task_ack` with `accepted` or `duplicate`: it holds the
  /// task. From here on the run is the host's problem and the ordinary
  /// [AgentsRunLedger.ceiling] is what watches it.
  bool taskAcknowledged = false;

  /// A `heartbeat` arrived for this run. Proof the host is working on it even
  /// though it has produced no output yet, so the pre-run rule stands down.
  bool sawHeartbeat = false;

  /// The newest frame kind that folded into this run, and when it came.
  AgentsRunSignal lastSignal = AgentsRunSignal.none;
  DateTime? lastSignalAt;

  /// What the host last said the run is doing (`heartbeat.phase`): `queued`,
  /// `preparing`, `model`, `tool` or `waiting_user`. Null from a host that
  /// sends no phase. [hostPhaseTool] names the tool for `tool`.
  String? hostPhase;
  String? hostPhaseTool;
  DateTime? hostPhaseAt;

  /// While [hostPhase] is `retrying`: the host's wait before the next model
  /// call (`heartbeat.retry`), as of [hostPhaseAt].
  AgentsHostRetry? hostRetry;

  /// The run is blocked on the user: an approval, a secret request or a
  /// browser takeover is open in the thread. Set by the thread view, which
  /// owns those cards.
  bool waitingForUser = false;

  /// True while nothing has positively shown that the host has this task: no
  /// ack, no heartbeat, no host header, no output. This is the state the
  /// pre-run rule acts on — never a bare timer on the spinner, because a
  /// spinner is also what a perfectly healthy prefill looks like.
  bool get taskUnproven =>
      taskId != null &&
      !taskAcknowledged &&
      !sawHeartbeat &&
      !hostObserved &&
      !producedOutput;

  /// True once the run is over and it left the thread with nothing: the reader
  /// has to be told what happened instead of watching the dots for ever.
  bool get endedWithoutAnswer =>
      !running &&
      outcome != null &&
      outcome != AgentsRunOutcome.answered &&
      !producedOutput &&
      (finalAnswer == null || finalAnswer!.trim().isEmpty);
}

/// Process-wide ledger of host runs, keyed by session key.
/// The renderer's shape of one child agent, live or replayed — ONE mapping
/// (bead cowork-266). [existing] is the card already open for this
/// `subagent_id` (the ledger keeps one per child); null opens a new one.
/// Terminal states close the card: `succeeded` completes it, `failed` /
/// `cancelled` mark it as an error, and the outcome text is the error, else
/// the result, else the state itself.
ToolCall subagentCallFromRelay(
  ToolCall? existing, {
  required String subagentId,
  required String title,
  required String state,
  String? result,
  String? error,
  DateTime? now,
}) {
  final call =
      existing ??
      ToolCall(
        name: 'subagent',
        arguments: <String, dynamic>{
          'subagent_id': subagentId,
          if (title.isNotEmpty) 'title': title,
        },
        status: ToolCallStatus.running,
      );
  call.arguments['state'] = state;
  final terminal =
      state == 'succeeded' || state == 'failed' || state == 'cancelled';
  if (terminal) {
    call.status = state == 'succeeded'
        ? ToolCallStatus.completed
        : ToolCallStatus.error;
    call.result = error ?? result ?? state;
    call.completedAt = now ?? DateTime.now();
  } else {
    call.result = result;
  }
  return call;
}

/// The renderer's shape of one relayed file, once its bytes are in the local
/// blob store at [storagePath] — ONE mapping for the live ledger and the
/// replay loader (bead cowork-266).
ContentBlock artifactBlockFromFile(String storagePath, AgentsRelayFile file) {
  return ContentBlock.sandboxArtifact(
    SandboxArtifactPayload(
      storagePath: storagePath,
      filename: file.name,
      mime: file.mimeType,
      sizeBytes: file.bytes?.length ?? file.declaredSize ?? 0,
      document: file.document,
    ),
  );
}

/// The renderer's shape of a here.now publish approval, as a completed
/// `ask_user` tool call — ONE mapping for both paths (bead cowork-266).
///
/// An OPEN request carries its two options under `arguments['options']`,
/// which is where the imported `AskUserCard` reads them from: that is what
/// makes the card tappable. A request whose outcome is known (a replayed row
/// with `decision`, or one the run outlived) keeps the options under
/// `offered_options` instead and records `decision` / `decision_reason`, so
/// the same card shows what happened and offers nothing to press.
ToolCall approvalCallFromRelay(
  AgentsRelayApprovalRequest request, {
  bool decided = false,
  DateTime? now,
}) {
  if (request.isTakeover) {
    return takeoverCallFromRelay(request, decided: decided, now: now);
  }
  // F1: approvals + cost. A card the host named its answers for.
  if (request.hasOptions) {
    return actionApprovalCallFromRelay(request, decided: decided, now: now);
  }
  final question = request.name.isEmpty
      ? 'Publish to the web?'
      : 'Publish "${request.name}" to the web?';
  const options = <String>['Publish', 'Deny'];
  final settled = decided || request.isDecided;
  final payload = <String, dynamic>{
    'question': question,
    if (!settled) 'options': options,
    if (settled) 'offered_options': options,
    'approvalId': request.approvalId,
    if (settled)
      'decision': request.isApproved
          ? 'Publish'
          : (request.isDecided ? 'Deny' : 'Expired'),
    if (request.decisionReason != null)
      'decision_reason': request.decisionReason,
  };
  return ToolCall(
    name: 'ask_user',
    arguments: <String, dynamic>{
      ...payload,
      'action': request.action,
      'path': request.path,
      'file_count': request.fileCount,
      'total_bytes': request.totalBytes,
      'public': request.public,
    },
    status: ToolCallStatus.completed,
    result: jsonEncode(payload),
  )..completedAt = now ?? DateTime.now();
}

/// The transcript line of a browser takeover (`approval_request` with
/// action `browser_takeover`) — ONE mapping for the live ledger and the
/// replay loader, like every other approval.
///
/// Unlike a publish, the options are never tappable in the transcript: the
/// answer belongs to the standing card above the chat while the run waits,
/// and once the run is over there is nothing left to answer. So the options
/// always ride under `offered_options`, and `decision` records what happened
/// once it is known (`Done`, `Skipped` or `Expired`).
ToolCall takeoverCallFromRelay(
  AgentsRelayApprovalRequest request, {
  bool decided = false,
  DateTime? now,
}) {
  final String? site = request.site;
  final String question = site == null
      ? 'Needs you in the browser'
      : 'Needs you in the browser on $site';
  const options = <String>['Done', 'Skip'];
  final bool settled = decided || request.isDecided;
  final payload = <String, dynamic>{
    'question': question,
    'offered_options': options,
    'approvalId': request.approvalId,
    'kind': request.takeoverKind ?? 'other',
    'site': ?site,
    if (request.reason != null) 'reason': request.reason,
    if (settled)
      'decision': request.isApproved
          ? 'Done'
          : (request.isDecided ? 'Skipped' : 'Expired'),
    if (request.decisionReason != null)
      'decision_reason': request.decisionReason,
  };
  return ToolCall(
    name: 'ask_user',
    // The page URL is never kept here: it can carry an OAuth code or a
    // magic-link token, and the arguments are stored with the chat and
    // exported by "Copy full chat". The site (a host name) is enough.
    arguments: <String, dynamic>{...payload, 'action': request.action},
    status: ToolCallStatus.completed,
    result: jsonEncode(payload),
  )..completedAt = now ?? DateTime.now();
}

// ── F1: approvals + cost ──
/// The transcript line of a per-action approval (docs/WIRE_CONTRACT.md,
/// "Per-action approvals"), and of a publish from a host that names the
/// answers. ONE mapping for the live ledger and the replay loader.
///
/// Like a takeover, the options are never tappable here: the answer belongs
/// to the card at the end of the thread while the run waits, and once the run
/// is over there is nothing left to answer. `decision` records what the
/// answer covered once it is known ([approvalDecisionLabel]).
ToolCall actionApprovalCallFromRelay(
  AgentsRelayApprovalRequest request, {
  bool decided = false,
  DateTime? now,
}) {
  final bool settled = decided || request.isDecided;
  final payload = <String, dynamic>{
    'question': request.summary ?? 'Allow this action?',
    'offered_options': <String>[
      for (final String option in request.options)
        approvalOptionLabel(option, site: request.site),
    ],
    'approvalId': request.approvalId,
    'action_class': ?request.actionClass,
    'tool': ?request.tool,
    'site': ?request.site,
    if (settled)
      'decision': request.isDecided
          ? approvalDecisionLabel(
              approved: request.isApproved,
              scope: request.decisionScope,
              site: request.site,
            )
          : 'Expired',
    if (request.decisionScope != null) 'decision_scope': request.decisionScope,
    if (request.decisionReason != null)
      'decision_reason': request.decisionReason,
  };
  return ToolCall(
    name: 'ask_user',
    // The details stay out of the stored line: a mail preview or connector
    // arguments are the user's data, and the line is exported by "Copy full
    // chat". The summary already says what was asked.
    arguments: <String, dynamic>{...payload, 'action': request.action},
    status: ToolCallStatus.completed,
    result: jsonEncode(payload),
  )..completedAt = now ?? DateTime.now();
}

/// The transcript's word for one offered answer. The card itself names the
/// agent; the stored line does not, so a rename never makes it wrong.
String approvalOptionLabel(String option, {String? site}) => switch (option) {
  AgentsRelayApprovalRequest.scopeOnce => 'Allow once',
  AgentsRelayApprovalRequest.scopeAlwaysAgent => 'Always for this agent',
  AgentsRelayApprovalRequest.scopeAlwaysSite =>
    site == null ? 'Always on this site' : 'Always on $site',
  AgentsRelayApprovalRequest.scopeDeny => 'Deny',
  _ => option,
};

/// What an answer covered, for the transcript line.
String approvalDecisionLabel({
  required bool approved,
  String? scope,
  String? site,
}) {
  if (!approved || scope == AgentsRelayApprovalRequest.scopeDeny) {
    return 'Denied';
  }
  return switch (scope) {
    AgentsRelayApprovalRequest.scopeAlwaysAgent =>
      'Allowed always for this agent',
    AgentsRelayApprovalRequest.scopeAlwaysSite =>
      site == null ? 'Allowed always on this site' : 'Allowed always on $site',
    _ => 'Allowed once',
  };
}
// ── end F1 ──

/// The ledger entry of a "side send" to [sessionKey] (CHAT-80): a message
/// the user sent while the agent still works. The host answers it next to the
/// running work; both runs are live at once, each under its own entry.
String agentsSideLedgerKey(String sessionKey) => '$sessionKey#side';

class AgentsRunLedger extends ChangeNotifier {
  AgentsRunLedger._();

  static final AgentsRunLedger instance = AgentsRunLedger._();

  final Map<String, AgentsRun> _runs = <String, AgentsRun>{};

  /// Subagent id -> the [ToolCall] standing in for it, keyed
  /// `"<sessionKey>\u0000<subagentId>"` so two threads cannot collide.
  final Map<String, ToolCall> _subagentCalls = <String, ToolCall>{};

  /// One transcript line per automation id, like a child agent's
  /// (docs/WIRE_CONTRACT.md, "Automations").
  final Map<String, ToolCall> _automationCalls = <String, ToolCall>{};

  /// How long a run may produce nothing before the app asks the host what
  /// happened to it. Tool frames only arrive when a command FINISHES, so this
  /// has to be longer than an ordinary command, not shorter.
  static Duration ceiling = const Duration(minutes: 3);

  /// How long the host then has to say "still running" before the run counts
  /// as lost. The probe is a replay request, which the host answers with a
  /// `run_state` header within a round trip.
  static Duration ceilingGrace = const Duration(seconds: 30);

  /// How long a stop may stay unanswered before the run is ended anyway. The
  /// executor acks a stop before it fires it, so the terminal is usually here
  /// within a second; the thread must not keep spinning if it is not.
  static Duration stopGrace = const Duration(seconds: 10);

  /// Where a relayed file's bytes are written before the block that points at
  /// them exists — ONE writer for the live ledger and the replay loader. The
  /// default is the local blob store: a relayed host file never goes to the
  /// Supabase bucket, signed in or not. A seam so tests can observe writes.
  static Future<String> Function(Uint8List bytes) storeFileBytes =
      ImageStorageService.uploadLocalBlob;

  /// A run this client started that the host has not confirmed yet is left
  /// alone by an idle `run_state` header for this long — the header may have
  /// been computed before the task reached the host (see [reconcileIdle]).
  static Duration idleHeaderGrace = const Duration(seconds: 10);

  /// The pre-run window: how long a task may sit with NO `task_ack`, NO
  /// heartbeat and NO run before the app sends it again.
  ///
  /// Much shorter and much sharper than [ceiling], because it watches a
  /// different thing. [ceiling] watches a run the host has confirmed, where
  /// silence is ordinary — a model reading a long prompt or a shell command
  /// that takes minutes sends nothing while it works. This watches the gap
  /// BEFORE any of that, where the host owes an answer within one round trip:
  /// an ack, or a heartbeat, or the run's first frame. Eight seconds is a slow
  /// mobile round trip several times over, and it is still short enough that
  /// the user has not yet given up on the typing dots.
  static Duration taskAckCeiling = const Duration(seconds: 8);

  /// How often one task may go to a socket before the thread reports it as a
  /// failed send. Kept the same as `AgentsPendingTasks.maxAttempts`, which is
  /// what actually stops the re-sends; this is the ledger's own guard for a
  /// run whose record is already gone.
  static const int maxTaskAttempts = 3;

  /// Called when a task has gone unproven for [taskAckCeiling]. The thread
  /// view hangs the re-send here, the same way it hangs the silence probe on
  /// [onRunSilent]: the ledger owns no socket and no timer of its own.
  void Function(String sessionKey)? onTaskUnacknowledged;

  /// Called when the re-send got no answer either. The socket says it is
  /// paired, so the session behind it is the suspect: the thread view drops
  /// the socket, and the reconnect that follows sends the task again on a
  /// new session. When nobody listens, the task is simply sent again.
  void Function(String sessionKey)? onLinkSuspect;

  /// How long a link refresh may take before the pre-run window counts
  /// again: a new dial, a new handshake and the re-send.
  static Duration linkRefreshGrace = const Duration(seconds: 12);

  /// Called when a run has produced nothing for [ceiling]. The thread view
  /// hangs the probe here: it asks the host for a fresh `run_state`, which
  /// either revives the run or reconciles it away.
  void Function(String sessionKey)? onRunSilent;

  /// The ceiling, applied. Called from the thread view's existing watchdog
  /// tick — the ledger owns no timer of its own, because a process-wide
  /// singleton that arms one would keep firing long after the thread that
  /// cared about the run was gone.
  ///
  /// Three steps, in order:
  ///  * a stop whose terminal never came ends the run once [stopGrace] passed;
  ///  * a run that has produced nothing for [ceiling] is asked about ONCE
  ///    (a long command sends no frame while it works, so the host's answer,
  ///    not the silence, is what decides);
  ///  * a run still silent [ceilingGrace] after that is declared lost.
  void sweep({DateTime? now}) {
    final clock = now ?? DateTime.now();
    for (final run in _runs.values.toList(growable: false)) {
      if (!run.running) continue;
      final stoppedAt = run.stopRequestedAt;
      if (stoppedAt != null && clock.difference(stoppedAt) >= stopGrace) {
        _endWithoutAnswer(run.sessionKey, AgentsRunOutcome.stopped);
        continue;
      }
      // Before the run ceiling: a task the host has not acknowledged at all is
      // not a silent run, it is a frame that may never have arrived.
      if (_sweepUnproven(run, clock)) continue;
      final silent = clock.difference(run.lastActivity);
      if (run.probedAt != null) {
        if (clock.difference(run.probedAt!) >= ceilingGrace) {
          _endWithoutAnswer(run.sessionKey, AgentsRunOutcome.lost);
        }
        continue;
      }
      if (silent >= ceiling) {
        run.probedAt = clock;
        onRunSilent?.call(run.sessionKey);
      }
    }
  }

  /// The pre-run window, applied to one run. Returns true when this run has
  /// been dealt with and the ordinary ceiling must not also look at it.
  ///
  /// A re-send is asked for, not done here: the ledger has no socket. When the
  /// attempts are used up the run ends as [AgentsRunOutcome.notDelivered], so
  /// the thread says the message did not arrive instead of animating for ever.
  bool _sweepUnproven(AgentsRun run, DateTime clock) {
    if (!run.taskUnproven) return false;
    final sentAt = run.taskSentAt;
    if (sentAt == null) return false;
    if (clock.difference(sentAt) < taskAckCeiling) return false;
    // The first send is the first of [maxTaskAttempts], so the window may ask
    // for one fewer re-send than that before it gives up.
    if (run.taskWaits >= maxTaskAttempts - 1) {
      _endWithoutAnswer(run.sessionKey, AgentsRunOutcome.notDelivered);
      return true;
    }
    // Count the wait here and restart the window, so a watchdog that ticks
    // every second asks for ONE re-send and then waits for its answer.
    run.taskWaits += 1;
    run.taskSentAt = clock;
    final suspect = onLinkSuspect;
    if (run.taskWaits >= 2 && suspect != null) {
      // Two sends on this socket and no answer to either: a third on the
      // same session would get the same silence.
      run.taskSentAt = clock.add(linkRefreshGrace);
      suspect(run.sessionKey);
      return true;
    }
    onTaskUnacknowledged?.call(run.sessionKey);
    return true;
  }

  /// A task frame for [sessionKey] has been handed to the socket.
  ///
  /// Called for the first send and for every re-send of the same [taskId], so
  /// the pre-run window is measured from the newest attempt. It does NOT count
  /// the attempt: the window counts its own waits, and counting in both places
  /// would use the budget up in a third of the time.
  void taskSent(String sessionKey, String taskId, {DateTime? at}) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    if (run.taskId != taskId) {
      // A different send: this is a fresh wait, not another attempt.
      run
        ..taskId = taskId
        ..taskWaits = 0
        ..taskAcknowledged = false;
    }
    run.taskSentAt = at ?? DateTime.now();
  }

  /// The host holds the task (`task_ack` with `accepted` or `duplicate`).
  ///
  /// The wait is over whatever happens next: from here the run is watched by
  /// [ceiling] like any other. A `duplicate` lands here too and deliberately
  /// changes nothing else — the answer is coming from the first attempt, and
  /// painting anything for it would give the thread a second bubble.
  void taskAcknowledged(String sessionKey, {String? taskId, String? runId}) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    if (taskId != null && run.taskId != null && run.taskId != taskId) return;
    run
      ..taskAcknowledged = true
      ..lastActivity = DateTime.now()
      ..probedAt = null;
    if (runId != null && runId.isNotEmpty) run.runId = runId;
    notifyListeners();
  }

  /// The host refused the task (`task_ack` with `rejected`). There is no run
  /// and there never will be one for this attempt, so the thread stops
  /// pretending: the spinner goes, and the turn says the send failed.
  void taskRejected(String sessionKey, {String? reason}) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    run.reason = reason;
    _endWithoutAnswer(sessionKey, AgentsRunOutcome.notDelivered);
  }

  /// The run for [sessionKey], if one is on record.
  AgentsRun? runFor(String sessionKey) => _runs[sessionKey];

  /// True while a run for [sessionKey] is in flight.
  bool isRunning(String sessionKey) => _runs[sessionKey]?.running ?? false;

  /// Every session with a run in flight.
  Iterable<String> get runningSessions =>
      _runs.entries.where((e) => e.value.running).map((e) => e.key);

  /// Starts a fresh run for [sessionKey], discarding whatever the previous one
  /// left behind. One run at a time per session: the executor serves a thread's
  /// tasks in order, so a `begin` is always a new turn.
  AgentsRun begin(String sessionKey) {
    _subagentCalls.removeWhere((key, _) => key.startsWith('$sessionKey\u0000'));
    _automationCalls.removeWhere(
      (key, _) => key.startsWith('$sessionKey\u0000'),
    );
    final previous = _runs[sessionKey];
    final run = AgentsRun(sessionKey)..running = true;
    // A debug context outlives the run it came from: the copy button wants the
    // latest one for the thread, whichever turn produced it.
    run.debugContext = previous?.debugContext;
    _runs[sessionKey] = run;
    notifyListeners();
    return run;
  }

  /// Records that something happened in [sessionKey]'s run, so the ceiling
  /// starts again. Every frame that proves the run is alive lands here.
  ///
  /// The adapter calls it for every answer token, so it also records that the
  /// agent is writing. A host header that only says "still running" goes
  /// through [_keepAlive] instead, which claims no phase.
  void touch(String sessionKey) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    _keepAlive(run);
    _signal(run, AgentsRunSignal.writing);
  }

  void _keepAlive(AgentsRun run) {
    run
      ..lastActivity = DateTime.now()
      ..producedOutput = true
      ..probedAt = null;
  }

  /// Records the kind of the newest frame. Notifies only when the kind
  /// changes, so a stream of tokens does not rebuild the thread per token.
  void _signal(AgentsRun run, AgentsRunSignal signal) {
    final bool changed = run.lastSignal != signal;
    run
      ..lastSignal = signal
      ..lastSignalAt = DateTime.now();
    if (changed) notifyListeners();
  }

  /// The host said what the run is doing (`heartbeat.phase`). Notifies when
  /// the phase or its tool changed, so the status line moves at once.
  void hostPhase(
    String sessionKey, {
    String? phase,
    String? tool,
    AgentsHostRetry? retry,
  }) {
    final run = _runs[sessionKey];
    if (run == null || !run.running || phase == null || phase.isEmpty) return;
    final AgentsHostRetry? wait = phase == 'retrying' ? retry : null;
    // Every retry beat carries a smaller wait: the line counts down with it.
    final bool changed =
        run.hostPhase != phase ||
        run.hostPhaseTool != tool ||
        run.hostRetry != wait;
    run
      ..hostPhase = phase
      ..hostPhaseTool = tool
      ..hostRetry = wait
      ..hostPhaseAt = DateTime.now();
    if (changed) notifyListeners();
  }

  /// The thread view opened or closed a card the run waits on.
  void setWaitingForUser(String sessionKey, bool waiting) {
    final run = _runs[sessionKey];
    if (run == null || run.waitingForUser == waiting) return;
    run.waitingForUser = waiting;
    notifyListeners();
  }

  /// The host says the run is still running, and nothing else.
  ///
  /// Separate from [touch] on purpose: a heartbeat restarts the ceiling, but it
  /// is NOT output. [AgentsRun.producedOutput] decides whether a run that ended
  /// badly needs a line of its own in the thread, and a run whose only frames
  /// were heartbeats left the reader nothing — so it still needs that line.
  void heartbeat(String sessionKey) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    // The first one moves the status line from "Sending" to "Preparing" at
    // once; the later ones change nothing anybody can see.
    final bool first = !run.sawHeartbeat;
    run
      // A heartbeat also proves the task ARRIVED, which is what the pre-run
      // window is waiting to learn. An old host that sends heartbeats but no
      // `task_ack` is therefore never re-sent to.
      ..sawHeartbeat = true
      ..lastActivity = DateTime.now()
      ..probedAt = null;
    if (first) notifyListeners();
  }

  /// The user pressed Stop and the frame went out. The terminal that follows
  /// is what really ends the run; this only makes sure the thread stops
  /// animating even when that terminal never arrives.
  void stopRequested(String sessionKey) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    run.stopRequestedAt = DateTime.now();
    notifyListeners();
  }

  /// Ends a run that produced no answer, with the reason the caller knows.
  /// Idempotent: a terminal that arrives after the ceiling fired finds the run
  /// already closed and changes nothing.
  void _endWithoutAnswer(String sessionKey, AgentsRunOutcome outcome) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    run
      ..running = false
      ..outcome = outcome;
    finalizeStaleToolCalls(run.toolCalls);
    notifyListeners();
  }

  /// Test seam / explicit path: end [sessionKey]'s run as lost.
  void markLost(String sessionKey) =>
      _endWithoutAnswer(sessionKey, AgentsRunOutcome.lost);

  /// Reconciles what this client believes against what the host says.
  ///
  /// Called on reconnect and on thread open. A run the app still draws as live
  /// that the host no longer lists is over — it produced nothing, so the
  /// thread says so instead of bringing the typing dots back (bead
  /// cowork-gnr8).
  void reconcile(String sessionKey, {required bool hostRunning}) {
    if (hostRunning) {
      final run = _runs[sessionKey];
      if (run != null && run.running) _keepAlive(run);
      return;
    }
    reconcileIdle(sessionKey);
  }

  /// Marks the host as already busy with [sessionKey] — a run that started
  /// before this client attached (`run_state: running`). Idempotent: it never
  /// clobbers a run this client is already tracking.
  void adoptRunning(
    String sessionKey, {
    String? runId,
    String? prompt,
    DateTime? startedAt,
  }) {
    final existing = _runs[sessionKey];
    if (existing != null && existing.running) {
      existing.hostObserved = true;
      _keepAlive(existing);
      return;
    }
    final run = AgentsRun(sessionKey)
      ..running = true
      ..hostObserved = true
      ..runId = runId
      ..detachedPrompt = prompt
      ..startedAt = startedAt ?? DateTime.now()
      ..hostStamped = startedAt != null;
    _runs[sessionKey] = run;
    notifyListeners();
  }

  /// A fresh host idle header reconciles a run whose terminal was missed
  /// while disconnected. Retain all collected content until replay lands.
  ///
  /// The host is the truth about its own runs, so an idle header closes a run
  /// this client started as well — that is the run whose terminal was lost
  /// when the socket, the page or the app went away, and leaving it open is
  /// exactly the thread that types for ever (bead cowork-gnr8). The one
  /// exception is the race the header cannot know about: a task submitted a
  /// moment ago, whose header was computed before it reached the host. That
  /// one is left alone for [idleHeaderGrace].
  ///
  /// [lastRun] is the header's `last_run` (#116): when it is this run, its
  /// reason and error say how the run ended, instead of `lost`.
  void reconcileIdle(String sessionKey, {AgentsRelayLastRun? lastRun}) {
    final run = _runs[sessionKey];
    if (run == null || !run.running) return;
    // CHAT-122: an open chat stream owns this run. Its answer is in the
    // replay this header opens, and the stream ends the run with it. Ended
    // here as `lost`, the stream stayed open and typed for ever.
    if (run.streamOpen) return;
    if (!run.hostObserved &&
        DateTime.now().difference(run.startedAt) < idleHeaderGrace) {
      return;
    }
    if (lastRun != null && _isLastRunOf(run, lastRun)) {
      final AgentsRunOutcome outcome = _lastRunOutcome(lastRun);
      run
        ..reason = lastRun.reason ?? run.reason
        ..error = lastRun.error ?? run.error;
      if (lastRun.finishedAt != null) run.finishedAt = lastRun.finishedAt;
      _endWithoutAnswer(
        sessionKey,
        outcome == AgentsRunOutcome.lost && run.stopRequested
            ? AgentsRunOutcome.stopped
            : outcome,
      );
      return;
    }
    _endWithoutAnswer(
      sessionKey,
      run.stopRequested ? AgentsRunOutcome.stopped : AgentsRunOutcome.lost,
    );
  }

  /// Whether the header's [last] is [run]: the same run id, or, for a run
  /// that never learned its id, a run that finished after it started.
  static bool _isLastRunOf(AgentsRun run, AgentsRelayLastRun last) {
    final String? own = run.runId;
    if (own != null) return own == last.runId;
    final DateTime? finished = last.finishedAt;
    return finished != null && finished.isAfter(run.startedAt);
  }

  /// How a run ended, from the header's `last_run.state` and its reason.
  static AgentsRunOutcome _lastRunOutcome(AgentsRelayLastRun last) {
    final String? reason = last.reason;
    switch (last.state) {
      case 'finished':
        return agentsRunOutcomeFor(reason: reason ?? 'finished');
      case 'failed':
        if (reason == null || reason == 'finished') {
          return AgentsRunOutcome.failed;
        }
        return agentsRunOutcomeFor(reason: reason);
      default:
        // `incomplete`, or a state this build does not know.
        if (reason == null || reason == 'finished') {
          return AgentsRunOutcome.lost;
        }
        return agentsRunOutcomeFor(reason: reason);
    }
  }

  /// Opens a tool line. The relay reports one `tool` event per *completed*
  /// command today, so the adapter opens and closes in the same step; a host
  /// that grows real start events gets a live spinner for free.
  ToolCall openTool(
    String sessionKey,
    String name, {
    String? arguments,
    String? callId,
  }) {
    final run = _live(sessionKey);
    // [callId] is the host's id for the call, so the frame that closes it
    // ([recordTool]) finds this line and not another one of the same name.
    final call = ToolCall(
      id: callId,
      name: name,
      arguments: <String, dynamic>{
        if (arguments != null && arguments.isNotEmpty) 'command': arguments,
      },
      status: ToolCallStatus.running,
      startedAt: DateTime.now(),
    );
    run.toolCalls.add(call);
    _signal(run, AgentsRunSignal.tool);
    notifyListeners();
    return call;
  }

  /// Records one finished tool call as the host reported it — THE path for a
  /// `tool` frame that carries its result (every frame from a current host).
  /// Live and replay share [toolCallFromRelay], so the same frame draws the
  /// same card on both. A line the host opened earlier (`status: running`,
  /// same name or same call id) is filled in instead of duplicated.
  ToolCall recordTool(String sessionKey, AgentsRelayTool event) {
    final run = _live(sessionKey);
    _signal(run, AgentsRunSignal.tool);
    final mapped = toolCallFromRelay(event);
    for (var i = run.toolCalls.length - 1; i >= 0; i--) {
      final candidate = run.toolCalls[i];
      if (candidate.status != ToolCallStatus.running) continue;
      // Two known ids that differ are two calls: never fill the other one
      // (P8 review F11). Without a host id the name is all there is.
      if (event.callId != null && candidate.id != event.callId) continue;
      if (candidate.name != event.name) continue;
      // Fill the open line in place: the renderer holds the same object.
      candidate.arguments
        ..clear()
        ..addAll(mapped.arguments);
      candidate.status = mapped.status;
      candidate.result = mapped.result;
      candidate.completedAt = mapped.completedAt;
      notifyListeners();
      return candidate;
    }
    run.toolCalls.add(mapped);
    notifyListeners();
    return mapped;
  }

  /// Closes the newest still-running line called [name] (or appends a closed
  /// one when the host never sent a start).
  ToolCall closeTool(
    String sessionKey,
    String name, {
    String? arguments,
    String? result,
    int? exitCode,
    bool failed = false,
    Duration? duration,
  }) {
    final run = _live(sessionKey);
    ToolCall? call;
    for (var i = run.toolCalls.length - 1; i >= 0; i--) {
      final candidate = run.toolCalls[i];
      if (candidate.name == name &&
          candidate.status == ToolCallStatus.running) {
        call = candidate;
        break;
      }
    }
    call ??= openTool(sessionKey, name, arguments: arguments);
    // Failure is read from the protocol (exit code / timeout / error field),
    // never guessed from the text.
    call.status = failed ? ToolCallStatus.error : ToolCallStatus.completed;
    call.result = result;
    call.completedAt = duration == null
        ? DateTime.now()
        : call.startedAt.add(duration);
    if (exitCode != null) {
      call.arguments['exit_code'] = exitCode;
    }
    notifyListeners();
    return call;
  }

  /// Records a child agent's lifecycle step as its own tool line, opened on the
  /// first state seen and closed when the child reaches a terminal state.
  ToolCall subagent(
    String sessionKey, {
    required String subagentId,
    required String title,
    required String state,
    String? result,
    String? error,
  }) {
    final run = _live(sessionKey);
    _signal(run, AgentsRunSignal.tool);
    final key = '$sessionKey\u0000$subagentId';
    final existing = _subagentCalls[key];
    final call = subagentCallFromRelay(
      existing,
      subagentId: subagentId,
      title: title,
      state: state,
      result: result,
      error: error,
    );
    if (existing == null) {
      _subagentCalls[key] = call;
      run.toolCalls.add(call);
    }
    notifyListeners();
    return call;
  }

  /// Records an automation event as its own tool line, one per automation
  /// id, updated on every later event (docs/WIRE_CONTRACT.md,
  /// "Automations"). The SAME mapping the replay loader uses.
  ToolCall automation(String sessionKey, AgentsRelayAutomation event) {
    final run = _live(sessionKey);
    final key = '$sessionKey\u0000${event.automation.id}';
    final existing = _automationCalls[key];
    final call = automationCallFromRelay(existing, event);
    if (existing == null) {
      _automationCalls[key] = call;
      run.toolCalls.add(call);
    }
    notifyListeners();
    return call;
  }

  /// Lands a relayed file: the bytes go into the local blob store FIRST, and
  /// only then does the `sandboxArtifact` block that points at them get
  /// appended. A block whose bytes were never written would render as a broken
  /// card, so the order is the guarantee, not an optimisation.
  ///
  /// A file that arrived broken (bad base64, size mismatch) writes nothing and
  /// produces no block — [AgentsRelayFile.error] already says why.
  Future<ContentBlock?> file(String sessionKey, AgentsRelayFile file) async {
    final bytes = file.bytes;
    if (bytes == null || !file.isValid) return null;
    final run = _live(sessionKey);
    final String storagePath;
    try {
      storagePath = await storeFileBytes(bytes);
    } catch (error) {
      if (kDebugMode) debugPrint('[agents-ledger] blob write failed: $error');
      return null;
    }
    final block = artifactBlockFromFile(storagePath, file);
    run.blocks.add(block);
    notifyListeners();
    return block;
  }

  /// Records a here.now publish approval as a completed `ask_user` tool call.
  /// The options ride in [ToolCall.arguments] because that is where the
  /// imported `AskUserCard` reads them from; the same payload is mirrored into
  /// [ToolCall.result] so the expanded tool line shows the whole request.
  ///
  /// The host sends the SAME request again, decided, when it closes the wait
  /// itself (timeout, Stop, or a takeover it resolved; docs/WIRE_CONTRACT.md,
  /// "Closed by timeout or stop"). That frame replaces the open line, so the
  /// transcript never keeps a second line, nor an open one for a dead
  /// request. A line that already holds the user's answer keeps it.
  ToolCall approval(String sessionKey, AgentsRelayApprovalRequest request) {
    final run = _live(sessionKey);
    final call = approvalCallFromRelay(request);
    final int existing = run.toolCalls.indexWhere(
      (ToolCall c) =>
          c.name == 'ask_user' &&
          c.arguments['approvalId'] == request.approvalId,
    );
    if (existing >= 0) {
      final ToolCall old = run.toolCalls[existing];
      if (!request.isDecided || old.arguments['decision'] != null) return old;
      run.toolCalls[existing] = ToolCall(
        id: old.id,
        name: call.name,
        arguments: call.arguments,
        status: call.status,
        result: call.result,
        startedAt: old.startedAt,
      )..completedAt = call.completedAt;
      notifyListeners();
      return run.toolCalls[existing];
    }
    run.toolCalls.add(call);
    notifyListeners();
    return call;
  }

  // ── F1: approvals + cost ──
  /// The user answered [approvalId] on the card: the run's transcript line
  /// records what the answer covered, as a replay of the decided row would.
  /// Nothing happens when the line is not on this run (already folded).
  void decideApproval(
    String sessionKey,
    String approvalId, {
    required bool approved,
    String? scope,
    String? site,
  }) {
    final run = _runs[sessionKey];
    if (run == null) return;
    for (final ToolCall call in run.toolCalls) {
      if (call.name != 'ask_user' ||
          call.arguments['approvalId'] != approvalId) {
        continue;
      }
      final String decision = approvalDecisionLabel(
        approved: approved,
        scope: scope,
        site: site,
      );
      final Map<String, dynamic> args = Map<String, dynamic>.of(call.arguments)
        ..['decision'] = decision
        ..['decision_reason'] = 'user';
      if (scope != null) args['decision_scope'] = scope;
      final int index = run.toolCalls.indexOf(call);
      run.toolCalls[index] = ToolCall(
        id: call.id,
        name: call.name,
        arguments: args,
        status: call.status,
        result: jsonEncode(<String, dynamic>{...args}..remove('action')),
        startedAt: call.startedAt,
      )..completedAt = call.completedAt;
      notifyListeners();
      return;
    }
  }
  // ── end F1 ──

  /// A context row the run wrote (plan rules, a loaded skill, a settled
  /// subagent): one chip on the run's answer.
  void context(String sessionKey, AgentsRelayContext event) {
    final run = _live(sessionKey);
    run.toolCalls.add(contextCallFromRelay(event));
    notifyListeners();
  }

  /// One whole message the live stream showed ([AgentsRun.liveMessages]).
  /// No notify: the stream's own update redraws the bubble right after.
  void said(String sessionKey, String text) {
    if (text.isEmpty) return;
    _ensure(sessionKey).liveMessages.add(text);
  }

  /// Accumulates the model's thinking for the run.
  void reasoning(String sessionKey, String text) {
    if (text.isEmpty) return;
    final run = _live(sessionKey);
    run._modelReasoningBuffer.write(text);
    if (run.running) _signal(run, AgentsRunSignal.thinking);
  }

  /// Stashes the latest raw model context for the copy button. Never rendered.
  void debugContext(String sessionKey, Map<String, dynamic> payload) {
    _ensure(sessionKey).debugContext = payload;
  }

  /// Closes the run. The pile stays on record until the fold [take]s it.
  void finish(
    String sessionKey, {
    String? finalAnswer,
    String? reason,
    int? iterations,
    int? tokensSpent,
    String? runId,
    DateTime? startedAt,
    DateTime? finishedAt,
    int? firstMid,
    int? lastMid,
    AgentsRunCost? cost, // F1: cost
    String? error,
    bool inputReturned = false,
  }) {
    final run = _ensure(sessionKey);
    run.running = false;
    run.finalAnswer = finalAnswer;
    run.reason = reason;
    if (error != null && error.trim().isNotEmpty) run.error = error.trim();
    // A second finish (the thread view's) may not know it: never undone.
    if (inputReturned) run.inputReturned = true;
    run.outcome = agentsRunOutcomeFor(reason: reason, finalAnswer: finalAnswer);
    run.iterations = iterations;
    run.tokensSpent = tokensSpent;
    if (runId != null) run.runId = runId;
    // The host's clock wins over this client's estimate, once it came.
    if (startedAt != null) {
      run.startedAt = startedAt;
      run.hostStamped = true;
    }
    if (finishedAt != null) run.finishedAt = finishedAt;
    if (firstMid != null) run.firstMid = firstMid;
    if (lastMid != null) run.lastMid = lastMid;
    // ── F1: approvals + cost ──
    // The cost and the run id ride on the answer as one call. A second
    // finish (the thread view also closes the run) may carry less: it never
    // removes what the first one put there, and the call is kept once.
    if (cost != null) run.cost = cost;
    // The run id rides along too: it folds a quiet automation run to one
    // line ("notify only on change").
    putRunMeta(run.toolCalls, runMetaCall(cost: cost, runId: runId));
    // ── end F1 ──
    // Nothing may be left spinning once the host says the run is over.
    finalizeStaleToolCalls(run.toolCalls);
    notifyListeners();
  }

  /// Hands the run for [sessionKey] to the fold and forgets it. Returns null
  /// when nothing was recorded (a turn with no tools, no files, no reasoning
  /// still gets a run from [begin], so null only means "not this session").
  AgentsRun? take(String sessionKey) {
    final run = _runs.remove(sessionKey);
    _subagentCalls.removeWhere((key, _) => key.startsWith('$sessionKey\u0000'));
    _automationCalls.removeWhere(
      (key, _) => key.startsWith('$sessionKey\u0000'),
    );
    if (run != null) {
      run.running = false;
      notifyListeners();
    }
    return run;
  }

  /// Test seam: drop every run.
  @visibleForTesting
  void reset() {
    onRunSilent = null;
    onTaskUnacknowledged = null;
    _runs.clear();
    _subagentCalls.clear();
    _automationCalls.clear();
  }

  AgentsRun _ensure(String sessionKey) =>
      _runs[sessionKey] ??= AgentsRun(sessionKey);

  /// [_ensure], plus the proof that the run is alive: every frame that folds
  /// into the run restarts the ceiling, so only a run that truly produces
  /// nothing can be declared lost.
  AgentsRun _live(String sessionKey) {
    final run = _ensure(sessionKey);
    if (run.running) {
      run
        ..lastActivity = DateTime.now()
        ..producedOutput = true
        ..probedAt = null;
    }
    return run;
  }
}

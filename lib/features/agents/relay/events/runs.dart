part of '../relay_events.dart';

/// The host says the run for [sessionKey] is still running (wire `heartbeat`).
///
/// The one frame that carries no content on purpose. A model reading a long
/// prompt sends no token until the prefill is done, and a shell command or a
/// browser step sends none while it works, so a healthy run can be silent for
/// minutes. Without this, the app cannot tell that silence from a host that is
/// gone — and it used to guess, which is how a working run was reported to the
/// user as an overloaded server.
///
/// [seq] counts up from 1 per run and [elapsedSeconds] is the host's own clock
/// on the run; both are diagnostics. A host too old to send heartbeats simply
/// never produces one, and nothing may require them.
class AgentsRelayHeartbeat extends AgentsRelayInbound {
  const AgentsRelayHeartbeat({
    this.runId,
    this.sessionKey,
    this.seq = 0,
    this.elapsedSeconds,
    this.phase,
    this.tool,
    this.retry,
  });
  final String? runId;
  final String? sessionKey;
  final int seq;
  final double? elapsedSeconds;

  /// While [phase] is `retrying`: the host's wait before it asks the model
  /// again (wire `heartbeat.retry`, CHAT-31). Null otherwise.
  final AgentsHostRetry? retry;

  /// What the run is doing right now, when the host says (additive,
  /// docs/WIRE_CONTRACT.md "`heartbeat.phase`"): `queued`, `preparing`,
  /// `model`, `tool` or `waiting_user`. Null on a host that sends none; the
  /// app then reads the phase from what has arrived so far.
  final String? phase;

  /// The tool the run waits on while [phase] is `tool`.
  final String? tool;
}

/// The host waits to ask the model again after a call that can pass failed
/// (wire `heartbeat.retry`, docs/WIRE_CONTRACT.md). The app shows it as a
/// quiet status line; nobody presses Resend: the host keeps going alone.
class AgentsHostRetry {
  const AgentsHostRetry({
    required this.attempt,
    required this.inSeconds,
    this.reason,
    this.givesUpInSeconds,
    this.paused = false,
    this.retryAt,
  });

  /// The host parked the run: the AI service is paused (no credits, an
  /// outage) and the SAME run goes on when it is back, up to 24 h (wire
  /// `heartbeat.retry.paused`). The thread shows one quiet "Paused,
  /// continues automatically" line, and the app never sends a copy.
  final bool paused;

  /// When the host looks again (wire `retry.retry_at`), if it said.
  final DateTime? retryAt;

  /// The number of the retry that waits (1 = the first).
  final int attempt;

  /// Seconds until that retry starts, as of the beat.
  final double inSeconds;

  /// Short text: `HTTP 503`, `rate limited`, `network error`, ...
  final String? reason;

  /// Seconds until the host stops and fails the turn.
  final double? givesUpInSeconds;

  /// Reads the `retry` object of a heartbeat; null when it is not one.
  static AgentsHostRetry? fromPayload(Object? raw) {
    if (raw is! Map) return null;
    final Object? wait = raw['in'];
    if (wait is! num) return null;
    final Object? attempt = raw['attempt'];
    final Object? givesUp = raw['gives_up_in'];
    final Object? reason = raw['reason'];
    final Object? at = raw['retry_at'];
    return AgentsHostRetry(
      attempt: attempt is num ? attempt.toInt() : 1,
      inSeconds: wait.toDouble(),
      reason: _nonEmptyString(reason),
      givesUpInSeconds: givesUp is num ? givesUp.toDouble() : null,
      paused: raw['paused'] == true,
      retryAt: at is String ? DateTime.tryParse(at) : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AgentsHostRetry &&
      other.attempt == attempt &&
      other.inSeconds == inSeconds &&
      other.reason == reason &&
      other.givesUpInSeconds == givesUpInSeconds &&
      other.paused == paused &&
      other.retryAt == retryAt;

  @override
  int get hashCode => Object.hash(
    attempt,
    inSeconds,
    reason,
    givesUpInSeconds,
    paused,
    retryAt,
  );
}

/// The host says what it did with one `task` frame (wire `task_ack`).
///
/// The frame that turns a silent drop into an answer. A `task` used to be
/// fire-and-forget: the app sealed it, the socket said "sent", and if the host
/// was not provisioned for the current controller session it fell off the end
/// of its handler — no run, no log, no error. The app could not tell that apart
/// from a frame that never left the phone, so the thread kept the typing dots
/// for ever (the 04:49 message that was simply gone).
///
/// One ack per `task` that carried a [taskId]. [status] is the whole contract:
///  * `accepted` — the host holds the task and handed it to the executor;
///  * `duplicate` — the host already took this [taskId]. It is running or
///    finished. Do not send it again and do not paint a second bubble;
///  * `rejected` — the host could not take it, and [reason] says why
///    (`not_provisioned`, `queue_full`, `malformed`).
///
/// No ack at all now means one thing only: the frame never reached the host.
class AgentsRelayTaskAck extends AgentsRelayInbound {
  const AgentsRelayTaskAck({
    required this.taskId,
    required this.status,
    this.sessionKey,
    this.runId,
    this.reason,
  });

  /// The app's own id for the send, echoed back byte for byte.
  final String taskId;

  /// `accepted`, `duplicate` or `rejected`.
  final String status;

  /// The thread the task belongs to; null on a host that leaves the key off.
  final String? sessionKey;

  /// The executor's id for the work, when the host knows one (accepted, and
  /// duplicate once the first attempt started running). The wire calls it
  /// `request_id`; an older host that sent `run_id` is read the same way.
  final String? runId;

  /// Short slug, only on a rejection: `not_provisioned`, `queue_full` or
  /// `malformed` (docs/WIRE_CONTRACT.md, "Task acknowledgement").
  final String? reason;

  /// True while the host holds the task: nothing to re-send, nothing to draw.
  bool get isHeld => status == 'accepted' || status == 'duplicate';

  /// True when the host already had this task. The app must stay quiet: the
  /// answer is coming from the first attempt.
  bool get isDuplicate => status == 'duplicate';

  /// True when the host refused the task. This is a real failure, and the
  /// thread has to say so instead of spinning.
  bool get isRejected => status == 'rejected';

  /// The one rejection the app can do something about: re-provision, then send
  /// the same task id again.
  bool get isRetryable => isRejected && reason == 'not_provisioned';

  /// Null for a frame that names no task — there would be nothing to clear.
  static AgentsRelayTaskAck? fromPayload(Map<String, dynamic> payload) {
    final id = payload['task_id'];
    if (id is! String || id.isEmpty) return null;
    final status = payload['status'];
    final session = payload['session_key'];
    final runId = payload['request_id'] ?? payload['run_id'];
    final reason = payload['reason'];
    return AgentsRelayTaskAck(
      taskId: id,
      // An unknown status is treated as a rejection: the app must never keep
      // waiting on a word it does not understand.
      status: status is String && status.isNotEmpty ? status : 'rejected',
      sessionKey: _nonEmptyString(session),
      runId: _nonEmptyString(runId),
      reason: _nonEmptyString(reason),
    );
  }
}

/// The run finished. The executor reports why, and how many rounds it took.
class AgentsRelayDone extends AgentsRelayInbound {
  const AgentsRelayDone({
    this.finalAnswer,
    this.error,
    this.sessionKey,
    this.hostNotified = false,
    this.reason,
    this.iterations,
    this.tokensSpent,
    this.replay = false,
    this.runId,
    this.whileAway = false,
    this.startedAt,
    this.finishedAt,
    this.firstMid,
    this.lastMid,
    this.hasMore = false,
    this.oldestMid,
    this.pageBeforeId,
    // ── F1: approvals + cost ──
    this.cost,
    // ── end F1 ──
    this.inputReturned = false,
    this.hostRetry,
  });

  /// The run ended without an answer, but the host keeps the task and runs
  /// it again by itself (wire `done.retry`, the shape of `heartbeat.retry`).
  /// The app sends no copy of its own. Null on every other terminal.
  final AgentsHostRetry? hostRetry;

  /// The run ended before its first model step, and the host kept the
  /// user's message in the thread (wire `done.input_returned`, #107): the
  /// agent reads it with the next message. False on an old host.
  final bool inputReturned;

  // ── F1: approvals + cost ──
  /// What the run cost (docs/WIRE_CONTRACT.md, "Cost per run and weekly
  /// budget"), live and replayed. Null on an old host and for a run that
  /// spent no tokens.
  /// A failed run's reason in words (wire `done.error`, CHAT-84), e.g.
  /// "Your credits are used up ...". Null on a run that did not fail, and on
  /// a host that does not send it.
  final String? error;

  final AgentsRunCost? cost;

  /// The agent's weekly budget refused the run before it started. Neither
  /// a stop nor a failure: [wasStopped] stays false.
  bool get isBudgetExceeded => reason == 'budget_exceeded';
  // ── end F1 ──

  /// The loop's own final answer, when it sent one.
  final String? finalAnswer;
  final String? sessionKey;
  final bool hostNotified;

  /// The run's clock on the host (docs/WIRE_CONTRACT.md, "Run timestamps on
  /// done"). Null on an old host.
  final DateTime? startedAt;
  final DateTime? finishedAt;

  /// The run's length as the host measured it, when both clocks came.
  Duration? get workedFor {
    final started = startedAt;
    final finished = finishedAt;
    if (started == null || finished == null) return null;
    final elapsed = finished.difference(started);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  /// The message rows of this run. [lastMid] on a LIVE `done` is where the
  /// replay cursor moves to, so the next replay does not send this run again.
  final int? firstMid;
  final int? lastMid;

  /// Replay paging (docs/WIRE_CONTRACT.md, Bead cowork-axx), on the
  /// history-end `done` of a paged replay only: whether an older page exists,
  /// the first row of this page (ask `before_id: oldestMid` for the next), and
  /// the `before_id` this page was asked with (null on the newest page).
  final bool hasMore;
  final int? oldestMid;
  final int? pageBeforeId;

  /// The termination reason the runtime reported (`finished`, `estop`,
  /// `interrupted`, …).
  final String? reason;

  /// How many rounds the loop ran.
  final int? iterations;

  /// Tokens the run spent (prompt + completion), for a cost readout. Null for a
  /// host too old to report it; zero when the backend sent no usage.
  final int? tokensSpent;

  /// True when the run ended because the kill switch fired, not because the
  /// agent finished. Read from the protocol's reason, never from text.
  /// Stopped short of an answer: the user's stop, the ESTOP file, or the
  /// host's wall-clock guard (`timeout`, Bead cowork-qxa). All render alike.
  bool get wasStopped =>
      reason == 'estop' || reason == 'interrupted' || reason == 'timeout';

  /// True when this ``done`` closes a transcript replay, not a live run. The UI
  /// must NOT render it as a "done" card and must not treat it as a run ending —
  /// it only marks the end of the replayed history. Also flagged by [replay].
  final bool replay;

  /// True when the closed stream was a replay, by flag or by reason.
  bool get isReplay => replay || reason == 'replay';

  /// True only for the history-end marker that closes a replay stream
  /// (`reason == 'replay'`). It renders nothing and ends replay mode.
  ///
  /// This is the distinction [isReplay] cannot make: a *persisted run terminal*
  /// replayed from the host also arrives with `replay == true`, but it carries a
  /// real reason (`finished`, …) and must be rendered as a completion card.
  bool get isHistoryEnd => reason == 'replay';

  /// The host's id for the run this `done` closes, when it reported one. The
  /// app echoes it back with [AgentsRelayController.sendRunAck] after it
  /// rendered a live `done`, so the host marks the run seen.
  final String? runId;

  /// True when a replayed run terminal finished with no app attached (the host
  /// never got a `run_ack` for it). The UI shows an "Answer ready" affordance.
  final bool whileAway;
}

/// The host's answer to a `replay`: is a run for this session in flight right
/// now (§ run detachment)? Emitted first in every replay response, before the
/// stored transcript.
///
/// A run belongs to the host process, not to a socket, so a run started before
/// this app connected — or before it was reinstalled — is still going. The app
/// shows "Working…" with the original [prompt] instead of an idle composer.
class AgentsRelayRunState extends AgentsRelayInbound {
  const AgentsRelayRunState({
    required this.sessionKey,
    required this.state,
    this.runId,
    this.startedAt,
    this.prompt,
    this.browserOpen,
    this.vncAvailable = false,
    this.browserTarget, // own browser
    this.lastRun,
  });

  /// Builds a run state from a decoded `run_state` payload, or null when the
  /// session key or state is missing (nothing to route it to). Dropped, never
  /// thrown, so a malformed frame cannot break the socket read loop.
  static AgentsRelayRunState? fromPayload(Map<String, dynamic> payload) {
    final sessionKey = payload['session_key'];
    final state = payload['state'];
    if (sessionKey is! String || state is! String) return null;
    final runId = payload['run_id'];
    final startedAt = payload['started_at'];
    final prompt = payload['prompt'];
    final browserOpen = payload['browser_open'];
    return AgentsRelayRunState(
      sessionKey: sessionKey,
      state: state,
      runId: _nonEmptyString(runId),
      startedAt: startedAt is num ? startedAt.toDouble() : null,
      prompt: prompt is String ? prompt : null,
      browserOpen: browserOpen is bool ? browserOpen : null,
      vncAvailable: payload['vnc_available'] == true,
      // own browser
      browserTarget: parseBrowserTarget(payload['browser_target']),
      lastRun: AgentsRelayLastRun.fromPayload(payload['last_run']),
    );
  }

  /// The session's latest run, on an idle header (`run_state.last_run`,
  /// #116). Null on an old host, on a running header, and for a thread with
  /// no run yet.
  final AgentsRelayLastRun? lastRun;

  // ── own browser ──
  /// Which browser this agent drives (`run_state.browser_target`):
  /// [kBrowserTargetUserBrowser] or [kBrowserTargetSandbox]. Null on an old
  /// host that leaves it out.
  final String? browserTarget;

  /// The agent drives the user's own browser (the add-on), not the sandbox.
  bool get usesUserBrowser => browserTarget == kBrowserTargetUserBrowser;
  // ── end own browser ──

  /// The thread this state is about — the same key the replay named.
  final String sessionKey;

  /// The raw state string the host reported: `running` or `idle`. Read from the
  /// protocol, never guessed.
  final String state;

  /// The in-flight run's id, when one is running.
  final String? runId;

  /// Unix seconds when the run started, for an elapsed readout.
  final double? startedAt;

  /// The prompt the in-flight run is working on, so the app can show what it is
  /// busy with even though it never saw the send.
  final String? prompt;

  /// Whether the agent has a browser open, as the host sees it (Bead
  /// cowork-vzm, `browser_open`). Null on a host that does not send it.
  final bool? browserOpen;
  final bool vncAvailable;

  /// True when a run for [sessionKey] is in flight on the host.
  bool get isRunning => state == 'running';
}

/// How a session's latest run ended, as an idle `run_state` reports it
/// (`last_run`, #116). It tells the app why a run it still drew as live is
/// over, instead of "lost".
@immutable
class AgentsRelayLastRun {
  const AgentsRelayLastRun({
    required this.runId,
    required this.state,
    this.reason,
    this.error,
    this.finishedAt,
  });

  /// Null when [value] is not an object with a `run_id` and a `state`.
  static AgentsRelayLastRun? fromPayload(Object? value) {
    if (value is! Map) return null;
    final Object? runId = value['run_id'];
    final Object? state = value['state'];
    if (runId is! String || runId.isEmpty || state is! String) return null;
    final Object? reason = value['reason'];
    final Object? error = value['error'];
    return AgentsRelayLastRun(
      runId: runId,
      state: state,
      reason: _nonEmptyString(reason),
      error: error is String && error.trim().isNotEmpty ? error.trim() : null,
      finishedAt: epochSecondsToDateTime(value['finished_at']),
    );
  }

  final String runId;

  /// `finished`, `failed` or `incomplete`.
  final String state;

  /// The run's `done.reason` (`finished`, `host_restarted`, …).
  final String? reason;

  /// The host's reason in words, for a failed run.
  final String? error;

  final DateTime? finishedAt;
}

/// A child agent's lifecycle step (§7.6). Only state transitions surface here —
/// `queued` → `running` → `succeeded`/`failed`/`cancelled` — so the thread shows
/// the shape of a delegated fan-out without drowning in each child's own
/// streamed output. Built from a `subagent_state` event; a `subagent_output`
/// event (a child's delta/tool) is not turned into one of these.
class AgentsRelaySubagent extends AgentsRelayInbound {
  const AgentsRelaySubagent({
    required this.subagentId,
    required this.title,
    required this.state,
    this.result,
    this.error,
    this.tokensSpent,
    this.replay = false,
    this.mid,
  });

  /// True when this state came back from the host's transcript (one frame per
  /// stored state row; the app keeps one card per [subagentId], last state
  /// wins). A replayed state carries its row id in [mid].
  final bool replay;
  final int? mid;

  /// The child's stable id (`sa_…`).
  final String subagentId;

  /// The child's title, as the parent named it. May be empty.
  final String title;

  /// The lifecycle state string the runtime reported: `queued`, `running`,
  /// `succeeded`, `failed`, `cancelled`. Read from the protocol, never guessed.
  final String state;

  /// The child's final result, on success. Null until then.
  final String? result;

  /// The child's error text, on failure. Null otherwise.
  final String? error;

  /// Tokens (prompt + completion) the child spent. Null when the runtime did
  /// not report any (a child that reported no usage omits it).
  final int? tokensSpent;

  /// True once the child has reached a terminal state.
  bool get isTerminal =>
      state == 'succeeded' || state == 'failed' || state == 'cancelled';
}

/// Turns a `subagent` frame into a [AgentsRelaySubagent], or null when the
/// wrapped event is not a `subagent_state` (a `subagent_output` delta carries
/// no lifecycle transition to show). Malformed frames are dropped, not thrown,
/// so a bad child event never breaks the socket read loop.
AgentsRelaySubagent? _subagentFromPayload(Map<String, dynamic> payload) {
  final event = payload['event'];
  if (event is! Map) return null;
  if (event['type'] != 'subagent_state') return null;
  final id = event['subagent_id'];
  final state = event['state'];
  if (id is! String || state is! String) return null;
  final rawTitle = event['title'];
  final rawResult = event['result'];
  final rawError = event['error'];
  final rawTokens = event['tokens_spent'] ?? event['tokensSpent'];
  return AgentsRelaySubagent(
    subagentId: id,
    title: rawTitle is String ? rawTitle : '',
    state: state,
    result: rawResult is String ? rawResult : null,
    error: rawError is String ? rawError : null,
    tokensSpent: rawTokens is int
        ? rawTokens
        : (rawTokens is num ? rawTokens.toInt() : null),
    replay: payload['replay'] == true,
    mid: relayWireInt(payload['mid']),
  );
}

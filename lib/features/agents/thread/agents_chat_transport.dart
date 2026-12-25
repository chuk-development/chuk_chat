// The Agents side of `features/chat/streaming/websocket_chat_service.dart` — THE TRANSPORT
// ADAPTER. Upstream chuk_chat talks to a hosted API over the multiplexed
// /v2/ws socket; Agents talks to the paired local Python host through
// AgentsRelayController. `WebSocketChatService.sendStreamingChat` hands the
// request here for an Agents thread (`ChatOrigin.isAgentsThread`) and keeps
// upstream's path for every other chat, so no call site branches on the flag.
//
// It must NEVER emit ToolCallsEvent: that is the invariant that keeps the
// client-side tool loop dead. Every host tool is RENDERED (through the run
// ledger), never executed here.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/composer/dictation_tracker.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/services/chat_reaction_service.dart';
import 'package:chuk_chat/features/agents/files/agents_attachments.dart';
import 'package:chuk_chat/features/agents/services/agents_checkpoints.dart'
    show AgentsLiveUserMids;
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_cost.dart'; // F1: cost
import 'package:chuk_chat/features/agents/thread/agents_queued_marks.dart';
import 'package:chuk_chat/features/agents/thread/agents_turn_auto_resume.dart';
import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart'
    show userFacingStreamError;
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/agents/roster/agent_model.dart';

/// Service for handling streaming chat responses.
///
/// Same static signature as upstream's `WebSocketChatService.sendStreamingChat`,
/// which forwards an Agents thread's send here. It sends one task over the
/// paired relay and folds the host's event stream into `ChatStreamEvent`s.
///
/// ## What is ignored, and why
///
/// `history`, `systemPrompt`, `maxTokens`, `temperature` and `tools` are
/// dropped on the floor. The host owns the session, the prompt and the tools —
/// it is the product (see docs/PRODUCT_PHILOSOPHY.md), the client is a window.
/// Sending the client's idea of the history would fight the executor's own
/// append-only session for the same thread.
///
/// ## The mapping
///
/// | inbound (live only) | out | ledger |
/// |---|---|---|
/// | `heartbeat` | `HeartbeatEvent` | ceiling restarted, no output claimed |
/// | `delta` | held until successful completion for older hosts | — |
/// | `message` | complete `ContentEvent` | one note |
/// | `reasoning` | `ReasoningEvent` | model reasoning |
/// | `tool` | verbose-only narration on the reasoning channel | open + close |
/// | `subagent` | — | a `subagent` tool line |
/// | `file` | — | blob write, then a `sandboxArtifact` block |
/// | `approval_request` | — | a completed `ask_user` line |
/// | `error` | `ErrorEvent` then `DoneEvent` | finish |
/// | `done` | `MetaEvent` → `UsageEvent` → answer → `DoneEvent` | finish (the thread view sends the `run_ack`) |
/// | `run_state`, `debug_context` | — | stashed |
/// | `room_*`, `browser_*` | — | owned elsewhere |
/// | anything with `replay: true`, and every `user` | — | replay loader only |
///
/// `regenerate` is the one send-side flag Agents adds to chuk_chat's surface:
/// it marks a Retry, so the host replaces the last turn instead of appending a
/// second copy of the same question.
class AgentsChatTransport {
  /// Sessions whose run the USER asked to stop, with the moment they asked.
  ///
  /// A stream subscription is cancelled for many reasons that have nothing to
  /// do with the user: leaving the thread, the chat page being disposed by a
  /// rebuild, the app going to the background, a hot restart, a reinstall, or
  /// the streaming manager replacing one stream with the next. Inferring a
  /// stop from any of those killed live runs on the executor — run
  /// `d1d4ede1`, `reason: interrupted`, no answer, with nobody having pressed
  /// anything (bead cowork-gnr8). The host's own design says the opposite:
  /// "controller disconnected; runs keep going, results are held in the
  /// store". So the `stop` frame goes out on THIS declared intent and on
  /// nothing else.
  static final Map<String, DateTime> _stopIntents = <String, DateTime>{};

  /// How long a declared stop stays valid. Long enough for the cancel it
  /// belongs to, short enough that it can never arm an unrelated later one.
  static const Duration _stopIntentWindow = Duration(seconds: 5);

  /// Threads whose NEXT send is a side send (CHAT-80): the screen detached
  /// the stream of the running work and sends a new message next to it.
  static final Set<String> _sideSends = <String>{};

  /// The screen is about to send [sessionKey] a message while its agent still
  /// works. The next send of that thread is tracked under its own ledger
  /// entry ([agentsSideLedgerKey]); the running work keeps its own.
  static void markSideSend(String sessionKey) {
    if (sessionKey.isNotEmpty) _sideSends.add(sessionKey);
  }

  /// Declares that the user asked to stop [sessionKey]'s run. Called by the
  /// composer's stop target (through the streaming handler) BEFORE the stream
  /// is cancelled; [withdrawStopIntent] takes it back when the same cancel
  /// turns out to be a page teardown.
  static void declareStopIntent(String sessionKey) {
    if (sessionKey.isEmpty) return;
    _stopIntents[sessionKey] = DateTime.now();
  }

  /// Takes back a declared stop: this cancel was the page going away, not the
  /// user. The run keeps going on the host and the thread picks it up again.
  static void withdrawStopIntent([String? sessionKey]) {
    if (sessionKey == null) {
      _stopIntents.clear();
      return;
    }
    _stopIntents.remove(sessionKey);
  }

  /// Consumes the declared intent for [sessionKey], if it is still fresh.
  /// How long an open turn waits for the replay that follows the host's idle
  /// header before it ends with the "lost" line (CHAT-122).
  @visibleForTesting
  static Duration replayCatchUpTimeout = const Duration(seconds: 20);

  static bool _takeStopIntent(String sessionKey) {
    final at = _stopIntents.remove(sessionKey);
    if (at == null) return false;
    return DateTime.now().difference(at) <= _stopIntentWindow;
  }

  static final StreamController<AgentsSendNotice> _notices =
      StreamController<AgentsSendNotice>.broadcast();

  /// Things a send could not do that the user must hear about, for a widget
  /// with a [BuildContext] to show. This service has none.
  static Stream<AgentsSendNotice> get notices => _notices.stream;

  /// Raises [notice] from outside a send (the offline queue drops images of
  /// an Agents prompt the same way a live send does).
  static void notify(AgentsSendNotice notice) {
    if (!_notices.isClosed) _notices.add(notice);
  }

  /// True while the user's stop for [sessionKey] is still on record. Test seam.
  @visibleForTesting
  static bool hasStopIntent(String sessionKey) =>
      _stopIntents.containsKey(sessionKey);

  /// Streams activity and complete messages. Draft tokens stay private.
  static Stream<ChatStreamEvent> sendStreamingChat({
    required String accessToken,
    required String message,
    required String modelId,
    required String providerSlug,
    List<Map<String, dynamic>>? history,
    String? systemPrompt,
    int maxTokens = 512,
    double temperature = 0.7,
    List<String>? images,
    String? reasoningEffort,
    String? chatId,
    List<Map<String, dynamic>>? tools,
    bool regenerate = false,
    bool modelSelectionCaptured = false,
  }) {
    final link = AgentsRelayLink.instance;
    // CHAT-256: the computer this send goes to. Its frames are read from
    // that computer's link for the whole run, also after the reader opened
    // a thread of another computer (which moves the primary link there).
    final Stream<AgentsRelayInbound> runInbound = AgentsRelayLinks.instance
        .inboundFor(link.hostId.value);
    final ledger = AgentsRunLedger.instance;
    final sessionKey = (chatId != null && chatId.isNotEmpty)
        ? chatId
        : link.sessionKey.value;
    // CHAT-80: a message sent while this agent still works is a "side send":
    // the host answers it next to the running work. Its run has its own
    // ledger entry, so the running work keeps its own.
    final bool sideSend = _sideSends.remove(sessionKey);
    final String ledgerKey = sideSend
        ? agentsSideLedgerKey(sessionKey)
        : sessionKey;
    // A failed turn goes on by itself (agents_turn_auto_resume.dart). Its
    // send names the question again, or asks to go on after work that
    // already ran; a send of the user's own cancels what waits.
    final AgentsTurnAutoResume resumes = AgentsTurnAutoResume.instance;
    AgentsResumeSend? resumeSend;
    if (sideSend) {
      resumes.noteUserWrote(sessionKey);
    } else {
      resumeSend = resumes.takeSend(sessionKey);
    }
    final bool isResume = resumeSend != null;
    if (resumeSend != null) {
      message = resumeSend.prompt ?? message;
      images = resumeSend.images ?? images;
      regenerate = resumeSend.regenerate;
    }
    // The host stored this send's prompt (`user_saved`): a later resend may
    // replace the turn instead of asking a second time.
    var promptStored = false;
    // The host parked this run (`heartbeat.retry.paused`): it waits for the
    // AI service itself, up to 24 h, and the same run goes on. Its end after
    // that wait is final: the app does not start another 24 h on its own.
    var hostParked = false;
    // This send's run, once the host acknowledged it. Several runs of one
    // thread (and of other agents) stream at once: only this run's frames
    // belong to this stream.
    String? myRunId;
    // CHAT-118: the `task_ack` names the host's REQUEST (`task-358`), not the
    // run: the run's frames carry the executor's run id. So this stream takes
    // as its run the first run of the thread that shows up after the host
    // accepted the task, and none that was there before: a run already
    // working in this thread when the task went out (a reply next to it,
    // CHAT-80) keeps its frames. Comparing the ack's id with the frames
    // dropped every frame of every live run, and the thread showed typing
    // dots until a replay brought the answer.
    bool accepted = false;
    final Set<String> foreignRuns = <String>{
      ?ledger.runFor(sessionKey)?.runId,
      ?ledger.runFor(agentsSideLedgerKey(sessionKey))?.runId,
    };
    final verbose = VerboseService.instance.enabled;
    // The name of THIS SEND on the wire, minted once here rather than where
    // the frame is sealed: the re-send after a reconnect has to carry the
    // byte-identical string, which is what lets the host answer `duplicate`
    // instead of running the same question twice.
    //
    // Fresh per call, deliberately. A tool-loop pass, a regenerate and a
    // continue each come through here again and each is a real send the host
    // must run. The host dedupes strictly — a repeated id is answered
    // `duplicate` and never runs — so sharing one id across passes would leave
    // pass two silently undone, which is the failure this whole mechanism
    // exists to remove.
    String wireTaskId = mintTaskId();
    // CHAT-200: when this send started. The host's `user_saved` names the
    // message the user sent just before it.
    final DateTime sentFrom = DateTime.now();
    final selectedRoute = modelSelectionCaptured
        ? Future.value(
            ChatModelSelection(modelId: modelId, providerSlug: providerSlug),
          )
        // The agent's own model, else the agent default: an Agents thread
        // has no model picker, so the composer's mode never names the model.
        : ChatModelSelectionService.instance
              .load(sessionKey)
              .then((own) => own ?? AgentModel.defaultSelection);

    // The local copies of the files this send carries (pictures and store
    // refs, all sealed on this device). They are uploaded with
    // `attachment_put` right before the task, which names them by
    // `blob_id` (docs/WIRE_CONTRACT.md, "Attachments to Agents").
    final List<String> attachmentPaths = List<String>.unmodifiable(
      images ?? const <String>[],
    );
    // Asked once: every send of this prompt (a retry, the outbox) says the
    // same.
    final bool spoken = DictationTracker.instance.isSpoken(message);
    // The host lost a file between the upload and the task: upload again
    // and send the task once more, once.
    var reuploaded = false;

    final out = StreamController<ChatStreamEvent>();
    StreamSubscription<AgentsRelayInbound>? sub;

    /// Serialises the handlers. A file event writes bytes to the blob store
    /// before its block is appended; without this chain a `done` arriving right
    /// behind it could be folded while that write is still in flight, and the
    /// artifact would be missing from the finished turn.
    Future<void> chain = Future<void>.value();

    /// True once the run reached its own terminal event. It is what tells
    /// [StreamController.onCancel] — which Dart also fires after a normal
    /// close — apart from a real user cancel.
    var terminated = false;
    var stopRequested = false;
    var pendingCleared = false;

    void clearPendingOnce() {
      if (pendingCleared) return;
      pendingCleared = true;
      unawaited(
        AgentsPendingTasks.clear(
          sessionKey,
          wireTaskId,
        ).catchError((Object _) {}),
      );
    }

    void emit(ChatStreamEvent event) {
      if (!out.isClosed) out.add(event);
    }

    // Only older hosts need the deltas: they can finish without sending
    // final_answer. Neither tool calls nor status changes confirm a draft.
    final legacyDraft = StringBuffer();

    void publishAnswer(String? answer, String? reason) {
      if (answer != null) {
        emit(FinalContentEvent(answer));
      } else if ((reason == null || reason == 'finished') &&
          legacyDraft.isNotEmpty) {
        final text = legacyDraft.toString();
        ledger.said(ledgerKey, text);
        emit(ContentEvent(text));
      }
    }

    /// Watches the ledger while the stream is open, for a run the ledger
    /// ends on its own (see [out.onListen]). Null once removed.
    VoidCallback? ledgerWatch;

    void stopWatchingLedger() {
      final VoidCallback? watch = ledgerWatch;
      if (watch == null) return;
      ledgerWatch = null;
      ledger.removeListener(watch);
    }

    /// The ledger's run of this stream, from [out.onListen] on.
    AgentsRun? ownRun;

    /// The turn ended on [note] for a reason that can pass: it goes on by
    /// itself. [hostRetries]: the host keeps the task and runs it again.
    void noteResumable(String note, {bool hostRetries = false}) {
      if (sideSend) return;
      final AgentsRun? run = ownRun;
      resumes.noteFailure(
        sessionKey,
        AgentsTurnFailure(
          prompt: message,
          images: attachmentPaths,
          note: userFacingStreamError(note, messageIsUserFacing: true),
          promptStored: promptStored || (run?.inputReturned ?? false),
          didWork: run != null && run.toolCalls.isNotEmpty,
          wasResume: isResume,
          hostRetries: hostRetries,
        ),
      );
    }

    /// The turn is someone else's now (the outbox, the host's own run, the
    /// user's stop), or it was answered: nothing waits for it.
    void noteSettled() {
      if (!sideSend) resumes.noteHandedOff(sessionKey);
    }

    // CHAT-122: the run ended while this stream was not listening (the app
    // was in the background, the socket died), so its `done` never came
    // here. The host's idle header says so, and the replay it opens carries
    // the answer: these collect it, one entry per pass, as the replay loader
    // folds the same rows into one answer row.
    var catchingUp = false;
    var replayIsMine = false;
    final List<String> replayPasses = <String>[];
    String? replayLastUser;
    Timer? catchUpTimer;

    void closeOut() {
      stopWatchingLedger();
      catchUpTimer?.cancel();
      catchUpTimer = null;
      ownRun?.streamOpen = false;
      if (!out.isClosed) unawaited(out.close());
    }

    /// Ends the turn without an answer, with the run's one quiet line. No
    /// code: none of the retryable codes applies, and a retry would send the
    /// task to the host a second time.
    void endWithNotice(
      AgentsRunOutcome outcome, {
      String? error,
      String? reason,
      bool inputReturned = false,
    }) {
      if (terminated) return;
      terminated = true;
      final run = ledger.runFor(ledgerKey);
      if (run != null && identical(run, ownRun) && run.running) {
        ownRun?.streamOpen = false;
        ledger.finish(ledgerKey, reason: 'lost');
        run.outcome = outcome;
      }
      final String notice =
          agentsRunEndNotice(
            outcome,
            error: error,
            reason: reason,
            inputReturned: inputReturned,
          ) ??
          agentsRunEndNotice(AgentsRunOutcome.lost) ??
          '';
      // A run that failed or was lost goes on by itself; a stop is the
      // user's, and an undelivered task is the outbox's.
      if (outcome == AgentsRunOutcome.failed ||
          outcome == AgentsRunOutcome.lost) {
        noteResumable(notice);
      } else {
        noteSettled();
      }
      emit(ErrorEvent(notice));
      emit(const DoneEvent());
      closeOut();
    }

    /// Ends the run: `done` on the wire, ledger closed, stream closed.
    void endRun({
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
      bool inputReturned = false,
      String? error,
      bool hostRetries = false,
    }) {
      if (terminated) return;
      terminated = true;
      // A terminal is the strongest possible proof the task arrived: the host
      // ran it. Nothing is left to re-send, whether or not an ack ever came.
      unawaited(
        AgentsPendingTasks.clear(
          sessionKey,
          wireTaskId,
        ).catchError((Object _) {}),
      );
      ledger.finish(
        ledgerKey,
        finalAnswer: finalAnswer,
        reason: reason,
        iterations: iterations,
        tokensSpent: tokensSpent,
        runId: runId,
        startedAt: startedAt,
        finishedAt: finishedAt,
        firstMid: firstMid,
        lastMid: lastMid,
        cost: cost, // F1: cost
        inputReturned: inputReturned,
      );
      switch (agentsRunOutcomeFor(reason: reason, finalAnswer: finalAnswer)) {
        // Only an end that can pass goes on by itself: a stop, a step
        // limit or a used-up budget (`budget_exceeded`) is the user's to
        // decide, never a loop that runs on its own.
        case AgentsRunOutcome.failed
            when _resumableDoneReasons.contains(reason):
          noteResumable(
            agentsRunEndNotice(
                  AgentsRunOutcome.failed,
                  error: error,
                  reason: reason,
                ) ??
                '',
            hostRetries: hostRetries,
          );
        case AgentsRunOutcome.failed:
        case AgentsRunOutcome.answered:
        case AgentsRunOutcome.stopped:
        case AgentsRunOutcome.lost:
        case AgentsRunOutcome.notDelivered:
          noteSettled();
      }
      publishAnswer(finalAnswer, reason);
      emit(DoneEvent());
      closeOut();
    }

    /// Uploads this send's files (if any), then sends the task naming them.
    /// Throws when the link refuses a frame or an upload fails.
    Future<void> sendWithAttachments(
      AgentsRelayController controller,
      ChatModelSelection route,
    ) async {
      final List<String> blobIds = attachmentPaths.isEmpty
          ? const <String>[]
          : await AgentsAttachmentPaths.upload(
              controller,
              sessionKey: sessionKey,
              paths: attachmentPaths,
              // Every acknowledged chunk is proof of life: a long upload is
              // not a lost run.
              onChunk: () => ledger.touch(ledgerKey),
            );
      // The agent's own reasoning level rides with its own model; a
      // chat with none keeps the level the composer sent.
      final String? effort = route.reasoningEffort ?? reasoningEffort;
      // Recorded BEFORE the frame goes out, never after. A fire-and-forget
      // `send()` on a half-open socket reports success for a frame nobody
      // will read, so "the send returned" is not evidence of anything: the
      // record has to exist by the time the frame could be lost. It is
      // cleared by the host's `task_ack`, or by the run's first real
      // output; anything still recorded on the next pairing is re-sent.
      //
      // Started, not awaited. Every read and write of the store goes
      // through one serialiser, so this write is already ahead of the
      // clear that any later ack will queue — the ordering that matters
      // is guaranteed without holding the send behind a disk round trip.
      // Awaiting it would also put two more turns of the event loop
      // between the listen and the frame, and the handler chain that
      // folds the host's events runs behind the same future.
      unawaited(
        AgentsPendingTasks.record(
          sessionKey: sessionKey,
          taskId: wireTaskId,
          prompt: message,
          modelId: route.modelId,
          providerSlug: route.providerSlug,
          reasoningEffort: effort,
          blobIds: blobIds,
          voice: spoken,
        ).catchError((Object _) => _unrecorded(sessionKey, wireTaskId)),
      );
      ledger.taskSent(ledgerKey, wireTaskId);
      // F1: the one task "Run anyway" armed for this thread. Read, not
      // used up: it is disarmed only after the frame went out, so a send
      // that fails keeps it for the next try.
      final bool overBudget = AgentsBudgetOverride.peek(sessionKey);
      await controller.sendTask(
        message,
        sessionKey: sessionKey,
        modelId: route.modelId,
        providerSlug: route.providerSlug,
        reasoningEffort: effort,
        // Names this send, so a re-send after a reconnect is the same
        // task to the host and the host's answer says which one it means.
        taskId: wireTaskId,
        // Ask the executor to echo the raw model context only in the full
        // log view; the quiet default leaves the frame unchanged.
        debug: verbose,
        // A retry replaces the last answer instead of asking again, so the
        // host drops the turn being retried before it stores this prompt.
        // Without it the stored conversation grows one copy of the question
        // per attempt: the transcript shows it four times after four
        // retries, and the model is handed a history in which the user
        // asked the same thing four times (bead cowork-bkw).
        regenerate: overBudget ? false : regenerate,
        // F1: "Run anyway" after a budget refusal. The refused prompt
        // was never stored on the host, so there is no turn to replace:
        // the override goes out as a plain new turn.
        budgetOverride: overBudget,
        // The files, by the ids the host gave them. Only complete
        // uploads are named: the task waited for every one.
        attachments: blobIds,
        voice: spoken,
      );
      if (overBudget) AgentsBudgetOverride.disarm(sessionKey);
      DebugTrace.mark(
        sessionKey,
        'relay write',
        detail: '${blobIds.length} files',
      );
    }

    /// CHAT-122: the host's idle header for this thread, and the replay rows
    /// after it while this stream is open. Returns true for a frame it used
    /// up. The replay loader still sees every one of them: it listens on its
    /// own.
    bool catchUpFrame(AgentsRelayInbound event) {
      switch (event) {
        case AgentsRelayRunState():
          replayIsMine = event.sessionKey == sessionKey;
          replayPasses.clear();
          replayLastUser = null;
          if (!replayIsMine) return false;
          if (event.isRunning) {
            // The host is still on it: the live frames go on as before.
            catchingUp = false;
            catchUpTimer?.cancel();
            catchUpTimer = null;
            return false;
          }
          final AgentsRun? run = ownRun;
          // The same race [AgentsRunLedger.reconcileIdle] waits out: a
          // header computed before this task reached the host.
          final bool fresh =
              run == null ||
              (!run.hostObserved &&
                  DateTime.now().difference(run.startedAt) <
                      AgentsRunLedger.idleHeaderGrace);
          if (!catchingUp && !fresh) {
            catchingUp = true;
            // A replay that never closes still must not type for ever.
            catchUpTimer = Timer(replayCatchUpTimeout, () {
              chain = chain.then((_) {
                if (terminated) return;
                endWithNotice(AgentsRunOutcome.lost);
              });
            });
          }
          return false;
        case AgentsRelayUser(:final replay, :final text)
            when catchingUp && replayIsMine:
          if (replay) {
            replayPasses.clear();
            replayLastUser = text;
          }
          return true;
        case AgentsRelayMessage(:final replay) when catchingUp && replayIsMine:
          // A note is its own bubble; the answer is what comes after it.
          if (replay) replayPasses.clear();
          return replay;
        case AgentsRelayDelta(:final replay, :final text)
            when catchingUp && replayIsMine:
          if (!replay) return false;
          if (text.trim().isNotEmpty) replayPasses.add(text);
          return true;
        case AgentsRelayDone(:final replay) when catchingUp && replayIsMine:
          if (!replay) return false;
          if (event.sessionKey != null && event.sessionKey != sessionKey) {
            return true;
          }
          replayIsMine = false;
          // An older page of a paged replay: the answer is on the newest.
          if (event.pageBeforeId != null) return true;
          final String answer = joinReplayPasses(replayPasses);
          replayPasses.clear();
          final String? lastUser = replayLastUser;
          replayLastUser = null;
          if (lastUser != null && lastUser.trim() != message.trim()) {
            // The newest turn the host has is another question: this one's
            // answer is not in it. The timer decides.
            return true;
          }
          if (answer.isEmpty) {
            // The host has nothing for this turn: say so, once.
            endWithNotice(AgentsRunOutcome.lost);
            return true;
          }
          if (ledger.runFor(ledgerKey) == null ||
              !identical(ledger.runFor(ledgerKey), ownRun)) {
            // The ledger moved on to another run; end only the stream.
            terminated = true;
            noteSettled();
            emit(FinalContentEvent(answer));
            emit(const DoneEvent());
            closeOut();
            return true;
          }
          endRun(finalAnswer: answer, reason: 'finished');
          return true;
        default:
          return false;
      }
    }

    Future<void> handle(AgentsRelayInbound event) async {
      if (terminated) return;
      if (catchUpFrame(event)) return;
      // The replay loader owns history. A replayed frame must never enter a
      // live run's stream: it would append yesterday's answer to today's.
      if (_isReplay(event)) return;
      // CHAT-80: a frame of another run is not this stream's. The ack that
      // names this send is how the run id is learned; frames before it
      // belong to runs that started earlier.
      final route = agentsRelayRoute(event);
      if (route.sessionKey != null && route.sessionKey != sessionKey) return;
      final String? frameRun = route.runId;
      if (event is! AgentsRelayTaskAck &&
          frameRun != null &&
          frameRun != myRunId) {
        if (!accepted || myRunId != null || foreignRuns.contains(frameRun)) {
          // A run that was there before this send was accepted.
          if (!accepted) foreignRuns.add(frameRun);
          return;
        }
        myRunId = frameRun;
        ledger.taskAcknowledged(ledgerKey, taskId: wireTaskId, runId: frameRun);
      }

      DebugTrace.agentsFrame(sessionKey, event); // CHAT-258 debug panel
      switch (event) {
        case AgentsRelayHeartbeat():
          // The host says the run is alive. It is not output: the ceiling
          // starts again, but a run whose only frames were heartbeats still
          // counts as having produced nothing. Passed on so the streaming
          // manager can log the gap it is closing and the header can stop
          // saying "Connecting".
          //
          // It also proves the task ARRIVED, which matters for a host that
          // sends heartbeats but is too old to send a `task_ack`: without this
          // the record would sit there and the task would go out again on the
          // next pairing, on top of a run that is working perfectly.
          ledger.heartbeat(ledgerKey);
          // The status line reads the host's phase from the ledger: a parked
          // run says "Paused, continues automatically", no error, no button.
          ledger.hostPhase(
            ledgerKey,
            phase: event.phase,
            tool: event.tool,
            retry: event.retry,
          );
          if (event.retry?.paused ?? false) hostParked = true;
          clearPendingOnce();
          emit(
            HeartbeatEvent(
              seq: event.seq,
              elapsedSeconds: event.elapsedSeconds,
            ),
          );

        case AgentsRelayTaskAck():
          // The host said what it did with the task frame. Only `rejected`
          // produces anything for the reader.
          if (event.taskId != wireTaskId) {
            // Another send's ack rode this thread's stream — an earlier pass,
            // or a task the thread view re-sent after a reconnect. Clear its
            // record so it is not sent again, and leave this turn alone.
            if (event.isHeld) {
              unawaited(
                AgentsPendingTasks.clear(
                  sessionKey,
                  event.taskId,
                ).catchError((Object _) {}),
              );
            }
            return;
          }
          if (event.isHeld) {
            // The ack's id is the host's request, not the run (CHAT-118):
            // the run is the next new one of this thread. A duplicate's
            // answer comes from the first attempt's stream.
            if (!event.isDuplicate) accepted = true;
            // `accepted` and `duplicate` are the same thing to the app: the
            // host has it. `duplicate` deliberately paints NOTHING — the
            // answer is coming from the first attempt, and a second bubble
            // would be this fix creating the duplicate it exists to prevent.
            ledger.taskAcknowledged(
              ledgerKey,
              taskId: event.taskId,
              runId: event.runId,
            );
            clearPendingOnce();
            return;
          }
          // Rejected: there is no run and there never will be one for this
          // attempt. The spinner goes now, and the bubble says the send
          // failed with the host's own reason.
          terminated = true;
          ledger.taskRejected(ledgerKey, reason: event.reason);
          clearPendingOnce();
          if (event.reason == 'queue_full') {
            // The host is busy for a moment: the turn goes on by itself.
            noteResumable(_taskRejectionText(event.reason));
          } else {
            // Queued for the next pairing, or refused for good.
            noteSettled();
          }
          if (event.isRetryable) {
            // `not_provisioned` is the one rejection the app can act on: the
            // host is up and simply does not have this session's token yet.
            // The prompt goes to the outbox, which the next pairing flushes
            // once the `account_authentication` is through.
            unawaited(
              _queueAndMark(
                message,
                sessionKey,
                selectedRoute,
                reasoningEffort: reasoningEffort,
              ),
            );
          }
          emit(
            ErrorEvent(
              _taskRejectionText(event.reason),
              code: StreamErrorCodes.connectionLost,
            ),
          );
          emit(const DoneEvent());
          closeOut();

        case AgentsRelayDelta(:final text):
          // A token is proof the run is alive: it restarts the ceiling that
          // would otherwise declare it lost. It is also proof the task
          // arrived, so nothing is left to re-send for this thread.
          ledger.touch(ledgerKey);
          clearPendingOnce();
          if (text.isNotEmpty) legacyDraft.write(text);

        case AgentsRelayReaction(:final emoji, :final replay):
          // CHAT-288: the agent's emoji on the user's message of this run.
          // It shows at once; after the run the replay puts it on the row.
          if (!replay) {
            ChatReactionService.instance.setLiveAgentReaction(
              sessionKey,
              emoji,
            );
          }

        case AgentsRelayMessage(:final text):
          // CHAT-79: the agent's note while it works ("I am going through
          // your inbox"). It shows in the running bubble at once; after the
          // run the thread's replay draws it as its own bubble.
          // CHAT-287: the note is a message of its own, never glued to the
          // text before it; the ledger tells the bubble where it starts.
          ledger.touch(ledgerKey);
          if (text.trim().isNotEmpty) {
            // The host committed a standalone message. Earlier draft
            // tokens must never appear alongside it or at completion.
            legacyDraft.clear();
            final String note = '${text.trim()}\n\n';
            ledger.said(ledgerKey, note);
            emit(ContentEvent(note));
          }

        case AgentsRelayReasoning(:final text):
          if (text.isNotEmpty) {
            ledger.reasoning(ledgerKey, text);
            emit(ReasoningEvent(text));
          }

        case AgentsRelayTool():
          // agents's relay emits ONE tool event per completed command, so this
          // is an open and a close in one step. A host that grows real start
          // events lands here with `status == 'running'` and only opens.
          final started =
              event.status == 'running' ||
              event.status == 'started' ||
              event.status == 'pending';
          if (verbose) {
            final args = event.arguments;
            emit(
              ReasoningEvent(
                '▸ ${event.name}${args != null && args.isNotEmpty ? ': $args' : ''}\n',
              ),
            );
          }
          if (started) {
            ledger.openTool(ledgerKey, event.name, arguments: event.arguments);
          } else {
            // One mapping for live and replay (bead cowork-b45): the ledger
            // draws this frame exactly as the replay loader will.
            ledger.recordTool(ledgerKey, event);
            if (verbose) emit(ReasoningEvent(_toolOutcomeLine(event)));
          }

        case AgentsRelaySubagent():
          ledger.subagent(
            ledgerKey,
            subagentId: event.subagentId,
            title: event.title,
            state: event.state,
            result: event.result,
            error: event.error,
          );

        case AgentsRelayFile():
          await ledger.file(ledgerKey, event);

        case AgentsRelayAutomation():
          // One transcript line per automation id (docs/WIRE_CONTRACT.md,
          // "Automations"); the strip and the page read the source.
          ledger.automation(ledgerKey, event);

        case AgentsRelayContext():
          // A row nobody typed, written during the run: a chip on its answer.
          if (!event.replay &&
              (event.sessionKey == null || event.sessionKey == sessionKey)) {
            ledger.context(ledgerKey, event);
          }

        case AgentsRelayAutomationList():
        case AgentsRelayDocuments():
        case AgentsRelaySkillsList():
        case AgentsRelayAgentList():
        case AgentsRelayThreadReadState(): // #117: the shell feeds the read marks
          break;

        case AgentsRelayUserSaved(:final userMid):
          promptStored = true;
          // CHAT-200: the host stored this send's prompt as row [userMid].
          // The message on screen takes it, so "Fork from here" works now,
          // not after the next replay. A retry replaced an older row whose
          // message already has an id: the replay brings the new one.
          if (!regenerate) {
            AgentsLiveUserMids.instance.record(
              sessionKey,
              text: message,
              mid: userMid,
              sentFrom: sentFrom,
            );
          }

        case AgentsRelayApprovalRequest():
          ledger.approval(ledgerKey, event);

        case AgentsRelaySecretRequest():
          // Answered by the thread view's card (docs/WIRE_CONTRACT.md,
          // "Secrets"); nothing for the transcript. Values never pass here.
          break;

        // ── skill proposals ──
        case AgentsRelaySkillProposal():
          // Its own card at the end of the thread (SkillProposalsSource);
          // no transcript line. The run does not wait on the answer.
          break;
        // ── end skill proposals ──

        case AgentsRelayRunError(:final message):
          // A host that names the thread (session_key) ends that thread's
          // stream only; the other threads ignore it. An error that names no
          // thread comes from a host that predates the field, and it ends the
          // open stream as it always did: a real failure there must not spin
          // forever. (The app no longer sends such a host the frames it would
          // refuse; see AgentsPermissionsService.)
          final String? owner = event.sessionKey;
          if ((owner == null || owner == sessionKey) &&
              !reuploaded &&
              attachmentPaths.isNotEmpty &&
              isUnknownAttachmentError(message)) {
            reuploaded = true;
            final AgentsRelayController? again = link.controller.value;
            if (again != null) {
              // A fresh id: the host refused the first one, nothing ran.
              final String refused = wireTaskId;
              wireTaskId = mintTaskId();
              pendingCleared = false;
              unawaited(
                AgentsPendingTasks.clear(
                  sessionKey,
                  refused,
                ).catchError((Object _) {}),
              );
              try {
                await sendWithAttachments(again, await selectedRoute);
                return;
              } catch (error) {
                if (kDebugMode) {
                  debugPrint('[agents-adapter] re-upload failed: $error');
                }
              }
            }
          }
          if (owner != null && owner != sessionKey) {
            if (kDebugMode) {
              debugPrint(
                '[agents-transport] ignored an error of another thread '
                '(${message.length} chars)',
              );
            }
            break;
          }
          terminated = true;
          // The host's reason (no credits, the model is down): the turn goes
          // on by itself, or the host keeps it and runs it again (`retry`).
          if (hostParked) {
            // The host already waited for the service (up to 24 h): its
            // message ("send the message again later") stands.
            noteSettled();
          } else {
            noteResumable(message, hostRetries: event.retry != null);
          }
          ledger.finish(ledgerKey, reason: 'error', error: message);
          emit(ErrorEvent(message, code: StreamErrorCodes.streamFailure));
          emit(DoneEvent());
          closeOut();

        case AgentsRelayDone():
          final runId = event.runId;
          if (event.reason == 'duplicate') {
            // The host already had this exact question in flight and refused to
            // ask it a second time (its own `(session_key, prompt)` guard). This
            // `done` therefore ends THIS attempt, not the turn: the answer is
            // still coming, on the run the host named, and the `run_state` that
            // arrived just before this adopted it in the ledger. Finalising an
            // empty bubble here would hide a working run behind a blank answer.
            //
            // Why it happens at all: the streaming handler retries a whole pass
            // on a reconnectable stream error, which re-sends the task. Before
            // the host refused them, three copies of one question ran at once
            // and were billed three times (2026-09-13, 05:12 / 05:13 / 05:14).
            terminated = true;
            // The host already runs this question: no copy goes after it.
            noteSettled();
            // Nothing is left to re-send: the host has the question.
            unawaited(
              AgentsPendingTasks.clear(
                sessionKey,
                wireTaskId,
              ).catchError((Object _) {}),
            );
            ledger.adoptRunning(
              ledgerKey,
              runId: runId,
              prompt: message,
              startedAt: event.startedAt,
            );
            // No `FinalContentEvent`: there is no answer yet. The stream just
            // closes, and the thread keeps its typing indicator on the run the
            // ledger now owns.
            emit(DoneEvent());
            closeOut();
            return;
          }
          // A live turn is written to the local transcript by the UI, not by a
          // replay, so the replay cursor still points BELOW it. Left alone, the
          // next reconnect asks from there, the host honours the cursor, and
          // the replay loader appends the host's copy of this same turn under
          // the local one — the question and the answer show up twice (bead
          // cowork-bkw). Forgetting the cursor makes that next replay a full
          // one, which REPLACES the thread instead of appending to it. It costs
          // one full replay per reconnect and is always right.
          // A host that reports the run's last row lets the cursor move past
          // it instead: the next replay is then a delta and the local turn
          // stays as drawn.
          final lastMid = event.lastMid;
          // A side send's rows live in the host's side session (CHAT-80):
          // its mids say nothing about this thread's cursor.
          if (lastMid != null && !sideSend) {
            AgentsReplayLoader.instance.advanceCursor(sessionKey, lastMid);
          } else {
            AgentsReplayLoader.instance.invalidateCursor(sessionKey);
          }
          endRun(
            finalAnswer: event.finalAnswer,
            reason: event.reason,
            iterations: event.iterations,
            tokensSpent: event.tokensSpent,
            runId: runId,
            startedAt: event.startedAt,
            finishedAt: event.finishedAt,
            firstMid: event.firstMid,
            lastMid: event.lastMid,
            cost: event.cost, // F1: cost
            inputReturned: event.inputReturned,
            error: event.error,
            hostRetries: event.hostRetry != null,
          );
        // The `run_ack` is the thread view's (its `_onInbound`, WS-7): it
        // sees every live terminal for the thread, including a run adopted
        // after a reconnect that never streamed through here, and it dedups
        // by run id. Acking here as well sent two frames per run (review F14).

        case AgentsRelayDebugContext():
          ledger.debugContext(
            ledgerKey,
            Map<String, dynamic>.from(event.payload),
          );

        case AgentsRelayRunState():
        case AgentsRelayUser():
        case AgentsRelayRoomTurn():
        case AgentsRelayRoomDone():
        case AgentsRelayRoomHistory():
        case AgentsRelayBrowserData():
        case AgentsRelayBrowserView():
          // Owned elsewhere: run state and user turns by the replay loader,
          // rooms by the room view, browser frames by the browser page.
          break;
      }
    }

    /// The MetaEvent / UsageEvent pair a `done` produces, emitted before the
    /// DoneEvent so `StreamingManager.getLatestMeta` has them at completion.
    void emitDoneMeta(AgentsRelayDone done) {
      emit(
        MetaEvent(<String, dynamic>{
          if (done.reason != null) 'stop_reason': done.reason,
          if (done.iterations != null) 'iterations': done.iterations,
        }),
      );
      final tokens = done.tokensSpent;
      if (tokens != null) {
        emit(UsageEvent(<String, dynamic>{'total_tokens': tokens}));
      }
    }

    out.onListen = () {
      final AgentsRun thisRun = ledger.begin(ledgerKey);
      ownRun = thisRun..streamOpen = true;
      // The ledger can end this run with no frame from the host: the task got
      // no `task_ack` in three ack windows, so it never arrived
      // ([AgentsRunOutcome.notDelivered]). Nothing then reaches [handle], and
      // without this the stream stayed open and the bubble counted "Did not
      // reach your computer" for ever. The stream ends the way every other
      // undelivered send ends: an error, then done.
      void onLedger() {
        if (terminated || out.isClosed) return;
        final AgentsRun? run = ledger.runFor(ledgerKey);
        if (!identical(run, thisRun)) return;
        if (thisRun.running) return;
        final AgentsRunOutcome? outcome = thisRun.outcome;
        if (outcome != AgentsRunOutcome.notDelivered) {
          // CHAT-122: the run ended somewhere else (the thread view saw the
          // terminal, the ceiling gave up on it). Looked at after a short
          // timer and then behind the frames already queued: the same
          // `done` may still be on its way into this stream's own chain, and
          // that one, with its cursor and its meta, wins.
          Timer(const Duration(milliseconds: 50), () {
            chain = chain.then((_) {
              if (terminated || out.isClosed) return;
              final String? answer = thisRun.finalAnswer;
              if (answer != null && answer.trim().isNotEmpty) {
                terminated = true;
                noteSettled();
                emit(FinalContentEvent(answer));
                emit(const DoneEvent());
                closeOut();
                return;
              }
              if (catchingUp) return; // the replay brings the answer
              if (outcome == AgentsRunOutcome.answered) {
                // Answered with the text it streamed into this turn.
                terminated = true;
                noteSettled();
                publishAnswer(null, thisRun.reason);
                emit(const DoneEvent());
                closeOut();
                return;
              }
              endWithNotice(
                outcome ?? AgentsRunOutcome.lost,
                error: thisRun.error,
                reason: thisRun.reason,
                inputReturned: thisRun.inputReturned,
              );
            });
          });
          return;
        }
        terminated = true;
        // Never reached the computer: the app sends it again on its own.
        noteSettled();
        emit(
          ErrorEvent(
            kAgentsNotSentNotice,
            code: StreamErrorCodes.connectionLost,
          ),
        );
        emit(const DoneEvent());
        closeOut();
      }

      ledgerWatch = onLedger;
      ledger.addListener(onLedger);
      sub = runInbound.listen(
        (event) {
          if (event is AgentsRelayDone && !_isReplay(event)) {
            chain = chain.then((_) async {
              if (terminated) return;
              emitDoneMeta(event);
              await handle(event);
            });
            return;
          }
          chain = chain.then((_) => handle(event));
        },
        onError: (Object error, StackTrace stack) {
          // The socket's own text ("Bad state: ...") is for the log only.
          if (kDebugMode) {
            debugPrint('[agents-adapter] stream dropped: $error\n$stack');
          }
          chain = chain.then((_) async {
            if (terminated) return;
            terminated = true;
            // The run may go on on the computer: after the reconnect the
            // replay brings it, or the turn goes on by itself.
            noteResumable(kAgentsConnectionDroppedNotice);
            ledger.finish(ledgerKey, reason: 'error');
            // `connectionLost`, not `streamFailure`: what raised here is the
            // SOCKET under the stream, not the run. The run belongs to the
            // host process and survives the drop, so the turn must not be
            // offered as something to "continue" — the reconnect's replay is
            // what brings its content back. `streamFailure` stays for a run
            // the host itself reported as dead (`AgentsRelayRunError`).
            emit(
              const ErrorEvent(
                kAgentsConnectionDroppedNotice,
                code: StreamErrorCodes.connectionLost,
              ),
            );
            emit(DoneEvent());
            closeOut();
          });
        },
        cancelOnError: false,
      );

      final controller = link.controller.value;
      if (controller == null) {
        terminated = true;
        // The outbox sends it on the next pairing.
        noteSettled();
        ledger.finish(ledgerKey, reason: kAgentsQueuedReason);
        // The prompt is not lost because the socket is down: it waits in the
        // outbox and goes out on the next pairing (bead cowork-i7sd). The row
        // on screen is marked so the user can see it and ask for it again.
        unawaited(
          _queueAndMark(
            message,
            sessionKey,
            selectedRoute,
            reasoningEffort: reasoningEffort,
            taskId: wireTaskId,
            attachments: attachmentPaths,
          ),
        );
        emit(
          // Calm words, no reason: the app sends it again on its own, and
          // the owner never wants to read why a dial failed.
          ErrorEvent(
            kAgentsNotSentNotice,
            code: StreamErrorCodes.connectionLost,
          ),
        );
        emit(const DoneEvent());
        closeOut();
        return;
      }

      chain = chain.then((_) async {
        try {
          await sendWithAttachments(controller, await selectedRoute);
        } catch (error) {
          if (terminated) return;
          if (error is AgentsAttachmentException && error.isUserFixable) {
            // A selection the host would refuse (too big, too many, a file
            // that is gone): nothing goes out and nothing is queued, the user
            // has to change the selection. Said in plain words.
            terminated = true;
            // The user has to change the files: nothing goes on alone.
            noteSettled();
            ledger.finish(ledgerKey, reason: 'error');
            _notices.add(
              AgentsSendNotice(
                kind: AgentsSendNoticeKind.attachmentsRefused,
                sessionKey: sessionKey,
                count: attachmentPaths.length,
                failure: error.failure,
                name: error.name,
              ),
            );
            emit(
              ErrorEvent(
                agentsAttachmentRefusalText(error.failure, name: error.name),
                code: StreamErrorCodes.streamFailure,
              ),
            );
            emit(const DoneEvent());
            closeOut();
            return;
          }
          terminated = true;
          noteSettled();
          ledger.finish(ledgerKey, reason: kAgentsQueuedReason);
          // The socket said no, so nothing is in flight and there is nothing to
          // wait for an ack on. The prompt moves to the outbox instead, which
          // is the queue for what never went out at all.
          unawaited(
            AgentsPendingTasks.clear(
              sessionKey,
              wireTaskId,
            ).catchError((Object _) {}),
          );
          // Same as the no-controller case: a socket that refused the frame
          // has not lost the prompt, it has only delayed it.
          // It keeps the id this send was given: if the frame did slip out
          // before the socket failed, the flush is a `duplicate` to the host,
          // not a second run.
          unawaited(
            _queueAndMark(
              message,
              sessionKey,
              selectedRoute,
              reasoningEffort: reasoningEffort,
              taskId: wireTaskId,
              attachments: attachmentPaths,
            ),
          );
          emit(
            // The same calm words; the socket's own error text ("Bad
            // state: Not paired") is not for the reader.
            ErrorEvent(
              kAgentsNotSentNotice,
              code: StreamErrorCodes.connectionLost,
            ),
          );
          emit(const DoneEvent());
          closeOut();
        }
      });
    };

    out.onCancel = () async {
      stopWatchingLedger();
      await sub?.cancel();
      sub = null;
      if (terminated || stopRequested) return;
      // One microtask before the decision, and no timer: a cancel that comes
      // from a page teardown is followed, in the SAME synchronous block, by
      // the streaming handler's dispose — which withdraws the intent. A
      // microtask therefore always runs after that withdrawal, and deciding
      // any earlier would send the stop the teardown never asked for.
      await Future<void>.microtask(() {});
      // Not the user: the run keeps going on the host, and the thread picks it
      // up again from the ledger and the replay when the reader comes back.
      if (!_takeStopIntent(sessionKey)) return;
      stopRequested = true;
      // The user stopped it: it does not start again by itself.
      noteSettled();
      final controller = link.controller.value;
      if (controller == null) return;
      // The thread stops animating even if the terminal this causes never
      // reaches the app (the subscription above is already gone).
      ledger.stopRequested(ledgerKey);
      try {
        await controller.requestStop(sessionKey: sessionKey);
      } catch (error) {
        if (kDebugMode) debugPrint('[agents-adapter] stop failed: $error');
      }
    };

    return out.stream;
  }

  /// True for anything the replay loader owns: a replayed frame of any kind,
  /// and every `user` turn (which only ever exists in a replay).
  static bool _isReplay(AgentsRelayInbound event) => switch (event) {
    AgentsRelayUser() => true,
    AgentsRelayDelta(:final replay) => replay,
    AgentsRelayMessage(:final replay) => replay,
    AgentsRelayReaction(:final replay) => replay,
    AgentsRelayReasoning(:final replay) => replay,
    AgentsRelayTool(:final replay) => replay,
    AgentsRelaySubagent(:final replay) => replay,
    AgentsRelayFile(:final replay) => replay,
    AgentsRelayApprovalRequest(:final replay) => replay,
    AgentsRelayAutomation(:final replay) => replay,
    AgentsRelaySkillProposal(:final replay) => replay, // skill proposals
    AgentsRelayDone(:final isReplay) => isReplay,
    _ => false,
  };

  /// " ✓ exit 0" / " ✗ exit 2" / " ✗ timed out" — the one-line outcome the
  /// verbose view narrates on the reasoning channel.
  static String _toolOutcomeLine(AgentsRelayTool tool) {
    if (tool.timedOut) return ' ✗ timed out\n';
    final exit = tool.exitCode;
    if (tool.failed) {
      return exit != null ? ' ✗ exit $exit\n' : ' ✗ failed\n';
    }
    return exit != null ? ' ✓ exit $exit\n' : ' ✓ done\n';
  }
}

/// `done.reason`s of a failed run that may go on by itself: the run broke
/// (`error`, `failed`) or the host restarted under it. Every other reason
/// (`stopped`, `max_iterations`, `budget_exceeded`, `host_shutdown`, ...)
/// waits for the user.
const Set<String?> _resumableDoneReasons = <String?>{
  'error',
  'failed',
  kAgentsHostRestartedReason,
};

/// The answer text of one turn from its replayed passes, joined the way the
/// replay loader joins them into one row, so the turn this stream finalizes
/// and the row the replay writes are the same text (CHAT-122).
@visibleForTesting
String joinReplayPasses(List<String> passes) {
  final StringBuffer out = StringBuffer();
  for (final String pass in passes) {
    if (pass.trim().isEmpty) continue;
    if (out.isEmpty) {
      out.write(pass);
      continue;
    }
    final String prior = out.toString().trimRight();
    out
      ..clear()
      ..write(prior)
      ..write(agentsPassBreak)
      ..write(pass.trimLeft());
  }
  return out.toString().trim().isEmpty ? '' : out.toString();
}

/// The value a failed [AgentsPendingTasks.record] falls back to.
///
/// A store that cannot be written is not a reason to lose the send: the frame
/// still goes out, the host still answers, and only the reconnect re-send is
/// unavailable for this one message. The record itself is never read, so its
/// contents do not matter — it exists because `catchError` on a
/// `Future<PendingTask>` has to produce one.
PendingTask _unrecorded(String sessionKey, String taskId) => PendingTask(
  taskId: taskId,
  sessionKey: sessionKey,
  prompt: '',
  sentAt: DateTime.now().toUtc(),
);

/// Mints the id that names ONE send on the wire.
///
/// Unique per install without any coordination, and short: the wire contract
/// caps `task_id` at 64 characters. The counter is there because two sends in
/// the same microsecond are possible on a fast machine, and two sends sharing
/// an id would make the host call the second one a duplicate of the first and
/// never run it.
String mintTaskId() {
  _taskSeq = (_taskSeq + 1) & 0xffffff;
  return 't${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '-${_taskSeq.toRadixString(36)}';
}

int _taskSeq = 0;

/// One plain sentence for a `task_ack` rejection.
///
/// The reasons are fixed slugs from the host, never user content, so they can
/// be mapped without escaping. An unknown slug falls back to a sentence that
/// still tells the reader the true thing: it did not arrive.
String _taskRejectionText(String? reason) => switch (reason) {
  'not_provisioned' =>
    'Your host is not signed in for this conversation yet. The message is '
        'queued and goes out as soon as it is.',
  'queue_full' =>
    'Your host is too busy to take the message right now. Send it again in a '
        'moment.',
  'malformed' => 'Your host could not read the message. Nothing ran.',
  _ => 'Your host did not take the message. Nothing ran.',
};

/// Puts a prompt the socket would not take into the per-thread outbox.
///
/// Never throws and never blocks the caller: the stream has already told the
/// reader what happened, and a queue that cannot be written is not a reason to
/// lose the turn twice.
Future<OutboxTask?> _queueForLater(
  String message,
  String sessionKey,
  Future<ChatModelSelection> selectedRoute, {
  String? reasoningEffort,
  String? taskId,
  List<String> attachments = const <String>[],
}) async {
  try {
    ChatModelSelection? route;
    try {
      route = await selectedRoute;
    } catch (_) {
      // No route resolved: the prompt still queues, and the flush sends it
      // with whatever the thread's model is by then.
    }
    return await AgentsTaskOutbox.enqueue(
      sessionKey: sessionKey,
      prompt: message,
      modelId: route?.modelId,
      providerSlug: route?.providerSlug,
      reasoningEffort: route?.reasoningEffort ?? reasoningEffort,
      taskId: taskId,
      attachments: attachments,
      voice: DictationTracker.instance.isSpoken(message),
    );
  } catch (error) {
    if (kDebugMode) {
      debugPrint('[agents-outbox] could not queue the prompt: $error');
    }
    return null;
  }
}

/// Queues the prompt, then marks the bubble it came from.
///
/// The mark is `failed`, not `pending`, and that is deliberate: the imported
/// bubble offers **Retry** only for `failed`
/// (`features/chat/messages/bubble/chrome.dart`, imported — not ours to change), and
/// a queued prompt is exactly the case where the user must be able to ask
/// again. The `queueId` is the outbox entry's own id, so the flush can find
/// the row later and take the mark off.
Future<void> _queueAndMark(
  String message,
  String sessionKey,
  Future<ChatModelSelection> selectedRoute, {
  String? reasoningEffort,
  String? taskId,
  List<String> attachments = const <String>[],
}) async {
  final OutboxTask? task = await _queueForLater(
    message,
    sessionKey,
    selectedRoute,
    reasoningEffort: reasoningEffort,
    taskId: taskId,
    attachments: attachments,
  );
  if (task == null) return;
  await AgentsQueuedMarks.markQueued(
    sessionKey: sessionKey,
    prompt: message,
    queueId: task.localId,
  );
}

/// What kind of [AgentsSendNotice] it is.
enum AgentsSendNoticeKind {
  /// The files of the send cannot go to the host as they are (too large,
  /// too many, empty, or the local copy is gone). Nothing was sent.
  attachmentsRefused,
}

/// One thing a send could not do, for the thread view to tell the user.
@immutable
class AgentsSendNotice {
  const AgentsSendNotice({
    required this.kind,
    required this.sessionKey,
    this.count = 0,
    this.failure,
    this.name,
  });

  final AgentsSendNoticeKind kind;

  /// The thread the send was for. A view shows only its own thread's notices.
  final String sessionKey;

  /// How many items it is about (the files of the send).
  final int count;

  /// Why the files were refused, and which one, when one file is the reason.
  final AgentsAttachmentFailure? failure;
  final String? name;
}

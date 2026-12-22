// Sends the Agents outbox app-wide when the relay link comes back.
//
// The outbox ([AgentsTaskOutbox]) used to be flushed only by a mounted
// AgentsThreadView: its own paired transition, its Retry button and its
// watchdog. This listens to the shared relay link instead, so every queued
// prompt of every thread goes out on the transition into `paired`, whatever
// screen is open. The view keeps its own flush; running both is harmless,
// because a flush holds a per-thread claim and every entry goes out under the
// `task_id` it was given when it was queued, which the host dedupes.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/agents/files/agents_attachments.dart';
import 'package:chuk_chat/features/agents/relay/agents_background_link.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';
import 'package:chuk_chat/features/agents/thread/agents_queued_marks.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';

class AgentsOutboxFlusher {
  AgentsOutboxFlusher._(this._source, this._tick, [this._inbound]);

  static AgentsOutboxFlusher? _instance;

  /// How often a paired link looks for a backed-off entry that came due.
  static const Duration _defaultTick = Duration(seconds: 10);

  /// Starts the app-wide flush. Idempotent, and a no-op in a build without
  /// Agents (`FEATURE_AGENTS` off).
  static void start() {
    if (!kFeatureAgents) return;
    _instance ??= AgentsOutboxFlusher._(
      AgentsRelayLink.instance.controller,
      _defaultTick,
      AgentsRelayLink.instance.inbound,
    ).._attach();
  }

  /// Test seam: start on [source] instead of the shared link, without the
  /// build flag. Replaces a running instance.
  @visibleForTesting
  static AgentsOutboxFlusher startForTest(
    ValueListenable<AgentsRelayController?> source, {
    Duration tick = _defaultTick,
    Stream<AgentsRelayInbound>? inbound,
  }) {
    stopForTest();
    return _instance = AgentsOutboxFlusher._(source, tick, inbound).._attach();
  }

  @visibleForTesting
  static void stopForTest() {
    _instance?._detach();
    _instance = null;
  }

  final ValueListenable<AgentsRelayController?> _source;
  final Duration _tick;
  final Stream<AgentsRelayInbound>? _inbound;
  StreamSubscription<AgentsRelayInbound>? _inboundSub;
  AgentsRelayController? _watched;
  bool _wasPaired = false;
  Timer? _timer;

  void _attach() {
    _source.addListener(_onController);
    _inboundSub = _inbound?.listen(_onInbound);
    _onController();
  }

  void _detach() {
    _source.removeListener(_onController);
    _inboundSub?.cancel();
    _inboundSub = null;
    _unwatch();
  }

  /// The host's `task_ack` for ANY thread. A thread view clears the record
  /// of its own thread; a prompt the app-wide flush sent into another thread
  /// has no view listening, and without this its record would stay, be sent
  /// again on every pairing and finally show as failed although it arrived.
  void _onInbound(AgentsRelayInbound event) {
    if (event is! AgentsRelayTaskAck) {
      _settleFromRun(event);
      return;
    }
    // The host holds the task: whatever still waits under its id in the
    // outbox (a copy queued before a restart, a failed "not confirmed"
    // entry) is done, and its bubble loses the queue mark (CHAT-220).
    if (event.isHeld) {
      unawaited(
        AgentsTaskOutbox.settle(
          event.taskId,
          sessionKey: event.sessionKey,
        ).catchError((Object _) => 0),
      );
    }
    final String? sessionKey = event.sessionKey;
    unawaited(
      (sessionKey == null || sessionKey.isEmpty
              ? AgentsPendingTasks.clearAnywhere(event.taskId)
              : AgentsPendingTasks.clear(sessionKey, event.taskId))
          .catchError((Object _) {}),
    );
  }

  /// Task ids already settled from a run event, so a stream of heartbeats
  /// settles once. Bounded: it is only a guard against repeats.
  final Set<String> _settledFromRun = <String>{};

  /// An answer (or any live sign of the run) came for a thread whose task
  /// lost its `task_ack`: the host holds that task all the same. Settle it,
  /// so a delivered prompt never keeps its queue mark (CHAT-220).
  void _settleFromRun(AgentsRelayInbound event) {
    final String? sessionKey = switch (event) {
      AgentsRelayUserSaved(:final String? sessionKey) => sessionKey,
      AgentsRelayHeartbeat(:final String? sessionKey) => sessionKey,
      AgentsRelayDone(:final String? sessionKey, replay: false) => sessionKey,
      _ => null,
    };
    if (sessionKey == null || sessionKey.isEmpty) return;
    final String? taskId = AgentsRunLedger.instance.runFor(sessionKey)?.taskId;
    if (taskId == null || taskId.isEmpty) return;
    if (_settledFromRun.length > 512) _settledFromRun.clear();
    if (!_settledFromRun.add(taskId)) return;
    unawaited(
      AgentsTaskOutbox.settle(
        taskId,
        sessionKey: sessionKey,
      ).catchError((Object _) => 0),
    );
    unawaited(
      AgentsPendingTasks.clear(sessionKey, taskId).catchError((Object _) {}),
    );
  }

  void _unwatch() {
    _timer?.cancel();
    _timer = null;
    final AgentsRelayController? old = _watched;
    _watched = null;
    _wasPaired = false;
    if (old == null) return;
    try {
      old.state.removeListener(_onState);
    } catch (_) {
      // The view may already have disposed the old transport's notifier.
    }
  }

  void _onController() {
    final AgentsRelayController? next = _source.value;
    if (identical(next, _watched)) return;
    _unwatch();
    _watched = next;
    if (next == null) return;
    next.state.addListener(_onState);
    _onState();
  }

  void _onState() {
    final AgentsRelayController? controller = _watched;
    if (controller == null) return;
    final bool paired = controller.state.value.isPaired;
    if (paired && !_wasPaired) {
      unawaited(flushAllVia(controller, fresh: true));
      // No thread view holds this link (the background link opened it), so
      // nobody else sends the tasks the host never acknowledged.
      if (AgentsBackgroundLink.owns(controller)) {
        unawaited(resendAllVia(controller));
      }
      // A send that failed waits out its backoff, and nothing else would look
      // at the queue again while no thread view is mounted.
      _timer?.cancel();
      _timer = Timer.periodic(_tick, (_) => _onTick(controller));
    } else if (!paired) {
      _timer?.cancel();
      _timer = null;
    }
    _wasPaired = paired;
  }

  Future<void> _onTick(AgentsRelayController controller) async {
    if (!identical(controller, _watched)) return;
    if (!controller.state.value.isPaired) return;
    try {
      if (await AgentsTaskOutbox.anyDue()) await flushAllVia(controller);
    } catch (error) {
      if (kDebugMode) debugPrint('[agents-outbox] tick failed: $error');
    }
  }

  /// Every thread's queued prompts through [controller], each into the thread
  /// it was typed in. Never throws. Returns how many went out.
  ///
  /// [fresh] is for the moment the link came back: then every queued prompt
  /// goes out at once, also one that still waits out a backoff from the old
  /// link (CHAT-220).
  static Future<int> flushAllVia(
    AgentsRelayController controller, {
    bool fresh = false,
  }) async {
    try {
      final int sent = await AgentsTaskOutbox.flushAll(
        (OutboxTask task) => sendQueued(controller, task),
        ignoreBackoff: fresh,
      );
      if (sent > 0 && kDebugMode) {
        debugPrint('[agents-outbox] sent $sent queued prompt(s)');
      }
      return sent;
    } catch (error) {
      if (kDebugMode) debugPrint('[agents-outbox] flushAll failed: $error');
      return 0;
    }
  }

  /// Sends again, in every thread, the tasks the host never acknowledged,
  /// with their original `task_id`. Never throws. Returns how many went out.
  static Future<int> resendAllVia(AgentsRelayController controller) async {
    var sent = 0;
    try {
      for (final String sessionKey in await AgentsPendingTasks.sessionKeys()) {
        sent += await AgentsPendingTasks.resend(sessionKey, (task) async {
          if (!controller.state.value.isPaired) {
            throw StateError('the link went down during the re-send');
          }
          AgentsRunLedger.instance.taskSent(sessionKey, task.taskId);
          await controller.sendTask(
            task.prompt,
            sessionKey: sessionKey,
            modelId: task.modelId,
            providerSlug: task.providerSlug,
            reasoningEffort: task.reasoningEffort,
            taskId: task.taskId,
            attachments: task.blobIds,
            voice: task.voice,
          );
        });
      }
    } catch (error) {
      if (kDebugMode) debugPrint('[agents-pending] resendAll failed: $error');
    }
    return sent;
  }

  /// Sends one queued prompt into the thread it was typed in.
  ///
  /// The outbox drops the entry as soon as this returns, and a returned
  /// `send()` is no proof the host has the prompt: a half-open socket takes
  /// the frame and nobody reads it. So the prompt is first handed to
  /// [AgentsPendingTasks] under its `task_id`, the record a live send writes.
  /// That record is cleared by the host's `task_ack` and re-sent with the same
  /// id on the next pairing. The id is the one stored on the entry
  /// ([OutboxTask.taskId]), so two flushes of one entry are one task to the
  /// host.
  ///
  /// Throws [OutboxSendDeferred] when [controller] is not paired: the entry
  /// stays queued and no attempt is counted.
  static Future<void> sendQueued(
    AgentsRelayController controller,
    OutboxTask task,
  ) async {
    if (!controller.state.value.isPaired) throw const OutboxSendDeferred();
    try {
      await _sendQueuedOnLink(controller, task);
    } on OutboxSendDeferred {
      rethrow;
    } on OutboxSendRefused {
      rethrow;
    } catch (_) {
      // The link went down under the send: that is not the prompt's fault.
      // It stays queued with no attempt counted, and the next pairing sends
      // it (CHAT-220).
      if (!controller.state.value.isPaired) {
        throw const OutboxSendDeferred('the link went down during the send');
      }
      rethrow;
    }
  }

  static Future<void> _sendQueuedOnLink(
    AgentsRelayController controller,
    OutboxTask task,
  ) async {
    final String taskId = task.taskId;
    // The files go first, sealed on this device until now; the task names
    // them only once every one of them is complete on the host.
    final List<String> blobIds = await uploadQueuedAttachments(
      controller,
      task,
    );
    await AgentsPendingTasks.record(
      sessionKey: task.sessionKey,
      taskId: taskId,
      prompt: task.prompt,
      modelId: task.modelId,
      providerSlug: task.providerSlug,
      reasoningEffort: task.reasoningEffort,
      blobIds: blobIds,
      voice: task.voice,
    );
    AgentsRunLedger.instance.taskSent(task.sessionKey, taskId);
    await controller.sendTask(
      task.prompt,
      sessionKey: task.sessionKey,
      modelId: task.modelId,
      providerSlug: task.providerSlug,
      reasoningEffort: task.reasoningEffort,
      taskId: taskId,
      attachments: blobIds,
      voice: task.voice,
    );
    // It is on the wire and tracked until the host acknowledges it: the
    // bubble stops saying "waiting" and stops offering Retry.
    await AgentsQueuedMarks.clearMark(
      sessionKey: task.sessionKey,
      queueId: task.localId,
    );
  }

  /// Uploads [task]'s local files and returns their `blob_id`s, or the ids
  /// the host already holds. A link that cannot take the frames defers the
  /// entry (no attempt counted). A selection the user must change (too
  /// large, too many, empty, gone) fails the entry at once and raises the
  /// same `attachmentsRefused` notice as a live send; any other failure
  /// counts as one attempt.
  static Future<List<String>> uploadQueuedAttachments(
    AgentsRelayController controller,
    OutboxTask task,
  ) async {
    if (task.attachments.isEmpty) return task.blobIds;
    try {
      return await AgentsAttachmentPaths.upload(
        controller,
        sessionKey: task.sessionKey,
        paths: task.attachments,
      );
    } on AgentsAttachmentException catch (error) {
      if (error.failure == AgentsAttachmentFailure.notSent) {
        throw const OutboxSendDeferred('attachments could not be sent');
      }
      if (error.isUserFixable) {
        AgentsChatTransport.notify(
          AgentsSendNotice(
            kind: AgentsSendNoticeKind.attachmentsRefused,
            sessionKey: task.sessionKey,
            count: task.attachments.length,
            failure: error.failure,
            name: error.name,
          ),
        );
        throw OutboxSendRefused(
          agentsAttachmentRefusalText(error.failure, name: error.name),
        );
      }
      throw StateError('attachments: ${error.failure.name}');
    }
  }
}

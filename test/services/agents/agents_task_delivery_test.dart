import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/agents/thread/agents_queued_marks.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';

import '../../support/fake_relay_controller.dart';

/// A message sent at 04:49 was gone. The app drew a sent bubble and a typing
/// indicator that never resolved; the host had no run row and no log line. The
/// frame had reached a host that was not provisioned for the current controller
/// session, and that host dropped it with no run, no error and no word of any
/// kind — which looks exactly like a frame that never left the phone.
///
/// These are the app's half of the fix. A task now names itself with a
/// `task_id`, the host answers every one with a `task_ack`, and anything the
/// app has no ack for is re-sent with the SAME id, which the host dedupes. "No
/// ack" therefore means one thing only: it never arrived.
void main() {
  const String sessionKey = 'thread-1';
  late FakeRelayController controller;
  late Map<String, String> disk;
  late Map<String, List<Map<String, dynamic>>> transcript;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ChatModelSelectionService.instance.clearMemoryForTesting();
    await VerboseService.instance.setEnabled(false);
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    controller = FakeRelayController();
    AgentsRelayLink.instance.bind(controller);
    AgentsRelayLink.instance.sessionKey.value = sessionKey;

    disk = <String, String>{};
    AgentsTaskOutbox.resetForTest();
    AgentsTaskOutbox.read = (String key) async => disk[key];
    AgentsTaskOutbox.write = (String key, String value) async =>
        disk[key] = value;
    AgentsTaskOutbox.delete = (String key) async => disk.remove(key);

    transcript = <String, List<Map<String, dynamic>>>{
      sessionKey: <Map<String, dynamic>>[
        <String, dynamic>{'sender': 'user', 'text': 'do the thing'},
      ],
    };
    AgentsQueuedMarks.readRows = (String key) => transcript[key];
    AgentsQueuedMarks.writeRows = (
      String key,
      List<Map<String, dynamic>> rows,
    ) async => transcript[key] = rows;
  });

  tearDown(() async {
    AgentsTaskOutbox.read = null;
    AgentsTaskOutbox.write = null;
    AgentsTaskOutbox.delete = null;
    AgentsQueuedMarks.readRows = null;
    AgentsQueuedMarks.writeRows = null;
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    await VerboseService.instance.setEnabled(false);
  });

  /// Starts one user message and returns the events the adapter yields for it.
  /// The subscription is left open so the test can feed acks into it.
  ({
    List<ChatStreamEvent> seen,
    Future<void> Function() cancel,
    bool Function() closedFn,
  })
  send() {
    final List<ChatStreamEvent> seen = <ChatStreamEvent>[];
    var closed = false;
    final sub = AgentsChatTransport.sendStreamingChat(
      accessToken: 'token',
      message: 'do the thing',
      modelId: 'gpt-5',
      providerSlug: 'openai',
      chatId: sessionKey,
      reasoningEffort: 'low',
    ).listen(seen.add, onDone: () => closed = true);
    return (
      seen: seen,
      cancel: () async => sub.cancel(),
      closedFn: () => closed,
    );
  }

  /// What the app has no `task_ack` for, in this thread.
  Future<List<PendingTask>> unacknowledged() =>
      AgentsPendingTasks.pendingFor(sessionKey);

  /// Stands in for the reconnect: sends everything still unacknowledged again,
  /// exactly as the thread view does on the transition into `paired`.
  Future<int> reconnectAndResend() =>
      AgentsPendingTasks.resend(sessionKey, (PendingTask task) async {
        await controller.sendTask(
          task.prompt,
          sessionKey: sessionKey,
          modelId: task.modelId,
          providerSlug: task.providerSlug,
          reasoningEffort: task.reasoningEffort,
          taskId: task.taskId,
        );
      });

  test('the ack names the request, the frames the run: the live answer '
      'still reaches the stream (CHAT-118)', () async {
    final out = send();
    await _drain();
    final String taskId = controller.taskIds.single!;
    // A run that was already working in the thread before the ack.
    controller.emit(
      debugRouteAgentsRelay(
        const AgentsRelayDelta('not mine'),
        sessionKey: sessionKey,
        runId: 'run-old',
      ),
    );
    // The host's ack carries its request id, not the run id.
    controller.emit(
      debugRouteAgentsRelay(
        AgentsRelayTaskAck(
          taskId: taskId,
          status: 'accepted',
          sessionKey: sessionKey,
          runId: 'task-358',
        ),
        sessionKey: sessionKey,
      ),
    );
    // The new run's frames: this stream's answer.
    controller.emit(
      debugRouteAgentsRelay(
        const AgentsRelayDelta('mine'),
        sessionKey: sessionKey,
        runId: 'run-new',
      ),
    );
    // The old run goes on writing: still not this stream's.
    controller.emit(
      debugRouteAgentsRelay(
        const AgentsRelayDelta('still not mine'),
        sessionKey: sessionKey,
        runId: 'run-old',
      ),
    );
    await _drain();
    // CHAT-123: nothing of the pass shows while it is written.
    expect(out.seen.whereType<ContentEvent>(), isEmpty);
    controller.emit(
      debugRouteAgentsRelay(
        const AgentsRelayDone(reason: 'finished', sessionKey: sessionKey),
        sessionKey: sessionKey,
        runId: 'run-new',
      ),
    );
    await _drain();
    final List<String> text = <String>[
      for (final ChatStreamEvent e in out.seen)
        if (e is ContentEvent) e.text,
    ];
    expect(text.join(), 'mine');
    expect(AgentsRunLedger.instance.runFor(sessionKey)?.runId, 'run-new');
    await out.cancel();
  });

  test(
    'only the confirmed answer is shown after tools and status updates',
    () async {
      final out = send();
      await _drain();
      controller.emit(
        AgentsRelayTaskAck(
          taskId: controller.taskIds.single!,
          status: 'accepted',
          sessionKey: sessionKey,
        ),
      );
      controller.emit(const AgentsRelayDelta('Let me '));
      controller.emit(const AgentsRelayDelta('look.'));
      controller.emit(const AgentsRelayHeartbeat(seq: 1));
      await _drain();
      expect(out.seen.whereType<ContentEvent>(), isEmpty);

      controller.emit(const AgentsRelayTool('shell', status: 'done'));
      controller.emit(const AgentsRelayDelta('Found '));
      controller.emit(const AgentsRelayReasoning('checking'));
      controller.emit(const AgentsRelayDelta('it.'));
      await _drain();
      expect(out.seen.whereType<ContentEvent>(), isEmpty);
      expect(out.seen.whereType<FinalContentEvent>(), isEmpty);
      expect(
        AgentsRunLedger.instance.runFor(sessionKey)?.liveMessages,
        isEmpty,
      );
      controller.emit(
        const AgentsRelayDone(
          reason: 'finished',
          sessionKey: sessionKey,
          finalAnswer: 'Verified result.',
        ),
      );
      await _drain();
      expect(out.seen.whereType<ContentEvent>(), isEmpty);
      expect(
        out.seen.whereType<FinalContentEvent>().single.text,
        'Verified result.',
      );
      expect(out.seen.last, isA<DoneEvent>());
      expect(out.closedFn(), isTrue);
    },
  );

  test('stopping a run never publishes an unfinished answer', () async {
    final out = send();
    await _drain();
    controller.emit(const AgentsRelayDelta('unfinished'));
    controller.emit(const AgentsRelayDone(reason: 'interrupted'));
    await _drain();
    expect(out.seen.whereType<ContentEvent>(), isEmpty);
    expect(out.seen.whereType<FinalContentEvent>(), isEmpty);
    expect(out.closedFn(), isTrue);
  });

  test('a task sent across a host restart arrives exactly once', () async {
    final out = send();
    await _drain();

    // One frame went out, it names itself, and the app knows it is unanswered.
    expect(controller.tasks, <String>['do the thing']);
    final String taskId = controller.taskIds.single!;
    expect(taskId, isNotEmpty);
    expect((await unacknowledged()).single.taskId, taskId);

    // The socket dies before any ack. Nothing comes back at all — which is
    // precisely the state the app could not see before.
    expect(out.seen, isEmpty);

    // The reconnect re-sends it, once, with the SAME id.
    expect(await reconnectAndResend(), 1);
    expect(controller.tasks, <String>['do the thing', 'do the thing']);
    expect(controller.taskIds, <String?>[taskId, taskId]);

    // The host had it all along and says so. A duplicate must paint NOTHING:
    // the answer is coming from the first attempt, and a second bubble here
    // would be this fix creating the duplicate it exists to prevent.
    controller.emit(
      AgentsRelayTaskAck(
        taskId: taskId,
        status: 'duplicate',
        sessionKey: sessionKey,
        runId: 'run-1',
      ),
    );
    await _drain();
    expect(out.seen, isEmpty);
    expect(await unacknowledged(), isEmpty);

    await out.cancel();
  });

  test(
    'every distinct send mints its own id, so no send is dedupe-swallowed',
    () async {
      // The host dedupes strictly: a second frame with an id it has already
      // taken is answered `duplicate` and is NOT run. A tool-loop pass, a
      // regenerate and a continue each come through as a real send that must
      // run, so sharing one id across them would leave the second one silently
      // undone — the very failure this mechanism exists to remove.
      final first = send();
      await _drain();
      final String firstId = controller.taskIds.single!;
      controller.emit(
        AgentsRelayTaskAck(
          taskId: firstId,
          status: 'accepted',
          sessionKey: sessionKey,
        ),
      );
      await _drain();
      await first.cancel();

      final second = send();
      await _drain();
      expect(controller.taskIds, hasLength(2));
      expect(controller.taskIds.last, isNot(firstId));
      await second.cancel();
    },
  );

  test(
    'an accepted ack before the reconnect means no re-send at all',
    () async {
      final out = send();
      await _drain();
      final String taskId = controller.taskIds.single!;

      controller.emit(
        AgentsRelayTaskAck(
          taskId: taskId,
          status: 'accepted',
          sessionKey: sessionKey,
          runId: 'run-1',
        ),
      );
      await _drain();

      // The host holds it, so there is nothing left to re-send.
      expect(await unacknowledged(), isEmpty);
      expect(await reconnectAndResend(), 0);
      expect(controller.tasks, <String>['do the thing']);
      expect(
        AgentsRunLedger.instance.runFor(sessionKey)?.taskAcknowledged,
        true,
      );

      await out.cancel();
    },
  );

  test('a task with no ack and no run surfaces as a failed send', () async {
    final AgentsRunLedger ledger = AgentsRunLedger.instance;
    final DateTime t0 = DateTime(2026, 9, 13, 4, 49);
    final List<String> resends = <String>[];
    ledger.onTaskUnacknowledged = resends.add;
    addTearDown(() => ledger.onTaskUnacknowledged = null);

    ledger.begin(sessionKey);
    ledger.taskSent(sessionKey, 'task-1', at: t0);

    // Nothing arrives: no ack, no heartbeat, no run. Well inside the window
    // the app waits — a slow round trip is not a lost frame.
    ledger.sweep(now: t0.add(const Duration(seconds: 3)));
    expect(resends, isEmpty);
    expect(ledger.isRunning(sessionKey), isTrue);

    // Past the window it is sent again rather than waited on, twice, and then
    // the thread says what happened instead of spinning for ever.
    ledger.sweep(now: t0.add(const Duration(seconds: 9)));
    ledger.sweep(now: t0.add(const Duration(seconds: 18)));
    expect(resends, <String>[sessionKey, sessionKey]);
    expect(ledger.isRunning(sessionKey), isTrue);

    ledger.sweep(now: t0.add(const Duration(seconds: 27)));
    final AgentsRun run = ledger.runFor(sessionKey)!;
    expect(run.running, isFalse);
    expect(run.outcome, AgentsRunOutcome.notDelivered);
    expect(run.endedWithoutAnswer, isTrue);
    expect(agentsRunEndNotice(run.outcome!), contains('Not sent yet'));
  });

  test('the second silence drops the socket instead of a third send', () async {
    // 2026-11-13: the host had ended this device's session. Every send on
    // the paired socket was dropped, so a third send there was useless.
    final AgentsRunLedger ledger = AgentsRunLedger.instance;
    final DateTime t0 = DateTime(2026, 11, 13, 1, 47);
    final List<String> resends = <String>[];
    final List<String> refreshes = <String>[];
    ledger.onTaskUnacknowledged = resends.add;
    ledger.onLinkSuspect = refreshes.add;
    addTearDown(() {
      ledger.onTaskUnacknowledged = null;
      ledger.onLinkSuspect = null;
    });

    ledger.begin(sessionKey);
    ledger.taskSent(sessionKey, 'task-1', at: t0);
    ledger.sweep(now: t0.add(const Duration(seconds: 9)));
    expect(resends, <String>[sessionKey]);
    expect(refreshes, isEmpty);

    ledger.sweep(now: t0.add(const Duration(seconds: 18)));
    expect(resends, <String>[sessionKey]);
    expect(refreshes, <String>[sessionKey]);

    // The new dial gets its own time before the window counts again.
    ledger.sweep(now: t0.add(const Duration(seconds: 27)));
    expect(ledger.isRunning(sessionKey), isTrue);

    // The reconnect sent the task again and the host confirms it.
    ledger.taskSent(
      sessionKey,
      'task-1',
      at: t0.add(const Duration(seconds: 28)),
    );
    ledger.taskAcknowledged(sessionKey, taskId: 'task-1');
    ledger.sweep(now: t0.add(const Duration(seconds: 60)));
    expect(ledger.isRunning(sessionKey), isTrue);
    expect(refreshes, <String>[sessionKey]);
  });

  test('a send the ledger gives up on ends the open stream', () async {
    // The ack window ran out three times: the ledger ends the run as
    // notDelivered with no frame from the host. The stream must end too, or
    // the bubble counts "Did not reach your computer" for ever.
    final out = send();
    await _drain();
    expect(controller.tasks, <String>['do the thing']);
    final AgentsRunLedger ledger = AgentsRunLedger.instance;
    final DateTime t0 = DateTime.now();

    ledger.sweep(now: t0.add(const Duration(seconds: 9)));
    ledger.sweep(now: t0.add(const Duration(seconds: 18)));
    await _drain();
    expect(out.seen, isEmpty);
    expect(ledger.isRunning(sessionKey), isTrue);

    ledger.sweep(now: t0.add(const Duration(seconds: 27)));
    await _drain();
    expect(ledger.runFor(sessionKey)?.outcome, AgentsRunOutcome.notDelivered);
    final ErrorEvent error = out.seen.whereType<ErrorEvent>().single;
    expect(error.code, StreamErrorCodes.connectionLost);
    expect(error.message, agentsRunEndNotice(AgentsRunOutcome.notDelivered));
    expect(out.seen.last, isA<DoneEvent>());
    expect(out.seen.whereType<DoneEvent>(), hasLength(1));
    expect(out.closedFn(), isTrue);

    // A frame that lands after the give-up changes nothing.
    controller.emit(const AgentsRelayDelta('late'));
    await _drain();
    expect(out.seen.whereType<ContentEvent>(), isEmpty);
  });

  test('with no link the message waits: calm words, no failure, no raw '
      'error', () async {
    // The phone has not dialled yet (app just opened, network changed).
    AgentsRelayLink.instance.reset();
    final out = send();
    await _drain();

    final ErrorEvent error = out.seen.whereType<ErrorEvent>().single;
    // One calm sentence: it is not sent yet and the app sends it on its own.
    expect(error.message, agentsRunEndNotice(AgentsRunOutcome.notDelivered));
    expect(error.message, isNot(contains('Bad state')));
    expect(error.message, isNot(contains('host')));
    expect(error.message.toLowerCase(), isNot(contains('fail')));
    expect(error.code, StreamErrorCodes.connectionLost);
    expect(out.seen.last, isA<DoneEvent>());
    expect(out.closedFn(), isTrue);

    // Queued is not failed: the thread writes no "This run failed" line.
    final AgentsRun? run = AgentsRunLedger.instance.runFor(sessionKey);
    expect(run?.outcome, AgentsRunOutcome.notDelivered);
    expect(run?.reason, kAgentsQueuedReason);

    // It waits in the outbox for the next pairing.
    final List<OutboxTask> queued = await AgentsTaskOutbox.pendingFor(
      sessionKey,
    );
    expect(queued.single.prompt, 'do the thing');
  });

  test('a heartbeat proves the task arrived, so it is never re-sent', () async {
    final AgentsRunLedger ledger = AgentsRunLedger.instance;
    final DateTime t0 = DateTime(2026, 9, 13, 4, 49);
    final List<String> resends = <String>[];
    ledger.onTaskUnacknowledged = resends.add;
    addTearDown(() => ledger.onTaskUnacknowledged = null);

    ledger.begin(sessionKey);
    ledger.taskSent(sessionKey, 'task-1', at: t0);
    // An old host sends heartbeats and no `task_ack`. That is proof enough:
    // the rule is the positively-detectable state, not a timer on the spinner.
    ledger.heartbeat(sessionKey);

    ledger.sweep(now: t0.add(const Duration(seconds: 30)));
    expect(resends, isEmpty);
    expect(ledger.isRunning(sessionKey), isTrue);
  });

  test(
    'a rejected ack clears the spinner and is retried after re-provisioning',
    () async {
      final out = send();
      await _drain();
      final String taskId = controller.taskIds.single!;

      controller.emit(
        AgentsRelayTaskAck(
          taskId: taskId,
          status: 'rejected',
          sessionKey: sessionKey,
          reason: 'not_provisioned',
        ),
      );
      await _drain();

      // The spinner goes: the run is over and the stream closed.
      expect(AgentsRunLedger.instance.isRunning(sessionKey), isFalse);
      expect(
        AgentsRunLedger.instance.runFor(sessionKey)?.outcome,
        AgentsRunOutcome.notDelivered,
      );
      final ErrorEvent error = out.seen.whereType<ErrorEvent>().single;
      expect(error.code, StreamErrorCodes.connectionLost);
      expect(error.message, contains('not signed in'));
      expect(out.seen.last, isA<DoneEvent>());

      // A frame the host refused is never blindly re-sent: re-sending it would
      // be refused for the same reason, for ever.
      expect(await unacknowledged(), isEmpty);
      expect(await reconnectAndResend(), 0);

      // It waits in the outbox instead, and the bubble offers Retry.
      final List<OutboxTask> queued = await AgentsTaskOutbox.pendingFor(
        sessionKey,
      );
      expect(queued.single.prompt, 'do the thing');
      expect(transcript[sessionKey]!.single['status'], 'pending');

      // The next pairing provisions the account and then flushes: the prompt
      // goes out without the user pressing anything.
      final int flushed = await AgentsTaskOutbox.flush(sessionKey, (
        OutboxTask task,
      ) async {
        await controller.sendTask(task.prompt, sessionKey: sessionKey);
      });
      expect(flushed, 1);
      expect(controller.tasks, <String>['do the thing', 'do the thing']);

      await out.cancel();
    },
  );

  group('a turn whose done was missed (app in the background) — CHAT-122', () {
    /// Sends, has the host accept it, and makes the run older than the idle
    /// header grace, as it is after minutes in the background.
    Future<
      ({
        List<ChatStreamEvent> seen,
        Future<void> Function() cancel,
        bool Function() closedFn,
      })
    >
    sentAndAway() async {
      final out = send();
      await _drain();
      controller.emit(
        AgentsRelayTaskAck(
          taskId: controller.taskIds.single!,
          status: 'accepted',
          sessionKey: sessionKey,
        ),
      );
      await _drain();
      AgentsRunLedger.instance.runFor(sessionKey)!.startedAt = DateTime.now()
          .subtract(const Duration(minutes: 5));
      return out;
    }

    test(
      'the replay after the idle header ends the turn with the answer',
      () async {
        final out = await sentAndAway();
        controller.emit(
          const AgentsRelayRunState(sessionKey: sessionKey, state: 'idle'),
        );
        await _drain();
        // The idle header alone does not end it as lost: the answer follows.
        expect(out.closedFn(), isFalse);
        expect(AgentsRunLedger.instance.isRunning(sessionKey), isTrue);

        controller.emit(const AgentsRelayUser('do the thing', mid: 7));
        controller.emit(
          const AgentsRelayDelta('First pass.', replay: true, mid: 8),
        );
        controller.emit(
          const AgentsRelayDelta('Here is the answer.', replay: true, mid: 9),
        );
        controller.emit(
          const AgentsRelayDone(
            replay: true,
            reason: 'replay',
            sessionKey: sessionKey,
          ),
        );
        await _drain();

        final FinalContentEvent fin = out.seen
            .whereType<FinalContentEvent>()
            .single;
        expect(fin.text, 'First pass.\n\nHere is the answer.');
        expect(out.seen.whereType<ErrorEvent>(), isEmpty);
        expect(out.seen.last, isA<DoneEvent>());
        expect(out.closedFn(), isTrue);
        final run = AgentsRunLedger.instance.runFor(sessionKey)!;
        expect(run.running, isFalse);
        expect(run.outcome, AgentsRunOutcome.answered);
      },
    );

    test(
      'a replay with no answer for the turn ends it with the lost line',
      () async {
        final out = await sentAndAway();
        controller.emit(
          const AgentsRelayRunState(sessionKey: sessionKey, state: 'idle'),
        );
        controller.emit(const AgentsRelayUser('do the thing', mid: 7));
        controller.emit(
          const AgentsRelayDone(
            replay: true,
            reason: 'replay',
            sessionKey: sessionKey,
          ),
        );
        await _drain();
        final ErrorEvent error = out.seen.whereType<ErrorEvent>().single;
        expect(error.message, agentsRunEndNotice(AgentsRunOutcome.lost));
        // No retryable code: a retry would send the task a second time.
        expect(error.code, isNull);
        expect(out.closedFn(), isTrue);
      },
    );

    test('another thread\'s replay does not end this turn', () async {
      final out = await sentAndAway();
      controller.emit(
        const AgentsRelayRunState(sessionKey: 'other', state: 'idle'),
      );
      controller.emit(const AgentsRelayDelta('not mine', replay: true));
      controller.emit(
        const AgentsRelayDone(
          replay: true,
          reason: 'replay',
          sessionKey: 'other',
        ),
      );
      await _drain();
      expect(out.seen, isEmpty);
      expect(out.closedFn(), isFalse);
      await out.cancel();
    });

    test('a run the ceiling gives up on ends the open stream', () async {
      final out = await sentAndAway();
      final AgentsRunLedger ledger = AgentsRunLedger.instance;
      ledger.markLost(sessionKey);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await _drain();
      final ErrorEvent error = out.seen.whereType<ErrorEvent>().single;
      expect(error.message, agentsRunEndNotice(AgentsRunOutcome.lost));
      expect(out.closedFn(), isTrue);
    });

    test('an answer the thread view saw ends the stream with it', () async {
      final out = await sentAndAway();
      AgentsRunLedger.instance.finish(
        sessionKey,
        finalAnswer: 'seen by the thread view',
        reason: 'finished',
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await _drain();
      expect(
        out.seen.whereType<FinalContentEvent>().single.text,
        'seen by the thread view',
      );
      expect(out.closedFn(), isTrue);
    });
  });
}

/// Lets the adapter's internal handler chain settle.
Future<void> _drain() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

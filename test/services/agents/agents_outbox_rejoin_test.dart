// CHAT-220: the outbox when the link comes back, and the queue mark of a
// prompt the host already holds.
//
//  * Every queued prompt goes out the moment the link is back, with no user
//    action: also one that still waits out a backoff from the old link, and
//    one the host never confirmed.
//  * A send that fails because the link went down is not the prompt's fault:
//    no attempt is counted.
//  * A prompt the host holds (its `task_ack`, or a live sign of its run)
//    leaves the outbox, and its bubble loses "Waiting for network".
//  * A stale copy of the rows cannot put a cleared mark back.
//  * After a restart the outbox may hold a prompt the host already has: it
//    goes out once more under the same `task_id`, the host answers
//    `duplicate`, and the mark comes off. Nothing runs twice.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/storage/agents_outbox_flusher.dart';
import 'package:chuk_chat/features/agents/thread/agents_queued_marks.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';

import '../../support/fake_relay_controller.dart';

void main() {
  late Map<String, String> disk;
  late Map<String, List<Map<String, dynamic>>> transcripts;
  late ValueNotifier<AgentsRelayController?> link;
  late FakeRelayController controller;
  late DateTime clock;

  setUp(() {
    disk = <String, String>{};
    transcripts = <String, List<Map<String, dynamic>>>{};
    clock = DateTime.utc(2026, 12, 8, 19, 34);
    AgentsTaskOutbox.resetForTest();
    AgentsTaskOutbox.now = () => clock;
    AgentsTaskOutbox.read = (key) async => disk[key];
    AgentsTaskOutbox.write = (key, value) async => disk[key] = value;
    AgentsTaskOutbox.delete = (key) async => disk.remove(key);
    AgentsTaskOutbox.readKeys = (prefix) async => <String>[
      for (final String key in disk.keys)
        if (key.startsWith(prefix)) key,
    ];
    AgentsQueuedMarks.debugReset();
    AgentsQueuedMarks.readRows = (session) => <Map<String, dynamic>>[
      for (final Map<String, dynamic> row
          in transcripts[session] ?? const <Map<String, dynamic>>[])
        Map<String, dynamic>.from(row),
    ];
    AgentsQueuedMarks.writeRows = (session, rows) async =>
        transcripts[session] = rows;
    AgentsRunLedger.instance.reset();
    link = ValueNotifier<AgentsRelayController?>(null);
    controller = FakeRelayController();
  });

  tearDown(() {
    AgentsOutboxFlusher.stopForTest();
    AgentsTaskOutbox.now = () => DateTime.now().toUtc();
    AgentsTaskOutbox.read = null;
    AgentsTaskOutbox.write = null;
    AgentsTaskOutbox.delete = null;
    AgentsTaskOutbox.readKeys = null;
    AgentsQueuedMarks.readRows = null;
    AgentsQueuedMarks.writeRows = null;
    AgentsQueuedMarks.debugReset();
    AgentsRunLedger.instance.reset();
    link.dispose();
  });

  Future<void> settle() async {
    for (int i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void pair(FakeRelayController c) =>
      c.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));

  /// A user bubble for [prompt], queued under [queueId].
  void bubble(String session, String prompt, String queueId) {
    transcripts[session] = <Map<String, dynamic>>[
      <String, dynamic>{
        'sender': 'user',
        'text': prompt,
        'status': 'pending',
        'queueId': queueId,
      },
    ];
  }

  Map<String, dynamic> userRow(String session) => transcripts[session]!.first;

  group('the link comes back (requirement 4)', () {
    test('a prompt that still waits out a backoff goes out at once', () async {
      final OutboxTask task = await AgentsTaskOutbox.enqueue(
        sessionKey: 't',
        prompt: 'nach dem drop',
      );
      // The old link failed it once: it waits before the next try.
      await AgentsTaskOutbox.markAttempt('t', task.localId, 'socket error');
      expect(
        (await AgentsTaskOutbox.pendingFor('t')).single.isDue(clock),
        isFalse,
      );

      AgentsOutboxFlusher.startForTest(link, inbound: controller.inbound);
      link.value = controller;
      pair(controller);
      await settle();

      expect(controller.tasks, <String>['nach dem drop']);
      expect(await AgentsTaskOutbox.pendingFor('t'), isEmpty);
    });

    test(
      'a send that fails because the link dropped counts no attempt',
      () async {
        await AgentsTaskOutbox.enqueue(sessionKey: 't', prompt: 'x');
        pair(controller);
        controller.taskError = StateError('socket closed');
        // The link goes down while the frame is on its way.
        controller.onSendTask = () => controller.set(
          const AgentsRelayState(phase: AgentsRelayPhase.closed),
        );
        await AgentsOutboxFlusher.flushAllVia(controller);

        final OutboxTask left = (await AgentsTaskOutbox.pendingFor('t')).single;
        expect(left.attempts, 0);
        expect(left.failed, isFalse);
        expect(left.isDue(clock), isTrue);
      },
    );

    test(
      'a prompt the host never confirmed goes out again on its own',
      () async {
        final OutboxTask entry = await AgentsTaskOutbox.enqueue(
          sessionKey: 't',
          prompt: 'nie bestaetigt',
          taskId: 'task-1',
          failed: true,
          lastError: AgentsPendingTasks.notConfirmedError,
        );
        bubble('t', 'nie bestaetigt', entry.localId);

        AgentsOutboxFlusher.startForTest(link, inbound: controller.inbound);
        link.value = controller;
        pair(controller);
        await settle();

        expect(controller.taskIds, <String?>['task-1']);
        expect(await AgentsTaskOutbox.pendingFor('t'), isEmpty);
        expect(userRow('t')['queueId'], isNull);
        expect(userRow('t')['status'], 'sent');
      },
    );

    test('a prompt the user must change stays failed', () async {
      await AgentsTaskOutbox.enqueue(
        sessionKey: 't',
        prompt: 'zu gross',
        failed: true,
        lastError: 'attachments too large',
      );
      AgentsOutboxFlusher.startForTest(link, inbound: controller.inbound);
      link.value = controller;
      pair(controller);
      await settle();
      expect(controller.tasks, isEmpty);
    });
  });

  group('a prompt the host holds loses its queue mark', () {
    test('on the task_ack', () async {
      final OutboxTask entry = await AgentsTaskOutbox.enqueue(
        sessionKey: 't',
        prompt: 'hallo',
        taskId: 'task-7',
        failed: true,
        lastError: 'not sent',
      );
      bubble('t', 'hallo', entry.localId);
      AgentsOutboxFlusher.startForTest(link, inbound: controller.inbound);
      link.value = controller;
      await settle();

      controller.emit(
        const AgentsRelayTaskAck(
          taskId: 'task-7',
          status: 'accepted',
          sessionKey: 't',
        ),
      );
      await settle();

      expect(await AgentsTaskOutbox.pendingFor('t'), isEmpty);
      expect(userRow('t')['status'], 'sent');
      expect(userRow('t')['queueId'], isNull);
    });

    test('at the latest when the run answers, with no task_ack', () async {
      final OutboxTask entry = await AgentsTaskOutbox.enqueue(
        sessionKey: 't',
        prompt: 'hallo',
        taskId: 'task-8',
        failed: true,
        lastError: 'not sent',
      );
      bubble('t', 'hallo', entry.localId);
      AgentsRunLedger.instance
        ..begin('t')
        ..taskSent('t', 'task-8');
      AgentsOutboxFlusher.startForTest(link, inbound: controller.inbound);
      link.value = controller;
      await settle();

      // The ack was lost; the answer of the run comes all the same.
      controller.emit(
        const AgentsRelayDone(finalAnswer: 'Antwort', sessionKey: 't'),
      );
      await settle();

      expect(await AgentsTaskOutbox.pendingFor('t'), isEmpty);
      expect(userRow('t')['queueId'], isNull);
    });

    test('a stale copy of the rows cannot put a cleared mark back', () async {
      bubble('t', 'hallo', 'q-1');
      await AgentsQueuedMarks.clearMark(sessionKey: 't', queueId: 'q-1');
      expect(AgentsQueuedMarks.isCleared('q-1'), isTrue);
      // A new mark of the same id (a real new queueing) is not blocked.
      bubble('t', 'hallo', 'q-1');
      await AgentsQueuedMarks.markQueued(
        sessionKey: 't',
        prompt: 'hallo',
        queueId: 'q-2',
      );
      expect(AgentsQueuedMarks.isCleared('q-2'), isFalse);
    });

    test('after a restart: the host has it already, it goes out once more, '
        'the duplicate ack clears the mark', () async {
      // Before the restart: queued, the host took a copy, the ack was lost.
      final OutboxTask entry = await AgentsTaskOutbox.enqueue(
        sessionKey: 't',
        prompt: 'schon da',
        taskId: 'task-9',
      );
      bubble('t', 'schon da', entry.localId);

      // The restart: a fresh flusher on a fresh link.
      AgentsOutboxFlusher.startForTest(link, inbound: controller.inbound);
      link.value = controller;
      pair(controller);
      await settle();

      // One send, under the stored id: the host dedupes it.
      expect(controller.taskIds, <String?>['task-9']);
      expect(userRow('t')['queueId'], isNull);

      controller.emit(
        const AgentsRelayTaskAck(
          taskId: 'task-9',
          status: 'duplicate',
          sessionKey: 't',
        ),
      );
      await settle();
      expect(await AgentsTaskOutbox.pendingFor('t'), isEmpty);
      expect(await AgentsPendingTasks.pendingFor('t'), isEmpty);
      expect(userRow('t')['status'], 'sent');

      // A second pairing sends nothing again.
      controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
      await settle();
      pair(controller);
      await settle();
      expect(controller.taskIds, <String?>['task-9']);
    });
  });
}

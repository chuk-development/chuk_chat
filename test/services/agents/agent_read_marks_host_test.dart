import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/thread/agent_read_marks.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';

/// #117: the host's shared read record is a layer above the local
/// timestamps. When it exists it decides; a manual "unread" mark survives an
/// auto read; reads only move forward on the host.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AgentReadMarks.persistDelay = Duration.zero;
  });

  AgentsAgent agent(String key, {DateTime? activity}) => AgentsAgent(
    id: 'a1',
    name: 'Ada',
    threads: <AgentsThreadInfo>[
      AgentsThreadInfo(key: key, title: 'Ada', lastActivity: activity),
    ],
  );

  AgentsRelayThreadReadState state(
    List<AgentsRelayThreadRead> threads, {
    bool full = false,
  }) => AgentsRelayThreadReadState(full: full, threads: threads);

  AgentsRelayThreadRead record(
    String key, {
    required bool unread,
    String latest = 'run-2',
    String? read,
    bool manual = false,
  }) => AgentsRelayThreadRead(
    sessionKey: key,
    latestRunId: latest,
    readRunId: read,
    manualUnread: manual,
    unread: unread,
  );

  ({List<(String, String?, String)> reads, List<String> unreads}) wire(
    AgentReadMarks marks,
  ) {
    final reads = <(String, String?, String)>[];
    final unreads = <String>[];
    marks.hostReadSink = (key, {runId, required source}) {
      reads.add((key, runId, source));
    };
    marks.hostUnreadSink = unreads.add;
    return (reads: reads, unreads: unreads);
  }

  test('without a host record the local timestamps decide', () async {
    final marks = AgentReadMarks();
    final a = agent('t1', activity: DateTime.utc(2026, 1, 2));
    expect(marks.isUnread(a), isTrue);
    await marks.markRead('t1', when: DateTime.utc(2026, 1, 3));
    expect(marks.isUnread(a), isFalse);
  });

  test('the host record wins over the local timestamps', () async {
    final marks = AgentReadMarks();
    final a = agent('t1', activity: DateTime.utc(2026, 1, 2));
    // Read here, but the host knows of a newer run.
    await marks.markRead('t1', when: DateTime.utc(2026, 1, 3));
    marks.applyHostState(
      state(<AgentsRelayThreadRead>[record('t1', unread: true)]),
    );
    expect(marks.isUnread(a), isTrue);
    expect(marks.isThreadUnread(a, a.threads.first), isTrue);
    expect(marks.unreadThreads(a), 1);
    expect(marks.unreadCount(<AgentsAgent>[a]), 1);
    // Read on another device: the host says so, the dot goes here too.
    marks.applyHostState(
      state(<AgentsRelayThreadRead>[
        record('t1', unread: false, read: 'run-2'),
      ]),
    );
    expect(marks.isUnread(a), isFalse);
    expect(marks.unreadCount(<AgentsAgent>[a]), 0);
  });

  test('a run that finished while every device was offline shows unread '
      'from a full state', () {
    final marks = AgentReadMarks();
    // No local activity at all: the app never saw the run.
    final a = agent('t1');
    expect(marks.isUnread(a), isFalse);
    marks.applyHostState(
      state(<AgentsRelayThreadRead>[record('t1', unread: true)], full: true),
    );
    expect(marks.isUnread(a), isTrue);
  });

  test(
    'a full state drops the records of that computer it no longer lists',
    () {
      final marks = AgentReadMarks();
      marks.applyHostState(
        state(<AgentsRelayThreadRead>[record('t1', unread: true)], full: true),
        hostId: 'h1',
      );
      marks.applyHostState(
        state(<AgentsRelayThreadRead>[record('t2', unread: true)], full: true),
        hostId: 'h2',
      );
      marks.applyHostState(
        state(<AgentsRelayThreadRead>[], full: true),
        hostId: 'h1',
      );
      expect(marks.hostRecord('t1'), isNull);
      expect(marks.hostRecord('t2'), isNotNull);
    },
  );

  test('opening sends an open read and clears the dot at once', () async {
    final marks = AgentReadMarks();
    final sent = wire(marks);
    final a = agent('t1');
    marks.applyHostState(
      state(<AgentsRelayThreadRead>[record('t1', unread: true)]),
    );
    await marks.markOpened('t1');
    expect(sent.reads, <(String, String?, String)>[('t1', 'run-2', 'open')]);
    expect(marks.isUnread(a), isFalse);
  });

  test('an auto read sends the latest run id once, and only with a record', () {
    final marks = AgentReadMarks();
    final sent = wire(marks);
    final a = agent('t1');
    // No record: an old host, nothing to send.
    marks.autoRead('t1');
    expect(sent.reads, isEmpty);
    marks.applyHostState(
      state(<AgentsRelayThreadRead>[record('t1', unread: true, read: 'run-1')]),
    );
    marks.autoRead('t1');
    marks.autoRead('t1');
    expect(sent.reads, <(String, String?, String)>[('t1', 'run-2', 'auto')]);
    expect(marks.isUnread(a), isFalse);
    // Already read up to the newest run: nothing to say.
    marks.applyHostState(
      state(<AgentsRelayThreadRead>[
        record('t1', unread: false, latest: 'run-3', read: 'run-3'),
      ]),
    );
    marks.autoRead('t1');
    expect(sent.reads, hasLength(1));
  });

  test(
    'a manual unread mark survives the auto read of the open thread',
    () async {
      final marks = AgentReadMarks();
      final sent = wire(marks);
      final a = agent('t1', activity: DateTime.utc(2026, 1, 2));
      marks.applyHostState(
        state(<AgentsRelayThreadRead>[
          record('t1', unread: false, read: 'run-2'),
        ]),
      );
      expect(marks.isUnread(a), isFalse);

      marks.markUnread('t1');
      expect(sent.unreads, <String>['t1']);
      // The dot shows at once, without waiting for the host.
      expect(marks.isUnread(a), isTrue);

      // The thread is still open: a frame lands and the shell reads it.
      await marks.markRead('t1', when: DateTime.utc(2026, 1, 3));
      marks.autoRead('t1');
      expect(marks.isUnread(a), isTrue);

      // The host's echo keeps the mark; a newer run's auto read does not
      // clear it either.
      marks.applyHostState(
        state(<AgentsRelayThreadRead>[
          record(
            't1',
            unread: true,
            latest: 'run-3',
            read: 'run-2',
            manual: true,
          ),
        ]),
      );
      marks.autoRead('t1');
      expect(marks.isUnread(a), isTrue);
      expect(sent.reads.last, ('t1', 'run-3', 'auto'));

      // Only the user's open clears it.
      await marks.markOpened('t1');
      expect(marks.isUnread(a), isFalse);
      expect(sent.reads.last.$3, 'open');
    },
  );

  test(
    'a manual mark on an old host stays local until the thread is opened',
    () async {
      final marks = AgentReadMarks();
      final a = agent('t1', activity: DateTime.utc(2026, 1, 2));
      await marks.markRead('t1', when: DateTime.utc(2026, 1, 3));
      marks.markUnread('t1');
      expect(marks.isUnread(a), isTrue);
      await marks.markRead('t1', when: DateTime.utc(2026, 1, 4));
      expect(marks.isUnread(a), isTrue);
      await marks.markOpened('t1');
      expect(marks.isUnread(a), isFalse);
    },
  );

  test('a local read never moves backwards', () async {
    final marks = AgentReadMarks();
    await marks.markRead('t1', when: DateTime.utc(2026, 1, 3));
    await marks.markRead('t1', when: DateTime.utc(2026, 1, 1));
    expect(marks.lastRead('t1'), DateTime.utc(2026, 1, 3));
  });
}

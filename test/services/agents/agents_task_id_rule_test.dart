import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

/// #106: the host dedupes by `task_id`. Every resend of ONE outbox entry
/// carries that entry's id, so a copy that did arrive is a `duplicate`, never
/// a second run. A new message (an edited or resent copy, the next message in
/// a forked thread) is a new send and gets a new id, so the host never takes
/// it for the original.
void main() {
  ChatOrigin.agentsEnabled = true;
  late Map<String, String> disk;

  setUp(() {
    disk = <String, String>{};
    AgentsTaskOutbox.resetForTest();
    AgentsTaskOutbox.now = () => DateTime.utc(2026, 12, 2, 12);
    AgentsTaskOutbox.read = (key) async => disk[key];
    AgentsTaskOutbox.write = (key, value) async => disk[key] = value;
    AgentsTaskOutbox.delete = (key) async => disk.remove(key);
    AgentsTaskOutbox.readKeys = (prefix) async => <String>[
      for (final String key in disk.keys)
        if (key.startsWith(prefix)) key,
    ];
  });

  tearDown(() {
    AgentsTaskOutbox.read = null;
    AgentsTaskOutbox.write = null;
    AgentsTaskOutbox.delete = null;
    AgentsTaskOutbox.readKeys = null;
    AgentsTaskOutbox.now = () => DateTime.now().toUtc();
  });

  test('every resend of one entry carries its id', () async {
    final OutboxTask entry = await AgentsTaskOutbox.enqueue(
      sessionKey: 't',
      prompt: 'hallo',
    );
    final List<String> sent = <String>[];
    // The first flush fails: the entry stays.
    await AgentsTaskOutbox.flush('t', (OutboxTask task) async {
      sent.add(task.taskId);
      throw StateError('socket closed');
    });
    // It used up its attempts and the user asks again.
    await AgentsTaskOutbox.markFailed('t', entry.localId, 'gave up');
    expect(await AgentsTaskOutbox.requeueByLocalId(entry.localId), isTrue);
    await AgentsTaskOutbox.flush('t', (OutboxTask task) async {
      sent.add(task.taskId);
    });
    expect(sent, <String>[entry.taskId, entry.taskId]);
  });

  test('the same words queued again are a new entry with a new id', () async {
    final OutboxTask first = await AgentsTaskOutbox.enqueue(
      sessionKey: 't',
      prompt: 'hallo',
    );
    // An edited copy, and a resent copy of the same words.
    final OutboxTask edited = await AgentsTaskOutbox.enqueue(
      sessionKey: 't',
      prompt: 'hallo, korrigiert',
    );
    final OutboxTask again = await AgentsTaskOutbox.enqueue(
      sessionKey: 't',
      prompt: 'hallo',
    );
    // The next message of a thread forked from this one.
    final OutboxTask forked = await AgentsTaskOutbox.enqueue(
      sessionKey: 't-fork',
      prompt: 'hallo',
    );
    final Set<String> ids = <String>{
      first.taskId,
      edited.taskId,
      again.taskId,
      forked.taskId,
    };
    expect(ids, hasLength(4));
  });

  test('a send the socket refused keeps the id it was minted with', () async {
    final String minted = mintTaskId();
    final OutboxTask entry = await AgentsTaskOutbox.enqueue(
      sessionKey: 't',
      prompt: 'hallo',
      taskId: minted,
    );
    expect(entry.taskId, minted);
    final OutboxTask stored = (await AgentsTaskOutbox.pendingFor('t')).single;
    expect(stored.taskId, minted);
  });

  test('every live send mints a fresh id', () {
    final Set<String> ids = <String>{
      for (int i = 0; i < 200; i++) mintTaskId(),
    };
    expect(ids, hasLength(200));
    expect(ids.every((String id) => id.length <= 64), isTrue);
  });
}

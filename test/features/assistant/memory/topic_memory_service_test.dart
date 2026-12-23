// The memory frames (docs/agents/TOPIC_MEMORY.md) and the state behind the
// Memory screen, against a fake computer.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';

import 'memory_fakes.dart';

Matcher _problem(MemoryProblem p) => throwsA(
  isA<TopicMemoryException>().having(
    (TopicMemoryException e) => e.problem,
    'problem',
    p,
  ),
);

Future<void> _settle([int ms = 30]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

SidekickMemoryController _controller(FakeMemoryHost host) {
  final SidekickMemoryController c = SidekickMemoryController(
    service: host.service(),
    searchDelay: Duration.zero,
    reloadDelay: Duration.zero,
    pollEvery: const Duration(milliseconds: 20),
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  final DateTime now = DateTime(2026, 12, 22, 12);

  group('service', () {
    test('every request names the Sidekick and has its own id', () async {
      final FakeMemoryHost host = FakeMemoryHost()..fill(now);
      final TopicMemoryService s = host.service();
      final MemoryOverview all = await s.topics();
      final MemoryTopicDetail car = await s.topic('home/car.md');
      final List<MemoryFact> hits = await s.search('huk');
      await s.edit(MemoryEditOp.move, 'f1', path: 'health.md');
      expect(all.topics, hasLength(6));
      expect(all.conflicts.single.b.id, 'f11');
      expect(car.facts, hasLength(4));
      expect(car.history.first.until, DateTime(2026, 12, 22));
      expect(hits.single.id, 'f5');
      expect(
        host.sent.every((Map<String, dynamic> f) => f['agent_id'] == 'agent-1'),
        isTrue,
      );
      expect(
        host.sent.map((Map<String, dynamic> f) => f['request_id']).toSet(),
        hasLength(4),
      );
      expect(host.sent.last, containsPair('op', 'move'));
      expect(host.sent.last, containsPair('path', 'health.md'));
      expect(host.sent.last.containsKey('text'), isFalse);
    });

    test('refused, timeout, offline and old host are told apart', () async {
      final FakeMemoryHost host = FakeMemoryHost()
        ..refuse['memory_topics'] = 'The disk is full.';
      final TopicMemoryService s = host.service(
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(s.topics(), _problem(MemoryProblem.refused));
      host.silent.add('memory_search');
      await expectLater(s.search('a'), _problem(MemoryProblem.timeout));
      host.onFrame = (_) => throw StateError('socket');
      await expectLater(s.search('a'), _problem(MemoryProblem.offline));
      host.state.value = MemoryHostState.offline;
      final int before = host.sent.length;
      await expectLater(s.search('a'), _problem(MemoryProblem.offline));
      host.state.value = MemoryHostState.unsupported;
      await expectLater(s.search('a'), _problem(MemoryProblem.unsupported));
      expect(host.sent, hasLength(before));
    });

    test('a link that drops ends the wait at once', () async {
      final FakeMemoryHost host = FakeMemoryHost()..silent.add('memory_topics');
      final Future<MemoryOverview> waiting = host
          .service(timeout: const Duration(minutes: 5))
          .topics();
      final Future<void> check = expectLater(
        waiting,
        _problem(MemoryProblem.offline),
      );
      await _settle(5);
      host.state.value = MemoryHostState.offline;
      await check;
    });

    test('an edit with no "ok" is a failure', () async {
      final FakeMemoryHost host = FakeMemoryHost()
        ..silent.add('memory_edit')
        ..onFrame = null;
      host.onFrame = (Map<String, dynamic> f) => scheduleMicrotask(
        () => host.frames.add(<String, dynamic>{
          'type': 'memory_edit_result',
          'request_id': f['request_id'],
        }),
      );
      await expectLater(
        host.service().edit(MemoryEditOp.undo, 'c1'),
        _problem(MemoryProblem.refused),
      );
    });
  });

  group('models', () {
    test('odd answers never throw', () {
      final MemoryOverview all = MemoryOverview.fromJson(<String, dynamic>{
        'topics': <Object?>[
          null,
          'x',
          <String, Object?>{'title': 'no path'},
          <String, Object?>{'path': 'people/anna-lena.md', 'fact_count': 2.0},
        ],
        'changes': <Object?>[
          <String, Object?>{'id': 'c', 'after': 'New.', 'before': 'Old.'},
        ],
        'conflicts': <Object?>[
          <String, Object?>{'facts': <Object?>[]},
        ],
        'import': <String, Object?>{'total': 0},
      });
      expect(all.topics.single.title, 'Anna lena');
      expect(all.topics.single.folder, 'People');
      expect(all.changes.single.kind, MemoryChangeKind.updated);
      expect(all.conflicts, isEmpty);
      expect(all.reading, isNull);
    });

    test('folders are sorted, topics with no folder come last', () {
      final FakeMemoryHost host = FakeMemoryHost()..fill(now);
      final MemoryOverview all = MemoryOverview.fromJson(<String, dynamic>{
        'topics': host.topics.reversed.toList(),
      });
      expect(all.byFolder.map((g) => g.$1), <String>[
        'Home',
        'People',
        'Work',
        '',
      ]);
      expect(all.byFolder.first.$2.first.title, 'Car');
    });

    test('a pair that names each other is one conflict', () {
      final List<MemoryFact> facts = factsFromJson(<Object>[
        fact('a', 'A', 'p.md', conflict: 'b'),
        fact('b', 'B', 'p.md', conflict: 'a'),
        fact('c', 'C', 'p.md', conflict: 'elsewhere'),
      ]);
      expect(MemoryConflict.pairsIn(facts), hasLength(1));
    });
  });

  group('controller', () {
    test('goes from offline to the list when the computer comes', () async {
      final FakeMemoryHost host = FakeMemoryHost(MemoryHostState.offline)
        ..fill(now);
      final SidekickMemoryController c = _controller(host);
      expect(c.view, MemoryView.offline);
      host.state.value = MemoryHostState.connecting;
      expect(c.view, MemoryView.loading);
      host.state.value = MemoryHostState.ready;
      await _settle();
      expect(c.view, MemoryView.ready);
      // It goes away again: what was read stays.
      host.state.value = MemoryHostState.offline;
      expect(c.view, MemoryView.ready);
      expect(c.online, isFalse);
    });

    test('an old host and an error have their own view', () async {
      expect(
        _controller(FakeMemoryHost(MemoryHostState.unsupported)).view,
        MemoryView.unsupported,
      );
      final FakeMemoryHost host = FakeMemoryHost()
        ..refuse['memory_topics'] = 'The disk is full.';
      final SidekickMemoryController c = _controller(host);
      await _settle();
      expect(c.view, MemoryView.error);
      expect(c.error?.message, 'The disk is full.');
      host.refuse.clear();
      await c.load();
      expect(c.view, MemoryView.ready);
    });

    test('a push reloads the list and the open topic; not of others', () async {
      final FakeMemoryHost host = FakeMemoryHost()..fill(now);
      final SidekickMemoryController c = _controller(host);
      await _settle();
      await c.openTopic('home/car.md');
      host.sent.clear();
      host.push(agentId: 'agent-2');
      await _settle();
      expect(host.sent, isEmpty);
      host.push();
      host.push();
      await _settle();
      expect(host.ofType('memory_topics'), hasLength(1));
      expect(host.ofType('memory_topic'), hasLength(1));
    });

    test('while the host reads, the progress is asked for again', () async {
      final FakeMemoryHost host = FakeMemoryHost()
        ..reading = <String, Object>{'total': 10, 'done': 2, 'failed': 0};
      final SidekickMemoryController c = _controller(host);
      for (int i = 0; i < 100; i++) {
        if (host.ofType('memory_topics').length > 1) break;
        await _settle();
      }
      expect(host.ofType('memory_topics').length, greaterThan(1));
      host.reading = <String, Object>{'total': 10, 'done': 9, 'failed': 1};
      for (int i = 0; i < 100; i++) {
        if (c.overview?.reading?.active == false) break;
        await _settle();
      }
      expect(c.overview?.reading?.active, isFalse);
      final int n = host.sent.length;
      await _settle(60);
      expect(host.sent, hasLength(n));
    });

    test('only the last search counts', () async {
      final FakeMemoryHost host = FakeMemoryHost()..fill(now);
      final SidekickMemoryController c = _controller(host);
      await _settle();
      c.search('golf');
      c.search('huk');
      await _settle();
      expect(host.ofType('memory_search'), hasLength(1));
      expect(c.results?.single.id, 'f5');
      c.search('');
      expect(c.results, isNull);
      expect(c.searchOpen, isFalse);
    });

    test('edits send the right frame and say what went wrong', () async {
      final FakeMemoryHost host = FakeMemoryHost()..fill(now);
      final SidekickMemoryController c = _controller(host);
      await _settle();
      await c.openTopic('home/car.md');
      final MemoryFact golf = c.topic!.facts.first;
      expect(await c.editFact(golf, '  ${golf.text} '), isNull);
      expect(host.ofType('memory_edit'), isEmpty);
      expect(await c.editFact(golf, 'It is a Polo.'), isNull);
      expect(await c.undo(c.overview!.changes.first), isNull);
      expect(c.overview!.changes, hasLength(3));
      final MemoryConflict q = c.overview!.conflicts.single;
      expect(await c.resolve(q, q.b), isNull);
      expect(c.overview!.conflicts, isEmpty);
      expect(
        host.ofType('memory_edit').map((f) => (f['op'], f['id'])),
        <(String, String)>[('edit', 'f1'), ('undo', 'c1'), ('resolve', 'f11')],
      );
      host.refuse['memory_edit'] = 'The file is locked.';
      expect((await c.forgetFact(golf))?.message, 'The file is locked.');
      expect(c.busy, isEmpty);
    });

    test('a topic that is gone does not stay on screen', () async {
      final FakeMemoryHost host = FakeMemoryHost()..fill(now);
      final SidekickMemoryController c = _controller(host);
      await _settle();
      await c.openTopic('home/car.md');
      host.pages.clear();
      await c.refresh();
      expect(c.topic, isNull);
      expect(c.topicError, isNotNull);
    });
  });
}

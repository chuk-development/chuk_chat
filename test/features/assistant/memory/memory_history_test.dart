// The history of the memory without a screen: the wire, the words, the list
// and the way back.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/assistant/memory/memory_history_controller.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_text.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

import 'memory_fakes.dart';

Future<void> _pump() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late FakeMemoryHost host;
  late TopicMemoryService service;

  setUp(() {
    final DateTime now = DateTime.now();
    host = FakeMemoryHost()
      ..fill(now)
      ..fillHistory(now);
    service = host.service();
  });

  SidekickMemoryController memory() {
    final SidekickMemoryController c = SidekickMemoryController(
      service: service,
      reloadDelay: const Duration(milliseconds: 1),
    );
    addTearDown(c.dispose);
    return c;
  }

  group('service', () {
    test('versions: path, page and limit go out, next comes back', () async {
      final MemoryVersionPage first = await service.versions(limit: 2);
      expect(first.versions.map((MemoryVersion v) => v.id), <String>[
        'v9',
        'v8',
      ]);
      expect(first.next, 'v8');
      expect(host.sent.last, isNot(contains('path')));
      expect(host.sent.last, isNot(contains('before')));
      final MemoryVersionPage rest = await service.versions(
        path: 'people/anna.md',
        before: 'v9',
      );
      expect(rest.versions.map((MemoryVersion v) => v.id), <String>[
        'v7',
        'v6',
      ]);
      expect(rest.next, isNull);
      expect(host.sent.last['path'], 'people/anna.md');
      expect(host.sent.last['agent_id'], 'agent-1');
      expect(host.sent.last['request_id'], isNotEmpty);
    });

    test('each step back has its own scope', () async {
      final MemoryDiff anna = (await service.version('v9')).changes[2];
      Map<String, dynamic> body(MemoryRestore r) => r.toJson();
      expect(body(MemoryRestore.fact('v9', anna)), <String, dynamic>{
        'scope': 'fact',
        'version': 'v9',
        'to': 'before',
        'fact_id': 'f20',
        'path': 'people/anna.md',
      });
      expect(
        body(const MemoryRestore.topic('v9', 'home/car.md')),
        <String, dynamic>{
          'scope': 'topic',
          'version': 'v9',
          'to': 'before',
          'path': 'home/car.md',
        },
      );
      expect(body(const MemoryRestore.entry('v9').forced), <String, dynamic>{
        'scope': 'all',
        'version': 'v9',
        'to': 'before',
        'force': true,
      });
      expect(
        const MemoryRestore.day('v7').toJson(dryRun: true),
        <String, dynamic>{
          'scope': 'all',
          'version': 'v7',
          'to': 'at',
          'dry_run': true,
        },
      );
    });

    test('a collision is an answer, a refusal is an error', () async {
      host.collisions = <Map<String, dynamic>>[
        <String, dynamic>{
          'path': 'people/anna.md',
          'title': 'Anna',
          'fact_id': 'f20',
          'then': 'Anna lives in Lübeck.',
          'now': 'Anna lives in Hamburg.',
        },
      ];
      final MemoryRestoreResult r = await service.restore(
        const MemoryRestore.entry('v9'),
      );
      expect(r.blocked, isTrue);
      expect(r.collisions.single.now, 'Anna lives in Hamburg.');
      expect(r.collisions.single.path, 'people/anna.md');
      host.refuse['memory_restore'] = 'The file is locked.';
      await expectLater(
        service.restore(const MemoryRestore.entry('v9')),
        throwsA(
          isA<TopicMemoryException>()
              .having((e) => e.problem, 'problem', MemoryProblem.refused)
              .having((e) => e.message, 'message', 'The file is locked.'),
        ),
      );
    });
  });

  test('the user reads sentences, not file text', () {
    expect(
      memorySentence('- **Works** from home. <!-- f:01J 2026-12-22 s:u -->'),
      'Works from home.',
    );
    expect(memorySentence('## Rules\n\n- Be short.'), 'Rules\nBe short.');
    expect(memorySentence('2 - 1 = 1'), '2 - 1 = 1');
    final MemoryDiff moved = MemoryDiff.fromJson(<String, dynamic>{
      'path': 'home/car.md',
      'title': 'Car',
      'kind': 'changed',
      'before': 'The tyres are new.',
      'after': 'The tyres are new.',
      'moved_from': 'home/flat.md',
    })!;
    final AppLocalizations l = AppLocalizations(const Locale('en'));
    expect(moved.isMove, isTrue);
    expect(memoryMoved(l, moved), 'Moved from Flat');
    // A file outside of the topics comes with its path as the title.
    expect(memoryPlaceTitle(l, 'soul.md', 'soul.md'), 'Character');
    expect(
      memoryPlaceTitle(l, 'memory/user_notes.md', 'user_notes.md'),
      'User notes',
    );
  });

  test('what an entry did, in both languages', () {
    MemoryVersion v(int added, int changed, int ended, int removed) =>
        MemoryVersion(
          id: 'x',
          who: MemoryAuthor.agent,
          added: added,
          changed: changed,
          ended: ended,
          removed: removed,
        );
    final AppLocalizations en = AppLocalizations(const Locale('en'));
    final AppLocalizations de = AppLocalizations(const Locale('de'));
    expect(memoryWhat(en, v(3, 1, 0, 0)), '3 facts added, 1 changed');
    expect(memoryWhat(en, v(0, 1, 0, 2)), '1 fact changed, 2 deleted');
    expect(memoryWhat(en, v(0, 0, 1, 0)), '1 fact no longer true');
    expect(memoryWhat(en, v(0, 0, 0, 0)), 'Notes edited');
    expect(memoryWhat(de, v(3, 1, 0, 0)), '3 Fakten hinzugefügt, 1 geändert');
    expect(
      memoryWhat(de, v(1, 0, 1, 0)),
      '1 Fakt hinzugefügt, 1 nicht mehr aktuell',
    );
    expect(
      <String>[
        for (final MemoryAuthor a in MemoryAuthor.values)
          memoryAuthorName(en, a),
      ],
      <String>[
        'You',
        'Sidekick',
        'File import',
        'Clean-up',
        'Clean-up',
        'Older memories',
        'You',
      ],
    );
    expect(MemoryAuthor.fromWire('robot'), MemoryAuthor.agent);
    expect(memoryPlaces(en, <String>['A', 'B', 'C', 'D']), 'A, B and 2 more');
  });

  group('the list', () {
    test('loads page after page, each entry once', () async {
      host.fillHistory(DateTime.now(), older: 40);
      final MemoryHistoryController h = MemoryHistoryController(
        memory: memory(),
        pageSize: 10,
      );
      addTearDown(h.dispose);
      await _pump();
      expect(h.versions, hasLength(10));
      while (h.hasMore) {
        await h.loadMore();
      }
      expect(h.versions, hasLength(45));
      expect(h.versions!.map((MemoryVersion v) => v.id).toSet(), hasLength(45));
      // A change comes: the new entry is on top and the old pages stay.
      host.versions = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'new',
          'who': 'agent',
          'paths': <String>['health.md'],
        },
        ...host.versions,
      ];
      host.push();
      await _pump();
      await _pump();
      expect(h.versions, hasLength(46));
      expect(h.versions!.first.id, 'new');
      expect(h.hasMore, isFalse);
    });

    test('a failed page keeps the list and can be asked again', () async {
      final MemoryHistoryController h = MemoryHistoryController(
        memory: memory(),
        pageSize: 2,
      );
      addTearDown(h.dispose);
      await _pump();
      host.refuse['memory_versions'] = 'Busy.';
      await h.loadMore();
      expect(h.versions, hasLength(2));
      expect(h.moreError?.message, 'Busy.');
      host.refuse.clear();
      await h.loadMore();
      expect(h.moreError, isNull);
      expect(h.versions, hasLength(4));
    });
  });

  group('recently learned', () {
    test('comes from the history, a taken back entry leaves it', () async {
      final SidekickMemoryController c = memory();
      await _pump();
      Iterable<String> ids() => c.recent!.map((MemoryRecent r) => r.version.id);
      expect(ids(), <String>['v9', 'v8', 'v7', 'v6', 'v5']);
      // The large one is not read in full.
      expect(c.recent![2].detail, isNull);
      expect(c.recent!.first.detail!.changes, hasLength(4));
      final MemoryRestoreResult r = await c.restore(
        const MemoryRestore.entry('v8'),
        busyKey: 'v8',
      );
      expect(ids(), <String>['v9', 'v7', 'v6', 'v5']);
      expect(c.restores.value, 1);
      expect(c.busy, isEmpty);
      // The undo brings it back into the list.
      await c.restore(MemoryRestore.entry(r.version!), busyKey: 'v8');
      expect(ids(), contains('v8'));
    });

    test('an old host is never asked for a history', () async {
      host.capabilities.value = const <String>{kTopicMemoryCapability};
      final SidekickMemoryController c = memory();
      await _pump();
      expect(c.hasHistory, isFalse);
      expect(c.recent, isNull);
      expect(c.overview!.changes, isNotEmpty);
      expect(host.ofType('memory_versions'), isEmpty);
    });

    test('a history that does not answer leaves the old list', () async {
      host.refuse['memory_versions'] = 'Busy.';
      final SidekickMemoryController c = memory();
      await _pump();
      expect(c.recent, isNull);
      expect(c.recentLoading, isFalse);
      expect(c.overview!.changes, isNotEmpty);
    });
  });
}

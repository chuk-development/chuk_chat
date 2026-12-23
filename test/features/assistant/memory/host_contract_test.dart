// The exact JSON of the host, copied from
// agents/host/tests/test_topic_memory_e2e.py ("test_contract_*") and
// docs/WIRE_CONTRACT.md, "Topic memory".
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/assistant/memory/memory_history_text.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

import 'memory_fakes.dart';

const String _red =
    '{"id": "01AAAA", "text": "The car is red.", "path": "home/car.md", '
    '"date": "2026-01-01", "source_kind": "user", "source_title": "", '
    '"quote": "", "conflict_with": "01BBBB"}';
const String _blue =
    '{"id": "01BBBB", "text": "The car is blue.", "path": "home/car.md", '
    '"date": "2026-02-01", "source_kind": "turn", "source_title": "", '
    '"quote": "", "conflict_with": "01AAAA"}';
const String _green =
    '{"id": "01CCCC", "text": "The car is green.", "path": "home/car.md", '
    '"date": "2025-01-01", "source_kind": "turn", "source_title": "", '
    '"quote": "", "until": "2026-01-01", "replaced_by": "01AAAA"}';

/// Answers each request type with one JSON text.
class _Host extends FakeMemoryHost {
  final Map<String, String> json = <String, String>{};

  @override
  Future<void> send(Map<String, dynamic> frame) async {
    sent.add(frame);
    final Map<String, dynamic> body =
        jsonDecode(json[frame['type']]!) as Map<String, dynamic>;
    frames.add(<String, dynamic>{...body, 'request_id': frame['request_id']});
  }
}

void main() {
  late _Host host;
  late TopicMemoryService service;
  setUp(() {
    host = _Host();
    service = host.service();
  });

  test('memory_topics', () async {
    host.json['memory_topics'] =
        '''
{"type": "memory_topics_result", "agent_id": "a", "ok": true,
 "topics": [{"path": "home/car.md", "title": "Car",
   "summary": "The car of the user.", "fact_count": 2,
   "updated_at": "2026-12-22T01:02:03.123456+00:00"}],
 "changes": [
   {"id": "c3", "kind": "updated", "text": "", "before": "The car is gone.",
    "path": "home/car.md", "at": "2026-12-22T01:02:05+00:00"},
   {"id": "c2", "kind": "moved", "text": "The car is pink.",
    "before": "The car is pink.", "path": "life/things.md",
    "at": "2026-12-22T01:02:04+00:00"},
   {"id": "c1", "kind": "updated", "text": "The car is pink.",
    "before": "The car is red.", "path": "home/car.md",
    "at": "2026-12-22T01:02:03+00:00"}],
 "conflicts": [{"facts": [$_blue, $_red]}],
 "import": {"total": 2, "done": 2, "failed": 0}}''';
    final MemoryOverview all = await service.topics();
    final MemoryTopic car = all.topics.single;
    expect((car.path, car.title, car.factCount), ('home/car.md', 'Car', 2));
    expect(car.summary, 'The car of the user.');
    expect(car.updatedAt?.toUtc().hour, 1);
    expect(all.changes.map((c) => c.kind), <MemoryChangeKind>[
      // The line is gone: the entry stays, with what was there.
      MemoryChangeKind.removed,
      MemoryChangeKind.moved,
      MemoryChangeKind.updated,
    ]);
    expect(all.changes.first.before, 'The car is gone.');
    expect(all.changes[1].before, isEmpty);
    expect(all.changes.last.before, 'The car is red.');
    final MemoryConflict pair = all.conflicts.single;
    expect(<String>{pair.a.id, pair.b.id}, <String>{'01AAAA', '01BBBB'});
  });

  test(
    '"import" stays an hour after the end: no row, no more asking',
    () async {
      host.json['memory_topics'] =
          '{"type": "memory_topics_result", "ok": true, "topics": [], '
          '"changes": [], "conflicts": [], '
          '"import": {"total": 12, "done": 11, "failed": 1}}';
      final SidekickMemoryController c = SidekickMemoryController(
        service: service,
        pollEvery: const Duration(milliseconds: 5),
      );
      addTearDown(c.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(c.overview?.reading?.active, isFalse);
      expect(host.sent, hasLength(1));
    },
  );

  test('memory_topic', () async {
    host.json['memory_topic'] = '''
{"type": "memory_topic_result", "ok": true, "path": "home/car.md",
 "title": "Car", "summary": "The car of the user.",
 "facts": [$_blue, $_red], "history": [$_green]}''';
    final MemoryTopicDetail car = await service.topic('home/car');
    expect(car.path, 'home/car.md');
    expect(car.facts.map((f) => f.id), <String>['01BBBB', '01AAAA']);
    final AppLocalizations l = AppLocalizations(const Locale('en'));
    expect(memoryFactSource(l, car.facts.last), 'You wrote this');
    expect(memoryFactSource(l, car.facts.first), 'Chat');
    expect(car.history.single.until, DateTime(2026));
    expect(car.history.single.replacedBy, '01AAAA');
    expect(MemoryConflict.pairsIn(car.facts), hasLength(1));
  });

  test('an empty date is no date', () async {
    host.json['memory_search'] =
        '{"type": "memory_search_result", "ok": true, "facts": '
        '[${_red.replaceFirst('2026-01-01', '')}]}';
    final MemoryFact fact = (await service.search('red')).single;
    expect(fact.date, isNull);
    expect(fact.until, isNull);
  });

  test('memory_edit and the refusals', () async {
    host.json['memory_edit'] = '{"type": "memory_edit_result", "ok": true}';
    await service.edit(MemoryEditOp.keepBoth, '01BBBB');
    expect(host.sent.last['op'], 'keep_both');
    host.json['memory_topics'] =
        '{"type": "memory_topics_result", "ok": false, '
        '"error": "The topic memory is off on this computer."}';
    await expectLater(
      service.topics(),
      throwsA(
        isA<TopicMemoryException>().having(
          (e) => e.message,
          'message',
          'The topic memory is off on this computer.',
        ),
      ),
    );
  });

  test('memory_changed with empty paths is a change', () async {
    int heard = 0;
    final sub = service.changed.listen((_) => heard++);
    addTearDown(sub.cancel);
    host.frames.add(
      jsonDecode(
        '{"type": "memory_changed", "agent_id": "agent-1", "paths": []}',
      ) as Map<String, dynamic>,
    );
    host.frames.add(
      jsonDecode('{"type": "memory_changed", "agent_id": "b", "paths": []}')
          as Map<String, dynamic>,
    );
    await Future<void>.delayed(Duration.zero);
    expect(heard, 1);
  });
}

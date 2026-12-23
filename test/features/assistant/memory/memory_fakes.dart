import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';

Map<String, dynamic> fact(
  String id,
  String text,
  String path, {
  String? date,
  String kind = 'turn',
  String title = '',
  String quote = '',
  String? until,
  String? conflict,
}) => <String, dynamic>{
  'id': id,
  'text': text,
  'path': path,
  'date': ?date,
  'source_kind': kind,
  'source_title': title,
  'quote': quote,
  'until': ?until,
  'conflict_with': ?conflict,
};

/// A computer that keeps a small memory and answers the frames of
/// docs/agents/TOPIC_MEMORY.md.
class FakeMemoryHost implements TopicMemoryHost {
  FakeMemoryHost([MemoryHostState state = MemoryHostState.ready])
    : state = ValueNotifier<MemoryHostState>(state);

  @override
  final ValueNotifier<MemoryHostState> state;

  /// A host from before the history, until [fillHistory].
  @override
  final ValueNotifier<Set<String>> capabilities = ValueNotifier<Set<String>>(
    const <String>{kTopicMemoryCapability},
  );

  /// The newest first, as the host sends them.
  List<Map<String, dynamic>> versions = <Map<String, dynamic>>[];
  final Map<String, List<Map<String, dynamic>>> versionChanges =
      <String, List<Map<String, dynamic>>>{};

  /// What stands in the way of a step back without `force`.
  List<Map<String, dynamic>> collisions = <Map<String, dynamic>>[];

  /// What a step back answers in place of the reversed entry.
  List<Map<String, dynamic>>? restoreChanges;
  List<String> names = <String>[];

  final AgentsReplyFrames frames = AgentsReplyFrames();
  final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> topics = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> changes = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> conflicts = <Map<String, dynamic>>[];
  Map<String, Object>? reading;
  final Map<String, Map<String, dynamic>> pages =
      <String, Map<String, dynamic>>{};

  /// Request types that get no answer.
  final Set<String> silent = <String>{};

  /// Request type to the error it is answered with.
  final Map<String, String> refuse = <String, String>{};

  /// Runs before a frame is answered; may throw, like a broken link.
  void Function(Map<String, dynamic> frame)? onFrame;

  TopicMemoryService service({Duration? timeout}) => TopicMemoryService(
    agentId: 'agent-1',
    host: this,
    frames: frames,
    timeout: timeout ?? const Duration(seconds: 5),
  );

  List<Map<String, dynamic>> ofType(String type) =>
      sent.where((Map<String, dynamic> f) => f['type'] == type).toList();

  void push({String? agentId = 'agent-1'}) => frames.add(<String, dynamic>{
    'type': 'memory_changed',
    'agent_id': ?agentId,
    'paths': const <String>[],
  });

  @override
  Future<void> send(Map<String, dynamic> frame) async {
    sent.add(frame);
    onFrame?.call(frame);
    final String type = frame['type'] as String;
    if (silent.contains(type)) return;
    final String? error = refuse[type];
    final Map<String, dynamic> body = error != null
        ? <String, dynamic>{'ok': false, 'error': error}
        : _answer(type, frame);
    scheduleMicrotask(
      () => frames.add(<String, dynamic>{
        ...body,
        'type': '${type}_result',
        'request_id': frame['request_id'],
        'agent_id': frame['agent_id'],
      }),
    );
  }

  Map<String, dynamic> _answer(String type, Map<String, dynamic> frame) {
    switch (type) {
      case 'memory_topics':
        return <String, dynamic>{
          'topics': topics,
          'changes': changes,
          'conflicts': conflicts,
          'import': ?reading,
        };
      case 'memory_topic':
        final Map<String, dynamic>? page = pages[frame['path']];
        return page ??
            <String, dynamic>{'ok': false, 'error': 'No such topic.'};
      case 'memory_search':
        final String q = (frame['query'] as String).toLowerCase();
        return <String, dynamic>{
          'facts': <Map<String, dynamic>>[
            for (final Map<String, dynamic> p in pages.values)
              for (final String key in <String>['facts', 'history'])
                for (final Map<String, dynamic> f
                    in (p[key] as List<Map<String, dynamic>>? ??
                        const <Map<String, dynamic>>[]))
                  if ('${f['text']}'.toLowerCase().contains(q)) f,
          ],
        };
      case 'memory_edit':
        if (frame['op'] == 'undo') {
          changes = <Map<String, dynamic>>[
            for (final Map<String, dynamic> c in changes)
              if (c['id'] != frame['id']) c,
          ];
        }
        if (frame['op'] == 'resolve' || frame['op'] == 'keep_both') {
          conflicts = <Map<String, dynamic>>[];
        }
        if (frame['op'] == 'forget') {
          for (final Map<String, dynamic> p in pages.values) {
            (p['facts'] as List<Map<String, dynamic>>).removeWhere(
              (Map<String, dynamic> f) => f['id'] == frame['id'],
            );
          }
        }
        return <String, dynamic>{'ok': true};
    }
    return switch (type) {
      'memory_versions' => _versions(frame),
      'memory_version' => <String, dynamic>{
        'id': frame['id'],
        'changes': _changesOf(frame['id'], frame['path']),
      },
      'memory_restore' => _restore(frame),
      'memory_names' => <String, dynamic>{'names': names},
      _ => <String, dynamic>{'ok': false, 'error': 'unknown'},
    };
  }

  List<Map<String, dynamic>> _changesOf(Object? id, Object? path) =>
      <Map<String, dynamic>>[
        for (final Map<String, dynamic> c
            in versionChanges[id] ?? const <Map<String, dynamic>>[])
          if (path == null || c['path'] == path) c,
      ];

  Map<String, dynamic> _versions(Map<String, dynamic> frame) {
    final Object? path = frame['path'];
    final List<Map<String, dynamic>> all = <Map<String, dynamic>>[
      for (final Map<String, dynamic> v in versions)
        if (path == null || (v['paths'] as List<String>).contains(path)) v,
    ];
    final int from = frame['before'] == null
        ? 0
        : all.indexWhere(
                (Map<String, dynamic> v) => v['id'] == frame['before'],
              ) +
              1;
    final int to = from + (frame['limit'] as int);
    return <String, dynamic>{
      'versions': all.sublist(from, to.clamp(from, all.length)),
      if (to < all.length) 'next': all[to - 1]['id'],
    };
  }

  Map<String, dynamic> _restore(Map<String, dynamic> frame) {
    if (collisions.isNotEmpty && frame['force'] != true) {
      return <String, dynamic>{
        'ok': frame['dry_run'] == true,
        'changes': restoreChanges ?? const <Map<String, dynamic>>[],
        'collisions': collisions,
        'error': 'A newer note is in the way.',
      };
    }
    final List<Map<String, dynamic>> back =
        restoreChanges ??
        <Map<String, dynamic>>[
          for (final Map<String, dynamic> c in _changesOf(
            frame['version'],
            frame['path'],
          ))
            if (frame['fact_id'] == null || c['fact_id'] == frame['fact_id'])
              <String, dynamic>{
                ...c,
                'kind': c['before'] == null ? 'removed' : 'changed',
                'before': c['after'],
                'after': c['before'],
              },
        ];
    if (frame['dry_run'] == true || back.isEmpty) {
      return <String, dynamic>{
        'ok': true,
        'changes': back,
        'collisions': const <Object>[],
      };
    }
    final String id = 'r${versions.length}';
    versions = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': id,
        'at': DateTime.now().toUtc().toIso8601String(),
        'who': 'restore',
        'reason': '',
        'source_title': '',
        'paths': <String>[
          for (final Map<String, dynamic> c in back) c['path'] as String,
        ],
        'changed': back.length,
        'restored_from': frame['version'],
      },
      ...versions,
    ];
    versionChanges[id] = back;
    return <String, dynamic>{
      'ok': true,
      'version': id,
      'changes': back,
      'collisions': const <Object>[],
    };
  }

  /// A host with a history of some days.
  void fillHistory(DateTime now, {int older = 0}) {
    capabilities.value = const <String>{
      kTopicMemoryCapability,
      kMemoryVersionsCapability,
      kMemoryNamesCapability,
    };
    Map<String, dynamic> version(
      String id,
      DateTime at,
      String who, {
      String source = '',
      List<String> paths = const <String>[],
      List<Map<String, dynamic>> changes = const <Map<String, dynamic>>[],
      int added = 0,
      int changed = 0,
      int ended = 0,
      int removed = 0,
    }) {
      versionChanges[id] = changes;
      return <String, dynamic>{
        'id': id,
        'at': at.toUtc().toIso8601String(),
        'who': who,
        'reason': '',
        'source_title': source,
        'paths': paths,
        'added': added,
        'changed': changed,
        'ended': ended,
        'removed': removed,
      };
    }

    Map<String, dynamic> change(
      String path,
      String title,
      String kind,
      String factId, {
      String? before,
      String? after,
    }) => <String, dynamic>{
      'path': path,
      'title': title,
      'kind': kind,
      'fact_id': factId,
      'before': ?before,
      'after': ?after,
    };

    DateTime day(int ago, int hour, int minute) =>
        DateTime(now.year, now.month, now.day - ago, hour, minute);
    versions = <Map<String, dynamic>>[
      version(
        'v9',
        day(0, 9, 14),
        'agent',
        source: 'Voice note',
        paths: <String>['home/car.md', 'people/anna.md'],
        added: 2,
        ended: 1,
        changed: 1,
        changes: <Map<String, dynamic>>[
          change(
            'home/car.md',
            'Car',
            'added',
            'f2',
            after:
                'The insurance is with Allianz, since the start of December. '
                'The contract runs for one year.',
          ),
          change(
            'home/car.md',
            'Car',
            'ended',
            'f5',
            before: 'The insurance is with HUK.',
          ),
          change(
            'people/anna.md',
            'Anna',
            'changed',
            'f20',
            before: 'Anna lives in Lübeck.',
            after: 'Anna lives in Kiel.',
          ),
          change(
            'people/anna.md',
            'Anna',
            'added',
            'f21',
            after: 'Anna has a new job at the harbour.',
          ),
        ],
      ),
      version(
        'v8',
        day(0, 8, 2),
        'user',
        paths: <String>['health.md'],
        changed: 1,
        changes: <Map<String, dynamic>>[
          change(
            'health.md',
            'Health',
            'changed',
            'f30',
            before: 'The user runs once a week.',
            after: 'The user runs twice a week.',
          ),
        ],
      ),
      version(
        'v7',
        day(1, 18, 40),
        'import',
        source: 'notes-2026.zip',
        paths: <String>[
          'work/website-relaunch.md',
          'home/flat.md',
          'people/jonas.md',
          'people/anna.md',
          'health.md',
        ],
        added: 38,
        changed: 4,
        changes: <Map<String, dynamic>>[
          for (int i = 0; i < 42; i++)
            change(
              i < 20 ? 'home/flat.md' : 'work/website-relaunch.md',
              i < 20 ? 'Flat in Kiel' : 'Website relaunch',
              'added',
              'i$i',
              after: 'Statement number $i from the file.',
            ),
        ],
      ),
      version(
        'v6',
        day(1, 3, 0),
        'upkeep',
        paths: <String>['people/anna.md'],
        changed: 1,
        removed: 1,
        changes: <Map<String, dynamic>>[
          change(
            'people/anna.md',
            'Anna',
            'removed',
            'f22',
            before: 'Anna has two kids.',
          ),
          change(
            'people/anna.md',
            'Anna',
            'changed',
            'f23',
            before: 'Anna has two children.',
            after: 'Anna has two children, Emil and Ida.',
          ),
        ],
      ),
      version(
        'v5',
        day(4, 12, 30),
        'agent',
        source: 'Chat',
        paths: <String>['USER.md'],
        added: 1,
        changes: <Map<String, dynamic>>[
          change(
            'USER.md',
            'USER',
            'added',
            'f40',
            after: '- **Works** from home on Fridays. <!-- f:f40 -->',
          ),
        ],
      ),
      for (int i = 0; i < older; i++)
        version(
          'o$i',
          day(6 + i ~/ 4, 12, 59 - i % 4),
          'agent',
          source: 'Chat',
          paths: <String>['health.md'],
          added: 1 + i % 3,
        ),
      if (older == 0)
        <String, dynamic>{
          ...version(
            'v0',
            day(9, 10, 0),
            'upkeep',
            paths: <String>['health.md', 'home/car.md'],
            added: 2,
            changes: <Map<String, dynamic>>[
              change(
                'health.md',
                'Health',
                'added',
                'f50',
                after: 'The user is allergic to nuts.',
              ),
              change(
                'home/car.md',
                'Car',
                'added',
                'f1',
                after: 'The car is a VW Golf.',
              ),
            ],
          ),
          'reason': 'start',
        },
    ];
    names = <String>['Anna', 'Jonas', 'Anneliese Größenwahn', 'Allianz'];
  }

  @override
  void dispose() {}

  /// A few weeks of use.
  void fill(DateTime now) {
    String ago(Duration d) => now.subtract(d).toUtc().toIso8601String();
    Map<String, dynamic> topic(
      String path,
      String title,
      String summary,
      int n,
      Duration age,
    ) => <String, dynamic>{
      'path': path,
      'title': title,
      'summary': summary,
      'fact_count': n,
      'updated_at': ago(age),
    };
    topics = <Map<String, dynamic>>[
      topic(
        'home/car.md',
        'Car',
        'The Golf: service, insurance and tyres',
        4,
        const Duration(minutes: 12),
      ),
      topic(
        'home/flat.md',
        'Flat in Kiel',
        'Rent, landlord, and what is broken',
        9,
        const Duration(days: 3),
      ),
      topic(
        'people/anna.md',
        'Anna',
        'Sister, lives in Lübeck with two kids',
        14,
        const Duration(days: 1),
      ),
      topic(
        'people/jonas.md',
        'Jonas',
        'Friend from university, runs a bakery',
        6,
        const Duration(days: 20),
      ),
      topic(
        'work/website-relaunch.md',
        'Website relaunch',
        'Deadline, open tasks and who decides what in the new project',
        23,
        const Duration(hours: 5),
      ),
      topic(
        'health.md',
        'Health',
        'Allergies, doctors and running',
        7,
        const Duration(days: 2),
      ),
    ];
    changes = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'c1',
        'kind': 'updated',
        'text': 'The car insurance is with Allianz.',
        'before': 'The car insurance is with HUK.',
        'path': 'home/car.md',
        'at': ago(const Duration(minutes: 12)),
      },
      <String, dynamic>{
        'id': 'c2',
        'kind': 'added',
        'text': 'The relaunch goes live on 15 January.',
        'path': 'work/website-relaunch.md',
        'at': ago(const Duration(hours: 5)),
      },
      <String, dynamic>{
        'id': 'c3',
        'kind': 'added',
        'text': 'Anna\'s son Emil starts school in August.',
        'path': 'people/anna.md',
        'at': ago(const Duration(days: 1)),
      },
      <String, dynamic>{
        'id': 'c4',
        'kind': 'moved',
        'text': 'The user runs twice a week.',
        'path': 'health.md',
        'at': ago(const Duration(days: 2)),
      },
    ];
    conflicts = <Map<String, dynamic>>[
      <String, dynamic>{
        'facts': <Map<String, dynamic>>[
          fact(
            'f10',
            'Anna\'s birthday is on 4 May.',
            'people/anna.md',
            date: '2026-03-02',
            conflict: 'f11',
          ),
          fact(
            'f11',
            'Anna\'s birthday is on 14 May.',
            'people/anna.md',
            date: '2026-12-20',
            kind: 'voice',
            conflict: 'f10',
          ),
        ],
      },
    ];
    pages['home/car.md'] = <String, dynamic>{
      'path': 'home/car.md',
      'title': 'Car',
      'summary': 'The user\'s car: model, service, insurance and tyres.',
      'facts': <Map<String, dynamic>>[
        fact(
          'f1',
          'The car is a VW Golf, built in 2019.',
          'home/car.md',
          date: '2026-03-02',
          title: 'Which winter tyres fit?',
          quote: 'I have a 2019 Golf, which winter tyres fit on it?',
        ),
        fact(
          'f2',
          'The insurance is with Allianz, since the start of December. The '
              'contract runs for one year and ends on its own.',
          'home/car.md',
          date: '2026-12-22',
          kind: 'voice',
          title: '22 December, 9:14',
          quote:
              'So I moved the car insurance over to Allianz now, it runs a '
              'year and then it just ends.',
        ),
        fact(
          'f3',
          'The next service is due in March 2027.',
          'home/car.md',
          date: '2026-11-04',
          kind: 'import',
          title: 'Car service costs',
          quote: 'next service is march 2027',
        ),
        fact(
          'f4',
          'The winter tyres are in the cellar.',
          'home/car.md',
          date: '2026-10-12',
          kind: 'user',
        ),
      ],
      'history': <Map<String, dynamic>>[
        fact(
          'f5',
          'The insurance is with HUK.',
          'home/car.md',
          date: '2026-03-02',
          until: '2026-12-22',
          quote: 'my insurance is HUK',
        ),
        fact(
          'f6',
          'The summer tyres are on the car.',
          'home/car.md',
          date: '2026-04-10',
          until: '2026-10-12',
        ),
      ],
    };
  }
}

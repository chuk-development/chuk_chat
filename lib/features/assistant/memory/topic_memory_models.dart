/// What a Sidekick knows, as the app shows it: topics, facts, changes.
///
/// The host owns the memory (docs/agents/TOPIC_MEMORY.md). These classes read
/// the wire frames. They accept missing and unknown keys: a host that is a
/// little older or newer must never empty the screen.
library;

import 'package:flutter/foundation.dart';

String _str(Object? v) => v is String ? v.trim() : '';

String? _strOrNull(Object? v) {
  final String s = _str(v);
  return s.isEmpty ? null : s;
}

int _int(Object? v) => v is num ? v.toInt() : 0;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

/// The maps of a wire list; anything else in it is skipped.
Iterable<Map<String, dynamic>> _maps(Object? v) => v is List
    ? v.whereType<Map<Object?, Object?>>().map(
        (Map<Object?, Object?> m) => <String, dynamic>{
          for (final MapEntry<Object?, Object?> e in m.entries)
            '${e.key}': e.value,
        },
      )
    : const <Map<String, dynamic>>[];

/// "people/anna-lena.md" gives "People"; a file with no folder gives "".
String folderLabel(String path) {
  final int cut = path.lastIndexOf('/');
  return cut <= 0 ? '' : _words(path.substring(0, cut));
}

/// The name of a topic whose title the host did not send.
String titleFromPath(String path) {
  final String file = path.split('/').last;
  return _words(file.replaceFirst(RegExp(r'\.md$'), ''));
}

String _words(String slug) {
  final String t = slug
      .replaceAll(RegExp('[-_]+'), ' ')
      .replaceAll('/', ' / ')
      .trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

/// One line of the topic list.
@immutable
class MemoryTopic {
  const MemoryTopic({
    required this.path,
    required this.title,
    this.summary = '',
    this.factCount = 0,
    this.updatedAt,
  });

  static MemoryTopic? fromJson(Map<String, dynamic> j) {
    final String path = _str(j['path']);
    if (path.isEmpty) return null;
    return MemoryTopic(
      path: path,
      title: _strOrNull(j['title']) ?? titleFromPath(path),
      summary: _str(j['summary']),
      factCount: _int(j['fact_count']),
      updatedAt: _date(j['updated_at']),
    );
  }

  final String path;
  final String title;
  final String summary;
  final int factCount;
  final DateTime? updatedAt;

  String get folder => folderLabel(path);
}

/// One statement in the memory, and where it comes from.
@immutable
class MemoryFact {
  const MemoryFact({
    required this.id,
    required this.text,
    required this.path,
    this.date,
    this.sourceKind = '',
    this.sourceTitle = '',
    this.quote = '',
    this.until,
    this.replacedBy,
    this.conflictWith,
  });

  static MemoryFact? fromJson(Map<String, dynamic> j, {String path = ''}) {
    final String id = _str(j['id']);
    final String text = _str(j['text']);
    if (id.isEmpty || text.isEmpty) return null;
    return MemoryFact(
      id: id,
      text: text,
      path: _strOrNull(j['path']) ?? path,
      date: _date(j['date']),
      sourceKind: _str(j['source_kind']),
      sourceTitle: _str(j['source_title']),
      quote: _str(j['quote']),
      until: _date(j['until']),
      replacedBy: _strOrNull(j['replaced_by']),
      conflictWith: _strOrNull(j['conflict_with']),
    );
  }

  final String id;
  final String text;
  final String path;
  final DateTime? date;
  final String sourceKind;
  final String sourceTitle;
  final String quote;

  /// Set on an old fact: it was true until this day.
  final DateTime? until;
  final String? replacedBy;
  final String? conflictWith;

  /// The source in plain words.
  String get sourceLabel {
    final String kind = switch (sourceKind) {
      'voice' => 'Voice note',
      'turn' => 'Chat',
      'note' => 'Note',
      'import' => 'Imported chat',
      'user' => 'You wrote this',
      _ => '',
    };
    if (sourceTitle.isEmpty) return kind;
    return kind.isEmpty || sourceKind == 'user'
        ? sourceTitle
        : '$kind: $sourceTitle';
  }
}

/// Two statements that cannot both be the current truth.
@immutable
class MemoryConflict {
  const MemoryConflict(this.a, this.b);

  final MemoryFact a;
  final MemoryFact b;

  /// The same pair has the same key, whichever way around it came.
  String get key => (<String>[a.id, b.id]..sort()).join('|');

  /// The pairs inside [facts], each once. A fact whose partner is not in the
  /// list gives none.
  static List<MemoryConflict> pairsIn(Iterable<MemoryFact> facts) {
    final Map<String, MemoryFact> byId = <String, MemoryFact>{
      for (final MemoryFact f in facts) f.id: f,
    };
    final Map<String, MemoryConflict> out = <String, MemoryConflict>{};
    for (final MemoryFact f in byId.values) {
      final MemoryFact? other = byId[f.conflictWith];
      if (other == null || identical(other, f)) continue;
      final MemoryConflict pair = MemoryConflict(f, other);
      out.putIfAbsent(pair.key, () => pair);
    }
    return out.values.toList();
  }
}

enum MemoryChangeKind { added, updated, moved, removed }

/// One entry of "Recently learned". [undo] works on its [id].
@immutable
class MemoryChange {
  const MemoryChange({
    required this.id,
    required this.kind,
    required this.text,
    required this.path,
    this.before = '',
    this.at,
  });

  static MemoryChange? fromJson(Map<String, dynamic> j) {
    final String id = _str(j['id']);
    final String text = _strOrNull(j['text']) ?? _str(j['after']);
    final String before = _str(j['before']);
    if (id.isEmpty || (text.isEmpty && before.isEmpty)) return null;
    return MemoryChange(
      id: id,
      kind: switch (_str(j['kind'])) {
        _ when text.isEmpty => MemoryChangeKind.removed,
        'moved' || 'move' => MemoryChangeKind.moved,
        'added' || 'new' => MemoryChangeKind.added,
        'updated' || 'replace' || 'edit' => MemoryChangeKind.updated,
        _ => before.isEmpty ? MemoryChangeKind.added : MemoryChangeKind.updated,
      },
      text: text,
      before: before == text ? '' : before,
      path: _str(j['path']),
      at: _date(j['at']),
    );
  }

  final String id;
  final MemoryChangeKind kind;

  /// What stands there now. Empty when the line is gone ([before] has it).
  final String text;
  final String before;
  final String path;
  final DateTime? at;
}

/// How far the host is with the files it was given (`import` on the wire).
@immutable
class MemoryReading {
  const MemoryReading({
    required this.total,
    required this.done,
    this.failed = 0,
  });

  static MemoryReading? fromJson(Object? v) {
    if (v is! Map) return null;
    final int total = _int(v['total']);
    if (total <= 0) return null;
    return MemoryReading(
      total: total,
      done: _int(v['done']).clamp(0, total),
      failed: _int(v['failed']).clamp(0, total),
    );
  }

  final int total;
  final int done;
  final int failed;

  bool get active => done + failed < total;
}

/// The answer to `memory_topics`.
@immutable
class MemoryOverview {
  const MemoryOverview({
    this.topics = const <MemoryTopic>[],
    this.changes = const <MemoryChange>[],
    this.conflicts = const <MemoryConflict>[],
    this.reading,
  });

  factory MemoryOverview.fromJson(Map<String, dynamic> j) {
    final Map<String, MemoryConflict> conflicts = <String, MemoryConflict>{};
    for (final Map<String, dynamic> c in _maps(j['conflicts'])) {
      final List<MemoryFact> pair = <MemoryFact>[
        for (final Map<String, dynamic> f in _maps(c['facts']))
          ?MemoryFact.fromJson(f),
      ];
      if (pair.length < 2) continue;
      final MemoryConflict conflict = MemoryConflict(pair[0], pair[1]);
      conflicts.putIfAbsent(conflict.key, () => conflict);
    }
    return MemoryOverview(
      topics: <MemoryTopic>[
        for (final Map<String, dynamic> t in _maps(j['topics']))
          ?MemoryTopic.fromJson(t),
      ],
      changes: <MemoryChange>[
        for (final Map<String, dynamic> c in _maps(j['changes']))
          ?MemoryChange.fromJson(c),
      ],
      conflicts: conflicts.values.toList(),
      reading: MemoryReading.fromJson(j['import']),
    );
  }

  final List<MemoryTopic> topics;
  final List<MemoryChange> changes;
  final List<MemoryConflict> conflicts;
  final MemoryReading? reading;

  bool get isEmpty => topics.isEmpty && changes.isEmpty && conflicts.isEmpty;

  /// The topics by folder. Folders in alphabetical order, topics with no
  /// folder last; the topic that changed last comes first in its folder.
  List<(String folder, List<MemoryTopic> topics)> get byFolder {
    final Map<String, List<MemoryTopic>> map = <String, List<MemoryTopic>>{};
    for (final MemoryTopic t in topics) {
      (map[t.folder] ??= <MemoryTopic>[]).add(t);
    }
    final List<String> names = map.keys.toList()
      ..sort((String a, String b) {
        if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    final DateTime never = DateTime.fromMillisecondsSinceEpoch(0);
    return <(String, List<MemoryTopic>)>[
      for (final String name in names)
        (
          name,
          (map[name] ?? <MemoryTopic>[])..sort((MemoryTopic a, MemoryTopic b) {
            final int byDate = (b.updatedAt ?? never).compareTo(
              a.updatedAt ?? never,
            );
            return byDate != 0 ? byDate : a.title.compareTo(b.title);
          }),
        ),
    ];
  }

  MemoryTopic? topicAt(String path) {
    for (final MemoryTopic t in topics) {
      if (t.path == path) return t;
    }
    return null;
  }
}

/// The answer to `memory_topic`.
@immutable
class MemoryTopicDetail {
  const MemoryTopicDetail({
    required this.path,
    required this.title,
    this.summary = '',
    this.facts = const <MemoryFact>[],
    this.history = const <MemoryFact>[],
  });

  factory MemoryTopicDetail.fromJson(
    Map<String, dynamic> j, {
    required String path,
  }) {
    final String at = _strOrNull(j['path']) ?? path;
    return MemoryTopicDetail(
      path: at,
      title: _strOrNull(j['title']) ?? titleFromPath(at),
      summary: _str(j['summary']),
      facts: factsFromJson(j['facts'], path: at),
      history: factsFromJson(j['history'], path: at),
    );
  }

  final String path;
  final String title;
  final String summary;
  final List<MemoryFact> facts;
  final List<MemoryFact> history;
}

List<MemoryFact> factsFromJson(Object? v, {String path = ''}) => <MemoryFact>[
  for (final Map<String, dynamic> f in _maps(v))
    ?MemoryFact.fromJson(f, path: path),
];

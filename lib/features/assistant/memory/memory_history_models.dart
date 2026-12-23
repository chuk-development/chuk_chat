/// The history of the memory as the app shows it: who changed what and when,
/// and what a step back does (docs/agents/TOPIC_MEMORY.md, "Versions").
library;

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';

/// Who made an entry. The names are the wire names.
enum MemoryAuthor {
  user,
  agent,
  import,
  upkeep,
  review,
  takeover,
  restore;

  static MemoryAuthor fromWire(Object? v) => MemoryAuthor.values.firstWhere(
    (MemoryAuthor a) => a.name == v,
    orElse: () => MemoryAuthor.agent,
  );
}

/// Memory lines are Markdown on the disk. The user reads sentences: no
/// bullet, no heading mark, no comment, no bold marks.
String memorySentence(Object? v) => memoryString(v)
    .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
    .replaceAll(RegExp(r'^[ \t]*(#{1,6}|[-*+>])[ \t]+', multiLine: true), '')
    .replaceAll('**', '')
    .replaceAll(RegExp(r'\n{2,}'), '\n')
    .trim();

/// One entry of the history.
@immutable
class MemoryVersion {
  const MemoryVersion({
    required this.id,
    required this.who,
    this.at,
    this.reason = '',
    this.sourceTitle = '',
    this.paths = const <String>[],
    this.added = 0,
    this.changed = 0,
    this.ended = 0,
    this.removed = 0,
    this.restoredFrom,
  });

  static MemoryVersion? fromJson(Map<String, dynamic> j) {
    final String id = memoryString(j['id']);
    if (id.isEmpty) return null;
    final Object? paths = j['paths'];
    final String from = memoryString(j['restored_from']);
    return MemoryVersion(
      id: id,
      who: MemoryAuthor.fromWire(j['who']),
      at: memoryDateTime(j['at']),
      reason: memoryString(j['reason']),
      sourceTitle: memoryString(j['source_title']),
      paths: <String>[
        if (paths is List)
          for (final Object? p in paths)
            if (p is String && p.isNotEmpty) p,
      ],
      added: memoryInt(j['added']),
      changed: memoryInt(j['changed']),
      ended: memoryInt(j['ended']),
      removed: memoryInt(j['removed']),
      restoredFrom: from.isEmpty ? null : from,
    );
  }

  final String id;
  final MemoryAuthor who;
  final DateTime? at;
  final String reason;
  final String sourceTitle;
  final List<String> paths;
  final int added;
  final int changed;

  /// Statements that are not true any more. They stay as old facts.
  final int ended;
  final int removed;
  final String? restoredFrom;

  /// What was there when the history began. Nobody did that, and to take it
  /// back would empty the memory.
  bool get isStart => reason == 'start';

  int get total => added + changed + ended + removed;

  /// The local day, for the groups of the list.
  DateTime? get day {
    final DateTime? t = at?.toLocal();
    return t == null ? null : DateTime(t.year, t.month, t.day);
  }
}

/// One page of the history. [next] asks for the page after it.
@immutable
class MemoryVersionPage {
  const MemoryVersionPage(this.versions, {this.next});

  factory MemoryVersionPage.fromJson(Map<String, dynamic> j) {
    final Object? next = j['next'];
    return MemoryVersionPage(<MemoryVersion>[
      for (final Map<String, dynamic> v in memoryMaps(j['versions']))
        ?MemoryVersion.fromJson(v),
    ], next: next == null || '$next'.isEmpty ? null : next);
  }

  final List<MemoryVersion> versions;

  /// Opaque: it goes back to the host as it came.
  final Object? next;
}

enum MemoryDiffKind { added, changed, ended, removed }

/// One statement that an entry changed.
@immutable
class MemoryDiff {
  const MemoryDiff({
    required this.path,
    required this.title,
    required this.kind,
    this.factId,
    this.before = '',
    this.after = '',
    this.movedFrom,
  });

  static MemoryDiff? fromJson(Map<String, dynamic> j) {
    final String before = memorySentence(j['before']);
    final String after = memorySentence(j['after']);
    if (before.isEmpty && after.isEmpty) return null;
    final String path = memoryString(j['path']);
    final String title = memoryString(j['title']);
    final String fact = memoryString(j['fact_id']);
    final String from = memoryString(j['moved_from']);
    return MemoryDiff(
      path: path,
      title: title.isEmpty ? titleFromPath(path) : title,
      kind: switch (memoryString(j['kind'])) {
        'added' => MemoryDiffKind.added,
        'ended' => MemoryDiffKind.ended,
        'removed' => MemoryDiffKind.removed,
        'changed' => MemoryDiffKind.changed,
        _ when before.isEmpty => MemoryDiffKind.added,
        _ when after.isEmpty => MemoryDiffKind.removed,
        _ => MemoryDiffKind.changed,
      },
      factId: fact.isEmpty ? null : fact,
      before: before,
      after: after,
      movedFrom: from.isEmpty ? null : from,
    );
  }

  final String path;
  final String title;
  final MemoryDiffKind kind;
  final String? factId;
  final String before;
  final String after;

  /// The topic in which it stood before.
  final String? movedFrom;

  /// The statement this row is about.
  String get text => after.isEmpty ? before : after;

  /// The same words in another topic.
  bool get isMove => movedFrom != null && before == after;

  String get key => '$path|${factId ?? text}';
}

List<MemoryDiff> _diffs(Object? v) => <MemoryDiff>[
  for (final Map<String, dynamic> c in memoryMaps(v)) ?MemoryDiff.fromJson(c),
];

/// The answer to `memory_version`.
@immutable
class MemoryVersionDetail {
  const MemoryVersionDetail(this.id, this.changes, {this.more = 0});

  factory MemoryVersionDetail.fromJson(
    Map<String, dynamic> j, {
    required String id,
  }) =>
      MemoryVersionDetail(id, _diffs(j['changes']), more: memoryInt(j['more']));

  final String id;
  final List<MemoryDiff> changes;

  /// Changes that the computer did not send: the entry is too large.
  final int more;

  /// The changes by topic, in the order in which they came.
  List<(String path, String title, List<MemoryDiff> changes)> get byTopic {
    final Map<String, List<MemoryDiff>> map = <String, List<MemoryDiff>>{};
    for (final MemoryDiff c in changes) {
      (map[c.path] ??= <MemoryDiff>[]).add(c);
    }
    return <(String, String, List<MemoryDiff>)>[
      for (final MapEntry<String, List<MemoryDiff>> e in map.entries)
        (e.key, e.value.first.title, e.value),
    ];
  }
}

/// Two statements in the way of each other: the old one that would come back
/// and the newer one that stands there now.
@immutable
class MemoryCollision {
  const MemoryCollision({
    required this.path,
    required this.title,
    this.factId,
    this.then = '',
    this.now = '',
  });

  factory MemoryCollision.fromJson(Map<String, dynamic> j) {
    final String path = memoryString(j['path']);
    final String title = memoryString(j['title']);
    final String fact = memoryString(j['fact_id']);
    return MemoryCollision(
      path: path,
      title: title.isEmpty ? titleFromPath(path) : title,
      factId: fact.isEmpty ? null : fact,
      then: memorySentence(j['then']),
      now: memorySentence(j['now']),
    );
  }

  final String path;
  final String title;
  final String? factId;
  final String then;
  final String now;
}

enum MemoryRestoreScope { fact, topic, all }

/// A step back. [before] true takes the entry [version] back, false brings
/// the state right after it.
@immutable
class MemoryRestore {
  const MemoryRestore({
    required this.scope,
    required this.version,
    required this.before,
    this.factId,
    this.path,
    this.force = false,
  });

  /// Everything that the entry [version] changed.
  const MemoryRestore.entry(String version)
    : this(scope: MemoryRestoreScope.all, version: version, before: true);

  const MemoryRestore.topic(String version, String path)
    : this(
        scope: MemoryRestoreScope.topic,
        version: version,
        before: true,
        path: path,
      );

  /// The whole memory as it was right after [version].
  const MemoryRestore.day(String version)
    : this(scope: MemoryRestoreScope.all, version: version, before: false);

  MemoryRestore.fact(String version, MemoryDiff change)
    : this(
        scope: MemoryRestoreScope.fact,
        version: version,
        before: true,
        factId: change.factId,
        path: change.path,
      );

  final MemoryRestoreScope scope;
  final String version;
  final bool before;
  final String? factId;
  final String? path;

  /// Take the old statement where a newer one is in the way.
  final bool force;

  MemoryRestore get forced => MemoryRestore(
    scope: scope,
    version: version,
    before: before,
    factId: factId,
    path: path,
    force: true,
  );

  Map<String, dynamic> toJson({bool dryRun = false}) => <String, dynamic>{
    'scope': scope.name,
    'version': version,
    'to': before ? 'before' : 'at',
    'fact_id': ?factId,
    'path': ?path,
    if (dryRun) 'dry_run': true,
    if (force) 'force': true,
  };
}

/// What a step back did, or would do.
@immutable
class MemoryRestoreResult {
  const MemoryRestoreResult({
    this.version,
    this.changes = const <MemoryDiff>[],
    this.collisions = const <MemoryCollision>[],
    this.more = 0,
  });

  factory MemoryRestoreResult.fromJson(Map<String, dynamic> j) {
    final String version = memoryString(j['version']);
    return MemoryRestoreResult(
      version: version.isEmpty ? null : version,
      changes: _diffs(j['changes']),
      collisions: <MemoryCollision>[
        for (final Map<String, dynamic> c in memoryMaps(j['collisions']))
          MemoryCollision.fromJson(c),
      ],
      more: memoryInt(j['more']),
    );
  }

  /// The new entry. Taking it back undoes the step.
  final String? version;
  final List<MemoryDiff> changes;
  final List<MemoryCollision> collisions;

  /// Changes that the computer did not send.
  final int more;

  /// The host changed nothing: newer statements are in the way.
  bool get blocked => version == null && collisions.isNotEmpty;

  /// It already was like that.
  bool get nothing => version == null && changes.isEmpty && collisions.isEmpty;
}

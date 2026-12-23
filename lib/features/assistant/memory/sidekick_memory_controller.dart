/// The state behind the Memory screen of one Sidekick: the overview, the open
/// topic and the search. The page draws it; tests drive it with a fake host.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';

/// What the screen shows as a whole. With an [SidekickMemoryController.overview]
/// on screen the page keeps showing it, whatever happens to the link.
enum MemoryView { loading, offline, unsupported, error, ready }

/// One row of "Recently learned" from the history. [detail] is null when the
/// entry is too large to spell out.
typedef MemoryRecent = ({MemoryVersion version, MemoryVersionDetail? detail});

/// Entries that "Recently learned" reads.
const int _kRecentVersions = 6;

/// An entry with more changes than this shows its counts, not its text.
const int _kRecentSpelledOut = 6;

class SidekickMemoryController extends ChangeNotifier {
  SidekickMemoryController({
    required this.service,
    this.searchDelay = const Duration(milliseconds: 250),
    this.reloadDelay = const Duration(milliseconds: 400),
    this.pollEvery = const Duration(seconds: 8),
  }) {
    service.host.state.addListener(_hostChanged);
    service.host.capabilities.addListener(_abilitiesChanged);
    _hadHistory = hasHistory;
    _changed = service.changed.listen((_) => _reloadSoon());
    _hostChanged();
  }

  final TopicMemoryService service;
  final Duration searchDelay;

  /// Several pushes in a row (files being read) make one reload.
  final Duration reloadDelay;

  /// While the host reads files, the progress is asked for again.
  final Duration pollEvery;

  late final StreamSubscription<Map<String, dynamic>> _changed;
  Timer? _reload;
  Timer? _searchTimer;
  bool _disposed = false;

  MemoryOverview? overview;
  bool _loading = false;
  bool _again = false;
  TopicMemoryException? error;

  // The open topic.
  String? openPath;
  MemoryTopicDetail? topic;
  TopicMemoryException? topicError;
  bool topicLoading = false;
  int _topicTurn = 0;

  // The search.
  String query = '';
  List<MemoryFact>? results;
  TopicMemoryException? searchError;
  bool searching = false;
  int _searchTurn = 0;

  // The history (hosts with [kMemoryVersionsCapability]).
  bool get hasHistory => service.hasHistory;

  /// What the last entries changed. Null: use [MemoryOverview.changes].
  List<MemoryRecent>? recent;

  /// The first read of [recent] still runs.
  bool get recentLoading => hasHistory && recent == null && _loading;

  /// Goes up after each step back, so that an open history reloads.
  final ValueNotifier<int> restores = ValueNotifier<int>(0);

  /// The rows that were taken back while this screen is open: the entry id,
  /// or `entry/row`. The value is the entry that undoes it.
  final Map<String, String> takenBack = <String, String>{};

  /// Closes the notice that offers an undo. Its button needs this controller.
  VoidCallback? closeNotice;

  /// The facts, changes and conflicts an edit is running for.
  final Set<String> busy = <String>{};

  MemoryHostState get hostState => service.host.state.value;
  bool get online => hostState == MemoryHostState.ready;

  MemoryView get view {
    if (overview != null) return MemoryView.ready;
    return switch (hostState) {
      MemoryHostState.offline => MemoryView.offline,
      MemoryHostState.unsupported => MemoryView.unsupported,
      MemoryHostState.connecting => MemoryView.loading,
      MemoryHostState.ready =>
        error == null ? MemoryView.loading : MemoryView.error,
    };
  }

  bool get searchOpen => query.isNotEmpty;

  /// The conflicts of one topic: those the host listed, and the pairs inside
  /// the open topic itself.
  List<MemoryConflict> conflictsOf(String path) {
    final Map<String, MemoryConflict> out = <String, MemoryConflict>{
      for (final MemoryConflict c
          in overview?.conflicts ?? const <MemoryConflict>[])
        if (c.a.path == path || c.b.path == path) c.key: c,
    };
    final MemoryTopicDetail? open = topic;
    if (open != null && open.path == path) {
      for (final MemoryConflict c in MemoryConflict.pairsIn(open.facts)) {
        out.putIfAbsent(c.key, () => c);
      }
    }
    return out.values.toList();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  MemoryHostState? _lastHost;

  void _hostChanged() {
    final MemoryHostState now = hostState;
    if (now == _lastHost) return;
    _lastHost = now;
    if (now == MemoryHostState.ready) {
      unawaited(load());
      final String? path = openPath;
      if (path != null) unawaited(openTopic(path));
      if (searchOpen) search(query);
    }
    _notify();
  }

  bool _hadHistory = false;

  void _abilitiesChanged() {
    if (hasHistory == _hadHistory) return;
    _hadHistory = hasHistory;
    if (!hasHistory) recent = null;
    if (hasHistory && hostState == MemoryHostState.ready) unawaited(load());
    _notify();
  }

  void _reloadSoon() {
    _reload?.cancel();
    _reload = Timer(reloadDelay, () => unawaited(refresh()));
  }

  /// Loads the overview. Calls that come while one runs join into one more.
  Future<void> load() async {
    if (_loading) {
      _again = true;
      return;
    }
    if (hostState != MemoryHostState.ready) {
      _notify();
      return;
    }
    _loading = true;
    error = null;
    _notify();
    try {
      final Future<List<MemoryRecent>?>? last = hasHistory
          ? _readRecent()
          : null;
      overview = await service.topics();
      if (last != null) {
        _notify();
        recent = await last;
      }
    } on TopicMemoryException catch (e) {
      // Offline has its own state; only a real failure is an error.
      if (e.problem != MemoryProblem.offline) error = e;
    } finally {
      _loading = false;
    }
    if (_disposed) return;
    if (_again) {
      _again = false;
      unawaited(load());
    } else if (overview?.reading?.active ?? false) {
      _reload?.cancel();
      _reload = Timer(pollEvery, () => unawaited(load()));
    }
    _notify();
  }

  /// The last entries with their text. An entry that was taken back later is
  /// not "learned" any more, and a step back is not something learned.
  Future<List<MemoryRecent>?> _readRecent() async {
    final List<MemoryVersion> versions;
    final List<MemoryVersionDetail?> details;
    try {
      versions = (await service.versions(limit: _kRecentVersions)).versions;
      details = await Future.wait(<Future<MemoryVersionDetail?>>[
        for (final MemoryVersion v in versions)
          if (v.total <= _kRecentSpelledOut || v.who == MemoryAuthor.restore)
            _detailOrNull(v.id)
          else
            Future<MemoryVersionDetail?>.value(),
      ]);
    } on TopicMemoryException {
      return recent;
    }
    final Map<String, String> restored = <String, String>{};
    final List<MemoryRecent> out = <MemoryRecent>[];
    for (final (int i, MemoryVersion v) in versions.indexed) {
      if (v.isStart) continue;
      final MemoryVersionDetail? d = details[i];
      final List<MemoryDiff> changes = d?.changes ?? const <MemoryDiff>[];
      if (v.who == MemoryAuthor.restore) {
        for (final MemoryDiff c in changes) {
          restored.putIfAbsent(c.key, () => c.after);
        }
        continue;
      }
      final bool gone =
          changes.isNotEmpty &&
          changes.every(
            (MemoryDiff c) => (restored[c.key] ?? c.after) != c.after,
          );
      if (gone || (d != null && changes.isEmpty)) continue;
      out.add((version: v, detail: d));
    }
    return out;
  }

  Future<MemoryVersionDetail?> _detailOrNull(String id) async {
    try {
      return await service.version(id);
    } on TopicMemoryException {
      return null;
    }
  }

  /// Runs one step back and reloads what is open. Throws a
  /// [TopicMemoryException]. A blocked step changed nothing.
  Future<MemoryRestoreResult> restore(
    MemoryRestore step, {
    required String busyKey,
  }) async {
    busy.add(busyKey);
    _notify();
    try {
      final MemoryRestoreResult result = await service.restore(step);
      if (!_disposed && !result.blocked && !result.nothing) {
        restores.value++;
        await refresh();
      }
      return result;
    } on TopicMemoryException catch (e) {
      // The computer can have done it although no answer came.
      if (!_disposed && e.problem == MemoryProblem.timeout) {
        restores.value++;
        unawaited(refresh());
      }
      rethrow;
    } finally {
      busy.remove(busyKey);
      _notify();
    }
  }

  /// Marks the row [key] as taken back by the entry [by], or not any more.
  void markTakenBack(String key, String? by) {
    if (by == null) {
      takenBack.remove(key);
    } else {
      takenBack[key] = by;
    }
    _notify();
  }

  /// The overview and whatever is open on top of it.
  Future<void> refresh() async {
    final String? path = openPath;
    if (searchOpen) search(query);
    await Future.wait(<Future<void>>[
      load(),
      if (path != null) openTopic(path),
    ]);
  }

  // ------------------------------------------------------------ topic --

  Future<void> openTopic(String path) async {
    final int turn = ++_topicTurn;
    if (topic?.path != path) topic = null;
    openPath = path;
    topicError = null;
    topicLoading = true;
    _notify();
    MemoryTopicDetail? next;
    TopicMemoryException? problem;
    bool gone = false;
    try {
      next = await service.topic(path);
    } on TopicMemoryException catch (e) {
      problem = e;
      // The computer says no: what is on screen is not there any more.
      gone = e.problem == MemoryProblem.refused;
    }
    if (_disposed || turn != _topicTurn) return;
    if (next != null || gone) topic = next;
    topicError = problem;
    topicLoading = false;
    _notify();
  }

  /// Nothing is open any more. [topic] stays: its page still shows it while
  /// it slides away.
  void closeTopic() {
    if (openPath == null) return;
    _topicTurn++;
    openPath = null;
    topicError = null;
    topicLoading = false;
    _notify();
  }

  // ----------------------------------------------------------- search --

  void search(String text) {
    final String next = text.trim();
    final bool same = next == query;
    query = next;
    final int turn = ++_searchTurn;
    _searchTimer?.cancel();
    if (next.isEmpty) {
      results = null;
      searchError = null;
      searching = false;
      _notify();
      return;
    }
    searching = !same || results == null;
    _notify();
    _searchTimer = Timer(searchDelay, () => unawaited(_runSearch(turn)));
  }

  Future<void> _runSearch(int turn) async {
    List<MemoryFact>? found;
    TopicMemoryException? problem;
    try {
      found = await service.search(query);
    } on TopicMemoryException catch (e) {
      problem = e;
    }
    if (_disposed || turn != _searchTurn) return;
    if (found != null) results = found;
    searchError = problem;
    searching = false;
    _notify();
  }

  // ------------------------------------------------------------ edits --

  Future<TopicMemoryException?> editFact(MemoryFact fact, String text) {
    final String next = text.trim();
    if (next.isEmpty || next == fact.text) {
      return Future<TopicMemoryException?>.value();
    }
    return _edit(MemoryEditOp.edit, fact.id, text: next);
  }

  Future<TopicMemoryException?> moveFact(MemoryFact fact, String path) =>
      path == fact.path
      ? Future<TopicMemoryException?>.value()
      : _edit(MemoryEditOp.move, fact.id, path: path);

  Future<TopicMemoryException?> forgetFact(MemoryFact fact) =>
      _edit(MemoryEditOp.forget, fact.id);

  Future<TopicMemoryException?> undo(MemoryChange change) =>
      _edit(MemoryEditOp.undo, change.id);

  /// [right] is the true one of the two.
  Future<TopicMemoryException?> resolve(
    MemoryConflict conflict,
    MemoryFact right,
  ) => _edit(MemoryEditOp.resolve, right.id, busyKey: conflict.key);

  Future<TopicMemoryException?> keepBoth(MemoryConflict conflict) =>
      _edit(MemoryEditOp.keepBoth, conflict.a.id, busyKey: conflict.key);

  /// Runs one edit and reloads. Returns what went wrong, or null.
  Future<TopicMemoryException?> _edit(
    MemoryEditOp op,
    String id, {
    String? text,
    String? path,
    String? busyKey,
  }) async {
    final String key = busyKey ?? id;
    if (!busy.add(key)) return null;
    _notify();
    TopicMemoryException? problem;
    try {
      await service.edit(op, id, text: text, path: path);
      await refresh();
    } on TopicMemoryException catch (e) {
      problem = e;
    } finally {
      busy.remove(key);
    }
    _notify();
    return problem;
  }

  @override
  void dispose() {
    _disposed = true;
    final VoidCallback? close = closeNotice;
    if (close != null) scheduleMicrotask(close);
    service.host.capabilities.removeListener(_abilitiesChanged);
    restores.dispose();
    service.host.state.removeListener(_hostChanged);
    unawaited(_changed.cancel());
    _reload?.cancel();
    _searchTimer?.cancel();
    super.dispose();
  }
}

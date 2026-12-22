/// The state behind the Memory screen of one Sidekick: the overview, the open
/// topic and the search. The page draws it; tests drive it with a fake host.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';

/// What the screen shows as a whole. With an [SidekickMemoryController.overview]
/// on screen the page keeps showing it, whatever happens to the link.
enum MemoryView { loading, offline, unsupported, error, ready }

class SidekickMemoryController extends ChangeNotifier {
  SidekickMemoryController({
    required this.service,
    this.searchDelay = const Duration(milliseconds: 250),
    this.reloadDelay = const Duration(milliseconds: 400),
    this.pollEvery = const Duration(seconds: 8),
  }) {
    service.host.state.addListener(_hostChanged);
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
  String? error;

  // The open topic.
  String? openPath;
  MemoryTopicDetail? topic;
  String? topicError;
  bool topicLoading = false;
  int _topicTurn = 0;

  // The search.
  String query = '';
  List<MemoryFact>? results;
  String? searchError;
  bool searching = false;
  int _searchTurn = 0;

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
      overview = await service.topics();
    } on TopicMemoryException catch (e) {
      // Offline has its own state; only a real failure is an error.
      if (e.problem != MemoryProblem.offline) error = e.message;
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
    String? problem;
    bool gone = false;
    try {
      next = await service.topic(path);
    } on TopicMemoryException catch (e) {
      problem = e.message;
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
    String? problem;
    try {
      found = await service.search(query);
    } on TopicMemoryException catch (e) {
      problem = e.message;
    }
    if (_disposed || turn != _searchTurn) return;
    if (found != null) results = found;
    searchError = problem;
    searching = false;
    _notify();
  }

  // ------------------------------------------------------------ edits --

  Future<String?> editFact(MemoryFact fact, String text) {
    final String next = text.trim();
    if (next.isEmpty || next == fact.text) return Future<String?>.value();
    return _edit(MemoryEditOp.edit, fact.id, text: next);
  }

  Future<String?> moveFact(MemoryFact fact, String path) => path == fact.path
      ? Future<String?>.value()
      : _edit(MemoryEditOp.move, fact.id, path: path);

  Future<String?> forgetFact(MemoryFact fact) =>
      _edit(MemoryEditOp.forget, fact.id);

  Future<String?> undo(MemoryChange change) =>
      _edit(MemoryEditOp.undo, change.id);

  /// [right] is the true one of the two.
  Future<String?> resolve(MemoryConflict conflict, MemoryFact right) =>
      _edit(MemoryEditOp.resolve, right.id, busyKey: conflict.key);

  Future<String?> keepBoth(MemoryConflict conflict) =>
      _edit(MemoryEditOp.keepBoth, conflict.a.id, busyKey: conflict.key);

  /// Runs one edit and reloads. Returns what went wrong, or null.
  Future<String?> _edit(
    MemoryEditOp op,
    String id, {
    String? text,
    String? path,
    String? busyKey,
  }) async {
    final String key = busyKey ?? id;
    if (!busy.add(key)) return null;
    _notify();
    String? problem;
    try {
      await service.edit(op, id, text: text, path: path);
      await refresh();
    } on TopicMemoryException catch (e) {
      problem = e.message;
    } finally {
      busy.remove(key);
    }
    _notify();
    return problem;
  }

  @override
  void dispose() {
    _disposed = true;
    service.host.state.removeListener(_hostChanged);
    unawaited(_changed.cancel());
    _reload?.cancel();
    _searchTimer?.cancel();
    super.dispose();
  }
}

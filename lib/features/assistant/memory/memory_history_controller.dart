/// The state behind the history of the memory: the pages of the list and the
/// open entry. It sits on the [SidekickMemoryController] of the screen, which
/// runs the steps back, so that every open screen sees the new state.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';

class MemoryHistoryController extends ChangeNotifier {
  MemoryHistoryController({
    required this.memory,
    this.path,
    this.pageSize = 30,
  }) {
    memory.service.host.state.addListener(_hostChanged);
    memory.restores.addListener(_reloadNow);
    _changed = memory.service.changed.listen((_) => _reloadSoon());
    unawaited(reload());
  }

  final SidekickMemoryController memory;

  /// Only the history of this topic. Null is the whole memory.
  final String? path;
  final int pageSize;

  late final StreamSubscription<Map<String, dynamic>> _changed;
  Timer? _soon;
  bool _disposed = false;

  /// Null until the first page is here.
  List<MemoryVersion>? versions;
  Object? _next;
  bool _loading = false;
  bool _again = false;
  bool loadingMore = false;
  TopicMemoryException? error;
  TopicMemoryException? moreError;

  // The open entry.
  MemoryVersion? open;
  MemoryVersionDetail? detail;
  TopicMemoryException? detailError;
  int _detailTurn = 0;

  bool get hasMore => _next != null;
  bool get online => memory.online;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  MemoryHostState? _lastHost;

  void _hostChanged() {
    final MemoryHostState now = memory.hostState;
    if (now == _lastHost) return;
    _lastHost = now;
    if (now == MemoryHostState.ready) _reloadNow();
    _notify();
  }

  void _reloadNow() {
    unawaited(reload());
    // Its text can be gone: "forget" also deletes from the history.
    final MemoryVersion? v = open;
    if (v != null) unawaited(show(v));
  }

  void _reloadSoon() {
    _soon?.cancel();
    _soon = Timer(memory.reloadDelay, _reloadNow);
  }

  /// Reads the newest page. What was already loaded below it stays.
  Future<void> reload() async {
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    error = null;
    _notify();
    try {
      final MemoryVersionPage page = await memory.service.versions(
        path: path,
        limit: pageSize,
      );
      final List<MemoryVersion> old = versions ?? const <MemoryVersion>[];
      final int join = page.versions.isEmpty
          ? -1
          : old.indexWhere((MemoryVersion v) => v.id == page.versions.last.id);
      if (join < 0) {
        versions = page.versions;
        _next = page.next;
      } else {
        versions = <MemoryVersion>[...page.versions, ...old.skip(join + 1)];
        if (join == old.length - 1) _next = page.next;
      }
    } on TopicMemoryException catch (e) {
      error = e;
    } finally {
      _loading = false;
    }
    if (_disposed) return;
    if (_again) {
      _again = false;
      unawaited(reload());
    }
    _notify();
  }

  /// The next older page.
  Future<void> loadMore() async {
    final Object? from = _next;
    if (from == null || loadingMore || _loading) return;
    loadingMore = true;
    moreError = null;
    _notify();
    try {
      final MemoryVersionPage page = await memory.service.versions(
        path: path,
        before: from,
        limit: pageSize,
      );
      // A reload in between can have started the list again.
      if (from == _next) {
        final List<MemoryVersion> all = versions ?? const <MemoryVersion>[];
        final Set<String> known = <String>{
          for (final MemoryVersion v in all) v.id,
        };
        final List<MemoryVersion> fresh = <MemoryVersion>[
          for (final MemoryVersion v in page.versions)
            if (known.add(v.id)) v,
        ];
        versions = <MemoryVersion>[...all, ...fresh];
        // A page with nothing new must not ask for itself for ever.
        _next = fresh.isEmpty ? null : page.next;
      }
    } on TopicMemoryException catch (e) {
      moreError = e;
    } finally {
      loadingMore = false;
    }
    _notify();
  }

  /// Opens the entry [version].
  Future<void> show(MemoryVersion version) async {
    final int turn = ++_detailTurn;
    if (open?.id != version.id) detail = null;
    open = version;
    detailError = null;
    _notify();
    MemoryVersionDetail? next;
    TopicMemoryException? problem;
    try {
      next = await memory.service.version(version.id, path: path);
    } on TopicMemoryException catch (e) {
      problem = e;
    }
    if (_disposed || turn != _detailTurn) return;
    if (next != null) detail = next;
    detailError = problem;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    memory.service.host.state.removeListener(_hostChanged);
    memory.restores.removeListener(_reloadNow);
    unawaited(_changed.cancel());
    _soon?.cancel();
    super.dispose();
  }
}

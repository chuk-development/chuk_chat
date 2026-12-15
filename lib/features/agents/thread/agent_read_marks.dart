/// What the user has already seen, per agent.
///
/// A messenger inbox needs an "unread" answer, and the app has exactly one fact
/// it can build that from: the last time something happened in a thread
/// ([AgentsAgent.lastActivity], written by `markActivity`) against the last time
/// the user had that thread open. This store keeps the second half — one
/// timestamp per thread key, persisted in `SharedPreferences` — and answers
///
///   unread == lastActivity > lastRead
///
/// That is a flag, not a count: the app does not know how many messages arrived
/// while the reader was away, and a made-up number would be worse than a dot.
/// The one number it can honestly show is how many agents are unread, which
/// is what the "Unread" filter counts.
///
/// A host that keeps a shared read record per thread (#117,
/// `thread_read_state`) is a second layer above the timestamps: when the host
/// has a record for a thread, the record's `unread` decides, so every device
/// of the user shows the same dot. A thread the host has no record for (an
/// old host, a thread with no finished run) keeps the local answer.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';

/// Sends `thread_read` for [sessionKey] to the host of that thread.
/// [source] is [AgentReadMarks.sourceOpen] or [AgentReadMarks.sourceAuto].
typedef AgentsThreadReadSink = void Function(
  String sessionKey, {
  String? runId,
  required String source,
});

/// Sends `thread_unread` for [sessionKey] to the host of that thread.
typedef AgentsThreadUnreadSink = void Function(String sessionKey);

class AgentReadMarks extends ChangeNotifier {
  AgentReadMarks();

  static final AgentReadMarks instance = AgentReadMarks();

  static const String _prefsKey = 'cowork_thread_read_marks_v1';

  final Map<String, DateTime> _marks = <String, DateTime>{};
  bool _loaded = false;

  /// How long a new mark waits before it is written to disk. Marks arrive in
  /// bursts — every thread switch, and every activity event of a live run on
  /// the open thread — and on desktop Linux each preference write rewrites the
  /// whole preferences file on the UI isolate. The in-memory mark (what the
  /// unread dots read) changes at once; only the disk copy waits, so a burst
  /// costs one write. [Duration.zero] writes at once (tests). The roster's
  /// activity writes use the same delay (`LocalAgentRosterSource`).
  static Duration persistDelay = const Duration(seconds: 1);

  Timer? _persistTimer;
  Completer<void>? _persistDone;

  bool get loaded => _loaded;

  /// When the user last had [threadKey] open, or null if never.
  DateTime? lastRead(String threadKey) => _marks[threadKey];

  // --- the host layer (#117) -------------------------------------------------

  /// `thread_read.source` of a thread the user opened.
  static const String sourceOpen = 'open';

  /// `thread_read.source` of a finished turn a visible, focused view drew.
  static const String sourceAuto = 'auto';

  /// The host's record per thread key, and the computer it came from (null:
  /// the primary link's computer).
  final Map<String, AgentsRelayThreadRead> _host =
      <String, AgentsRelayThreadRead>{};
  final Map<String, String?> _hostOf = <String, String?>{};

  /// Threads the user marked unread on this device whose mark the host has
  /// not echoed yet (or never will: an old host). Only an open clears it.
  final Set<String> _manualUnread = <String>{};

  /// The run id of the last auto read sent per thread, so one rendered turn
  /// is one frame.
  final Map<String, String> _autoSent = <String, String>{};

  /// Installed by the relay wiring (the shell); null sends nothing.
  AgentsThreadReadSink? hostReadSink;
  AgentsThreadUnreadSink? hostUnreadSink;

  /// The host's record of [threadKey], or null.
  AgentsRelayThreadRead? hostRecord(String threadKey) => _host[threadKey];

  /// Takes a `thread_read_state` from [hostId]'s computer. A full state
  /// drops that computer's records it no longer lists.
  void applyHostState(AgentsRelayThreadReadState state, {String? hostId}) {
    if (state.full) {
      final Set<String> listed = <String>{
        for (final AgentsRelayThreadRead read in state.threads) read.sessionKey,
      };
      final List<String> gone = <String>[
        for (final MapEntry<String, String?> e in _hostOf.entries)
          if (e.value == hostId && !listed.contains(e.key)) e.key,
      ];
      for (final String key in gone) {
        _host.remove(key);
        _hostOf.remove(key);
      }
    }
    for (final AgentsRelayThreadRead read in state.threads) {
      _host[read.sessionKey] = read;
      _hostOf[read.sessionKey] = hostId;
      // The host holds the mark now; it decides from here on.
      if (read.manualUnread) _manualUnread.remove(read.sessionKey);
    }
    notifyListeners();
  }

  /// Whether [threadKey] carries a manual "unread" mark, here or on the
  /// host.
  bool isManualUnread(String threadKey) =>
      _manualUnread.contains(threadKey) ||
      (_host[threadKey]?.manualUnread ?? false);

  /// The user marked [threadKey] unread: the dot shows at once, and the host
  /// keeps the mark for every device. A later auto read never clears it.
  void markUnread(String threadKey) {
    _manualUnread.add(threadKey);
    final AgentsRelayThreadRead? record = _host[threadKey];
    if (record != null) {
      _host[threadKey] = record.copyWith(manualUnread: true, unread: true);
    }
    _autoSent.remove(threadKey);
    hostUnreadSink?.call(threadKey);
    notifyListeners();
  }

  /// A visible, focused view of [threadKey] drew its newest finished turn:
  /// tells the host, with the run id of the host's record. Nothing without a
  /// record (an old host has no read state to move), and nothing twice for
  /// one run. A manual unread mark stays.
  void autoRead(String threadKey) {
    final AgentsRelayThreadRead? record = _host[threadKey];
    final String? runId = record?.latestRunId;
    if (record == null || runId == null) return;
    if (_autoSent[threadKey] == runId) return;
    if (record.readRunId == runId && !record.unread) return;
    _autoSent[threadKey] = runId;
    hostReadSink?.call(threadKey, runId: runId, source: sourceAuto);
    if (!isManualUnread(threadKey) && record.unread) {
      _host[threadKey] = record.copyWith(readRunId: runId, unread: false);
      notifyListeners();
    }
  }

  /// The user opened [threadKey]: the host moves the read position to its
  /// newest run and clears a manual mark. Applied here at once.
  void _openOnHost(String threadKey) {
    final bool hadManual = _manualUnread.remove(threadKey);
    final AgentsRelayThreadRead? record = _host[threadKey];
    if (record != null) {
      _host[threadKey] = record.copyWith(
        readRunId: record.latestRunId,
        manualUnread: false,
        unread: false,
      );
    }
    hostReadSink?.call(
      threadKey,
      runId: record?.latestRunId,
      source: sourceOpen,
    );
    if (hadManual || record != null) notifyListeners();
  }

  /// True when something happened in one of [agent]'s threads after the user
  /// last had it open. An agent that never did anything is not unread.
  bool isUnread(AgentsAgent agent) {
    for (final AgentsThreadInfo thread in agent.threads) {
      if (isThreadUnread(agent, thread)) return true;
    }
    return false;
  }

  /// True when something happened in [thread] of [agent] after the user last
  /// had it open — the per-thread half of [isUnread]. The host's record
  /// decides when there is one; a manual mark always shows.
  bool isThreadUnread(AgentsAgent agent, AgentsThreadInfo thread) {
    if (_manualUnread.contains(thread.key)) return true;
    final AgentsRelayThreadRead? record = _host[thread.key];
    if (record != null) return record.unread;
    final DateTime? activity = thread.lastActivity ?? agent.lastActivity;
    if (activity == null) return false;
    final DateTime? read = _marks[thread.key];
    return read == null || activity.isAfter(read);
  }

  /// How many of [agents] are unread.
  int unreadCount(Iterable<AgentsAgent> agents) =>
      agents.where(isUnread).length;

  /// How many of one agent's threads have something new in them. This is
  /// what the number on a roster badge counts today; the count of new messages
  /// needs the preview store that does not exist yet.
  int unreadThreads(AgentsAgent agent) {
    int count = 0;
    for (final AgentsThreadInfo thread in agent.threads) {
      if (isThreadUnread(agent, thread)) count++;
    }
    return count;
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final dynamic decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final MapEntry<dynamic, dynamic> entry in decoded.entries) {
            final DateTime? when = DateTime.tryParse('${entry.value}');
            if (when != null) _marks['${entry.key}'] = when;
          }
        }
      }
    } catch (error) {
      debugPrint('⚠️ [AgentReadMarks] load failed: $error');
    }
    _loaded = true;
    notifyListeners();
  }

  /// The mark each thread had when the reader last opened it, kept for that
  /// visit (bead chuk_chat-f5wd): rows written after it are what was new.
  /// Memory only; the next open replaces it.
  final Map<String, DateTime> _unreadSince = <String, DateTime>{};

  /// When the reader had [threadKey] open before the current visit, if the
  /// thread had something unread when it was opened. Null otherwise.
  DateTime? unreadSince(String threadKey) => _unreadSince[threadKey];

  /// The new rows of this visit were seen; the pill is done.
  void clearUnreadSince(String threadKey) => _unreadSince.remove(threadKey);

  /// The reader opens [threadKey]: remember the old mark for this visit,
  /// then mark the thread read. A thread never read before has no "since":
  /// all of it would be new, and a pill for the whole history says nothing.
  Future<void> markOpened(String threadKey, {DateTime? when}) {
    final DateTime? previous = _marks[threadKey];
    if (previous == null) {
      _unreadSince.remove(threadKey);
    } else {
      _unreadSince[threadKey] = previous;
    }
    return markRead(threadKey, when: when, byUser: true);
  }

  /// Marks [threadKey] read as of [when] (now by default). A mark never moves
  /// backwards.
  ///
  /// [byUser] is the user's own act (opening the thread, "Mark as read"): it
  /// also clears a manual unread mark and sends `thread_read` with source
  /// `open` to the host. Without it the mark is local only (history seeding,
  /// a frame on the open thread; the shell sends that one as [autoRead]).
  Future<void> markRead(
    String threadKey, {
    DateTime? when,
    bool byUser = false,
  }) async {
    if (byUser) _openOnHost(threadKey);
    final DateTime at = when ?? DateTime.now();
    final DateTime? previous = _marks[threadKey];
    if (previous != null && !at.isAfter(previous)) return;
    _marks[threadKey] = at;
    notifyListeners();
    await _schedulePersist();
  }

  /// Drops the mark of a thread whose agent is gone.
  Future<void> forget(String threadKey) async {
    _manualUnread.remove(threadKey);
    _autoSent.remove(threadKey);
    if (_host.remove(threadKey) != null) _hostOf.remove(threadKey);
    if (_marks.remove(threadKey) == null) return;
    notifyListeners();
    await _schedulePersist();
  }

  /// Writes a pending mark now instead of after [persistDelay].
  Future<void> flush() async {
    final Timer? timer = _persistTimer;
    if (timer == null) return;
    timer.cancel();
    await _runPersist();
  }

  /// One write per burst: the future completes when the write that covers
  /// this change has landed.
  Future<void> _schedulePersist() {
    if (persistDelay == Duration.zero) return _persist();
    _persistTimer?.cancel();
    final Completer<void> done = _persistDone ??= Completer<void>();
    _persistTimer = Timer(persistDelay, () => unawaited(_runPersist()));
    return done.future;
  }

  Future<void> _runPersist() async {
    _persistTimer = null;
    final Completer<void>? done = _persistDone;
    _persistDone = null;
    await _persist();
    done?.complete();
  }

  Future<void> _persist() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (_marks.isEmpty) {
        await prefs.remove(_prefsKey);
        return;
      }
      await prefs.setString(
        _prefsKey,
        jsonEncode(<String, String>{
          for (final MapEntry<String, DateTime> e in _marks.entries)
            e.key: e.value.toIso8601String(),
        }),
      );
    } catch (error) {
      debugPrint('⚠️ [AgentReadMarks] persist failed: $error');
    }
  }
}

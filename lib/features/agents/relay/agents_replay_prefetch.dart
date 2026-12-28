/// Fetches what happened in the OTHER threads while the app was away
/// (CHAT-444).
///
/// The thread view replays the thread it shows. Every other Sidekick used to
/// stay as the cache left it until the reader opened it, and only then went to
/// the host. This asks for them in the background as soon as the link is up:
/// after a cold start, a reconnect and a resume, in whichever half of the app
/// the user is. The rows land in the same cache the thread paints from, so the
/// thread is current on its first frame.
///
/// It stays small on purpose:
///
///  * only threads with a replay cursor: a delta, almost always a few rows. A
///    thread this device never held is still loaded when it is opened;
///  * one at a time, after the thread on screen has its own answer;
///  * at most [maxThreads] per round, the most recent first, and at most one
///    round per [minGap] on the same link;
///  * no thread with a run in flight here: its live stream owns the rows.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/relay/agents_resume_trace.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';

class AgentsReplayPrefetch {
  AgentsReplayPrefetch({
    AgentsReplayLoader? loader,
    DateTime Function()? now,
    this._minGap = minGap,
  }) : _loader = loader ?? AgentsReplayLoader.instance,
       _now = now ?? DateTime.now;

  static const int maxThreads = 8;
  static const Duration minGap = Duration(seconds: 10);

  /// How long one answer may take before the next thread is asked for.
  static const Duration answerLimit = Duration(seconds: 10);

  final AgentsReplayLoader _loader;
  final DateTime Function() _now;
  final Duration _minGap;

  AgentsRelayController? _controller;
  DateTime? _lastRound;
  final List<String> _waiting = <String>[];
  String _onScreen = '';
  String? _asked;
  Timer? _limit;
  bool _listening = false;

  /// Starts a round on [controller] for [threads], the most recent first.
  /// [onScreen] is the thread the view replays itself; it goes first and is
  /// never asked for here.
  void run(
    AgentsRelayController controller, {
    required Iterable<String> threads,
    required String onScreen,
  }) {
    if (!controller.state.value.isPaired) return;
    final DateTime? last = _lastRound;
    final bool sameLink = identical(controller, _controller);
    if (sameLink && last != null && _now().difference(last) < _minGap) return;
    _stop();
    _controller = controller;
    _lastRound = _now();
    _onScreen = onScreen;
    final Set<String> seen = <String>{onScreen, ''};
    for (final String key in threads) {
      if (_waiting.length >= maxThreads) break;
      if (!seen.add(key) || _loader.cursorFor(key) <= 0) continue;
      if (AgentsRunLedger.instance.isRunning(key)) continue;
      _waiting.add(key);
    }
    if (_waiting.isEmpty) return;
    if (!_listening) {
      _listening = true;
      _loader.answered.addListener(_onAnswered);
    }
    // The view asks for its own thread in the same turn of the event loop.
    _limit = Timer(Duration.zero, _next);
  }

  void _onAnswered() {
    final String? asked = _asked;
    if (asked != null && _loader.isExpecting(asked)) return;
    _next();
  }

  void _next() {
    _limit?.cancel();
    _limit = null;
    final String? late = _asked;
    if (late != null) _loader.abandon(late);
    _asked = null;
    final AgentsRelayController? controller = _controller;
    if (_waiting.isEmpty || controller == null || !_isUp(controller)) {
      _stop();
      return;
    }
    if (_onScreen.isNotEmpty && _loader.isExpecting(_onScreen)) {
      // The thread in front of the reader comes first.
      _limit = Timer(answerLimit, _next);
      _onScreen = '';
      return;
    }
    final String key = _waiting.removeAt(0);
    final int afterId = _loader.cursorFor(key);
    if (afterId <= 0 || _loader.isExpecting(key)) {
      _next();
      return;
    }
    _asked = key;
    _loader.expect(key, afterId: afterId);
    AgentsResumeTrace.mark('background replay requested');
    unawaited(
      controller
          .requestReplay(sessionKey: key, afterId: afterId)
          .catchError((Object _) {}),
    );
    _limit = Timer(answerLimit, _next);
  }

  /// A controller that was replaced has disposed its state.
  bool _isUp(AgentsRelayController controller) {
    try {
      return controller.state.value.isPaired;
    } catch (_) {
      return false;
    }
  }

  void _stop() {
    _limit?.cancel();
    _limit = null;
    final String? asked = _asked;
    if (asked != null) _loader.abandon(asked);
    _asked = null;
    _waiting.clear();
    if (_listening) {
      _listening = false;
      _loader.answered.removeListener(_onAnswered);
    }
  }

  void dispose() {
    _stop();
    _controller = null;
  }

  /// The threads still to ask for. Test-visible.
  @visibleForTesting
  List<String> get waiting => List<String>.unmodifiable(_waiting);
}

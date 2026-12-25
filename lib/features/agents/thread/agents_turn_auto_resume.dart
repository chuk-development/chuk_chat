// lib/features/agents/thread/agents_turn_auto_resume.dart
//
// A failed Agents turn goes on by itself. Owner, 2026-12-25: "No Retry. The
// Continue button must go. It should just continue automatically, as soon as
// it is online again. The user must not have to do anything."
//
// Who does what:
//
// * The transport (`AgentsChatTransport`) reports how a turn ended: failed
//   for a reason that can pass ([noteFailure]), answered ([noteAnswered]), or
//   handed to something else that owns it now ([noteHandedOff]: the outbox,
//   the host's own run, the user's stop). A send of the user's own cancels
//   what waits ([takeSend] returns null).
// * The transcript of the open thread offers the failed row ([offer]): how
//   to ask again (its continuation path, which streams into the same row) and
//   whether the row still waits for it.
// * This service waits: 15 s, 30 s, 1 min, 2 min, then every 5 min
//   ([ladder]), and at once (after [reconnectSettle]) when the link to the
//   computer comes back. It never sends while the host still works on the
//   thread, while the link is down, while the thread is not on screen, or
//   while an attempt is in flight. One attempt per turn at a time.
//
// The host can keep a failed task and run it again itself. Then it says so:
// `heartbeat.phase: "retrying"` keeps the run alive (the ledger shows it as
// running, so nothing is sent), and an `error` or `done` terminal that
// carries a `retry` object says "I keep it" ([AgentsTurnFailure.hostRetries]):
// the row shows the paused line and the app sends nothing. A resend that
// meets the host's own run in flight is answered `duplicate` by the host
// (same prompt, same thread), and the app adopts that run.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/activity/agents_live_status.dart'
    show agentsHostOffline;
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';

/// How a failed turn is asked again.
enum AgentsResumeMode {
  /// The run did no work the host keeps (no tool ran): the same question
  /// goes again, and replaces the failed turn on the host when the host
  /// stored it. The row starts empty: the failed note is not part of the
  /// answer.
  askAgain,

  /// Tools already ran: asking again would run them twice (a mail sent
  /// twice). The thread's written continue request goes instead, and the
  /// answer follows what the row kept, as its own paragraph.
  continueWork,
}

/// How one send of a turn ended without an answer, as the transport saw it.
@immutable
class AgentsTurnFailure {
  const AgentsTurnFailure({
    required this.prompt,
    this.images = const <String>[],
    this.note = '',
    this.promptStored = false,
    this.didWork = false,
    this.wasResume = false,
    this.hostRetries = false,
  });

  /// The text that went on the wire.
  final String prompt;

  /// The local files the send carried.
  final List<String> images;

  /// The line the row shows for the failure. It is removed from the row
  /// before the answer is written into it.
  final String note;

  /// The host stored the prompt of this send (`user_saved`, or
  /// `done.input_returned`). Only then may a resend replace the last turn
  /// (`regenerate`): replacing a turn the host never stored drops the one
  /// before it.
  final bool promptStored;

  /// A tool ran during the send.
  final bool didWork;

  /// The send was an auto-resume.
  final bool wasResume;

  /// The host keeps the task and runs it again itself (a `retry` object on
  /// the terminal). The app sends nothing.
  final bool hostRetries;
}

/// What the transport sends for an auto-resume instead of the screen's text.
@immutable
class AgentsResumeSend {
  const AgentsResumeSend({this.prompt, this.images, this.regenerate = false});

  /// The text to send, or null for the screen's own (the continue request).
  final String? prompt;

  /// The files to send with [prompt], or null for the screen's own.
  final List<String>? images;

  /// Whether the host replaces the last turn with this one.
  final bool regenerate;
}

/// What the failed row keeps when the turn is asked again.
@immutable
class AgentsResumePrior {
  const AgentsResumePrior({required this.keepText, required this.note});

  /// Keep the row's text (minus [note]); false starts the row empty.
  final bool keepText;

  /// The failure line to remove.
  final String note;
}

/// Whether the screen can ask again right now.
enum AgentsResumeReadiness {
  /// The failed row is the last row and nothing else runs.
  ready,

  /// A turn or a send runs: ask a little later.
  busy,

  /// The thread is not on screen: nothing is sent until it is again.
  away,

  /// The row was answered, or the user wrote something new.
  gone,
}

/// The open thread's hold on its failed row ([AgentsTurnAutoResume.offer]).
class AgentsResumeBinding {
  AgentsResumeBinding({
    required this.rowKey,
    required this.readiness,
    required this.resume,
  });

  /// The row's ui key: the paused line is drawn on this row only.
  final String rowKey;
  final AgentsResumeReadiness Function() readiness;

  /// Asks again through the screen's continuation path.
  final Future<void> Function() resume;
}

class _Watch {
  _Watch(this.chatId, {required this.prompt, required this.images})
    : failedAt = DateTime.now();

  final String chatId;

  /// The user's question and its files, from the first failure.
  final String prompt;
  final List<String> images;
  final DateTime failedAt;

  AgentsResumeMode mode = AgentsResumeMode.askAgain;
  String note = '';
  bool hostRetries = false;

  /// A send of this turn was stored by the host.
  bool storedOnce = false;

  /// The next continue request replaces the last one (it was stored and did
  /// nothing).
  bool replaceContinue = false;

  int attempts = 0;
  Timer? timer;
  DateTime? dueAt;
  bool inFlight = false;
  bool sendStarted = false;
  DateTime? firedAt;
  AgentsResumeBinding? binding;
}

/// Waits for a failed Agents turn to be askable again, and asks once.
class AgentsTurnAutoResume {
  AgentsTurnAutoResume._();

  static final AgentsTurnAutoResume instance = AgentsTurnAutoResume._();

  /// The waits between attempts; the last one repeats.
  static List<Duration> ladder = const <Duration>[
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  /// After the link comes back: time for the host's `run_state` and the
  /// replay to land first, so a run that finished meanwhile is not asked
  /// again.
  static Duration reconnectSettle = const Duration(seconds: 8);

  /// How soon a busy screen or a working host is looked at again.
  static Duration busyRecheck = const Duration(seconds: 5);

  /// An attempt that never reached the transport counts as not made after
  /// this long.
  static Duration handOffGrace = const Duration(seconds: 30);

  /// A turn is asked again for this long after it first failed, no longer.
  static Duration giveUpAfter = const Duration(hours: 24);

  /// Whether the computer can be reached: paired, and not reported offline
  /// by the relay. A link that is still connecting is not enough: a send on
  /// it would only land in the outbox. Test seam.
  @visibleForTesting
  static bool Function() linkUp = _linkReady;

  static bool _linkReady() =>
      AgentsRelayLink.instance.isUp && !agentsHostOffline();

  /// Whether the host or this app still has a run of [chatId] in flight:
  /// the host may be retrying it itself. Test seam.
  @visibleForTesting
  static bool Function(String chatId) hostBusy = _hostBusy;

  static bool _hostBusy(String chatId) =>
      AgentsRunLedger.instance.isRunning(chatId) ||
      AgentsReplayLoader.instance.hostRunning(chatId);

  final Map<String, _Watch> _watches = <String, _Watch>{};

  final ValueNotifier<Map<String, String>> _waiting =
      ValueNotifier<Map<String, String>>(const <String, String>{});

  /// Thread id to the ui key of the row that waits to go on. The row draws
  /// one quiet "paused" line instead of the error.
  ValueListenable<Map<String, String>> get waitingRows => _waiting;

  bool _listening = false;
  bool _wasUp = false;
  AgentsRelayController? _stateOf;

  /// Whether a failed turn of [chatId] goes on by itself: the screen shows
  /// no error toast for it.
  bool owns(String? chatId) => chatId != null && _watches.containsKey(chatId);

  /// Whether an attempt of [chatId] is out right now.
  @visibleForTesting
  bool inFlight(String chatId) => _watches[chatId]?.inFlight ?? false;

  /// How many attempts went out for [chatId]'s turn.
  @visibleForTesting
  int attemptsFor(String chatId) => _watches[chatId]?.attempts ?? 0;

  /// How the row of [chatId]'s failed turn is seeded when it goes on. Null
  /// when nothing waits.
  AgentsResumePrior? priorFor(String? chatId) {
    final _Watch? w = chatId == null ? null : _watches[chatId];
    if (w == null) return null;
    return AgentsResumePrior(
      keepText: w.mode == AgentsResumeMode.continueWork,
      note: w.note,
    );
  }

  /// A send of [chatId] ended without an answer, for a reason that can pass.
  void noteFailure(String chatId, AgentsTurnFailure failure) {
    if (chatId.isEmpty) return;
    _Watch? w = _watches[chatId];
    if (w == null) {
      // A resume whose watch is gone (the user wrote meanwhile) starts
      // nothing new.
      if (failure.wasResume) return;
      w = _Watch(chatId, prompt: failure.prompt, images: failure.images);
      _watches[chatId] = w;
      _listen();
    }
    w
      ..note = failure.note.trim()
      ..hostRetries = failure.hostRetries
      ..storedOnce = w.storedOnce || failure.promptStored;
    if (failure.didWork) w.mode = AgentsResumeMode.continueWork;
    // A continue request that was stored and did nothing is replaced by
    // the next one; one that did work stays, and the next one follows it.
    w.replaceContinue =
        w.mode == AgentsResumeMode.continueWork &&
        failure.wasResume &&
        failure.promptStored &&
        !failure.didWork;
    w.inFlight = false;
    w.sendStarted = false;
    if (w.hostRetries) {
      w.timer?.cancel();
      w.timer = null;
      w.dueAt = null;
    } else if (w.timer == null) {
      _schedule(w);
    }
    _publish();
  }

  /// [chatId]'s turn was answered.
  void noteAnswered(String chatId) => _drop(chatId);

  /// [chatId]'s turn is owned by something else now: the outbox sends it,
  /// the host already runs it, or the user stopped it.
  void noteHandedOff(String chatId) => _drop(chatId);

  /// Drops what waits for [chatId] (the thread was deleted).
  void cancel(String chatId) => _drop(chatId);

  /// The user wrote to [chatId] next to a running turn (a side send): their
  /// message wins, also over an attempt in flight, which goes on alone.
  void noteUserWrote(String chatId) => _drop(chatId);

  /// The transport asks this for every send of [chatId]. An auto-resume
  /// gets what to send; a send of the user's own gets null and cancels
  /// what waits: their own message wins.
  AgentsResumeSend? takeSend(String chatId) {
    final _Watch? w = _watches[chatId];
    if (w == null) return null;
    if (!w.inFlight) {
      _drop(chatId);
      return null;
    }
    w.sendStarted = true;
    return switch (w.mode) {
      AgentsResumeMode.askAgain => AgentsResumeSend(
        prompt: w.prompt,
        images: w.images,
        regenerate: w.storedOnce,
      ),
      AgentsResumeMode.continueWork => AgentsResumeSend(
        regenerate: w.replaceContinue,
      ),
    };
  }

  /// The open thread shows [chatId]'s failed row as its last row.
  void offer(String chatId, AgentsResumeBinding binding) {
    final _Watch? w = _watches[chatId];
    if (w == null) return;
    w.binding = binding;
    if (w.inFlight) {
      final DateTime? fired = w.firedAt;
      final bool stale =
          !w.sendStarted &&
          fired != null &&
          DateTime.now().difference(fired) >= handOffGrace;
      if (!stale) return;
      w.inFlight = false;
    }
    if (w.timer == null && !w.hostRetries) _schedule(w);
    _publish();
  }

  void _schedule(_Watch w, {Duration? delay}) {
    w.timer?.cancel();
    final Duration wait =
        delay ??
        ladder[w.attempts < ladder.length ? w.attempts : ladder.length - 1];
    w.dueAt = DateTime.now().add(wait);
    w.timer = Timer(wait, () => unawaited(_fire(w)));
  }

  Future<void> _fire(_Watch w) async {
    w.timer = null;
    w.dueAt = null;
    if (!identical(_watches[w.chatId], w) || w.inFlight || w.hostRetries) {
      return;
    }
    if (DateTime.now().difference(w.failedAt) > giveUpAfter) {
      _drop(w.chatId);
      return;
    }
    final AgentsResumeBinding? binding = w.binding;
    // Nobody looks at the thread: nothing goes out until it is open again.
    if (binding == null) {
      _publish();
      return;
    }
    // Offline: the link listener asks as soon as it is back.
    if (!linkUp()) {
      _schedule(w);
      return;
    }
    // The host (or this app) still works on the thread, maybe on this very
    // question: look again later, and ask only once it is idle.
    if (hostBusy(w.chatId)) {
      _schedule(w, delay: busyRecheck * 3);
      return;
    }
    switch (binding.readiness()) {
      case AgentsResumeReadiness.gone:
        _drop(w.chatId);
        return;
      case AgentsResumeReadiness.away:
        w.binding = null;
        _publish();
        return;
      case AgentsResumeReadiness.busy:
        _schedule(w, delay: busyRecheck);
        return;
      case AgentsResumeReadiness.ready:
        break;
    }
    w
      ..inFlight = true
      ..sendStarted = false
      ..firedAt = DateTime.now()
      ..attempts += 1;
    _publish();
    try {
      await binding.resume();
    } catch (error) {
      if (kDebugMode) debugPrint('[agents-resume] resume failed: $error');
    }
    if (!identical(_watches[w.chatId], w) || !w.inFlight || w.sendStarted) {
      return;
    }
    // The screen did not get as far as the transport (it was busy, or
    // went away). Not an attempt: look again after the grace.
    Timer(handOffGrace, () {
      if (!identical(_watches[w.chatId], w) || !w.inFlight || w.sendStarted) {
        return;
      }
      w.inFlight = false;
      w.attempts = w.attempts > 0 ? w.attempts - 1 : 0;
      _schedule(w);
      _publish();
    });
  }

  void _drop(String chatId) {
    final _Watch? w = _watches.remove(chatId);
    if (w == null) return;
    w.timer?.cancel();
    w.timer = null;
    _publish();
    if (_watches.isEmpty) _unlisten();
  }

  void _publish() {
    final Map<String, String> next = <String, String>{
      for (final _Watch w in _watches.values)
        if (w.binding case final AgentsResumeBinding b when !w.inFlight)
          w.chatId: b.rowKey,
    };
    if (mapEquals(next, _waiting.value)) return;
    _waiting.value = Map<String, String>.unmodifiable(next);
  }

  // ── link and ledger ───────────────────────────────────────────────────

  void _listen() {
    if (_listening) return;
    _listening = true;
    _wasUp = linkUp();
    AgentsRelayLink.instance.controller.addListener(_onLink);
    AgentsCloudRelaySocket.offlineHosts.addListener(_onLink);
    AgentsRunLedger.instance.addListener(_onLedger);
    _bindState(AgentsRelayLink.instance.controller.value);
  }

  void _unlisten() {
    if (!_listening) return;
    _listening = false;
    AgentsRelayLink.instance.controller.removeListener(_onLink);
    AgentsCloudRelaySocket.offlineHosts.removeListener(_onLink);
    AgentsRunLedger.instance.removeListener(_onLedger);
    _bindState(null);
  }

  void _bindState(AgentsRelayController? controller) {
    if (identical(controller, _stateOf)) return;
    _stateOf?.state.removeListener(_onLink);
    _stateOf = controller;
    controller?.state.addListener(_onLink);
  }

  void _onLink() {
    _bindState(AgentsRelayLink.instance.controller.value);
    final bool up = linkUp();
    final bool cameBack = up && !_wasUp;
    _wasUp = up;
    if (!cameBack) return;
    final DateTime soon = DateTime.now().add(reconnectSettle);
    for (final _Watch w in _watches.values.toList()) {
      if (w.inFlight || w.hostRetries || w.binding == null) continue;
      final DateTime? due = w.dueAt;
      if (due != null && !due.isAfter(soon)) continue;
      _schedule(w, delay: reconnectSettle);
    }
  }

  void _onLedger() {
    final AgentsRunLedger ledger = AgentsRunLedger.instance;
    for (final _Watch w in _watches.values.toList()) {
      final AgentsRun? run = ledger.runFor(w.chatId);
      if (run == null || run.running) continue;
      if (run.startedAt.isBefore(w.failedAt)) continue;
      // A run of this thread that began after the failure answered: the
      // host's own retry, or this app's attempt. Nothing is left to do.
      if (run.outcome == AgentsRunOutcome.answered) {
        _drop(w.chatId);
        continue;
      }
      // This app's attempt ended without an answer and no stream told the
      // transport (the page went away under it): the next step waits.
      final DateTime? fired = w.firedAt;
      if (w.inFlight &&
          w.sendStarted &&
          fired != null &&
          !run.startedAt.isBefore(fired)) {
        w
          ..inFlight = false
          ..sendStarted = false;
        if (!w.hostRetries) _schedule(w);
        _publish();
      }
    }
  }

  /// Test seam: forget everything.
  @visibleForTesting
  void reset() {
    for (final _Watch w in _watches.values) {
      w.timer?.cancel();
    }
    _watches.clear();
    _unlisten();
    _wasUp = false;
    _waiting.value = const <String, String>{};
  }
}

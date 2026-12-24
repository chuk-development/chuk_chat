import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/errors/user_error.dart';

import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';

/// The app's copy of the host's automations, kept current from the relay.
///
/// One instance for the app (like the replay loader): it listens to
/// [AgentsRelayLink.inbound], folds every `automation` event (live or
/// replayed) and every `automation_list` reply into one map by id, and
/// notifies. The thread view reads [forSession] for its strip; the
/// Automations page reads [all]. Both send through [control] and [refresh],
/// which need the bound controller to be a [AgentsAutomationControl] (the
/// real relay client is; a test double may not be).
class AutomationsSource extends ChangeNotifier {
  AutomationsSource._();

  static final AutomationsSource instance = AutomationsSource._();

  final Map<String, AgentsAutomation> _byId = <String, AgentsAutomation>{};

  /// The host's agent names, by session key (`agent_list`).
  final Map<String, String> _names = <String, String>{};
  StreamSubscription<AgentsRelayInbound>? _sub;

  /// Sessions whose list the host has answered at least once.
  final Set<String> _listed = <String>{};
  bool _listedAll = false;

  /// Starts listening. Idempotent.
  void attach() {
    _sub ??= AgentsRelayLink.instance.inbound.listen(_onInbound);
    AgentsRelayClient.automationSavedSink = _onSaved;
    AgentsRelayClient.automationDoneSink = _onDone;
  }

  /// Every automation known to this app, newest first.
  List<AgentsAutomation> get all {
    final list = _byId.values.toList();
    list.sort(_newestFirst);
    return list;
  }

  /// Every automation, one row per automation, newest first.
  ///
  /// The host never deletes a row, so restarting a watcher leaves the old row
  /// behind: the same name, the same script, one `done` and one `active`. Two
  /// rows for one thing is not two automations — it is one automation and its
  /// history. The live row wins; among rows of one state the newest wins.
  List<AgentsAutomation> get distinct {
    final best = <String, AgentsAutomation>{};
    for (final a in all) {
      final key = identityOf(a);
      final held = best[key];
      if (held == null || _better(a, held)) best[key] = a;
    }
    final list = best.values.toList();
    list.sort(_newestFirst);
    return list;
  }

  /// What makes two rows the same automation: the same thread, the same kind,
  /// the same name and the same spec. The host's id is NOT part of it — a new
  /// id is exactly what a restart produces.
  static String identityOf(AgentsAutomation a) =>
      '${a.sessionKey}|${a.kind}|${a.name}|${a.specLabel}';

  static bool _better(AgentsAutomation a, AgentsAutomation b) {
    if (a.isOver != b.isOver) return b.isOver;
    return _newestFirst(a, b) < 0;
  }

  /// The automations of one conversation, newest first.
  List<AgentsAutomation> forSession(String sessionKey) =>
      all.where((a) => a.sessionKey == sessionKey).toList();

  /// The name to put over a group of rows: what the rest of the app calls that
  /// agent, never the raw session key.
  ///
  /// The host sends its roster as `agent_list`; a key it has not named is read
  /// the way the app itself built it (`local:<name>:<n>:<random>`,
  /// `host:<device>`), and only a key that is neither shows as it is.
  String agentName(String sessionKey) {
    final named = _names[sessionKey];
    if (named != null && named.isNotEmpty) return named;
    if (sessionKey == 'default') return 'Default agent';
    if (sessionKey.startsWith('local:')) {
      final parts = sessionKey.split(':');
      if (parts.length >= 2 && parts[1].trim().isNotEmpty) {
        return parts[1].trim();
      }
    }
    if (sessionKey.startsWith('host:')) {
      final device = sessionKey.substring('host:'.length).trim();
      if (device.isNotEmpty) return device;
    }
    return sessionKey;
  }

  /// The active and paused ones of one conversation: what a thread's strip
  /// shows. A done or failed automation is history (its card is in the
  /// transcript).
  List<AgentsAutomation> liveForSession(String sessionKey) =>
      forSession(sessionKey).where((a) => !a.isOver).toList();

  AgentsAutomation? byId(String id) => _byId[id];

  /// True once the host answered a list request for [sessionKey] (or for the
  /// whole host). Before that an empty list means "not asked yet".
  bool listed(String? sessionKey) =>
      _listedAll || (sessionKey != null && _listed.contains(sessionKey));

  /// Ask the host for the current list. Returns false when nothing is
  /// connected or the transport cannot send it.
  Future<bool> refresh({String? sessionKey}) async {
    final Object? controller = AgentsRelayLink.instance.controller.value;
    if (controller is! AgentsAutomationControl) return false;
    try {
      await controller.requestAutomationList(sessionKey: sessionKey);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Pause / resume / cancel one automation. The host answers with the
  /// `automation` event; nothing changes locally until it does.
  Future<bool> control(String id, String action) async {
    final Object? controller = AgentsRelayLink.instance.controller.value;
    if (controller is! AgentsAutomationControl) return false;
    try {
      await controller.sendAutomationControl(id: id, action: action);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _onInbound(AgentsRelayInbound event) {
    switch (event) {
      case AgentsRelayAutomation():
        // A finished row (done / failed) never comes back to life: a replayed
        // older event of the same automation must not overwrite it, or the
        // app shows a watcher as "active" that ended months ago (CHAT-147).
        final AgentsAutomation? known = _byId[event.automation.id];
        if (known != null && known.isOver && !event.automation.isOver) {
          _noteResult(event);
          return;
        }
        _byId[event.automation.id] = event.automation;
        _noteResult(event);
        notifyListeners();
      case AgentsRelayAgentList():
        // The same frame the roster reads. Held here so a group header can
        // name its agent without the page having to reach the roster.
        for (final agent in event.agents) {
          _names[agent.agentId] = agent.name;
        }
        notifyListeners();
      case AgentsRelayAutomationList():
        // The reply is the truth for its scope: a row the host no longer
        // lists (it never deletes rows, but a future host may) is dropped.
        final scope = event.sessionKey;
        if (scope == null) {
          _byId.clear();
          _listedAll = true;
        } else {
          _byId.removeWhere((_, a) => a.sessionKey == scope);
          _listed.add(scope);
        }
        for (final automation in event.automations) {
          _byId[automation.id] = automation;
        }
        notifyListeners();
      default:
        break;
    }
  }

  static int _newestFirst(AgentsAutomation a, AgentsAutomation b) {
    final at = a.createdAt, bt = b.createdAt;
    if (at == null && bt == null) return a.id.compareTo(b.id);
    if (at == null) return 1;
    if (bt == null) return -1;
    return bt.compareTo(at);
  }

  // ── F2: automations + cost totals ──

  /// How long a create or an update waits for the host's `automation_saved`.
  static Duration saveTimeout = const Duration(seconds: 20);

  /// Requests waiting for their `automation_saved`, oldest first. Each
  /// request carries a `request_id`; a host that echoes it is matched by it.
  /// An older host answers without one, in order, so there the first waiter
  /// takes the first answer — minus the answers owed to timed-out requests
  /// ([_orphanedSaves]).
  final List<_PendingSave> _pendingSaves = <_PendingSave>[];

  /// When each request that timed out gave up, oldest first. A late answer
  /// without a `request_id` belongs to the oldest of them: it is folded into
  /// the map and dropped, never handed to the next waiter. An entry older
  /// than [orphanLifetime] is forgotten, so an answer that never came cannot
  /// swallow the answers after it for good.
  final List<DateTime> _orphanedSaves = <DateTime>[];

  /// How long a timed-out request may still be answered late.
  static Duration orphanLifetime = const Duration(minutes: 2);

  int _saveSeq = 0;

  /// Runs of an `on_change` automation that found nothing new: run id →
  /// the summary it reported (empty when it gave none).
  final Map<String, String> _quietRuns = <String, String>{};

  /// The summary of a quiet run (an `on_change` run that reported no
  /// change), or null when [runId] was not one. The thread folds such a run
  /// to one "No change" line with this under it.
  String? quietRunSummary(String runId) => _quietRuns[runId];

  /// True when [runId] was an `on_change` run that found nothing new.
  bool isQuietRun(String runId) => _quietRuns.containsKey(runId);

  /// The agents the app knows by name (`agent_list`), session key → name.
  /// The global page offers them when it creates an automation.
  Map<String, String> get agentNames =>
      Map<String, String>.unmodifiable(_names);

  /// Sends `automation_create`. Completes with the host's answer, or a
  /// failure that says why it could not be asked.
  Future<AutomationSaveResult> create({
    required String sessionKey,
    required String kind,
    required Object spec,
    required String prompt,
    String? name,
    bool notifyOnChange = false,
    String target = kAutomationTargetThisSession,
    bool allowChaining = false,
    Object? catchUp,
  }) => _save(
    (control, requestId) => control.sendAutomationCreate(<String, dynamic>{
      ...automationCreateFrame(
        sessionKey: sessionKey,
        kind: kind,
        spec: spec,
        prompt: prompt,
        name: name,
        notifyOnChange: notifyOnChange,
        target: target,
        allowChaining: allowChaining,
        catchUp: catchUp,
      ),
      'request_id': requestId,
    }),
  );

  /// Sends `automation_update` with only the keys of [frame]
  /// (see [automationUpdateFrame]).
  Future<AutomationSaveResult> update(Map<String, dynamic> frame) => _save(
    (control, requestId) => control.sendAutomationUpdate(<String, dynamic>{
      ...frame,
      'request_id': requestId,
    }),
  );

  /// Sends one create or update tagged with a fresh `request_id` (echoed by
  /// the host in its `automation_saved`) and waits for its answer.
  Future<AutomationSaveResult> _save(
    Future<void> Function(AgentsAutomationEditControl control, String requestId)
    send,
  ) async {
    final Object? controller = AgentsRelayLink.instance.controller.value;
    if (controller is! AgentsAutomationEditControl) {
      return const AutomationSaveResult.failed('Not connected to the host.');
    }
    attach();
    final pending = _PendingSave(
      'as-${DateTime.now().microsecondsSinceEpoch}-${_saveSeq++}',
    );
    _pendingSaves.add(pending);
    try {
      await send(controller, pending.requestId);
    } catch (error, stack) {
      _pendingSaves.remove(pending);
      // The raw reason is for the debug log only (CHAT-434).
      logUserError(error, stack, 'AutomationsSource.save');
      return const AutomationSaveResult.failed(
        'Could not reach the host. Try again in a moment.',
      );
    }
    return pending.completer.future.timeout(
      saveTimeout,
      onTimeout: () {
        // Still waiting means the answer is still owed: count it, so a late
        // un-tagged answer is not taken for the next request's.
        if (_pendingSaves.remove(pending)) {
          _orphanedSaves.add(DateTime.now());
        }
        return const AutomationSaveResult.noAnswer(
          'The host did not answer. Check the connection and try again.',
        );
      },
    );
  }

  void _onSaved(Map<String, dynamic> payload) {
    final result = AutomationSaveResult.fromPayload(payload);
    final saved = result.automation;
    if (saved != null) {
      _byId[saved.id] = saved;
      notifyListeners();
    }
    final Object? requestId = payload['request_id'];
    if (requestId is String && requestId.isNotEmpty) {
      // A host that echoes the id: only that request may take the answer. A
      // late answer to a request that timed out matches nobody.
      final index = _pendingSaves.indexWhere((p) => p.requestId == requestId);
      if (index < 0) return;
      final pending = _pendingSaves.removeAt(index);
      if (!pending.completer.isCompleted) pending.completer.complete(result);
      return;
    }
    // An older host: answers come in request order.
    final cutoff = DateTime.now().subtract(orphanLifetime);
    _orphanedSaves.removeWhere((at) => at.isBefore(cutoff));
    if (_orphanedSaves.isNotEmpty) {
      _orphanedSaves.removeAt(0);
      return;
    }
    if (_pendingSaves.isNotEmpty) {
      final pending = _pendingSaves.removeAt(0);
      if (!pending.completer.isCompleted) pending.completer.complete(result);
    }
  }

  /// A live `done` of a fired `on_change` run says its verdict before the
  /// `result` event lands; both say the same, so either one folds the run.
  void _onDone(Map<String, dynamic> payload) {
    final runId = payload['run_id'];
    final verdict = payload['automation_result'];
    if (runId is! String || runId.isEmpty || verdict is! Map) return;
    if (verdict['changed'] != false) return;
    final summary = verdict['summary'];
    _quietRuns[runId] = summary is String ? summary : '';
    notifyListeners();
  }

  void _noteResult(AgentsRelayAutomation event) {
    final runId = event.runId;
    if (event.event != 'result' || runId == null) return;
    if (event.isQuietResult) {
      _quietRuns[runId] = event.summary ?? '';
    } else {
      _quietRuns.remove(runId);
    }
  }
  // ── end F2 ──

  /// Test seam: forget everything and stop listening.
  @visibleForTesting
  void reset() {
    _sub?.cancel();
    _sub = null;
    if (AgentsRelayClient.automationSavedSink == _onSaved) {
      AgentsRelayClient.automationSavedSink = null;
    }
    if (AgentsRelayClient.automationDoneSink == _onDone) {
      AgentsRelayClient.automationDoneSink = null;
    }
    for (final pending in _pendingSaves) {
      if (!pending.completer.isCompleted) {
        pending.completer.complete(const AutomationSaveResult.failed('reset'));
      }
    }
    _pendingSaves.clear();
    _orphanedSaves.clear();
    _quietRuns.clear();
    _byId.clear();
    _names.clear();
    _listed.clear();
    _listedAll = false;
  }
}

/// One create / update waiting for its `automation_saved`.
class _PendingSave {
  _PendingSave(this.requestId);

  final String requestId;
  final Completer<AutomationSaveResult> completer =
      Completer<AutomationSaveResult>();
}

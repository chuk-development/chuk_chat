/// The in-UI control surface (§16, §17: this GUI is the moat).
///
/// What an agent runs on, what it has spent, how long it has worked, which
/// box it works in and which skills it may load — all of it read from the host,
/// none of it invented here.
///
/// [ControlValue] is what keeps that honest: a block is either
/// [ControlAvailable] with a measured value, [ControlLoading], or
/// [ControlUnavailable] with a reason. The host sends a block only for a figure
/// it measured (docs/WIRE_CONTRACT.md, "Agent status"), so there is no "0
/// tokens" a reader could mistake for a measurement.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/errors/user_error.dart';

import 'package:chuk_chat/features/agents/roster/agent_model.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/tools/skills/skills_source.dart';

/// One block of the control surface: known, loading, or not connected.
@immutable
sealed class ControlValue<T> {
  const ControlValue();

  /// The value when it is really known, else null.
  T? get valueOrNull => switch (this) {
    ControlAvailable<T>(:final value) => value,
    _ => null,
  };
}

/// The host reported a real value.
@immutable
class ControlAvailable<T> extends ControlValue<T> {
  const ControlAvailable(this.value);
  final T value;
}

/// A request is in flight.
@immutable
class ControlLoading<T> extends ControlValue<T> {
  const ControlLoading();
}

/// Nothing on the other side reports this yet. [reason] is shown to the user.
@immutable
class ControlUnavailable<T> extends ControlValue<T> {
  const ControlUnavailable([this.reason = 'Not connected yet.']);
  final String reason;
}

/// One skill the agent can load on demand (§11).
@immutable
class AgentSkill {
  const AgentSkill({
    required this.name,
    required this.description,
    required this.enabled,
  });

  final String name;
  final String description;
  final bool enabled;

  AgentSkill copyWith({bool? enabled}) => AgentSkill(
    name: name,
    description: description,
    enabled: enabled ?? this.enabled,
  );
}

/// The model this agent's last run really used.
@immutable
class AgentModelChoice {
  const AgentModelChoice({
    required this.id,
    this.provider,
    this.reasoningEffort,
    this.source,
  });

  /// The model id, as the account's catalogue names it.
  final String id;

  /// Which provider served it, when the host says.
  final String? provider;

  /// How hard it thought — Fast mode is this turned down.
  final String? reasoningEffort;

  /// `agent` when this is the agent's own model as the host stores it,
  /// `run` when it is what the last run used.
  final String? source;

  /// The host stores this as the agent's own model (CHAT-36).
  bool get isStored => source == 'agent';

  /// `anthropic · low`, or null when the host named neither.
  String? get detail {
    final parts = <String>[
      if (provider != null && provider!.isNotEmpty) provider!,
      if (reasoningEffort != null && reasoningEffort!.isNotEmpty)
        reasoningEffort!,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static AgentModelChoice? fromPayload(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    final id = payload['id'];
    if (id is! String || id.isEmpty) return null;
    String? text(Object? value) =>
        (value is String && value.isNotEmpty) ? value : null;
    return AgentModelChoice(
      id: id,
      provider: text(payload['provider']),
      reasoningEffort: text(payload['reasoning_effort']),
      source: text(payload['source']),
    );
  }
}

/// What this agent has spent, summed over the runs it really made.
///
/// The host stores a run's total only, so there is no prompt/completion split
/// to show — and inventing one would be worse than leaving it out.
@immutable
class AgentTokenUsage {
  const AgentTokenUsage({
    required this.total,
    required this.runs,
    required this.lastRun,
  });

  final int total;
  final int runs;
  final int lastRun;

  static AgentTokenUsage? fromPayload(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    int number(Object? value) => value is num ? value.toInt() : 0;
    return AgentTokenUsage(
      total: number(payload['total']),
      runs: number(payload['runs']),
      lastRun: number(payload['last_run']),
    );
  }
}

/// The agent's clock: when it first ran, and how long it has been working.
@immutable
class AgentSessionRuntime {
  const AgentSessionRuntime({
    required this.active,
    required this.runs,
    required this.running,
    this.startedAt,
    this.current,
  });

  /// Time the agent was actually running, summed over its runs. Not wall clock
  /// since the thread was opened — that would measure the user, not the agent.
  final Duration active;

  /// How many runs that time is spread over.
  final int runs;

  /// True while a run is in flight right now.
  final bool running;

  /// When this agent first ran.
  final DateTime? startedAt;

  /// How long the run in flight has been going, when one is.
  final Duration? current;

  static Duration _seconds(Object? value) =>
      Duration(milliseconds: value is num ? (value * 1000).round() : 0);

  static AgentSessionRuntime? fromPayload(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    final startedAt = payload['started_at'];
    return AgentSessionRuntime(
      active: _seconds(payload['active_seconds']),
      runs: payload['runs'] is num ? (payload['runs'] as num).toInt() : 0,
      running: payload['running'] == true,
      startedAt: startedAt is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (startedAt * 1000).round(),
              isUtc: true,
            ).toLocal()
          : null,
      current: payload['current_seconds'] == null
          ? null
          : _seconds(payload['current_seconds']),
    );
  }
}

/// The box this agent works in (§6, bead cowork-jo2).
///
/// Every agent gets its own container; this is what makes that visible in
/// the app instead of merely claimed in a design document.
@immutable
class AgentSandbox {
  const AgentSandbox({
    required this.kind,
    this.container,
    this.containerId,
    this.workspace,
  });

  /// `docker` or `local`.
  final String kind;

  /// The container's name, with the docker backend.
  final String? container;

  /// Its short id, when the container is already up.
  final String? containerId;

  /// The host directory the agent works in.
  final String? workspace;

  bool get isContainer => kind == 'docker';

  static AgentSandbox? fromPayload(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    final kind = payload['kind'];
    if (kind is! String || kind.isEmpty) return null;
    String? text(Object? value) =>
        (value is String && value.isNotEmpty) ? value : null;
    return AgentSandbox(
      kind: kind,
      container: text(payload['container']),
      containerId: text(payload['container_id']),
      workspace: text(payload['workspace']),
    );
  }
}

// ── F2: automations + cost totals ──
/// What this agent has cost in euro, as the host priced it
/// (docs/WIRE_CONTRACT.md, "Cost per run and weekly budget").
///
/// [sessionTotal] and [lastRun] are this thread; [today] and [week] are the
/// whole agent. The host's figure is what leaves the balance.
@immutable
class AgentCostTotals {
  const AgentCostTotals({
    required this.sessionTotal,
    required this.today,
    required this.week,
    this.currency = 'EUR',
    this.lastRun,
    this.weekStartsAt,
    this.budgetWeekly,
    this.budgetState,
  });

  final String currency;
  final double sessionTotal;

  /// Absent when the last run had no complete price.
  final double? lastRun;
  final double today;
  final double week;

  /// Monday 00:00 on the host's clock.
  final DateTime? weekStartsAt;

  /// Euro per week; present only when a budget is set.
  final double? budgetWeekly;

  /// `ok`, `warning` (80 %) or `exceeded` (100 %); present only with a budget.
  final String? budgetState;

  bool get hasBudget => budgetWeekly != null && budgetWeekly! > 0;

  /// The share of the week's budget spent, 0..1 (capped), or null without a
  /// budget.
  double? get weekShare {
    final double? budget = budgetWeekly;
    if (budget == null || budget <= 0) return null;
    return (week / budget).clamp(0.0, 1.0);
  }

  static AgentCostTotals? fromPayload(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    double? number(Object? value) =>
        value is num && value.isFinite ? value.toDouble() : null;
    final currency = payload['currency'];
    final weekStart = number(payload['week_starts_at']);
    final state = payload['budget_state'];
    return AgentCostTotals(
      currency: currency is String && currency.isNotEmpty ? currency : 'EUR',
      sessionTotal: number(payload['session_total']) ?? 0,
      lastRun: number(payload['last_run']),
      today: number(payload['today']) ?? 0,
      week: number(payload['week']) ?? 0,
      weekStartsAt: weekStart == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (weekStart * 1000).round(),
              isUtc: true,
            ).toLocal(),
      budgetWeekly: number(payload['budget_weekly']),
      budgetState: state is String && state.isNotEmpty ? state : null,
    );
  }
}

/// `€0.41` for an amount of at least a cent, `< €0.01` below that, `€0.00`
/// for zero. Two decimals, the way the app shows the balance.
String formatEuro(double amount) {
  if (amount > 0 && amount < 0.005) return '< €0.01';
  return '€${amount.toStringAsFixed(2)}';
}
// ── end F2 ──

/// Everything the control surface shows, one [ControlValue] per block.
@immutable
class AgentControlSnapshot {
  const AgentControlSnapshot({
    this.model = const ControlUnavailable<AgentModelChoice>(),
    this.tokens = const ControlUnavailable<AgentTokenUsage>(),
    this.runtime = const ControlUnavailable<AgentSessionRuntime>(),
    this.sandbox = const ControlUnavailable<AgentSandbox>(),
    this.skills = const ControlUnavailable<List<AgentSkill>>(),
    this.cost = const ControlUnavailable<AgentCostTotals>(),
  });

  final ControlValue<AgentModelChoice> model;
  final ControlValue<AgentTokenUsage> tokens;
  final ControlValue<AgentSessionRuntime> runtime;
  final ControlValue<AgentSandbox> sandbox;
  final ControlValue<List<AgentSkill>> skills;

  /// Euro totals (F2). Unavailable when the host priced nothing: the panel
  /// then keeps the token figures only.
  final ControlValue<AgentCostTotals> cost;

  AgentControlSnapshot copyWith({
    ControlValue<AgentModelChoice>? model,
    ControlValue<AgentTokenUsage>? tokens,
    ControlValue<AgentSessionRuntime>? runtime,
    ControlValue<AgentSandbox>? sandbox,
    ControlValue<List<AgentSkill>>? skills,
    ControlValue<AgentCostTotals>? cost,
  }) => AgentControlSnapshot(
    model: model ?? this.model,
    tokens: tokens ?? this.tokens,
    runtime: runtime ?? this.runtime,
    sandbox: sandbox ?? this.sandbox,
    skills: skills ?? this.skills,
    cost: cost ?? this.cost,
  );
}

/// The control surface's data source. One instance for the app; every call
/// names the agent it is about, because one panel serves them all.
abstract interface class AgentControlSource {
  /// The live snapshot of one agent. Stable for the life of the source, so
  /// a widget may listen to it.
  ValueListenable<AgentControlSnapshot> snapshotFor(String sessionKey);

  /// Re-reads everything for one agent. Safe to call on every panel open.
  Future<void> refresh(String sessionKey);

  /// Switch one skill on or off on the host.
  Future<void> setSkillEnabled(String skillName, {required bool enabled});

  void dispose();
}

/// The production source: the host's own figures, over the relay.
///
/// Status comes back as [AgentsRelayAgentStatus] — as the answer to a request,
/// and again by itself whenever a run of that agent ends, so the panel moves
/// with the work. Skills come from [SkillsSource], which already owns the
/// host's skill list and its switches.
class RelayAgentControlSource implements AgentControlSource {
  RelayAgentControlSource({SkillsSource? skills})
    : _skills = skills ?? SkillsSource.instance {
    // The transport is rebuilt on every reconnect, so follow it rather than
    // hold one subscription that dies with the first socket.
    AgentsRelayLink.instance.controller.addListener(_onController);
    _onController();
    _skills.addListener(_onSkills);
  }

  final SkillsSource _skills;
  StreamSubscription<AgentsRelayAgentStatus>? _sub;
  final Map<String, ValueNotifier<AgentControlSnapshot>> _snapshots =
      <String, ValueNotifier<AgentControlSnapshot>>{};
  bool _disposed = false;

  @override
  ValueListenable<AgentControlSnapshot> snapshotFor(String sessionKey) =>
      _notifier(sessionKey);

  ValueNotifier<AgentControlSnapshot> _notifier(String sessionKey) =>
      _snapshots.putIfAbsent(
        sessionKey,
        () => ValueNotifier<AgentControlSnapshot>(const AgentControlSnapshot()),
      );

  @override
  Future<void> refresh(String sessionKey) async {
    if (_disposed) return;
    final notifier = _notifier(sessionKey);
    final Object? controller = AgentsRelayLink.instance.controller.value;
    if (controller is! AgentsAgentStatusControl) {
      notifier.value = _unavailable('Not paired with a host.');
      return;
    }
    notifier.value = notifier.value.copyWith(
      model: const ControlLoading<AgentModelChoice>(),
      tokens: const ControlLoading<AgentTokenUsage>(),
      runtime: const ControlLoading<AgentSessionRuntime>(),
      sandbox: const ControlLoading<AgentSandbox>(),
      skills: const ControlLoading<List<AgentSkill>>(),
    );
    _skills.attach();
    // Two independent requests; a failure of either leaves that block saying
    // why, never a plausible-looking zero.
    unawaited(_skills.refresh().then((_) => _onSkills()));
    try {
      await controller.requestAgentStatus(sessionKey);
    } catch (error, stack) {
      // The socket's own text is for the log; the blocks say it plainly.
      logUserError(error, stack, 'agent status');
      final String reason = switch (classifyError(error)) {
        UserError(kind: UserErrorKind.described, :final String detail) =>
          detail,
        _ => 'The request did not reach your computer.',
      };
      notifier.value = notifier.value.copyWith(
        model: ControlUnavailable<AgentModelChoice>(reason),
        tokens: ControlUnavailable<AgentTokenUsage>(reason),
        runtime: ControlUnavailable<AgentSessionRuntime>(reason),
        sandbox: ControlUnavailable<AgentSandbox>(reason),
      );
    }
  }

  @override
  Future<void> setSkillEnabled(
    String skillName, {
    required bool enabled,
  }) async {
    final ok = await _skills.setEnabled(skillName, enabled);
    if (!ok) throw StateError('The host did not take that skill switch.');
  }

  @override
  void dispose() {
    _disposed = true;
    AgentsRelayLink.instance.controller.removeListener(_onController);
    _sub?.cancel();
    _sub = null;
    _skills.removeListener(_onSkills);
    for (final notifier in _snapshots.values) {
      notifier.dispose();
    }
    _snapshots.clear();
  }

  AgentControlSnapshot _unavailable(String reason) => AgentControlSnapshot(
    model: ControlUnavailable<AgentModelChoice>(reason),
    tokens: ControlUnavailable<AgentTokenUsage>(reason),
    runtime: ControlUnavailable<AgentSessionRuntime>(reason),
    sandbox: ControlUnavailable<AgentSandbox>(reason),
    skills: ControlUnavailable<List<AgentSkill>>(reason),
  );

  void _onController() {
    if (_disposed) return;
    _sub?.cancel();
    _sub = null;
    final Object? controller = AgentsRelayLink.instance.controller.value;
    if (controller is AgentsAgentStatusControl) {
      _sub = controller.agentStatus.listen(_onStatus);
    }
  }

  void _onStatus(AgentsRelayAgentStatus event) {
    if (_disposed) return;
    final notifier = _notifier(event.sessionKey);
    const nothingYet = 'The host has nothing to report for this agent yet.';
    final model = AgentModelChoice.fromPayload(event.model);
    if (model != null && model.isStored) {
      // A reinstalled app has no record of the agent's own model; the
      // host has (CHAT-36).
      unawaited(
        AgentModel.adoptFromHost(
          event.sessionKey,
          modelId: model.id,
          providerSlug: model.provider,
          reasoningEffort: model.reasoningEffort,
        ),
      );
    }
    final tokens = AgentTokenUsage.fromPayload(event.tokens);
    final runtime = AgentSessionRuntime.fromPayload(event.runtime);
    final sandbox = AgentSandbox.fromPayload(event.sandbox);
    final cost = AgentCostTotals.fromPayload(event.cost); // F2: cost totals
    notifier.value = notifier.value.copyWith(
      // F2: cost totals. No block = nothing priced; never a made-up zero.
      cost: cost == null
          ? const ControlUnavailable<AgentCostTotals>(nothingYet)
          : ControlAvailable<AgentCostTotals>(cost),
      model: model == null
          ? const ControlUnavailable<AgentModelChoice>(nothingYet)
          : ControlAvailable<AgentModelChoice>(model),
      tokens: tokens == null
          ? const ControlUnavailable<AgentTokenUsage>(nothingYet)
          : ControlAvailable<AgentTokenUsage>(tokens),
      runtime: runtime == null
          ? const ControlUnavailable<AgentSessionRuntime>(nothingYet)
          : ControlAvailable<AgentSessionRuntime>(runtime),
      sandbox: sandbox == null
          ? const ControlUnavailable<AgentSandbox>(nothingYet)
          : ControlAvailable<AgentSandbox>(sandbox),
    );
  }

  void _onSkills() {
    if (_disposed || !_skills.listed) return;
    final skills = <AgentSkill>[
      for (final skill in _skills.all)
        AgentSkill(
          name: skill.name,
          description: skill.description,
          enabled: skill.enabled,
        ),
    ];
    // Skills are the host's, not one agent's: the same list belongs in
    // every open panel.
    for (final notifier in _snapshots.values) {
      notifier.value = notifier.value.copyWith(
        skills: ControlAvailable<List<AgentSkill>>(skills),
      );
    }
  }
}

/// The name the shell constructs. It **is** [RelayAgentControlSource].
///
/// The old class of this name reported every block as "not connected", which is
/// what the panel used to draw. Nothing is unavailable by default any more, but
/// the constructor call lives in `agents_shell_state.dart`, which another
/// session owns right now; the name goes when that file is next edited.
class HostUnavailableControlSource extends RelayAgentControlSource {
  HostUnavailableControlSource({super.skills});
}

/// A stand-in source with values in it.
///
/// **For tests and local UI work only.** Nothing here comes from a host, which
/// is exactly why it must never be wired into the app.
@visibleForTesting
class FakeAgentControlSource implements AgentControlSource {
  FakeAgentControlSource({AgentControlSnapshot? initial})
    : _initial = initial ?? const AgentControlSnapshot();

  final AgentControlSnapshot _initial;
  final Map<String, ValueNotifier<AgentControlSnapshot>> _snapshots =
      <String, ValueNotifier<AgentControlSnapshot>>{};

  final List<String> refreshed = <String>[];
  final List<String> skillSwitches = <String>[];

  @override
  ValueListenable<AgentControlSnapshot> snapshotFor(String sessionKey) =>
      _notifier(sessionKey);

  ValueNotifier<AgentControlSnapshot> _notifier(String sessionKey) =>
      _snapshots.putIfAbsent(
        sessionKey,
        () => ValueNotifier<AgentControlSnapshot>(_initial),
      );

  @override
  Future<void> refresh(String sessionKey) async => refreshed.add(sessionKey);

  @override
  Future<void> setSkillEnabled(
    String skillName, {
    required bool enabled,
  }) async {
    skillSwitches.add('$skillName=$enabled');
    for (final notifier in _snapshots.values) {
      final skills = notifier.value.skills.valueOrNull;
      if (skills == null) continue;
      notifier.value = notifier.value.copyWith(
        skills: ControlAvailable<List<AgentSkill>>(<AgentSkill>[
          for (final skill in skills)
            skill.name == skillName ? skill.copyWith(enabled: enabled) : skill,
        ]),
      );
    }
  }

  @override
  void dispose() {
    for (final notifier in _snapshots.values) {
      notifier.dispose();
    }
    _snapshots.clear();
  }
}

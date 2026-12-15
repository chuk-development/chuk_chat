part of '../relay_events.dart';

/// One thread's shared read record (`thread_read_state.threads[]`, #117).
@immutable
class AgentsRelayThreadRead {
  const AgentsRelayThreadRead({
    required this.sessionKey,
    this.latestRunId,
    this.latestFinishedAt,
    this.failed = false,
    this.readRunId,
    this.readAt,
    this.manualUnread = false,
    this.unread = false,
  });

  /// Null when the entry names no thread.
  static AgentsRelayThreadRead? fromPayload(Object? value) {
    if (value is! Map) return null;
    final Object? key = value['session_key'];
    if (key is! String || key.isEmpty) return null;
    final Object? latest = value['latest_run_id'];
    final Object? read = value['read_run_id'];
    return AgentsRelayThreadRead(
      sessionKey: key,
      latestRunId: _nonEmptyString(latest),
      latestFinishedAt: epochSecondsToDateTime(value['latest_finished_at']),
      failed: value['failed'] == true,
      readRunId: _nonEmptyString(read),
      readAt: epochSecondsToDateTime(value['read_at']),
      manualUnread: value['manual_unread'] == true,
      unread: value['unread'] == true,
    );
  }

  final String sessionKey;

  /// The newest finished run of the thread.
  final String? latestRunId;
  final DateTime? latestFinishedAt;

  /// The newest run failed.
  final bool failed;

  /// How far the user has read, on any device.
  final String? readRunId;
  final DateTime? readAt;

  /// The user marked the thread unread. Only an `open` clears it.
  final bool manualUnread;

  /// The host's answer: the thread has something the user has not seen.
  final bool unread;

  AgentsRelayThreadRead copyWith({
    String? readRunId,
    bool? manualUnread,
    bool? unread,
  }) => AgentsRelayThreadRead(
    sessionKey: sessionKey,
    latestRunId: latestRunId,
    latestFinishedAt: latestFinishedAt,
    failed: failed,
    readRunId: readRunId ?? this.readRunId,
    readAt: readAt,
    manualUnread: manualUnread ?? this.manualUnread,
    unread: unread ?? this.unread,
  );
}

/// The host's read records (`thread_read_state`, #117): the answer to
/// `thread_reads_get` ([full] true, every thread with a finished run), and
/// the broadcast to every device when a record changes ([full] false, only
/// the listed threads).
class AgentsRelayThreadReadState extends AgentsRelayInbound {
  const AgentsRelayThreadReadState({required this.full, required this.threads});

  static AgentsRelayThreadReadState fromPayload(Map<String, dynamic> payload) {
    final Object? list = payload['threads'];
    return AgentsRelayThreadReadState(
      full: payload['full'] == true,
      threads: <AgentsRelayThreadRead>[
        if (list is List)
          for (final Object? entry in list)
            if (AgentsRelayThreadRead.fromPayload(entry)
                case final AgentsRelayThreadRead read)
              read,
      ],
    );
  }

  final bool full;
  final List<AgentsRelayThreadRead> threads;
}

/// What one agent runs on, has spent and how long it has worked
/// (docs/WIRE_CONTRACT.md, "Agent status"; bead cowork-6ag).
///
/// Every block is nullable on purpose: the host sends a block only for a figure
/// it **measured**. A missing block is "nothing measured yet", which is not the
/// same as zero, and the panel must be able to tell them apart.
@immutable
class AgentsRelayAgentStatus {
  const AgentsRelayAgentStatus({
    required this.sessionKey,
    this.model,
    this.tokens,
    this.runtime,
    this.sandbox,
    // ── F2: automations + cost totals ──
    this.cost,
    // ── end F2 ──
  });

  final String sessionKey;

  // ── F2: automations + cost totals ──
  /// `{currency, session_total, last_run?, today, week, week_starts_at,
  /// budget_weekly?, budget_state?}` (docs/WIRE_CONTRACT.md, "Cost per run
  /// and weekly budget"). Absent when nothing was ever priced.
  final Map<String, dynamic>? cost;
  // ── end F2 ──

  /// `{id, provider?, reasoning_effort?, source}`.
  final Map<String, dynamic>? model;

  /// `{total, runs, last_run}`.
  final Map<String, dynamic>? tokens;

  /// `{started_at, active_seconds, runs, running, current_seconds?}`.
  final Map<String, dynamic>? runtime;

  /// `{kind, container?, container_id?, workspace?}`.
  final Map<String, dynamic>? sandbox;

  static Map<String, dynamic>? _block(Object? value) {
    if (value is! Map) return null;
    return value.map((k, v) => MapEntry('$k', v));
  }

  static AgentsRelayAgentStatus fromPayload(Map<String, dynamic> payload) {
    final key = payload['session_key'];
    return AgentsRelayAgentStatus(
      sessionKey: key is String ? key : 'default',
      model: _block(payload['model']),
      tokens: _block(payload['tokens']),
      runtime: _block(payload['runtime']),
      sandbox: _block(payload['sandbox']),
      // ── F2: automations + cost totals ──
      cost: _block(payload['cost']),
      // ── end F2 ──
    );
  }
}

/// One agent name the host keeps for this pairing (bead cowork-817,
/// WIRE_CONTRACT "Agent names"). [host] marks the agent that runs on
/// the host itself; its [agentId] is `host:<device_id>`.
@immutable
class AgentsHostAgentName {
  const AgentsHostAgentName({
    required this.agentId,
    required this.name,
    this.host = false,
  });

  final String agentId;
  final String name;
  final bool host;

  @override
  bool operator ==(Object other) =>
      other is AgentsHostAgentName &&
      other.agentId == agentId &&
      other.name == name &&
      other.host == host;

  @override
  int get hashCode => Object.hash(agentId, name, host);
}

/// The host's `agent_list`: every agent name it keeps, sent once per attach
/// and after each `agent_create` / `agent_rename` it applied.
class AgentsRelayAgentList extends AgentsRelayInbound {
  const AgentsRelayAgentList({
    required this.agents,
    this.deleted = const <String>[],
  });

  final List<AgentsHostAgentName> agents;

  /// The ids deleted on the host (on another device, or by the host itself).
  /// The app drops each from its roster. Empty from a host before the field.
  final List<String> deleted;

  static AgentsRelayAgentList fromPayload(Map<String, dynamic> payload) {
    final raw = payload['agents'];
    final list = <AgentsHostAgentName>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final id = entry['agent_id'];
        final name = entry['name'];
        if (id is! String || id.isEmpty || name is! String) continue;
        final trimmed = name.trim();
        if (trimmed.isEmpty) continue;
        list.add(
          AgentsHostAgentName(
            agentId: id,
            name: trimmed,
            host: entry['host'] == true,
          ),
        );
      }
    }
    final deletedRaw = payload['deleted'];
    final deleted = <String>[
      if (deletedRaw is List)
        for (final Object? id in deletedRaw)
          if (id is String && id.isNotEmpty) id,
    ];
    return AgentsRelayAgentList(agents: list, deleted: deleted);
  }
}

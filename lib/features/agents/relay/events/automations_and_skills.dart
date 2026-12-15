part of '../relay_events.dart';

/// One state change of an automation (docs/WIRE_CONTRACT.md, "Automations"):
/// `created` / `fired` / `paused` / `resumed` / `cancelled` / `failed` /
/// `done`. Live, and replayed from the host's transcript (`replay`, `mid`).
/// The app keeps ONE card per [AgentsAutomation.id]; the last event wins.
class AgentsRelayAutomation extends AgentsRelayInbound {
  const AgentsRelayAutomation({
    required this.event,
    required this.automation,
    this.runId,
    this.reason,
    this.at,
    this.replay = false,
    this.mid,
    // ── F2: automations + cost totals ──
    this.changed,
    this.summary,
    this.reported,
    // ── end F2 ──
  });

  /// Which change this is.
  final String event;

  // ── F2: automations + cost totals ──
  /// On `result` (an `on_change` run ended): whether it reported a change.
  final bool? changed;

  /// On `result`: the facts the run reported, when it reported.
  final String? summary;

  /// On `result`: false when the run failed or never reported (then
  /// [changed] is true and there is no [summary]).
  final bool? reported;

  /// A finished `on_change` run that found nothing new.
  bool get isQuietResult => event == 'result' && changed == false;
  // ── end F2 ──

  /// The automation's whole state after the change.
  final AgentsAutomation automation;

  /// On `fired`: the run the automation started.
  final String? runId;

  /// On `fired` from a watcher: the reason the script gave `trigger()`.
  final String? reason;

  /// When the host recorded the change.
  final DateTime? at;

  final bool replay;
  final int? mid;

  /// Builds one from a decoded `automation` payload, or null when it names
  /// no automation. Dropped, never thrown.
  static AgentsRelayAutomation? fromPayload(Map<String, dynamic> payload) {
    final automation = AgentsAutomation.fromPayload(payload);
    if (automation == null) return null;
    final rawEvent = payload['event'];
    final rawRun = payload['run_id'];
    final rawReason = payload['reason'];
    return AgentsRelayAutomation(
      event: rawEvent is String && rawEvent.isNotEmpty ? rawEvent : 'updated',
      automation: automation,
      runId: _nonEmptyString(rawRun),
      reason: _nonEmptyString(rawReason),
      at: epochSecondsToDateTime(payload['at']),
      replay: payload['replay'] == true,
      mid: relayWireInt(payload['mid']),
      // ── F2: automations + cost totals ──
      changed: payload['changed'] is bool ? payload['changed'] as bool : null,
      summary:
          payload['summary'] is String &&
              (payload['summary'] as String).trim().isNotEmpty
          ? payload['summary'] as String
          : null,
      reported: payload['reported'] is bool
          ? payload['reported'] as bool
          : null,
      // ── end F2 ──
    );
  }
}

/// The host's answer to an `automation_list` request: every automation of
/// [sessionKey], or of the whole host when [sessionKey] is null.
class AgentsRelayAutomationList extends AgentsRelayInbound {
  const AgentsRelayAutomationList({required this.automations, this.sessionKey});

  final List<AgentsAutomation> automations;
  final String? sessionKey;

  static AgentsRelayAutomationList fromPayload(Map<String, dynamic> payload) {
    final raw = payload['automations'];
    final list = <AgentsAutomation>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map) {
          final automation = AgentsAutomation.fromPayload(
            entry.map((k, v) => MapEntry('$k', v)),
          );
          if (automation != null) list.add(automation);
        }
      }
    }
    final scope = payload['session_key'];
    return AgentsRelayAutomationList(
      automations: list,
      sessionKey: _nonEmptyString(scope),
    );
  }
}

/// The host's answer to a `skills_list` request or a `skill_control`
/// (docs/WIRE_CONTRACT.md, "Skills"): every skill of the host with its switch,
/// plus what the host could not load or refused.
class AgentsRelaySkillsList extends AgentsRelayInbound {
  const AgentsRelaySkillsList({
    required this.skills,
    this.errors = const <String>[],
  });

  final List<AgentsSkill> skills;
  final List<String> errors;

  static AgentsRelaySkillsList fromPayload(Map<String, dynamic> payload) {
    final raw = payload['skills'];
    final list = <AgentsSkill>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map) {
          final skill = AgentsSkill.fromPayload(
            entry.map((k, v) => MapEntry('$k', v)),
          );
          if (skill != null) list.add(skill);
        }
      }
    }
    final rawErrors = payload['errors'];
    final errors = <String>[
      if (rawErrors is List)
        for (final e in rawErrors)
          if (e is String && e.isNotEmpty) e,
    ];
    return AgentsRelaySkillsList(skills: list, errors: errors);
  }
}

// ── skill proposals ──
/// The agent offers to save the task it just finished as a skill
/// (docs/WIRE_CONTRACT.md, "Skill proposals"; bead chuk_chat-al2u). Live on
/// the run's stream, and persisted in the thread so a replay brings the card
/// back. Nothing is written on the host until the user accepts through
/// [AgentsSkillProposalControl.sendSkillProposalDecision].
///
/// A live frame has no [status]. A replayed row carries the outcome once the
/// user decided (`saved` / `dismissed`, with [decidedAt] and [savedName]); a
/// replayed row without it is still pending.
class AgentsRelaySkillProposal extends AgentsRelayInbound {
  const AgentsRelaySkillProposal({
    required this.proposalId,
    required this.name,
    required this.description,
    required this.body,
    this.agentId,
    this.sessionKey,
    this.replay = false,
    this.mid,
    this.status,
    this.decidedAt,
    this.savedName,
  });

  static const String statusSaved = 'saved';
  static const String statusDismissed = 'dismissed';

  /// Correlates the decision back to this draft (`sp_<16 hex>`).
  final String proposalId;

  /// The draft as the host scrubbed and validated it.
  final String name;
  final String description;

  /// Markdown: title, goal, numbered steps.
  final String body;

  /// The session key of the agent that proposed it.
  final String? agentId;

  /// The thread the card belongs to: `session_key` when the host names it,
  /// else [agentId] (the host sends the run's session key there).
  final String? sessionKey;

  final bool replay;
  final int? mid;

  /// `saved` or `dismissed` on a replayed, decided row; null while pending.
  final String? status;
  final DateTime? decidedAt;

  /// The name the skill was saved under (the user may have edited it).
  final String? savedName;

  bool get isDecided => status == statusSaved || status == statusDismissed;
  bool get isSaved => status == statusSaved;

  /// Null when the frame names no proposal: there would be nothing to decide.
  static AgentsRelaySkillProposal? fromPayload(Map<String, dynamic> payload) {
    final Object? id = payload['proposal_id'];
    if (id is! String || id.isEmpty) return null;
    final String? agentId = _nonEmptyString(payload['agent_id']);
    final String? status = _nonEmptyString(payload['status']);
    final Object? decided = payload['decided_at'];
    return AgentsRelaySkillProposal(
      proposalId: id,
      name: _nonEmptyString(payload['name']) ?? '',
      description: _nonEmptyString(payload['description']) ?? '',
      body: _nonEmptyString(payload['body']) ?? '',
      agentId: agentId,
      sessionKey: _nonEmptyString(payload['session_key']) ?? agentId,
      replay: payload['replay'] == true,
      mid: relayWireInt(payload['mid']),
      // Only the two outcomes the contract names count as decided; anything
      // else (a pending row, a word from a newer host) keeps the card open.
      status: status == statusSaved || status == statusDismissed
          ? status
          : null,
      decidedAt: decided is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (decided * 1000).round(),
              isUtc: true,
            )
          : null,
      savedName: _nonEmptyString(payload['saved_name']),
    );
  }
}
// ── end skill proposals ──

/// The roster model: an agent is an agent, and an agent has threads (§4).
///
/// Everything in here is data the app itself knows to be true — a name, a brief
/// the user typed, a thread the app opened, whether a run is in flight right
/// now. Nothing here is filled in from a guess: an agent the app created carries
/// [onHost] false until the host confirms it, because the host has no roster
/// API yet.
library;

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/services/schedule_spec.dart';

/// What an agent is doing, as far as the app can actually tell.
enum AgentActivity {
  /// A run is in flight right now.
  working,

  /// Idle, waiting for a task.
  waiting,

  /// Idle, but it carries a schedule, so it wakes up on its own.
  scheduled,
}

/// One conversation with one agent. An agent can have many (§4).
///
/// [key] is the `session_key` that rides in the task payload, so a thread here
/// is the same thread the executor resumes on its side.
@immutable
class AgentsThreadInfo {
  const AgentsThreadInfo({
    required this.key,
    required this.title,
    this.lastActivity,
  });

  final String key;
  final String title;
  final DateTime? lastActivity;

  AgentsThreadInfo copyWith({String? title, DateTime? lastActivity}) =>
      AgentsThreadInfo(
        key: key,
        title: title ?? this.title,
        lastActivity: lastActivity ?? this.lastActivity,
      );
}

/// One agent.
@immutable
class AgentsAgent {
  const AgentsAgent({
    required this.id,
    required this.name,
    required this.threads,
    this.role,
    this.brief,
    this.schedule,
    this.attachmentNames = const <String>[],
    this.onHost = false,
    this.knownToHost = false,
    this.running = false,
    this.lastActivity,
    this.hostId,
  });

  final String id;

  /// The computer this agent lives on (CHAT-177): the host id of its pairing
  /// (`AgentsStoredPairing.hostId`). Null for an agent from before several
  /// computers existed; the shell stamps such agents with the one paired
  /// computer. A chat belongs to its agent, so this is also the computer of
  /// every thread of the agent.
  final String? hostId;
  final String name;

  /// An optional short role the user gave the agent — "researcher",
  /// "release manager" (§16.1 Bot Mode's "title"). Display only, exactly like
  /// [name]: it labels the agent in the roster, it does not change what the host
  /// runs. Null when the user left it blank.
  final String? role;

  /// The standing job the user gave it at onboarding (§4). Null when the user
  /// never wrote one.
  final String? brief;

  /// A schedule the user set in the app. It is not installed on the host yet —
  /// see [onHost].
  final ScheduleSpec? schedule;

  /// Names of files the user attached at onboarding. Only the names: the
  /// controller has no way to push files to the host yet, so the bytes are not
  /// carried anywhere and must not be claimed as delivered.
  final List<String> attachmentNames;

  /// True only for the agent that really runs on the paired host. False for an
  /// agent the user created in the app, because nothing installs it yet.
  final bool onHost;

  /// True once the paired host listed this agent in its `agent_list`: the
  /// host keeps it (WIRE_CONTRACT "Agent names") and runs its turns. An
  /// app-created agent gets this the first time the host answers with it.
  /// Separate from [onHost], which stays "the host's own agent" (the one
  /// that cannot be deleted).
  final bool knownToHost;

  /// The agent runs on the host: it is the host's own, or the host listed
  /// it.
  bool get runsOnHost => onHost || knownToHost;

  /// A run is in flight for this agent right now.
  final bool running;

  /// The last time anything happened in one of its threads, as observed by this
  /// app. Null when nothing has happened yet.
  final DateTime? lastActivity;

  final List<AgentsThreadInfo> threads;

  AgentActivity get activity {
    if (running) return AgentActivity.working;
    if (schedule != null) return AgentActivity.scheduled;
    return AgentActivity.waiting;
  }

  AgentsAgent copyWith({
    String? name,
    String? role,
    String? brief,
    ScheduleSpec? schedule,
    List<String>? attachmentNames,
    bool? onHost,
    bool? knownToHost,
    bool? running,
    DateTime? lastActivity,
    List<AgentsThreadInfo>? threads,
    String? hostId,
  }) => AgentsAgent(
    id: id,
    name: name ?? this.name,
    role: role ?? this.role,
    brief: brief ?? this.brief,
    schedule: schedule ?? this.schedule,
    attachmentNames: attachmentNames ?? this.attachmentNames,
    onHost: onHost ?? this.onHost,
    knownToHost: knownToHost ?? this.knownToHost,
    running: running ?? this.running,
    lastActivity: lastActivity ?? this.lastActivity,
    threads: threads ?? this.threads,
    hostId: hostId ?? this.hostId,
  );
}

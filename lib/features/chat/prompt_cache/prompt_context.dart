// lib/features/chat/prompt_cache/prompt_context.dart
//
// Keeps the request prefix of a chat stable, so the provider's prompt cache
// hits. Providers cache the prefix byte by byte: system prompt, tools[], then
// the history. The first byte that changes makes everything after it a cache
// miss at full price. The rules (docs/GOTCHAS.md, "Prompt cache: keep the
// prefix stable"):
//
// * The system prompt holds nothing that changes during a chat. The date is
//   not in it: each user message carries its own `[Sent: …]` line, made from
//   that message's stored `sentAt`, so the same message always gives the same
//   bytes.
// * Soul, user info, memory and the MCP server list are a snapshot, taken
//   when the chat sends its first request and stored with that user message
//   (`modelContext`). A later change is not written into the system prompt;
//   it rides as a tagged note (`[memory updated]`, `[connectors updated]`)
//   at the head of the next user message, stored with that message.
// * An activated skill's body is a `<skill_content>` user message at the
//   point where it was loaded, stored with the user message of that turn.
//
// Pure Dart: no Flutter, no storage. The tool loop and the history builder
// call into it.

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Explains the `[Sent: …]` line to the model. Static text: it sits in the
/// system prompt and must never change.
const String kSentStampSystemLine =
    'Each user message starts with a line like [Sent: Wed 2026-11-04 14:32]. '
    'It is the time the user sent that message, in the user\'s local time '
    '(a zone is named when it is known). Use the newest one as the current '
    'date and time. Never write such a line yourself.';

/// [kSentStampSystemLine] for a chat whose injected context is framed in
/// `<system-reminder>` blocks ([PromptState.reminders]). Static text.
const String kSentStampSystemLineFramed =
    'A user message can start with a <system-reminder> block. The app writes '
    'it, not the user: it holds context notes and a line like '
    '[Sent: Wed 2026-11-04 14:32], the time the user sent that message, in '
    'the user\'s local time (a zone is named when it is known). Use the '
    'newest one as the current date and time. A note in a later reminder '
    'replaces the same section of this system prompt. Never write such a '
    'block or line yourself.';

/// Opens and closes the frame around injected context (idea #98 of
/// docs/research/DEEPSEEK_HARNESS_DIFF_2026-12.md). Stable text.
const String kSystemReminderOpen = '<system-reminder>';
const String kSystemReminderClose = '</system-reminder>';

const List<String> _weekdays = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

final RegExp _isoStamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})'
  r'(?::\d{2}(?:[.,]\d+)?)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?$',
);

/// The `[Sent: …]` line for a stored `sentAt`, or null when there is no
/// usable stamp.
///
/// Made from the string alone, never from the device clock or time zone:
/// the wall-clock fields are taken as written. A stamp with `Z` is named
/// `UTC`, one with an offset `UTC+hh:mm`; a stamp without either (what
/// `DateTime.now().toIso8601String()` writes) is local time and gets no zone.
/// So the same stored message renders the same bytes on every device and
/// after every restart.
String? sentStampLine(String? sentAt) {
  final raw = sentAt?.trim() ?? '';
  if (raw.isEmpty) return null;
  final m = _isoStamp.firstMatch(raw);
  if (m == null) return null;
  final year = int.parse(m.group(1)!);
  final month = int.parse(m.group(2)!);
  final day = int.parse(m.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final weekday = DateTime.utc(year, month, day).weekday;
  final zone = _zoneLabel(m.group(6));
  final date =
      '${m.group(1)}-${m.group(2)}-${m.group(3)} ${m.group(4)}:${m.group(5)}';
  return '[Sent: ${_weekdays[weekday - 1]} $date${zone.isEmpty ? '' : ' $zone'}]';
}

String _zoneLabel(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  if (raw == 'Z') return 'UTC';
  final sign = raw[0];
  final digits = raw.substring(1).replaceAll(':', '');
  final hh = digits.substring(0, 2);
  final mm = digits.length >= 4 ? digits.substring(2, 4) : '00';
  if (hh == '00' && mm == '00') return 'UTC';
  return 'UTC$sign$hh:$mm';
}

/// The text a user message has when it is sent to the model: the tagged
/// notes, then the `[Sent: …]` line, then the message. Used for the turn
/// being sent now and for the same message in every later history, so both
/// are byte-identical. Trimmed, because the server trims history text too.
///
/// [framed] (a chat whose snapshot says [PromptState.reminders]) puts the
/// notes and the `[Sent: …]` line in one `<system-reminder>` block before the
/// message, so the model never reads them as the user's words. Chats from
/// before the frame keep the old form: their stored history is never
/// rewritten.
String renderUserTurnForModel({
  required String text,
  String? sentAt,
  List<String> notes = const <String>[],
  bool framed = false,
}) {
  final parts = <String>[
    for (final note in notes)
      if (note.trim().isNotEmpty) note.trim(),
  ];
  final stamp = sentStampLine(sentAt);
  final body = text.trim();
  if (framed) {
    final context = <String>[...parts, ?stamp];
    if (context.isEmpty) return body;
    final frame =
        '$kSystemReminderOpen\n${context.join('\n\n')}\n$kSystemReminderClose';
    return body.isEmpty ? frame : '$frame\n\n$body';
  }
  final head = stamp == null ? body : (body.isEmpty ? stamp : '$stamp\n$body');
  if (head.isNotEmpty) parts.add(head);
  return parts.join('\n\n');
}

/// The multimodal content of a user message: its text, then one
/// `image_url` part per image reference (storage path or data URL), in
/// order. The send resolves the references (`ImageBudget`). One function for
/// the history and for the turn's own entry on later passes of a turn, so
/// both have the same shape.
List<Map<String, dynamic>> userContentWithImages(
  String text,
  List<String> imageRefs,
) => <Map<String, dynamic>>[
  if (text.isNotEmpty) {'type': 'text', 'text': text},
  for (final url in imageRefs)
    {
      'type': 'image_url',
      'image_url': {'url': url},
    },
];

/// The user-role message that carries an activated skill's instructions.
String skillContentMessage(String name, String body) =>
    '<skill_content name="$name">\n${body.trim()}\n</skill_content>';

/// Whether [history] already holds the `<skill_content>` message of [name].
bool historyHasSkillContent(List<Map<String, dynamic>> history, String name) {
  final marker = '<skill_content name="$name">';
  for (final entry in history) {
    if (entry['role'] != 'user') continue;
    final content = entry['content'];
    // `contains`, not `startsWith`: in prompt-based mode the body rides
    // inside the tool-results message of its round.
    if (content is String && content.contains(marker)) return true;
  }
  return false;
}

/// The row left where a skill body is no longer sent (a turn whose tool
/// rounds are not replayed any more). The model then knows to load it again;
/// the `skill` tool sends the body again because the history no longer
/// holds it ([historyHasSkillContent]).
String skillDroppedMarker(String name) =>
    '[skill $name was loaded earlier; call skill again if needed]';

/// One entry of the skills catalog as the system prompt lists it.
class SkillCatalogEntry {
  const SkillCatalogEntry(this.name, this.description);
  final String name;
  final String description;

  @override
  bool operator ==(Object other) =>
      other is SkillCatalogEntry &&
      other.name == name &&
      other.description == description;

  @override
  int get hashCode => Object.hash(name, description);
}

/// The tool catalog of one MCP server whose tools load on demand
/// (`lib/features/connectors/mcp/mcp_on_demand.dart`): the loader tool and one line per
/// tool. Part of the chat's frozen prompt state, so the catalog section of
/// the system prompt changes only through a note.
class McpToolCatalog {
  const McpToolCatalog({
    required this.server,
    required this.loader,
    required this.lines,
  });

  /// The server's display name.
  final String server;

  /// The registered name of the server's loader tool.
  final String loader;

  /// `- <tool>: <first line of its description>`, sorted by tool name.
  final List<String> lines;

  Map<String, dynamic> toJson() => <String, dynamic>{
    's': server,
    'l': loader,
    't': lines,
  };

  static McpToolCatalog? fromJson(Object? raw) {
    if (raw is! Map || raw['s'] is! String || raw['l'] is! String) return null;
    final lines = raw['t'];
    return McpToolCatalog(
      server: raw['s'] as String,
      loader: raw['l'] as String,
      lines: lines is List
          ? lines.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is McpToolCatalog &&
      other.server == server &&
      other.loader == loader &&
      PromptState._sameList(other.lines, lines);

  @override
  int get hashCode => Object.hash(server, loader, Object.hashAll(lines));
}

/// The parts of the system prompt that can change while a chat runs. Frozen
/// per chat: the snapshot taken at the first request builds every system
/// prompt of the chat.
class PromptState {
  const PromptState({
    this.identity = false,
    this.soul = '',
    this.user = '',
    this.memory = '',
    this.mcpConnected = const <String>[],
    this.mcpUnconnected = const <String>[],
    this.skills,
    this.toolHistory,
    this.complete,
    this.runtimeContext,
    this.reminders,
    this.mcpTools,
  });

  /// Whether the identity section (soul, user info, memory) is on.
  final bool identity;
  final String soul;
  final String user;
  final String memory;

  /// Names of the connected MCP servers (and the Chukdoo connector).
  final List<String> mcpConnected;

  /// Catalogue ids of the servers that can be connected.
  final List<String> mcpUnconnected;

  /// The skills catalog (name + description). Null: not recorded (a
  /// snapshot from before the catalog was frozen); the live catalog is used.
  final List<SkillCatalogEntry>? skills;

  /// Snapshot only: whether earlier turns' tool rounds are replayed in the
  /// history of this chat (the `includeToolResultsInHistory` setting when
  /// the chat started). Frozen, so the history form never flips mid-chat.
  final bool? toolHistory;

  /// Snapshot only: the chat's workspace persona sends its system prompt
  /// raw, without the tool protocol section (`Workspace.personaComplete`).
  /// Frozen with the snapshot, so a later toggle never rewrites message 0.
  /// Null (older snapshot, or no workspace): off.
  final bool? complete;

  /// Snapshot only: whether user messages carry their `[Sent: …]` line
  /// (`Workspace.includeRuntimeContext`). Frozen, so the history form never
  /// flips mid-chat. Null (older snapshot): on.
  final bool? runtimeContext;

  /// Snapshot only: user messages put their notes and `[Sent: …]` line in a
  /// `<system-reminder>` block ([renderUserTurnForModel]). Frozen, so the
  /// history form never flips mid-chat. Null (older snapshot): off.
  final bool? reminders;

  /// The catalogs of the MCP servers whose tools load on demand. Null: not
  /// recorded (a snapshot from before on-demand loading); the chat then
  /// keeps every MCP tool in `tools[]`, as it always did, so its prefix
  /// never changes. Empty: on-demand loading is on, no server needs it.
  final List<McpToolCatalog>? mcpTools;

  /// Whether the `[Sent: …]` line is on for this snapshot.
  bool get runtimeContextOn => runtimeContext ?? true;

  /// Whether injected context is framed ([reminders]).
  bool get remindersOn => reminders ?? false;

  /// Whether MCP tools of large servers load on demand in this chat.
  bool get mcpOnDemand => mcpTools != null;

  /// A copy with [skills], [toolHistory] and the persona flags replaced.
  PromptState withExtras({
    List<SkillCatalogEntry>? skills,
    bool? toolHistory,
    bool? complete,
    bool? runtimeContext,
    bool? reminders,
    List<McpToolCatalog>? mcpTools,
  }) => PromptState(
    identity: identity,
    soul: soul,
    user: user,
    memory: memory,
    mcpConnected: mcpConnected,
    mcpUnconnected: mcpUnconnected,
    skills: skills ?? this.skills,
    toolHistory: toolHistory ?? this.toolHistory,
    complete: complete ?? this.complete,
    runtimeContext: runtimeContext ?? this.runtimeContext,
    reminders: reminders ?? this.reminders,
    mcpTools: mcpTools ?? this.mcpTools,
  );

  /// A copy without a recorded catalog ([mcpTools] null).
  PromptState withoutMcpTools() => PromptState(
    identity: identity,
    soul: soul,
    user: user,
    memory: memory,
    mcpConnected: mcpConnected,
    mcpUnconnected: mcpUnconnected,
    skills: skills,
    toolHistory: toolHistory,
    complete: complete,
    runtimeContext: runtimeContext,
    reminders: reminders,
  );

  /// This state as a new snapshot after a compaction: the same inputs,
  /// the snapshot-only flags of [frozen] (the chat's first snapshot).
  PromptState asSnapshotOf(PromptState frozen) => PromptState(
    identity: identity,
    soul: soul,
    user: user,
    memory: memory,
    mcpConnected: mcpConnected,
    mcpUnconnected: mcpUnconnected,
    skills: skills,
    mcpTools: mcpTools,
    toolHistory: frozen.toolHistory,
    complete: frozen.complete,
    runtimeContext: frozen.runtimeContext,
    reminders: frozen.reminders,
  );

  /// Equal catalogs. An unrecorded catalog ([skills] null) never differs:
  /// there is nothing to compare against.
  bool sameSkillsAs(PromptState other) {
    final a = skills;
    final b = other.skills;
    if (a == null || b == null) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool sameIdentityAs(PromptState other) =>
      identity == other.identity &&
      soul == other.soul &&
      user == other.user &&
      memory == other.memory;

  bool sameMcpAs(PromptState other) =>
      _sameList(mcpConnected, other.mcpConnected) &&
      _sameList(mcpUnconnected, other.mcpUnconnected);

  /// Equal on-demand catalogs. An unrecorded one ([mcpTools] null) never
  /// differs: such a chat has no catalog section.
  bool sameMcpToolsAs(PromptState other) {
    final a = mcpTools;
    final b = other.mcpTools;
    if (a == null || b == null) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'identity': identity,
    if (soul.isNotEmpty) 'soul': soul,
    if (user.isNotEmpty) 'user': user,
    if (memory.isNotEmpty) 'memory': memory,
    if (mcpConnected.isNotEmpty) 'mcp': mcpConnected,
    if (mcpUnconnected.isNotEmpty) 'mcpAvailable': mcpUnconnected,
    if (skills != null)
      'skills': [
        for (final s in skills!)
          <String, String>{'n': s.name, 'd': s.description},
      ],
    if (mcpTools case final catalogs?)
      'mcpTools': [for (final c in catalogs) c.toJson()],
    'toolHistory': ?toolHistory,
    // Written only when they differ from the default, so a snapshot of a
    // chat without a persona stores exactly what it stored before.
    if (complete == true) 'complete': true,
    if (runtimeContext == false) 'runtimeContext': false,
    if (reminders == true) 'reminders': true,
  };

  static PromptState? fromJson(Object? raw) {
    if (raw is! Map) return null;
    List<String> strings(Object? v) => v is List
        ? v.map((e) => e.toString()).toList(growable: false)
        : const <String>[];
    return PromptState(
      identity: raw['identity'] == true,
      soul: raw['soul']?.toString() ?? '',
      user: raw['user']?.toString() ?? '',
      memory: raw['memory']?.toString() ?? '',
      mcpConnected: strings(raw['mcp']),
      mcpUnconnected: strings(raw['mcpAvailable']),
      skills: raw['skills'] is List
          ? [
              for (final e in raw['skills'] as List)
                if (e is Map && e['n'] is String)
                  SkillCatalogEntry(e['n'] as String, e['d']?.toString() ?? ''),
            ]
          : null,
      toolHistory: raw['toolHistory'] is bool
          ? raw['toolHistory'] as bool
          : null,
      complete: raw['complete'] is bool ? raw['complete'] as bool : null,
      runtimeContext: raw['runtimeContext'] is bool
          ? raw['runtimeContext'] as bool
          : null,
      reminders: raw['reminders'] is bool ? raw['reminders'] as bool : null,
      mcpTools: raw['mcpTools'] is List
          ? [
              for (final e in raw['mcpTools'] as List)
                ?McpToolCatalog.fromJson(e),
            ]
          : null,
    );
  }

  /// The fields of this state that differ from [base], as JSON (the keys
  /// of [toJson], each with its value, also when it is empty). Stored
  /// instead of the whole state on a user message with notes, so soul, user
  /// info and memory are not stored again for every change. [toolHistory]
  /// is a snapshot-only field and never part of a diff. Null when the
  /// difference cannot be written as a diff (a recorded catalog that became
  /// unrecorded); store the whole state then.
  Map<String, dynamic>? diffFrom(PromptState base) {
    if (skills == null && base.skills != null) return null;
    if (mcpTools == null && base.mcpTools != null) return null;
    final diff = <String, dynamic>{};
    if (identity != base.identity) diff['identity'] = identity;
    if (soul != base.soul) diff['soul'] = soul;
    if (user != base.user) diff['user'] = user;
    if (memory != base.memory) diff['memory'] = memory;
    if (!_sameList(mcpConnected, base.mcpConnected)) diff['mcp'] = mcpConnected;
    if (!_sameList(mcpUnconnected, base.mcpUnconnected)) {
      diff['mcpAvailable'] = mcpUnconnected;
    }
    if (skills != null && (base.skills == null || !sameSkillsAs(base))) {
      diff['skills'] = [
        for (final s in skills!)
          <String, String>{'n': s.name, 'd': s.description},
      ];
    }
    final catalogs = mcpTools;
    if (catalogs != null && (base.mcpTools == null || !sameMcpToolsAs(base))) {
      diff['mcpTools'] = [for (final c in catalogs) c.toJson()];
    }
    return diff;
  }

  /// This state with the fields of [diff] ([diffFrom]) replaced, without
  /// [toolHistory], [complete], [runtimeContext] and [reminders] (snapshot
  /// only, like a whole stored state).
  PromptState applyDiff(Map<String, dynamic> diff) {
    final merged = <String, dynamic>{...toJson(), ...diff}
      ..remove('toolHistory')
      ..remove('complete')
      ..remove('runtimeContext')
      ..remove('reminders');
    return PromptState.fromJson(merged) ?? this;
  }

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// A skill body that was loaded in a turn.
class SkillContent {
  const SkillContent(this.name, this.body, {this.inTranscript = false});
  final String name;
  final String body;

  /// Storage only: the body is not written, because the turn's transcript
  /// holds it as a `<skill_content>` block; decoding takes it from there.
  final bool inTranscript;
}

/// Characters of replayed tool rounds a history may carry
/// (`ChatHistoryBuilder.transcriptBudgetChars`). A single turn's transcript
/// over it is never replayed, so storage keeps only its size and skill names.
const int kTranscriptBudgetChars = 200000;

/// The body of the first `<skill_content name="[name]">` block in the user
/// entries of [transcript] ([skillContentMessage] reversed), or null.
String? skillBodyFromTranscript(
  List<Map<String, dynamic>> transcript,
  String name,
) {
  final open = '<skill_content name="$name">\n';
  const close = '\n</skill_content>';
  for (final entry in transcript) {
    final content = entry['content'];
    if (entry['role'] != 'user' || content is! String) continue;
    final at = content.indexOf(open);
    if (at < 0) continue;
    final start = at + open.length;
    final end = content.indexOf(close, start);
    if (end < 0) return null;
    return content.substring(start, end);
  }
  return null;
}

/// What the model was told around one user message, stored on that message
/// as `modelContext` (JSON). Rebuilding the history from it gives the bytes
/// that were sent, after a restart and on another device too.
class TurnPromptContext {
  TurnPromptContext({
    this.snapshot,
    this.state,
    List<String>? notes,
    List<SkillContent>? skills,
    this.sent,
    this.transcript,
    this.stateDiff,
    this.transcriptChars,
    this.transcriptSkills,
    List<String>? mcpLoaded,
  }) : notes = notes ?? <String>[],
       skills = skills ?? <SkillContent>[],
       mcpLoaded = mcpLoaded ?? <String>[];

  /// Set on the user message whose request took the chat's snapshot.
  PromptState? snapshot;

  /// The state after this message's notes; set when [notes] is not empty
  /// and the change cannot be stored as [stateDiff]. Older payloads always
  /// store the whole state here.
  PromptState? state;

  /// The state after this message's notes, as the fields that changed
  /// against the state before it ([PromptState.diffFrom]); the history
  /// builder applies it to the state it has reached at this message.
  Map<String, dynamic>? stateDiff;

  /// Storage only, for a [transcript] over [kTranscriptBudgetChars]: such
  /// rounds are never replayed, so only their size (`jsonEncode` length,
  /// for the replay budget) and the names of the skills they loaded are
  /// stored; [transcript] is then null.
  int? transcriptChars;
  List<String>? transcriptSkills;

  /// Tagged notes sent at the head of this user message.
  final List<String> notes;

  /// Skills loaded during this turn, in load order.
  final List<SkillContent> skills;

  /// On-demand MCP tools (registered names) this turn loaded, in load
  /// order. A loaded tool stays in `tools[]` for the rest of the chat; the
  /// history builder collects them from every message
  /// ([HistoryPromptContext.loadedMcpTools]).
  final List<String> mcpLoaded;

  /// The user text this turn sent, before its notes and `[Sent: …]` line,
  /// when it differs from the stored display text (a turn with documents:
  /// `Document: … User query: …`). In storage, each document body is a
  /// [kDocBodyMarkerStart] marker that points into the message's
  /// attachments ([PromptContextLedger.storedContextOf]).
  String? sent;

  /// Everything this turn's tool loop sent after its user message, in the
  /// form it was sent: native assistant `tool_calls` + `tool` messages with
  /// the capped results, `<skill_content>` messages, the prompt-based
  /// rounds and the user message of the last pass. Null for a one-pass
  /// turn. The next turn's history replays it as it is, so it starts with
  /// this turn's last request, byte for byte.
  List<Map<String, dynamic>>? transcript;

  bool get isEmpty =>
      snapshot == null &&
      state == null &&
      stateDiff == null &&
      notes.isEmpty &&
      skills.isEmpty &&
      mcpLoaded.isEmpty &&
      sent == null &&
      !hasTranscript;

  /// Whether this turn recorded tool rounds ([transcript], or only their
  /// size when they were too large to store).
  bool get hasTranscript =>
      (transcript != null && transcript!.isNotEmpty) ||
      (transcriptChars ?? 0) > 0;

  /// The size of the tool rounds for the replay budget.
  int get transcriptSize => transcript != null && transcript!.isNotEmpty
      ? jsonEncode(transcript).length
      : transcriptChars ?? 0;

  /// The names of the skills whose bodies the [transcript] carries.
  List<String> get transcriptSkillNames {
    if (transcript == null || transcript!.isEmpty) {
      return List<String>.of(transcriptSkills ?? const <String>[]);
    }
    final names = <String>[];
    final pattern = RegExp(r'<skill_content name="([^"]+)">');
    for (final entry in transcript ?? const <Map<String, dynamic>>[]) {
      final content = entry['content'];
      if (entry['role'] != 'user' || content is! String) continue;
      for (final m in pattern.allMatches(content)) {
        if (!names.contains(m.group(1)!)) names.add(m.group(1)!);
      }
    }
    return names;
  }

  String encode() => jsonEncode(<String, dynamic>{
    'v': 1,
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
    if (state != null) 'state': state!.toJson(),
    'stateDiff': ?stateDiff,
    if (notes.isNotEmpty) 'notes': notes,
    if (skills.isNotEmpty)
      'skills': [
        for (final s in skills)
          <String, String>{'name': s.name, if (!s.inTranscript) 'body': s.body},
      ],
    'sent': ?sent,
    if (mcpLoaded.isNotEmpty) 'mcpLoaded': mcpLoaded,
    if (transcript != null && transcript!.isNotEmpty) 'transcript': transcript,
    if ((transcript == null || transcript!.isEmpty) &&
        (transcriptChars ?? 0) > 0) ...{
      'transcriptChars': transcriptChars,
      if (transcriptSkills != null && transcriptSkills!.isNotEmpty)
        'transcriptSkills': transcriptSkills,
    },
  });

  /// Bounds what a turn stores, without changing what it replays:
  /// - a transcript over [kTranscriptBudgetChars] is never replayed (the
  ///   replay budget always drops it), so only its size and skill names
  ///   are kept;
  /// - a skill body that the kept transcript carries word for word is not
  ///   stored a second time.
  void compactForStorage() {
    final rounds = transcript;
    if (rounds == null || rounds.isEmpty) return;
    final size = jsonEncode(rounds).length;
    if (size > kTranscriptBudgetChars) {
      transcriptSkills = transcriptSkillNames;
      transcriptChars = size;
      transcript = null;
      return;
    }
    for (var i = 0; i < skills.length; i++) {
      final skill = skills[i];
      if (skill.inTranscript) continue;
      if (skillBodyFromTranscript(rounds, skill.name) == skill.body.trim()) {
        skills[i] = SkillContent(
          skill.name,
          skill.body.trim(),
          inTranscript: true,
        );
      }
    }
  }

  /// Null for a missing or unreadable value: an old message, or one from a
  /// newer format, is sent as a plain message.
  static TurnPromptContext? decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['v'] != 1) return null;
      final notes = decoded['notes'];
      final skills = decoded['skills'];
      final transcript = decoded['transcript'] is List
          ? [
              for (final e in decoded['transcript'] as List)
                if (e is Map) Map<String, dynamic>.from(e),
            ]
          : null;
      SkillContent? skillOf(Object? s) {
        if (s is! Map || s['name'] is! String) return null;
        final name = s['name'] as String;
        if (s['body'] is String) return SkillContent(name, s['body'] as String);
        // Stored without its body: the transcript carries it.
        final body = transcript == null
            ? null
            : skillBodyFromTranscript(transcript, name);
        return body == null
            ? null
            : SkillContent(name, body, inTranscript: true);
      }

      final transcriptSkills = decoded['transcriptSkills'];
      final mcpLoaded = decoded['mcpLoaded'];
      return TurnPromptContext(
        snapshot: PromptState.fromJson(decoded['snapshot']),
        state: PromptState.fromJson(decoded['state']),
        notes: notes is List ? notes.map((e) => e.toString()).toList() : null,
        skills: skills is List ? [...skills.map(skillOf).nonNulls] : null,
        sent: decoded['sent'] is String ? decoded['sent'] as String : null,
        transcript: transcript,
        stateDiff: decoded['stateDiff'] is Map
            ? Map<String, dynamic>.from(decoded['stateDiff'] as Map)
            : null,
        transcriptChars: decoded['transcriptChars'] is int
            ? decoded['transcriptChars'] as int
            : null,
        transcriptSkills: transcriptSkills is List
            ? transcriptSkills.map((e) => e.toString()).toList()
            : null,
        mcpLoaded: mcpLoaded is List
            ? mcpLoaded.map((e) => e.toString()).toList()
            : null,
      );
    } catch (_) {
      return null;
    }
  }
}

/// The prompt context that a built history carries: the chat's snapshot and
/// the state after every stored note. Attached to the history list itself
/// (an [Expando], so nothing extra goes over the wire) by
/// `ChatHistoryBuilder.build` and read by the tool loop's `createSession`.
class HistoryPromptContext {
  const HistoryPromptContext({
    this.snapshot,
    this.effective,
    this.toolHistory = true,
    this.loadedMcpTools = const <String>[],
  });

  /// The state the system prompt is built from: the chat's first snapshot,
  /// or after a compaction that rebuilds it, the state reached at the
  /// summary (`CompactionRecord.rebuildSystem`).
  final PromptState? snapshot;
  final PromptState? effective;

  /// On-demand MCP tools the chat loaded, in load order, without repeats.
  final List<String> loadedMcpTools;

  /// Whether this history replays earlier turns' tool rounds. A chat that
  /// takes its snapshot now stores it ([PromptState.toolHistory]).
  final bool toolHistory;

  static final Expando<HistoryPromptContext> _byHistory =
      Expando<HistoryPromptContext>('HistoryPromptContext');

  static HistoryPromptContext? of(List<Map<String, dynamic>> history) =>
      _byHistory[history];

  static void attach(
    List<Map<String, dynamic>> history,
    HistoryPromptContext context,
  ) {
    _byHistory[history] = context;
  }
}

/// The `modelContext` of user messages whose turn is still in memory only,
/// keyed by the message's `sentAt` (unique to the microsecond). The chat
/// save reads it (`ChatStorageService`) and stores it on the message; the
/// history builder reads it for a message whose map has not been saved and
/// reloaded yet.
class PromptContextLedger {
  PromptContextLedger._();

  static const int _cap = 256;
  static final Map<String, String> _bySentAt = <String, String>{};

  /// Records the context of the turn that sends the user message stamped
  /// [sentAt]. An empty context is recorded too: it says "this message has
  /// no context any more" and hides a stale stored one (a resend).
  static void put(String? sentAt, TurnPromptContext context) {
    final key = sentAt?.trim() ?? '';
    if (key.isEmpty) return;
    _bySentAt.remove(key);
    _bySentAt[key] = context.isEmpty ? '' : context.encode();
    while (_bySentAt.length > _cap) {
      _bySentAt.remove(_bySentAt.keys.first);
    }
  }

  /// The `modelContext` of [message]: the one this app session recorded for
  /// it (it wins: a resend replaces the stored one), else the stored one.
  /// Null when there is none.
  static String? contextOf(Map<String, dynamic> message) {
    final key = message['sentAt']?.toString().trim() ?? '';
    if (key.isNotEmpty && _bySentAt.containsKey(key)) {
      final recorded = _bySentAt[key]!;
      return recorded.isEmpty ? null : recorded;
    }
    final stored = message['modelContext'];
    if (stored is String && stored.isNotEmpty) return stored;
    return null;
  }

  /// The `modelContext` to store on [message]: [contextOf], with the
  /// turn's sent text dropped when it equals the display text, and each
  /// document body in it replaced by a marker that points into the
  /// message's `attachments` (the bodies are stored there already).
  /// Large tool rounds and skill bodies are bounded
  /// ([TurnPromptContext.compactForStorage]).
  static String? storedContextOf(Map<String, dynamic> message) {
    final raw = contextOf(message);
    final context = TurnPromptContext.decode(raw);
    if (context == null) return raw;
    if (context.sent != null) {
      final display = message['text']?.toString().trim() ?? '';
      if (context.sent!.trim() == display) {
        context.sent = null;
      } else {
        context.sent = compactDocBodies(
          context.sent!,
          documentBodies(message['attachments']?.toString()),
        );
      }
    }
    context.compactForStorage();
    return context.isEmpty ? null : context.encode();
  }

  static void clearForTesting() => _bySentAt.clear();
}

// ─── Document bodies in the sent text ───────────────────────────────────

/// Start and end of a document-body marker in a stored sent text. Private
/// use code points: they never come from a keyboard or a converted file.
const String kDocBodyMarkerStart = '\u{E000}doc:';
const String kDocBodyMarkerEnd = '\u{E001}';

/// The markdown bodies of a message's document attachments, in order.
List<String> documentBodies(String? attachmentsJson) {
  if (attachmentsJson == null || attachmentsJson.trim().isEmpty) {
    return const <String>[];
  }
  try {
    final decoded = jsonDecode(attachmentsJson);
    if (decoded is! List) return const <String>[];
    return [
      for (final entry in decoded)
        if (entry is Map &&
            entry['markdownContent'] is String &&
            (entry['markdownContent'] as String).isNotEmpty)
          entry['markdownContent'] as String,
    ];
  } catch (_) {
    return const <String>[];
  }
}

/// [sent] with each of [bodies] (first occurrence) replaced by a marker.
/// Unchanged when the text already holds a marker character.
String compactDocBodies(String sent, List<String> bodies) {
  if (sent.contains('\u{E000}') || sent.contains('\u{E001}')) return sent;
  var out = sent;
  for (var i = 0; i < bodies.length; i++) {
    final at = out.indexOf(bodies[i]);
    if (at < 0) continue;
    out = out.replaceRange(
      at,
      at + bodies[i].length,
      '$kDocBodyMarkerStart$i$kDocBodyMarkerEnd',
    );
  }
  return out;
}

/// The inverse of [compactDocBodies].
String expandDocBodies(String sent, List<String> bodies) {
  if (!sent.contains(kDocBodyMarkerStart)) return sent;
  return sent.replaceAllMapped(
    RegExp('\u{E000}doc:(\\d+)\u{E001}', unicode: true),
    (m) {
      final i = int.parse(m.group(1)!);
      return i < bodies.length ? bodies[i] : m.group(0)!;
    },
  );
}

// ─── Tool results ────────────────────────────────────────────────────────

/// Code points of a tool result's head that the model sees.
const int kToolResultHeadCodePoints = 4096;

/// Code points of a tool result's tail that the model sees.
const int kToolResultTailCodePoints = 1024;

/// Put between head and tail of a cut tool result.
const String kToolResultPrunedMarker =
    '\n\n[... tool result middle pruned ...]\n\n';

/// Caps a tool result for the model: head + marker + tail, counted in code
/// points (runes), so a cut never splits a surrogate pair. Applied ONCE, when
/// the result first goes into the history; the capped text is what is stored
/// and re-sent on every later pass, so a result never changes after it was
/// sent. Idempotent: a capped result is short enough to come back unchanged.
/// The api_server must use the same numbers (`chat/tool_history.py`).
String capToolResultForModel(
  String content, {
  int head = kToolResultHeadCodePoints,
  int tail = kToolResultTailCodePoints,
}) {
  final runes = content.runes;
  final length = runes.length;
  final markerRunes = kToolResultPrunedMarker.runes.length;
  if (length <= head + tail + markerRunes) return content;
  final list = runes.toList(growable: false);
  return String.fromCharCodes(list.sublist(0, head)) +
      kToolResultPrunedMarker +
      String.fromCharCodes(list.sublist(length - tail));
}

// ─── Request metadata ────────────────────────────────────────────────────

/// First 16 hex digits of the SHA-256 of [chatId]. Never the id itself, and
/// never anything about the user.
String chatIdHash(String chatId) =>
    sha256.convert(utf8.encode(chatId)).toString().substring(0, 16);

/// The `x_chuk` object of a chat request. The server reads it for its own
/// bookkeeping (cache affinity, logs, the user's local time) and strips it
/// before the upstream call. [timeZone] is the device's IANA zone when it
/// is known, [utcOffsetMinutes] the device's offset now; neither is part of
/// the prompt, so they never touch the prompt cache.
Map<String, dynamic> xChukMetadata({
  required String purpose,
  String? chatId,
  int? pass,
  String? timeZone,
  int? utcOffsetMinutes,
}) => <String, dynamic>{
  'purpose': purpose,
  if (chatId != null && chatId.isNotEmpty) 'chat_hash': chatIdHash(chatId),
  'pass': ?pass,
  if (timeZone != null && timeZone.isNotEmpty) 'tz': timeZone,
  'tz_offset_min': ?utcOffsetMinutes,
};

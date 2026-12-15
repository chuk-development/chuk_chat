// lib/features/agents/activity/agent_activity_model.dart
//
// Turns a round's tool calls into the lines an activity timeline shows:
// one line per step, in the order they happened, each carrying the pages
// it pulled in. Pure functions — the widget only renders what this
// produces, so the wording and the source extraction are testable on
// their own.

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/agents/thread/agents_tool_row_info.dart';
import 'package:chuk_chat/features/agents/activity/tool_activity_category.dart';

/// What a timeline line represents. Drives the icon and the wording.
enum AgentActivityKind {
  /// A search: web, chats, files.
  search,

  /// Fetching or reading one page.
  page,

  /// A thought the model recorded before acting.
  thinking,

  /// Anything else the model called.
  other,
}

/// A page a step pulled in, shown as a chip under that step.
class AgentActivitySource {
  const AgentActivitySource({
    required this.url,
    required this.host,
    required this.title,
  });

  final String url;
  final String host;
  final String title;
}

/// One line in the timeline.
class AgentActivityEntry {
  const AgentActivityEntry({
    required this.kind,
    required this.label,
    this.detail,
    this.children = const <AgentActivityEntry>[],
    this.hasError = false,
    this.toolCall,
    this.sources = const <AgentActivitySource>[],
    this.body,
    this.diffLabel,
  });

  /// A group of consecutive tool steps, drawn as ONE row ("Searched the
  /// web and read pages") that opens onto [children]. The title is not
  /// stored: it depends on whether the calls still run, so the timeline
  /// asks [groupCalls] when it draws.
  const AgentActivityEntry.group(List<AgentActivityEntry> steps)
    : kind = AgentActivityKind.other,
      label = '',
      detail = null,
      children = steps,
      hasError = false,
      toolCall = null,
      sources = const <AgentActivitySource>[],
      body = null,
      diffLabel = null;

  final AgentActivityKind kind;

  /// Leading text, e.g. `Searched web for` or `Ran 4 searches`.
  final String label;

  /// The subject, rendered in a monospace face: a query or a URL.
  final String? detail;

  /// Steps folded under a group header.
  final List<AgentActivityEntry> children;

  /// Whether any step behind this line failed.
  final bool hasError;

  /// The call this line stands for, so a reader can open its arguments and
  /// result. Null on group headers and on thinking notes — those summarise
  /// several calls or none.
  final ToolCall? toolCall;

  /// Pages this step brought in. Rendered as chips under the line, the
  /// way a reader checks where an answer came from without opening the
  /// raw result.
  final List<AgentActivitySource> sources;

  /// The whole of what the model wrote, when the line is only its first
  /// sentence. A reader can open it; the line stays short either way.
  final String? body;

  /// `+12 -3` for a host edit (`edit_file` / `apply_patch`), from the counts
  /// kept on the call ([toolCallDiffLabel]). Null for every other step.
  final String? diffLabel;

  bool get isGroup => children.isNotEmpty;

  /// The calls behind a group row, in order.
  List<ToolCall> get groupCalls => <ToolCall>[
    for (final AgentActivityEntry child in children)
      if (child.toolCall != null) child.toolCall!,
  ];

  /// Whether this line, or any step behind it, failed.
  bool get anyError => hasError || children.any((c) => c.anyError);

  bool get hasBody => (body?.trim().isNotEmpty ?? false);
}

/// Argument keys that hold the thing a tool acted on, in priority order.
const List<String> _subjectKeys = <String>[
  'query',
  'q',
  'search_query',
  'searchQuery',
  'url',
  'link',
  'page',
  'path',
  'prompt',
  // The host's own tools (Agents): a shell command, a mail's subject, the
  // file a step wrote. Without them every host step read "Ran bash" with
  // nothing after it, which tells the reader nothing to check.
  'command',
  'cmd',
  'subject',
  'title',
  'file',
  'filename',
];

/// Longest subject shown before it is cut with an ellipsis.
const int _maxDetailChars = 96;

/// Longest thinking line shown.
const int _maxThinkingChars = 120;

AgentActivityKind _kindOf(ToolCall call) => _kindOfName(call.name);

AgentActivityKind _kindOfName(String rawName) {
  final name = rawName.toLowerCase();
  if (name.contains('search') || name.contains('find')) {
    return AgentActivityKind.search;
  }
  if (name.contains('fetch') ||
      name.contains('open') ||
      name.contains('browse') ||
      name.contains('scrape') ||
      name.contains('url') ||
      name.contains('page')) {
    return AgentActivityKind.page;
  }
  return AgentActivityKind.other;
}

String? _subjectOf(ToolCall call) {
  for (final key in _subjectKeys) {
    final value = call.arguments[key];
    if (value is String && value.trim().isNotEmpty) {
      return _clip(value.trim(), _maxDetailChars);
    }
  }
  return null;
}

/// Longest one-line result shown under a step.
const int _maxResultChars = 140;

/// One line that says what a finished call returned, for the step's second
/// line: the first non-empty line of its result, clipped. Null while the
/// call runs, and for a call with no result.
///
/// A search or a page already shows what it found as source chips, so it
/// gets none: the chips are the summary.
String? toolResultSummary(ToolCall call) {
  if (call.status == ToolCallStatus.running ||
      call.status == ToolCallStatus.pending) {
    return null;
  }
  final kind = _kindOf(call);
  if (kind == AgentActivityKind.search || kind == AgentActivityKind.page) {
    return null;
  }
  final result = call.result;
  if (result == null) return null;
  for (final line in result.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) return _clip(trimmed, _maxResultChars);
  }
  return null;
}

String _clip(String value, int max) {
  if (value.length <= max) return value;
  return '${value.substring(0, max - 1).trimRight()}…';
}

/// Strip the scheme and any `www.` so a URL reads as a place, not a link.
String _shortenUrl(String url) {
  var short = url.replaceFirst(RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://'), '');
  short = short.replaceFirst(RegExp(r'^www\.'), '');
  return _clip(short, _maxDetailChars);
}

/// Human wording for a tool name: `generate_image` → `generate image`.
String _humanizeToolName(String name) {
  final spaced = name.replaceAll('_', ' ').replaceAll('.', ' ').trim();
  return spaced.isEmpty ? 'tool' : spaced;
}

/// Present-tense name for what a running turn is doing RIGHT NOW, so the
/// timeline header can say "Searching the web" instead of a generic "Working".
/// Reads the tool the model is currently waiting on — the most recent call
/// that is still running or pending — and returns null when nothing is in
/// flight (the header then falls back to the stream phase / "Working").
String? runningActivityLabel(List<ToolCall> calls, [AppLocalizations? l10n]) {
  ToolCall? current;
  for (final call in calls) {
    if (call.status == ToolCallStatus.running ||
        call.status == ToolCallStatus.pending) {
      current = call; // last in-flight call wins → the most recent one
    }
  }
  if (current == null) return null;
  return toolActivityLabel(current.name, l10n);
}

/// Present-tense phrase for a running tool called [name], localised when
/// [l10n] is given (English otherwise).
String toolActivityLabel(String name, [AppLocalizations? l10n]) {
  switch (_kindOfName(name)) {
    case AgentActivityKind.search:
      // The search kind also covers chat / file search, not only the web —
      // only web_search is "the web"; anything else gets a neutral verb.
      return name == 'web_search'
          ? (l10n?.agentsToolSearchingWeb ?? 'Searching the web')
          : (l10n?.agentsToolSearching ?? 'Searching');
    case AgentActivityKind.page:
      return l10n?.agentsToolReadingPage ?? 'Reading a page';
    case AgentActivityKind.thinking:
    case AgentActivityKind.other:
      return knownToolActivityLabel(name, l10n) ??
          (l10n?.agentsToolRunning(_humanizeToolName(name)) ??
              'Running ${_humanizeToolName(name)}');
  }
}

/// The natural verb for a tool this app knows by name, or null. Known tools
/// get a phrase ("Running a command"); the caller picks the fallback for the
/// rest.
String? knownToolActivityLabel(String name, [AppLocalizations? l10n]) {
  switch (name) {
    case 'web_search':
      return l10n?.agentsToolSearchingWeb ?? 'Searching the web';
    case 'typst_compile':
      return l10n?.agentsToolCompiling ?? 'Compiling document';
    case 'generate_image':
      return l10n?.agentsToolGeneratingImage ?? 'Generating image';
    case 'bash':
      return l10n?.agentsToolRunningCommand ?? 'Running a command';
    // The Agents host hands files over with this tool.
    case 'send_file_to_user':
      return l10n?.agentsToolSendingFile ?? 'Sending a file';
    default:
      return null;
  }
}

AgentActivityEntry _entryFor(ToolCall call) {
  final kind = _kindOf(call);
  final subject = _subjectOf(call);
  final hasError = call.status == ToolCallStatus.error;

  switch (kind) {
    case AgentActivityKind.search:
      return AgentActivityEntry(
        kind: kind,
        label: hasError ? 'Search failed' : 'Searched',
        detail: subject,
        hasError: hasError,
        toolCall: call,
        sources: extractSourcesFor(call),
      );
    case AgentActivityKind.page:
      return AgentActivityEntry(
        kind: kind,
        label: hasError ? 'Could not open page' : 'Opened page',
        detail: subject == null ? null : _shortenUrl(subject),
        hasError: hasError,
        toolCall: call,
        sources: extractSourcesFor(call),
      );
    case AgentActivityKind.thinking:
    case AgentActivityKind.other:
      // A host call the model labelled itself ("Run the unit tests") reads
      // as that label; the raw command stays in the opened arguments.
      final String? description = toolCallDescription(call);
      if (description != null) {
        return AgentActivityEntry(
          kind: AgentActivityKind.other,
          label: _clip(
            hasError ? 'Failed: $description' : description,
            _maxDetailChars,
          ),
          hasError: hasError,
          toolCall: call,
          sources: extractSourcesFor(call),
          diffLabel: toolCallDiffLabel(call),
        );
      }
      return AgentActivityEntry(
        kind: AgentActivityKind.other,
        diffLabel: toolCallDiffLabel(call),
        label: hasError
            ? 'Failed: ${_humanizeToolName(call.name)}'
            : 'Ran ${_humanizeToolName(call.name)}',
        detail: subject,
        hasError: hasError,
        toolCall: call,
        sources: extractSourcesFor(call),
      );
  }
}

/// One thing that happened in a round, in the order it happened: either a
/// tool call or a stretch of reasoning between calls.
class AgentActivityStep {
  const AgentActivityStep.reasoning(String text)
    : reasoning = text,
      toolCall = null;
  const AgentActivityStep.tool(ToolCall call)
    : toolCall = call,
      reasoning = null;

  final String? reasoning;
  final ToolCall? toolCall;
}

/// The line and the body for one stretch of reasoning.
///
/// The line is the first sentence, clipped; the body is the whole of it —
/// but ONLY when there is more to read than the line already shows. A model
/// that thought one short sentence used to have it printed twice: once as
/// the line, and again underneath as the "opened" body.
AgentActivityEntry reasoningEntry(String text) {
  final trimmed = text.trim();
  final label = _clip(_firstSentence(trimmed), _maxThinkingChars);
  return AgentActivityEntry(
    kind: AgentActivityKind.thinking,
    label: label,
    body: label == trimmed ? null : trimmed,
  );
}

/// Build the timeline lines for an ordered mix of reasoning and calls.
///
/// This is the general form: reasoning recorded between two calls keeps
/// its place, and it breaks a run of same-kind calls so the note stays
/// next to the step it belongs to.
List<AgentActivityEntry> buildAgentActivityEntriesFromSteps(
  List<AgentActivityStep> steps,
) {
  final entries = <AgentActivityEntry>[];
  final pendingCalls = <ToolCall>[];

  void flushCalls() {
    if (pendingCalls.isEmpty) return;
    // The steps already carry the round's thinking as its own entry. Left
    // on, the calls would repeat it and every note would appear twice.
    entries.addAll(
      buildAgentActivityEntries(
        List<ToolCall>.of(pendingCalls),
        includeRoundThinking: false,
      ),
    );
    pendingCalls.clear();
  }

  for (final step in steps) {
    final reasoning = step.reasoning?.trim();
    if (reasoning != null && reasoning.isNotEmpty) {
      flushCalls();
      entries.add(reasoningEntry(reasoning));
      continue;
    }

    final call = step.toolCall;
    if (call != null) pendingCalls.add(call);
  }

  flushCalls();
  return entries;
}

/// Build the timeline lines for [calls].
///
/// One line per call, in the order the model made them — a run of eight
/// searches reads as eight searches, each with its own query and its own
/// sources. A `roundThinking` note is emitted as its own line before the
/// call that carries it, because that is when the model wrote it.
List<AgentActivityEntry> buildAgentActivityEntries(
  List<ToolCall> calls, {
  bool includeRoundThinking = true,
}) {
  final entries = <AgentActivityEntry>[];

  for (final call in calls) {
    final thinking = includeRoundThinking ? call.roundThinking?.trim() : null;
    if (thinking != null && thinking.isNotEmpty) {
      entries.add(reasoningEntry(thinking));
    }
    entries.add(_entryFor(call));
  }

  return entries;
}

/// Fold every run of two or more consecutive tool steps into one group row.
///
/// A thinking note breaks a run, so it stays next to the step it explains.
/// A single step stays a plain line: one call reads better with its own
/// query than behind a title. Changing tool category does NOT break a run;
/// the group title names up to three categories instead (see
/// `tool_activity_category.dart`).
List<AgentActivityEntry> groupAgentActivityEntries(
  List<AgentActivityEntry> entries,
) {
  final List<AgentActivityEntry> out = <AgentActivityEntry>[];
  final List<AgentActivityEntry> run = <AgentActivityEntry>[];

  void flush() {
    if (run.length >= 2) {
      out.add(AgentActivityEntry.group(List<AgentActivityEntry>.of(run)));
    } else {
      out.addAll(run);
    }
    run.clear();
  }

  for (final AgentActivityEntry entry in entries) {
    if (entry.toolCall != null && !entry.isGroup) {
      run.add(entry);
    } else {
      flush();
      out.add(entry);
    }
  }
  flush();
  return out;
}

/// Most source chips shown under one step.
const int maxSourcesPerStep = 8;

/// Whether a call of the tool [name] pulls pages from the web, so the links
/// in its result are sources the model looked up.
///
/// Every other tool gets no chips. Their results can hold links the model
/// never looked at: `notes` echoes the whole Memory text, so a link the user
/// once saved there showed up as a "source" on every memory edit.
bool toolFetchesWebPages(String name) {
  final ToolActivityCategory category = toolActivityCategoryOf(name);
  if (category == ToolActivityCategory.webSearch ||
      category == ToolActivityCategory.webFetch) {
    return true;
  }
  return name == 'search_places' || name == 'search_restaurants';
}

/// The pages a call pulled in.
///
/// `web_search` results list numbered titles with an indented URL under
/// each; `web_crawl` fetches the one URL it was given. The other web tools
/// ([toolFetchesWebPages]) give the URLs in their result text. Tools that do
/// not fetch pages give none.
List<AgentActivitySource> extractSourcesFor(ToolCall call) {
  final result = call.result;
  if (result == null || result.isEmpty) return const <AgentActivitySource>[];
  if (!toolFetchesWebPages(call.name)) return const <AgentActivitySource>[];

  final sources = <AgentActivitySource>[];
  final seen = <String>{};

  void add(String url, String? title) {
    final trimmed = url.trim().replaceAll(RegExp(r'[),.]+$'), '');
    if (trimmed.isEmpty || !seen.add(trimmed)) return;
    if (sources.length >= maxSourcesPerStep) return;
    final host = Uri.tryParse(trimmed)?.host ?? trimmed;
    sources.add(
      AgentActivitySource(
        url: trimmed,
        host: host.replaceFirst(RegExp(r'^www\.'), ''),
        title: (title != null && title.trim().isNotEmpty) ? title.trim() : host,
      ),
    );
  }

  if (call.name == 'web_crawl') {
    final url = call.arguments['url'];
    if (url is String && url.isNotEmpty) {
      add(
        url,
        result.split('\n').first.replaceFirst(RegExp(r'^Content from\s+'), ''),
      );
    }
    return List<AgentActivitySource>.unmodifiable(sources);
  }

  final titles = RegExp(
    r'^\d+\.\s+(.+)$',
    multiLine: true,
  ).allMatches(result).map((m) => m.group(1)!).toList(growable: false);
  final urls = RegExp(
    r'^\s+(https?://\S+)',
    multiLine: true,
  ).allMatches(result).map((m) => m.group(1)!).toList(growable: false);

  if (urls.isNotEmpty) {
    for (int i = 0; i < urls.length; i++) {
      add(urls[i], i < titles.length ? titles[i] : null);
    }
    return List<AgentActivitySource>.unmodifiable(sources);
  }

  for (final match in RegExp(r'https?://\S+').allMatches(result)) {
    add(match.group(0)!, null);
  }
  return List<AgentActivitySource>.unmodifiable(sources);
}

/// First sentence of [text], or the whole string when it has no break.
String _firstSentence(String text) {
  final match = RegExp(r'[.!?](\s|$)').firstMatch(text);
  if (match == null) return text.trim();
  return text.substring(0, match.start + 1).trim();
}

/// Total wall time of a round: first start to last completion.
///
/// While calls are still running the end is [now], so the label counts up.
/// Returns null when [calls] is empty.
Duration? agentActivityDuration(
  List<ToolCall> calls, {
  required DateTime now,
  bool running = false,
}) {
  if (calls.isEmpty) return null;

  DateTime? start;
  DateTime? end;
  var stillRunning = false;

  for (final call in calls) {
    if (start == null || call.startedAt.isBefore(start)) {
      start = call.startedAt;
    }
    final completed = call.completedAt;
    if (completed == null) {
      stillRunning = true;
    } else if (end == null || completed.isAfter(end)) {
      end = completed;
    }
  }

  if (start == null) return null;
  // While the round runs the clock runs with it, even between calls: the
  // model thinking after its last tool is still time the reader waits.
  final stop = running || stillRunning || end == null ? now : end;
  final elapsed = stop.difference(start);
  return elapsed.isNegative ? Duration.zero : elapsed;
}

/// Compact duration wording: `4s`, `1m 3s`, `2h 5m`.
/// Live elapsed label for a RUNNING turn. Whole seconds only, ticking up once
/// a second — no decimals. Above a minute it reads the same as the settled
/// label. The settled value also keeps whole seconds.
String formatAgentDurationLive(Duration duration) {
  if (duration.inSeconds < 60) {
    return '${duration.inSeconds}s';
  }
  return formatAgentDuration(duration);
}

String formatAgentDuration(Duration duration) {
  final totalSeconds = duration.inSeconds;
  // Under a second still gets a number rather than a bare "0s": a fast turn
  // took a real amount of time and the reader asked to see it.
  if (totalSeconds < 1) {
    return '${(duration.inMilliseconds / 1000).toStringAsFixed(1)}s';
  }
  if (totalSeconds < 60) return '${totalSeconds}s';

  if (duration.inMinutes < 60) {
    final seconds = totalSeconds % 60;
    return seconds == 0
        ? '${duration.inMinutes}m'
        : '${duration.inMinutes}m ${seconds}s';
  }

  final minutes = duration.inMinutes % 60;
  return minutes == 0
      ? '${duration.inHours}h'
      : '${duration.inHours}h ${minutes}m';
}

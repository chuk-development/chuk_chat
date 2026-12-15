import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:chuk_chat/features/artifacts/services/artifact_tag_parser.dart';

const String toolCallStart = '<tool_call>';
const String toolCallEnd = '</tool_call>';

final RegExp _xmlToolCallBlockPattern = RegExp(
  r'<tool_call>[\s\S]*?</tool_call>',
  caseSensitive: false,
);
final RegExp _xmlDirectToolTagBlockPattern = RegExp(
  r'<([a-zA-Z][a-zA-Z0-9_]*_[a-zA-Z0-9_]+)>\s*([\s\S]*?)\s*</\1>',
  caseSensitive: false,
);
final RegExp _xmlToolCallStartPattern = RegExp(
  r'<tool_call>',
  caseSensitive: false,
);
// Kimi-style structured tool-call section tokens, e.g.
// `<|tool_calls_section_begin|>` / `<|tool_call_begin|>`. Matched from the
// opener so an incomplete token mid-stream still signals a tool round.
final RegExp _kimiToolCallStartPattern = RegExp(
  r'<\|tool_calls?(?:_section)?_begin',
  caseSensitive: false,
);
// The app prepends a `<previous_tool_results>…</previous_tool_results>` block
// to the assistant `content` it feeds back to the model (see
// tool_history_formatter.dart). The model sees its own prior turns starting
// with that tag and sometimes echoes it verbatim into its visible output —
// occasionally with a doubled `<<` opener, and occasionally fabricating a
// fake tool result in place of a real call. Strip the echoed block (and any
// mid-stream opener) so it never renders as raw protocol text. `<+` tolerates
// the doubled opener; the close tag is matched leniently too.
final RegExp _previousToolResultsBlockPattern = RegExp(
  r'<+\s*previous_tool_results\s*>[\s\S]*?<\s*/\s*previous_tool_results\s*>',
  caseSensitive: false,
);
final RegExp _previousToolResultsStartPattern = RegExp(
  r'<+\s*previous_tool_results\b',
  caseSensitive: false,
);
// ---------------------------------------------------------------------------
// Foreign tool-call protocols.
//
// This app speaks exactly one wire format: `<tool_call>{json}</tool_call>`.
// Providers do not agree on how a model's native tool call is serialised into
// the text stream, so the same model behaves differently per provider — one
// passes the native tokens straight through, another rewrites them, a third
// emits an entirely different XML dialect. Anything we neither parse nor
// recognise used to render verbatim in the chat.
//
// These patterns are deliberately DETECTION-ONLY: the payload is removed from
// the visible text and `hasToolCallStartMarker` reports a tool round, which
// makes the malformed-protocol recovery in ToolCallHandler re-prompt for the
// canonical form. Guessing at the arguments and executing them would be worse
// than asking the model again.
//
// Every match is ignored inside fenced/inline code so a conversation *about*
// these formats is never mangled.

// Tag names of the dialects seen in the wild. The `s?` covers singular and
// plural (`<tool_call>` vs `<tool_calls>`).
const String _foreignToolTagNames =
    r'(?:tool_calls?|toolcalls?|function_calls?|invoke)';

// Optional `minimax:` style prefix, on the opener and independently on the
// closer — emitters are usually symmetric, but nothing guarantees it.
const String _foreignToolTagNamespace = r'(?:[a-zA-Z][a-zA-Z0-9_.-]*\s*:\s*)?';

// Keeps the bare, un-namespaced `<tool_call>` out of the foreign matcher —
// that is this app's own canonical format, handled by the patterns above.
// `<minimax:tool_call>` and `<tool_calls>` are unaffected.
const String _notCanonicalToolCallTag = r'(?!tool_call\b)(?!toolcall\b)';

// `<tool_calls>`, `<minimax:tool_call>`, `<function_call>`, `<invoke …>` …
// with the matching close tag. Group 1 is the bare tag name, so the closer
// matches with or without a namespace.
final RegExp _foreignToolProtocolBlockPattern = RegExp(
  '<\\s*$_notCanonicalToolCallTag$_foreignToolTagNamespace'
  '($_foreignToolTagNames)\\b[^>]*>'
  r'[\s\S]*?'
  '<\\s*/\\s*$_foreignToolTagNamespace\\1\\s*>',
  caseSensitive: false,
);

// `<invoke name="x">…</invoke>` with `<parameter name="k">v</parameter>`
// children — MiniMax-M2's documented native format, usually wrapped in
// `<minimax:tool_call>`. Unlike the dialects above this one is unambiguous, so
// it is parsed into real calls instead of triggering a re-prompt.
//
// Known limit (vllm-project/vllm#44060): a `</parameter>` sequence inside an
// argument value truncates that value, because the closer is matched
// non-greedily. The format has no escaping for it.
final RegExp _invokeToolCallPattern = RegExp(
  '<\\s*$_foreignToolTagNamespace'
  // `\b` before `name`: without it the non-greedy scan happily matches the
  // tail of an unrelated attribute such as `displayname="…"` and captures the
  // wrong tool name — which would then be executed.
  r'''invoke\b[^>]*?\bname\s*=\s*["']([^"']+)["'][^>]*>'''
  r'([\s\S]*?)'
  '<\\s*/\\s*$_foreignToolTagNamespace'
  r'invoke\s*>',
  caseSensitive: false,
);
final RegExp _invokeParameterPattern = RegExp(
  '<\\s*$_foreignToolTagNamespace'
  r'''parameter\b[^>]*?\bname\s*=\s*["']([^"']+)["'][^>]*>'''
  r'([\s\S]*?)'
  '<\\s*/\\s*$_foreignToolTagNamespace'
  r'parameter\s*>',
  caseSensitive: false,
);

// Opener of any of the above, plus provider-specific plain-text markers:
// Mistral `[TOOL_CALLS]`, Llama `<|python_tag|>`, DeepSeek's full-width
// `<｜tool▁calls▁begin｜>` (U+FF5C pipes, U+2581 separators).
/// The one opener in [_foreignToolProtocolStartPattern] without a `<`.
final RegExp _mistralToolCallsMarker = RegExp(
  r'\[TOOL_CALLS\]',
  caseSensitive: false,
);

final RegExp _foreignToolProtocolStartPattern = RegExp(
  '<\\s*$_notCanonicalToolCallTag$_foreignToolTagNamespace'
  '$_foreignToolTagNames\\b'
  r'|\[TOOL_CALLS\]'
  r'|<[|｜]\s*(?:python_tag|tool[▁_ ]?calls?)',
  caseSensitive: false,
);

const Set<String> _knownDirectXmlToolNames = <String>{
  'ask_user',
  'web_search',
  'web_crawl',
  'generate_image',
  'fetch_image',
  'fetch_files',
  'view_chat_images',
  'search_places',
  'search_restaurants',
  'get_route',
  'road_closures',
  'search_chats',
  'google_calendar',
  'random_number',
  'flip_coin',
  'roll_dice',
  'password_generator',
  'uuid_generator',
  'artifact_manager',
  'artifact_schema',
  'update_project',
  'typst_compile',
};

/// Try to parse JSON from a tool call, with repair for common LLM errors:
/// - Missing closing braces: {"name":"x","arguments":{"q":"y"}
/// - Trailing commas: {"name":"x",}
/// - Whitespace / newlines inside the tag
Map<String, dynamic>? tryParseToolJson(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;

  // First try: parse as-is
  try {
    return jsonDecode(s) as Map<String, dynamic>;
  } catch (_) {}

  // Repair: add missing closing braces, ignoring braces inside strings.
  final unclosedBraces = _countUnclosedBracesOutsideStrings(s);
  if (unclosedBraces > 0) {
    s = s + ('}' * unclosedBraces);
    try {
      return jsonDecode(s) as Map<String, dynamic>;
    } catch (_) {}
  }

  // Repair: remove trailing commas before } or ]
  final cleaned = s.replaceAllMapped(
    RegExp(r',\s*([}\]])'),
    (m) => m.group(1)!,
  );
  if (cleaned != s) {
    try {
      return jsonDecode(cleaned) as Map<String, dynamic>;
    } catch (_) {}
  }

  // Give up
  return null;
}

Map<String, dynamic>? _parseLegacyToolCallSyntax(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;

  // Format:
  // <tool_name>web_search</tool_name>
  // <args_query>...</args_query>
  final toolNameTag = RegExp(
    r'<tool_name>\s*([^<]+?)\s*</tool_name>',
    caseSensitive: false,
  ).firstMatch(s);
  if (toolNameTag != null) {
    final name = toolNameTag.group(1)?.trim();
    if (name == null || name.isEmpty) return null;

    final args = <String, dynamic>{};
    final argTagPattern = RegExp(
      r'<args_([a-zA-Z0-9_]+)>\s*([\s\S]*?)\s*</args_\1>',
      caseSensitive: false,
    );
    for (final match in argTagPattern.allMatches(s)) {
      final key = match.group(1)?.trim();
      final value = match.group(2)?.trim();
      if (key != null && key.isNotEmpty && value != null) {
        args[key] = value;
      }
    }

    return {'name': name, 'arguments': args};
  }

  // Format:
  // <tool name="web_search", "arguments": {"query": "..."}>
  final toolTagName = RegExp(
    r'<tool\s+name\s*=\s*"([^"]+)"',
    caseSensitive: false,
  ).firstMatch(s);
  if (toolTagName != null) {
    final name = toolTagName.group(1)?.trim();
    if (name == null || name.isEmpty) return null;

    final args = _extractInlineArgumentsObject(s) ?? <String, dynamic>{};
    return {'name': name, 'arguments': args};
  }

  return null;
}

Map<String, dynamic>? _extractEmbeddedToolJson(String raw) {
  var searchStart = 0;
  while (true) {
    final braceStart = raw.indexOf('{', searchStart);
    if (braceStart == -1) return null;

    final candidate = extractBalancedObject(raw, braceStart);
    if (candidate == null) {
      searchStart = braceStart + 1;
      continue;
    }

    try {
      final parsed = jsonDecode(candidate);
      if (parsed is Map<String, dynamic> && parsed.containsKey('name')) {
        return parsed;
      }
    } catch (_) {}

    searchStart = braceStart + 1;
  }
}

Map<String, dynamic>? _extractInlineArgumentsObject(String s) {
  final markerMatch = RegExp(
    r'''["']arguments["']\s*:\s*''',
    caseSensitive: false,
  ).firstMatch(s);
  if (markerMatch == null) return null;

  final braceStart = s.indexOf('{', markerMatch.end);
  if (braceStart == -1) return null;

  final objectStr = extractBalancedObject(s, braceStart);
  if (objectStr == null) return null;

  try {
    final parsed = jsonDecode(objectStr);
    if (parsed is Map<String, dynamic>) return parsed;
  } catch (_) {}

  return null;
}

/// One object at [startIndex], ignoring braces inside quoted strings.
String? extractBalancedObject(String s, int startIndex, {int? maxLength}) {
  if (startIndex < 0 || startIndex >= s.length || s[startIndex] != '{') {
    return null;
  }

  int depth = 0;
  bool inString = false;
  bool escaped = false;

  for (int i = startIndex; i < s.length; i++) {
    if (maxLength != null && i - startIndex >= maxLength) return null;
    final ch = s[i];

    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }

    if (ch == '"') {
      inString = true;
      continue;
    }

    if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) {
        return s.substring(startIndex, i + 1);
      }
    }
  }

  return null;
}

int _countUnclosedBracesOutsideStrings(String s) {
  int depth = 0;
  bool inString = false;
  bool escaped = false;

  for (int i = 0; i < s.length; i++) {
    final ch = s[i];

    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }

    if (ch == '"') {
      inString = true;
      continue;
    }

    if (ch == '{') {
      depth++;
      continue;
    }

    if (ch == '}') {
      if (depth > 0) {
        depth--;
      }
    }
  }

  return depth;
}

Map<String, dynamic> _coerceStringKeyedMap(dynamic rawArgs) {
  if (rawArgs is Map<String, dynamic>) {
    return rawArgs;
  }
  if (rawArgs is! Map) {
    return <String, dynamic>{};
  }

  final args = <String, dynamic>{};
  try {
    for (final entry in rawArgs.entries) {
      final key = entry.key;
      if (key is String) {
        args[key] = entry.value;
      } else if (key != null) {
        args[key.toString()] = entry.value;
      }
    }
  } catch (_) {
    return <String, dynamic>{};
  }
  return args;
}

/// Returns true when a response has started emitting a tool-call marker,
/// including incomplete blocks during token streaming.
bool hasToolCallStartMarker(String content) {
  if (_isProtocolFree(content)) return false;
  return _xmlToolCallStartPattern.hasMatch(content) ||
      _kimiToolCallStartPattern.hasMatch(content) ||
      _earliestDirectXmlToolStart(content) != -1 ||
      hasForeignToolProtocolMarker(content);
}

/// True when the text carries a tool-call protocol this app does not parse
/// (another provider's dialect). Code spans are excluded, so prose *about*
/// these formats does not count.
bool hasForeignToolProtocolMarker(String content) {
  final codeRanges = _codeSpanRanges(content);
  return _firstMatchOutsideCode(
        _foreignToolProtocolStartPattern,
        content,
        codeRanges,
      ) !=
      null;
}

/// Start/end offsets of fenced blocks and inline code spans.
///
/// An unterminated fence extends to end-of-string: mid-stream, a half-arrived
/// code block must stay protected until its closer shows up.
List<({int start, int end})> _codeSpanRanges(String content) {
  final ranges = <({int start, int end})>[];

  var search = 0;
  while (true) {
    final open = content.indexOf('```', search);
    if (open == -1) break;
    final close = content.indexOf('```', open + 3);
    if (close == -1) {
      ranges.add((start: open, end: content.length));
      // `break`, not `return`: inline spans *before* this still-open fence
      // must be collected too. Mid-stream this is a common state — prose
      // mentioning `<tool_calls>` inline, then a code block still arriving.
      break;
    }
    ranges.add((start: open, end: close + 3));
    search = close + 3;
  }

  for (final match in RegExp(r'`[^`\n]*`').allMatches(content)) {
    if (ranges.any((r) => match.start >= r.start && match.start < r.end)) {
      continue;
    }
    ranges.add((start: match.start, end: match.end));
  }

  return ranges;
}

bool _isInsideCode(int index, List<({int start, int end})> codeRanges) {
  for (final range in codeRanges) {
    if (index >= range.start && index < range.end) return true;
  }
  return false;
}

Match? _firstMatchOutsideCode(
  RegExp pattern,
  String content,
  List<({int start, int end})> codeRanges,
) {
  for (final match in pattern.allMatches(content)) {
    if (!_isInsideCode(match.start, codeRanges)) return match;
  }
  return null;
}

/// Removes foreign tool-call protocol text so it never reaches the user.
///
/// Complete blocks are cut out; with [stripIncomplete] an unterminated opener
/// truncates the rest, exactly like the canonical `<tool_call>` handling.
String _stripForeignToolProtocol(
  String content, {
  required bool stripIncomplete,
}) {
  var cleaned = content;

  // Blocks are removed one at a time: every removal shifts the offsets, so the
  // code-span ranges have to be recomputed against the current string.
  while (true) {
    final match = _firstMatchOutsideCode(
      _foreignToolProtocolBlockPattern,
      cleaned,
      _codeSpanRanges(cleaned),
    );
    if (match == null) break;
    cleaned = cleaned.replaceRange(match.start, match.end, '');
  }

  if (stripIncomplete) {
    final opener = _firstMatchOutsideCode(
      _foreignToolProtocolStartPattern,
      cleaned,
      _codeSpanRanges(cleaned),
    );
    if (opener != null) {
      cleaned = cleaned.substring(0, opener.start);
    }
  }

  return cleaned;
}

/// A Sidekick owns its tools on the host. A chat with tools switched off
/// cannot write a page either. Both can still offer an opt-in code preview.
String replyWithoutArtifactWrites(String text, {bool host = false}) {
  final tags = <ParsedArtifactTag>[];
  final prose = stripToolCallBlocksForDisplay(text, collectArtifacts: tags);
  if (tags.isEmpty) return host || prose.isEmpty ? text : prose;
  return [
    if (prose.isNotEmpty) prose,
    for (final tag in tags) tag.asCodeBlock(),
  ].join('\n\n');
}

/// Removes tool-call XML blocks from user-visible text.
///
/// When [stripIncomplete] is true, incomplete blocks are removed from the
/// first opening marker onward to prevent raw protocol text from flashing in UI
/// while streaming.
String stripToolCallBlocksForDisplay(
  String content, {
  bool stripIncomplete = true,
  List<ParsedArtifactTag>? collectArtifacts,
}) {
  // Every protocol stripped below starts with `<`, except Mistral's
  // `[TOOL_CALLS]` marker. Text with neither (most prose) only gets the final
  // trim. The regex passes cost about 1 ms per 5 KB, and a chat save runs
  // this on the answer that changed (CHAT-226). A streaming answer comes back
  // on every flush: the incremental scan only reads its new characters
  // (CHAT-228, see [_isProtocolFree]).
  if (_isProtocolFree(content)) return content.trim();
  var cleaned = content
      .replaceAll(_xmlToolCallBlockPattern, '')
      .replaceAll(_previousToolResultsBlockPattern, '');
  cleaned = cleaned.replaceAllMapped(_xmlDirectToolTagBlockPattern, (match) {
    final tagName = (match.group(1) ?? '').trim().toLowerCase();
    if (_isKnownDirectXmlToolName(tagName)) {
      return '';
    }
    return match.group(0) ?? '';
  });

  // Also strip inline <artifact> blocks — they are rendered as inline
  // artifact cards (mirroring artifact_manager tool-call output), not as
  // raw text. Only the final answer needs the payloads. Collect them after
  // removing echoed tool results, and never persist quoted code samples.
  if (collectArtifacts != null) {
    final tags = parseArtifactTags(cleaned);
    if (tags.isNotEmpty) {
      final code = _codeSpanRanges(cleaned);
      collectArtifacts.addAll(
        tags.where((tag) => !_isInsideCode(tag.matchStart, code)),
      );
    }
  }
  cleaned = stripArtifactTagsForDisplay(
    cleaned,
    stripIncomplete: stripIncomplete,
  );

  // Deny-by-default: a tool-call dialect we cannot parse is still protocol,
  // never prose. Removing it here keeps it out of the UI; the matching marker
  // in `hasToolCallStartMarker` makes ToolCallHandler re-prompt for the
  // canonical `<tool_call>` form instead of leaving the user an empty turn.
  cleaned = _stripForeignToolProtocol(
    cleaned,
    stripIncomplete: stripIncomplete,
  );

  if (stripIncomplete) {
    // Match the full opening tag (already-streamed) AND any partial open like
    // `<tool_call` mid-stream, so we never flash protocol text in the UI.
    // The tag has no alternate forms in this codebase, so any occurrence of
    // `<tool_call` is always tool protocol — safe to truncate from there.
    final xmlPartialIdx = _earliestCaseInsensitiveIndex(cleaned, '<tool_call');
    if (xmlPartialIdx != -1) {
      cleaned = cleaned.substring(0, xmlPartialIdx);
    }

    final directToolStartIdx = _earliestDirectXmlToolStart(cleaned);
    if (directToolStartIdx != -1) {
      cleaned = cleaned.substring(0, directToolStartIdx);
    }

    // A `<previous_tool_results>` opener with no matching close is an echoed
    // scaffolding tag still streaming in (or one whose close never arrived) —
    // truncate from it so the protocol block never flashes into view.
    final prevResultsStart = _previousToolResultsStartPattern.firstMatch(
      cleaned,
    );
    if (prevResultsStart != null) {
      cleaned = cleaned.substring(0, prevResultsStart.start);
    }

    // Kimi K2.x (Fireworks) emits native tool calls wrapped in special
    // tokens like `<|tool_calls_section_begin|>`. The structured calls are
    // surfaced separately by the v2 multiplex path, but the leading `<` (and
    // sometimes a partial `<|…` token) leaks into the content stream. Strip
    // complete special-token blocks, any trailing partial token, and a bare
    // dangling `<` so it never renders as a stray `<` text block above the
    // tool-call bar.
    // Full-width pipes (U+FF5C) included: DeepSeek writes `<｜tool▁calls▁begin｜>`.
    cleaned = cleaned.replaceAll(RegExp(r'<[|｜][^>]*[|｜]>'), '');
    cleaned = cleaned.replaceFirst(RegExp(r'<[|｜][^>]*$'), '');
    // One or more `<` left dangling at the very end are tag-opener fragments
    // (start of `<tool_call>` / `<|…|>` that were split or server-stripped),
    // never real prose. A multiplex with several tool-call sections can leak
    // more than one — e.g. `…verschlüsselt.\n\n<\n<` — so strip the whole
    // trailing run, not just the last `<`. Mid-text `<` (e.g. "a < b") is
    // preserved because the run must reach end-of-string.
    cleaned = cleaned.replaceFirst(RegExp(r'(?:<\s*)+$'), '');
  }

  // A line consisting solely of `<` characters is never real prose — it is a
  // dangling tag-opener fragment (the leading `<` of a `<|tool_calls_section_…`
  // special token whose remainder the server already stripped). In a multi-pass
  // Kimi stream these land *between* prose blocks, so the end-anchored trailing
  // strip above misses them. Drop such lines unconditionally so they vanish
  // from cached/finalised messages too. Mid-prose `<` (e.g. `a < b`) is kept
  // because the line must begin with `<` to match.
  // Trailing blank lines left by the junk run are swallowed too so the prose
  // on either side rejoins with a single separator rather than a widening gap.
  cleaned = cleaned.replaceAll(
    RegExp(r'^[ \t]*<+[ \t]*\r?$\n?(?:[ \t]*\r?\n)*', multiLine: true),
    '',
  );

  return cleaned.trim();
}

int _earliestCaseInsensitiveIndex(String haystack, String needle) {
  return haystack.toLowerCase().indexOf(needle.toLowerCase());
}

/// Parse ALL tool calls from LLM response content (supports multiple).
/// Includes JSON repair for common LLM mistakes (missing braces, etc.).
List<Map<String, dynamic>> parseToolCalls(String content) {
  final indexedCalls = <({int index, Map<String, dynamic> call})>[];

  Map<String, dynamic>? normalizeCall(Map<String, dynamic> data) {
    if (!data.containsKey('name')) return null;

    final nameRaw = data['name'];
    final name = nameRaw is String ? nameRaw.trim() : '';
    if (name.isEmpty) {
      return null;
    }

    final rawArgs = data['arguments'] ?? data['args'];
    final args = _coerceStringKeyedMap(rawArgs);
    return {'name': name, 'arguments': args};
  }

  int searchStart = 0;

  while (true) {
    final startIdx = content.indexOf(toolCallStart, searchStart);
    if (startIdx == -1) break;

    final endIdx = content.indexOf(toolCallEnd, startIdx);
    if (endIdx == -1) break;

    final jsonStr = content
        .substring(startIdx + toolCallStart.length, endIdx)
        .trim();

    final data =
        tryParseToolJson(jsonStr) ??
        _extractEmbeddedToolJson(jsonStr) ??
        _parseLegacyToolCallSyntax(jsonStr);
    if (data != null) {
      final normalized = normalizeCall(data);
      if (normalized != null) {
        indexedCalls.add((index: startIdx, call: normalized));
      }
    }

    searchStart = endIdx + toolCallEnd.length;
  }

  for (final match in _xmlDirectToolTagBlockPattern.allMatches(content)) {
    final tagName = (match.group(1) ?? '').trim();
    final normalizedName = tagName.toLowerCase();
    if (!_isKnownDirectXmlToolName(normalizedName)) {
      continue;
    }

    final inner = (match.group(2) ?? '').trim();
    final args = _parseDirectXmlToolArgs(inner);
    indexedCalls.add((
      index: match.start,
      call: <String, dynamic>{'name': normalizedName, 'arguments': args},
    ));
  }

  // Code spans are excluded here, not just in the display strip: an example
  // of the format inside a fence must never be executed as a real call.
  final codeRanges = _codeSpanRanges(content);
  for (final match in _invokeToolCallPattern.allMatches(content)) {
    if (_isInsideCode(match.start, codeRanges)) continue;

    final name = (match.group(1) ?? '').trim();
    if (name.isEmpty) continue;

    final args = <String, dynamic>{};
    for (final param in _invokeParameterPattern.allMatches(
      match.group(2) ?? '',
    )) {
      final key = (param.group(1) ?? '').trim();
      if (key.isEmpty) continue;
      args[key] = _decodeInvokeParameterValue(param.group(2) ?? '');
    }

    indexedCalls.add((
      index: match.start,
      call: <String, dynamic>{'name': name, 'arguments': args},
    ));
  }

  indexedCalls.sort((a, b) => a.index.compareTo(b.index));
  return indexedCalls.map((entry) => entry.call).toList();
}

/// `<parameter>` bodies are untyped text. Only unambiguous JSON shapes are
/// decoded — an object, an array, a bare number, or a literal true/false/null.
/// Everything else stays a string, so a query like `null and void` or a
/// house number is not silently retyped.
dynamic _decodeInvokeParameterValue(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '';

  final looksStructural = value.startsWith('{') || value.startsWith('[');
  final looksLiteral =
      value == 'true' ||
      value == 'false' ||
      value == 'null' ||
      RegExp(r'^-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?$').hasMatch(value);
  if (!looksStructural && !looksLiteral) return value;

  try {
    return jsonDecode(value);
  } catch (_) {
    return value;
  }
}

/// Check if the content contains any tool call tags.
bool hasToolCalls(String content) {
  if (_xmlToolCallBlockPattern.hasMatch(content)) {
    return true;
  }

  final hasDirectXmlTool = _xmlDirectToolTagBlockPattern
      .allMatches(content)
      .any(
        (match) => _isKnownDirectXmlToolName(
          (match.group(1) ?? '').trim().toLowerCase(),
        ),
      );
  if (hasDirectXmlTool) {
    return true;
  }

  final codeRanges = _codeSpanRanges(content);
  return _firstMatchOutsideCode(_invokeToolCallPattern, content, codeRanges) !=
      null;
}

bool _isKnownDirectXmlToolName(String tagName) {
  return tagName.isNotEmpty && _knownDirectXmlToolNames.contains(tagName);
}

Map<String, dynamic> _parseDirectXmlToolArgs(String inner) {
  if (inner.isEmpty) {
    return <String, dynamic>{};
  }

  final parsed =
      tryParseToolJson(inner) ??
      _extractEmbeddedToolJson(inner) ??
      _parseLegacyToolCallSyntax(inner);

  if (parsed == null) {
    return <String, dynamic>{};
  }

  final rawArgs = parsed['arguments'] ?? parsed['args'];
  if (rawArgs != null) {
    return _coerceStringKeyedMap(rawArgs);
  }

  final valueOnly = <String, dynamic>{};
  for (final entry in parsed.entries) {
    if (entry.key == 'name' ||
        entry.key == 'arguments' ||
        entry.key == 'args') {
      continue;
    }
    valueOnly[entry.key] = entry.value;
  }
  return valueOnly;
}

int _earliestDirectXmlToolStart(String content) {
  for (final match in RegExp(
    r'<([a-zA-Z][a-zA-Z0-9_]*_[a-zA-Z0-9_]+)\b',
    caseSensitive: false,
  ).allMatches(content)) {
    final tagName = (match.group(1) ?? '').trim().toLowerCase();
    if (_isKnownDirectXmlToolName(tagName)) {
      return match.start;
    }
  }
  return -1;
}

// ---------------------------------------------------------------------------
// Incremental "no protocol here" check (CHAT-228).
//
// A streaming answer reaches [stripToolCallBlocksForDisplay] and
// [hasToolCallStartMarker] on every UI flush (about every 33 ms), each time
// with the whole answer so far. With a `<` anywhere in the text (generics in
// code, HTML, `a < b`) the strip runs its full chain of regexes, so a long
// answer cost O(n) per flush and O(n^2) per answer.
//
// Every protocol both functions act on is anchored at a `<` (plus Mistral's
// `[TOOL_CALLS]`). This scan classifies each `<` from the few characters after
// it. When every `<` in a text is inert and there is no `[TOOL_CALLS]`, the
// strip returns `text.trim()` and there is no start marker: no pattern can
// match. The classification is a superset of every pattern above, so it can
// only send too much text down the full path, never too little:
//
// - protocol: `<` (after more `<` and whitespace) followed by `|`/`｜`, or by
//   a tag name that starts with a protocol name (tool_call, toolcall,
//   function_call, invoke, previous_tool_results, artifact) or is a known
//   direct tool name; with a `name :` namespace, the second name too. A line
//   of only `<` (the dangling-opener line rule) is protocol as well.
// - pending: the `<` run, its whitespace or its name reaches the end of the
//   text, so the next characters decide. The full path runs this time.
// - inert: anything else (`List<int>`, `<div>`, `</x>`, `a < b`).
//
// A text that extends a text scanned before is only scanned from where that
// scan stopped, so a stream pays for its new characters, plus one prefix
// compare per call.

enum _ScanVerdict { inert, pending, protocol }

class _ProtocolScanEntry {
  _ProtocolScanEntry(this.text, this.verdict, this.resumeAt);
  final String text;
  final _ScanVerdict verdict;

  /// Every `<` before this index is inert, and `[TOOL_CALLS]` cannot start
  /// before `resumeAt - 11`.
  final int resumeAt;
}

const List<String> _protocolNamePrefixes = <String>[
  'tool_call',
  'toolcall',
  'function_call',
  'invoke',
  'previous_tool_results',
  'artifact',
];

/// The scan results of the last few texts, newest first.
final List<_ProtocolScanEntry> _protocolScans = <_ProtocolScanEntry>[];
const int _protocolScanSlots = 6;
const int _protocolScanMinMemo = 1024;

/// Turns the scan off, so both functions always take their full path. For
/// tests that compare the two paths.
@visibleForTesting
bool debugBypassProtocolScan = false;

/// Drops the remembered scans (they hold message text). Sign-out calls it
/// through `MarkdownMessage.clearCaches`.
void clearToolProtocolScanCache() => _protocolScans.clear();

/// Whether [text] holds no tool-call protocol at all: the strip would only
/// trim it, and [hasToolCallStartMarker] is false.
bool _isProtocolFree(String text) {
  if (debugBypassProtocolScan) return false;
  // Short texts are scanned whole; only long ones are worth remembering.
  if (text.length < _protocolScanMinMemo) {
    return _scanProtocol(text, 0).verdict == _ScanVerdict.inert;
  }
  _ProtocolScanEntry? base;
  for (final _ProtocolScanEntry e in _protocolScans) {
    if (identical(e.text, text)) {
      base = e;
      break;
    }
    final int len = e.text.length;
    if (len > text.length || len == 0) continue;
    // Cheap rejects before the full prefix compare.
    if (e.text.codeUnitAt(len - 1) != text.codeUnitAt(len - 1) ||
        e.text.codeUnitAt(len >> 1) != text.codeUnitAt(len >> 1)) {
      continue;
    }
    if (text.startsWith(e.text)) {
      base = e;
      break;
    }
  }
  if (base != null && base.verdict == _ScanVerdict.protocol) {
    // A protocol `<` stays protocol when text is appended.
    _rememberScan(_ProtocolScanEntry(text, base.verdict, base.resumeAt), base);
    return false;
  }
  if (base != null &&
      base.verdict == _ScanVerdict.inert &&
      base.text.length == text.length) {
    if (!identical(base.text, text)) _rememberScan(base, base);
    return true;
  }
  final int from = base?.resumeAt ?? 0;
  final _ProtocolScanEntry entry = _scanProtocol(text, from);
  _rememberScan(entry, base);
  return entry.verdict == _ScanVerdict.inert;
}

void _rememberScan(_ProtocolScanEntry entry, _ProtocolScanEntry? replaces) {
  if (replaces != null) _protocolScans.remove(replaces);
  _protocolScans.insert(0, entry);
  if (_protocolScans.length > _protocolScanSlots) _protocolScans.removeLast();
}

_ProtocolScanEntry _scanProtocol(String text, int from) {
  int i = from;
  while (true) {
    final int lt = text.indexOf('<', i);
    if (lt < 0) break;
    final _ScanVerdict v = _classifyLt(text, lt);
    if (v != _ScanVerdict.inert) return _ProtocolScanEntry(text, v, lt);
    i = lt + 1;
  }
  // `[TOOL_CALLS]` is 12 characters: one that ended in the new text can
  // start up to 11 characters before it.
  final int markerFrom = from > 11 ? from - 11 : 0;
  if (_mistralToolCallsMarker.allMatches(text, markerFrom).isNotEmpty) {
    return _ProtocolScanEntry(text, _ScanVerdict.protocol, markerFrom);
  }
  return _ProtocolScanEntry(text, _ScanVerdict.inert, text.length);
}

/// ECMAScript `\s`, which `\s` in a Dart [RegExp] means.
bool _isJsSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// A line end for a multi-line `^`/`$` in a Dart [RegExp].
bool _isJsLineEnd(int c) =>
    c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029;

bool _isNameChar(int c) =>
    (c >= 0x61 && c <= 0x7A) || // a-z
    (c >= 0x41 && c <= 0x5A) || // A-Z
    (c >= 0x30 && c <= 0x39) || // 0-9
    c == 0x5F || // _
    c == 0x2E || // .
    c == 0x2D; // -

bool _isWordChar(int c) =>
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x30 && c <= 0x39) ||
    c == 0x5F;

_ScanVerdict _classifyLt(String text, int lt) {
  final int n = text.length;

  // A line of only `<` (with spaces or tabs) is a dangling tag opener.
  int b = lt - 1;
  while (b >= 0) {
    final int c = text.codeUnitAt(b);
    if (c == 0x20 || c == 0x09 || c == 0x3C) {
      b--;
      continue;
    }
    break;
  }
  if (b < 0 || _isJsLineEnd(text.codeUnitAt(b))) {
    int f = lt + 1;
    while (f < n) {
      final int c = text.codeUnitAt(f);
      if (c == 0x20 || c == 0x09 || c == 0x3C) {
        f++;
        continue;
      }
      break;
    }
    if (f >= n) return _ScanVerdict.pending;
    if (_isJsLineEnd(text.codeUnitAt(f))) return _ScanVerdict.protocol;
  }

  // Skip more `<` and whitespace (`<+\s*`, `<\s*`, `(?:<\s*)+$`).
  int k = lt + 1;
  while (k < n) {
    final int c = text.codeUnitAt(k);
    if (c == 0x3C || _isJsSpace(c)) {
      k++;
      continue;
    }
    break;
  }
  if (k >= n) return _ScanVerdict.pending;
  final int first = text.codeUnitAt(k);
  if (first == 0x7C || first == 0xFF5C) return _ScanVerdict.protocol; // | ｜
  if (first == 0x2F) return _ScanVerdict.inert; // a closing tag alone

  // The tag name, then an optional `: name` (a `minimax:` namespace).
  int end = k;
  while (end < n && _isNameChar(text.codeUnitAt(end))) {
    end++;
  }
  if (end >= n) return _ScanVerdict.pending;
  if (_isProtocolName(text, k, end)) return _ScanVerdict.protocol;
  int s = end;
  while (s < n && _isJsSpace(text.codeUnitAt(s))) {
    s++;
  }
  if (s >= n) return _ScanVerdict.pending;
  if (text.codeUnitAt(s) != 0x3A) return _ScanVerdict.inert; // :
  s++;
  while (s < n && _isJsSpace(text.codeUnitAt(s))) {
    s++;
  }
  if (s >= n) return _ScanVerdict.pending;
  int end2 = s;
  while (end2 < n && _isNameChar(text.codeUnitAt(end2))) {
    end2++;
  }
  if (end2 >= n) return _ScanVerdict.pending;
  return _isProtocolName(text, s, end2)
      ? _ScanVerdict.protocol
      : _ScanVerdict.inert;
}

/// Whether `text[start, end)` names a protocol tag: it starts with one of
/// [_protocolNamePrefixes] (ASCII, any case), or its leading word run is a
/// known direct tool name.
bool _isProtocolName(String text, int start, int end) {
  if (end <= start) return false;
  final StringBuffer lower = StringBuffer();
  for (int i = start; i < end; i++) {
    final int c = text.codeUnitAt(i);
    lower.writeCharCode(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
  }
  final String name = lower.toString();
  for (final String p in _protocolNamePrefixes) {
    if (name.startsWith(p)) return true;
  }
  int w = 0;
  while (w < name.length && _isWordChar(name.codeUnitAt(w))) {
    w++;
  }
  return _isKnownDirectXmlToolName(name.substring(0, w));
}

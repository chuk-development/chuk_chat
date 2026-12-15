import 'dart:convert';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart'
    show NativeToolCall;
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:chuk_chat/features/tools/services/tool_loop.dart';
import 'package:chuk_chat/features/tools/services/tool_pairing_validator.dart';

/// Marks a call whose arguments did not parse, so the executor can report
/// that instead of running the tool with nothing.
const String kMalformedArgumentsKey = '__malformed_arguments__';

/// Salvage complete tool blocks that a provider emitted on the wrong channel.
({String content, String reasoning}) recoverToolCalls(
  String content,
  String reasoning,
) {
  // Some providers (e.g. Fireworks + Kimi) emit the entire assistant
  // response — including <tool_call> blocks — inside `reasoning_content`
  // while leaving the `content` stream empty. Rescue those tool calls by
  // splitting the reasoning text at the first <tool_call> boundary and
  // treating the remainder as real content.
  var effectiveContent = content;
  var effectiveReasoning = reasoning;

  // Some providers (Kimi K2.5 on Fireworks) emit <thinking> blocks in the
  // content channel while the actual tool calls end up in the reasoning
  // channel.  Strip full <thinking>/<think> blocks (tags + inner text) to
  // determine whether the content is *effectively* empty for rescue purposes.
  final contentSansThinking = content
      .replaceAll(
        RegExp(r'<thinking>[\s\S]*?</thinking>', caseSensitive: false),
        '',
      )
      .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
      .trim();

  if (contentSansThinking.isEmpty && reasoning.contains('<tool_call>')) {
    final idx = reasoning.indexOf('<tool_call>');
    effectiveReasoning = reasoning.substring(0, idx).trim();
    effectiveContent = reasoning.substring(idx);
  } else {
    // Trailing-tool-call rescue: when reasoning ENDS with one or more
    // </tool_call> blocks (the model "intended" to invoke a tool but emitted
    // it into the reasoning channel after a normal answer), lift those
    // trailing blocks into content so the parser can dispatch them.
    // Only fires when the last non-whitespace content of reasoning is a
    // closing tool_call tag — strong signal of "meant to call this".
    final trimmedReasoning = effectiveReasoning.trimRight();
    if (trimmedReasoning.toLowerCase().endsWith('</tool_call>')) {
      final liftStart = trailingBlockStart(trimmedReasoning);
      if (liftStart != null) {
        final lifted = trimmedReasoning.substring(liftStart);
        effectiveReasoning = trimmedReasoning.substring(0, liftStart).trim();
        effectiveContent = effectiveContent.isEmpty
            ? lifted
            : '${effectiveContent.trimRight()}\n$lifted';
      }
    }
  }

  return (content: effectiveContent, reasoning: effectiveReasoning);
}

/// Walks [content] in source order and splits it into text chunks /
/// individual tool calls based on the positions of `<tool_call>` blocks.
///
/// Returns an empty list when interleaving cannot be reliably reconstructed
/// (mismatched span/tool count, or a single span with no surrounding text)
/// — callers fall back to the legacy bundled rendering in that case.
List<RoundSegment> splitInterleavedSegments(
  String content,
  List<ToolCall> uiCalls,
) {
  if (uiCalls.isEmpty) return const [];

  final spans = RegExp(
    r'<tool_call>[\s\S]*?</tool_call>',
    caseSensitive: false,
  ).allMatches(content).toList();

  // Mismatch (e.g. some tool calls were rejected, or the markdown form
  // was used) → fall back to legacy rendering.
  if (spans.length != uiCalls.length) return const [];

  final segments = <RoundSegment>[];
  var cursor = 0;
  for (var i = 0; i < spans.length; i++) {
    final span = spans[i];
    final between = content.substring(cursor, span.start).trim();
    if (between.isNotEmpty) {
      segments.add(RoundSegment.text(between));
    }
    segments.add(RoundSegment.toolCall(uiCalls[i]));
    cursor = span.end;
  }
  final tail = content.substring(cursor).trim();
  if (tail.isNotEmpty) {
    segments.add(RoundSegment.text(tail));
  }

  // Multiple groups always have text before a tool. A trailing text
  // segment alone is handled by the ordinary bundled renderer.
  return segments.take(segments.length - 1).any((s) => s.isText)
      ? segments
      : const [];
}

/// Convert native (structured) tool calls into the parsed-call shape the
/// enforcer and executor consume. Invalid or non-object arguments are
/// marked for rejection without executing the tool.
///
/// Every call gets an id that is unique in this conversation: a missing id
/// gets one, and an id already used (twice in this round, or the server's
/// fallback `call_<n>` repeating every round) gets a `_2`, `_3`, ... suffix.
/// Two calls with one id overwrote each other in the running and result
/// maps. The new id is used for the assistant `tool_calls` and the tool
/// result alike, so the model sees a matching pair.
List<Map<String, dynamic>> nativeCallsToParsed(
  ToolLoopSession session,
  List<NativeToolCall> calls,
) {
  final usedIds = _usedToolCallIds(session);
  return calls.map((call) {
    final id = uniqueToolCallId(
      call.id.trim().isNotEmpty ? call.id.trim() : 'call_${usedIds.length}',
      usedIds,
    );

    final args = _decodeArguments(call.arguments.trim());
    return <String, dynamic>{
      'name': call.name,
      'arguments': args,
      // Carry the provider's native tool-call id (made unique above) so the
      // enforcer uses it as the callId — the assistant.tool_calls[].id and
      // role:"tool" tool_call_id then match.
      'id': id,
    };
  }).toList();
}

Map<String, dynamic> _decodeArguments(String raw) {
  if (raw.isEmpty) return <String, dynamic>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
  } on FormatException {
    // Report malformed and non-object input in the same way.
  }
  return <String, dynamic>{
    kMalformedArgumentsKey: raw.length > 200
        ? '${raw.substring(0, 200)}…'
        : raw,
  };
}

/// Tool-call ids already used in [session]: in its history and its calls.
Set<String> _usedToolCallIds(ToolLoopSession session) {
  final used = <String>{};
  for (final message in session.history) {
    final calls = message['tool_calls'];
    if (calls is List) {
      for (final call in calls) {
        if (call is Map && call['id'] != null) {
          used.add(call['id'].toString());
        }
      }
    }
  }
  for (final call in session.toolCalls) {
    used.add(call.id);
  }
  return used;
}

String _extractPreToolText(String content) {
  final toolStart = _indexOfFirstToolCallBlock(content);
  if (toolStart == -1) {
    return stripToolCallBlocksForDisplay(content);
  }

  final preText = content.substring(0, toolStart).trim();
  return preText;
}

String? extractRoundThinking({
  required String content,
  required String reasoning,
}) {
  final providerReasoning = stripThinkingTags(reasoning).trim();
  if (providerReasoning.isNotEmpty) {
    return providerReasoning;
  }

  final preToolText = stripThinkingTags(_extractPreToolText(content)).trim();
  if (preToolText.isEmpty) {
    return null;
  }

  return preToolText;
}

/// Some providers (Kimi on Fireworks, DeepSeek) wrap reasoning in
/// `<thinking>…</thinking>` tags and stream it either inside
/// `reasoning_content` or inline before the tool calls. Rendering
/// those tags as literal text looks broken, so strip them.
String stripThinkingTags(String text) {
  var out = text.replaceAll(RegExp(r'</?thinking>', caseSensitive: false), '');
  out = out.replaceAll(RegExp(r'</?think>', caseSensitive: false), '');
  return out;
}

/// Returns the start index of the contiguous run of tool-call blocks
/// (`<tool_call>…</tool_call>`) that terminate `text` (separated only by
/// whitespace), or null if `text` does not end in a tool-call block.
/// Used to lift accidental tool calls out of the reasoning channel.
int? trailingBlockStart(String text) {
  final matches = RegExp(
    r'<tool_call>[\s\S]*?</tool_call>',
    caseSensitive: false,
  ).allMatches(text).toList();
  if (matches.isEmpty) return null;
  if (text.substring(matches.last.end).trim().isNotEmpty) return null;
  var start = matches.last.start;
  for (var i = matches.length - 2; i >= 0; i--) {
    final m = matches[i];
    if (text.substring(m.end, start).trim().isNotEmpty) break;
    start = m.start;
  }
  return start;
}

int _indexOfFirstToolCallBlock(String content) {
  final xmlIndex = content.indexOf('<tool_call>');
  final markdownMatch = RegExp(
    r'```(?:tool_call|toolcall|tool-call)\s*[\s\S]*?```',
    caseSensitive: false,
  ).firstMatch(content);
  final markdownIndex = markdownMatch?.start ?? -1;

  if (xmlIndex == -1) return markdownIndex;
  if (markdownIndex == -1) return xmlIndex;
  return xmlIndex < markdownIndex ? xmlIndex : markdownIndex;
}

bool hasInterimTextBeforeToolCalls(String content) {
  final firstToolCallIndex = _indexOfFirstToolCallBlock(content);
  if (firstToolCallIndex == -1) {
    return false;
  }

  final preToolText = content.substring(0, firstToolCallIndex).trim();
  if (preToolText.isEmpty) {
    return false;
  }

  final withoutThinkingBlocks = preToolText
      .replaceAll(
        RegExp(r'<thinking>[\s\S]*?</thinking>', caseSensitive: false),
        '',
      )
      .trim();

  return withoutThinkingBlocks.isNotEmpty;
}

/// Detects "I'll search/check/lookup..." style deferred-action text that
/// often appears when a model intends to call tools but emits no call.
bool isDeferredAction(String content) {
  final text = content.trim();
  if (text.isEmpty || text.length > 280) {
    return false;
  }

  final normalized = text.toLowerCase();

  // Multi-line / fenced output is a real answer, not a promise of one.
  if (normalized.contains('\n') || normalized.contains('```')) {
    return false;
  }

  // "Let me summarize: Magellan left in 1519." — the answer is delivered in
  // the same breath as the announcement, so this is not a deferred action.
  // A bare trailing colon ("Let me search for X:") still counts as deferred.
  final colonIndex = normalized.indexOf(':');
  if (colonIndex >= 0 &&
      normalized.substring(colonIndex + 1).trim().isNotEmpty) {
    return false;
  }

  // The promise is often preceded by a filler sentence ("I have enough
  // information now. Let me write the summary."), so the last sentence is
  // checked as well as the whole text.
  return _isDeferredIntentSentence(normalized) ||
      _isDeferredIntentSentence(_lastSentence(normalized));
}

/// Last sentence of [normalized], or the whole string when it has only one.
String _lastSentence(String normalized) {
  final parts = normalized
      .split(RegExp(r'(?<=[.!?:])\s+'))
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  return parts.isEmpty ? normalized : parts.last;
}

bool _isDeferredIntentSentence(String sentence) {
  final startsWithIntent = RegExp(
    r"^(ok[,\s]+|sure[,\s]+|alright[,\s]+|now[,\s]+)?"
    r"(first[,\s]+)?"
    r"(i\s*(?:will|'ll)|let me|i(?:’|')m going to|i need to|i should)\b",
  ).hasMatch(sentence);
  final startsWithIntentIntl = RegExp(
    r'^(jetzt\s+)?'
    r"(ich\s+(?:suche|werde|erstelle|schreibe|fasse|recherchiere)|"
    r'lass(?:en\s+sie)?\s+mich|'
    r'je\s+vais|'
    r'voy\s+a|'
    r'vado\s+a|'
    r'eu\s+vou|'
    r'wij\s+gaan|'
    r'we\s+will)\b',
  ).hasMatch(sentence);
  if (!startsWithIntent && !startsWithIntentIntl) {
    return false;
  }

  // Verbs that name work the model still owes the user — either a tool call
  // (search/check) or the answer itself (write/summarize).
  return RegExp(
    r'\b(search|check|look up|lookup|verify|find|fetch|browse|compare|research|pull|'
    r'write|create|draft|compile|prepare|put together|summari[sz]e|summary|'
    // de
    r'suche|recherchiere|erstelle[nr]?|schreibe[nr]?|verfasse[nr]?|'
    r'zusammenfass\w*|pr(?:ü|ue)fe[nr]?|nachschauen|nachsehen|'
    // fr
    r'chercher|rechercher|v(?:é|e)rifier|consulter|r(?:é|e)diger|r(?:é|e)sumer|'
    // es
    r'buscar|investigar|revisar|verificar|escribir|resumir|'
    // pt
    r'procurar|pesquisar|escrever|resumir|'
    // it
    r'cercare|verificare|controllare|scrivere|riassumere|'
    // nl
    r'onderzoek|zoeken|opzoeken|nakijken|schrijven|samenvatten)\b',
  ).hasMatch(sentence);
}

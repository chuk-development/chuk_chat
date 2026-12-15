// lib/features/chat/models/turn_usage.dart
//
// The token usage of one model reply, read from the server's `usage` frame.
// The server forwards the upstream's own object, so the field names vary by
// provider: OpenAI / OpenRouter (`prompt_tokens`, `prompt_tokens_details.
// cached_tokens`), Anthropic (`input_tokens`, `cache_read_input_tokens`) and
// DeepSeek (`prompt_cache_hit_tokens`). This class reads all of them.
//
// Rule (docs/GOTCHAS.md, "Usage"): a cache count the reply did not report
// stays null and is shown as "—", never as 0.

import 'dart:convert';

class TurnUsage {
  const TurnUsage({
    this.promptTokens,
    this.completionTokens,
    this.totalTokens,
    this.cachedTokens,
    this.turnPromptTokens,
    this.turnCachedTokens,
    this.passes,
  });

  /// Tokens the model read, cached ones included. Null when unknown.
  final int? promptTokens;

  /// Tokens the model wrote. Null when unknown.
  final int? completionTokens;

  /// Total, as the server reported it, else prompt + completion.
  final int? totalTokens;

  /// Prompt tokens served from the provider's cache. Null when the reply did
  /// not say: that is "unknown", not "no hit".
  final int? cachedTokens;

  /// Prompt tokens summed over every pass of the whole reply (a tool loop
  /// sends the conversation once per pass). Null for a one-pass reply.
  final int? turnPromptTokens;

  /// Cached prompt tokens summed over the same passes.
  final int? turnCachedTokens;

  /// How many model passes the reply took. Null when unknown.
  final int? passes;

  /// Read a server `usage` object. Returns null when it holds no count at all.
  static TurnUsage? fromServer(Map<String, dynamic>? raw) {
    if (raw == null || raw.isEmpty) return null;
    final int? input = _int(raw['input_tokens']);
    final int? cacheRead = _int(raw['cache_read_input_tokens']);
    final int? cacheWrite = _int(raw['cache_creation_input_tokens']);
    int? prompt = _int(raw['prompt_tokens']);
    // Anthropic counts cached input apart from `input_tokens`.
    if (prompt == null && input != null) {
      prompt = input + (cacheRead ?? 0) + (cacheWrite ?? 0);
    }
    final int? completion =
        _int(raw['completion_tokens']) ?? _int(raw['output_tokens']);
    int? cached;
    final Object? details = raw['prompt_tokens_details'];
    if (details is Map) cached = _int(details['cached_tokens']);
    cached ??= _int(raw['prompt_cache_hit_tokens']);
    cached ??= cacheRead;
    cached ??= _int(raw['cached_tokens']);
    final int? total =
        _int(raw['total_tokens']) ??
        (prompt != null && completion != null ? prompt + completion : null);
    if (prompt == null && completion == null && total == null) return null;
    return TurnUsage(
      promptTokens: prompt,
      completionTokens: completion,
      totalTokens: total,
      cachedTokens: cached,
      turnPromptTokens: _int(raw['turn_prompt_tokens']),
      turnCachedTokens: _int(raw['turn_cached_tokens']),
      passes: _int(raw['passes']),
    );
  }

  /// Cached / prompt tokens, 0..1. Null when either side is unknown or the
  /// prompt was empty.
  double? get cacheHitRatio => turnCacheHitRatio ?? lastPassCacheHitRatio;

  /// Cached / prompt over all passes of the reply, 0..1. This is the number
  /// that tells what the cache saved: one pass that missed must not hide 40
  /// passes that hit.
  double? get turnCacheHitRatio {
    final int? prompt = turnPromptTokens;
    final int? cached = turnCachedTokens;
    if (prompt == null || cached == null || prompt <= 0) return null;
    return (cached / prompt).clamp(0.0, 1.0);
  }

  /// Cached / prompt of the last pass only, 0..1.
  double? get lastPassCacheHitRatio {
    final int? prompt = promptTokens;
    final int? cached = cachedTokens;
    if (prompt == null || cached == null || prompt <= 0) return null;
    return (cached / prompt).clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (promptTokens != null) 'prompt_tokens': promptTokens,
    if (completionTokens != null) 'completion_tokens': completionTokens,
    if (totalTokens != null) 'total_tokens': totalTokens,
    if (cachedTokens != null) 'cached_tokens': cachedTokens,
    if (turnPromptTokens != null) 'turn_prompt_tokens': turnPromptTokens,
    if (turnCachedTokens != null) 'turn_cached_tokens': turnCachedTokens,
    if (passes != null) 'passes': passes,
  };

  /// This usage (the last pass) with the totals of the whole reply.
  TurnUsage withTurnTotals({
    required int? prompt,
    required int? cached,
    required int passes,
  }) => TurnUsage(
    promptTokens: promptTokens,
    completionTokens: completionTokens,
    totalTokens: totalTokens,
    cachedTokens: cachedTokens,
    turnPromptTokens: prompt,
    turnCachedTokens: cached,
    passes: passes,
  );

  /// The form stored in a message map (`message['usage']`).
  String encode() => jsonEncode(toJson());

  /// Read [encode]'s output back. Null for null, empty or broken input.
  static TurnUsage? tryDecode(String? stored) {
    if (stored == null || stored.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(stored);
      if (decoded is Map<String, dynamic>) return fromServer(decoded);
    } catch (_) {}
    return null;
  }

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}

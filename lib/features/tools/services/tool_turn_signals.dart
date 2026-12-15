/// Provider/tool-loop hints extracted from stream metadata.
///
/// When available, this enables Anthropic/OpenAI-style control flow:
/// - `tool_use` / `tool_calls` => continue tool loop.
/// - `end_turn` / `stop` => finalize answer.
/// - `max_tokens` / `length` => request continuation pass.
///
/// If the backend does not provide these fields, fall back to local parsing.
class ToolTurnSignals {
  const ToolTurnSignals._({this.stopReason, this.finishReason, this.rawMeta});

  final String? stopReason;
  final String? finishReason;
  final Map<String, dynamic>? rawMeta;

  static const Set<String> _toolUseReasons = <String>{
    'tool_use',
    'tool_calls',
    'function_call',
    'function_calls',
  };

  static const Set<String> _finalReasons = <String>{
    'stop',
    'end_turn',
    'stop_sequence',
    'eos',
  };

  static const Set<String> _truncatedReasons = <String>{'max_tokens', 'length'};

  bool get indicatesToolUse =>
      _toolUseReasons.contains(stopReason) ||
      _toolUseReasons.contains(finishReason);

  bool get indicatesFinalStop =>
      _finalReasons.contains(stopReason) ||
      _finalReasons.contains(finishReason);

  bool get indicatesTruncated =>
      _truncatedReasons.contains(stopReason) ||
      _truncatedReasons.contains(finishReason);

  static ToolTurnSignals fromMeta(Map<String, dynamic>? meta) {
    if (meta == null || meta.isEmpty) {
      return const ToolTurnSignals._();
    }

    String? readReason(String field) {
      final choices = meta['choices'];
      for (final entry in [
        meta,
        meta['response'],
        meta['provider'],
        meta['choice'],
        if (choices is List && choices.isNotEmpty) choices.first,
      ]) {
        if (entry is! Map) continue;
        final raw = entry[field];
        if (raw is! String) continue;
        final value = raw.trim().toLowerCase();
        if (value.isNotEmpty) return value;
      }
      return null;
    }

    return ToolTurnSignals._(
      stopReason: readReason('stop_reason'),
      finishReason: readReason('finish_reason'),
      rawMeta: Map<String, dynamic>.from(meta),
    );
  }
}

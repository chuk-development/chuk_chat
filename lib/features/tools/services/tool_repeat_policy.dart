import 'dart:convert';

/// Read-only lookups whose result does not change within one turn: the same
/// call with the same arguments returns the same data. A repeat of such a
/// call is answered from the result the turn already holds instead of being
/// run again. `get_time` is left out (the time moves on) and `find_tools`
/// too (its result updates the discovered tool set).
const Set<String> repeatableLookupToolNames = <String>{
  'web_search',
  'web_crawl',
  'search_places',
  'search_restaurants',
  'geocode',
  'get_route',
  'road_closures',
  'weather',
  'search_chats',
  'calculate',
  'view_chat_images',
};

/// Prefix of a tool result that was answered from an identical earlier call
/// in the same turn instead of being run again.
const String kRepeatedToolCallNote =
    '[REPEATED CALL] This exact call already ran in this turn. The result '
    'below is the one it returned then. Do not call it again; answer the user '
    'from it.';

/// Added to [kRepeatedToolCallNote] on the round that closes the tools.
const String kToolsClosedNote =
    'Tools are now closed for this turn. Write the final answer for the user '
    'from the results you have.';

/// Most tool rounds one user turn may run. Every round re-sends the whole
/// history, so the cost of a turn grows with the square of its rounds. On
/// 2026-09-23 a weather question ran 24 rounds (the old cap) and re-sent
/// about 400 kB of tool results on each of them. Real turns in the owner's
/// 939 chats need at most 16 rounds.
const int kMaxToolRoundsPerTurn = 16;

/// Sent as the user turn of the forced final pass. When the round limit is
/// reached (or the tools closed because the model repeated itself), the turn
/// does not end with an apology: one more pass goes out with no tool
/// definitions and this instruction, so the model answers from what it has.
/// The api_server sends the same text (`chat/tool_history.py`).
const String kForcedFinalAnswerNote =
    'The tool limit for this turn is reached. Tools are now closed. '
    'Write the final answer for the user now, from the tool results you '
    'already have. Do not call any tool.';

/// A key that is equal for two calls with the same name and the same
/// arguments, whatever the order of the argument keys.
String toolCallIdentityKey(String name, Map<String, dynamic> arguments) =>
    '$name ${jsonEncode(_canonicalJson(arguments))}';

Object? _canonicalJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return <String, Object?>{
      for (final key in keys) key: _canonicalJson(value[key]),
    };
  }
  if (value is List) return value.map(_canonicalJson).toList();
  return value;
}

/// Counts of identical calls (same name, same key-sorted arguments) in one
/// turn at which the loop appends [repeatCallAdvisory] to the result. Advice
/// only: the call still runs (or, for a read-only lookup, is answered from
/// the held result as before).
const List<int> kRepeatCallAdvisoryThresholds = <int>[3, 5, 8];

/// Most characters of the canonical arguments quoted in the detailed note.
const int _kRepeatAdvisoryArgsPreview = 500;

/// The note for the [count]th identical call of [name] in this turn, or null
/// when [count] is not one of [kRepeatCallAdvisoryThresholds]. The first
/// threshold gets a gentle hint, later ones name the tool and arguments.
/// The text goes into the tool result once, when it enters the history, so
/// every later pass re-sends the same bytes.
String? repeatCallAdvisory(
  String name,
  Map<String, dynamic> arguments,
  int count,
) {
  if (!kRepeatCallAdvisoryThresholds.contains(count)) return null;
  if (count == kRepeatCallAdvisoryThresholds.first) {
    return '[REPEAT NOTE] You are repeating the exact same tool call with '
        'identical arguments. Carefully analyze the previous result before '
        'calling again: if the task is not complete, try a different approach '
        'or different arguments instead of repeating the call.';
  }
  String args = jsonEncode(_canonicalJson(arguments));
  if (args.length > _kRepeatAdvisoryArgsPreview) {
    final int more = args.length - _kRepeatAdvisoryArgsPreview;
    args =
        '${args.substring(0, _kRepeatAdvisoryArgsPreview)}… (+$more more chars)';
  }
  return '[REPEAT NOTE] Repeated tool call detected:\n'
      '- tool: $name\n'
      '- identical_calls: $count\n'
      '- arguments: $args\n'
      'The repeated calls are not making progress. Do not call this tool with '
      'these exact arguments again. Inspect the latest result and choose a '
      'different action, different arguments, or finish the task if enough '
      'evidence has been gathered.';
}

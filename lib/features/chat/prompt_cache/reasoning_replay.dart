// lib/features/chat/prompt_cache/reasoning_replay.dart
//
// Signed reasoning blocks: store per assistant round, replay only when safe
// (ideas #2 and #96 of docs/research/DEEPSEEK_HARNESS_DIFF_2026-12.md).
//
// Some providers return reasoning as signed blocks (Anthropic `thinking`
// with a `signature`, OpenRouter `reasoning_details`). Sent back with the
// next request, they keep the model's thinking and the provider's cache.
// Sent back wrong, the provider rejects the whole request: a signature
// only holds for the model that made it and for the exact request prefix it
// answered. After a model switch, a compaction or a pruned tool result the
// prefix is different, so the block must be dropped.
//
// The rule: a block is replayed only to the same model id and only when the
// SHA-256 chain digest of the rebuilt prefix (system prompt, tools[], the
// messages before the answer) equals the digest stored with the block. A
// block stored without a digest is stale. [kReasoningPrefixSeed] versions
// the digest: change it when the digest input changes, and every stored
// block becomes stale at once.
//
// Where it lives: the client. It holds the history and sends it in full on
// every request, so it is the only place that knows the rebuilt prefix.
//
// The flow (CHAT-207):
// * The api_server sends one `reasoning_details` frame per answer that has
//   signed or encrypted blocks (`{model, provider, blocks}`, OpenRouter
//   route only, api_server `chat/reasoning_details.py`). The multiplex
//   connection passes it on as a meta field; the send layer
//   (`WebSocketChatService`) binds it to the digest of the request that
//   produced it ([signedReasoningFromFrame]).
// * Stored as [kSignedReasoningField]: on a tool round's assistant entry
//   (the tool loop; persisted in the turn's transcript) and on the final
//   answer's message (`ChatMessage.signedReasoning`). The history builder
//   puts it on the assistant history entry.
// * Before each send, [applyReasoningReplay] turns the stored field into
//   [kReasoningDetailsField] where [SignedReasoning.replayableTo] allows and
//   drops it everywhere else. A history without stored blocks is returned
//   unchanged (same list, same bytes).
// * The server forwards the blocks on the OpenRouter route only and retries
//   once without them when the provider rejects the request.
//
// Pure Dart: no Flutter, no storage.

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Versions the prefix digest. Change it when the digest input changes.
const String kReasoningPrefixSeed = 'chuk-reasoning-prefix-v1';

/// The message field that carries signed reasoning blocks (OpenRouter's
/// name; the server maps it to the provider's form).
const String kReasoningDetailsField = 'reasoning_details';

/// The field that stores a [SignedReasoning] (its [SignedReasoning.toJson])
/// on a history entry and, as a JSON string, on a message map. Never sent:
/// [applyReasoningReplay] removes it.
const String kSignedReasoningField = 'signedReasoning';

/// A SHA-256 chain over a request prefix: the seed, the system prompt,
/// `tools[]`, then one link per message. The digest after N messages
/// covers exactly the first N, so one pass over a history gives the digest
/// of every prefix ([digestAt]).
class PrefixDigestChain {
  PrefixDigestChain({
    required String systemPrompt,
    required List<Map<String, dynamic>> tools,
  }) {
    _head = _link(
      _link(_link('', kReasoningPrefixSeed), 'system:$systemPrompt'),
      'tools:${_canonical(tools)}',
    );
    _digests.add(_head);
  }

  late final String _head;
  final List<String> _digests = <String>[];

  /// Adds [message] to the chain.
  void add(Map<String, dynamic> message) {
    _digests.add(_link(_digests.last, 'message:${_canonical(message)}'));
  }

  /// Adds every message of [messages].
  void addAll(Iterable<Map<String, dynamic>> messages) => messages.forEach(add);

  /// The digest of the prefix with the first [count] messages.
  String digestAt(int count) => _digests[count];

  /// The digest of everything added so far.
  String get digest => _digests.last;

  static String _link(String previous, String part) =>
      sha256.convert(utf8.encode('$previous\u0000$part')).toString();

  /// JSON with sorted keys, so the same data always gives the same text.
  static String _canonical(Object? value) => jsonEncode(_sorted(value));

  static Object? _sorted(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return <String, Object?>{for (final k in keys) k: _sorted(value[k])};
    }
    if (value is List) return value.map(_sorted).toList();
    return value;
  }
}

/// The digest of a request prefix: [systemPrompt], [tools] and [messages]
/// (the messages before the answer).
String requestPrefixDigest({
  required String systemPrompt,
  required List<Map<String, dynamic>> tools,
  required List<Map<String, dynamic>> messages,
}) => (PrefixDigestChain(
  systemPrompt: systemPrompt,
  tools: tools,
)..addAll(messages)).digest;

/// Signed reasoning blocks of one assistant round, with what they are bound
/// to: the model that made them and the digest of the request prefix they
/// answered.
class SignedReasoning {
  const SignedReasoning({
    required this.modelId,
    required this.prefixDigest,
    required this.blocks,
  });

  final String modelId;

  /// [requestPrefixDigest] of the request that produced [blocks]. Empty for
  /// a record from before the digest: such a record is never replayed.
  final String prefixDigest;

  /// The blocks as the provider sent them.
  final List<Map<String, dynamic>> blocks;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'model': modelId,
    'prefix': prefixDigest,
    'blocks': blocks,
  };

  static SignedReasoning? fromJson(Object? raw) {
    if (raw is! Map || raw['model'] is! String) return null;
    final blocks = raw['blocks'];
    if (blocks is! List) return null;
    return SignedReasoning(
      modelId: raw['model'] as String,
      prefixDigest: raw['prefix'] is String ? raw['prefix'] as String : '',
      blocks: [
        for (final b in blocks)
          if (b is Map) Map<String, dynamic>.from(b),
      ],
    );
  }

  /// Whether these blocks may go back with a request to [modelId] whose
  /// rebuilt prefix has [prefixDigest].
  bool replayableTo({required String modelId, required String prefixDigest}) =>
      blocks.isNotEmpty &&
      this.prefixDigest.isNotEmpty &&
      this.modelId == modelId &&
      this.prefixDigest == prefixDigest;
}

/// [entry] (an assistant history message) with the [stored] blocks when
/// they are replayable ([SignedReasoning.replayableTo]), else without any
/// [kReasoningDetailsField]. Never changes [entry] itself.
Map<String, dynamic> withReplayedReasoning(
  Map<String, dynamic> entry,
  SignedReasoning? stored, {
  required String modelId,
  required String prefixDigest,
}) {
  final out = Map<String, dynamic>.from(entry)..remove(kReasoningDetailsField);
  if (stored != null &&
      stored.replayableTo(modelId: modelId, prefixDigest: prefixDigest)) {
    out[kReasoningDetailsField] = [
      for (final b in stored.blocks) Map<String, dynamic>.from(b),
    ];
  }
  return out;
}

/// [entry] without the stored and the replayed reasoning fields: the form
/// the prefix digest covers.
Map<String, dynamic> _withoutReasoning(Map<String, dynamic> entry) =>
    entry.containsKey(kSignedReasoningField) ||
        entry.containsKey(kReasoningDetailsField)
    ? (Map<String, dynamic>.from(entry)
        ..remove(kSignedReasoningField)
        ..remove(kReasoningDetailsField))
    : entry;

bool _carriesReasoning(Map<String, dynamic> entry) =>
    entry.containsKey(kSignedReasoningField) ||
    entry.containsKey(kReasoningDetailsField);

/// The history to send to [modelId]: every assistant entry that stores a
/// [SignedReasoning] ([kSignedReasoningField]) gets its blocks as
/// [kReasoningDetailsField] when [SignedReasoning.replayableTo] allows,
/// for the digest of the entries before it. Every other stored or replayed
/// field is dropped. A history without either field is returned as it is
/// (the same list), so its request stays byte-identical.
List<Map<String, dynamic>> applyReasoningReplay(
  List<Map<String, dynamic>> history, {
  required String systemPrompt,
  required List<Map<String, dynamic>> tools,
  required String modelId,
}) {
  if (!history.any(_carriesReasoning)) return history;
  final chain = PrefixDigestChain(systemPrompt: systemPrompt, tools: tools);
  final out = <Map<String, dynamic>>[];
  for (final entry in history) {
    final clean = _withoutReasoning(entry);
    if (_carriesReasoning(entry) && entry['role'] == 'assistant') {
      out.add(
        withReplayedReasoning(
          clean,
          decodeSignedReasoning(entry[kSignedReasoningField]),
          modelId: modelId,
          prefixDigest: chain.digest,
        ),
      );
    } else {
      out.add(clean);
    }
    chain.add(clean);
  }
  return out;
}

/// The digest of the request that sends [history] and [message] (the
/// server appends a non-empty message as a trailing user turn): the prefix
/// the answer of that request follows in the next history.
String requestDigestFor({
  required String systemPrompt,
  required List<Map<String, dynamic>> tools,
  required List<Map<String, dynamic>> history,
  required String message,
}) => requestPrefixDigest(
  systemPrompt: systemPrompt,
  tools: tools,
  messages: [
    for (final entry in history) _withoutReasoning(entry),
    if (message.isNotEmpty)
      <String, dynamic>{'role': 'user', 'content': message},
  ],
);

/// The [SignedReasoning] of a server `reasoning_details` frame
/// (`{model, provider, blocks}`), bound to [prefixDigest]. Null for a frame
/// without a model or blocks.
SignedReasoning? signedReasoningFromFrame(Object? data, String prefixDigest) {
  if (data is! Map) return null;
  final model = data['model'];
  final blocks = data['blocks'];
  if (model is! String || model.isEmpty || blocks is! List) return null;
  final record = SignedReasoning.fromJson(<String, dynamic>{
    'model': model,
    'prefix': prefixDigest,
    'blocks': blocks,
  });
  if (record == null || record.blocks.isEmpty) return null;
  return record;
}

/// A stored record in either form (a map, or its JSON string on a message
/// map), or null.
SignedReasoning? decodeSignedReasoning(Object? raw) {
  if (raw is String) {
    if (raw.isEmpty) return null;
    try {
      return SignedReasoning.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }
  return SignedReasoning.fromJson(raw);
}

/// [history] without any stored or replayed reasoning field (for a route
/// that takes none). The same list when no entry carries one.
List<Map<String, dynamic>> withoutStoredReasoning(
  List<Map<String, dynamic>> history,
) => history.any(_carriesReasoning)
    ? [for (final entry in history) _withoutReasoning(entry)]
    : history;

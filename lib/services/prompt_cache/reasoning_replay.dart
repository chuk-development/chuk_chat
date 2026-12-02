// lib/services/prompt_cache/reasoning_replay.dart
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
// every request, so it is the only place that knows the rebuilt prefix. The
// api_server does not forward `reasoning_details` today (it streams only
// the reasoning text, `routers/ai/multiplex.py`), so nothing is stored yet.
// When the server forwards the blocks, the send path stores a
// [SignedReasoning] with the assistant message and the history builder
// calls [withReplayedReasoning] for each assistant entry.
//
// Pure Dart: no Flutter, no storage.

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Versions the prefix digest. Change it when the digest input changes.
const String kReasoningPrefixSeed = 'chuk-reasoning-prefix-v1';

/// The message field that carries signed reasoning blocks (OpenRouter's
/// name; the server maps it to the provider's form).
const String kReasoningDetailsField = 'reasoning_details';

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

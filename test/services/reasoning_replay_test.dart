// Signed reasoning blocks: replay only to the same model and prefix (#2/#96).

import 'package:chuk_chat/features/chat/prompt_cache/reasoning_replay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final history = <Map<String, dynamic>>[
    {'role': 'user', 'content': 'hi'},
  ];
  String digest(List<Map<String, dynamic>> messages, {String system = 's'}) =>
      requestPrefixDigest(
        systemPrompt: system,
        tools: const [],
        messages: messages,
      );

  test(
    'the digest covers system, tools and messages; key order does not count',
    () {
      final a = digest(history);
      expect(digest(history), a);
      expect(digest(history, system: 't'), isNot(a));
      expect(
        digest([
          ...history,
          {'role': 'user', 'content': 'x'},
        ]),
        isNot(a),
      );
      expect(
        requestPrefixDigest(
          systemPrompt: 's',
          tools: const [],
          messages: [
            {'content': 'hi', 'role': 'user'},
          ],
        ),
        a,
      );
      final chain = PrefixDigestChain(systemPrompt: 's', tools: const [])
        ..addAll([
          ...history,
          {'role': 'assistant', 'content': 'yo'},
        ]);
      expect(chain.digestAt(1), a);
    },
  );

  test('replay only to the same model and prefix; otherwise dropped', () {
    final stored = SignedReasoning(
      modelId: 'm1',
      prefixDigest: digest(history),
      blocks: const [
        {'type': 'reasoning.encrypted', 'data': 'x'},
      ],
    );
    final entry = {'role': 'assistant', 'content': 'a'};
    final same = withReplayedReasoning(
      entry,
      stored,
      modelId: 'm1',
      prefixDigest: digest(history),
    );
    expect(same[kReasoningDetailsField], hasLength(1));
    final otherModel = withReplayedReasoning(
      {
        ...entry,
        kReasoningDetailsField: ['stale'],
      },
      stored,
      modelId: 'm2',
      prefixDigest: digest(history),
    );
    expect(otherModel.containsKey(kReasoningDetailsField), isFalse);
    final otherPrefix = withReplayedReasoning(
      entry,
      stored,
      modelId: 'm1',
      prefixDigest: 'other',
    );
    expect(otherPrefix.containsKey(kReasoningDetailsField), isFalse);
    expect(entry.containsKey(kReasoningDetailsField), isFalse);
  });

  test('a record without a digest is stale; JSON round trip', () {
    final old = SignedReasoning.fromJson({
      'model': 'm1',
      'blocks': [
        {'a': 1},
      ],
    })!;
    expect(old.replayableTo(modelId: 'm1', prefixDigest: ''), isFalse);
    final r = SignedReasoning(
      modelId: 'm',
      prefixDigest: 'd',
      blocks: const [
        {'a': 1},
      ],
    );
    final back = SignedReasoning.fromJson(r.toJson())!;
    expect(back.replayableTo(modelId: 'm', prefixDigest: 'd'), isTrue);
  });
}

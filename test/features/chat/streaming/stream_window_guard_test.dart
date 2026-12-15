import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/streaming/stream_window_guard.dart';

void main() {
  setUp(StreamWindowGuard.resetForTesting);

  final List<Map<String, String>> rows = <Map<String, String>>[
    <String, String>{'sender': 'user', 'text': 'q'},
    <String, String>{'sender': 'ai', 'text': 'a'},
  ];

  group('canApply', () {
    test('only an answer row in range', () {
      expect(StreamWindowGuard.canApply(rows, 1), isTrue);
      expect(StreamWindowGuard.canApply(rows, 0), isFalse);
      expect(StreamWindowGuard.canApply(rows, 2), isFalse);
      expect(StreamWindowGuard.canApply(rows, -1), isFalse);
    });
  });

  group('rebuildFrom', () {
    test('the snapshot becomes the window, values as strings', () {
      final List<Map<String, String>>? out = StreamWindowGuard.rebuildFrom(
        <Map<String, dynamic>>[
          <String, dynamic>{'sender': 'user', 'text': 'q'},
          <String, dynamic>{'sender': 'user', 'text': 'q2'},
          <String, dynamic>{
            'sender': 'ai',
            'text': 'live text',
            'tps': 12.5,
            'gone': null,
          },
        ],
        2,
      );
      expect(out, isNotNull);
      expect(out, hasLength(3));
      expect(out?[2]['text'], 'live text');
      expect(out?[2]['tps'], '12.5');
      expect(out?[2].containsKey('gone'), isFalse);
    });

    test('no snapshot, or no answer at the index: no rebuild', () {
      expect(StreamWindowGuard.rebuildFrom(null, 1), isNull);
      expect(
        StreamWindowGuard.rebuildFrom(<Map<String, dynamic>>[
          <String, dynamic>{'sender': 'user', 'text': 'q'},
        ], 0),
        isNull,
      );
      expect(
        StreamWindowGuard.rebuildFrom(<Map<String, dynamic>>[], 3),
        isNull,
      );
    });
  });

  group('mayRebuild', () {
    test('once per gap per chat, first reason kept', () {
      final DateTime t0 = DateTime(2026, 12, 2, 10);
      expect(StreamWindowGuard.mayRebuild('c', 'first', now: t0), isTrue);
      expect(
        StreamWindowGuard.mayRebuild(
          'c',
          'second',
          now: t0.add(const Duration(milliseconds: 500)),
        ),
        isFalse,
      );
      expect(StreamWindowGuard.mayRebuild('other', 'x', now: t0), isTrue);
      expect(
        StreamWindowGuard.mayRebuild(
          'c',
          'third',
          now: t0.add(StreamWindowGuard.minGap),
        ),
        isTrue,
      );
      expect(StreamWindowGuard.firstError, 'first');
    });
  });
}

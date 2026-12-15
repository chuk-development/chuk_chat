// The growing-text scans (CHAT-228) must give exactly what a full regex scan
// gives, for streams (each text extends the last) and for texts that do not
// (shorter, replaced, unrelated).

import 'dart:math';

import 'package:chuk_chat/features/chat/messages/growing_text_scan.dart';
import 'package:flutter_test/flutter_test.dart';

final RegExp _start = RegExp(
  r'<\s*(chart|map|email|weather|news|image|diff)\b',
  caseSensitive: false,
);
final RegExp _block = RegExp(
  r'<\s*(chart|map|email|weather|news|image|diff)\s*>([\s\S]*?)<\s*/\s*\1\s*>',
  multiLine: true,
  caseSensitive: false,
);
final RegExp _opener = RegExp(
  r'<\s*(chart|map|email|weather|news|image|diff)\s*>',
  caseSensitive: false,
);
final RegExp _word = RegExp('openui', caseSensitive: false);

const List<String> _pieces = <String>[
  'text ',
  '\n',
  '<chart>{"a":1}</chart>',
  '<chart>',
  '</chart>',
  '< map >',
  '</ map>',
  '<map>x',
  '</map>',
  '<charts>',
  '<chart',
  's',
  '<',
  ' ',
  '<news>n</news>',
  '<email>',
  'OpenUI ',
  'open',
  'ui',
  'List<int> ',
  '<image>i</image>',
  '<DIFF>d</diff>',
];

String _doc(Random r) {
  final StringBuffer sb = StringBuffer();
  final int n = 5 + r.nextInt(40);
  for (int i = 0; i < n; i++) {
    sb.write(_pieces[r.nextInt(_pieces.length)]);
  }
  return sb.toString();
}

void _check(
  GrowingTagStartScan start,
  GrowingBlockScan block,
  GrowingWordScan word,
  String t,
) {
  expect(start.hasMatch(t), _start.hasMatch(t), reason: t);
  expect(word.hasMatch(t), _word.hasMatch(t), reason: t);
  final List<String> want = <String>[
    for (final RegExpMatch m in _block.allMatches(t))
      '${m.start}:${m.end}:${m[1]}:${m[2]}',
  ];
  final List<String> got = <String>[
    for (final RegExpMatch m in block.allMatches(t))
      '${m.start}:${m.end}:${m[1]}:${m[2]}',
  ];
  expect(got, want, reason: t);
}

void main() {
  test('streams: every prefix in order', () {
    final Random r = Random(228);
    for (int d = 0; d < 300; d++) {
      final GrowingTagStartScan start = GrowingTagStartScan(_start);
      final GrowingBlockScan block = GrowingBlockScan(_block, _opener);
      final GrowingWordScan word = GrowingWordScan(_word, 6);
      final String text = _doc(r);
      for (int end = 0; end <= text.length; end += 1 + r.nextInt(4)) {
        _check(start, block, word, text.substring(0, end));
      }
    }
  });

  test('texts in any order, several at once', () {
    final Random r = Random(7);
    final GrowingTagStartScan start = GrowingTagStartScan(_start);
    final GrowingBlockScan block = GrowingBlockScan(_block, _opener);
    final GrowingWordScan word = GrowingWordScan(_word, 6);
    final List<String> docs = <String>[for (int i = 0; i < 12; i++) _doc(r)];
    for (int i = 0; i < 4000; i++) {
      final String d = docs[r.nextInt(docs.length)];
      _check(start, block, word, d.substring(0, r.nextInt(d.length + 1)));
    }
  });
}

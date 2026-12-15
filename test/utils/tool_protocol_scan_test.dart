// The incremental protocol scan in tool_parser.dart (CHAT-228) must never
// change a result: for any text, `stripToolCallBlocksForDisplay` and
// `hasToolCallStartMarker` give the same answer with the scan as with their
// full regex path. Checked on every prefix of random streams built from
// protocol fragments, prose and code, in stream order (so the remembered
// scans are used) and in random order.

import 'dart:math';

import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const List<String> _pieces = <String>[
  'Hello world. ',
  'The answer is 42.\n',
  '\n\n',
  '\n',
  'List<int> values = <int>[];\n',
  'Map<String, List<T>> m;\n',
  'if (a < b) return;\n',
  'x <= y ',
  '<div class="x">html</div>',
  '<br>',
  '</p>',
  '```dart\n',
  '```\n',
  '`inline <tool_calls> code`',
  '<tool_call>{"name":"web_search","arguments":{"q":"x"}}</tool_call>',
  '<tool_call>{"name":"x"',
  '<TOOL_CALL>',
  '<web_search>{"query":"k"}</web_search>',
  '<web_search>',
  '<foo_bar>keep</foo_bar>',
  '<my_component/>',
  '<|tool_calls_section_begin|>',
  '<|tool_call_begin|>',
  '<｜tool▁calls▁begin｜>',
  '<|python_tag|>',
  '<',
  '<<',
  ' < ',
  '\n<\n',
  '  <  \n',
  '\t<\r\n',
  ' < ',
  '<previous_tool_results>old</previous_tool_results>',
  '<<previous_tool_results>',
  '< previous_tool_results >',
  '<artifact title="t">body</artifact>',
  '< artifact',
  '<minimax:tool_call>',
  '<minimax : invoke name="a">',
  '<invoke name="get">\n<parameter name="k">v</parameter>\n</invoke>',
  '<function_calls>',
  '<tool_calls>[]</tool_calls>',
  '<toolcall>',
  '<Invoke',
  '<invoked>',
  '<int',
  '[TOOL_CALLS]',
  '[tool_calls] ',
  '[TOOL_CA',
  'LLS]',
  '<ınvoke>',
  '< invoke>',
  '<: invoke>',
  '<ns.x-y:tool_calls>',
  'äöü ß ',
  '> quote\n',
];

/// Pieces that are not protocol on their own.
const List<String> _inertPieces = <String>[
  'Hello world. ',
  '\n\n',
  'List<int> values = <int>[];\n',
  'Map<String, List<T>> m;\n',
  'if (a < b) return;\n',
  '<div class="x">html</div>',
  '</p>',
  '```dart\n',
  '`code`',
  '<foo_bar>keep</foo_bar>',
  '<int',
  '<invoked>',
  'äöü ß ',
  '<: x>',
];

/// Mostly prose and code; one piece in [rarity] is from the full set.
String _doc(Random r, int bytes, {int rarity = 1}) {
  final StringBuffer sb = StringBuffer();
  while (sb.length < bytes) {
    sb.write(
      r.nextInt(rarity) == 0
          ? _pieces[r.nextInt(_pieces.length)]
          : _inertPieces[r.nextInt(_inertPieces.length)],
    );
    if (r.nextInt(3) == 0) sb.write('word ' * r.nextInt(8));
  }
  return sb.toString();
}

void _expectSame(String s) {
  debugBypassProtocolScan = true;
  final String fullStrip = stripToolCallBlocksForDisplay(s);
  final String fullStripComplete = stripToolCallBlocksForDisplay(
    s,
    stripIncomplete: false,
  );
  final bool fullMarker = hasToolCallStartMarker(s);
  debugBypassProtocolScan = false;
  expect(stripToolCallBlocksForDisplay(s), fullStrip, reason: s);
  expect(
    stripToolCallBlocksForDisplay(s, stripIncomplete: false),
    fullStripComplete,
    reason: s,
  );
  expect(hasToolCallStartMarker(s), fullMarker, reason: s);
}

void main() {
  tearDown(() {
    debugBypassProtocolScan = false;
    clearToolProtocolScanCache();
  });

  test('every stream prefix: same result as the full path', () {
    final Random r = Random(228);
    for (int doc = 0; doc < 30; doc++) {
      final String text = _doc(r, 200 + r.nextInt(1800));
      int end = 0;
      while (end < text.length) {
        end = min(text.length, end + 1 + r.nextInt(24));
        _expectSame(text.substring(0, end));
      }
    }
  });

  test('mostly inert streams: same result on every prefix', () {
    final Random r = Random(1228);
    for (int doc = 0; doc < 12; doc++) {
      final String text = _doc(r, 1100 + r.nextInt(900), rarity: 60);
      int end = 0;
      while (end < text.length) {
        end = min(text.length, end + 1 + r.nextInt(24));
        _expectSame(text.substring(0, end));
      }
    }
  });

  test('random order and unrelated texts in between', () {
    final Random r = Random(7);
    final List<String> texts = <String>[
      for (int i = 0; i < 30; i++) _doc(r, 1100 + r.nextInt(2000)),
    ];
    for (int i = 0; i < 300; i++) {
      final String t = texts[r.nextInt(texts.length)];
      _expectSame(t.substring(0, r.nextInt(t.length + 1)));
    }
  });

  test('a long inert answer is only trimmed, with no marker', () {
    final String code = '${'final List<int> xs = <int>[]; // a < b\n' * 200}\n';
    expect(stripToolCallBlocksForDisplay('  $code'), code.trim());
    expect(hasToolCallStartMarker(code), isFalse);
    // A protocol opener appended later is still found.
    final String withCall = '$code<tool_call>{"name":"x"}';
    expect(hasToolCallStartMarker(withCall), isTrue);
    expect(stripToolCallBlocksForDisplay(withCall), code.trim());
  });
}

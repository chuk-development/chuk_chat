// Benchmark: the cost of one streaming UI update of a long answer (CHAT-228).
//
// The stream flushes about every 33 ms (`deliverUpdate` in
// streaming_manager_io.dart). Each flush runs, on the whole answer so far:
// - upstream: `hasToolCallStartMarker` and `stripToolCallBlocksForDisplay`
//   (the send logic's `onUpdate`),
// - the bubble: its own strip, the visual-block checks, `MarkdownMessage`
//   (answer-block split, table split, phone links, markdown parse, widgets),
// - Flutter: build, layout and paint of the changed bubble.
//
// This file feeds a ~32 KB answer (lists, tables, code with generics, alerts,
// `::: steps`) in 8..40 character steps through the same code, in order, and
// reports the median cost per update near 10 %, 50 % and 90 % of the answer
// plus the total over the stream.
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/streaming_render_bench.dart
//
// Times are JIT debug-mode times (flutter test), so absolute numbers are
// higher than a release build; the ratios are what counts.

import 'dart:io' show Platform;

import 'package:chuk_chat/features/chat/messages/answer_blocks/answer_blocks_parser.dart';
import 'package:chuk_chat/shared/text/phone_linkify.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as m;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/streaming_answer_fixture.dart';

double _median(List<double> xs) {
  if (xs.isEmpty) return 0;
  final List<double> s = <double>[...xs]..sort();
  return s[s.length ~/ 2];
}

/// Median of the samples in a window of [half] updates around [fraction].
double _at(List<double> xs, double fraction, {int half = 15}) {
  final int c = (xs.length * fraction).round().clamp(0, xs.length - 1);
  final int a = (c - half).clamp(0, xs.length);
  final int b = (c + half).clamp(0, xs.length);
  return _median(xs.sublist(a, b));
}

double _sum(List<double> xs) => xs.fold<double>(0, (a, b) => a + b);

String _row(String name, List<double> us) =>
    '${name.padRight(26)} '
    '${(_at(us, 0.1) / 1000).toStringAsFixed(3).padLeft(9)} '
    '${(_at(us, 0.5) / 1000).toStringAsFixed(3).padLeft(9)} '
    '${(_at(us, 0.9) / 1000).toStringAsFixed(3).padLeft(9)} '
    '${(_sum(us) / 1000).toStringAsFixed(1).padLeft(10)}';

const String _header =
    'stage (ms)                       10%       50%       90%   total ms';

List<double> _timeEach(List<String> inputs, void Function(String) body) {
  final List<double> out = <double>[];
  final Stopwatch sw = Stopwatch();
  for (final String s in inputs) {
    sw
      ..reset()
      ..start();
    body(s);
    sw.stop();
    out.add(sw.elapsedMicroseconds.toDouble());
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // BENCH_BYTES shortens the answer for a quick run.
  final int bytes =
      int.tryParse(Platform.environment['BENCH_BYTES'] ?? '') ?? 32 * 1024;
  final String answer = longAnswer(bytes: bytes);
  final List<String> prefixes = streamPrefixes(answer);

  test('pure stages, ${answer.length} chars, ${prefixes.length} updates', () {
    // Warm up the JIT on a short stream first.
    for (final String s in prefixes.take(200)) {
      hasToolCallStartMarker(s);
      stripToolCallBlocksForDisplay(s);
    }
    final List<double> upstream = _timeEach(prefixes, (String s) {
      hasToolCallStartMarker(s);
      stripToolCallBlocksForDisplay(s);
    });
    final List<String> display = <String>[
      for (final String s in prefixes) stripToolCallBlocksForDisplay(s),
    ];
    final List<double> bubbleStrip = _timeEach(
      display,
      stripToolCallBlocksForDisplay,
    );
    final List<double> answerSplit = _timeEach(display, splitAnswerBlocks);
    final List<double> linkify = _timeEach(display, linkifyPhoneNumbers);
    final List<double> parse = _timeEach(display, (String s) {
      m.Document(
        extensionSet: m.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
        inlineSyntaxes: <m.InlineSyntax>[LatexSyntax()],
      ).parseLines(s.split('\n'));
    });
    // ignore: avoid_print
    print(
      '\n$_header\n'
      '${_row('upstream strip+marker', upstream)}\n'
      '${_row('bubble strip', bubbleStrip)}\n'
      '${_row('answer-block split', answerSplit)}\n'
      '${_row('phone linkify', linkify)}\n'
      '${_row('markdown parse (full)', parse)}',
    );
  });

  // BENCH_NOSEL=1: no SelectionArea over the bubble, to show its share.
  final bool selection = Platform.environment['BENCH_NOSEL'] != '1';

  testWidgets(
    'MessageBubble stream, ${answer.length} chars',
    (tester) async {
      MarkdownMessage.debugDisableIncremental =
          Platform.environment['BENCH_OLD'] == '1';
      await _streamBubble(
        tester,
        'MessageBubble stream, the whole answer',
        prefixes,
        selection: selection,
      );
    },
    // Semantics are off in the app unless an accessibility service runs.
    semanticsEnabled: false,
  );

  testWidgets('flat column: frame cost by block count', (tester) async {
    final StringBuffer out = StringBuffer(
      '\nflat column, only the last block grows (median ms per frame)\n',
    );
    for (final int n in <int>[25, 100, 200, 400, 800]) {
      final double us = await _flatColumnFrameUs(tester, n);
      out.writeln(
        '${'$n blocks'.padRight(12)} ${(us / 1000).toStringAsFixed(3)}',
      );
    }
    // ignore: avoid_print
    print(out);
  }, semanticsEnabled: false);

  // The floor: the same updates, but the bubble only ever holds the block
  // being written (the text after the last blank line). A renderer that did
  // no work at all for the finished blocks could not be cheaper than this:
  // the open block is parsed, built, laid out and painted, and the bubble
  // around it is built, on every update.
  testWidgets('floor: the bubble with only the open block', (tester) async {
    MarkdownMessage.debugDisableIncremental = false;
    await _streamBubble(tester, 'floor (only the open block)', <String>[
      for (final String p in prefixes) p.substring(p.lastIndexOf('\n\n') + 1),
    ], selection: selection);
  }, semanticsEnabled: false);
}

/// What a flat column of [count] finished blocks costs per frame when only
/// its last block grows: the element walk, the layout pass and the paint
/// pass over every child. This is what the unchanged widget tree (one
/// Column, one child per block, rule 4 of CHAT-228) leaves per update even
/// when no finished block is parsed, built, laid out or painted again.
Future<double> _flatColumnFrameUs(WidgetTester tester, int count) async {
  final ValueNotifier<int> grow = ValueNotifier<int>(0);
  final List<Widget> blocks = <Widget>[
    for (int i = 0; i < count; i++)
      RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text('Block $i with a line of text that is long enough.'),
        ),
      ),
  ];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 820,
            child: ValueListenableBuilder<int>(
              valueListenable: grow,
              builder: (_, int n, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ...blocks,
                  RepaintBoundary(child: Text('tail ' * (n + 1))),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  final List<double> us = <double>[];
  final Stopwatch sw = Stopwatch();
  for (int i = 0; i < 120; i++) {
    sw
      ..reset()
      ..start();
    grow.value++;
    await tester.pump();
    sw.stop();
    if (i >= 20) us.add(sw.elapsedMicroseconds.toDouble());
  }
  return _median(us);
}

/// Streams [prefixes] (raw model output) through the send logic's strip and
/// a [MessageBubble], one frame per update, and prints the cost per stage.
Future<void> _streamBubble(
  WidgetTester tester,
  String title,
  List<String> prefixes, {
  required bool selection,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  // Only the bubble rebuilds per update, as with the chat screen's
  // setState; the app around it stays.
  final ValueNotifier<(String, bool)> state = ValueNotifier<(String, bool)>((
    '',
    true,
  ));
  final Widget list = SingleChildScrollView(
    child: SizedBox(
      width: 820,
      child: ValueListenableBuilder<(String, bool)>(
        valueListenable: state,
        builder: (context, value, _) => _LayoutProbe(
          child: MessageBubble(
            message: value.$1,
            isUser: false,
            messageId: 'bench',
            isStreamingMessage: value.$2,
            useSharedSelectionArea: true,
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      // The chat list has one SelectionArea over all bubbles
      // (chat_message_list_item.dart: useSharedSelectionArea).
      home: Scaffold(body: selection ? SelectionArea(child: list) : list),
    ),
  );

  // Warm the JIT up on the first part of the stream, so the first measured
  // updates do not pay for compiling the code (the same for every run).
  for (final String raw in prefixes.take(300)) {
    state.value = (stripToolCallBlocksForDisplay(raw), true);
    await tester.pump();
  }
  state.value = ('', true);
  await tester.pump();
  MarkdownMessage.debugIncrementalUpdates = 0;
  MarkdownMessage.debugFullRenders = 0;

  final List<double> upstream = <double>[];
  final List<double> build = <double>[];
  final List<double> markdown = <double>[];
  final List<double> layout = <double>[];
  final List<double> paint = <double>[];
  final Stopwatch sw = Stopwatch();
  for (final String raw in prefixes) {
    sw
      ..reset()
      ..start();
    final bool working = hasToolCallStartMarker(raw);
    final String display = working ? '' : stripToolCallBlocksForDisplay(raw);
    sw.stop();
    upstream.add(sw.elapsedMicroseconds.toDouble());

    // One frame: build, then layout and paint. The probe notes when the
    // layout and the paint phase start.
    final int mdBefore = MarkdownMessage.debugIncrementalMicros;
    sw
      ..reset()
      ..start();
    _LayoutProbe.clock = sw;
    state.value = (display, true);
    await tester.pump();
    sw.stop();
    markdown.add((MarkdownMessage.debugIncrementalMicros - mdBefore) * 1.0);
    final double layoutStart = _LayoutProbe.layoutStartedUs.toDouble();
    final double paintStart = _LayoutProbe.paintStartedUs.toDouble();
    build.add(layoutStart);
    layout.add(paintStart - layoutStart);
    paint.add(sw.elapsedMicroseconds - paintStart);
  }
  final List<double> total = <double>[
    for (int i = 0; i < prefixes.length; i++)
      upstream[i] + build[i] + layout[i] + paint[i],
  ];

  sw
    ..reset()
    ..start();
  state.value = (prefixes.last, false);
  await tester.pump();
  sw.stop();
  final double finish = sw.elapsedMicroseconds / 1000;

  // ignore: avoid_print
  print(
    '\n$title (${prefixes.length} updates; markdown updates: '
    '${MarkdownMessage.debugIncrementalUpdates} incremental, '
    '${MarkdownMessage.debugFullRenders} whole'
    '${selection ? '' : '; no SelectionArea'})\n'
    '$_header\n'
    '${_row('upstream strip+marker', upstream)}\n'
    '${_row('build (bubble+markdown)', build)}\n'
    '${_row('  of which md incremental', markdown)}\n'
    '${_row('layout', layout)}\n'
    '${_row('paint (+selection)', paint)}\n'
    '${_row('TOTAL per update', total)}\n'
    'finish (streaming -> done): ${finish.toStringAsFixed(2)} ms',
  );
  expect(tester.takeException(), isNull);
}

/// Marks itself for layout on every build, so its `performLayout` runs first
/// in the layout phase of each frame and notes when that phase began.
class _LayoutProbe extends SingleChildRenderObjectWidget {
  const _LayoutProbe({required super.child});

  static Stopwatch? clock;
  static int layoutStartedUs = 0;
  static int paintStartedUs = 0;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderProbe();

  @override
  void updateRenderObject(BuildContext context, _RenderProbe renderObject) {
    renderObject
      ..markNeedsLayout()
      ..markNeedsPaint();
  }
}

class _RenderProbe extends RenderProxyBox {
  @override
  void performLayout() {
    _LayoutProbe.layoutStartedUs = _LayoutProbe.clock?.elapsedMicroseconds ?? 0;
    super.performLayout();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _LayoutProbe.paintStartedUs = _LayoutProbe.clock?.elapsedMicroseconds ?? 0;
    super.paint(context, offset);
  }
}

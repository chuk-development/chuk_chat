import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/controllers/chat_scroll_mixin.dart';

/// Who moves the chat while an answer streams in.
///
/// The owner's rules: a reader who scrolls up is left alone until they come
/// back to the end themselves, and a long answer is followed only until its
/// question reaches the top, so its start stays in view. The harness is the
/// desktop transcript in small: the mixin, the bottom-anchored transcript,
/// the scroll listener, the layout-change hook and the per-token pin.
void main() {
  const double viewport = 600;
  const double topInset = 10;

  Future<_HarnessState> pumpHarness(
    WidgetTester tester, {
    bool anchored = true,
    int history = 30,
    Key? key,
  }) async {
    final GlobalKey<_HarnessState> harness = GlobalKey<_HarnessState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: key,
              height: viewport,
              width: 800,
              child: _Harness(
                key: harness,
                anchored: anchored,
                history: history,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return harness.currentState!;
  }

  /// The top of row [index] relative to the list's top edge.
  double rowTop(WidgetTester tester, int index) {
    final Rect list = tester.getRect(find.byType(Scrollable));
    return tester.getRect(find.byKey(ValueKey<int>(index))).top - list.top;
  }

  /// [count] tokens, one frame each.
  Future<void> stream(WidgetTester tester, _HarnessState s, int count) async {
    for (int i = 0; i < count; i++) {
      s.token();
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// One mouse-wheel notch, and the frames of its glide.
  Future<void> wheel(WidgetTester tester, double dy) async {
    final TestPointer mouse = TestPointer(7, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(const Offset(400, 300)));
    await tester.sendEventToBinding(mouse.scroll(Offset(0, dy)));
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  for (final bool anchored in <bool>[true, false]) {
    final String list = anchored ? 'anchored transcript' : 'plain list';

    testWidgets('$list: a list that gets shorter does not catch a reader '
        'who scrolled up', (tester) async {
      final s = await pumpHarness(tester, anchored: anchored);
      s.open();
      await tester.pumpAndSettle();
      s.send();
      s.setTyping(true);
      await stream(tester, s, 5);
      final ScrollPosition position = s.scrollController.position;
      expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));

      // Up one notch, less than the typing row is tall.
      await wheel(tester, -53);
      expect(s.isStickyBottom, isFalse);

      // The dots go away: the end moves up past the reader, the list clamps
      // at the new end. That is not the reader coming back.
      s.setTyping(false);
      await tester.pump();
      await tester.pump();
      final double held = position.pixels;

      await stream(tester, s, 30);
      expect(s.isStickyBottom, isFalse);
      expect(
        position.pixels,
        closeTo(held, 0.5),
        reason: 'the next tokens must not drag the reader down',
      );
    });

    testWidgets('$list: an arrow-key step up lets go at any distance', (
      tester,
    ) async {
      final s = await pumpHarness(tester, anchored: anchored);
      s.open();
      await tester.pumpAndSettle();
      s.send();
      await stream(tester, s, 5);
      final ScrollPosition position = s.scrollController.position;

      // What ScrollAction does for the arrow keys: a short animation that
      // leaves the scroll direction idle, 50 px, inside the old 100 px band.
      unawaited(
        position.moveTo(
          position.pixels - 50,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
        ),
      );
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(s.isStickyBottom, isFalse);
      final double held = position.pixels;

      await stream(tester, s, 30);
      expect(position.pixels, closeTo(held, 0.5));
    });

    testWidgets('$list: a long answer stops with its question at the top', (
      tester,
    ) async {
      final s = await pumpHarness(tester, anchored: anchored);
      s.open();
      await tester.pumpAndSettle();
      final int question = s.send();
      await tester.pumpAndSettle();

      // About four screens of answer.
      await stream(tester, s, 480);
      final ScrollPosition position = s.scrollController.position;
      expect(
        rowTop(tester, question),
        closeTo(topInset, 1),
        reason: 'the follow stops when the question reaches the top',
      );
      expect(position.maxScrollExtent - position.pixels, greaterThan(1000));
      expect(
        s.scrollToBottomVisible.value,
        isTrue,
        reason: 'the jump button takes the reader to the end',
      );

      // The answer ends; its settle keeps the start in view too.
      final double held = position.pixels;
      s.finish();
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(held, 0.5));
    });

    testWidgets('$list: past the stop the reader is followed to the end '
        'again', (tester) async {
      final s = await pumpHarness(tester, anchored: anchored);
      s.open();
      await tester.pumpAndSettle();
      s.send();
      await tester.pumpAndSettle();
      await stream(tester, s, 480);
      final ScrollPosition position = s.scrollController.position;
      expect(position.maxScrollExtent - position.pixels, greaterThan(1000));

      // The jump button.
      s.scrollChatToBottom(force: true);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
      expect(s.isStickyBottom, isTrue);

      await stream(tester, s, 40);
      expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
    });

    testWidgets('$list: a short answer is still followed to its end', (
      tester,
    ) async {
      final s = await pumpHarness(tester, anchored: anchored);
      s.open();
      await tester.pumpAndSettle();
      s.send();
      await stream(tester, s, 40);
      s.finish();
      await tester.pumpAndSettle();
      final ScrollPosition position = s.scrollController.position;
      expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
      expect(s.isStickyBottom, isTrue);
    });
  }

  testWidgets('a remounted screen opens where the reader was', (tester) async {
    // An Agents replay mounts a new chat screen for the same thread right
    // after a run; a new screen used to open at the very end.
    final s = await pumpHarness(tester, key: const ValueKey<int>(1));
    s.open();
    await tester.pumpAndSettle();
    for (int i = 0; i < 6; i++) {
      await wheel(tester, -150);
    }
    expect(s.isStickyBottom, isFalse);
    await tester.pumpAndSettle();
    const int row = 24;
    final double before = rowTop(tester, row);

    // A new screen for the same chat, which opens it the way the chat
    // screens do with rows in the cache: in initState, in the frame of the
    // remount, before the old screen is disposed.
    final GlobalKey<_HarnessState> next = GlobalKey<_HarnessState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: const ValueKey<int>(2),
              height: viewport,
              width: 800,
              child: _Harness(
                key: next,
                anchored: true,
                history: 30,
                openOnInit: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(rowTop(tester, row), closeTo(before, 0.5));
    expect(next.currentState!.isStickyBottom, isFalse);
    final ScrollPosition position =
        next.currentState!.scrollController.position;
    expect(position.maxScrollExtent - position.pixels, greaterThan(100));
  });

  testWidgets('a chat opened later opens at its end as always', (tester) async {
    final s = await pumpHarness(tester, key: const ValueKey<int>(1));
    s.open();
    await tester.pumpAndSettle();
    for (int i = 0; i < 6; i++) {
      await wheel(tester, -150);
    }
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    // Not a remount: the reader left the chat and comes back.
    await tester.pump(const Duration(seconds: 1));

    final s2 = await pumpHarness(tester, key: const ValueKey<int>(2));
    s2.open();
    await tester.pumpAndSettle();
    final ScrollPosition position = s2.scrollController.position;
    expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
  });
}

class _Harness extends StatefulWidget {
  const _Harness({
    super.key,
    required this.anchored,
    required this.history,
    this.openOnInit = false,
  });

  final bool anchored;
  final int history;

  /// Open the chat in initState, as the chat screens do with cached rows.
  final bool openOnInit;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> with ChatScrollMixin<_Harness> {
  late final List<Map<String, String>> rows = <Map<String, String>>[
    for (int i = 0; i < widget.history; i++)
      <String, String>{'sender': i.isEven ? 'user' : 'ai', 'text': 'x' * 200},
  ];
  bool streaming = false;
  bool typing = false;

  @override
  bool get anchoredTranscript => widget.anchored;

  @override
  List<Map<String, String>> get transcriptRows => rows;

  @override
  bool get transcriptStreaming => streaming;

  @override
  int get followAnchorRow =>
      rows.lastIndexWhere((Map<String, String> r) => r['sender'] == 'user');

  @override
  String? get scrollMemoryKey => 'chat-1';

  @override
  void initState() {
    super.initState();
    scrollController.addListener(onScrollChanged);
    if (widget.openOnInit) scrollChatToBottom(force: true, animate: false);
  }

  @override
  void dispose() {
    scrollController.removeListener(onScrollChanged);
    scrollController.dispose();
    super.dispose();
  }

  /// What the chat screens do once a chat's rows are in place.
  void open() {
    setState(() {});
    scrollChatToBottom(force: true, animate: false);
  }

  /// A question and the empty answer under it, as a send adds them, and
  /// the send's scroll. Returns the question's row.
  int send() {
    setState(() {
      rows.add(<String, String>{'sender': 'user', 'text': 'a question'});
      rows.add(<String, String>{'sender': 'ai', 'text': ''});
      streaming = true;
    });
    scrollChatToBottom(force: true);
    return rows.length - 2;
  }

  /// One more token in the answer: a new map, as the chat screens write it.
  void token() {
    final Map<String, String> answer = Map<String, String>.from(rows.last);
    answer['text'] = '${answer['text']}abcdefghij';
    setState(() => rows[rows.length - 1] = answer);
    pinToBottomDuringStream();
  }

  void setTyping(bool value) => setState(() => typing = value);

  void finish() {
    setState(() => streaming = false);
    settleScrollToBottomIfSticky();
  }

  Widget _row(BuildContext context, int i) {
    if (i >= rows.length) {
      return const SizedBox(key: ValueKey<String>('typing'), height: 120);
    }
    final double height = 40 + rows[i]['text']!.length * 0.5;
    return SizedBox(
      key: ValueKey<int>(i),
      height: height,
      child: Text('row $i'),
    );
  }

  @override
  Widget build(BuildContext context) {
    const EdgeInsets padding = EdgeInsets.fromLTRB(0, 10, 0, 120);
    final int count = rows.length + (typing ? 1 : 0);
    transcriptTopInset = padding.top;
    transcriptBottomInset = padding.bottom;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        scheduleScrollMetricsChanged();
        return false;
      },
      child: widget.anchored
          ? buildAnchoredTranscript(
              split: resolveTranscriptSplit(),
              itemCount: count,
              padding: padding,
              itemBuilder: _row,
              scrollCacheExtent: const ScrollCacheExtent.pixels(360),
              addAutomaticKeepAlives: true,
            )
          : ListView.builder(
              controller: scrollController,
              padding: padding,
              itemCount: count,
              itemBuilder: _row,
            ),
    );
  }
}

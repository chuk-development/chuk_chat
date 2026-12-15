// The phone chat must keep its length while the reader scrolls (CHAT-260),
// like the desktop chat (`chat_scroll_extent_stability_test.dart`).
//
// The real phone screen (`MessengerShell` at 412 px) with a long Agents
// thread. Every row reports its height to a RowExtentCache and the
// transcript's slivers count rows never laid out by that cache. The test
// drags from the bottom to the top and back, so every row has been laid out
// once, and then does it again: on the second trip the scroll extent (and
// with it the scrollbar thumb) must not change at all.

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/row_extent_cache.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

import 'chat_scroll_fixture.dart';
import 'chat_scroll_screen_fixture.dart';
import 'perf_support.dart';

const Timeout _guard = Timeout(Duration(minutes: 5));

void main() {
  setUp(() => debugAgentsChatCoreOverride = true);
  tearDown(() => debugAgentsChatCoreOverride = null);
  ChatOrigin.agentsEnabled = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeDisk disk;

  setUp(() async {
    await resetScreenWorld();
    disk = FakeDisk();
  });

  tearDown(() async {
    await MultiplexSession.shutdown();
    await resetScreenWorld();
  });

  testWidgets('phone chat keeps its length while scrolling a loaded chat', (
    tester,
  ) async {
    silenceUnrelatedPlugins(tester);
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ScrollableState scrollable = await mountRealScreenThread(
      tester,
      disk,
      transcript: scrollPerfTranscript().take(80).toList(),
    );
    final ScrollPosition position = scrollable.position;
    final Finder list = find.byWidgetPredicate(
      (w) =>
          w is CustomScrollView &&
          w.center == const ValueKey<String>('chat-transcript-center'),
    );

    // The rows report their heights, and the slivers use them.
    expect(find.byType(RowExtentReporter), findsWidgets);
    final Iterable<SliverList> slivers = tester.widgetList<SliverList>(
      find.descendant(of: list.first, matching: find.byType(SliverList)),
    );
    expect(slivers, isNotEmpty);
    for (final SliverList s in slivers) {
      expect(s.delegate, isA<CachedExtentChildDelegate>());
    }

    final List<double> lengths = <double>[];
    bool sampling = false;
    void sample() {
      if (!sampling) return;
      lengths.add(position.maxScrollExtent - position.minScrollExtent);
      SchedulerBinding.instance.addPostFrameCallback((_) => sample());
    }

    // One trip: to the very top, then to the very bottom, 300 px a frame.
    // The offset is stepped directly, so no row under the finger (a table,
    // a code block) can take the drag.
    Future<void> trip() async {
      Future<void> stepTo(bool up) async {
        for (int f = 0; f < 600; f++) {
          final double target = up
              ? position.minScrollExtent
              : position.maxScrollExtent;
          if ((position.pixels - target).abs() < 0.5) break;
          final double next = up
              ? (position.pixels - 300).clamp(target, position.pixels)
              : (position.pixels + 300).clamp(position.pixels, target);
          position.jumpTo(next);
          await tester.pump(const Duration(milliseconds: 16));
        }
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      await stepTo(true);
      expect(position.pixels, closeTo(position.minScrollExtent, 1));
      await stepTo(false);
      expect(position.pixels, closeTo(position.maxScrollExtent, 1));
    }

    await trip();

    sampling = true;
    sample();
    await trip();
    sampling = false;

    double lo = lengths.first, hi = lengths.first;
    for (final double v in lengths) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    expect(
      hi - lo,
      lessThan(1),
      reason:
          'the loaded chat changed length while scrolling: '
          '${lo.round()} .. ${hi.round()} px',
    );

    await releaseIdleTimers(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, timeout: _guard);
}

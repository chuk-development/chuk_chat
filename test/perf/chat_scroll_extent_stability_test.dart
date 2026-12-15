// The chat list must keep its length while the reader scrolls (CHAT-24,
// CHAT-149, CHAT-260).
//
// The desktop chat (`ChukChatUIDesktop`) with the 330-row perf chat
// (markdown, lists, tables, code, tool calls, a picture on every tenth
// question). The test wheels from the bottom to the top and back, so every
// row has been laid out once, and then does it again. On the second trip
// the chat is fully loaded: the scroll extent (min..max) and with it the
// scrollbar thumb must not change at all, and no row may change height
// after its first layout. On the first trip the length may only move a
// little: rows never laid out are estimated with a scale learned from the
// rows that were.
//
// A failure here means the owner sees the scrollbar thumb change length and
// the list jump while scrolling: see docs/PERFORMANCE.md, "Chat list
// length".

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/messages/row_extent_cache.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';

import 'chat_desktop_perf_fixture.dart';
import 'chat_scroll_screen_fixture.dart';
import 'perf_support.dart';

const Timeout _guard = Timeout(Duration(minutes: 6));

/// Per-frame scroll extent and thumb length of one position.
class _ExtentSampler {
  _ExtentSampler(this.position);

  final ScrollPosition position;
  final List<double> total = <double>[];
  final List<double> thumb = <double>[];
  final List<double> pixels = <double>[];
  bool _on = false;

  void start() {
    _on = true;
    _tick();
  }

  void stop() => _on = false;

  void _tick() {
    if (!_on) return;
    final double length = position.maxScrollExtent - position.minScrollExtent;
    final double viewport = position.viewportDimension;
    total.add(length);
    thumb.add(viewport * viewport / (length + viewport));
    pixels.add(position.pixels);
    SchedulerBinding.instance.addPostFrameCallback((_) => _tick());
  }

  /// Frames in which the length changed by more than half a pixel.
  int get changes {
    int n = 0;
    for (int i = 1; i < total.length; i++) {
      if ((total[i] - total[i - 1]).abs() > 0.5) n++;
    }
    return n;
  }

  double get lengthSpread => _spread(total);
  double get thumbSpread => _spread(thumb);

  static double _spread(List<double> s) {
    if (s.isEmpty) return 0;
    double lo = s.first, hi = s.first;
    for (final double v in s) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    return hi - lo;
  }
}

/// Every row's measured height, by row key, at every layout: a row whose
/// height changes after its first layout is a row that pushes the reader.
class _HeightLog {
  final Map<String, double> first = <String, double>{};
  final Map<String, List<double>> changed = <String, List<double>>{};
}

void main() {
  setUp(() async {
    debugAgentsChatCoreOverride = true;
    await resetScreenWorld();
    MessageRenderCache.debugClearShared();
    MarkdownMessage.clearCaches();
  });
  tearDown(() async {
    debugAgentsChatCoreOverride = null;
    debugRowExtentObserver = null;
    removeDesktopPerfChat();
    await MultiplexSession.shutdown();
    await resetScreenWorld();
  });

  testWidgets('desktop chat keeps its length while scrolling a loaded chat', (
    tester,
  ) async {
    silenceUnrelatedPlugins(tester);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final _HeightLog heights = _HeightLog();
    bool logging = false;
    debugRowExtentObserver = (String key, double height) {
      if (!logging) return;
      final double? was = heights.first[key];
      if (was == null) {
        heights.first[key] = height;
      } else if ((was - height).abs() > 0.5) {
        heights.changed.putIfAbsent(key, () => <double>[was]).add(height);
      }
    };

    seedDesktopPerfChat();
    await tester.pumpWidget(desktopPerfScreen());
    for (int i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final ScrollPosition position = desktopChatPosition(tester);
    final Offset centre = tester.getCenter(find.byType(Scaffold).first);
    final TestPointer mouse = TestPointer(7, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(centre));

    // One trip: wheel to the very top, then to the very bottom. A notch of
    // 160 px every second frame.
    Future<List<double>> trip() async {
      final List<double> ms = <double>[];
      Future<void> wheelTo(bool up) async {
        int still = 0;
        for (int f = 0; f < 4000 && still < 20; f++) {
          final double before = position.pixels;
          if (f.isEven) {
            await tester.sendEventToBinding(
              mouse.scroll(Offset(0, up ? -160 : 160)),
            );
          }
          final Stopwatch w = Stopwatch()..start();
          await tester.pump(const Duration(milliseconds: 16));
          ms.add(w.elapsedMicroseconds / 1000.0);
          still = (position.pixels - before).abs() < 0.01 ? still + 1 : 0;
        }
      }

      await wheelTo(true);
      await wheelTo(false);
      return ms;
    }

    logging = true;
    final _ExtentSampler firstTrip = _ExtentSampler(position)..start();
    final List<double> firstMs = await trip();
    firstTrip.stop();
    final int firstRowChanges = heights.changed.length;
    final Map<String, List<double>> firstChanged = Map<String, List<double>>.of(
      heights.changed,
    );
    heights.changed.clear();

    final _ExtentSampler loaded = _ExtentSampler(position)..start();
    final List<double> loadedMs = await trip();
    loaded.stop();

    int jank(List<double> s) => s.where((double v) => v > 16).length;
    debugPrint(
      'trip 1: frames ${firstMs.length}, jank>16ms ${jank(firstMs)}, '
      'length changes ${firstTrip.changes}, length spread '
      '${firstTrip.lengthSpread.toStringAsFixed(1)} px, thumb spread '
      '${firstTrip.thumbSpread.toStringAsFixed(2)} px, rows that changed '
      'height $firstRowChanges of ${heights.first.length}, length '
      '${firstTrip.total.first.round()} -> ${firstTrip.total.last.round()} '
      '(min ${firstTrip.total.reduce((a, b) => a < b ? a : b).round()}, max '
      '${firstTrip.total.reduce((a, b) => a > b ? a : b).round()})',
    );
    for (final MapEntry<String, List<double>> e in firstChanged.entries.take(
      12,
    )) {
      debugPrint('  row ${e.key}: ${e.value.map((v) => v.round()).toList()}');
    }
    debugPrint(
      'trip 2 (loaded): frames ${loadedMs.length}, jank>16ms '
      '${jank(loadedMs)}, length changes ${loaded.changes}, length spread '
      '${loaded.lengthSpread.toStringAsFixed(1)} px, thumb spread '
      '${loaded.thumbSpread.toStringAsFixed(2)} px, rows that changed height '
      '${heights.changed.length}',
    );
    for (final MapEntry<String, List<double>> e in heights.changed.entries.take(
      12,
    )) {
      debugPrint('  row ${e.key}: ${e.value.map((v) => v.round()).toList()}');
    }

    // A loaded chat: the length and the thumb stand still.
    expect(heights.changed, isEmpty, reason: 'rows changed height on trip 2');
    expect(loaded.changes, 0, reason: 'scroll extent changed on trip 2');
    expect(loaded.thumbSpread, lessThan(0.5));
    // The first trip may refine estimates, but a laid-out row keeps its
    // height: no row grows or shrinks after its first layout.
    expect(firstChanged, isEmpty, reason: 'rows changed height on trip 1');
    // And the estimate for rows not yet seen is calibrated by the rows
    // already measured (RowExtentCache.estimateScale): the length moves by
    // a few percent on the first trip, not by half (before CHAT-260 it grew
    // from 66 000 to 136 000 px, so the thumb kept shrinking).
    final double finalLength = loaded.total.last;
    expect(
      firstTrip.lengthSpread / finalLength,
      lessThan(0.2),
      reason: 'length moved too far while the rows were measured',
    );

    await releaseIdleTimers(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, timeout: _guard);
}

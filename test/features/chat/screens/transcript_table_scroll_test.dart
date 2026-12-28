// CHAT-445: scrolling up a Sidekick thread with long answers and wide tables
// sometimes stuck: the finger moved and the list stood still.
//
// The real phone screen (`MessengerShell`, 412x915, Android's 8 px touch
// slop) with 40-row tables. A drag that goes mostly up or down must move the
// list with the finger, 1:1, whatever is under it and however it started.

import 'dart:math' as math;
import 'dart:ui' show GestureSettings;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_mobile.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

import '../../../perf/chat_scroll_screen_fixture.dart';
import '../../../perf/perf_support.dart';

const Timeout _guard = Timeout(Duration(minutes: 5));
const Duration _frame = Duration(milliseconds: 16);

String _table(int seed) => <String>[
  '| Site | Unterkategorie | Adresse | Notiz |',
  '|---|---|---|---|',
  for (int r = 0; r < 40; r++)
    '| [Site $seed-$r](https://site$r.example.com/) | Curated Recommendations '
        '| site$r.example.com/path | Notiz $r |',
].join('\n');

List<Map<String, String>> _thread() => <Map<String, String>>[
  for (int i = 0; i < 12; i++)
    if (i.isEven)
      <String, String>{'sender': 'user', 'text': 'Frage $i, bitte alles.'}
    else
      <String, String>{
        'sender': 'ai',
        'text':
            '${'Ein Absatz, der auf dem Handy mehrere Zeilen hat. ' * 12}\n\n'
            '## Teil eins\n\n${_table(i)}\n\n'
            '${'Noch ein Absatz zwischen den Tabellen. ' * 10}\n\n'
            '## Teil zwei\n\n${_table(i + 100)}\n\n224 Zeilen, fertig.',
      },
];

/// The transcript's position. Looked up each time: a replay may bring a new
/// screen.
ScrollPosition _list(WidgetTester tester) {
  final Finder list = find.byWidgetPredicate(
    (Widget w) =>
        w is CustomScrollView &&
        w.center == const ValueKey<String>('chat-transcript-center'),
  );
  return tester
      .state<ScrollableState>(
        find
            .descendant(of: list.first, matching: find.byType(Scrollable))
            .first,
      )
      .position;
}

/// A point on screen over a wide table, or over plain text.
Offset _spot(WidgetTester tester, {required bool onTable}) {
  for (double y = 250; y < 700; y += 10) {
    final Offset at = Offset(300, y);
    final bool table = tester
        .hitTestOnBinding(at)
        .path
        .any((HitTestEntry e) => e.target is RenderTable);
    if (table == onTable) return at;
  }
  fail('no ${onTable ? 'table' : 'text'} on screen');
}

/// The Agents thread's chat screen (the Chats half has one of its own).
final Finder _agentsScreen = find.byWidgetPredicate(
  (Widget w) => w is ChukChatUIMobile && '${w.key}'.contains('agents-chat-'),
  skipOffstage: false,
);

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  ChatOrigin.agentsEnabled = true;
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDisk disk;

  setUp(() async {
    debugAgentsChatCoreOverride = true;
    await resetScreenWorld();
    disk = FakeDisk();
  });
  tearDown(() async {
    debugAgentsChatCoreOverride = null;
    await MultiplexSession.shutdown();
    await resetScreenWorld();
  });

  void screenTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (WidgetTester tester) async {
        silenceUnrelatedPlugins(tester);
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1;
        tester.view.gestureSettings = const GestureSettings(
          physicalTouchSlop: 8,
          physicalDoubleTapSlop: 100,
        );
        addTearDown(tester.view.reset);
        await mountRealScreenThread(tester, disk, transcript: _thread());
        await body(tester);
        await releaseIdleTimers(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
      }, timeout: _guard);

  screenTest('a straight drag up the thread is 1:1, slow and fast', (
    WidgetTester tester,
  ) async {
    for (final (double step, int frames) in const <(double, int)>[
      (6, 150),
      (60, 90),
    ]) {
      final TestGesture g = await tester.startGesture(const Offset(200, 300));
      await g.moveBy(const Offset(0, 9));
      await tester.pump(_frame);
      for (int f = 0; f < frames; f++) {
        final double before = _list(tester).pixels;
        await g.moveBy(Offset(0, step));
        await tester.pump(_frame);
        expect(
          before - _list(tester).pixels,
          closeTo(step, 0.5),
          reason: 'frame $f of a drag with $step px per frame',
        );
      }
      await g.up();
      await _settle(tester);
    }
  });

  screenTest('a fling up never stops or turns before its end', (
    WidgetTester tester,
  ) async {
    for (int n = 0; n < 3; n++) {
      final TestGesture g = await tester.startGesture(const Offset(200, 300));
      for (int i = 1; i <= 8; i++) {
        await g.moveBy(
          const Offset(-3, 40),
          timeStamp: Duration(milliseconds: 16 * i),
        );
        await tester.pump(_frame);
      }
      await g.up(timeStamp: const Duration(milliseconds: 136));
      double last = _list(tester).pixels;
      double lastStep = double.infinity;
      for (int f = 0; f < 60; f++) {
        await tester.pump(_frame);
        final double step = last - _list(tester).pixels;
        last = _list(tester).pixels;
        if (f == 0) continue;
        expect(step, lessThanOrEqualTo(lastStep + 1), reason: 'jump at $f');
        expect(step, greaterThanOrEqualTo(-0.01), reason: 'turned at $f');
        if (f < 20) expect(step, greaterThan(1), reason: 'stopped at $f');
        lastStep = step;
      }
      await _settle(tester);
    }
  });

  for (final bool onTable in <bool>[true, false]) {
    screenTest(
      'a slanted or shaky start still scrolls, on a ${onTable ? 'table' : 'text'}',
      (WidgetTester tester) async {
        Offset slant(double degrees, double length) => Offset(
          -math.sin(degrees * math.pi / 180) * length,
          math.cos(degrees * math.pi / 180) * length,
        );
        for (final Offset first in <Offset>[
          // One event of a quick thumb, well past the slop on both axes.
          slant(25, 45),
          slant(40, 25),
          slant(50, 12),
          // A few pixels of roll before the finger goes straight.
          const Offset(-5, 2),
          const Offset(-9, 7),
        ]) {
          _list(tester).jumpTo(_list(tester).minScrollExtent / 2);
          await _settle(tester);
          final double from = _list(tester).pixels;
          final TestGesture g = await tester.startGesture(
            _spot(tester, onTable: onTable),
          );
          await g.moveBy(first);
          await tester.pump(_frame);
          for (int i = 0; i < 20; i++) {
            await g.moveBy(const Offset(0, 10));
            await tester.pump(_frame);
          }
          final double finger = first.dy + 200;
          expect(
            from - _list(tester).pixels,
            // The slop itself is not scrolled.
            inInclusiveRange(finger - 60, finger + 0.5),
            reason: 'started with $first',
          );
          await g.up();
          await _settle(tester);
        }
      },
    );
  }

  screenTest('a sideways drag on a table still pans the table', (
    WidgetTester tester,
  ) async {
    _list(tester).jumpTo(_list(tester).minScrollExtent / 2);
    await _settle(tester);
    final double from = _list(tester).pixels;
    final Offset at = _spot(tester, onTable: true);
    final Finder pans = find.byWidgetPredicate(
      (Widget w) =>
          w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    double panned() => tester
        .widgetList<SingleChildScrollView>(pans)
        .map((SingleChildScrollView w) => w.controller)
        .nonNulls
        .where((ScrollController c) => c.hasClients)
        .fold<double>(0, (double a, ScrollController c) => a + c.offset);
    expect(panned(), 0);
    final TestGesture g = await tester.startGesture(at);
    for (int i = 0; i < 8; i++) {
      await g.moveBy(const Offset(-12, 5));
      await tester.pump(_frame);
    }
    expect(panned(), greaterThan(50));
    expect(_list(tester).pixels, from);
    await g.up();
    await _settle(tester);
  });

  screenTest('a replay in the middle of a drag waits for the finger', (
    WidgetTester tester,
  ) async {
    const String thread = 'host:perf-host';
    // A remount changes the screen's key.
    Key? screen() => tester.widget(_agentsScreen).key;
    final Key? before = screen();
    final TestGesture g = await tester.startGesture(const Offset(200, 300));
    await g.moveBy(const Offset(0, 9));
    await tester.pump(_frame);
    for (int f = 0; f < 40; f++) {
      if (f == 15) {
        await tester.runAsync(
          () => AgentsReplayLoader.instance.appendNotice(thread, 'Hinweis'),
        );
      }
      final double from = _list(tester).pixels;
      await g.moveBy(const Offset(0, 10));
      await tester.pump(_frame);
      expect(from - _list(tester).pixels, closeTo(10, 0.5), reason: 'f$f');
    }
    expect(screen(), before);
    await g.up();
    await _settle(tester);
    // The hand is gone: now the new rows are taken over.
    expect(screen(), isNot(before));
  });
}

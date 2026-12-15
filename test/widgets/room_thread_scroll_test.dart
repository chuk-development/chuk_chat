// CHAT-286: the group thread scrolls like the phone chat. It opens at the
// newest message, follows new ones while the reader is at the bottom, and
// leaves the reader where they are once they scrolled up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/features/chat/composer/composer_metrics.dart';
import 'package:chuk_chat/features/agents/rooms/room_thread_view.dart';

const Key _composerKey = ValueKey<String>('fake-composer');

AgentsRoomTurn _turn(int i) => AgentsRoomTurn(
  round: 1,
  agentId: i.isEven ? 'a' : 'b',
  handle: i.isEven ? 'amber' : 'cobalt',
  text:
      'turn ${i}x says something long enough to wrap over a few lines on a '
      'phone, so forty of them are far taller than one screen.',
);

List<AgentsRoomTurn> _turns(int n) =>
    List<AgentsRoomTurn>.generate(n, _turn, growable: false);

/// A turn's words live in the Markdown renderer's RichText.
Finder _said(int i) => find.textContaining('turn ${i}x', findRichText: true);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<void> pump(WidgetTester tester, List<AgentsRoomTurn> turns) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              Expanded(
                child: RoomThreadView(
                  roomName: 'launch',
                  turns: turns,
                  stop: AgentsRoomStop.noMoreMentions,
                ),
              ),
              // The page's composer sits under the thread.
              const SizedBox(key: _composerKey, height: 80),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('room-thread-list')),
          matching: find.byType(Scrollable),
        ),
      )
      .position;

  double composerTop(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(_composerKey)).dy;

  testWidgets('opens at the bottom: the last message sits above the '
      'composer', (tester) async {
    phone(tester);
    await pump(tester, _turns(40));

    final ScrollPosition p = position(tester);
    expect(p.pixels, closeTo(p.maxScrollExtent, 0.5));
    // The first message is far above, not built on the way down.
    expect(_said(0), findsNothing);
    expect(_said(39), findsOneWidget);
    final Rect last = tester.getRect(_said(39));
    expect(last.top, greaterThanOrEqualTo(0));
    expect(last.bottom, lessThanOrEqualTo(composerTop(tester)));
    // The stop line and the phone chat's gap come after it.
    expect(
      composerTop(tester) - last.bottom,
      greaterThanOrEqualTo(ComposerMetrics.transcriptGap),
    );
  });

  testWidgets('a new message while at the bottom stays in view', (
    tester,
  ) async {
    phone(tester);
    final List<AgentsRoomTurn> turns = _turns(40);
    await pump(tester, turns);
    await pump(tester, <AgentsRoomTurn>[...turns, _turn(40)]);

    final ScrollPosition p = position(tester);
    expect(p.pixels, closeTo(p.maxScrollExtent, 0.5));
    expect(_said(40), findsOneWidget);
    final Rect added = tester.getRect(_said(40));
    expect(added.top, greaterThanOrEqualTo(0));
    expect(added.bottom, lessThanOrEqualTo(composerTop(tester)));
  });

  testWidgets('a new message keeps the place of a reader who scrolled up', (
    tester,
  ) async {
    phone(tester);
    final List<AgentsRoomTurn> turns = _turns(40);
    await pump(tester, turns);

    await tester.drag(
      find.byKey(const ValueKey<String>('room-thread-list')),
      const Offset(0, 600),
    );
    await tester.pumpAndSettle();
    final ScrollPosition p = position(tester);
    expect(p.maxScrollExtent - p.pixels, greaterThan(200));
    final double pixels = p.pixels;
    // A message on screen now, and where it is.
    final Finder seen = _said(36);
    expect(seen, findsOneWidget);
    final double seenTop = tester.getTopLeft(seen).dy;

    await pump(tester, <AgentsRoomTurn>[...turns, _turn(40)]);

    expect(position(tester).pixels, closeTo(pixels, 0.5));
    expect(tester.getTopLeft(seen).dy, closeTo(seenTop, 0.5));
    expect(_said(40), findsNothing);
  });

  testWidgets('a history that arrives after the open lands at the bottom', (
    tester,
  ) async {
    phone(tester);
    await pump(tester, const <AgentsRoomTurn>[]);
    await pump(tester, _turns(40));

    final ScrollPosition p = position(tester);
    expect(p.pixels, closeTo(p.maxScrollExtent, 0.5));
    expect(_said(39), findsOneWidget);
    expect(
      tester.getRect(_said(39)).bottom,
      lessThanOrEqualTo(composerTop(tester)),
    );
  });

  testWidgets('a short thread stays at the top, like a plain list', (
    tester,
  ) async {
    phone(tester);
    await pump(tester, _turns(2));

    final ScrollPosition p = position(tester);
    expect(p.pixels, 0);
    expect(p.minScrollExtent, 0);
    // The first message starts near the top, not at the bottom of the view.
    expect(tester.getTopLeft(_said(0)).dy, lessThan(200));
  });
}

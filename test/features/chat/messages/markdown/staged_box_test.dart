// CHAT-445: a long table that comes into view during a scroll builds its rows
// a few per frame, and its height is right from the first frame on.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/markdown/chuk_table.dart'
    show parseTable;
import 'package:chuk_chat/features/chat/messages/markdown/chuk_table_classic.dart';
import 'package:chuk_chat/features/chat/messages/markdown/staged_box.dart';

Widget _table({required bool wide}) => ChukTableClassic(
  table: parseTable(<String>[
    if (wide) '| Nr | Kategorie | Adresse | Notiz |' else '| Nr | Wert |',
    if (wide) '|---|---|---|---|' else '|---|---|',
    for (int r = 0; r < 60; r++)
      if (wide)
        '| z$r | Curated Recommendations | site$r.example.com/path | Notiz |'
      else
        '| z$r | ok |',
  ])!,
  textColor: Colors.white,
  accentColor: Colors.teal,
);

Future<void> _pump(WidgetTester tester, {required bool wide}) async {
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          cacheExtent: 100,
          children: <Widget>[
            const SizedBox(height: 1500),
            _table(wide: wide),
            const SizedBox(height: 1500),
          ],
        ),
      ),
    ),
  );
}

int _rowsBuilt(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText, skipOffstage: false))
    .where((RichText t) => RegExp(r'^z\d+$').hasMatch(t.text.toPlainText()))
    .length;

void main() {
  for (final bool wide in <bool>[true, false]) {
    final String kind = wide ? 'panning' : 'fitting';

    testWidgets('a long $kind table mounts in steps while the list moves', (
      WidgetTester tester,
    ) async {
      await _pump(tester, wide: wide);
      final TestGesture g = await tester.startGesture(const Offset(200, 800));
      int before = 0;
      int mostInOneFrame = 0;
      double? height;
      for (int f = 0; f < 60; f++) {
        await g.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
        final int now = _rowsBuilt(tester);
        // What the reader sees is there: rows nearest to the view go first.
        final Finder table = find.byType(ChukTableClassic);
        if (table.evaluate().isNotEmpty && tester.getTopLeft(table).dy < 850) {
          expect(find.text('z0'), findsOneWidget, reason: 'frame $f');
        }
        if (now - before > mostInOneFrame) mostInOneFrame = now - before;
        before = now;
        if (find.byType(ChukTableClassic).evaluate().isNotEmpty) {
          final double h = tester.getSize(find.byType(ChukTableClassic)).height;
          expect(h, height ?? h, reason: 'the table changed height');
          height = h;
        }
      }
      expect(before, 60, reason: 'all rows are there in the end');
      expect(mostInOneFrame, lessThanOrEqualTo(8 * StagedBox.perFrame));
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ChukTableClassic)).height, height);
    });

    testWidgets('at rest a long $kind table is whole at once', (
      WidgetTester tester,
    ) async {
      await _pump(tester, wide: wide);
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(1400);
      await tester.pump();
      expect(_rowsBuilt(tester), 60);
    });
  }
}

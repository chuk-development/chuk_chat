// CHAT-292: a markdown table is a real table on a phone and on a desktop.
//
// The owner's price table (five short columns) rendered on a phone as one
// card per row, each card repeating AA / in / out / blended. Now:
//  * it fits -> a real table: header once on top, numbers right-aligned;
//  * it does not fit -> the same table pans, first column pinned, fade edge;
//  * long prose cells on a phone pan the same way: never one card per row.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/markdown/chuk_table_classic.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';

import 'charts/chart_test_support.dart';

const String _owner =
    'Der Preisvergleich:\n\n'
    '| Modell | AA | in | out | blended |\n'
    '|---|---|---|---|---|\n'
    '| DeepSeek V4.1 Flash 1017 | 32,4 | 0,04 | 0,25 | 0,10 |\n'
    '| Qwen4 35B A3B | – | 0,02 | 0,14 | 0,05 |\n'
    '| Inkling 2 Small | 30,7 | 0,15 | 0,50 | 0,24 |\n'
    '| GLM 5.4 | ~41,7 | 1,40 | 4,40 | 2,15 |\n'
    '| Kimi K3.1 Pro | 46,6 | 0,25 | 8,10 | 2,21 |\n'
    '| Qwen3.8 2.4T A95B | – | 2,00 | 6,00 | 3,00 |\n';

const String _wide =
    '| Modell | AA | in | out | blended | Kontext | Lizenz | Anbieter | Stand |\n'
    '|---|---|---|---|---|---|---|---|---|\n'
    '| DeepSeek V4.1 Flash 1017 | 32,4 | 0,04 | 0,25 | 0,10 | 128k | MIT | OpenRouter | 11.12. |\n'
    '| Qwen4 35B A3B | – | 0,02 | 0,14 | 0,05 | 256k | Apache-2.0 | Together | 10.12. |\n'
    '| GLM 5.4 | ~41,7 | 1,40 | 4,40 | 2,15 | 200k | MIT | Z.ai | 09.12. |\n'
    '| Kimi K3.1 Pro | 46,6 | 0,25 | 8,10 | 2,21 | 1M | Modified MIT | Moonshot | 11.12. |\n';

const String _prose =
    '| Ansatz | Ablauf im Detail | Vor- und Nachteile |\n'
    '|---|---|---|\n'
    '| Parallel | Alle Teilaufgaben laufen gleichzeitig auf mehreren Kernen '
    'und werden am Ende wieder zusammengeführt | Schnell bei großen '
    'Datenmengen, aber höherer Speicherverbrauch und schwierigere '
    'Fehlersuche |\n'
    '| Sequentiell | Jede Teilaufgabe wartet, bis die vorherige vollständig '
    'abgeschlossen ist | Einfach nachzuvollziehen und deterministisch, aber '
    'deutlich langsamer bei unabhängigen Aufgaben |\n';

const ValueKey<String> _stacked = ValueKey<String>('chuk-table-stacked');
const ValueKey<String> _pinned = ValueKey<String>('chuk-table-pinned');

final Finder _scroller = find.descendant(
  of: find.byType(ChukTableClassic),
  matching: find.byWidgetPredicate(
    (Widget w) =>
        w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
  ),
);

Future<void> _pump(WidgetTester tester, String text, double screen) async {
  tester.view.physicalSize = Size(screen, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: MarkdownMessage(
              text: text,
              textColor: Colors.white,
              backgroundColor: const Color(0xFF1E1E1E),
              fontFamily: 'Roboto',
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

/// The one paragraph in the table whose text is exactly [text].
Finder _cell(String text) => find.descendant(
  of: find.byType(ChukTableClassic),
  matching: find.byWidgetPredicate(
    (Widget w) => w is RichText && w.text.toPlainText() == text,
  ),
);

TextAlign _alignOf(WidgetTester tester, String text) =>
    tester.widget<RichText>(_cell(text)).textAlign;

void _expectRealTable(WidgetTester tester) {
  expect(find.byKey(_stacked), findsNothing);
  // The header is printed once, not once per row.
  for (final String h in <String>['Modell', 'AA', 'in', 'out', 'blended']) {
    expect(_cell(h), findsOneWidget, reason: 'header "$h" once');
  }
  // Header on top, rows below, in source order.
  final double headerY = tester.getCenter(_cell('Modell')).dy;
  final double firstY = tester.getCenter(_cell('DeepSeek V4.1 Flash 1017')).dy;
  final double lastY = tester.getCenter(_cell('Qwen3.8 2.4T A95B')).dy;
  expect(headerY, lessThan(firstY));
  expect(firstY, lessThan(lastY));
  // A row is one line across: the model and its numbers share a y.
  expect(
    (tester.getCenter(_cell('GLM 5.4')).dy -
            tester.getCenter(_cell('~41,7')).dy)
        .abs(),
    lessThan(1),
  );
  // Numbers right-aligned (placeholders too), the subject column left.
  for (final String v in <String>['32,4', '~41,7', '0,04', '2,21', '3,00']) {
    expect(_alignOf(tester, v), TextAlign.right, reason: v);
  }
  expect(_alignOf(tester, 'blended'), TextAlign.right);
  expect(_alignOf(tester, 'GLM 5.4'), TextAlign.left);
  // Right edges line up down a number column.
  expect(
    tester.getTopRight(_cell('0,10')).dx,
    closeTo(tester.getTopRight(_cell('3,00')).dx, 0.5),
  );
  expect(
    tester.getTopRight(_cell('32,4')).dx,
    closeTo(tester.getTopRight(_cell('~41,7')).dx, 0.5),
  );
}

void main() {
  setUpAll(loadChartFonts);

  testWidgets('owner table on a 412 px phone is a real table that fits', (
    tester,
  ) async {
    await _pump(tester, _owner, 412);
    _expectRealTable(tester);
    expect(_scroller, findsNothing, reason: 'it fits, nothing pans');
    expect(
      tester.getTopRight(find.byType(Table)).dx,
      lessThanOrEqualTo(412 - 16 + 0.5),
    );
  });

  testWidgets('owner table on a 1440 px desktop is the same table', (
    tester,
  ) async {
    await _pump(tester, _owner, 1440);
    _expectRealTable(tester);
    expect(_scroller, findsNothing);
    // Five short columns do not spread over the whole window.
    expect(tester.getSize(find.byType(Table)).width, lessThan(900));
  });

  testWidgets('a 9-column table pans on a phone, first column pinned', (
    tester,
  ) async {
    await _pump(tester, _wide, 412);
    expect(find.byKey(_stacked), findsNothing);
    expect(_scroller, findsOneWidget);
    expect(find.byKey(const ValueKey<String>('chuk-table-fade')), findsOne);
    final Finder pinnedKimi = find.descendant(
      of: find.byKey(_pinned),
      matching: _cell('Kimi K3.1 Pro'),
    );
    expect(pinnedKimi, findsOneWidget);
    expect(_cell('Stand'), findsOneWidget, reason: 'header once');

    // Rows line up across the seam.
    expect(
      (tester.getCenter(pinnedKimi).dy - tester.getCenter(_cell('46,6')).dy)
          .abs(),
      lessThan(1),
    );
    expect(
      (tester.getCenter(_cell('DeepSeek V4.1 Flash 1017')).dy -
              tester.getCenter(_cell('128k')).dy)
          .abs(),
      lessThan(1),
    );

    final ScrollPosition pos = tester
        .widget<SingleChildScrollView>(_scroller)
        .controller!
        .position;
    expect(pos.maxScrollExtent, greaterThan(50));
    final Offset before = tester.getTopLeft(pinnedKimi);
    final double standBefore = tester.getTopLeft(_cell('Stand')).dx;
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pumpAndSettle();
    // The pinned column stands still, the rest moved left.
    expect(tester.getTopLeft(pinnedKimi), before);
    expect(tester.getTopLeft(_cell('Stand')).dx, lessThan(standBefore));
    expect(_alignOf(tester, '128k'), TextAlign.right);
    expect(_alignOf(tester, 'Moonshot'), TextAlign.left);
  });

  testWidgets('a 9-column table fits a 1440 px desktop', (tester) async {
    await _pump(tester, _wide, 1440);
    expect(find.byKey(_stacked), findsNothing);
    expect(_scroller, findsNothing);
    expect(find.byKey(_pinned), findsNothing);
  });

  testWidgets('long prose is a table on a phone and on a desktop', (
    tester,
  ) async {
    await _pump(tester, _prose, 412);
    expect(find.byKey(_stacked), findsNothing);
    expect(find.byKey(_pinned), findsOneWidget);
    expect(_scroller, findsOneWidget);
    expect(find.byType(Table), findsOneWidget);

    await _pump(tester, _prose, 1440);
    expect(find.byKey(_stacked), findsNothing);
    expect(find.byType(Table), findsOneWidget);
    expect(_scroller, findsNothing);
  });

  testWidgets('the copy button copies the table as markdown', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pump(tester, _owner, 412);
    await tester.tap(
      find.descendant(
        of: find.byType(ChukTableClassic),
        matching: find.byType(InkWell),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(copied, startsWith('| Modell | AA | in | out | blended |'));
    expect(copied, contains('| GLM 5.4 | ~41,7 | 1,40 | 4,40 | 2,15 |'));
  });
}

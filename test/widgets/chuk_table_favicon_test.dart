import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/network/favicon.dart';
import 'package:chuk_chat/features/chat/messages/markdown/chuk_table.dart';
import 'package:chuk_chat/features/chat/messages/markdown/chuk_table_classic.dart';

void main() {
  const url = 'https://www.example.org/item?ref=123#price';
  Future<void> pump(
    WidgetTester tester,
    List<String> rows, {
    double width = 680,
    ValueChanged<String>? open,
  }) async {
    final table = parseTable([
      '| Händler | Angebot | Gültig bis | Preis |',
      '| --- | --- | ---: | ---: |',
      ...rows,
    ]);
    if (table == null) fail('Invalid table fixture');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: SingleChildScrollView(
              child: ChukTableClassic(
                table: table,
                textColor: Colors.black,
                accentColor: Colors.orange,
                onTapLink: open,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('favicon and underlined name both open the original URL', (
    tester,
  ) async {
    final opened = <String>[];
    await pump(tester, [
      '| [Markt]($url) | Schokolade | 19.12. | 2,79 € |',
    ], open: opened.add);
    final icon = find.byType(FaviconImage);
    final name = find.text('Markt', findRichText: true);
    expect(tester.widget<FaviconImage>(icon).host, 'example.org');
    expect(tester.getTopRight(icon).dx, lessThan(tester.getTopLeft(name).dx));
    expect(tester.getCenter(icon).dy, closeTo(tester.getCenter(name).dy, 1));
    expect(
      tester.getCenter(name).dy,
      closeTo(tester.getCenter(find.text('2,79 €')).dy, 1),
    );
    await tester.tap(icon);
    await tester.tap(name);
    expect(opened, [url, url]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only standalone public web links request icons', (tester) async {
    await pump(tester, [
      '| [Contact](mailto:shop@example.org) | [Local](http://127.0.0.1/) | [LAN](http://a.local/) | — |',
      '| Plain | Details [inline]($url) | [Private](https://user@example.com/) | — |',
      '| [Intranet](http://shop.internal) | [Offer]($url) | 19.12. | 1 € |',
    ]);
    expect(
      tester.widget<FaviconImage>(find.byType(FaviconImage)).host,
      'example.org',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a linked name stays pinned and aligned when the table pans', (
    tester,
  ) async {
    const name = 'Markt mit einem langen Namen';
    await pump(tester, [
      '| [$name]($url) | Schokolade und Pralinen für den Adventskalender | 19.12. | 2,79 € |',
      '| Anderer Laden | Pralinen | 17.12. | 3,99 € |',
    ], width: 320);
    final pinned = find.byKey(const ValueKey<String>('chuk-table-pinned'));
    expect(
      find.descendant(of: pinned, matching: find.byType(FaviconImage)),
      findsOneWidget,
    );
    expect(
      tester.getCenter(find.text(name, findRichText: true)).dy,
      closeTo(tester.getCenter(find.text('2,79 €')).dy, 1),
    );
    expect(
      tester.getCenter(find.text('Anderer Laden')).dy,
      closeTo(tester.getCenter(find.text('3,99 €')).dy, 1),
    );
    expect(tester.takeException(), isNull);
  });
}

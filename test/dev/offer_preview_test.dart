import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/dev/offer_preview_main.dart';
import 'package:chuk_chat/dev/offer_table.dart';
import 'package:chuk_chat/widgets/chuk_table_classic.dart';

void main() {
  const sample = '''
Vorher

### Angebote
Heute

| Händler | Angebot | Gültig bis | Preis |
| --- | --- | ---: | ---: |
| Markt | Schokolade | 19.12. | 1,99 € |
| Laden | Pralinen | 17.12. | 3,99 € |

Nachher
''';

  testWidgets('compare a Markdown table and inspect each layout in context', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1520, 940));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      OfferPreview(source: sample, directory: Directory.current),
    );
    await tester.pumpAndSettle();
    expect(find.byType(OfferTable), findsNWidgets(4));
    expect(find.byType(ChukTableClassic), findsOneWidget);
    expect(find.text('Vorher'), findsNothing);
    for (final (index, key) in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ].indexed) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(
        tester.widget<OfferTable>(find.byType(OfferTable)).layout,
        OfferLayout.values[index],
      );
      expect(find.text('Vorher'), findsOneWidget);
      expect(find.text('Nachher'), findsOneWidget);
      expect(find.text('3,99 €', findRichText: true), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(OfferTable), findsNWidgets(4));
    await tester.binding.setSurfaceSize(const Size(360, 844));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_version_diff.dart';

import '../../../support/test_app.dart';

Future<void> _compare(
  WidgetTester tester,
  String before,
  String after, {
  double width = 560,
  String locale = 'en',
  String language = 'js',
}) async {
  await tester.pumpWidget(
    testApp(
      ExpressiveScreen(
        builder: (context) => Localizations.override(
          context: context,
          locale: Locale(locale),
          child: Center(
            child: SizedBox(
              width: width,
              height: 480,
              child: ArtifactVersionDiff(
                before: before,
                after: after,
                language: language,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a replacement highlights just the changed words', (
    tester,
  ) async {
    const old = 'const color = "blue";';
    const current = 'const color = "red";';
    await _compare(tester, 'start\n$old\nend', 'start\n$current\nend');
    expect(find.text('JS'), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('−1'), findsOneWidget);
    expect(find.text('start'), findsOneWidget);
    expect(find.text('end'), findsOneWidget);
    TextStyle? style(String line, String word) {
      final span = tester.widget<Text>(find.text(line)).textSpan as TextSpan;
      return span.children
          ?.whereType<TextSpan>()
          .singleWhere((s) => s.text == word)
          .style;
    }

    expect(style(old, 'blue')?.decoration, TextDecoration.lineThrough);
    expect(style(current, 'red')?.backgroundColor, isNotNull);
  });

  testWidgets(
    'the same pane handles creation, removal and unchanged versions',
    (tester) async {
      await _compare(tester, '', 'one\ntwo');
      expect(find.text('+2'), findsOneWidget);
      expect(find.text('one'), findsOneWidget);
      await _compare(tester, 'old', '');
      expect(find.text('+2'), findsNothing);
      expect(find.text('−1'), findsOneWidget);
      expect(find.text('old'), findsOneWidget);
      await _compare(tester, 'old', 'old');
      expect(find.text('No changes'), findsOneWidget);
      expect(find.text('old'), findsNothing);
      await _compare(tester, 'a\r\nb', 'a\nb', locale: 'de');
      expect(
        find.text('Nur die Zeilenenden unterscheiden sich.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('distant edits retain their context in a narrow German pane', (
    tester,
  ) async {
    final body = List.generate(30, (i) => 'row $i').join('\n');
    await _compare(
      tester,
      'x\n$body\ny',
      'X\n$body\nY',
      width: 150,
      locale: 'de',
      language: 'html',
    );
    expect(find.text('HTML'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    expect(find.text('−2'), findsOneWidget);
    expect(find.text('row 0'), findsOneWidget);
    expect(find.text('row 14'), findsNothing);
    expect(find.text('row 29'), findsOneWidget);
    expect(find.textContaining('24 Zeilen unverändert'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('repeated lines and insertions do not shift later matches', (
    tester,
  ) async {
    await _compare(tester, 'a\nb\n}\nc\n}\nd\nz', 'A\nb\n}\nextra\nc\n}\nd\nZ');
    expect(find.text('+3'), findsOneWidget);
    expect(find.text('−2'), findsOneWidget);
    expect(find.text('}'), findsNWidgets(2));
    expect(find.text('extra'), findsOneWidget);
    expect(find.text('d'), findsOneWidget);
  });

  testWidgets('a large rewrite is labelled and builds only visible rows', (
    tester,
  ) async {
    await _compare(
      tester,
      List.filled(20000, 'old').join('\n'),
      List.filled(20000, 'new').join('\n'),
    );
    expect(find.textContaining('Large change'), findsOneWidget);
    expect(find.text('−20000'), findsOneWidget);
    expect(find.text('+20000'), findsOneWidget);
    expect(find.text('old'), findsWidgets);
    expect(find.byType(Text).evaluate().length, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a change near the end of minified code is still visible', (
    tester,
  ) async {
    final common = 'x' * 100000;
    await _compare(tester, '$common before', '$common after');
    final excerpt = tester.widget<Text>(find.textContaining(' before'));
    expect(excerpt.data, startsWith('…'));
    expect(excerpt.data?.length, lessThan(1000));
    expect(find.textContaining(' after'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

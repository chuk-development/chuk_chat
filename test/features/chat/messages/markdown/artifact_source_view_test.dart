import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';

import '../../../../support/test_app.dart';

Widget _app(Widget child) => testApp(
  ExpressiveScreen(
    builder: (_) =>
        Center(child: SizedBox(width: 350, height: 245, child: child)),
  ),
);

Widget _source(String code, String language) =>
    _app(ArtifactSourceView(code: code, language: language));

TextSpan _span(WidgetTester tester, String code) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.textSpan)
    .whereType<TextSpan>()
    .singleWhere((s) => s.toPlainText() == code);

Color? _color(TextSpan root, String token) {
  if (root.text == token) return root.style?.color;
  for (final span in (root.children ?? const []).whereType<TextSpan>()) {
    final color = _color(span, token);
    if (color != null) return color;
  }
  return null;
}

void main() {
  const page =
      '<style>.box{color:red}</style>\n'
      '<script type="module">const count = 42;</script>\n'
      '<div class="box">hello</div>';

  testWidgets(
    'a page highlights HTML, embedded CSS and JavaScript in chat and in source',
    (tester) async {
      MarkdownMessage.clearCaches();
      addTearDown(MarkdownMessage.clearCaches);
      for (final view in [
        _app(
          const MarkdownMessage(
            text: page,
            textColor: Color(0xff111111),
            backgroundColor: Color(0xffffffff),
          ),
        ),
        _source(page, 'html'),
      ]) {
        await tester.pumpWidget(view);
        await tester.pumpAndSettle();
        final span = _span(tester, page);
        final colors = {
          for (final token in ['div', '"box"', '.box', 'const', '42'])
            _color(span, token),
        };
        expect(colors, isNot(contains(null)));
        expect(colors.length, greaterThanOrEqualTo(4));
        expect(MarkdownMessage.debugCachedHighlightCount, 1);
      }
      expect(find.text('Code'), findsNothing);
      expect(find.text('Preview'), findsNothing);
      expect(find.byTooltip('Copy'), findsNothing);
      expect(find.byType(HtmlArtifactView), findsNothing);
    },
  );

  testWidgets(
    'source preserves fences, indentation, line endings and compact JSON',
    (tester) async {
      const raw = '  <pre>\r\n```js\r\n  a();\r\n```\r\n</pre>\r\n';
      await tester.pumpWidget(_source(raw, 'html'));
      await tester.pumpAndSettle();
      expect(_span(tester, raw).toPlainText(), raw);
      expect(find.text('1\n2\n3\n4\n5\n6'), findsOneWidget);
      const json = '{"a":1, "b":[2,3]}';
      await tester.pumpWidget(_source(json, 'json'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_span(tester, json).toPlainText(), json);
      expect(find.text('1'), findsOneWidget);
    },
  );

  testWidgets('both axes scroll with the gutter fixed horizontally', (
    tester,
  ) async {
    final code = List.filled(24, 'a' * 84).join('\n');
    await tester.pumpWidget(_source(code, 'txt'));
    await tester.pumpAndSettle();
    final numbers = find.text(List.generate(24, (i) => i + 1).join('\n'));
    final source = find.text(code);
    final start = tester.getTopLeft(source);
    final gutter = tester.getTopLeft(numbers);
    final scrolls = tester.stateList<ScrollableState>(
      find.descendant(
        of: find.byType(ArtifactSourceView),
        matching: find.byType(Scrollable),
      ),
    );
    for (final state in scrolls) {
      state.position.jumpTo(80);
    }
    await tester.pump();
    expect(tester.getTopLeft(source), start - const Offset(80, 80));
    expect(tester.getTopLeft(numbers), gutter - const Offset(0, 80));
    expect(tester.takeException(), isNull);
  });

  testWidgets('viewing source hides and retains a live inline preview', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const SingleChildScrollView(
          child: MarkdownMessage(
            text: page,
            textColor: Color(0xff111111),
            backgroundColor: Color(0xffffffff),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    final view = find.byType(HtmlArtifactView);
    final element = tester.element(view);
    await tester.tap(find.text('Code'));
    await tester.pumpAndSettle();
    expect(view, findsNothing);
    expect(element.mounted, isTrue);
    expect(TickerMode.valuesOf(element).enabled, isFalse);
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(tester.element(view), same(element));
    expect(TickerMode.valuesOf(element).enabled, isTrue);
  });
}

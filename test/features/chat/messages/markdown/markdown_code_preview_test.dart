import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';

Widget _app(Widget child, {double width = 600, double scale = 1}) =>
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 720),
            textScaler: TextScaler.linear(scale),
          ),
          child: SingleChildScrollView(
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    );

MarkdownMessage _markdown(String source, {bool allow = true}) =>
    MarkdownMessage(
      text: source,
      textColor: Colors.black,
      backgroundColor: Colors.white,
      allowWebPreviews: allow,
    );

MessageBubble _reply(
  String source, {
  bool streaming = false,
  bool sidekick = false,
}) => MessageBubble(
  message: source,
  isUser: false,
  showReasoningTokens: false,
  showModelInfo: false,
  isStreamingMessage: streaming,
  messengerMode: sidekick,
);

Future<void> _preview(WidgetTester tester) async {
  await tester.tap(find.text('Preview'));
  await tester.pumpAndSettle();
}

final _view = find.byType(HtmlArtifactView);

void main() {
  const html = '<h1>Grüße!</h1>';
  const fence = '```html\n$html\n```';

  testWidgets('a phone-sized code block loads a bounded preview only on tap', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_markdown(fence), width: 280, scale: 1.3));
    expect(find.text('Code'), findsOneWidget);
    expect(find.byTooltip('Copy'), findsOneWidget);
    expect(_view, findsNothing);
    await _preview(tester);
    expect(tester.widget<HtmlArtifactView>(_view).html.trim(), html);
    expect(tester.getSize(_view).height, inInclusiveRange(320, 460));
    await tester.tap(find.text('Code'));
    await tester.pumpAndSettle();
    expect(_view, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the expanded route takes over when no panel is available', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_markdown(fence), width: 340));
    await _preview(tester);
    await tester.tap(find.byTooltip('Full screen'));
    await tester.pumpAndSettle();
    expect(tester.widget<HtmlArtifactView>(_view).html.trim(), html);
    expect(tester.getSize(_view).height, greaterThan(460));
    Navigator.of(tester.element(_view)).pop();
    await tester.pumpAndSettle();
    expect(_view, findsNothing);
    expect(find.text('Code'), findsOneWidget);
  });

  testWidgets('long snippets scroll and copy their original source', (
    tester,
  ) async {
    final String code = List.filled(90, 'console.log("hi")').join('\n');
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.setData') return null;
      if (call.arguments case {'text': final String text}) {
        copied.add(text);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.pumpWidget(_app(_markdown('```js\n$code\n```'), width: 340));
    expect(tester.getSize(find.byType(MarkdownMessage)).height, lessThan(500));
    await _preview(tester);
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    expect(copied.single.trim(), code);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the desktop panel receives the same JavaScript document', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      _app(
        WebPreviewScope(
          openHtml: opened.add,
          child: _markdown('```js\nconsole.log(42)\n```'),
        ),
      ),
    );
    await _preview(tester);
    final document = tester.widget<HtmlArtifactView>(_view).html;
    expect(document, contains('console.log(42)'));
    await tester.tap(find.byTooltip('Open in panel'));
    await tester.pumpAndSettle();
    expect(opened, <String>[document]);
    expect(_view, findsNothing);
  });

  testWidgets('regeneration and artifact source mode dispose active pages', (
    tester,
  ) async {
    const css = '```css\nh1{color:red}\n```';
    await tester.pumpWidget(_app(_markdown(css)));
    await _preview(tester);
    expect(
      tester.widget<HtmlArtifactView>(_view).html,
      contains('h1{color:red}'),
    );
    await tester.pumpWidget(_app(_markdown(fence)));
    await tester.pumpAndSettle();
    expect(_view, findsNothing);
    await _preview(tester);
    await tester.pumpWidget(_app(_markdown(fence, allow: false)));
    await tester.pumpAndSettle();
    expect(_view, findsNothing);
    expect(find.text('Preview'), findsNothing);
  });

  for (final sidekick in [false, true]) {
    testWidgets('stream completion enables preview (Sidekick $sidekick)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(_reply(fence, streaming: true, sidekick: sidekick)),
      );
      await tester.pump();
      expect(find.text('Preview'), findsNothing);
      expect(_view, findsNothing);
      await tester.pumpWidget(_app(_reply(fence, sidekick: sidekick)));
      await tester.pumpAndSettle();
      expect(_view, findsNothing);
      await _preview(tester);
      expect(tester.widget<HtmlArtifactView>(_view).html.trim(), html);
    });
  }

  testWidgets('structured Markdown and protocol tags leave HTML untouched', (
    tester,
  ) async {
    const raw =
        '<!doctype html><html><body><map name="x"></map>'
        '<p>+49 123 456 789</p><pre>\n```\n</pre></body></html>';
    await tester.pumpWidget(_app(_reply(raw)));
    await _preview(tester);
    expect(tester.widget<HtmlArtifactView>(_view).html, raw);
  });

  testWidgets('unlabelled HTML and a literal image map survive Markdown', (
    tester,
  ) async {
    const raw = '<div><map>{"type":"markers"}</map></div>';
    await tester.pumpWidget(_app(_reply('Before\n\n```\n$raw\n```\n\nAfter')));
    expect(find.textContaining('Before', findRichText: true), findsOneWidget);
    expect(find.textContaining('After', findRichText: true), findsOneWidget);
    await _preview(tester);
    expect(tester.widget<HtmlArtifactView>(_view).html.trim(), raw);
  });

  testWidgets('examples with other languages keep normal source controls', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_markdown('```escaped-html\n$html\n```')));
    expect(find.text('Preview'), findsNothing);
    expect(find.text('Copy'), findsOneWidget);
  });
}

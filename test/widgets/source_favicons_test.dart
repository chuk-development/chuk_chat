import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/core/network/favicon.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_app.dart';

void main() {
  final pill = find.byKey(const ValueKey<String>('sources-pill'));

  Widget answer(List<String> pages, {Locale? locale}) => MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: kTestLocalizationsDelegates,
    home: Scaffold(
      body: MessageBubble(
        message: 'Here are the results.',
        isUser: false,
        showToolCalls: false,
        toolCalls: [
          ToolCall(
            name: 'web_search',
            arguments: const {'query': 'test'},
            status: ToolCallStatus.completed,
            result: [
              for (final (index, page) in pages.indexed)
                '${index + 1}. Page ${index + 1}\n   https://$page',
            ].join('\n'),
          ),
        ],
      ),
    ),
  );

  // Only these keys succeed. Flutter's test HTTP client rejects all other
  // requests, including the primary provider for the fallback-only site.
  Future<void> cacheIcons(WidgetTester tester, List<String> urls) async {
    final image = (await tester.runAsync(() => createTestImage()))!;
    for (final url in urls) {
      imageCache.putIfAbsent(
        NetworkImage(url),
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: image.clone())),
        ),
      );
    }
    image.dispose();
    await tester.pump();
  }

  List<String> pillHosts(WidgetTester tester) => tester
      .widgetList<FaviconImage>(
        find.descendant(of: pill, matching: find.byType(FaviconImage)),
      )
      .map((icon) => icon.host)
      .toList();

  testWidgets(
    'the pill fills its slots with distinct, loadable sites in page order',
    (tester) async {
      final fallback = faviconUrls('chatgpt.com', size: 40).last;
      await cacheIcons(tester, [
        for (final host in ['a.test', 'b.test', 'c.test', 'd.test', 'e.test'])
          faviconUrls(host).first,
        fallback,
      ]);
      await tester.pumpWidget(
        answer([
          'missing.test/page',
          'a.test/first',
          'www.a.test/second',
          'b.test/page',
          'c.test/page',
          'chatgpt.com/page',
          'd.test/page',
          'e.test/page',
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('8 sources'), findsOneWidget);
      expect(pillHosts(tester), [
        'a.test',
        'b.test',
        'c.test',
        'chatgpt.com',
        'd.test',
      ]);

      await tester.tap(pill);
      await tester.pumpAndSettle();
      for (final page in [
        'missing.test/page',
        'a.test/first',
        'www.a.test/second',
        'e.test/page',
      ]) {
        expect(
          find.byKey(ValueKey('source-row-https://$page')),
          findsOneWidget,
        );
      }
      // Both surfaces have resolved the same fallback, even at different sizes.
      expect(find.image(NetworkImage(fallback)), findsNWidgets(2));
    },
  );

  testWidgets('one unavailable site cannot remove a working neighbor', (
    tester,
  ) async {
    await cacheIcons(tester, [faviconUrls('works.test').first]);
    await tester.pumpWidget(answer(['missing.test/page', 'works.test/page']));
    await tester.pumpAndSettle();
    expect(pillHosts(tester), ['works.test']);
    expect(find.text('2 sources'), findsOneWidget);

    await tester.pumpWidget(answer(['missing.test/page']));
    await tester.pumpAndSettle();
    expect(pillHosts(tester), isEmpty);
    expect(find.text('1 source'), findsOneWidget);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('source-row-https://missing.test/page')),
      findsOneWidget,
    );
  });

  testWidgets('the German count includes pages that share one site icon', (
    tester,
  ) async {
    await cacheIcons(tester, [faviconUrls('chatgpt.com').first]);
    await tester.pumpWidget(
      answer(
        List.generate(8, (index) => 'chatgpt.com/$index'),
        locale: const Locale('de'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('8 Quellen'), findsOneWidget);
    expect(pillHosts(tester), ['chatgpt.com']);
  });

  testWidgets('the pill recovers a site first loaded by the open list', (
    tester,
  ) async {
    await cacheIcons(tester, [faviconUrls('present.test').first]);
    await tester.pumpWidget(answer(['late.test/page', 'present.test/page']));
    await tester.pumpAndSettle();
    expect(pillHosts(tester), ['present.test']);

    final recovered = faviconUrls('late.test', size: 40).last;
    await cacheIcons(tester, [recovered]);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(pillHosts(tester), ['late.test', 'present.test']);
    expect(find.image(NetworkImage(recovered)), findsNWidgets(2));
  });
}

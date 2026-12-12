import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/models/artifact.dart';
import 'package:chuk_chat/services/artifacts/preview_actions.dart';
import 'package:chuk_chat/services/artifacts/preview_tabs.dart';
import 'package:chuk_chat/ui/expressive/expressive_screen.dart';
import 'package:chuk_chat/widgets/artifact_panel.dart';
import 'package:chuk_chat/widgets/html_artifact_view.dart';
import 'package:chuk_chat/widgets/markdown_message.dart';
import 'package:chuk_chat/widgets/preview_deck.dart';

import '../support/test_app.dart';

void main() {
  testWidgets(
    'a page retains its DOM across tabs, source mode and neighbour removal',
    (tester) async {
      StateSetter? render;
      final tabs = PreviewTabs(() => render?.call(() {}));
      final first = tabs.html('<title>First</title><button>Increment</button>');
      final second = tabs.html('<title>Second</title><p>Other</p>');
      await tester.pumpWidget(
        testApp(
          ExpressiveScreen(
            showBack: false,
            builder: (_) => StatefulBuilder(
              builder: (context, update) {
                render = update;
                return Center(
                  child: SizedBox(
                    width: 350,
                    height: 480,
                    child: PreviewDeck(
                      tabs: tabs,
                      chatId: 'owner',
                      onNew: () => tabs.site(),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final live = tester.state(find.byType(HtmlArtifactView));
      final controller = tester
          .widget<HtmlArtifactView>(find.byType(HtmlArtifactView))
          .controller;
      var snapshots = 0;
      controller?.attach((_) async {
        snapshots++;
        return '{"ok":true,"elements":[]}';
      });
      Future<void> read() async {
        await PreviewActions.execute('owner', {'action': 'snapshot'});
      }

      await read();
      expect(snapshots, 1);
      await tester.tap(find.text('Code'));
      await tester.pumpAndSettle();
      expect(find.byType(ArtifactSourceView), findsOneWidget);
      await read();
      expect(snapshots, 1);
      await tester.tap(find.text('First'));
      await tester.pumpAndSettle();
      expect(tabs.selected, first);
      expect(find.byType(HtmlArtifactView), findsOneWidget);
      await read();
      expect(snapshots, 1);
      tabs.select(second.id);
      await tester.pumpAndSettle();
      expect(find.byType(ArtifactSourceView), findsOneWidget);
      tabs.close(first.id);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      await read();
      expect(snapshots, 2);
      expect(tester.state(find.byType(HtmlArtifactView)), same(live));
      expect(find.byTooltip('Open source chat'), findsNothing);
      expect(find.byTooltip('Select element'), findsOneWidget);
      await tester.tap(find.byTooltip('Close · Second'));
      await tester.pumpAndSettle();
      expect(tabs.selected, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an ephemeral markdown document stays read-only and can show its source',
    (tester) async {
      final tabs = PreviewTabs(() {});
      tabs.document(
        ArtifactDocument(
          id: 'notes',
          chatId: 'host',
          userId: '',
          title: 'Notebook',
          type: ArtifactType.markdown,
          content: '# Chapter one',
          version: 1,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
        local: true,
      );
      await tester.pumpWidget(
        testApp(
          ExpressiveScreen(
            showBack: false,
            builder: (_) => SizedBox(
              width: 240,
              child: PreviewDeck(tabs: tabs, chatId: 'host'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownMessage), findsOneWidget);
      await tester.tap(find.text('Code'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ArtifactSourceView>(find.byType(ArtifactSourceView)).code,
        '# Chapter one',
      );
      expect(find.byTooltip('Select element'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a narrow tab switches versions and inspects only the latest', (
    tester,
  ) async {
    final page = ArtifactDocument(
      id: 'report',
      chatId: 'owner',
      userId: '',
      title: 'Report',
      type: ArtifactType.html,
      content: '<p>Current</p>',
      version: 2,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026, 2),
    );
    await tester.pumpWidget(
      testApp(
        ExpressiveScreen(
          showBack: false,
          builder: (_) => Center(
            child: SizedBox(
              width: 340,
              height: 480,
              child: ArtifactPanel(
                tabbed: true,
                previewChatId: 'owner',
                artifact: page,
                loadHistory: (id, {required bool forceRefresh}) async => [
                  ArtifactVersionSnapshot(
                    artifactId: id,
                    version: 1,
                    content: '<p>Earlier</p>',
                    createdAt: page.createdAt,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    String html() =>
        tester.widget<HtmlArtifactView>(find.byType(HtmlArtifactView)).html;
    expect(html(), contains('Current'));
    expect(find.byTooltip('Select element'), findsOneWidget);
    await tester.tap(find.text('v2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Version 1'));
    await tester.pumpAndSettle();
    expect(html(), contains('Earlier'));
    expect(find.byTooltip('Select element'), findsNothing);
    await tester.tap(find.text('v1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Latest · v2'));
    await tester.pumpAndSettle();
    expect(html(), contains('Current'));
    expect(find.byTooltip('Select element'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

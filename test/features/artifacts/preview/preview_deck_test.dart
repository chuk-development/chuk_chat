import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';
import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_panel.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_version_diff.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_history_strip.dart';
import 'package:chuk_chat/shared/icons/element_inspect_icon.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_toolbar_button.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_deck.dart';

import '../../../support/test_app.dart';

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
    final live = tester.state(find.byType(HtmlArtifactView));
    expect(html(), contains('Current'));
    expect(find.byTooltip('Select element'), findsOneWidget);
    final historyPosition = tester.getCenter(find.byTooltip('Version history'));
    await tester.tap(find.text('v2'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactHistoryStrip), findsOneWidget);
    expect(tester.state(find.byType(HtmlArtifactView)), same(live));
    expect(
      ModalRoute.isCurrentOf(tester.element(find.byType(ArtifactPanel))),
      isTrue,
    );
    expect(
      tester.getBottomLeft(find.byType(ArtifactHistoryStrip)).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(HtmlArtifactView)).dy),
    );
    await tester.tap(find.text('Version 1'));
    await tester.pumpAndSettle();
    expect(html(), contains('Earlier'));
    expect(find.byTooltip('Select element'), findsNothing);
    expect(
      tester.getCenter(find.byTooltip('Version history')),
      historyPosition,
    );
    await tester.tap(find.text('v1'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactHistoryStrip), findsNothing);
    expect(find.text('Back to v2'), findsOneWidget);
    await tester.tap(find.byTooltip('Version history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Latest · v2'));
    await tester.pumpAndSettle();
    expect(html(), contains('Current'));
    expect(find.byTooltip('Select element'), findsOneWidget);
    expect(tester.state(find.byType(HtmlArtifactView)), same(live));
    await tester.tap(find.byTooltip('Compare versions'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactHistoryStrip), findsNothing);
    expect(find.byType(HtmlArtifactView), findsNWidgets(2));
    expect(find.byTooltip('Select element'), findsNothing);
    final left = tester.state(find.byType(HtmlArtifactView).first);
    await tester.tap(find.text('Code'));
    await tester.pumpAndSettle();
    final changes = tester.widget<ArtifactVersionDiff>(
      find.byType(ArtifactVersionDiff),
    );
    expect(changes.before, contains('Earlier'));
    expect(changes.after, contains('Current'));
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(HtmlArtifactView).first), same(left));
    await tester.tap(find.byTooltip('Before'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Latest · v2'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<HtmlArtifactView>(find.byType(HtmlArtifactView))
          .map((view) => view.html),
      [contains('Current'), contains('Earlier')],
    );
    await tester.tap(find.byTooltip('Close comparison'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactHistoryStrip), findsNothing);
    expect(tester.state(find.byType(HtmlArtifactView)), same(live));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a small history pages through existing snapshot numbers', (
    tester,
  ) async {
    final time = DateTime(2026, 12, 13);
    final document = ArtifactDocument(
      id: 'report',
      chatId: 'owner',
      userId: '',
      title: 'Report',
      type: ArtifactType.markdown,
      version: 16,
      content: 'Live',
      createdAt: time,
      updatedAt: time,
    );
    int current = 16;
    await tester.pumpWidget(
      testApp(
        Center(
          child: SizedBox(
            width: 254,
            child: StatefulBuilder(
              builder: (context, update) => ArtifactHistoryStrip(
                selected: current,
                latest: document,
                history: [
                  for (final n in [2, 8, 11, 16])
                    ArtifactVersionSnapshot(
                      artifactId: document.id,
                      version: n,
                      content: 'Snapshot $n',
                      createdAt: time,
                    ),
                ],
                onSelect: (v) => update(() => current = v),
                onCompare: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Latest · v16'), findsOneWidget);
    for (final n in [11, 8, 2]) {
      await tester.tap(find.byTooltip('Older version'));
      await tester.pumpAndSettle();
      expect(current, n);
      expect(find.text('Version $n'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Newer version'));
    await tester.pumpAndSettle();
    expect(current, 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'inspect, history, copy and download share one compact baseline',
    (tester) async {
      await tester.pumpWidget(
        testApp(
          ExpressiveScreen(
            showBack: false,
            builder: (_) => Center(
              child: SizedBox(
                width: 580,
                height: 480,
                child: ArtifactPanel(
                  tabbed: true,
                  previewChatId: 'owner',
                  loadHistory: (id, {required bool forceRefresh}) async => [],
                  artifact: ArtifactDocument(
                    id: 'tab',
                    chatId: 'owner',
                    userId: '',
                    title: 'Preview',
                    type: ArtifactType.html,
                    version: 3,
                    content: '<p>Hello</p>',
                    createdAt: DateTime(2026),
                    updatedAt: DateTime(2026),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ElementInspectIcon), findsOneWidget);
      final centers = <double>{};
      for (final icon in [
        null,
        HugeIcons.clock01,
        HugeIcons.copy01,
        HugeIcons.download01,
      ]) {
        final button = find.byWidgetPredicate(
          (w) =>
              w is PreviewToolbarButton &&
              (icon == null ? w.inspect : w.icon == icon),
        );
        expect(button, findsOneWidget);
        expect(
          tester.getSize(button).height,
          PreviewToolbarButton.extent(tester.element(button)),
        );
        centers.add(tester.getCenter(button).dy);
      }
      expect(centers, hasLength(1));
      expect(find.byType(ArtifactHistoryStrip), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

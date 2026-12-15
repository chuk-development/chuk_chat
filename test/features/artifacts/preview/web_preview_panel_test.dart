import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/widgets/artifact_panel.dart';
import 'package:chuk_chat/features/chat/composer/chip_text_controller.dart';
import 'package:chuk_chat/shared/icons/element_inspect_icon.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_panel.dart';

Widget app(Widget child, {double width = 480}) => MaterialApp(
  localizationsDelegates: const [AppLocalizations.delegate],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: SizedBox(width: width, child: child),
  ),
);

void main() {
  testWidgets(
    'a requested site opens at once, with no confirmation (CHAT-297)',
    (tester) async {
      final request = PreviewOpen(Uri.parse('https://example.com/'));
      await tester.pumpWidget(
        app(
          WebPreviewPanel(
            chatId: 'a',
            request: request,
            onClose: request.cancel,
          ),
          width: 320,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Allow once'), findsNothing);
      expect(find.text('Deny'), findsNothing);
      expect(find.text('Open the requested site?'), findsNothing);
      // The address bar shows the opened page; nothing waits for a tap.
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'https://example.com/',
      );
      await tester.enterText(find.byType(TextField), 'file:///private');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(find.text('Enter an HTTP or HTTPS address'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'a selected element is appended only to its own draft and never sent',
    (tester) async {
      const channel = MethodChannel('dev.chuk.chat/webview_focus');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final draft = ChipTextEditingController(text: 'Keep this');
      addTearDown(draft.dispose);
      addTearDown(
        PreviewActions.bindDraft((id, text, {selector}) {
          if (id != 'a') return false;
          draft.appendElementReference(text, selector!);
          return true;
        }),
      );
      await tester.pumpWidget(
        app(
          const InteractiveHtml(
            chatId: 'a',
            page: 'card',
            html: '<div id="x">Hello</div>',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final view = tester.widget<HtmlArtifactView>(
        find.byType(HtmlArtifactView),
      );
      final element = ArtifactElement.fromJson({
        'tag': 'div',
        'selector': '#x',
        'text': 'Hello',
      });
      if (element == null) fail('Expected valid element');
      view.onElementSelected?.call(element);
      expect(draft.text, 'Keep this\nPage [card] ${element.promptText} ');
      expect(draft.chips.single.label, '<div>');
      final other = ArtifactElement.fromJson({
        'tag': 'textarea',
        'selector': '#another',
      });
      if (other == null) fail('Expected another valid element');
      view.onElementSelected?.call(other);
      expect(
        draft.text,
        'Keep this\nPage [card] ${element.promptText} Page [card] ${other.promptText} ',
      );
      expect(draft.selection.baseOffset, draft.text.length);
      await tester.pumpWidget(
        app(TextField(controller: draft, maxLines: null)),
      );
      await tester.pump();
      expect(find.byType(ElementInspectIcon), findsNWidgets(2));
      expect(
        tester.getCenter(find.text('<div>')).dy,
        tester.getCenter(find.text('<textarea>')).dy,
      );
      expect(find.byTooltip('#x'), findsOneWidget);
      expect(find.byTooltip('#another'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(PreviewActions.appendToDraft('b', 'wrong'), isFalse);
      expect(calls.map((call) => call.method), [
        'focusComposer',
        'focusComposer',
      ]);
      expect(calls.every((call) => call.arguments == null), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
  testWidgets('a hidden preview cannot be operated by a model', (tester) async {
    await tester.pumpWidget(
      app(
        const TickerMode(
          enabled: false,
          child: InteractiveHtml(chatId: 'hidden', html: '<p>Text</p>'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final response = await PreviewActions.execute('hidden', {
      'action': 'snapshot',
    });
    expect(response['error'], contains('hidden'));
  });
  for (final lang in ['html', 'css', 'javascript']) {
    testWidgets(
      '$lang artifact has a single code switch and live version updates',
      (tester) async {
        Widget render(int version) => app(
          ArtifactPanel(
            previewChatId: 'a',
            loadHistory: (id, {required bool forceRefresh}) async => [],
            artifact: ArtifactDocument(
              id: 'card',
              chatId: 'a',
              userId: 'owner',
              title: 'Card',
              type: lang == 'html' ? ArtifactType.html : ArtifactType.code,
              language: lang,
              content: '/* version $version */',
              version: version,
              createdAt: DateTime(2026),
              updatedAt: DateTime(2026),
            ),
          ),
          width: 520,
        );
        await tester.pumpWidget(render(1));
        await tester.pump();
        expect(find.byType(InteractiveHtml), findsOneWidget);
        await tester.pumpWidget(render(2));
        await tester.pump();
        expect(
          tester.widget<HtmlArtifactView>(find.byType(HtmlArtifactView)).html,
          contains('version 2'),
        );
        final live = tester.state(find.byType(HtmlArtifactView));
        await tester.tap(find.text('Code').last);
        await tester.pumpAndSettle();
        expect(find.text('Preview'), findsOneWidget);
        expect(find.byType(HtmlArtifactView), findsNothing);
        expect(
          tester.state(find.byType(HtmlArtifactView, skipOffstage: false)),
          same(live),
        );
        expect(
          (await PreviewActions.execute('a', {'action': 'snapshot'}))['ok'],
          isFalse,
        );
        await tester.tap(find.text('Preview'));
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(HtmlArtifactView)), same(live));
        expect(tester.takeException(), isNull);
      },
    );
  }
}

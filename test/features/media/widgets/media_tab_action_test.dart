import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/artifacts/preview/media_link.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/features/agents/activity/agent_activity_timeline.dart';
import 'package:chuk_chat/features/chat/documents/chat_document_view.dart';
import 'package:chuk_chat/features/chat/documents/chat_file_card.dart';
import 'package:chuk_chat/features/chat/documents/file_viewer_shell.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/features/artifacts/widgets/sandbox_artifact_block.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';

import '../../../support/test_app.dart';

const _pdfUrl = 'https://example.com/Research.PDF?sig=test#page=3';

Widget _app(
  Widget child, {
  void Function(Uri, {required bool pdf, String? title})? open,
  ValueChanged<ArtifactDocument>? document,
  void Function(Uint8List, {required bool pdf, required String title})? bytes,
}) => testApp(
  ExpressiveScreen(
    builder: (_) => Center(
      child: SizedBox(
        width: 290,
        child: SingleChildScrollView(
          child: WebPreviewScope(
            openHtml: (_) => fail('The content must keep its type'),
            openMedia: open,
            openDocument: document,
            openMediaBytes: bytes,
            child: child,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  test('only the path of a web URL hints at the type', () {
    expect(MediaLink.fromUrl(Uri.parse(_pdfUrl)), MediaLink.pdf);
    expect(
      MediaLink.fromUrl(Uri.parse('https://x.org/a.WeBp')),
      MediaLink.image,
    );
    for (final url in [
      'https://x.org/?x=a.pdf',
      'https://x.org/a.png/file',
      'file:///a.pdf',
    ]) {
      expect(MediaLink.fromUrl(Uri.parse(url)), isNull);
    }
  });

  const markdown = MarkdownMessage(
    text: '[Read report]($_pdfUrl)',
    textColor: Color(0xff111111),
    backgroundColor: Color(0xffffffff),
  );
  testWidgets('a link only opens a tab after an explicit choice', (
    tester,
  ) async {
    final opened = <(Uri, bool)>[];
    await tester.pumpWidget(
      _app(
        markdown,
        open: (url, {required pdf, title}) => opened.add((url, pdf)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('Read report'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.text('Open externally'), findsOneWidget);
    await tester.tap(find.text('Open in tab'));
    await tester.pumpAndSettle();
    expect(opened, [(Uri.parse(_pdfUrl), true)]);
    expect(find.text('Open Link'), findsNothing);
  });

  testWidgets('a chat without the panel keeps its existing link dialog', (
    tester,
  ) async {
    await tester.pumpWidget(_app(markdown));
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('Read report'));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Open in tab'), findsNothing);
  });

  testWidgets('the source chip still opens its link separately', (
    tester,
  ) async {
    final opened = <String>[];
    final external = <String>[];
    await tester.pumpWidget(
      _app(
        AgentActivityTimeline(
          initiallyExpanded: true,
          onSourceTap: (source) => external.add(source.url),
          toolCalls: [
            ToolCall(
              name: 'web_search',
              arguments: {'query': 'annual report'},
              status: ToolCallStatus.completed,
              result: 'Search results:\n\n1. Annual report\n   $_pdfUrl\n',
            ),
          ],
        ),
        open: (url, {required pdf, title}) => opened.add(url.toString()),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Open in tab'));
    expect(opened, [_pdfUrl]);
    expect(external, isEmpty);
    await tester.tap(find.text('example.com'));
    expect(external, [_pdfUrl]);
  });

  for (final (name, mime, type) in [
    ('index.html', 'text/html', ArtifactType.html),
    ('readme.md', 'text/markdown', ArtifactType.markdown),
    ('main.dart', 'text/plain', ArtifactType.code),
    ('script', 'application/javascript', ArtifactType.code),
  ]) {
    testWidgets('a Sidekick file opens locally as $name', (tester) async {
      final bytes = utf8.encode('Example');
      final path = await tester.runAsync(
        () => ImageStorageService.uploadLocalBlob(bytes),
      );
      if (path == null) fail('Local fixture could not be stored');
      addTearDown(() => ImageStorageService.deleteEncryptedImage(path));
      final opened = <ArtifactDocument>[];
      await tester.pumpWidget(
        _app(
          SandboxArtifactBlock(
            payload: SandboxArtifactPayload(
              storagePath: path,
              filename: name,
              mime: mime,
              sizeBytes: bytes.length,
            ),
          ),
          document: opened.add,
        ),
      );
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(find.byTooltip('Open in tab'), findsNothing);
      expect(find.byTooltip('Download'), findsOneWidget);
      await tester.tap(find.byType(ChatFileCard));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      if (type == ArtifactType.code) {
        final body = tester.widget<FileTextBody>(find.byType(FileTextBody));
        expect(body.kind, FileTextKind.code);
        expect(body.text, 'Example');
      } else {
        final view = tester.widget<ChatDocumentView>(
          find.byType(ChatDocumentView),
        );
        expect(view.document['title'], name);
        expect(view.document['text'], 'Example');
        expect(documentIsHtml(view.document), type == ArtifactType.html);
      }
    });
  }
}

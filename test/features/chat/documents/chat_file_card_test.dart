import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/shared/expressive/file_kind.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/chat/documents/chat_file_card.dart';
import 'package:chuk_chat/features/artifacts/widgets/sandbox_artifact_block.dart';

import '../../../support/test_app.dart';

void main() {
  test(
    'file badges use the extension first, then the normalized media type',
    () {
      expect(
        FileKind.of('notes.MD', mime: 'text/plain').glyph,
        HugeIcons.markdown,
      );
      expect(FileKind.of('memo.docx').glyph, HugeIcons.wordDocument);
      expect(FileKind.of('backup.zip').glyph, HugeIcons.zip01);
      expect(
        FileKind.of('notes', mime: 'Text/Markdown; charset=utf-8'),
        FileKind.markdown,
      );
      expect(
        FileKind.of(
          'memo',
          mime: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        ),
        FileKind.word,
      );
      expect(
        FileKind.of('archive', mime: 'application/epub+zip'),
        FileKind.book,
      );
      expect(FileKind.of('unknown.bin'), FileKind.other);
      for (final (name, kind) in [
        ('budget.xlsm', FileKind.sheet),
        ('pitch.pptx', FileKind.slides),
        ('paper.pdf', FileKind.pdf),
        ('notes.txt', FileKind.text),
        ('page.html', FileKind.web),
        ('cover.avif', FileKind.image),
        ('setup.sh', FileKind.shell),
        ('video.mp4', FileKind.video),
        ('podcast.flac', FileKind.audio),
        ('store.sqlite3', FileKind.database),
        ('data.jsonl', FileKind.data),
        ('main.tsx', FileKind.code),
        ('archive.tar.xz', FileKind.archive),
      ]) {
        expect(FileKind.of(name, mime: 'application/octet-stream'), kind);
      }
      for (final scheme in [
        const ColorScheme.light(),
        const ColorScheme.dark(),
      ]) {
        final colors = [
          FileKind.markdown,
          FileKind.word,
          FileKind.archive,
          FileKind.pdf,
          FileKind.sheet,
        ].map((kind) => kind.glyphColor(scheme));
        expect(colors.toSet(), hasLength(5));
      }
    },
  );

  testWidgets('file cards hug the name even in a stretched answer lane', (
    tester,
  ) async {
    Widget file(String name) => SandboxArtifactBlock(
      payload: SandboxArtifactPayload(
        filename: name,
        mime: 'application/octet-stream',
        sizeBytes: 1200,
        storagePath: 'local/$name',
      ),
    );
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              file('a.md'),
              file('monthly-report.docx'),
              file('work.zip'),
              file('paper.pdf'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cards = find.byType(ChatFileCard);
    expect(cards, findsNWidgets(4));
    final first = tester.getRect(cards.first);
    final second = tester.getRect(cards.at(1));
    expect(first.width, lessThan(second.width));
    expect(second.width, lessThan(600));
    expect(first.left, 0);
    expect(second.left, first.left);
    expect(find.byTooltip('Download'), findsNWidgets(4));
    expect(find.byTooltip('Open in tab'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long names wrap within the lane without stealing the download action',
    (tester) async {
      int opened = 0;
      int saved = 0;
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SizedBox(
              width: 240,
              child: ChatFileCard(
                filename: 'a-very-long-document-title-that-would-overflow.md',
                mime: 'text/markdown',
                sizeBytes: 16384,
                onOpen: () => opened++,
                onSave: () => saved++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Download'));
      expect(saved, 1);
      expect(opened, 0);
      await tester.tap(find.byType(FileKindTile));
      expect(opened, 1);
      expect(saved, 1);
    },
  );
}

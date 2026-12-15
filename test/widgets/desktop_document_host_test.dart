import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/components/sidebar_frame.dart';
import 'package:chuk_chat/features/chat/documents/chat_document_view.dart';
import 'package:chuk_chat/features/media/widgets/document_viewer.dart';
import 'package:chuk_chat/features/chat/documents/file_viewer_shell.dart';

void main() {
  testWidgets('a desktop reader covers the chat and right pane in one frame', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var chat = 0;
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, update) => Scaffold(
            body: SidebarFrame(
              conversation: chat,
              expanded: true,
              panelWidth: 180,
              contentRight: 160,
              panel: TextButton(
                onPressed: () => update(() => chat++),
                child: const Text('Other chat'),
              ),
              content: Builder(
                builder: (context) => Column(
                  children: [
                    TextButton(
                      onPressed: () async {
                        await ChatDocumentView.open(context, {
                          'title': 'report.md',
                          'text': 'A report',
                        });
                        closed = true;
                      },
                      child: const Text('Report'),
                    ),
                    TextButton(
                      onPressed: () => DocumentViewer.open(
                        context,
                        fileName: 'notes.txt',
                        markdownContent: 'Notes',
                      ),
                      child: const Text('Attachment'),
                    ),
                    Expanded(
                      child: ListView(
                        controller: scroll,
                        children: const [SizedBox(height: 2000)],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    scroll.jumpTo(310);
    await tester.tap(find.text('Report'));
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);
    expect(
      tester.getRect(find.byType(FileViewerShell)),
      const Rect.fromLTRB(180, 0, 800, 600),
    );
    expect(tester.getCenter(find.byTooltip('Close')).dx, greaterThan(740));
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(closed, isTrue);
    expect(find.byType(FileViewerShell), findsNothing);
    expect(scroll.offset, 310);

    await tester.tap(find.text('Attachment'));
    await tester.pump();
    expect(find.byType(DocumentViewer), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(DocumentViewer), findsNothing);
    await tester.tap(find.text('Report'));
    await tester.pump();
    await tester.tap(find.text('Other chat'));
    await tester.pump();
    expect(find.byType(FileViewerShell), findsNothing);
    expect(chat, 1);
  });
}

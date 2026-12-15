import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/chat/composer/attachment_preview_bar.dart';

import '../../../support/icon_finder.dart';

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: const <LocalizationsDelegate<Object>>[
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('a wheel moves either the attachment strip or its chat', (
    tester,
  ) async {
    final parent = ScrollController();
    addTearDown(parent.dispose);
    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 180,
          child: ListView(
            controller: parent,
            children: [
              AttachmentPreviewBar(
                files: [
                  for (int i = 0; i < 6; i++)
                    AttachedFile(id: 'f$i', fileName: 'notes$i.pdf'),
                ],
                onRemove: (_) {},
              ),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final strip = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(AttachmentPreviewBar),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final mouse = TestPointer(3, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      mouse.hover(tester.getCenter(find.byType(AttachmentPreviewBar))),
    );
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 53)));
    expect(strip.pixels, 53);
    expect(parent.offset, 0);
    strip.jumpTo(strip.maxScrollExtent);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 53)));
    expect(parent.offset, 53);
  });

  for (final bool isImage in <bool>[true, false]) {
    testWidgets(
      'a file still uploading can be removed (cancels it), image: $isImage',
      (tester) async {
        final List<String> removed = <String>[];
        await tester.pumpWidget(
          _wrap(
            AttachmentPreviewBar(
              files: <AttachedFile>[
                AttachedFile(
                  id: 'f1',
                  fileName: isImage ? 'photo.jpg' : 'notes.pdf',
                  isUploading: true,
                  isImage: isImage,
                  fileSizeBytes: 4000000,
                ),
              ],
              onRemove: removed.add,
            ),
          ),
        );
        await tester.pump();
        await tester.tap(findIcon(Icons.close_rounded));
        expect(removed, <String>['f1']);
      },
    );
  }
}

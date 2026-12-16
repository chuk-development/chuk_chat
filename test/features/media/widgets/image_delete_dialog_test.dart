import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/media/widgets/image_delete_dialog.dart';

import '../../../support/test_app.dart';

void main() {
  testWidgets('only an explicit delete action confirms image removal', (
    tester,
  ) async {
    await tester.pumpWidget(testApp(const Scaffold()));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold));
    final l = AppLocalizations.of(context)!;
    for (final action in [null, l.cancel, l.deleteAnyway]) {
      final result = confirmImageDeletion(
        context,
        cancelLabel: l.cancel,
        title: l.imageUsedInChats,
        content: Text(l.deleteImageShowDeleted),
        confirmLabel: l.deleteAnyway,
      );
      await tester.pumpAndSettle();
      expect(find.text(l.deleteImageShowDeleted), findsOneWidget);
      if (action == null) {
        await tester.tapAt(const Offset(5, 5));
      } else {
        await tester.tap(find.text(action));
      }
      await tester.pumpAndSettle();
      expect(await result, action == l.deleteAnyway);
    }
  });
}

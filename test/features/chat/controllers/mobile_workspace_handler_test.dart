// CHAT-434 rule 4: a workspace that could not be created opens the dialog
// again with what the user typed and the reason, never an empty form or the
// raw exception.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/controllers/mobile_workspace_handler.dart';

void main() {
  testWidgets('a failed create keeps the typed name and description', (
    tester,
  ) async {
    final List<String> notices = <String>[];
    final List<String> opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => MobileWorkspaceHandler.createNewProject(
              context: context,
              onShowSnackBar: notices.add,
              onOpenWorkspaceManagement: opened.add,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Garden');
    await tester.enterText(find.byType(TextField).last, 'Seeds and beds');
    // No account in a test: the create fails.
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(find.text('Garden'), findsOneWidget);
    expect(find.text('Seeds and beds'), findsOneWidget);
    expect(
      find.textContaining('The workspace was not created.'),
      findsOneWidget,
    );
    expect(find.textContaining('Exception'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
    expect(opened, isEmpty);
    expect(notices, isEmpty);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';
import 'package:chuk_chat/features/workspaces/widgets/workspace_tab_scaffold.dart';

void main() {
  testWidgets('workspace tabs share counts and keep the requested actions', (
    tester,
  ) async {
    final controller = TabController(length: 3, vsync: tester);
    addTearDown(controller.dispose);
    final now = DateTime(2026);
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceTabScaffold(
          workspace: Workspace(
            id: 'a',
            name: 'Example',
            createdAt: now,
            updatedAt: now,
            chatIds: ['a', 'b'],
          ),
          controller: controller,
          filesIcon: Icons.folder_outlined,
          files: const Text('files body'),
          chats: const Text('chat body'),
          settings: const Text('settings body'),
          actions: const [Text('Edit')],
        ),
      ),
    );
    expect(find.text('Example'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('0'), findsNothing);
    expect(find.text('Edit'), findsOneWidget);
    await tester.tap(find.text('Chats'));
    await tester.pumpAndSettle();
    expect(find.text('chat body'), findsOneWidget);
  });
}

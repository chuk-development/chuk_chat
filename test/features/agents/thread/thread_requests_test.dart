import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/thread/thread_requests.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';

void main() {
  testWidgets('a private upload shows its path and one decision at a time', (
    tester,
  ) async {
    bool? choice;
    Widget subject() => MaterialApp(
      home: Scaffold(
        body: ThreadPublishRequest(
          request: const AgentsRelayApprovalRequest(
            approvalId: 'publish-1',
            action: 'herenow_publish',
            path: 'report/index.html',
            name: '',
            fileCount: 1,
            totalBytes: 512,
            baseUrl: '',
            public: false,
          ),
          decision: choice,
          onDecide: (answer) => choice = answer,
        ),
      ),
    );
    await tester.pumpWidget(subject());
    expect(find.text('report/index.html · 1 file · 512 B'), findsOneWidget);
    expect(find.textContaining('PUBLIC'), findsNothing);
    await tester.tap(find.text('2. Deny'));
    expect(choice, isFalse);
    await tester.pumpWidget(subject());
    expect(find.text('Denied'), findsOneWidget);
    expect(find.text('1. Publish'), findsNothing);
  });

  testWidgets('key status refresh keeps input and busy disables both actions', (
    tester,
  ) async {
    final names = ValueNotifier<List<String>>([]);
    final field = TextEditingController();
    addTearDown(names.dispose);
    addTearDown(field.dispose);
    var saves = 0;
    var skips = 0;
    Widget subject({required bool busy}) => MaterialApp(
      home: Scaffold(
        body: ThreadSecretRequest(
          purpose: '',
          fields: {'TOKEN': field},
          savedNames: names,
          busy: busy,
          onSave: () => saves++,
          onSkip: () => skips++,
        ),
      ),
    );
    await tester.pumpWidget(subject(busy: false));
    await tester.enterText(find.byType(TextField), 'sample-value');
    names.value = ['TOKEN'];
    await tester.pump();
    expect(find.textContaining('Already set.'), findsOneWidget);
    expect(field.text, 'sample-value');
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    await tester.pumpWidget(subject(busy: true));
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    await tester.tap(find.text('Save keys'));
    await tester.tap(find.text('Skip'));
    expect((saves, skips), (0, 0));
    await tester.pumpWidget(subject(busy: false));
    await tester.tap(find.text('Skip'));
    expect((saves, skips), (0, 1));
  });
}

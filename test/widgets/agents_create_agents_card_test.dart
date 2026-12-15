// CHAT-303: the one confirmation for new sidekicks. The card names how many,
// lists each one (name, role, first task) and offers "Yes, create all N" and
// "Not now".

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/approvals/agents_action_approval_card.dart';

AgentsRelayApprovalRequest _request(List<Map<String, dynamic>> bots) =>
    AgentsRelayApprovalRequest(
      approvalId: 'ap-1',
      action: 'action_approval',
      path: '',
      name: '',
      fileCount: 0,
      totalBytes: 0,
      baseUrl: '',
      public: false,
      sessionKey: 'local:lead:0:1',
      actionClass: 'create_agents',
      options: const <String>['once', 'deny'],
      summary: 'Create ${bots.length} sidekicks',
      details: <String, dynamic>{
        'sidekicks': bots,
        'count': bots.length,
        'reason': 'Potato Studio hires',
      },
    );

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: const <LocalizationsDelegate<Object>>[
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

const List<Map<String, dynamic>> _five = <Map<String, dynamic>>[
  <String, dynamic>{
    'name': 'QA',
    'role': 'Finds bugs',
    'first_task': 'Plan the test pass',
  },
  <String, dynamic>{'name': 'Concept Art', 'role': 'Draws'},
  <String, dynamic>{'name': 'Game Design', 'role': 'Designs'},
  <String, dynamic>{'name': 'Community', 'role': 'Talks to players'},
  <String, dynamic>{'name': 'Sound', 'role': 'Makes sounds'},
];

void main() {
  testWidgets('five sidekicks: one title, the list, two answers', (
    tester,
  ) async {
    final List<String> picked = <String>[];
    await tester.pumpWidget(
      _app(
        AgentsActionApprovalCard(
          request: _request(_five),
          agentName: 'Lead',
          onSelect: picked.add,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Create 5 sidekicks?'), findsOneWidget);
    expect(find.textContaining('Potato Studio hires'), findsOneWidget);
    for (final Map<String, dynamic> bot in _five) {
      expect(find.textContaining(bot['name'] as String), findsWidgets);
    }
    expect(find.textContaining('Plan the test pass'), findsOneWidget);
    expect(find.text('Yes, create all 5'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
    expect(find.text('Allow once'), findsNothing);
    await tester.tap(find.text('Yes, create all 5'));
    expect(picked, <String>['once']);
  });

  testWidgets('German, one sidekick, and the decided line', (tester) async {
    final AgentsRelayApprovalRequest request = _request(
      const <Map<String, dynamic>>[
        <String, dynamic>{'name': 'QA', 'role': 'Testet'},
      ],
    );
    await tester.pumpWidget(
      _app(
        AgentsActionApprovalCard(
          request: request,
          agentName: 'Lead',
          onSelect: (_) {},
        ),
        locale: const Locale('de'),
      ),
    );
    await tester.pump();
    expect(find.text('Diesen Sidekick erstellen?'), findsOneWidget);
    expect(find.text('Ja, erstellen'), findsOneWidget);
    expect(find.text('Jetzt nicht'), findsOneWidget);
    await tester.pumpWidget(
      _app(
        AgentsActionApprovalCard(
          request: request,
          agentName: 'Lead',
          decision: 'once',
          onSelect: (_) {},
        ),
        locale: const Locale('de'),
      ),
    );
    await tester.pump();
    expect(find.text('Bestätigt'), findsOneWidget);
  });
}

// CHAT-256: an Agents answer (Cloud Computer and every agent) has no
// "N sources" pill, no model id and no provider slug, and its typing dots
// stand below the answer so far, never inside it. Every answer bubble of an
// Agents thread has the same shape and the same gap above it. A plain
// chuk_chat chat keeps its pill and its "Show model info" line.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';

import '../../support/fake_relay_controller.dart';

void main() {
  const String agentsKey = 'chat256-agent';
  const String plainChat = '3f2b6c1e-9a4d-4e57-8b1a-2c6d7e8f9a01';
  final AgentsRunLedger ledger = AgentsRunLedger.instance;
  final AgentsRelayLink link = AgentsRelayLink.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugAgentsChatCoreOverride = true;
    ChatOrigin.claimAgentsThread(agentsKey);
    ledger.reset();
    link.reset();
    final FakeRelayController controller = FakeRelayController();
    controller.set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.paired,
        peerDeviceId: 'host',
      ),
    );
    link.bind(controller);
  });

  tearDown(() {
    ledger.reset();
    link.reset();
    ChatOrigin.reset();
    debugAgentsChatCoreOverride = null;
  });

  Widget app(Widget child) => MaterialApp(
    localizationsDelegates: const <LocalizationsDelegate<Object>>[
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  List<ToolCall> crawls() => <ToolCall>[
    for (final String host in <String>['a.example', 'b.example'])
      ToolCall(
        name: 'web_crawl',
        arguments: <String, dynamic>{'url': 'https://$host/page'},
        result: 'Content from $host\nSome text.',
        status: ToolCallStatus.completed,
      ),
  ];

  MessageBubble answer(
    String chatId, {
    String text = 'Hi! What can I do for you?',
    bool startsNewGroup = true,
    bool endsGroup = true,
    bool streaming = false,
    List<ToolCall>? toolCalls,
  }) => MessageBubble(
    message: text,
    isUser: false,
    chatId: chatId,
    showToolCalls: false,
    showReasoningTokens: false,
    showModelInfo: true,
    showTps: true,
    modelLabel: 'deepseek/deepseek-v4.1-flash-1017',
    modelProvider: 'relace/fp4',
    tps: 42,
    workedFor: const Duration(seconds: 9),
    toolCalls: toolCalls,
    startsNewGroup: startsNewGroup,
    endsGroup: endsGroup,
    isStreamingMessage: streaming,
    turnStartedAt: DateTime.now().subtract(const Duration(seconds: 5)),
    actions: <MessageBubbleAction>[
      MessageBubbleAction(icon: Icons.copy, tooltip: 'Copy', onPressed: () {}),
    ],
  );

  final Finder pill = find.byKey(const ValueKey<String>('sources-pill'));

  group('sources pill', () {
    testWidgets('an Agents answer has none', (tester) async {
      await tester.pumpWidget(app(answer(agentsKey, toolCalls: crawls())));
      await tester.pump();
      expect(pill, findsNothing);
      expect(find.textContaining('sources'), findsNothing);
    });

    testWidgets('a plain chat answer keeps it', (tester) async {
      await tester.pumpWidget(app(answer(plainChat, toolCalls: crawls())));
      await tester.pump();
      expect(pill, findsOneWidget);
    });
  });

  group('answer header', () {
    testWidgets('an Agents answer shows the time, not model or provider', (
      tester,
    ) async {
      await tester.pumpWidget(app(answer(agentsKey)));
      await tester.pump();
      expect(find.textContaining('9s'), findsOneWidget);
      expect(find.textContaining('deepseek'), findsNothing);
      expect(find.textContaining('relace'), findsNothing);
      expect(find.textContaining('tok/s'), findsNothing);
    });

    testWidgets('a plain chat answer follows "Show model info"', (
      tester,
    ) async {
      await tester.pumpWidget(app(answer(plainChat)));
      await tester.pump();
      expect(
        find.textContaining('deepseek/deepseek-v4.1-flash-1017'),
        findsOne,
      );
      expect(find.textContaining('relace/fp4'), findsOne);
    });
  });

  group('typing dots of a turn that goes on', () {
    final Finder dots = find.byKey(const ValueKey<String>('agents-live-dots'));

    testWidgets('stand below the finished answer, not inside it', (
      tester,
    ) async {
      ledger.begin(agentsKey);
      await tester.pumpWidget(
        app(
          answer(
            agentsKey,
            text: 'Verstanden, ich schaue nach.',
            streaming: true,
          ),
        ),
      );
      await tester.pump();

      expect(dots, findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('agents-live-below')),
        findsOneWidget,
      );
      final Finder text = find.textContaining('Verstanden');
      expect(text, findsOneWidget);
      // Below the text, and outside the answer's bubble.
      expect(
        tester.getTopLeft(dots).dy,
        greaterThan(tester.getBottomLeft(text).dy),
      );
      final Finder bubble = find.ancestor(
        of: text,
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).border != null,
        ),
      );
      expect(bubble, findsWidgets);
      expect(find.descendant(of: bubble.first, matching: dots), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('go when the turn ends', (tester) async {
      ledger.begin(agentsKey);
      await tester.pumpWidget(
        app(answer(agentsKey, text: 'Done.', streaming: true)),
      );
      await tester.pump();
      expect(dots, findsOneWidget);

      ledger.finish(agentsKey, reason: 'finished');
      await tester.pumpWidget(app(answer(agentsKey, text: 'Done.')));
      await tester.pump();
      expect(dots, findsNothing);
      expect(
        find.byKey(const ValueKey<String>('messenger-typing-pill')),
        findsNothing,
      );
    });
  });

  group('answer bubbles of one thread', () {
    Finder bubbleOf(String text) => find
        .ancestor(
          of: find.textContaining(text),
          matching: find.byWidgetPredicate(
            (Widget w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).border != null,
          ),
        )
        .first;

    testWidgets('all have the same corners and the same gap above', (
      tester,
    ) async {
      // A run of three answers: first, middle and last of the group, the
      // flags the list hands down. They used to differ in corners and gap.
      await tester.pumpWidget(
        app(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              answer(
                agentsKey,
                text: 'First answer',
                startsNewGroup: true,
                endsGroup: false,
              ),
              answer(
                agentsKey,
                text: 'Second answer',
                startsNewGroup: false,
                endsGroup: false,
              ),
              answer(
                agentsKey,
                text: 'Third answer',
                startsNewGroup: false,
                endsGroup: true,
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final List<Container> bubbles = <Container>[
        for (final String t in <String>['First', 'Second', 'Third'])
          tester.widget<Container>(bubbleOf('$t answer')),
      ];
      final List<BorderRadiusGeometry?> radii = <BorderRadiusGeometry?>[
        for (final Container c in bubbles)
          (c.decoration! as BoxDecoration).borderRadius,
      ];
      expect(radii.toSet(), hasLength(1));
      final BorderRadius r = radii.first! as BorderRadius;
      // Round on all four corners.
      expect(r.topLeft, r.bottomLeft);
      expect(r.topLeft, r.topRight);
      expect(r.topLeft, r.bottomRight);
      final Set<EdgeInsetsGeometry?> margins = <EdgeInsetsGeometry?>{
        for (final Container c in bubbles) c.margin,
      };
      expect(margins, hasLength(1));

      // The visible gap between consecutive bubbles is the same.
      final double gap1 =
          tester.getTopLeft(bubbleOf('Second answer')).dy -
          tester.getBottomLeft(bubbleOf('First answer')).dy;
      final double gap2 =
          tester.getTopLeft(bubbleOf('Third answer')).dy -
          tester.getBottomLeft(bubbleOf('Second answer')).dy;
      expect(gap1, closeTo(gap2, 0.01));
    });

    testWidgets('a plain chat keeps its own look', (tester) async {
      await tester.pumpWidget(app(answer(plainChat, text: 'Plain answer')));
      await tester.pump();
      // A chuk_chat answer is text on the page, no bubble.
      expect(
        find.ancestor(
          of: find.textContaining('Plain answer'),
          matching: find.byWidgetPredicate(
            (Widget w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).border != null,
          ),
        ),
        findsNothing,
      );
    });
  });
}

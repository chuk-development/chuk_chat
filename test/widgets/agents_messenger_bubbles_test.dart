// The Agents thread reads like a messenger: centred time lines (CHAT-53),
// every message its own bubble, the user's in the agent's colour (CHAT-52),
// and no Resend or Retry on a good answer (CHAT-32).

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/controllers/message_actions_handler.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart'
    show isAgentsRunNoticeRow;
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/features/agents/thread/agent_thread_accent.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/chat/messages/message_time_label.dart';

import '../support/test_app.dart';

void main() {
  final DateTime now = DateTime(2026, 11, 12, 14, 40);

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugMessageTimeNow = () => now;
  });
  tearDown(() {
    debugMessageTimeNow = null;
    ChatOrigin.reset();
  });

  Future<String> labelFor(WidgetTester tester, DateTime when) async {
    late String label;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        home: MediaQuery(
          data: const MediaQueryData(alwaysUse24HourFormat: true),
          child: Builder(
            builder: (BuildContext context) {
              label = messageTimeLabel(context, when);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    return label;
  }

  group('messageTimeLabel', () {
    testWidgets('today gives the day and the clock time', (tester) async {
      expect(
        await labelFor(tester, DateTime(2026, 11, 12, 9, 5)),
        'Today 09:05',
      );
    });

    testWidgets('yesterday by calendar day, not 24 hours', (tester) async {
      expect(
        await labelFor(tester, DateTime(2026, 11, 11, 23, 50)),
        'Yesterday 23:50',
      );
    });

    testWidgets('older in the same year: weekday, date and time', (
      tester,
    ) async {
      final String label = await labelFor(
        tester,
        DateTime(2026, 11, 4, 20, 39),
      );
      expect(label, 'Wed, Nov 4 20:39');
    });

    testWidgets('another year gives the year', (tester) async {
      final String label = await labelFor(tester, DateTime(2025, 2, 1, 8, 0));
      expect(label, contains('2025'));
      expect(label, endsWith('08:00'));
    });
  });

  group('messageOpensTimeDivider', () {
    Map<String, String> row(DateTime at, [String sender = 'ai']) =>
        <String, String>{'sender': sender, 'sentAt': at.toIso8601String()};

    test('the first dated row opens a line', () {
      expect(
        messageOpensTimeDivider(<Map<String, String>>[row(now)], 0),
        isTrue,
      );
    });

    test('a short pause opens none, a long pause and a new day do', () {
      final List<Map<String, String>> rows = <Map<String, String>>[
        row(DateTime(2026, 11, 11, 23, 50), 'user'),
        row(DateTime(2026, 11, 12, 0, 5)), // new day
        row(DateTime(2026, 11, 12, 0, 20), 'user'), // 15 min
        row(DateTime(2026, 11, 12, 1, 30)), // 70 min
      ];
      expect(messageOpensTimeDivider(rows, 1), isTrue);
      expect(messageOpensTimeDivider(rows, 2), isFalse);
      expect(messageOpensTimeDivider(rows, 3), isTrue);
    });

    test('an undated row opens none', () {
      expect(
        messageOpensTimeDivider(<Map<String, String>>[
          <String, String>{'sender': 'ai'},
        ], 0),
        isFalse,
      );
    });
  });

  group('Agents bubbles', () {
    Future<void> pumpBubble(
      WidgetTester tester, {
      required bool isUser,
      required String chatId,
      String? agentId,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Scaffold(
            body: AgentThreadAccent(
              agentId: agentId,
              child: MessageBubble(
                message: 'Hello there',
                isUser: isUser,
                chatId: chatId,
                maxWidth: 360,
                sentAt: DateTime(2026, 11, 12, 14, 32),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    BoxDecoration? decorationAround(WidgetTester tester, String text) {
      final Iterable<Container> boxes = tester.widgetList<Container>(
        find.ancestor(of: find.text(text), matching: find.byType(Container)),
      );
      for (final Container c in boxes) {
        final Decoration? d = c.decoration;
        if (d is BoxDecoration && d.color != null) return d;
      }
      return null;
    }

    testWidgets('an Agents answer is a bubble', (tester) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await pumpBubble(tester, isUser: false, chatId: 'agent:chief:main');
      expect(decorationAround(tester, 'Hello there'), isNotNull);
    });

    testWidgets('a chuk_chat answer stays on the page', (tester) async {
      await pumpBubble(
        tester,
        isUser: false,
        chatId: '2b7f0c1e-0000-4000-8000-000000000001',
      );
      expect(decorationAround(tester, 'Hello there'), isNull);
    });

    testWidgets('the user bubble takes the agent colour', (tester) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await pumpBubble(
        tester,
        isUser: true,
        chatId: 'agent:chief:main',
        agentId: 'chief',
      );
      final BuildContext context = tester.element(find.text('Hello there'));
      expect(
        decorationAround(tester, 'Hello there')?.color,
        agentAccent(context, 'chief'),
      );
    });

    testWidgets('desktop hover shows react, reply and copy, no Resend', (
      tester,
    ) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Scaffold(
            body: MessageBubble(
              message: 'Hello there',
              isUser: false,
              chatId: 'agent:chief:main',
              maxWidth: 360,
              onReply: () {},
              onReaction: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Hello there')));
      await tester.pump(const Duration(milliseconds: 300));
      for (final String id in <String>['react', 'reply', 'copy']) {
        expect(
          find.byKey(ValueKey<String>('bubble-hover-$id')),
          findsOneWidget,
        );
      }
      // No "more": the messenger menu does not exist on a desktop OS.
      expect(
        find.byKey(const ValueKey<String>('bubble-hover-more')),
        findsNothing,
      );
      expect(find.byTooltip('Resend message'), findsNothing);
      expect(find.byTooltip('Retry response'), findsNothing);
      // A desktop OS: a tablet has no hover (see the next test).
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    // Owner, 2026-12-05: the phone's long-press menu (blurred window, a copy
    // of the message, an action sheet) is mobile only. On a desktop OS it
    // used to open on right click at the window's left edge.
    Future<void> pumpDesktopBubble(
      WidgetTester tester, {
      void Function(String emoji)? onReaction,
    }) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Scaffold(
            body: Center(
              child: MessageBubble(
                message: 'Hello there',
                isUser: false,
                chatId: 'agent:chief:main',
                maxWidth: 360,
                onReply: () {},
                onReaction: onReaction ?? (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<TestGesture> hover(WidgetTester tester) async {
      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Hello there')));
      await tester.pump(const Duration(milliseconds: 300));
      return mouse;
    }

    testWidgets('desktop: right click and long press open no messenger menu', (
      tester,
    ) async {
      await pumpDesktopBubble(tester);
      final TestGesture right = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await right.down(tester.getCenter(find.text('Hello there')));
      await right.up();
      await right.removePointer();
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Hello there'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('context_message_actions')),
        findsNothing,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      // The menu would show the message a second time as its preview.
      expect(find.byType(MessageBubble), findsOneWidget);
      // Nothing in the bubble opens it: no long-press or right-click handler.
      expect(
        find.byWidgetPredicate(
          (Widget w) =>
              w is GestureDetector &&
              (w.onLongPressStart != null || w.onSecondaryTapDown != null),
        ),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (Widget w) => w is Semantics && w.properties.onLongPress != null,
        ),
        findsNothing,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('desktop: react opens a popover at the button, no blur', (
      tester,
    ) async {
      String? reacted;
      await pumpDesktopBubble(tester, onReaction: (e) => reacted = e);
      await hover(tester);
      final Offset button = tester.getCenter(
        find.byKey(const ValueKey<String>('bubble-hover-react')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('bubble-hover-react')),
      );
      await tester.pumpAndSettle();
      final Finder popover = find.byKey(
        const ValueKey<String>('reaction-popover'),
      );
      expect(popover, findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      final Rect box = tester.getRect(popover);
      // Next to the button that opened it, not at the window's edge.
      expect((box.center.dx - button.dx).abs(), lessThan(box.width / 2 + 1));
      expect(box.bottom, lessThanOrEqualTo(button.dy));
      await tester.tap(find.text('🔥'));
      await tester.pumpAndSettle();
      expect(reacted, '🔥');
      expect(popover, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('desktop: copy puts the text on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpDesktopBubble(tester);
      await hover(tester);
      await tester.tap(find.byKey(const ValueKey<String>('bubble-hover-copy')));
      await tester.pump();
      expect(copied, 'Hello there');
      await tester.pump(const Duration(seconds: 5));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    // 2026-12-05: the switch held only on the phone; the desktop Agents
    // thread still showed the agent's thinking with it off.
    testWidgets('desktop Agents thread: Show thinking off hides reasoning', (
      tester,
    ) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: const Scaffold(
            body: MessageBubble(
              message: 'The song is X',
              isUser: false,
              chatId: 'agent:chief:main',
              maxWidth: 360,
              showToolCalls: true,
              showReasoningTokens: false,
              contentBlocks: <ContentBlock>[
                ContentBlock.reasoning('Internal plan'),
                ContentBlock.text('The song is X'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Internal plan'), findsNothing);
      // Nor its folded summary ("Thought for 3s").
      expect(find.textContaining('Thought'), findsNothing);
      expect(find.textContaining('The song is X'), findsWidgets);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a tablet has no hover: "more" shows at all times, finger '
        'sized, and opens the menu', (tester) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Scaffold(
            body: MessageBubble(
              message: 'Hello there',
              isUser: false,
              chatId: 'agent:chief:main',
              maxWidth: 360,
              onReply: () {},
              onReaction: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      const Key more = ValueKey<String>('bubble-hover-more');
      expect(
        find.byKey(const ValueKey<String>('bubble-hover-react')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('bubble-hover-reply')),
        findsNothing,
      );
      expect(find.byKey(more).hitTestable(), findsOneWidget);
      expect(
        tester.getSize(find.byKey(more)).shortestSide,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.byKey(more));
      await tester.pumpAndSettle();
      // The menu shows the message again as its preview.
      expect(find.byType(MessageBubble), findsNWidgets(2));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a failed Agents turn is a quiet line, not a bubble', (
      tester,
    ) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: const Scaffold(
            body: MessageBubble(
              message: 'The model service did not answer for 30 min.',
              isUser: false,
              chatId: 'agent:chief:main',
              maxWidth: 360,
              turnFailed: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('agents-failed-turn-line')),
        findsOneWidget,
      );
      expect(
        decorationAround(
          tester,
          'The model service did not answer for 30 min.',
        ),
        isNull,
      );
      expect(find.byTooltip('Resend message'), findsNothing);
      expect(find.byTooltip('Retry response'), findsNothing);
    });

    testWidgets('only the final answer is in the bubble; interim folds', (
      tester,
    ) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: const Scaffold(
            body: MessageBubble(
              message: 'Nothing new.',
              isUser: false,
              chatId: 'agent:chief:main',
              maxWidth: 360,
              contentBlocks: <ContentBlock>[
                ContentBlock.reasoning('Check the mailbox.'),
                ContentBlock.text("I'll check the mailbox."),
                ContentBlock.reasoning('Mailbox is empty.'),
                ContentBlock.text('Nothing new.'),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('Nothing new.', findRichText: true),
        findsOneWidget,
      );
      // The interim line is folded into the closed work block.
      expect(
        find.textContaining("I'll check the mailbox.", findRichText: true),
        findsNothing,
      );
    });

    testWidgets('an answer with no text draws no empty bubble', (tester) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: const Scaffold(
            body: MessageBubble(
              message: '',
              isUser: false,
              chatId: 'agent:chief:main',
              maxWidth: 360,
              contentBlocks: <ContentBlock>[
                ContentBlock.reasoning('Nothing to say.'),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (Widget w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).color != null &&
              (w.decoration! as BoxDecoration).borderRadius != null &&
              w.padding == const EdgeInsets.fromLTRB(14, 6, 14, 6),
        ),
        findsNothing,
      );
    });

    testWidgets('no stamp on the bubble itself', (tester) async {
      debugAgentsChatCoreOverride = true;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      await pumpBubble(tester, isUser: false, chatId: 'agent:chief:main');
      expect(find.textContaining('Today'), findsNothing);
    });
  });

  group('actions: no Resend, Retry on chuk_chat answers only', () {
    final MessageActionsHandler handler = MessageActionsHandler();

    List<String> ai({bool failed = false, bool agents = false}) => handler
        .buildActionsForMessage(
          index: 1,
          messageText: 'An answer',
          isUser: false,
          isStreaming: false,
          onEdit: (_) {},
          onResendMessage: (_) {},
          failed: failed,
          agentsThread: agents,
        )
        .map((MessageBubbleAction a) => a.label ?? a.tooltip)
        .toList();

    test('user messages never offer Resend', () {
      final List<String> labels = handler
          .buildUserMessageActions(index: 0, messageText: 'Hi', onEdit: (_) {})
          .map((MessageBubbleAction a) => a.label ?? a.tooltip)
          .toList();
      expect(labels, isNot(contains('Resend')));
      expect(labels, containsAll(<String>['Copy', 'Edit']));
    });

    test('a good chuk_chat answer offers Retry too (owner, 2026-11-13)', () {
      expect(ai(), contains('Retry'));
    });

    test('a good Agents answer has no Retry', () {
      expect(ai(agents: true), isNot(contains('Retry')));
    });

    test('a failed chuk_chat answer offers Retry', () {
      expect(ai(failed: true), contains('Retry'));
    });

    test('a failed Agents answer has no Retry: the host retries', () {
      expect(ai(failed: true, agents: true), isNot(contains('Retry')));
    });

    test('a run end notice row is recognised, marked or legacy', () {
      expect(
        isAgentsRunNoticeRow(<String, String>{'agentsNotice': '1'}),
        isTrue,
      );
      expect(
        isAgentsRunNoticeRow(<String, String>{
          'status': 'interrupted',
          'text': 'This run failed. No answer was written.',
        }),
        isTrue,
      );
      expect(
        isAgentsRunNoticeRow(<String, String>{
          'status': 'interrupted',
          'text': 'A real answer that was cut.',
        }),
        isFalse,
      );
    });

    test('the error mark is set and cleared on finalize', () {
      final Map<String, String> row = <String, String>{'text': 'x'};
      markTurnError(row, failed: true);
      expect(isTurnError(row), isTrue);
      markTurnError(row, failed: false);
      expect(isTurnError(row), isFalse);
    });
  });
}

// CHAT-288 (docs/REACTIONS.md): reactions as a messenger draws them.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/agents/thread/agent_thread_accent.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/chat/messages/message_reaction_badge.dart';
import 'package:chuk_chat/features/chat/messages/messenger_context_menu.dart';

Widget _wrap(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

const Key _badge = ValueKey<String>('message_reaction_badge');

/// Every BoxShadow under [root]: the badge and the selection must have none.
List<BoxShadow> _shadowsUnder(WidgetTester tester, Finder root) {
  final shadows = <BoxShadow>[];
  void collect(Decoration? d) {
    if (d is BoxDecoration) shadows.addAll(d.boxShadow ?? const []);
    if (d is ShapeDecoration) shadows.addAll(d.shadows ?? const []);
  }

  for (final w in tester.widgetList(
    find.descendant(of: root, matching: find.byType(Container)),
  )) {
    final c = w as Container;
    collect(c.decoration);
    collect(c.foregroundDecoration);
  }
  for (final w in tester.widgetList(
    find.descendant(of: root, matching: find.byType(DecoratedBox)),
  )) {
    collect((w as DecoratedBox).decoration);
  }
  return shadows;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('entries: agent first, own marked, same emoji counts 2', () {
    expect(messageReactionEntries(), isEmpty);
    expect(messageReactionEntries(own: '👍'), const [
      MessageReactionEntry('👍', mine: true),
    ]);
    expect(messageReactionEntries(own: '❤️', agent: '👀'), const [
      MessageReactionEntry('👀'),
      MessageReactionEntry('❤️', mine: true),
    ]);
    expect(messageReactionEntries(own: '🔥', agent: '🔥'), const [
      MessageReactionEntry('🔥', count: 2, mine: true),
    ]);
  });

  testWidgets('the badge overlaps the bottom corner of the bubble', (
    tester,
  ) async {
    const bubbleKey = ValueKey<String>('bubble');
    await tester.pumpWidget(
      _wrap(
        const Align(
          alignment: Alignment.topLeft,
          child: MessageReactionAnchor(
            badge: MessageReactionBadge(
              reactions: [MessageReactionEntry('😮', mine: true)],
            ),
            child: SizedBox(key: bubbleKey, width: 240, height: 80),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect bubble = tester.getRect(find.byKey(bubbleKey));
    final Rect badge = tester.getRect(find.byKey(_badge));
    // It straddles the bottom edge: part inside the bubble, part below.
    expect(badge.top, lessThan(bubble.bottom));
    expect(badge.bottom, greaterThan(bubble.bottom));
    // In the start corner, inside the bubble's width, and small.
    expect(badge.left, greaterThan(bubble.left));
    expect(badge.left - bubble.left, lessThan(24));
    expect(badge.height, lessThan(32));
  });

  testWidgets('the user\'s badge sits in the end corner', (tester) async {
    const bubbleKey = ValueKey<String>('bubble');
    await tester.pumpWidget(
      _wrap(
        const Align(
          alignment: Alignment.topRight,
          child: MessageReactionAnchor(
            alignEnd: true,
            badge: MessageReactionBadge(
              reactions: [MessageReactionEntry('👀')],
            ),
            child: SizedBox(key: bubbleKey, width: 240, height: 80),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect bubble = tester.getRect(find.byKey(bubbleKey));
    final Rect badge = tester.getRect(find.byKey(_badge));
    expect(bubble.right - badge.right, inInclusiveRange(0, 24));
    expect(badge.top, lessThan(bubble.bottom));
  });

  testWidgets('own reaction is marked with the selection fill; no glow', (
    tester,
  ) async {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.teal,
        brightness: Brightness.dark,
      ),
    );
    String? tapped;
    await tester.pumpWidget(
      _wrap(
        MessageReactionBadge(
          reactions: const [
            MessageReactionEntry('👀'),
            MessageReactionEntry('👍', mine: true),
          ],
          onTap: (e) => tapped = e,
        ),
        theme: theme,
      ),
    );
    await tester.pumpAndSettle();
    final mine = tester.widget<Container>(
      find.byKey(const ValueKey<String>('reaction_entry_👍')),
    );
    final theirs = tester.widget<Container>(
      find.byKey(const ValueKey<String>('reaction_entry_👀')),
    );
    final deco = mine.decoration as ShapeDecoration;
    expect(deco.color, theme.m3.selection);
    expect(theirs.decoration, isNull);
    expect(_shadowsUnder(tester, find.byKey(_badge)), isEmpty);
    expect(
      tester.getSemantics(
        find.byKey(const ValueKey<String>('reaction_entry_👍')),
      ),
      matchesSemantics(
        isSelected: true,
        hasSelectedState: true,
        isButton: true,
        hasTapAction: true,
        label: 'Reaction 👍',
      ),
    );
    // Only the own entry takes a tap (to take the reaction back).
    await tester.tap(find.text('👀'));
    expect(tapped, isNull);
    await tester.tap(find.text('👍'));
    expect(tapped, '👍');
  });

  testWidgets('a count shows from 2 on', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MessageReactionBadge(
          reactions: [MessageReactionEntry('🔥', count: 2, mine: true)],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('a messenger bubble draws the badge, not the old chip', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        MessageBubble(
          message: 'Done, the draft is saved.',
          isUser: false,
          messengerMode: true,
          reaction: '🔥',
          agentReaction: null,
          onReaction: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_badge), findsOneWidget);
    expect(
      find.ancestor(of: find.text('🔥'), matching: find.byType(TextButton)),
      findsNothing,
    );
    await tester.pumpAndSettle();
    // The badge's top is above the bottom of the message text's bubble.
    final Rect badge = tester.getRect(find.byKey(_badge));
    final Rect text = tester.getRect(find.text('Done, the draft is saved.'));
    expect(badge.top, greaterThan(text.bottom));
    expect(badge.top - text.bottom, lessThan(24));
  });

  testWidgets('the agent\'s 👀 on the user\'s message is not marked as own', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        const MessageBubble(
          message: 'check the routine',
          isUser: true,
          messengerMode: true,
          agentReaction: '👀',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_badge), findsOneWidget);
    final entry = tester.widget<Container>(
      find.byKey(const ValueKey<String>('reaction_entry_👀')),
    );
    await tester.pumpAndSettle();
    expect(entry.decoration, isNull);
  });

  testWidgets('long press: no glow around the preview, original hidden', (
    tester,
  ) async {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.blue,
        brightness: Brightness.dark,
      ),
    );
    await tester.pumpWidget(
      _wrap(
        MessageBubble(
          message: 'ja ist von grok bot',
          isUser: true,
          messengerMode: true,
          reaction: '👍',
          onReaction: (_) {},
          onReply: () {},
        ),
        theme: theme,
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('ja ist von grok bot'));
    await tester.pumpAndSettle();

    // The bubble in the thread is not painted while the menu shows it.
    final Finder hidden = find.ancestor(
      of: find.text('ja ist von grok bot').first,
      matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0),
    );
    await tester.pumpAndSettle();
    expect(hidden, findsOneWidget);

    // The preview and the reaction bar carry no shadow at all.
    final Finder preview = find.byKey(
      const ValueKey('context_message_preview'),
    );
    expect(_shadowsUnder(tester, preview), isEmpty);
    final Finder bar = find.byKey(const ValueKey('context_reactions'));
    expect(_shadowsUnder(tester, bar), isEmpty);

    // The current pick takes the selection fill, not an accent tint.
    final selected = tester.widget<Container>(
      find.byKey(const ValueKey<String>('context_reaction_👍')),
    );
    final deco = selected.decoration as ShapeDecoration;
    expect(deco.color, theme.m3.selection);
    expect(deco.shape, isA<CircleBorder>());

    // Closing the menu shows the bubble again.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0),
      findsNothing,
    );
  });

  testWidgets('the menu preview keeps the agent colour of the thread', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        const AgentThreadAccent(
          agentId: 'agent-oss',
          child: MessageBubble(
            message: 'agent coloured',
            isUser: true,
            messengerMode: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Color? fillOf(Finder text) {
      final Container box = tester
          .widgetList<Container>(
            find.ancestor(of: text, matching: find.byType(Container)),
          )
          .firstWhere(
            (c) =>
                c.decoration is BoxDecoration &&
                (c.decoration! as BoxDecoration).color != null,
          );
      return (box.decoration! as BoxDecoration).color;
    }

    final Color? inThread = fillOf(find.text('agent coloured'));
    await tester.longPress(find.text('agent coloured'));
    await tester.pumpAndSettle();
    final Finder previewText = find.descendant(
      of: find.byKey(const ValueKey('context_message_preview')),
      matching: find.text('agent coloured'),
    );
    expect(fillOf(previewText), inThread);
  });

  test('the picker offers what the agent may use', () {
    // The host's list (agents/runtime reactions.py REACTION_EMOJI) is this
    // list; a model reaction always has a place in the picker.
    expect(kMessengerReactions, containsAll(<String>['👍', '👎', '👀', '✅']));
  });
}

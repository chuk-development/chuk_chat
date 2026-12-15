// lib/features/chat/messages/message_reaction_badge.dart
//
// The reactions of one message as a messenger draws them (CHAT-288,
// docs/REACTIONS.md): one small badge that overlaps the bottom corner of the
// bubble, the reader's own reaction marked, a count when more than one
// person (or the agent and the reader) picked the same emoji.
//
// No glow: the badge has a fill and a ring in the page colour, never a
// coloured shadow (docs/DESIGN.md).

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// One emoji in the badge.
@immutable
class MessageReactionEntry {
  const MessageReactionEntry(this.emoji, {this.count = 1, this.mine = false});

  final String emoji;

  /// How many picked it. Printed only from 2 on.
  final int count;

  /// The reader picked it. Marked, and a tap takes it back.
  final bool mine;

  @override
  bool operator ==(Object other) =>
      other is MessageReactionEntry &&
      other.emoji == emoji &&
      other.count == count &&
      other.mine == mine;

  @override
  int get hashCode => Object.hash(emoji, count, mine);

  @override
  String toString() => 'MessageReactionEntry($emoji, $count, mine: $mine)';
}

/// The badge entries of a one-to-one thread: the agent's emoji first, then
/// the reader's. The same emoji from both is one entry with a count of 2.
List<MessageReactionEntry> messageReactionEntries({
  String? own,
  String? agent,
}) {
  final String? mine = (own == null || own.isEmpty) ? null : own;
  final String? theirs = (agent == null || agent.isEmpty) ? null : agent;
  if (mine != null && mine == theirs) {
    return <MessageReactionEntry>[
      MessageReactionEntry(mine, count: 2, mine: true),
    ];
  }
  return <MessageReactionEntry>[
    if (theirs != null) MessageReactionEntry(theirs),
    if (mine != null) MessageReactionEntry(mine, mine: true),
  ];
}

/// The badge itself.
class MessageReactionBadge extends StatelessWidget {
  const MessageReactionBadge({
    super.key = const ValueKey<String>('message_reaction_badge'),
    required this.reactions,
    this.onTap,
  });

  final List<MessageReactionEntry> reactions;

  /// Called with the emoji of a tapped entry the reader picked (to take it
  /// back). Null: the badge only shows.
  final ValueChanged<String>? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final ValueChanged<String>? tap = onTap;
    final TextStyle countStyle =
        (Theme.of(context).textTheme.labelSmall ?? const TextStyle()).copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          height: 1,
        );
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.surfaceContainerHighest,
        // A ring in the page colour cuts the badge out of the bubble it
        // overlaps, the way messengers do it. A border, not a shadow.
        shape: StadiumBorder(
          side: BorderSide(
            color: Theme.of(context).scaffoldBackgroundColor,
            width: 2,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final MessageReactionEntry entry in reactions)
              _Entry(
                entry: entry,
                countStyle: countStyle,
                onTap: entry.mine && tap != null
                    ? () => tap(entry.emoji)
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({required this.entry, required this.countStyle, this.onTap});

  final MessageReactionEntry entry;
  final TextStyle countStyle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // The reader's own pick takes the app's selection fill (the open chat
    // in the sidebar, the current list entry): `m3.selection`, no glow.
    final MaterialYouTokens m3 = Theme.of(context).m3;
    final Widget pill = Container(
      key: ValueKey<String>('reaction_entry_${entry.emoji}'),
      height: 22,
      padding: EdgeInsets.symmetric(horizontal: entry.count > 1 ? 6 : 4),
      decoration: entry.mine
          ? ShapeDecoration(
              color: m3.selection,
              // A hairline in the accent, so the own pick reads also where
              // the theme keeps its selection grey. A border, not a shadow.
              shape: StadiumBorder(
                side: BorderSide(
                  color: Theme.of(context).colorScheme.primary,
                  width: 1.2,
                ),
              ),
            )
          : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(entry.emoji, style: const TextStyle(fontSize: 14, height: 1)),
          if (entry.count > 1) ...[
            const SizedBox(width: 3),
            Text(
              '${entry.count}',
              style: entry.mine
                  ? countStyle.copyWith(color: m3.onSelection)
                  : countStyle,
            ),
          ],
        ],
      ),
    );
    return Semantics(
      label: entry.count > 1
          ? 'Reaction ${entry.emoji}, ${entry.count}'
          : 'Reaction ${entry.emoji}',
      selected: entry.mine,
      button: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: onTap == null
          ? pill
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: pill,
            ),
    );
  }
}

/// Puts [badge] over the bottom corner of [child]: the outer corner of the
/// bubble ([alignEnd] for the user's own messages, start for the agent's).
/// It reserves only the part of the badge that hangs below the bubble.
class MessageReactionAnchor extends StatelessWidget {
  const MessageReactionAnchor({
    super.key,
    required this.child,
    required this.badge,
    this.alignEnd = false,
  });

  /// How far the badge hangs below the bubble's bottom edge.
  static const double hang = 16;

  /// How far it sits in from the bubble's side.
  static const double inset = 10;

  final Widget child;
  final Widget badge;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: hang),
          child: child,
        ),
        PositionedDirectional(
          bottom: 0,
          start: alignEnd ? null : inset,
          end: alignEnd ? inset : null,
          child: badge,
        ),
      ],
    );
  }
}

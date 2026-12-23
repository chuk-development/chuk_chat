/// The building blocks of the Memory screen: topic, change, conflict and
/// import rows, and the state shown when there is nothing to list.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/assistant/memory/memory_history_text.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// "just now", "5 min ago", "today", "yesterday", "3 days ago", then the date.
String memoryWhen(BuildContext context, DateTime when, {DateTime? now}) {
  final AppLocalizations l = memoryStrings(context);
  final DateTime n = now ?? DateTime.now();
  final DateTime w = when.toLocal();
  final int minutes = n.difference(w).inMinutes;
  if (minutes >= 0 && minutes < 60) {
    return minutes < 1 ? l.memJustNow : l.memMinutesAgo(minutes);
  }
  final int days = DateTime.utc(
    n.year,
    n.month,
    n.day,
  ).difference(DateTime.utc(w.year, w.month, w.day)).inDays;
  return switch (days) {
    0 => l.memToday,
    1 => l.memYesterday,
    > 1 && < 7 => l.memDaysAgo(days),
    _ => memoryDate(context, when),
  };
}

String memoryDate(BuildContext context, DateTime when) =>
    MaterialLocalizations.of(context).formatShortDate(when.toLocal());

String capitalized(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// The quiet line under a statement.
class MemoryMeta extends StatelessWidget {
  const MemoryMeta(this.text, {super.key, this.maxLines = 1});

  final String text;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.m3.onSurfaceVariant,
      ),
    );
  }
}

/// One topic as a card: name, one line of summary, how much and how new.
class MemoryTopicTile extends StatelessWidget {
  const MemoryTopicTile({
    super.key,
    required this.topic,
    required this.index,
    required this.length,
    required this.onTap,
    this.selected = false,
  });

  final MemoryTopic topic;

  /// The place in its folder: gives the corners.
  final int index;
  final int length;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l = memoryStrings(context);
    final DateTime? at = topic.updatedAt;
    final String meta = <String>[
      topic.factCount == 1 ? l.memFactOne : l.memFactMany(topic.factCount),
      if (at != null) l.memChangedWhen(memoryWhen(context, at)),
    ].join(' · ');
    return StateSurface(
      borderRadius: listItemRadius(index: index, length: length),
      color: theme.m3.surfaceContainer,
      selected: selected,
      selectedColor: theme.colorScheme.secondaryContainer,
      squeeze: true,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            topic.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: selected
                  ? theme.colorScheme.onSecondaryContainer
                  : theme.colorScheme.onSurface,
            ),
          ),
          if (topic.summary.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              topic.summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: selected
                    ? theme.colorScheme.onSecondaryContainer
                    : theme.colorScheme.onSurface,
              ),
            ),
          ],
          const SizedBox(height: 6),
          MemoryMeta(meta),
        ],
      ),
    );
  }
}

/// One entry of "Recently learned" with its undo.
class MemoryChangeTile extends StatelessWidget {
  const MemoryChangeTile({
    super.key,
    required this.change,
    required this.topicTitle,
    required this.busy,
    required this.onUndo,
    this.onTap,
  });

  final MemoryChange change;
  final String topicTitle;
  final bool busy;

  /// Null while the computer is offline.
  final VoidCallback? onUndo;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = memoryStrings(context);
    final DateTime? at = change.at;
    final String what = switch (change.kind) {
      MemoryChangeKind.added => l.memHistNew,
      MemoryChangeKind.updated => l.memKindUpdated,
      MemoryChangeKind.moved => l.memKindMoved,
      MemoryChangeKind.removed => l.memHistDeleted,
    };
    return MemoryRecentRow(
      lines: <String>[change.text.isEmpty ? change.before : change.text],
      before: change.before.isNotEmpty && change.text.isNotEmpty
          ? '${l.memHistBefore}: ${change.before}'
          : '',
      meta: <String>[
        what,
        if (topicTitle.isNotEmpty) topicTitle,
        if (at != null) memoryWhen(context, at),
      ].join(' · '),
      busy: busy,
      undoKey: 'memory-undo-${change.id}',
      undoLabel: l.memHistUndo,
      onUndo: onUndo,
      onTap: onTap,
    );
  }
}

/// The look of a row of "Recently learned": what stands there now, what was
/// there before, and the undo.
class MemoryRecentRow extends StatelessWidget {
  const MemoryRecentRow({
    super.key,
    required this.lines,
    required this.before,
    required this.meta,
    required this.busy,
    required this.undoKey,
    required this.undoLabel,
    required this.onUndo,
    required this.onTap,
  });

  final List<String> lines;
  final String before;
  final String meta;
  final bool busy;
  final String undoKey;
  final String undoLabel;
  final VoidCallback? onUndo;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return ExpressiveTile(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (final (int i, String line) in lines.indexed) ...<Widget>[
                  if (i > 0) const SizedBox(height: 4),
                  Text(
                    line,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(height: 1.35),
                  ),
                ],
                if (before.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  MemoryMeta(before, maxLines: 2),
                ],
                const SizedBox(height: 4),
                MemoryMeta(meta, maxLines: 2),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (busy)
            const SizedBox.square(
              dimension: 48,
              child: Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            ExpressiveIconButton(
              key: ValueKey<String>(undoKey),
              hugeIcon: HugeIcons.undo02,
              tooltip: undoLabel,
              onTap: onUndo,
            ),
        ],
      ),
    );
  }
}

/// Two statements that disagree. The user says which one is right.
class MemoryConflictCard extends StatelessWidget {
  const MemoryConflictCard({
    super.key,
    required this.conflict,
    required this.busy,
    required this.enabled,
    required this.onRight,
    required this.onBoth,
  });

  final MemoryConflict conflict;
  final bool busy;
  final bool enabled;
  final ValueChanged<MemoryFact> onRight;
  final VoidCallback onBoth;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l = memoryStrings(context);
    final bool on = enabled && !busy;
    return ExpressiveCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 10),
            child: Text(
              l.memHistCollisionTitle,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final (int i, MemoryFact f) in <MemoryFact>[
            conflict.a,
            conflict.b,
          ].indexed) ...<Widget>[
            if (i > 0) const SizedBox(height: kListItemGap),
            StateSurface(
              key: ValueKey<String>('memory-right-${f.id}'),
              borderRadius: listItemRadius(
                index: i,
                length: 2,
                outer: 12,
                joint: 4,
              ),
              color: theme.m3.surfaceContainerHighest,
              squeeze: true,
              enabled: on,
              onTap: on ? () => onRight(f) : null,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    f.text,
                    style: theme.textTheme.bodyLarge?.copyWith(height: 1.35),
                  ),
                  if (_from(context, f) case final String from
                      when from.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    MemoryMeta(from),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: MemoryAction(
              key: ValueKey<String>('memory-both-${conflict.key}'),
              label: l.memBothRight,
              onTap: on ? onBoth : null,
            ),
          ),
        ],
      ),
    );
  }

  static String _from(BuildContext context, MemoryFact f) => <String>[
    if (memoryFactSource(memoryStrings(context), f) case final String from
        when from.isNotEmpty)
      from,
    if (f.date case final DateTime d) memoryDate(context, d),
  ].join(' · ');
}

/// How far the Sidekick is with the files the user gave it in the chat.
class MemoryReadingCard extends StatelessWidget {
  const MemoryReadingCard({super.key, required this.reading});

  final MemoryReading reading;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = memoryStrings(context);
    final ThemeData theme = Theme.of(context);
    return ExpressiveCard(
      key: const ValueKey<String>('memory-reading'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            l.memReading,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          MemoryMeta(
            <String>[
              l.memReadingCount('${reading.done}', '${reading.total}'),
              if (reading.failed > 0) l.memReadingFailed(reading.failed),
            ].join(' · '),
            maxLines: 2,
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: (reading.done + reading.failed) / reading.total,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
          ),
        ],
      ),
    );
  }
}

/// A small labelled action inside a card.
class MemoryAction extends StatelessWidget {
  const MemoryAction({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.danger = false,
  });

  final String label;
  final HugeIconData? icon;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color ink = danger ? scheme.error : scheme.onSurface;
    final HugeIconData? glyph = icon;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: MorphTap(
        onTap: onTap,
        color: theme.m3.surfaceContainerHighest,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (glyph != null) ...<Widget>[
              HugeIcon(glyph, size: 18, color: ink),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The middle of the page when there is nothing to list.
class MemoryStateView extends StatelessWidget {
  const MemoryStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final HugeIconData icon;
  final String title;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? label = actionLabel;
    final VoidCallback? action = onAction;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          MediaQuery.paddingOf(context).top + 24,
          24,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 72,
                height: 72,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: theme.m3.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(26),
                ),
                child: HugeIcon(
                  icon,
                  size: 32,
                  color: theme.m3.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                text,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.m3.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              if (label != null && action != null) ...<Widget>[
                const SizedBox(height: 24),
                ExpressiveButton(
                  key: const ValueKey<String>('memory-state-action'),
                  label: label,
                  onTap: action,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

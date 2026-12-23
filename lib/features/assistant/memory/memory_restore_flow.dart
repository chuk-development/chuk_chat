/// Taking something back: run it, ask when a newer statement is in the way,
/// and offer the undo.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/desktop/desktop_dialog.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_text.dart';
import 'package:chuk_chat/features/assistant/memory/memory_widgets.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/loading_indicator.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// Runs [step]. [key] names the row for the busy and the "taken back" mark.
/// True when the memory changed.
Future<bool> runMemoryRestore(
  BuildContext context,
  SidekickMemoryController memory,
  MemoryRestore step, {
  required String key,
  String? done,
}) async {
  if (memory.busy.contains(key)) return false;
  final AppLocalizations l = memoryStrings(context);
  final ScaffoldMessengerState bars = ScaffoldMessenger.of(context);
  try {
    MemoryRestoreResult result = await memory.restore(step, busyKey: key);
    if (result.blocked) {
      if (!context.mounted) return false;
      final bool? old = await showAgentsSheetOrDialog<bool>(
        context: context,
        builder: (_) => MemoryCollisionSheet(collisions: result.collisions),
      );
      if (old != true) {
        if (old == false) AppNotifications.showOn(bars, l.memHistKept);
        return false;
      }
      result = await memory.restore(step.forced, busyKey: key);
    }
    if (result.nothing || result.blocked) {
      AppNotifications.showOn(bars, l.memHistNothing);
      return false;
    }
    final String? version = result.version;
    if (version != null) memory.markTakenBack(key, version);
    _notice(
      bars,
      memory,
      done ?? l.memHistDone,
      l.memHistUndo,
      version == null
          ? null
          : () => unawaited(_undo(bars, l, memory, version, key)),
    );
    return true;
  } on TopicMemoryException catch (e) {
    AppNotifications.showOn(
      bars,
      memoryProblem(l, e),
      kind: AppNotificationKind.error,
    );
    return false;
  }
}

/// Shows [text] with an undo as long as the undo can work.
void _notice(
  ScaffoldMessengerState bars,
  SidekickMemoryController memory,
  String text,
  String label,
  VoidCallback? undo,
) {
  if (!bars.mounted) return;
  final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar =
      AppNotifications.showOn(
        bars,
        text,
        duration: Duration(seconds: undo == null ? 2 : 8),
        actionLabel: undo == null ? null : label,
        onAction: undo,
      );
  void close() {
    if (bars.mounted) bar.close();
  }

  memory.closeNotice = close;
  unawaited(
    bar.closed.then((_) {
      if (identical(memory.closeNotice, close)) memory.closeNotice = null;
    }),
  );
}

/// The undo of a step back is a step back over it. Nothing asks here: when a
/// newer statement is in the way the notice says that nothing changed.
Future<void> _undo(
  ScaffoldMessengerState bars,
  AppLocalizations l,
  SidekickMemoryController memory,
  String version,
  String key,
) async {
  memory.closeNotice?.call();
  try {
    final MemoryRestoreResult result = await memory.restore(
      MemoryRestore.entry(version),
      busyKey: key,
    );
    if (!result.blocked) memory.markTakenBack(key, null);
    if (!bars.mounted) return;
    AppNotifications.showOn(
      bars,
      result.blocked
          ? '${l.memHistCollisionText} ${l.memHistKept}'
          : l.memHistUndone,
    );
  } on TopicMemoryException catch (e) {
    if (!bars.mounted) return;
    AppNotifications.showOn(
      bars,
      memoryProblem(l, e),
      kind: AppNotificationKind.error,
    );
  }
}

/// Asks before the whole memory goes back to [day]. [version] is the last
/// entry of that day.
Future<void> goBackToMemoryDay(
  BuildContext context,
  SidekickMemoryController memory,
  MemoryVersion version,
) async {
  final AppLocalizations l = memoryStrings(context);
  final MemoryRestore step = MemoryRestore.day(version.id);
  final MemoryRestoreResult? seen =
      await showAgentsSheetOrDialog<MemoryRestoreResult>(
        context: context,
        builder: (_) => _DayPreview(
          day: memoryDayInText(context, version.day),
          load: () => memory.service.restore(step, dryRun: true),
        ),
      );
  if (seen == null || !context.mounted) return;
  await runMemoryRestore(
    context,
    memory,
    // The preview showed what is replaced, and the user said yes to it.
    seen.collisions.isEmpty ? step : step.forced,
    key: 'day-${version.id}',
    done: l.memHistDayDone,
  );
}

/// One statement with the word that says what it is.
class MemoryStatement extends StatelessWidget {
  const MemoryStatement({
    super.key,
    required this.label,
    required this.text,
    this.quiet = false,
  });

  final String label;
  final String text;

  /// Not what counts now: the old one, or the one that goes.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool none = text.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.m3.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          none ? memoryStrings(context).memHistNothingThere : text,
          style: theme.textTheme.bodyLarge?.copyWith(
            height: 1.4,
            color: quiet || none
                ? theme.m3.onSurfaceVariant
                : theme.colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

/// The card that a statement, or two of them, stand on.
class MemoryStatementCard extends StatelessWidget {
  const MemoryStatementCard({
    super.key,
    required this.index,
    required this.length,
    required this.statements,
    this.title,
    this.note,
    this.trailing,
    this.high = false,
  });

  final int index;
  final int length;
  final String? title;
  final List<MemoryStatement> statements;

  /// The quiet line under the statements.
  final String? note;
  final Widget? trailing;

  /// On a sheet or a dialog, which is itself a container colour.
  final bool high;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? name = title;
    final Widget? end = trailing;
    return Container(
      margin: EdgeInsets.only(top: index == 0 ? 0 : kListItemGap),
      decoration: BoxDecoration(
        color: high
            ? theme.m3.surfaceContainerHighest
            : theme.m3.surfaceContainer,
        borderRadius: listItemRadius(index: index, length: length),
      ),
      padding: EdgeInsets.fromLTRB(18, 14, end == null ? 18 : 10, 14),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (name != null && name.isNotEmpty) ...<Widget>[
                  Text(
                    name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                for (final (int i, MemoryStatement s)
                    in statements.indexed) ...<Widget>[
                  if (i > 0) const SizedBox(height: 10),
                  s,
                ],
                if (note case final String text) ...<Widget>[
                  const SizedBox(height: 6),
                  MemoryMeta(text),
                ],
              ],
            ),
          ),
          if (end != null) ...<Widget>[const SizedBox(width: 8), end],
        ],
      ),
    );
  }
}

/// The frame of the two questions: a title, a text, what it is about, and
/// the answers. The middle scrolls, the answers stay in view.
class _Question extends StatelessWidget {
  const _Question({
    super.key,
    required this.title,
    required this.text,
    required this.children,
    required this.actions,
  });

  final String title;
  final String text;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                children: <Widget>[
                  Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.m3.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 16),
                  ...children,
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<Widget> _collisionCards(
  AppLocalizations l,
  List<MemoryCollision> collisions,
) => <Widget>[
  for (final (int i, MemoryCollision c) in collisions.indexed)
    MemoryStatementCard(
      index: i,
      length: collisions.length,
      high: true,
      title: memoryPlaceTitle(l, c.path, c.title),
      statements: <MemoryStatement>[
        MemoryStatement(label: l.memHistBefore, text: c.then),
        MemoryStatement(label: l.memHistNow, text: c.now),
      ],
    ),
];

/// Both statements, and the user says which one stays. Pops true for the old
/// ones, false for the ones that stand there now.
class MemoryCollisionSheet extends StatelessWidget {
  const MemoryCollisionSheet({super.key, required this.collisions});

  final List<MemoryCollision> collisions;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = memoryStrings(context);
    return _Question(
      key: const ValueKey<String>('memory-collision'),
      title: l.memHistCollisionTitle,
      text: l.memHistCollisionText,
      actions: <Widget>[
        ExpressiveButton(
          key: const ValueKey<String>('memory-collision-now'),
          label: l.memHistKeepNow,
          tonal: true,
          onTap: () => Navigator.of(context).pop(false),
        ),
        ExpressiveButton(
          key: const ValueKey<String>('memory-collision-then'),
          label: collisions.length == 1
              ? l.memHistUseOldOne
              : l.memHistUseOldMany,
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
      children: _collisionCards(l, collisions),
    );
  }
}

/// What "Go back to this day" would change. Pops the answer the user saw.
class _DayPreview extends StatefulWidget {
  const _DayPreview({required this.day, required this.load});

  final String day;
  final Future<MemoryRestoreResult> Function() load;

  @override
  State<_DayPreview> createState() => _DayPreviewState();
}

class _DayPreviewState extends State<_DayPreview> {
  MemoryRestoreResult? _result;
  TopicMemoryException? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    MemoryRestoreResult? result;
    TopicMemoryException? error;
    try {
      result = await widget.load();
    } on TopicMemoryException catch (e) {
      error = e;
    }
    if (!mounted) return;
    setState(() {
      _result = result;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = memoryStrings(context);
    final MemoryRestoreResult? result = _result;
    final TopicMemoryException? error = _error;
    final bool can =
        result != null &&
        (result.changes.isNotEmpty || result.collisions.isNotEmpty);
    return _Question(
      key: const ValueKey<String>('memory-day-preview'),
      title: l.memHistDayAsk(widget.day),
      text: l.memHistDayText,
      actions: <Widget>[
        ExpressiveButton(
          key: const ValueKey<String>('memory-day-cancel'),
          label: can || (result == null && error == null)
              ? l.memHistCancel
              : l.memHistClose,
          tonal: true,
          onTap: () => Navigator.of(context).pop(),
        ),
        if (can)
          ExpressiveButton(
            key: const ValueKey<String>('memory-day-yes'),
            label: l.memHistDayYes,
            onTap: () => Navigator.of(context).pop(result),
          ),
      ],
      children: <Widget>[
        if (error != null)
          MemoryMeta(memoryProblem(l, error), maxLines: 4)
        else if (result == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: M3LoadingIndicator()),
          )
        else if (!can)
          MemoryMeta(l.memHistNothing, maxLines: 3)
        else ...<Widget>[
          if (result.changes.isNotEmpty) ...<Widget>[
            _label(context, l.memHistDayChanges),
            for (final (int i, MemoryDiff c) in result.changes.indexed)
              MemoryStatementCard(
                index: i,
                length: result.changes.length,
                high: true,
                title: memoryPlaceTitle(l, c.path, c.title),
                statements: _preview(l, c),
              ),
            if (result.more > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 10, 2, 0),
                child: MemoryMeta(l.memHistAndMore(result.more)),
              ),
          ],
          if (result.collisions.isNotEmpty) ...<Widget>[
            if (result.changes.isNotEmpty) const SizedBox(height: 12),
            _label(context, l.memHistDayNewer),
            ..._collisionCards(l, result.collisions),
          ],
        ],
      ],
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
  );

  static List<MemoryStatement> _preview(AppLocalizations l, MemoryDiff c) =>
      switch (c.kind) {
        MemoryDiffKind.added => <MemoryStatement>[
          MemoryStatement(label: l.memHistComesBack, text: c.text),
        ],
        MemoryDiffKind.removed || MemoryDiffKind.ended => <MemoryStatement>[
          MemoryStatement(label: l.memHistGoesAway, text: c.text, quiet: true),
        ],
        MemoryDiffKind.changed when c.isMove => <MemoryStatement>[
          MemoryStatement(label: memoryMoved(l, c), text: c.text),
        ],
        MemoryDiffKind.changed => <MemoryStatement>[
          MemoryStatement(label: l.memHistNow, text: c.before, quiet: true),
          MemoryStatement(label: l.memHistAfterwards, text: c.after),
        ],
      };
}

/// One statement as a line of text. A tap opens where it comes from and what
/// the user can do with it.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/desktop/desktop_dialog.dart';
import 'package:chuk_chat/features/assistant/memory/memory_widgets.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/widgets/menu_tile_group.dart';

/// Runs [edit] and says how it went. [done] is shown when it worked.
Future<void> runMemoryEdit(
  BuildContext context,
  Future<String?> edit, {
  String? done,
}) async {
  final String? problem = await edit;
  if (!context.mounted) return;
  if (problem != null) {
    AppNotifications.show(context, problem, kind: AppNotificationKind.error);
  } else if (done != null) {
    AppNotifications.show(context, done);
  }
}

class MemoryFactView extends StatefulWidget {
  const MemoryFactView({
    super.key,
    required this.controller,
    required this.fact,
    this.initiallyOpen = false,
  });

  final SidekickMemoryController controller;
  final MemoryFact fact;
  final bool initiallyOpen;

  @override
  State<MemoryFactView> createState() => _MemoryFactViewState();
}

class _MemoryFactViewState extends State<MemoryFactView> {
  late bool _open = widget.initiallyOpen;

  MemoryFact get _fact => widget.fact;
  SidekickMemoryController get _c => widget.controller;

  Future<void> _edit() async {
    final String? text = await showAgentsSheetOrDialog<String>(
      context: context,
      builder: (_) => _EditFact(text: _fact.text),
    );
    if (text == null || !mounted) return;
    await runMemoryEdit(context, _c.editFact(_fact, text));
  }

  Future<void> _move() async {
    final MemoryOverview? all = _c.overview;
    if (all == null) return;
    final String? path = await showMenuSheet<String>(
      context,
      header: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          'Move to',
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
      groups: <List<Widget>>[
        for (final (_, List<MemoryTopic> topics) in all.byFolder)
          <Widget>[
            for (final MemoryTopic t in topics)
              if (t.path != _fact.path)
                Builder(
                  builder: (BuildContext row) => MenuActionRow(
                    key: ValueKey<String>('memory-move-${t.path}'),
                    label: t.title,
                    subtitle: t.folder.isEmpty ? null : t.folder,
                    onTap: () => Navigator.of(row).pop(t.path),
                  ),
                ),
          ],
      ].where((List<Widget> g) => g.isNotEmpty).toList(),
    );
    if (path == null || !mounted) return;
    final String title = all.topicAt(path)?.title ?? titleFromPath(path);
    await runMemoryEdit(
      context,
      _c.moveFact(_fact, path),
      done: 'Moved to $title',
    );
  }

  Future<void> _forget() async {
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        key: const ValueKey<String>('memory-forget-confirm'),
        title: const Text('Forget this for good?'),
        content: Text(
          '"${_fact.text}"\n\nIt is deleted from your computer. '
          'You cannot undo this.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey<String>('memory-forget-yes'),
            onPressed: () => Navigator.of(c).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(c).colorScheme.error,
            ),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await runMemoryEdit(context, _c.forgetFact(_fact), done: 'Forgotten');
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool old = _fact.until != null;
    final TextStyle style = (theme.textTheme.bodyLarge ?? const TextStyle())
        .copyWith(
          height: 1.5,
          color: old ? theme.m3.onSurfaceVariant : theme.colorScheme.onSurface,
        );
    final double line = MediaQuery.textScalerOf(context)
        .scale((style.fontSize ?? 16) * 1.5);
    return Semantics(
      button: true,
      expanded: _open,
      child: StateSurface(
        borderRadius: BorderRadius.circular(kRadiusLg),
        color: _open ? theme.m3.surfaceContainer : null,
        onTap: () => setState(() => _open = !_open),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // As high as one line, so the dot is centred on the first.
                SizedBox(
                  width: 6,
                  height: line,
                  child: Center(
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: old
                            ? theme.m3.outline
                            : theme.colorScheme.accentDot,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(_fact.text, style: style),
                      if (_fact.until case final DateTime until)
                        MemoryMeta('until ${memoryDate(context, until)}'),
                    ],
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _open
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 0, 6),
                      child: _details(context),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }

  Widget _details(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool on = _c.online && !_c.busy.contains(_fact.id);
    final String from = <String>[
      if (_fact.sourceLabel.isNotEmpty) _fact.sourceLabel,
      if (_fact.date case final DateTime d) memoryDate(context, d),
    ].join(' · ');
    final bool wroteIt = _fact.sourceKind == 'user';
    return Column(
      key: ValueKey<String>('memory-source-${_fact.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_fact.quote.isNotEmpty && !wroteIt) ...<Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: theme.m3.outline, width: 3),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const MemoryMeta('You said'),
                  const SizedBox(height: 2),
                  Text(
                    _fact.quote,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        MemoryMeta(from.isEmpty ? 'No source was kept.' : from, maxLines: 3),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            if (_fact.until == null) ...<Widget>[
              MemoryAction(
                key: ValueKey<String>('memory-edit-${_fact.id}'),
                icon: HugeIcons.edit02,
                label: 'Edit',
                onTap: on ? () => unawaited(_edit()) : null,
              ),
              if ((_c.overview?.topics.length ?? 0) > 1)
                MemoryAction(
                  key: ValueKey<String>('memory-move-fact-${_fact.id}'),
                  icon: HugeIcons.folder03,
                  label: 'Move',
                  onTap: on ? () => unawaited(_move()) : null,
                ),
            ],
            MemoryAction(
              key: ValueKey<String>('memory-forget-${_fact.id}'),
              icon: HugeIcons.delete02,
              label: 'Forget',
              danger: true,
              onTap: on ? () => unawaited(_forget()) : null,
            ),
          ],
        ),
      ],
    );
  }
}

extension on ColorScheme {
  /// The small mark in front of a statement: quiet, not the full accent.
  Color get accentDot => onSurfaceVariant.withValues(alpha: 0.6);
}

/// The editor of one statement: a sheet on a phone, a dialog on a desktop.
class _EditFact extends StatefulWidget {
  const _EditFact({required this.text});

  final String text;

  @override
  State<_EditFact> createState() => _EditFactState();
}

class _EditFactState extends State<_EditFact> {
  late final TextEditingController _text = TextEditingController(
    text: widget.text,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          24,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Edit',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            const MemoryMeta(
              'Your own words always win over what was learned.',
              maxLines: 2,
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: theme.m3.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(kRadiusLg),
              ),
              child: TextField(
                key: const ValueKey<String>('memory-edit-text'),
                controller: _text,
                autofocus: true,
                minLines: 2,
                maxLines: 8,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                ExpressiveButton(
                  label: 'Cancel',
                  tonal: true,
                  onTap: () => Navigator.of(context).pop(),
                ),
                ExpressiveButton(
                  key: const ValueKey<String>('memory-edit-save'),
                  label: 'Save',
                  onTap: () => Navigator.of(context).pop(_text.text),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The history of what a Sidekick knows: every change by day, what was there
/// before, and the way back (docs/agents/TOPIC_MEMORY.md, "Versions").
///
/// A phone opens an entry as a page. A wide window shows the list on the left
/// and the open entry on the right.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/assistant/memory/memory_history_controller.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_text.dart';
import 'package:chuk_chat/features/assistant/memory/memory_restore_flow.dart';
import 'package:chuk_chat/features/assistant/memory/memory_widgets.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/loading_indicator.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// From this width on the list and the open entry stand side by side.
const double _kTwoPaneWidth = 760;
const double _kListWidth = 380;
const double _kMeasure = 720;

/// So close to the end the next page is asked for.
const double _kLoadAhead = 600;

/// The round button that opens the history. Null for a host that keeps none.
Widget? memoryHistoryButton(
  BuildContext context,
  SidekickMemoryController memory, {
  String? path,
}) => memory.hasHistory
    ? FloatingHeaderButton(
        key: const ValueKey<String>('memory-open-history'),
        hugeIcon: HugeIcons.clock01,
        tooltip: memoryStrings(context).memHistOpen,
        onPressed: () =>
            unawaited(MemoryHistoryPage.open(context, memory, path: path)),
      )
    : null;

class MemoryHistoryPage extends StatefulWidget {
  const MemoryHistoryPage({
    super.key,
    required this.memory,
    this.path,
    this.entry,
  });

  final SidekickMemoryController memory;

  /// Only this topic.
  final String? path;

  /// Starts with this entry open.
  final MemoryVersion? entry;

  static Future<void> open(
    BuildContext context,
    SidekickMemoryController memory, {
    String? path,
    MemoryVersion? entry,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) =>
          MemoryHistoryPage(memory: memory, path: path, entry: entry),
    ),
  );

  @override
  State<MemoryHistoryPage> createState() => _MemoryHistoryPageState();
}

class _MemoryHistoryPageState extends State<MemoryHistoryPage> {
  late final MemoryHistoryController _c = MemoryHistoryController(
    memory: widget.memory,
    path: widget.path,
  );
  final ScrollController _scroll = ScrollController();

  /// The user opened an entry, or the first one was opened for them.
  bool _chosen = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeMore);
    final MemoryVersion? entry = widget.entry;
    if (entry != null) {
      _chosen = true;
      unawaited(_c.show(entry));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _c.dispose();
    super.dispose();
  }

  void _maybeMore() {
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < _kLoadAhead &&
        _c.moreError == null) {
      unawaited(_c.loadMore());
    }
  }

  void _open(MemoryVersion v, {required bool wide}) {
    _chosen = true;
    unawaited(_c.show(v));
    if (wide) return;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => _EntryPage(controller: _c)),
      ),
    );
  }

  String _title(AppLocalizations l) {
    final String? path = widget.path;
    if (path == null) return l.memHistTitle;
    return l.memHistOf(
      widget.memory.overview?.topicAt(path)?.title ?? titleFromPath(path),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints box) {
      final bool wide = box.maxWidth >= _kTwoPaneWidth;
      return ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[_c, widget.memory]),
        builder: (BuildContext context, _) {
          final List<MemoryVersion>? all = _c.versions;
          // The first page can be shorter than the window.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _maybeMore();
            if (wide && !_chosen && all != null && all.isNotEmpty) {
              _open(all.first, wide: true);
            }
          });
          return FloatingPageScaffold(
            appBar: FloatingAppBar(title: Text(_title(memoryStrings(context)))),
            body: Builder(
              builder: (BuildContext context) => all == null || all.isEmpty
                  ? _state(context, all)
                  : wide
                  ? _wide(context, all)
                  : _list(context, all, wide: false),
            ),
          );
        },
      );
    },
  );

  Widget _state(BuildContext context, List<MemoryVersion>? all) {
    final AppLocalizations l = memoryStrings(context);
    final MemoryHostState host = widget.memory.hostState;
    if (all != null) {
      return MemoryStateView(
        key: const ValueKey<String>('memory-history-empty'),
        icon: HugeIcons.clock01,
        title: l.memHistEmptyTitle,
        text: l.memHistEmptyText,
      );
    }
    if (host == MemoryHostState.offline) {
      return MemoryStateView(
        key: const ValueKey<String>('memory-history-offline'),
        icon: HugeIcons.cloudOff,
        title: l.memHistOfflineTitle,
        text: l.memHistOfflineText,
      );
    }
    if (host == MemoryHostState.unsupported || !widget.memory.hasHistory) {
      return MemoryStateView(
        key: const ValueKey<String>('memory-history-unsupported'),
        icon: HugeIcons.computer,
        title: l.memHistOldHostTitle,
        text: l.memHistOldHostText,
      );
    }
    final TopicMemoryException? error = _c.error;
    if (error != null && error.problem != MemoryProblem.offline) {
      return MemoryStateView(
        key: const ValueKey<String>('memory-history-error'),
        icon: HugeIcons.alertCircle,
        title: l.memHistErrorTitle,
        text: memoryProblem(l, error),
        actionLabel: l.memHistRetry,
        onAction: () => unawaited(_c.reload()),
      );
    }
    return const Center(
      key: ValueKey<String>('memory-history-loading'),
      child: M3LoadingIndicator(),
    );
  }

  Widget _wide(BuildContext context, List<MemoryVersion> all) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      SizedBox(width: _kListWidth, child: _list(context, all, wide: true)),
      VerticalDivider(
        width: 1,
        thickness: 1,
        color: Theme.of(context).m3.outlineVariant,
      ),
      Expanded(child: _EntryView(controller: _c)),
    ],
  );

  /// The rows with their place in the day, a header before each day.
  Widget _list(
    BuildContext context,
    List<MemoryVersion> all, {
    required bool wide,
  }) {
    final List<Widget Function(BuildContext)> rows =
        <Widget Function(BuildContext)>[
          if (!_c.online)
            (_) => MemoryMeta(
              '${memoryStrings(context).memHistOfflineTitle}.',
              key: const ValueKey<String>('memory-history-offline-note'),
              maxLines: 2,
            ),
        ];
    for (int from = 0; from < all.length;) {
      final DateTime? day = all[from].day;
      int to = from;
      while (to < all.length && all[to].day == day) {
        to++;
      }
      final int first = from;
      rows.add(
        (BuildContext context) => _DayHeader(
          day: memoryDay(context, day),
          // After the newest entry there is nothing to go back over.
          onGoBack: widget.path != null || first == 0
              ? null
              : _c.online && widget.memory.busy.isEmpty
              ? () => unawaited(
                  goBackToMemoryDay(context, widget.memory, all[first]),
                )
              : () {},
          goBackKey: 'memory-day-back-${all[first].id}',
        ),
      );
      for (int i = from; i < to; i++) {
        final int index = i - first;
        final int length = to - first;
        rows.add(
          (_) => Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : kListItemGap),
            child: _EntryTile(
              key: ValueKey<String>('memory-entry-${all[first + index].id}'),
              version: all[first + index],
              borderRadius: listItemRadius(index: index, length: length),
              selected: wide && _c.open?.id == all[first + index].id,
              places: widget.path == null ? _places(all[first + index]) : '',
              onTap: () => _open(all[first + index], wide: wide),
            ),
          ),
        );
      }
      from = to;
    }
    rows.add(_footer);
    final EdgeInsets page = MediaQuery.paddingOf(context);
    return ListView.builder(
      key: const ValueKey<String>('memory-history-list'),
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        wide ? 12 : 16,
        24 + page.bottom,
      ).add(floatingHeaderInset(context)).resolve(Directionality.of(context)),
      itemCount: rows.length,
      itemBuilder: (BuildContext context, int i) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _kMeasure),
          child: rows[i](context),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final AppLocalizations l = memoryStrings(context);
    final TopicMemoryException? problem = _c.moreError;
    if (problem != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: <Widget>[
            MemoryMeta(memoryProblem(l, problem), maxLines: 3),
            const SizedBox(height: 8),
            MemoryAction(
              key: const ValueKey<String>('memory-history-more-retry'),
              label: l.memHistRetry,
              onTap: () => unawaited(_c.loadMore()),
            ),
          ],
        ),
      );
    }
    return _c.hasMore
        ? const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: M3LoadingIndicator()),
          )
        : const SizedBox.shrink();
  }

  String _places(MemoryVersion v) {
    final AppLocalizations l = memoryStrings(context);
    return memoryPlaces(l, <String>[
      for (final String p in v.paths)
        memoryPlaceTitle(
          l,
          p,
          widget.memory.overview?.topicAt(p)?.title ?? titleFromPath(p),
        ),
    ]);
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.day,
    required this.onGoBack,
    required this.goBackKey,
  });

  final String day;
  final VoidCallback? onGoBack;
  final String goBackKey;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VoidCallback? back = onGoBack;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 14, 0, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                day,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (back != null)
              Flexible(
                flex: 2,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: StateSurface(
                    key: ValueKey<String>(goBackKey),
                    borderRadius: BorderRadius.circular(12),
                    onTap: back,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Text(
                      memoryStrings(context).memHistGoBackDay,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.m3.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One entry: what changed, where, who and when.
class _EntryTile extends StatelessWidget {
  const _EntryTile({
    super.key,
    required this.version,
    required this.borderRadius,
    required this.selected,
    required this.places,
    required this.onTap,
  });

  final MemoryVersion version;
  final BorderRadius borderRadius;
  final bool selected;
  final String places;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l = memoryStrings(context);
    final TextStyle style = (theme.textTheme.bodyLarge ?? const TextStyle())
        .copyWith(
          fontWeight: FontWeight.w600,
          height: 1.35,
          color: selected ? theme.colorScheme.onSecondaryContainer : null,
        );
    return StateSurface(
      borderRadius: borderRadius,
      color: theme.m3.surfaceContainer,
      selected: selected,
      selectedColor: theme.colorScheme.secondaryContainer,
      squeeze: true,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 13, 18, 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // As high as one line, so the icon is centred on the first.
          SizedBox(
            width: 20,
            height: MediaQuery.textScalerOf(context)
                .scale((style.fontSize ?? 16) * 1.35),
            child: Center(
              child: HugeIcon(
                memoryAuthorIcon(version),
                size: 20,
                color: theme.m3.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(memoryWhat(l, version), style: style),
                if (places.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 1),
                  Text(
                    places,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: selected
                          ? theme.colorScheme.onSecondaryContainer
                          : null,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                MemoryMeta(
                  _meta(context, version, withDay: false),
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _meta(BuildContext context, MemoryVersion v, {required bool withDay}) {
  final AppLocalizations l = memoryStrings(context);
  return <String>[
    if (!v.isStart) memoryAuthorName(l, v.who),
    memorySource(l, v),
    if (withDay && v.day != null) memoryDay(context, v.day),
    memoryTime(context, v.at),
  ].where((String s) => s.isNotEmpty).join(' · ');
}

/// The open entry as a page of its own (phone).
class _EntryPage extends StatelessWidget {
  const _EntryPage({required this.controller});

  final MemoryHistoryController controller;

  @override
  Widget build(BuildContext context) => FloatingPageScaffold(
    appBar: FloatingAppBar(
      title: Text(memoryStrings(context).memHistEntryTitle),
    ),
    body: _EntryView(controller: controller),
  );
}

/// What one entry changed, and the way back.
class _EntryView extends StatelessWidget {
  const _EntryView({required this.controller});

  final MemoryHistoryController controller;

  SidekickMemoryController get _memory => controller.memory;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[controller, _memory]),
    builder: (BuildContext context, _) {
      final AppLocalizations l = memoryStrings(context);
      final MemoryVersion? v = controller.open;
      if (v == null) {
        return Center(child: MemoryMeta(l.memHistChoose));
      }
      final MemoryVersionDetail? detail = controller.detail;
      if (detail == null) {
        final TopicMemoryException? error = controller.detailError;
        if (error == null) return const Center(child: M3LoadingIndicator());
        return MemoryStateView(
          key: const ValueKey<String>('memory-entry-error'),
          icon: controller.online ? HugeIcons.alertCircle : HugeIcons.cloudOff,
          title: controller.online
              ? l.memHistEntryErrorTitle
              : l.memHistOfflineTitle,
          text: controller.online
              ? memoryProblem(l, error)
              : l.memHistOfflineText,
          actionLabel: l.memHistRetry,
          onAction: () => unawaited(controller.show(v)),
        );
      }
      final List<Widget Function(BuildContext)> rows = _rows(l, v, detail);
      return ListView.builder(
        key: ValueKey<String>('memory-entry-view-${v.id}'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24)
            .add(floatingHeaderInset(context))
            .add(EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom)),
        itemCount: rows.length,
        itemBuilder: (BuildContext context, int i) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _kMeasure),
            child: rows[i](context),
          ),
        ),
      );
    },
  );

  List<Widget Function(BuildContext)> _rows(
    AppLocalizations l,
    MemoryVersion v,
    MemoryVersionDetail detail,
  ) {
    final List<(String, String, List<MemoryDiff>)> topics = detail.byTopic;
    final String? only = controller.path;
    final MemoryRestore all = only == null
        ? MemoryRestore.entry(v.id)
        : MemoryRestore.topic(v.id, only);
    return <Widget Function(BuildContext)>[
      (BuildContext context) => _head(context, l, v, detail, all),
      for (final (String path, String title, List<MemoryDiff> changes)
          in topics) ...<Widget Function(BuildContext)>[
        (BuildContext context) => Padding(
          padding: const EdgeInsets.fromLTRB(6, 20, 0, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  memoryPlaceTitle(l, path, title),
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (topics.length > 1 && !v.isStart) ...<Widget>[
                const SizedBox(width: 8),
                _back(
                  context,
                  l,
                  MemoryRestore.topic(v.id, path),
                  '${v.id}/$path',
                  label: l.memHistTakeBack,
                  covered: _memory.takenBack.containsKey(v.id),
                ),
              ],
            ],
          ),
        ),
        for (final (int i, MemoryDiff c) in changes.indexed)
          (BuildContext context) => MemoryStatementCard(
            key: ValueKey<String>('memory-diff-${c.key}'),
            index: i,
            length: changes.length,
            statements: _statements(l, c),
            note: _taken(v, path, c) ? l.memHistTaken : null,
            trailing:
                !v.isStart && detail.changes.length > 1 && c.factId != null
                ? _back(
                    context,
                    l,
                    MemoryRestore.fact(v.id, c),
                    '${v.id}/${c.key}',
                    covered:
                        _memory.takenBack.containsKey(v.id) ||
                        _memory.takenBack.containsKey('${v.id}/$path'),
                  )
                : null,
          ),
      ],
      if (detail.more > 0)
        (_) => Padding(
          padding: const EdgeInsets.fromLTRB(6, 14, 6, 0),
          child: MemoryMeta(l.memHistAndMore(detail.more)),
        ),
    ];
  }

  Widget _head(
    BuildContext context,
    AppLocalizations l,
    MemoryVersion v,
    MemoryVersionDetail detail,
    MemoryRestore all,
  ) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            memoryWhat(l, v),
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          MemoryMeta(_meta(context, v, withDay: true), maxLines: 3),
          const SizedBox(height: 14),
          if (v.isStart)
            MemoryMeta(l.memHistStartText, maxLines: 4)
          else if (detail.changes.isEmpty)
            MemoryMeta(l.memHistEntryGone, maxLines: 3)
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _back(
                context,
                l,
                all,
                v.id,
                label: detail.changes.length == 1
                    ? l.memHistTakeThisBack
                    : l.memHistTakeAllBack,
              ),
            ),
        ],
      ),
    );
  }

  /// This row, its topic or the whole entry was taken back just now.
  bool _taken(MemoryVersion v, String path, MemoryDiff c) => <String>[
    v.id,
    '${v.id}/$path',
    '${v.id}/${c.key}',
  ].any(_memory.takenBack.containsKey);

  static List<MemoryStatement> _statements(AppLocalizations l, MemoryDiff c) =>
      switch (c.kind) {
        MemoryDiffKind.added => <MemoryStatement>[
          MemoryStatement(label: l.memHistNew, text: c.text),
        ],
        MemoryDiffKind.changed when c.isMove => <MemoryStatement>[
          MemoryStatement(label: memoryMoved(l, c), text: c.text),
        ],
        MemoryDiffKind.changed => <MemoryStatement>[
          MemoryStatement(label: l.memHistBefore, text: c.before, quiet: true),
          MemoryStatement(label: l.memHistAfter, text: c.after),
        ],
        MemoryDiffKind.ended => <MemoryStatement>[
          MemoryStatement(label: l.memHistEnded, text: c.text, quiet: true),
        ],
        MemoryDiffKind.removed => <MemoryStatement>[
          MemoryStatement(label: l.memHistDeleted, text: c.text, quiet: true),
        ],
      };

  /// The way back of one row: with [label] a labelled button, without one the
  /// round arrow. [covered]: a larger step already took this back.
  Widget _back(
    BuildContext context,
    AppLocalizations l,
    MemoryRestore step,
    String key, {
    String? label,
    bool covered = false,
  }) {
    if (covered || _memory.takenBack.containsKey(key)) {
      final Color ink = Theme.of(context).m3.onSurfaceVariant;
      return Semantics(
        label: l.memHistTaken,
        child: SizedBox(
          height: 48,
          child: Row(
            key: ValueKey<String>('memory-taken-$key'),
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: label == null ? 48 : 24,
                child: Center(
                  child: HugeIcon(HugeIcons.tick02, size: 20, color: ink),
                ),
              ),
              if (label != null) ...<Widget>[
                const SizedBox(width: 6),
                ExcludeSemantics(child: MemoryMeta(l.memHistTaken)),
              ],
            ],
          ),
        ),
      );
    }
    if (_memory.busy.contains(key)) {
      return const SizedBox.square(
        dimension: 48,
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    final VoidCallback? tap = controller.online && _memory.busy.isEmpty
        ? () => unawaited(runMemoryRestore(context, _memory, step, key: key))
        : null;
    return label == null
        ? ExpressiveIconButton(
            key: ValueKey<String>('memory-back-$key'),
            hugeIcon: HugeIcons.undo02,
            tooltip: l.memHistTakeBack,
            onTap: tap,
          )
        : MemoryAction(
            key: ValueKey<String>('memory-back-$key'),
            icon: HugeIcons.undo02,
            label: label,
            onTap: tap,
          );
  }
}

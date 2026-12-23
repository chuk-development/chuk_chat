/// "Memory" of one Sidekick: what it knows, where that comes from, and the
/// means to correct it (docs/agents/TOPIC_MEMORY.md).
///
/// A phone shows one list and opens a topic as a page. A wide window shows
/// the topics on the left and the open topic, or what is new, on the right.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/assistant/memory/memory_fact_view.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_page.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_text.dart';
import 'package:chuk_chat/features/assistant/memory/memory_restore_flow.dart';
import 'package:chuk_chat/features/assistant/memory/memory_topic_view.dart';
import 'package:chuk_chat/features/assistant/memory/memory_widgets.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:chuk_chat/features/settings/widgets/settings_search_bar.dart';
import 'package:chuk_chat/features/settings/widgets/settings_surface.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/loading_indicator.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// From this width on the topics and the open topic stand side by side.
const double kMemoryTwoPaneWidth = 760;
const double _kRailWidth = 340;

/// Entries of "Recently learned" before "Show all".
const int _kRecentShort = 2;

class SidekickMemoryPage extends StatefulWidget {
  const SidekickMemoryPage({
    super.key,
    required this.agentId,
    required this.agentName,
    this.hostId,
    this.controller,
  });

  final String agentId;
  final String agentName;

  /// The computer the Sidekick runs on.
  final String? hostId;

  /// Tests pass their own.
  final SidekickMemoryController? controller;

  /// A page on a phone, the wide centred panel on a desktop window: the
  /// narrow details pane has no room for a text and the list next to it.
  static Future<void> open(
    BuildContext context, {
    required String agentId,
    required String agentName,
    String? hostId,
  }) {
    Widget page(BuildContext _) => SidekickMemoryPage(
      agentId: agentId,
      agentName: agentName,
      hostId: hostId,
    );
    return MobileLayout.isPhone(context)
        ? openSettingsSurface(context, page)
        : showSettingsModal(
            context,
            builder: page,
            maxWidth: kSettingsModalMaxWidth,
            routeName: 'settings:memory',
          );
  }

  @override
  State<SidekickMemoryPage> createState() => _SidekickMemoryPageState();
}

class _SidekickMemoryPageState extends State<SidekickMemoryPage> {
  TopicMemoryHost? _ownHost;
  late final SidekickMemoryController _c =
      widget.controller ??
      SidekickMemoryController(
        service: TopicMemoryService(
          agentId: widget.agentId,
          host: _ownHost = RelayTopicMemoryHost(widget.hostId),
        ),
      );
  final TextEditingController _search = TextEditingController();
  bool _allRecent = false;

  AppLocalizations get _l => memoryStrings(context);

  /// The fact a search hit opened its topic for.
  String? _openFact;

  @override
  void initState() {
    super.initState();
    _search.addListener(_searchChanged);
  }

  @override
  void dispose() {
    _search.dispose();
    if (widget.controller == null) _c.dispose();
    _ownHost?.dispose();
    super.dispose();
  }

  void _searchChanged() {
    if (_search.text.trim() != _c.query) _c.search(_search.text);
  }

  Future<void> _openTopic(String path, {String? fact, required bool wide}) {
    final Future<void> loaded = _c.openTopic(path);
    if (wide) {
      setState(() => _openFact = fact);
      return loaded;
    }
    return Navigator.of(context)
        .push<void>(
          MaterialPageRoute<void>(
            builder: (_) =>
                MemoryTopicPage(controller: _c, path: path, openFact: fact),
          ),
        )
        .then((_) {
          if (mounted) _c.closeTopic();
        });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints box) {
      final bool wide = box.maxWidth >= kMemoryTwoPaneWidth;
      return ListenableBuilder(
        listenable: _c,
        builder: (BuildContext context, _) {
          final MemoryView view = _c.view;
          final bool empty =
              view == MemoryView.ready && (_c.overview?.isEmpty ?? true);
          final bool list = view == MemoryView.ready && !empty;
          return FloatingPageScaffold(
            appBar: FloatingAppBar(
              title: Text(memoryStrings(context).memTitle),
              actions: <Widget>[
                // Also over an empty memory: the history can fill it again.
                if (view == MemoryView.ready) ?memoryHistoryButton(context, _c),
              ],
              bottom: list && !wide
                  ? PinnedSettingsSearchBar(
                      controller: _search,
                      hintText: _l.memSearchHint,
                      textInputAction: TextInputAction.search,
                    )
                  : null,
            ),
            body: Builder(
              builder: (BuildContext context) => switch (view) {
                MemoryView.ready when empty => _empty(context),
                MemoryView.ready when wide => _wide(context),
                MemoryView.ready => _phone(context),
                _ => _state(view),
              },
            ),
          );
        },
      );
    },
  );

  // ---------------------------------------------------------- states --

  Widget _state(MemoryView view) => switch (view) {
    MemoryView.offline => MemoryStateView(
      key: const ValueKey<String>('memory-offline'),
      icon: HugeIcons.cloudOff,
      title: _l.memHistOfflineTitle,
      text: _l.memOfflineText(widget.agentName),
    ),
    MemoryView.unsupported => MemoryStateView(
      key: const ValueKey<String>('memory-unsupported'),
      icon: HugeIcons.computer,
      title: _l.memHistOldHostTitle,
      text: _l.memOldHostText(widget.agentName),
    ),
    MemoryView.error => MemoryStateView(
      key: const ValueKey<String>('memory-error'),
      icon: HugeIcons.alertCircle,
      title: _l.memErrorTitle,
      text: switch (_c.error) {
        final TopicMemoryException e => memoryProblem(_l, e),
        null => _l.memErrorUnknown,
      },
      actionLabel: _l.memHistRetry,
      onAction: () => unawaited(_c.load()),
    ),
    MemoryView.loading || MemoryView.ready => const Center(
      key: ValueKey<String>('memory-loading'),
      child: M3LoadingIndicator(),
    ),
  };

  Widget _empty(BuildContext context) {
    final MemoryReading? reading = _reading;
    if (reading != null) {
      return SettingsListView(
        padding: _pad(context),
        children: <Widget>[_measure(MemoryReadingCard(reading: reading))],
      );
    }
    return MemoryStateView(
      key: const ValueKey<String>('memory-empty'),
      icon: HugeIcons.bookOpen01,
      title: _l.memEmptyTitle,
      text: _l.memEmptyText(widget.agentName),
    );
  }

  // --------------------------------------------------------- layouts --

  EdgeInsets _pad(BuildContext context) =>
      EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom);

  Widget _measure(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kMemoryMeasure),
      child: child,
    ),
  );

  Widget _phone(BuildContext context) => SettingsListView(
    key: ValueKey<String>(_c.searchOpen ? 'memory-search' : 'memory-list'),
    padding: _pad(context),
    children: _c.searchOpen
        ? _results(context, wide: false)
        : <Widget>[
            ..._news(context, wide: false),
            ..._topics(context, wide: false),
          ],
  );

  Widget _wide(BuildContext context) {
    final String? path = _c.openPath;
    final int open = _c.overview?.conflicts.length ?? 0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: _kRailWidth,
          child: SettingsListView(
            padding: _pad(context).copyWith(top: 4, right: 12),
            children: <Widget>[
              SettingsSearchBar(
                controller: _search,
                hintText: _l.memSearchHint,
              ),
              const SizedBox(height: 12),
              if (_c.searchOpen)
                ..._results(context, wide: true)
              else ...<Widget>[
                _NewsTile(
                  selected: path == null,
                  questions: open,
                  onTap: () {
                    setState(() => _openFact = null);
                    _c.closeTopic();
                  },
                ),
                ..._topics(context, wide: true),
              ],
            ],
          ),
        ),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: Theme.of(context).m3.outlineVariant,
        ),
        Expanded(
          child: path == null
              ? SettingsListView(
                  key: const ValueKey<String>('memory-news'),
                  padding: _pad(context).copyWith(left: 24, right: 24),
                  children: <Widget>[
                    _measure(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _news(context, wide: true),
                      ),
                    ),
                  ],
                )
              : MemoryTopicView(
                  key: ValueKey<String>('memory-pane-$path-$_openFact'),
                  controller: _c,
                  path: path,
                  openFact: _openFact,
                  showTitle: true,
                ),
        ),
      ],
    );
  }

  // -------------------------------------------------------- sections --

  /// The progress, while files are being read.
  MemoryReading? get _reading {
    final MemoryReading? r = _c.overview?.reading;
    return r != null && r.active ? r : null;
  }

  /// What needs the user or is new: files being read, the open questions, and what
  /// was learned last.
  List<Widget> _news(BuildContext context, {required bool wide}) {
    final MemoryOverview all = _c.overview ?? const MemoryOverview();
    final List<Widget> recent = _recent(context, all, wide: wide);
    final bool short = !wide && !_allRecent && recent.length > _kRecentShort;
    return <Widget>[
      if (!_c.online) ...<Widget>[
        const MemoryOfflineNote(),
        const SizedBox(height: 8),
      ],
      if (_c.error case final TopicMemoryException e
          when _c.online) ...<Widget>[
        ExpressiveInfoCard(
          key: const ValueKey<String>('memory-stale'),
          icon: Icons.error_outline,
          text: _l.memStale(memoryProblem(_l, e)),
        ),
        const SizedBox(height: 8),
      ],
      if (_reading case final MemoryReading r) MemoryReadingCard(reading: r),
      if (all.conflicts.isNotEmpty) ...<Widget>[
        ExpressiveSectionHeader(_l.memPleaseCheck),
        for (final (int i, MemoryConflict c) in all.conflicts.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          memoryConflictCard(context, _c, c),
        ],
      ],
      if (recent.isNotEmpty) ...<Widget>[
        ExpressiveSectionHeader(
          _l.memRecent,
          trailing: !wide && recent.length > _kRecentShort
              ? MemoryAction(
                  key: const ValueKey<String>('memory-recent-all'),
                  label: _allRecent ? _l.memShowLess : _l.memShowAll,
                  onTap: () => setState(() => _allRecent = !_allRecent),
                )
              : null,
        ),
        ExpressiveGroup(
          children: short ? recent.take(_kRecentShort).toList() : recent,
        ),
      ],
      if (wide && recent.isEmpty && all.conflicts.isEmpty && _reading == null)
        Padding(
          padding: const EdgeInsets.all(12),
          child: MemoryMeta(_l.memNothingNew, maxLines: 2),
        ),
    ];
  }

  /// The rows of "Recently learned": from the history where the computer
  /// keeps one, else from its list of changes.
  List<Widget> _recent(
    BuildContext context,
    MemoryOverview all, {
    required bool wide,
  }) {
    if (_c.recentLoading) return const <Widget>[];
    final List<MemoryRecent>? recent = _c.hasHistory ? _c.recent : null;
    if (recent != null) {
      return <Widget>[
        for (final MemoryRecent r in recent)
          MemoryRecentTile(
            key: ValueKey<String>('memory-recent-${r.version.id}'),
            recent: r,
            titleOf: (String path) =>
                all.topicAt(path)?.title ?? titleFromPath(path),
            busy: _c.busy.contains(r.version.id),
            onUndo: _c.online
                ? () => unawaited(
                    runMemoryRestore(
                      context,
                      _c,
                      MemoryRestore.entry(r.version.id),
                      key: r.version.id,
                    ),
                  )
                : null,
            onTap: () => unawaited(
              MemoryHistoryPage.open(context, _c, entry: r.version),
            ),
          ),
      ];
    }
    return <Widget>[
      for (final MemoryChange c in all.changes)
        MemoryChangeTile(
          key: ValueKey<String>('memory-change-${c.id}'),
          change: c,
          topicTitle: c.path.isEmpty
              ? ''
              : all.topicAt(c.path)?.title ?? titleFromPath(c.path),
          busy: _c.busy.contains(c.id),
          onUndo: _c.online
              ? () => unawaited(
                  runMemoryEdit(context, _c.undo(c), done: _l.memHistUndone),
                )
              : null,
          onTap: all.topicAt(c.path) == null
              ? null
              : () => unawaited(_openTopic(c.path, wide: wide)),
        ),
    ];
  }

  List<Widget> _topics(BuildContext context, {required bool wide}) {
    final MemoryOverview all = _c.overview ?? const MemoryOverview();
    final List<(String, List<MemoryTopic>)> folders = all.byFolder;
    return <Widget>[
      for (final (String folder, List<MemoryTopic> topics)
          in folders) ...<Widget>[
        ExpressiveSectionHeader(
          folder.isNotEmpty
              ? folder
              : folders.length == 1
              ? _l.memTopics
              : _l.memOther,
        ),
        for (final (int i, MemoryTopic t) in topics.indexed) ...<Widget>[
          if (i > 0) const SizedBox(height: kListItemGap),
          MemoryTopicTile(
            key: ValueKey<String>('memory-topic-tile-${t.path}'),
            topic: t,
            index: i,
            length: topics.length,
            selected: wide && _c.openPath == t.path,
            onTap: () => unawaited(_openTopic(t.path, wide: wide)),
          ),
        ],
      ],
    ];
  }

  List<Widget> _results(BuildContext context, {required bool wide}) {
    final List<MemoryFact>? found = _c.results;
    final TopicMemoryException? problem = _c.searchError;
    if (problem != null) {
      return <Widget>[
        ExpressiveInfoCard(
          key: const ValueKey<String>('memory-search-error'),
          icon: Icons.error_outline,
          text: memoryProblem(_l, problem),
        ),
      ];
    }
    if (found == null || (found.isEmpty && _c.searching)) {
      return const <Widget>[
        Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: M3LoadingIndicator()),
        ),
      ];
    }
    if (found.isEmpty) {
      return <Widget>[
        Padding(
          key: const ValueKey<String>('memory-search-none'),
          padding: const EdgeInsets.fromLTRB(8, 24, 8, 0),
          child: Text(
            _l.memSearchNone(widget.agentName, _c.query),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Theme.of(context).m3.onSurfaceVariant),
          ),
        ),
      ];
    }
    return <Widget>[
      ExpressiveGroup(
        children: <Widget>[
          for (final MemoryFact f in found)
            ExpressiveTile(
              key: ValueKey<String>('memory-hit-${f.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              onTap: () =>
                  unawaited(_openTopic(f.path, fact: f.id, wide: wide)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    f.text,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      height: 1.35,
                      color: f.until == null
                          ? null
                          : Theme.of(context).m3.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  MemoryMeta(
                    <String>[
                      _c.overview?.topicAt(f.path)?.title ??
                          titleFromPath(f.path),
                      if (f.until case final DateTime until)
                        _l.memUntil(memoryDate(context, until))
                      else if (f.date case final DateTime date)
                        memoryDate(context, date),
                    ].join(' · '),
                  ),
                ],
              ),
            ),
        ],
      ),
    ];
  }
}

/// The first row of the desktop list: back to what is new.
class _NewsTile extends StatelessWidget {
  const _NewsTile({
    required this.selected,
    required this.questions,
    required this.onTap,
  });

  final bool selected;
  final int questions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = memoryStrings(context);
    final ThemeData theme = Theme.of(context);
    return StateSurface(
      key: const ValueKey<String>('memory-news-tile'),
      borderRadius: BorderRadius.circular(kListItemRadius),
      color: theme.m3.surfaceContainer,
      selected: selected,
      selectedColor: theme.colorScheme.secondaryContainer,
      squeeze: true,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              l.memWhatIsNew,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: selected ? theme.colorScheme.onSecondaryContainer : null,
              ),
            ),
          ),
          if (questions > 0)
            MemoryMeta(
              questions == 1 ? l.memQuestionOne : l.memQuestionMany(questions),
            ),
        ],
      ),
    );
  }
}

/// One entry of the history as a row of "Recently learned".
class MemoryRecentTile extends StatelessWidget {
  const MemoryRecentTile({
    super.key,
    required this.recent,
    required this.titleOf,
    required this.busy,
    required this.onUndo,
    required this.onTap,
  });

  /// Statements that a row spells out.
  static const int _kLines = 2;

  final MemoryRecent recent;
  final String Function(String path) titleOf;
  final bool busy;
  final VoidCallback? onUndo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = memoryStrings(context);
    final MemoryVersion v = recent.version;
    final List<MemoryDiff> changes =
        recent.detail?.changes ?? const <MemoryDiff>[];
    final List<String> now = <String>[
      for (final MemoryDiff c in changes)
        if (c.kind == MemoryDiffKind.added || c.kind == MemoryDiffKind.changed)
          c.text,
    ];
    final List<String> before = <String>[
      for (final MemoryDiff c in changes)
        if (c.kind != MemoryDiffKind.added) c.before,
    ].where((String s) => s.isNotEmpty).toList();
    // Nothing came in: what went away is the news.
    final List<String> lines = now.isEmpty ? before : now;
    final String what = memoryWhat(l, v);
    return MemoryRecentRow(
      lines: lines.isEmpty ? <String>[what] : lines.take(_kLines).toList(),
      before: now.length == 1 && before.length == 1
          ? '${l.memHistBefore}: ${before.single}'
          : '',
      meta: <String>[
        if (lines.length > _kLines || now.isEmpty && lines.isNotEmpty) what,
        memoryPlaces(l, <String>[
          for (final String p in v.paths) memoryPlaceTitle(l, p, titleOf(p)),
        ]),
        memorySource(l, v),
        if (v.at != null)
          '${memoryDay(context, v.day)} ${memoryTime(context, v.at)}',
      ].where((String s) => s.isNotEmpty).join(' · '),
      busy: busy,
      undoKey: 'memory-recent-undo-${v.id}',
      undoLabel: l.memHistTakeBack,
      onUndo: onUndo,
      onTap: onTap,
    );
  }
}

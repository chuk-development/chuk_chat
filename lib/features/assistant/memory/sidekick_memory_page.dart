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
import 'package:chuk_chat/features/assistant/memory/memory_topic_view.dart';
import 'package:chuk_chat/features/assistant/memory/memory_widgets.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:chuk_chat/features/settings/widgets/settings_search_bar.dart';
import 'package:chuk_chat/features/settings/widgets/settings_surface.dart';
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
              title: const Text('Memory'),
              bottom: list && !wide
                  ? PinnedSettingsSearchBar(
                      controller: _search,
                      hintText: 'Search everything it knows',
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
      title: 'Your computer is offline',
      text:
          '${widget.agentName} keeps its memory on your computer. It shows '
          'here as soon as the computer is back.',
    ),
    MemoryView.unsupported => MemoryStateView(
      key: const ValueKey<String>('memory-unsupported'),
      icon: HugeIcons.computer,
      title: 'Your computer needs an update',
      text:
          'The Sidekick program on your computer is older than this screen. '
          'Update it to see what ${widget.agentName} remembers. Nothing is '
          'lost.',
    ),
    MemoryView.error => MemoryStateView(
      key: const ValueKey<String>('memory-error'),
      icon: HugeIcons.alertCircle,
      title: 'The memory did not open',
      text: _c.error ?? 'Something went wrong.',
      actionLabel: 'Try again',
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
      title: 'Nothing learned yet',
      text:
          '${widget.agentName} files what you tell it here, by topic. You can '
          'read it, correct it and delete it. You can also drop files or a '
          'ZIP into the chat.',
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
                hintText: 'Search everything it knows',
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
    final List<MemoryChange> changes = all.changes;
    final bool short = !wide && !_allRecent && changes.length > _kRecentShort;
    return <Widget>[
      if (!_c.online) ...<Widget>[
        const MemoryOfflineNote(),
        const SizedBox(height: 8),
      ],
      if (_c.online && _c.error != null) ...<Widget>[
        ExpressiveInfoCard(
          key: const ValueKey<String>('memory-stale'),
          icon: Icons.error_outline,
          text: '${_c.error} This is what was here before.',
        ),
        const SizedBox(height: 8),
      ],
      if (_reading case final MemoryReading r) MemoryReadingCard(reading: r),
      if (all.conflicts.isNotEmpty) ...<Widget>[
        const ExpressiveSectionHeader('Please check'),
        for (final (int i, MemoryConflict c) in all.conflicts.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          memoryConflictCard(context, _c, c),
        ],
      ],
      if (changes.isNotEmpty) ...<Widget>[
        ExpressiveSectionHeader(
          'Recently learned',
          trailing: !wide && changes.length > _kRecentShort
              ? MemoryAction(
                  key: const ValueKey<String>('memory-recent-all'),
                  label: _allRecent ? 'Show less' : 'Show all',
                  onTap: () => setState(() => _allRecent = !_allRecent),
                )
              : null,
        ),
        ExpressiveGroup(
          children: <Widget>[
            for (final MemoryChange c
                in short ? changes.take(_kRecentShort) : changes)
              MemoryChangeTile(
                key: ValueKey<String>('memory-change-${c.id}'),
                change: c,
                topicTitle: c.path.isEmpty
                    ? ''
                    : all.topicAt(c.path)?.title ?? titleFromPath(c.path),
                busy: _c.busy.contains(c.id),
                onUndo: _c.online
                    ? () => unawaited(
                        runMemoryEdit(context, _c.undo(c), done: 'Undone'),
                      )
                    : null,
                onTap: all.topicAt(c.path) == null
                    ? null
                    : () => unawaited(_openTopic(c.path, wide: wide)),
              ),
          ],
        ),
      ],
      if (wide && changes.isEmpty && all.conflicts.isEmpty && _reading == null)
        const Padding(
          padding: EdgeInsets.all(12),
          child: MemoryMeta('Nothing new. Choose a topic.', maxLines: 2),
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
              ? 'Topics'
              : 'Other',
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
    final String? problem = _c.searchError;
    if (problem != null) {
      return <Widget>[
        ExpressiveInfoCard(
          key: const ValueKey<String>('memory-search-error'),
          icon: Icons.error_outline,
          text: problem,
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
            '${widget.agentName} knows nothing about "${_c.query}".',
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
                        'until ${memoryDate(context, until)}'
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
              'What is new',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: selected ? theme.colorScheme.onSecondaryContainer : null,
              ),
            ),
          ),
          if (questions > 0)
            MemoryMeta(countOf(questions, 'question', 'questions')),
        ],
      ),
    );
  }
}

/// One topic: what it is about, what is true now, and what was true before.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/assistant/memory/memory_fact_view.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_page.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_text.dart';
import 'package:chuk_chat/features/assistant/memory/memory_widgets.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/loading_indicator.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// The reading measure of docs/DESIGN.md §11.
const double kMemoryMeasure = 720;

/// The topic as a page of its own (phone).
class MemoryTopicPage extends StatelessWidget {
  const MemoryTopicPage({
    super.key,
    required this.controller,
    required this.path,
    this.openFact,
  });

  final SidekickMemoryController controller;
  final String path;
  final String? openFact;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, Widget? body) => FloatingPageScaffold(
      appBar: FloatingAppBar(
        title: Text(
          controller.topic?.title ??
              controller.overview?.topicAt(path)?.title ??
              titleFromPath(path),
        ),
        actions: <Widget>[
          ?memoryHistoryButton(context, controller, path: path),
        ],
      ),
      body: body ?? const SizedBox.shrink(),
    ),
    child: MemoryTopicView(
      controller: controller,
      path: path,
      openFact: openFact,
    ),
  );
}

class MemoryTopicView extends StatefulWidget {
  const MemoryTopicView({
    super.key,
    required this.controller,
    required this.path,
    this.openFact,
    this.showTitle = false,
  });

  final SidekickMemoryController controller;
  final String path;

  /// The fact a search hit pointed at: it starts open.
  final String? openFact;

  /// The desktop pane has no header of its own for the topic.
  final bool showTitle;

  @override
  State<MemoryTopicView> createState() => _MemoryTopicViewState();
}

class _MemoryTopicViewState extends State<MemoryTopicView> {
  bool _history = false;

  SidekickMemoryController get _c => widget.controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (BuildContext context, _) {
      final AppLocalizations l = memoryStrings(context);
      final MemoryTopicDetail? topic = _c.topic;
      if (topic == null) {
        final TopicMemoryException? problem = _c.topicError;
        if (problem == null) {
          return const Center(child: M3LoadingIndicator());
        }
        final MemoryOverview? all = _c.overview;
        if (_c.online && all != null && all.topicAt(widget.path) == null) {
          return MemoryStateView(
            key: const ValueKey<String>('memory-topic-gone'),
            icon: HugeIcons.bookOpen01,
            title: l.memTopicGoneTitle,
            text: l.memTopicGoneText,
          );
        }
        return MemoryStateView(
          key: const ValueKey<String>('memory-topic-error'),
          icon: _c.online ? HugeIcons.alertCircle : HugeIcons.cloudOff,
          title: _c.online ? l.memTopicErrorTitle : l.memHistOfflineTitle,
          text: memoryProblem(l, problem),
          actionLabel: l.memHistRetry,
          onAction: () => unawaited(_c.openTopic(widget.path)),
        );
      }
      return SettingsListView(
        key: ValueKey<String>('memory-topic-${topic.path}'),
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: <Widget>[
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kMemoryMeasure),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _content(context, topic),
              ),
            ),
          ),
        ],
      );
    },
  );

  List<Widget> _content(BuildContext context, MemoryTopicDetail topic) {
    final ThemeData theme = Theme.of(context);
    final List<MemoryConflict> conflicts = _c.conflictsOf(topic.path);
    return <Widget>[
      if (widget.showTitle)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  topic.title,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (_c.hasHistory) ...<Widget>[
                const SizedBox(width: 8),
                MemoryAction(
                  key: const ValueKey<String>('memory-topic-open-history'),
                  icon: HugeIcons.clock01,
                  label: memoryStrings(context).memHistTitle,
                  onTap: () => unawaited(
                    MemoryHistoryPage.open(context, _c, path: topic.path),
                  ),
                ),
              ],
            ],
          ),
        ),
      if (topic.summary.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Text(
            topic.summary,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.m3.onSurfaceVariant,
              height: 1.45,
            ),
          ),
        ),
      if (!_c.online) ...<Widget>[
        const MemoryOfflineNote(),
        const SizedBox(height: 8),
      ],
      for (final MemoryConflict c in conflicts) ...<Widget>[
        memoryConflictCard(context, _c, c),
        const SizedBox(height: 8),
      ],
      if (topic.facts.isEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: MemoryMeta(
            memoryStrings(context).memNothingCurrent,
            maxLines: 2,
          ),
        ),
      for (final MemoryFact f in topic.facts)
        MemoryFactView(
          key: ValueKey<String>('memory-fact-${f.id}'),
          controller: _c,
          fact: f,
          initiallyOpen: f.id == widget.openFact,
        ),
      if (topic.history.isNotEmpty) ...<Widget>[
        const SizedBox(height: 16),
        _historyRow(context, topic.history),
      ],
    ];
  }

  Widget _historyRow(BuildContext context, List<MemoryFact> history) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l = memoryStrings(context);
    final bool open =
        _history || history.any((MemoryFact f) => f.id == widget.openFact);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          button: true,
          expanded: open,
          child: StateSurface(
            key: const ValueKey<String>('memory-history'),
            borderRadius: BorderRadius.circular(kRadiusLg),
            onTap: () => setState(() => _history = !open),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    // "History" is the list of all changes.
                    l.memHistEnded,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                MemoryMeta(
                  history.length == 1
                      ? l.memOldFactOne
                      : l.memOldFactMany(history.length),
                ),
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: AppIcon(
                    Icons.expand_more_rounded,
                    size: 20,
                    color: theme.m3.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: open
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final MemoryFact f in history)
                      MemoryFactView(
                        key: ValueKey<String>('memory-fact-${f.id}'),
                        controller: _c,
                        fact: f,
                        initiallyOpen: f.id == widget.openFact,
                      ),
                  ],
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// The card of [conflict], wired to [controller].
Widget memoryConflictCard(
  BuildContext context,
  SidekickMemoryController controller,
  MemoryConflict conflict,
) => MemoryConflictCard(
  key: ValueKey<String>('memory-conflict-${conflict.key}'),
  conflict: conflict,
  busy: controller.busy.contains(conflict.key),
  enabled: controller.online,
  onRight: (MemoryFact right) => unawaited(
    runMemoryEdit(
      context,
      controller.resolve(conflict, right),
      done: memoryStrings(context).memResolved,
    ),
  ),
  onBoth: () => unawaited(
    runMemoryEdit(
      context,
      controller.keepBoth(conflict),
      done: memoryStrings(context).memBothStay,
    ),
  ),
);

/// Over content that was loaded before the computer went away.
class MemoryOfflineNote extends StatelessWidget {
  const MemoryOfflineNote({super.key});

  @override
  Widget build(BuildContext context) => ExpressiveInfoCard(
    key: const ValueKey<String>('memory-offline-note'),
    icon: Icons.cloud_off_rounded,
    text: memoryStrings(context).memOfflineNote,
  );
}

/// The phone home screen: the agents, as a messenger inbox in the expressive
/// design language.
///
/// The shape is the one the reference messenger uses for its chat list, and the
/// content is Agents's own roster ([AgentRosterSource]):
///
///  * one header row — the search target on the left, the connected filter
///    group All / Unread in the middle with the unread count on its second
///    segment ([AgentReadMarks] answers what is unread), the accent "+" on the
///    right; the search fades that whole row through into a rounded field that
///    carries its own glyph and its own clear target. When the shell hands in
///    [MobileAgentList.headerCenter] (the Home | Agents switch, or the room
///    the shell keeps for it), that takes the middle, the row takes chuk's
///    floating-bar geometry, and All / Unread moves to a compact row under
///    it;
///  * with [MobileAgentList.mainAgentSection], the main agent first, in a
///    section of its own ("Your assistant") and a larger row: the user's
///    choice ([RosterPins.mainAgentId], "Make main agent" in the row menu),
///    else the first agent ([resolveMainAgent]). A search or the Unread
///    filter folds it back into the list, first when it matches;
///  * one row per agent, like a messenger: its face with the presence dot,
///    the name, the time of the last message, that message on the second line
///    (empty until something was said), and the unread count. A running agent
///    shows its time; the face's work animation says it works. The row springs and morphs
///    on press, and the list cascades in.
///
/// A group ROOM is a conversation too, so it is a row in this same list — same
/// height, same name line, same preview line, no badge and no second card
/// style. The one difference is the slot on the left: [RoomFaces] puts the
/// members' faces in it, overlapping, in exactly the box one agent face
/// takes. Rooms come FIRST, above the agents: this list has never been
/// sorted by activity (it is roster order), and a room carries no timestamp of
/// its own, so an activity sort would either fabricate one or bury every room
/// at the bottom of the list the feature exists to put them in.
///
/// What the messenger has and this does NOT: no pinned/archived/starred buckets,
/// no groups filter, no message-body search. The roster has no such data, and a
/// filter that can never match is worse than no filter.
library;

import 'package:animations/animations.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/chat/screens/mobile_chat_chrome.dart'
    show kMobileChromeChip, kMobileChromeRow;
import 'package:chuk_chat/app/shell/mobile/mobile_container_transform.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/thread/agents_derived_threads.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_modes.dart';
import 'package:chuk_chat/features/agents/hosts/agents_host_tag.dart';
import 'package:chuk_chat/features/agents/thread/agents_wait_label.dart';
import 'package:chuk_chat/features/agents/roster/agent_profile_store.dart';
import 'package:chuk_chat/features/agents/thread/agent_read_marks.dart';
import 'package:chuk_chat/features/agents/thread/thread_preview_store.dart';
import 'package:chuk_chat/features/agents/roster/roster_time_label.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/roster/roster_pins.dart';
import 'package:chuk_chat/features/agents/rooms/room_source.dart';
import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/shared/expressive/connected_group.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/expressive/pill_geometry.dart';
import 'package:chuk_chat/shared/expressive/top_veil.dart';
import 'package:chuk_chat/shared/expressive/staggered.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/widgets/anchored_menu.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/features/agents/rooms/room_faces.dart';

/// The account monogram: "alex.smith@…" → "A", "Alex Smith" → "AS".
String accountMonogram(String? label) {
  final String trimmed = (label ?? '').trim();
  if (trimmed.isEmpty) return '';
  final List<String> parts = trimmed
      .split(RegExp(r'[\s@._-]+'))
      .where((String p) => p.isNotEmpty)
      .toList(growable: false);
  if (parts.length >= 2 && !trimmed.contains('@')) {
    return (parts[0].characters.first + parts[1].characters.first)
        .toUpperCase();
  }
  return parts.first.characters.first.toUpperCase();
}

class MobileAgentList extends StatefulWidget {
  const MobileAgentList({
    super.key,
    required this.source,
    required this.onSelect,
    this.selectedAgentId,
    this.selectedThreadKey,
    this.onAddAgent,
    this.onOpenAccount,
    this.onOpenProfile,
    this.onRenameAgent,
    this.onDeleteAgent,
    this.accountLabel,
    this.now,
    this.readMarks,
    this.profiles,
    this.onOpenFrom,
    this.hiddenAgentId,
    this.rooms,
    this.onOpenRoom,
    this.onCreateRoom,
    this.emptyState,
    this.headerCenter,
    this.onSearchingChanged,
    this.mainAgentSection = false,
    this.summaryLine = false,
    this.footer,
  });

  /// The phone's sidebar (owner, 2026-11-13: "so empty, add more info"):
  /// under the bar, instead of All / Unread, one line that counts the
  /// Sidekicks, the ones at work and the unread ones (only with
  /// [headerCenter]), and a Sidekick that has said nothing yet says what it
  /// is for ([MobileAgentRow.about]).
  final bool summaryLine;

  /// Floats over the bottom of the list: the sidebar's status and its ways
  /// into Media and Settings. The list ends above it.
  final Widget? footer;

  final AgentRosterSource source;

  /// Draws the main agent on top, in its own "Your assistant" section, and
  /// offers "Make main agent" in the row menu. The Agents shell turns it on;
  /// off keeps the list exactly as it was.
  final bool mainAgentSection;

  /// Told when the search opens (true) and closes (false), so the shell can
  /// step aside what floats over the header row (the Home | Agents switch).
  final ValueChanged<bool>? onSearchingChanged;

  /// Takes the middle of the header row, centred: the Agents build's Home |
  /// Agents switch (or a box the size of it, when the shell floats the
  /// switch over the list itself). With it, the row is chuk's floating bar —
  /// its padding, its 48 px row, its 42 px chips — and All / Unread moves to
  /// a compact row under the bar. Null keeps All / Unread in the middle of
  /// the row.
  final Widget? headerCenter;

  /// Shown instead of the plain "No agents yet" when the list is empty and
  /// neither a search nor a filter is narrowing it — the shell's status panel
  /// (no computer, connecting, offline, no agents).
  final Widget? emptyState;

  /// The group rooms, listed above the agents in the same list. Null (or an
  /// empty source) leaves the list exactly as it was.
  final RoomSource? rooms;

  /// Opens a room. Rooms are not tappable without it.
  final void Function(String roomId)? onOpenRoom;

  /// Starts a new room. With both this and [onAddAgent] set, the "+" target
  /// asks which of the two the user meant instead of silently picking one.
  final VoidCallback? onCreateRoom;

  /// Opens an agent's thread — the same callback the desktop sidebar uses.
  final void Function(String agentId, String threadKey) onSelect;

  final String? selectedAgentId;
  final String? selectedThreadKey;

  /// The accent "+" target. Null hides it.
  final VoidCallback? onAddAgent;

  /// The account face on the left. Null hides it.
  final VoidCallback? onOpenAccount;

  /// Opens an agent's profile page (long-press → Profile).
  final void Function(AgentsAgent agent)? onOpenProfile;

  /// Renames an agent (long-press → Rename). This is the one profile field
  /// that reaches the host.
  final void Function(AgentsAgent agent)? onRenameAgent;

  /// Deletes an agent (long-press → Delete).
  final void Function(AgentsAgent agent)? onDeleteAgent;

  /// Text the account monogram is taken from (the user's name or e-mail).
  final String? accountLabel;

  /// Injectable clock for tests.
  final DateTime Function()? now;

  /// Injectable stores for tests; default to the app-wide ones.
  final AgentReadMarks? readMarks;
  final AgentProfileStore? profiles;

  /// Where the tapped row is, and a copy of it — everything the chat-open
  /// container transform needs to grow out of that row
  /// (`mobile_container_transform.dart`). Called just before [onSelect]. Null
  /// where the list is only a picker and nothing grows out of it.
  final void Function(ContainerTransformSource source)? onOpenFrom;

  /// The agent whose row is currently inside the growing container. Its row
  /// keeps its space in the list but is not drawn, so the copy in the container
  /// is the only one on screen — the package's `_Hideable`.
  final String? hiddenAgentId;

  @override
  State<MobileAgentList> createState() => _MobileAgentListState();
}

class _MobileAgentListState extends State<MobileAgentList> {
  static const List<String> _filters = <String>['All', 'Unread'];

  /// The home bar runs taller than [MobileLayout.controlHeight] and its two
  /// targets are ovals, not squares. Three controls of one width packed the
  /// row edge to edge and read as squeezed; a taller row with wider, rounder
  /// targets gives the switch in the middle less width and the whole bar more
  /// air, which is what the row is supposed to show.
  static const double _barControlHeight = 56;

  /// Width of the search and add targets. Wider than they are tall, so both
  /// end in half circles like the switch between them.
  static const double _barControlWidth = 74;

  /// What the row takes, its own breathing room included.
  static const double _barHeight = 68;

  final TextEditingController _query = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  int _filter = 0;

  /// Direction of the last filter change — drives the shared-axis slide.
  bool _reverse = false;

  /// Whether the rows play their cascade. Off right after a search closes, so
  /// the list comes back instantly instead of re-staggering.
  bool _animate = true;

  bool _searching = false;

  AgentReadMarks get _marks => widget.readMarks ?? AgentReadMarks.instance;
  AgentProfileStore get _profiles =>
      widget.profiles ?? AgentProfileStore.instance;

  @override
  void initState() {
    super.initState();
    // Idempotent; the desktop shell loads the same pins, and the local read
    // answers before the remote merge lands.
    unawaited(RosterPins.instance.load());
    // The chats automations made, stored on this device.
    unawaited(AgentsDerivedThreads.instance.load());
    // The "waits on you" labels the inbox showed before the restart.
    unawaited(AgentsThreadModes.instance.loadWaits());
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  void _openSearch() {
    setState(() => _searching = true);
    widget.onSearchingChanged?.call(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _query.clear();
    _searchFocus.unfocus();
    setState(() {
      _searching = false;
      _animate = false;
    });
    widget.onSearchingChanged?.call(false);
  }

  /// The rooms this list shows. A room has no read marks, so the Unread filter
  /// hides every room rather than claiming one is unread; search matches the
  /// room's name or any member handle.
  List<AgentsRoom> _visibleRooms() {
    final RoomSource? source = widget.rooms;
    if (source == null || widget.onOpenRoom == null) {
      return const <AgentsRoom>[];
    }
    if (_filter == 1) return const <AgentsRoom>[];
    final String q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return source.rooms;
    return <AgentsRoom>[
      for (final AgentsRoom room in source.rooms)
        if (room.name.toLowerCase().contains(q) ||
            room.members.any(
              (AgentsRoomMember m) => m.handle.toLowerCase().contains(q),
            ))
          room,
    ];
  }

  /// What the "+" target does. One action goes straight there; two ask, on the
  /// app's own menu surface, so the target keeps doing what it always did for
  /// agents and rooms simply gain a way in.
  Future<void> _openAddMenu(BuildContext anchor) async {
    final ColorScheme scheme = Theme.of(anchor).colorScheme;
    final String newGroup =
        AppLocalizations.of(anchor)?.agentsGroupNew ?? 'New group';
    final String? choice = await showAnchoredMenu<String>(
      anchor,
      color: scheme.surfaceContainerLow,
      borderColor: scheme.outlineVariant,
      items: <PopupMenuEntry<String>>[
        const PopupMenuItem<String>(
          value: 'agent',
          child: _MenuRow(icon: Icons.person_add_alt_1, label: 'New agent'),
        ),
        PopupMenuItem<String>(
          value: 'room',
          child: _MenuRow(icon: Icons.group_add_outlined, label: newGroup),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'agent') widget.onAddAgent?.call();
    if (choice == 'room') widget.onCreateRoom?.call();
  }

  /// The main agent, when this list draws one ([MobileAgentList.mainAgentSection]).
  AgentsAgent? get _mainAgent => widget.mainAgentSection
      ? resolveMainAgent(
          widget.source.visibleAgents,
          RosterPins.instance.mainAgentId,
        )
      : null;

  /// Whether the main agent sits in its own section above the list: only
  /// while nothing narrows the list.
  bool get _mainInSection =>
      _mainAgent != null && _filter == 0 && _query.text.trim().isEmpty;

  List<AgentsAgent> _visible() {
    Iterable<AgentsAgent> list = widget.source.visibleAgents;
    if (_filter == 1) list = list.where(_marks.isUnread);
    final String q = _query.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where(
        (AgentsAgent agent) =>
            agent.name.toLowerCase().contains(q) ||
            (_roleOf(agent)?.toLowerCase().contains(q) ?? false) ||
            MobileAgentRow.previewOf(agent).toLowerCase().contains(q),
      );
    }
    final AgentsAgent? main = _mainAgent;
    final List<AgentsAgent> found = list.toList(growable: false);
    // The main agent leaves the list for its own section; under a search or
    // a filter it is simply the first row, when it matches.
    final bool mainFound =
        main != null && found.any((AgentsAgent a) => a.id == main.id);
    final List<AgentsAgent> rest = mainFound
        ? <AgentsAgent>[
            for (final AgentsAgent a in found)
              if (a.id != main.id) a,
          ]
        : found;
    // Pinned first, then by the last time anything happened in the thread:
    // the conversation the user just used is at the top. The same order as
    // the desktop sidebar ([rosterPinOrder]).
    final List<AgentsAgent> ordered = rosterPinOrder(
      rest,
      RosterPins.instance.ids,
    );
    if (!mainFound || _mainInSection) return ordered;
    return <AgentsAgent>[main, ...ordered];
  }

  /// The role line: the one the user set in the profile wins over the one the
  /// agent was created with.
  String? _roleOf(AgentsAgent agent) {
    return _profiles.profileOf(agent.id).roleOver(agent.role);
  }

  Future<void> _openRowMenu(BuildContext rowContext, AgentsAgent agent) async {
    final ThemeData theme = Theme.of(rowContext);
    final ColorScheme scheme = theme.colorScheme;
    final bool unread = _marks.isUnread(agent);
    final String? choice = await showAnchoredMenu<String>(
      rowContext,
      color: scheme.surfaceContainerLow,
      borderColor: scheme.outlineVariant,
      items: <PopupMenuEntry<String>>[
        if (widget.onOpenProfile != null)
          const PopupMenuItem<String>(
            value: 'profile',
            child: _MenuRow(icon: Icons.person_rounded, label: 'Profile'),
          ),
        if (widget.mainAgentSection && _mainAgent?.id != agent.id)
          PopupMenuItem<String>(
            value: 'main',
            child: _MenuRow(
              icon: Icons.star_rounded,
              label:
                  AppLocalizations.of(rowContext)?.agentsMakeMainAgent ??
                  'Make main agent',
            ),
          ),
        PopupMenuItem<String>(
          value: 'pin',
          child: _MenuRow(
            icon: RosterPins.instance.isPinned(agent.id)
                ? Icons.push_pin_outlined
                : Icons.push_pin_rounded,
            label: RosterPins.instance.isPinned(agent.id) ? 'Unpin' : 'Pin',
          ),
        ),
        if (widget.onRenameAgent != null)
          const PopupMenuItem<String>(
            value: 'rename',
            child: _MenuRow(icon: Icons.edit_rounded, label: 'Rename'),
          ),
        PopupMenuItem<String>(
          // #117: read marks the thread read; on a read agent the row marks
          // it unread again, on every device.
          value: unread ? 'read' : 'unread',
          child: _MenuRow(
            icon: unread
                ? Icons.mark_chat_read_rounded
                : Icons.mark_chat_unread_rounded,
            label: unread
                ? 'Mark as read'
                : AppLocalizations.of(rowContext)?.agentsMarkUnread ??
                      'Mark as unread',
          ),
        ),
        const PopupMenuItem<String>(
          value: 'hide',
          child: _MenuRow(
            icon: Icons.visibility_off_rounded,
            label: 'Hide from list',
          ),
        ),
        if (widget.onDeleteAgent != null)
          PopupMenuItem<String>(
            value: 'delete',
            child: _MenuRow(
              icon: Icons.delete_rounded,
              label: 'Delete agent',
              color: scheme.error,
            ),
          ),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'profile':
        widget.onOpenProfile?.call(agent);
      case 'main':
        RosterPins.instance.setMainAgent(agent.id);
      case 'pin':
        RosterPins.instance.toggle(agent.id);
      case 'rename':
        widget.onRenameAgent?.call(agent);
      case 'read':
        for (final AgentsThreadInfo thread in agent.threads) {
          unawaited(_marks.markRead(thread.key, byUser: true));
        }
      case 'unread':
        if (agent.threads.isNotEmpty) {
          _marks.markUnread(agent.threads.first.key);
        }
      case 'hide':
        widget.source.hideAgent(agent.id);
      case 'delete':
        widget.onDeleteAgent?.call(agent);
    }
  }

  /// One agent's row in the list: the row, hidden (not removed) while its
  /// copy rides in the chat-open container, cascading in. [main] is the main
  /// agent's larger row.
  Widget _agentRow(AgentsAgent agent, int index, {bool main = false}) {
    // One description, built twice: the row in the list, and — when the chat
    // grows out of it — the copy that rides inside the container while this
    // one is hidden.
    MobileAgentRow buildRow({required bool padded}) => MobileAgentRow(
      about: widget.summaryLine,
      key: padded ? ValueKey<String>('mobile-agent-${agent.id}') : null,
      agent: agent,
      selected: agent.id == widget.selectedAgentId,
      unread: _marks.isUnread(agent),
      unreadThreads: _marks.unreadThreads(agent),
      now: _now(),
      profiles: _profiles,
      pinned: !main && RosterPins.instance.isPinned(agent.id),
      main: main,
      padded: padded,
      waitKind: agentsWaitKindFor(agent),
      onTap: !padded || agent.threads.isEmpty
          ? null
          : (Rect rect) {
              widget.onOpenFrom?.call(
                ContainerTransformSource(
                  rect: rect,
                  child: buildRow(padded: false),
                ),
              );
              widget.onSelect(agent.id, agent.threads.first.key);
            },
      onLongPress: !padded
          ? null
          : (BuildContext rowContext) => _openRowMenu(rowContext, agent),
    );
    final Widget row = Visibility(
      // Hidden, not removed: the list must not reflow under the growing
      // container.
      visible: agent.id != widget.hiddenAgentId,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: buildRow(padded: true),
    );
    // Chats an automation made of its own: one thread each, under the
    // owning agent.
    final List<AgentsDerivedThread> derived = <AgentsDerivedThread>[
      for (final AgentsThreadInfo t in agent.threads)
        ...AgentsDerivedThreads.instance.forOwner(t.key),
    ];
    final Widget withDerived = derived.isEmpty
        ? row
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              row,
              for (final AgentsDerivedThread t in derived)
                MobileDerivedThreadRow(
                  key: ValueKey<String>('mobile-derived-${t.key}'),
                  thread: t,
                  now: _now(),
                  selected: t.key == widget.selectedThreadKey,
                  waitKind: agentsWaitKindForKeys(<String>[t.key]),
                  onTap: () => widget.onSelect(agent.id, t.key),
                ),
            ],
          );
    if (_searching || !_animate) return withDerived;
    return StaggeredItem(
      key: ValueKey<String>('stagger-${agent.id}'),
      index: index,
      child: withDerived,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable?>[
        widget.source,
        widget.rooms,
        _query,
        _marks,
        _profiles,
        RosterPins.instance,
        ThreadPreviewStore.instance,
        // The "waits on you" labels and the automation chats.
        AgentsThreadModes.instance,
        AgentsRunLedger.instance,
        AgentsDerivedThreads.instance,
      ]),
      builder: (BuildContext context, Widget? _) => _buildList(context),
    );
  }

  Widget _buildList(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<AgentsAgent> agents = _visible();
    // Rooms first, then the agents — one list, one row grammar. See the
    // library doc for why this list does not sort them by activity.
    final List<AgentsRoom> rooms = _visibleRooms();
    // Threads this device already holds but has not previewed yet (a restart,
    // a fresh install that synced). Reads once per thread, then never again.
    unawaited(
      ThreadPreviewStore.instance.ensureFor(<String>[
        for (final AgentsAgent agent in agents)
          for (final AgentsThreadInfo thread in agent.threads) thread.key,
      ]),
    );
    final int unread = _marks.unreadCount(widget.source.visibleAgents);
    // The main agent's own section, while nothing narrows the list.
    final AgentsAgent? mainRow = _mainInSection ? _mainAgent : null;
    // Grok Bot's Library grammar: a grey section word over each run of rows
    // ("Your assistant", then "Agents" when there is more below).
    final bool restLabel =
        mainRow != null && (rooms.isNotEmpty || agents.isNotEmpty);
    final int lead = mainRow == null ? 0 : (restLabel ? 3 : 2);

    // The roster floats over its own list: the rows travel up behind the
    // header and fade out in the veil, the same way the chat does. A pinned
    // SliverAppBar could not do this — the list inside it is its own scroller,
    // so nothing ever passed under the bar.
    // The two faces of the same row. They do not swap hard: one fades through
    // the other, so opening the search reads as the row changing its mind and
    // not as a screen replacing another.
    // All / Unread. In the middle of the row at the row's height, or — when
    // the row carries the app's Chat | Agents switch — at the height of a
    // switch that sits over a list on its own, in a compact row of its own.
    Widget filters({double? height}) => ConnectedGroup(
      labels: _filters,
      selected: _filter,
      badges: <int, int>{1: unread},
      margin: EdgeInsets.zero,
      height: height,
      onSelected: (int i) => setState(() {
        _reverse = i < _filter;
        _filter = i;
        _animate = true;
      }),
    );

    final bool bar = widget.headerCenter != null;
    final bool canAdd =
        widget.onAddAgent != null || widget.onCreateRoom != null;
    final bool addAsks =
        widget.onAddAgent != null && widget.onCreateRoom != null;
    final String addTooltip = addAsks
        ? 'Add an agent or a room'
        : (widget.onAddAgent != null ? 'Add an agent' : 'Add a room');
    VoidCallback? addAction(BuildContext anchor) => addAsks
        ? () => _openAddMenu(anchor)
        : (widget.onAddAgent ?? widget.onCreateRoom);

    // The home bar, left to right: the search target, the All/Unread switch,
    // the accent "+". The page headline is gone — the switch says what the
    // list under it is showing, and a headline that repeated the app's own
    // name said nothing the roster did not already say. With the app switch
    // it is chuk's bar instead: search chip, Chat | Agents, the accent "+".
    final Widget titleRow = bar
        ? _buildBarRow(
            leading: _BarChip(
              icon: HugeIcons.search01,
              onTap: _openSearch,
              tooltip: 'Search agents',
              semanticsId: 'mobile_home_search',
            ),
            middle: Align(child: widget.headerCenter),
            trailing: canAdd
                ? Builder(
                    builder: (BuildContext anchor) => _BarChip(
                      icon: HugeIcons.plusSign,
                      accent: true,
                      onTap: addAction(anchor),
                      tooltip: addTooltip,
                      semanticsId: 'mobile_home_add',
                    ),
                  )
                : null,
          )
        : Row(
            key: const ValueKey<bool>(false),
            children: <Widget>[
              ExpressiveIconButton(
                hugeIcon: HugeIcons.search01,
                onTap: _openSearch,
                size: _barControlHeight,
                width: _barControlWidth,
                color: scheme.surfaceContainerHighest,
                tooltip: 'Search agents',
                semanticsId: 'mobile_home_search',
              ),
              const SizedBox(width: 10),
              // The switch takes the middle and the whole width left between the
              // two targets, so it is the thing the eye lands on first.
              Expanded(child: filters(height: _barControlHeight)),
              const SizedBox(width: 10),
              if (canAdd)
                Builder(
                  builder: (BuildContext anchor) => ExpressiveIconButton(
                    hugeIcon: HugeIcons.plusSign,
                    // One action goes straight there. Both offered: the target asks.
                    // It is not hijacked — "New agent" is still the first item.
                    onTap: addAction(anchor),
                    size: _barControlHeight,
                    width: _barControlWidth,
                    color: scheme.primary,
                    onColor: scheme.onPrimary,
                    tooltip: addTooltip,
                    semanticsId: 'mobile_home_add',
                  ),
                ),
            ],
          );

    final Widget searchRow = bar
        ? _buildBarRow(
            key: const ValueKey<bool>(true),
            leading: _BarChip(
              icon: HugeIcons.arrowLeft02,
              onTap: _closeSearch,
              tooltip: 'Close search',
              semanticsId: 'mobile_home_search_close',
            ),
            middle: _SearchField(
              controller: _query,
              focusNode: _searchFocus,
              height: kMobileChromeChip,
              onClear: () => setState(_query.clear),
            ),
          )
        : Row(
            key: const ValueKey<bool>(true),
            children: <Widget>[
              // Only the search back target lives on the left. The account used to
              // sit here and opened settings — the navigation bar has that now, and
              // one way in is enough.
              ExpressiveIconButton(
                hugeIcon: HugeIcons.arrowLeft02,
                onTap: _closeSearch,
                size: _barControlHeight,
                width: _barControlWidth,
                tooltip: 'Close search',
                semanticsId: 'mobile_home_search_close',
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SearchField(
                  controller: _query,
                  focusNode: _searchFocus,
                  height: _barControlHeight,
                  onClear: () => setState(_query.clear),
                ),
              ),
            ],
          );

    final Widget rowSwitcher = PageTransitionSwitcher(
      duration: const Duration(milliseconds: 280),
      transitionBuilder:
          (
            Widget child,
            Animation<double> primary,
            Animation<double> secondary,
          ) => FadeThroughTransition(
            animation: primary,
            secondaryAnimation: secondary,
            fillColor: Colors.transparent,
            child: child,
          ),
      child: _searching ? searchRow : titleRow,
    );

    final Widget header = bar
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                // chuk's floating bar: 10 / 8 / 10 / 6 around a 48 px row,
                // less the reach of the 48 px presses around 42 px chips.
                padding: const EdgeInsets.fromLTRB(
                  10 - _kBarReach,
                  8,
                  10 - _kBarReach,
                  6,
                ),
                child: SizedBox(height: kMobileChromeRow, child: rowSwitcher),
              ),
              // All / Unread, compact and under the bar, lined up with the
              // left edge of the first chip. It stays in view while a search
              // is open: the filter still narrows what the search finds.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: widget.summaryLine
                      ? _SummaryLine(
                          agents: widget.source.visibleAgents,
                          unread: unread,
                        )
                      // Two equal segments, each as wide as the longer
                      // label.
                      : IntrinsicWidth(child: filters()),
                ),
              ),
            ],
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: SizedBox(height: _barHeight, child: rowSwitcher),
          );

    // Status bar + the header: what the list has to clear before its first
    // row is readable. Without the app switch, All / Unread rides inside the
    // row; with it, the compact filter row sits under the bar.
    final double headerSpace = bar
        ? MediaQuery.paddingOf(context).top +
              8 +
              kMobileChromeRow +
              6 +
              PillGeometry.filterTapHeight +
              6
        : MediaQuery.paddingOf(context).top + _barHeight + 12;

    return Stack(
      children: <Widget>[
        Positioned.fill(
          // The whole list moves as one: a later filter slides in from the
          // right, a earlier one from the left.
          child: PageTransitionSwitcher(
            duration: const Duration(milliseconds: 350),
            reverse: _reverse,
            transitionBuilder:
                (
                  Widget child,
                  Animation<double> primary,
                  Animation<double> secondary,
                ) => SharedAxisTransition(
                  animation: primary,
                  secondaryAnimation: secondary,
                  transitionType: SharedAxisTransitionType.horizontal,
                  fillColor: Colors.transparent,
                  child: child,
                ),
            child: KeyedSubtree(
              key: ValueKey<int>(_filter),
              child: agents.isEmpty && rooms.isEmpty && mainRow == null
                  ? (widget.emptyState != null &&
                            _filter == 0 &&
                            _query.text.trim().isEmpty)
                        ? Padding(
                            padding: EdgeInsets.only(top: headerSpace),
                            child: widget.emptyState,
                          )
                        : _EmptyState(
                            filter: _filters[_filter],
                            query: _query.text.trim(),
                            onAddAgent: widget.onAddAgent,
                          )
                  : ListView.builder(
                      padding: EdgeInsets.only(
                        top: headerSpace,
                        bottom:
                            MediaQuery.paddingOf(context).bottom +
                            24 +
                            (widget.footer == null ? 0 : kMobileListFooter),
                      ),
                      itemCount: lead + rooms.length + agents.length,
                      itemBuilder: (BuildContext context, int index) {
                        // The main agent's section: its label, then its row.
                        if (mainRow != null && index == 0) {
                          return _SectionLabel(
                            key: const ValueKey<String>('mobile-main-label'),
                            label:
                                AppLocalizations.of(context)
                                    ?.agentsYourAssistant ??
                                'Your assistant',
                          );
                        }
                        if (mainRow != null && index == 1) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: _agentRow(mainRow, index, main: true),
                          );
                        }
                        if (restLabel && index == 2) {
                          return _SectionLabel(
                            key: const ValueKey<String>('mobile-rest-label'),
                            label:
                                AppLocalizations.of(context)
                                    ?.agentsModeAgents ??
                                'Sidekicks',
                          );
                        }
                        final int i = index - lead;
                        if (i < rooms.length) {
                          final AgentsRoom room = rooms[i];
                          final Widget roomRow = MobileRoomRow(
                            key: ValueKey<String>('mobile-room-${room.id}'),
                            room: room,
                            profiles: _profiles,
                            onTap: () => widget.onOpenRoom?.call(room.id),
                          );
                          if (_searching || !_animate) return roomRow;
                          return StaggeredItem(
                            key: ValueKey<String>('stagger-${room.id}'),
                            index: index,
                            child: roomRow,
                          );
                        }
                        return _agentRow(agents[i - rooms.length], index);
                      },
                    ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: TopVeil(fadeBelow: 14, child: header),
        ),
        if (widget.footer case final Widget footer)
          Positioned(
            left: 12,
            right: 12,
            bottom: MediaQuery.paddingOf(context).bottom + 12,
            child: SizedBox(height: kMobileListFooter - 12, child: footer),
          ),
      ],
    );
  }
}

/// The room [MobileAgentList.footer] takes at the bottom of the list.
const double kMobileListFooter = 68;

/// "4 Sidekicks · 1 working · 2 unread": the list in one line.
class _SummaryLine extends StatelessWidget {
  const _SummaryLine({required this.agents, required this.unread});

  final List<AgentsAgent> agents;
  final int unread;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations? l = AppLocalizations.of(context);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle? base = Theme.of(context).textTheme.labelLarge
        ?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600);
    final int working = agents.where((AgentsAgent a) => a.running).length;
    final String sep = '  ·  ';
    return SizedBox(
      key: const ValueKey<String>('mobile_list_summary'),
      height: 36,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text.rich(
            TextSpan(
              style: base,
              children: <InlineSpan>[
                TextSpan(
                  text:
                      l?.sidebarSummaryCount(agents.length) ??
                      '${agents.length} Sidekicks',
                ),
                if (working > 0)
                  TextSpan(
                    text:
                        sep +
                        (l?.sidebarSummaryWorking(working) ??
                            '$working working'),
                  ),
                if (unread > 0)
                  TextSpan(
                    text:
                        sep +
                        (l?.sidebarSummaryUnread(unread) ?? '$unread unread'),
                    style: TextStyle(
                      color: scheme.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

/// How far a 48 px press reaches past a 42 px chip on each side.
const double _kBarReach = (MobileLayout.minTouchTarget - kMobileChromeChip) / 2;

/// One row of chuk's floating bar: a chip, the middle, and optionally a chip
/// on the right. The gaps are chuk's 8 px between the painted chips.
Widget _buildBarRow({
  Key? key,
  required Widget leading,
  required Widget middle,
  Widget? trailing,
}) {
  return Row(
    key: key ?? const ValueKey<bool>(false),
    children: <Widget>[
      leading,
      const SizedBox(width: 8 - _kBarReach),
      Expanded(child: middle),
      if (trailing != null) ...<Widget>[
        const SizedBox(width: 8 - _kBarReach),
        trailing,
      ],
    ],
  );
}

/// A chip of the inbox bar when it carries the app switch: chuk's floating
/// chip — the chrome surface, a 22 px glyph in the icon colour — or, with
/// [accent], chuk's accent-filled one. It paints 42 px and takes a 48 px
/// press; the ink stays on the chip. The same shape as the chips over an
/// agent's chat (`mobile_chat_chrome.dart`).
class _BarChip extends StatelessWidget {
  const _BarChip({
    required this.icon,
    required this.tooltip,
    required this.semanticsId,
    required this.onTap,
    this.accent = false,
  });

  final HugeIconData icon;
  final String tooltip;
  final String semanticsId;
  final VoidCallback? onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) => FloatingHeaderButton(
    hugeIcon: icon,
    tooltip: tooltip,
    semanticsId: semanticsId,
    onPressed: onTap,
    accent: accent,
  );
}

/// The roster's search input: one rounded, filled field that carries its own
/// glyph and its own clear target.
///
/// It is a field and it looks like one. A bare [TextField] on the header's
/// background had no shape at all, so the row simply lost its title and gained
/// a caret. It takes the height of the switch it replaces and of the target
/// beside it, and its corner is that switch's corner — a field that grew
/// taller than the button next to it was the one thing in the row that looked
/// borrowed from another screen.
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.height,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// The height of the row's other controls, so the field is their sibling.
  final double height;

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool hasText = controller.text.isNotEmpty;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(height / 2),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 7, 0),
        child: Row(
          children: <Widget>[
            HugeIcon(
              HugeIcons.search01,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                textInputAction: TextInputAction.search,
                cursorColor: scheme.primary,
                style: text.titleMedium,
                decoration: InputDecoration(
                  isCollapsed: true,
                  // The field's height comes from the box around it now, so
                  // the input takes only the room its own line needs.
                  contentPadding: EdgeInsets.zero,
                  hintText: 'Search agents',
                  hintStyle: text.titleMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
            // The clear target appears only when there is something to clear,
            // and it grows in rather than popping into the field.
            AnimatedSwitcher(
              duration: kExpressiveShort,
              switchInCurve: kExpressiveDecelerate,
              transitionBuilder: (Widget child, Animation<double> t) =>
                  ScaleTransition(
                    scale: t,
                    child: FadeTransition(opacity: t, child: child),
                  ),
              child: hasText
                  ? ExpressiveIconButton(
                      key: const ValueKey<bool>(true),
                      hugeIcon: HugeIcons.cancel01,
                      onTap: onClear,
                      size: 40,
                      color: scheme.surfaceContainerHigh,
                      tooltip: 'Clear',
                      semanticsId: 'mobile_home_search_clear',
                    )
                  : const SizedBox(
                      key: ValueKey<bool>(false),
                      width: 8,
                      height: 40,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class MobileAgentRow extends StatelessWidget {
  const MobileAgentRow({
    super.key,
    required this.agent,
    required this.now,
    this.selected = false,
    this.unread = false,
    this.unreadThreads = 1,
    this.onTap,
    this.onLongPress,
    this.profiles,
    this.pinned = false,
    this.padded = true,
    this.main = false,
    this.waitKind,
    this.about = false,
  });

  /// Fills the second line of a Sidekick that has said nothing yet with
  /// what it is for ([aboutOf]). The phone's sidebar turns it on; off, the
  /// line stays empty until something was said.
  final bool about;

  final AgentsAgent agent;

  /// What the agent waits on the user for. Shown in place of the time, and
  /// the row is highlighted, so a waiting agent is found at a glance.
  final AgentsWaitKind? waitKind;
  final DateTime now;

  /// The main agent's row ("Your assistant"): a larger face, a taller row
  /// and a calm card of its own (after Grok Bot's pinned row,
  /// docs/MOBILE_GROKBOT_STRUCTURE.md §1): face with presence, name, one
  /// line of status or last message.
  final bool main;

  /// The main agent row's minimum height.
  static const double mainHeight = 88;
  final bool selected;
  final bool unread;

  /// The user pinned this chat to the top of the list. Shown as a small glyph
  /// beside the time, and the reason the row sits above the dated ones.
  final bool pinned;

  /// How many of this agent's threads have something new in them. Shown as
  /// the number on the badge.
  final int unreadThreads;

  /// Opens the agent's thread. It is handed the row's own rounded rect, in
  /// global coordinates: the chat grows out of exactly that rect
  /// (`mobile_container_transform.dart`).
  final void Function(Rect globalRect)? onTap;

  /// Long press, with the row's own context so a menu can anchor to it.
  final void Function(BuildContext rowContext)? onLongPress;

  final AgentProfileStore? profiles;

  /// False builds the row without the list's outer padding, so it fills the
  /// rect [onTap] reported. That is the copy the container transform draws.
  final bool padded;

  /// One row's minimum height. Tight enough that a screen holds the roster,
  /// loose enough for a 52 px face plus two lines of text.
  static const double height = 64;

  /// The line under the name: the last message in the agent's threads,
  /// whoever wrote it, the user's own prefixed "You: " (DESIGN.md §10).
  /// Empty when nothing was said yet. Never the brief, the role, a thread
  /// title or the run state: the row is read for what was said.
  static String previewOf(AgentsAgent agent) => ThreadPreviewStore.rosterLine(
    ThreadPreviewStore.instance.lastMessageOf(agent),
  );

  /// What the row says about a Sidekick that has said nothing yet, so the
  /// line is not empty (owner, 2026-11-13): what it is for, else that it is
  /// new.
  static String aboutOf(AgentsAgent agent, AppLocalizations? l) {
    final String role = (agent.role ?? '').trim();
    if (role.isNotEmpty) return role;
    final String brief = (agent.brief ?? '').trim();
    if (brief.isNotEmpty) return brief;
    return l?.sidebarNoMessagesYet ?? 'No messages yet';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Color accent = agentAccent(context, agent.id, store: profiles);
    final String said = previewOf(agent);
    final String line = said.isNotEmpty || !about
        ? said
        : aboutOf(agent, AppLocalizations.of(context));
    // The time of the last message, not of the last run: the column dates
    // the line beside it.
    final String time = rosterTimeLabel(
      ThreadPreviewStore.instance.lastMessageAt(agent),
      now: now,
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final Color timeColour = unread
        ? accentForegroundFor(
            accent,
            Color.alphaBlend(
              accent.withValues(alpha: 0.13),
              Theme.of(context).scaffoldBackgroundColor,
            ),
          )
        : scheme.onSurfaceVariant;

    return Semantics(
      identifier: 'mobile-agent-row-${agent.id}',
      button: onTap != null,
      selected: selected,
      child: Padding(
        padding: padded
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 1)
            : EdgeInsets.zero,
        child: Builder(
          builder: (BuildContext rowContext) => MorphTap(
            onTap: onTap == null
                ? null
                : () {
                    // The box under this Builder is the MorphTap's own: the
                    // rounded rect the user actually tapped, without the
                    // list's padding around it.
                    final RenderObject? box = rowContext.findRenderObject();
                    if (box is! RenderBox || !box.hasSize) return;
                    onTap!(box.localToGlobal(Offset.zero) & box.size);
                  },
            onLongPress: onLongPress == null
                ? null
                : () => onLongPress!(rowContext),
            color: unread || waitKind != null
                ? accent.withValues(alpha: 0.13)
                : selected
                ? Theme.of(context).m3.selection
                // The main agent: a calm card of its own, no border, no
                // shadow (Grok Bot's pinned row, DESIGN.md: no glow).
                : main
                ? scheme.surfaceContainerLow
                : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(30),
            ),
            padding: main
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (main ? mainHeight : height) - 4,
              ),
              child: Row(
                children: <Widget>[
                  AgentFace(
                    agent: agent,
                    size: main ? 64 : 48,
                    store: profiles,
                  ),
                  SizedBox(width: main ? 16 : 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          // One baseline: the time is smaller than the name,
                          // so a centred row set it 1.4 px high.
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                agent.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    (main ? text.titleLarge : text.titleMedium)
                                        ?.copyWith(
                                          fontWeight: unread
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                        ),
                              ),
                            ),
                            if (pinned) ...<Widget>[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.push_pin_rounded,
                                size: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                            // The agent's computer (CHAT-177), only while
                            // more than one is paired.
                            AgentsHostTag(hostId: agent.hostId, leadingGap: 6),
                            if (waitKind != null) ...<Widget>[
                              const SizedBox(width: 8),
                              AgentsWaitPill(kind: waitKind!),
                              // A run in flight shows no mark of its own: the
                              // face's work animation says it (CHAT-74).
                            ] else if (time.isNotEmpty) ...<Widget>[
                              const SizedBox(width: 8),
                              Text(
                                time,
                                style: text.labelMedium?.copyWith(
                                  // The accent as text: a darker shade of it
                                  // on a light page, so a pastel accent stays
                                  // readable.
                                  color: timeColour,
                                  fontWeight: unread
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                line,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyMedium?.copyWith(
                                  color: unread
                                      ? scheme.onSurface
                                      : scheme.onSurfaceVariant,
                                  fontWeight: unread
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                            if (unread)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: _UnreadBadge(
                                  count: unreadThreads,
                                  colour: accent,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One chat an automation made of its own (target `new_once` / `new`),
/// indented under the agent that owns it. A tap opens that chat.
class MobileDerivedThreadRow extends StatelessWidget {
  const MobileDerivedThreadRow({
    super.key,
    required this.thread,
    required this.now,
    required this.onTap,
    this.selected = false,
    this.waitKind,
  });

  final AgentsDerivedThread thread;
  final DateTime now;
  final VoidCallback onTap;
  final bool selected;
  final AgentsWaitKind? waitKind;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final String time = rosterTimeLabel(
      thread.lastActivity,
      now: now,
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Semantics(
      identifier: 'mobile-derived-thread-${thread.key}',
      button: true,
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(72, 0, 12, 2),
        child: MorphTap(
          onTap: onTap,
          color: selected ? Theme.of(context).m3.selection : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadiusLg),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            children: <Widget>[
              HugeIcon(
                HugeIcons.clock01,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      thread.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      l.agentsDerivedThreadSubtitle,
                      maxLines: 1,
                      style: text.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (waitKind != null)
                AgentsWaitPill(kind: waitKind!)
              else if (time.isNotEmpty)
                Text(
                  time,
                  style: text.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One ROOM, in the inbox's own row grammar.
///
/// Deliberately the same shape as [MobileAgentRow]: the same outer padding, the
/// same [MorphTap] with the same corners, the same [MobileAgentRow.height]
/// floor, the same title and preview styles. Nothing marks it as a room except
/// the slot on the left, which holds [RoomFaces] instead of one [AgentFace] —
/// and that slot is [MobileAgentRow]'s 48 px, so a room row and an agent row
/// line up to the pixel.
///
/// There is no time on the row and no unread badge: a room carries neither on
/// this device, and the app does not invent either. The preview line is the
/// members' handles, which is what a fresh group row says in every messenger.
class MobileRoomRow extends StatelessWidget {
  const MobileRoomRow({
    super.key,
    required this.room,
    this.onTap,
    this.onLongPress,
    this.profiles,
    this.padded = true,
  });

  final AgentsRoom room;

  /// Opens the room. Null makes the row inert.
  final VoidCallback? onTap;

  /// Long press, with the row's own context so a menu can anchor to it.
  final void Function(BuildContext rowContext)? onLongPress;

  final AgentProfileStore? profiles;

  /// False drops the list's outer padding, matching [MobileAgentRow.padded].
  final bool padded;

  /// The line under the name: who is in the room, by the handle they are
  /// mentioned with.
  static String previewOf(AgentsRoom room) => roomMembersLabel(room);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return Semantics(
      identifier: 'mobile-room-row-${room.id}',
      button: onTap != null,
      child: Padding(
        padding: padded
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 1)
            : EdgeInsets.zero,
        child: Builder(
          builder: (BuildContext rowContext) => MorphTap(
            onTap: onTap,
            onLongPress: onLongPress == null
                ? null
                : () => onLongPress!(rowContext),
            color: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(30),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: MobileAgentRow.height - 4,
              ),
              child: Row(
                children: <Widget>[
                  RoomFaces(members: room.members, size: 48, store: profiles),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          room.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          previewOf(room),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Color c = color ?? Theme.of(context).colorScheme.onSurface;
    return Row(
      children: <Widget>[
        AppIcon(icon, size: 19, color: c),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(color: c, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.filter,
    required this.query,
    this.onAddAgent,
  });

  final String filter;
  final String query;
  final VoidCallback? onAddAgent;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool searching = query.isNotEmpty;
    final bool filtering = filter == 'Unread';
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 104,
            height: 104,
            decoration: ShapeDecoration(
              color: scheme.primaryContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(42),
              ),
            ),
            child: AppIcon(
              searching
                  ? Icons.search_off_rounded
                  : filtering
                  ? Icons.mark_chat_read_rounded
                  : Icons.groups_rounded,
              size: 48,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            searching
                ? 'No agent matches.'
                : filtering
                ? 'Nothing unread.'
                : 'No agents yet.',
            style: text.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            searching ? 'for "$query"' : 'Your agents show up here',
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
          if (!searching && !filtering && onAddAgent != null) ...<Widget>[
            const SizedBox(height: 18),
            FilledButton(
              onPressed: onAddAgent,
              child: const Text('Add an agent'),
            ),
          ],
        ],
      ),
    );
  }
}

/// The number of new threads on an agent, in that agent's colour.
///
/// A bare dot said "something happened" and nothing more; the roster is read at
/// a glance and the glance should carry the amount.
class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count, required this.colour});

  final int count;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final String label = count > 99 ? '99+' : '${count < 1 ? 1 : count}';
    return Container(
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: ThemeData.estimateBrightnessForColor(colour) == Brightness.dark
              ? Colors.white
              : Colors.black,
        ),
      ),
    );
  }
}

/// A section's label in the inbox ("Your assistant"), lined up with the
/// rows' text.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 6),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

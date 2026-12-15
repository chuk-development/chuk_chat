/// A group conversation (§16.1): every message the user sent and every
/// member's reply, in order, across exchanges — the way a group chat reads —
/// with a system line saying why the last exchange ended.
///
/// A group reads like a Sidekick chat (CHAT-286): [MessageBubble] for every
/// turn and for the user's line, in the Sidekick's shape (one radius and one
/// gap for every answer, CHAT-256), the same width, the same typing dots, the
/// quiet system-line voice of the thread view. Nothing here draws a bubble of
/// its own. What a group has on top of a one-to-one thread is several
/// senders, so the first answer of a run carries a small sender row above it
/// (the member's face and name); a run of consecutive turns from one member
/// is named once. The `@handles` of the members (and `@all`) are marked in
/// every message (`mention_text.dart`).
///
/// There is no round divider. The manager's round number is how the host's
/// `RoomRunner` walks its loop, not something the reader needs between two
/// messages — and a labelled rule across the thread is a shape this chat does
/// not otherwise have. The sender names already say who answered whom.
///
/// This is a pure render of what the host reports — the turns and the stop
/// reason. The app runs no room itself, so nothing here decides turn order or
/// caps; it only shows them.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/features/chat/composer/composer_metrics.dart';
import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/shared/expressive/bubble_shape.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/agents/thread/agent_thread_accent.dart';
import 'package:chuk_chat/features/agents/hosts/agents_host_tag.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/text/mention_text.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/chat/messages/messenger_typing_indicator.dart';

/// The face beside a member's name over its answers, and the gap to the name.
const double _kSenderFace = 18;
const double _kSenderGap = 6;

/// The reading measure: as wide as a Sidekick thread lets its messages run on
/// a desktop window (docs/DESIGN.md §14.4). A phone is narrower anyway.
const double kRoomReadingMeasure = 720;

/// The translated footer line for [stop].
String roomStopLabel(AgentsRoomStop stop, AppLocalizations l) => switch (stop) {
  AgentsRoomStop.noMoreMentions => l.agentsGroupStopNoMoreMentions,
  AgentsRoomStop.leadDone => l.agentsGroupStopNoMoreMentions,
  AgentsRoomStop.roundsExhausted => l.agentsGroupStopRounds,
  AgentsRoomStop.messagesExhausted => l.agentsGroupStopMessages,
  AgentsRoomStop.stopped => l.agentsGroupStopStopped,
  AgentsRoomStop.turnFailed => l.agentsGroupStopTurnFailed,
  AgentsRoomStop.noSuchRoom => l.agentsGroupStopNoSuchRoom,
  AgentsRoomStop.agentToAgentOff => l.agentsGroupStopAgentToAgentOff,
  AgentsRoomStop.noAddressee => l.agentsGroupStopNoAddressee,
};

/// The muted caption under an auto-routed reply, or null when the host did
/// not say auto routing chose it.
String? roomRoutingCaption(AgentsRoomRouting? routing, AppLocalizations l) {
  if (routing == null || !routing.isAuto) return null;
  if (routing.fallback) return l.agentsGroupPickedByAutoFallback;
  final double? c = routing.confidence;
  if (c == null) return l.agentsGroupPickedByAutoPlain;
  final int percent = (c.clamp(0, 1) * 100).round();
  return l.agentsGroupPickedByAuto('$percent');
}

/// The name a member is shown by: its roster name when the roster knows it,
/// else `@handle`.
String roomMemberName(List<AgentsAgent> agents, String agentId, String handle) {
  for (final AgentsAgent a in agents) {
    if (a.id == agentId && a.name.trim().isNotEmpty) return a.name;
  }
  return handle.isEmpty ? agentId : '@$handle';
}

class RoomThreadView extends StatefulWidget {
  const RoomThreadView({
    super.key,
    required this.roomName,
    this.roomId,
    this.userMessage,
    this.emptyHint,
    required this.turns,
    this.members = const <AgentsRoomMember>[],
    this.agents = const <AgentsAgent>[],
    this.stop,
    this.running = false,
    this.working,
  });

  final String roomName;

  /// The group's id. The user's bubble takes the group's colour from it, the
  /// way a Sidekick thread gives it the agent's colour (CHAT-52). Null keeps
  /// the theme's neutral bubble.
  final String? roomId;

  /// The room's members: who the empty group introduces, and which
  /// `@handles` are marked in the messages. Empty: no strip, no marks.
  final List<AgentsRoomMember> members;

  /// The roster, only for the display names. A member it does not know is
  /// shown by its `@handle`.
  final List<AgentsAgent> agents;

  /// A message the user posted before [turns] begin, shown first. Null when
  /// [turns] carry the user's messages themselves (a group conversation does).
  final String? userMessage;

  /// The empty room's line ("Message the room to start."): one quiet centred
  /// line in the room intro's voice, shown while nothing was sent, no turn
  /// arrived and nothing runs. Never a bubble, never typing dots.
  final String? emptyHint;

  /// The conversation, in order: the user's messages, the members' turns and
  /// the lead's handoffs ([AgentsRoomTurn.kind]).
  final List<AgentsRoomTurn> turns;

  /// Why the exchange ended, or null while it is still running.
  final AgentsRoomStop? stop;

  /// True while the host is still producing turns.
  final bool running;

  /// The member working right now (`room_working`), or null. Shown as its
  /// name over the typing dots while [running].
  final AgentsRoomMember? working;

  @override
  State<RoomThreadView> createState() => _RoomThreadViewState();

  /// Everything the thread shows, in order, and the line under it.
  ///
  /// [rows] are the intro, the user's first line and the turns; [tail] is
  /// the typing row or the stop line, which always stays at the bottom.
  ({List<Widget> rows, Widget? tail}) _content(
    BuildContext context,
    double lane,
  ) {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final Set<String> handles = roomMentionHandles(members);
    final String? sent = userMessage;
    final String? hint = emptyHint;
    final bool empty =
        sent == null && turns.isEmpty && !running && stop == null;
    final List<Widget> rows = <Widget>[
      if (empty) _roomIntro(context),
      if (sent != null) _userMessage(context, sent, lane, handles),
      if (empty && hint != null) _emptyLine(context, hint),
    ];

    for (int i = 0; i < turns.length; i++) {
      final AgentsRoomTurn turn = turns[i];
      if (turn.isUser) {
        rows.add(_userMessage(context, turn.text, lane, handles));
      } else if (turn.isHandoff) {
        rows.add(_handoffLine(context, turn));
      } else {
        rows.add(_turn(context, i, lane, l, handles));
      }
    }

    final AgentsRoomMember? who = working;
    final AgentsRoomStop? why = stop;
    final Widget? tail = running
        ? (who == null ? _runningRow(context) : _workingRow(context, who, l))
        : why != null
        ? _stopLine(context, why, l)
        : null;
    return (rows: rows, tail: tail);
  }

  bool _isAgent(int i) =>
      i >= 0 && i < turns.length && turns[i].kind == AgentsRoomTurnKind.agent;

  /// A run breaks on a different speaker, or on anything that is not a
  /// member's turn (the user's line, a handoff) — the only things that can
  /// break one here, because a room's turns carry no clock and no day (see
  /// `messageStartsRun`, which the one-to-one thread uses for the same job).
  bool _startsRun(int i) =>
      !_isAgent(i - 1) || turns[i - 1].agentId != turns[i].agentId;

  bool _endsRun(int i) =>
      !_isAgent(i + 1) || turns[i + 1].agentId != turns[i].agentId;

  String _name(String agentId, String handle) =>
      roomMemberName(agents, agentId, handle);

  /// Who you are talking to, before anything was said: the group's name and
  /// the faces in it, in the thread's quiet system voice. Not a bubble:
  /// nobody said it. Once the group talks, the header names it.
  Widget _roomIntro(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      key: const ValueKey<String>('room-intro'),
      padding: const EdgeInsets.only(top: 24, bottom: 4),
      child: Column(
        children: <Widget>[
          Text(
            roomName,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (members.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            _memberStrip(context, color),
          ],
        ],
      ),
    );
  }

  Widget _memberStrip(BuildContext context, Color color) {
    final ThemeData theme = Theme.of(context);
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 6,
      children: <Widget>[
        for (final AgentsRoomMember m in members)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ExpressiveFace(id: m.agentId, label: m.handle, size: 20),
              const SizedBox(width: 6),
              Text(
                '@${m.handle}',
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
            ],
          ),
      ],
    );
  }

  /// The user's own line, in the user's own bubble — the same widget, the same
  /// side and the same fill a one-to-one thread gives it.
  Widget _userMessage(
    BuildContext context,
    String text,
    double lane,
    Set<String> handles,
  ) => MessageBubble(
    message: text,
    isUser: true,
    messengerMode: true,
    showToolCalls: false,
    uniformAnswerBubbles: true,
    mentionHandles: handles,
    maxWidth: lane * 0.8,
  );

  /// The empty room's line, in the intro's quiet voice: centred, muted, no
  /// bubble.
  Widget _emptyLine(BuildContext context, String hint) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      key: const ValueKey<String>('room-empty-hint'),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      child: Text(
        hint,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// Who is talking: the member's face and name, small, over the first answer
  /// of its run. The name is in the quiet label voice; the face carries the
  /// member's colour, so the colour is an accent, not a shout.
  Widget _senderRow(BuildContext context, String agentId, String handle) {
    final ThemeData theme = Theme.of(context);
    return Row(
      key: const ValueKey<String>('room-sender'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ExpressiveFace(id: agentId, label: handle, size: _kSenderFace),
        const SizedBox(width: _kSenderGap),
        Flexible(
          child: Text(
            _name(agentId, handle),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  /// One agent's turn: the Sidekick's answer bubble, with the member's name
  /// over the first answer of its run. An auto-routed reply carries a muted
  /// caption saying so.
  Widget _turn(
    BuildContext context,
    int i,
    double lane,
    AppLocalizations l,
    Set<String> handles,
  ) {
    final AgentsRoomTurn turn = turns[i];
    final String? caption = roomRoutingCaption(turn.routedBy, l);
    final bool startsRun = _startsRun(i);
    final bool endsRun = _endsRun(i);
    return _withCaption(
      context,
      caption,
      _withFileChip(
        turn.text,
        MessageBubble(
          // A shared file's reference is drawn as the chip below.
          message: RoomSharedFile.withoutRef(turn.text),
          isUser: false,
          messengerMode: true,
          showToolCalls: false,
          uniformAnswerBubbles: true,
          mentionHandles: handles,
          startsNewGroup: startsRun,
          endsGroup: endsRun,
          maxWidth: lane,
          senderLabel: startsRun
              ? _senderRow(context, turn.agentId, turn.handle)
              : null,
        ),
      ),
    );
  }

  /// [bubble] with a chip for the file a member shared (CHAT-177 phase 2),
  /// or [bubble] alone when the turn carries no file reference.
  Widget _withFileChip(String text, Widget bubble) {
    final RoomSharedFile? file = RoomSharedFile.tryParse(text);
    if (file == null) return bubble;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        bubble,
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: RoomSharedFileChip(file: file),
        ),
      ],
    );
  }

  /// [bubble] with the routing caption under it, or [bubble] alone.
  Widget _withCaption(BuildContext context, String? caption, Widget bubble) {
    if (caption == null) return bubble;
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        bubble,
        Padding(
          key: const ValueKey<String>('room-routing-caption'),
          padding: const EdgeInsets.only(left: 4, top: 2),
          child: Text(
            caption,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  /// The lead handed work to a member: one quiet line, never a bubble.
  /// "lead [arrow] @member: task", the arrow an icon centred in the row.
  Widget _handoffLine(BuildContext context, AgentsRoomTurn turn) {
    final ThemeData theme = Theme.of(context);
    final Color color = theme.colorScheme.onSurfaceVariant;
    final TextStyle style =
        (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(
          color: color,
        );
    final String toHandle = turn.toHandle ?? '';
    final String to = toHandle.isEmpty
        ? _name(turn.toAgentId ?? '', '')
        : '@$toHandle';
    final String task = turn.text.trim();
    return Padding(
      key: const ValueKey<String>('room-handoff'),
      padding: const EdgeInsets.only(top: kBubbleGapBetweenGroups, left: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Text(
            _name(turn.agentId, turn.handle),
            style: style.copyWith(fontWeight: FontWeight.w700),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: AppIcon(Icons.arrow_forward_rounded, size: 14, color: color),
          ),
          Flexible(
            child: Text(
              task.isEmpty ? to : '$to: $task',
              style: style,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  /// A member is working: its name over the typing dots, where its answer
  /// will appear — the Sidekick's dots, under the name its answer will carry.
  Widget _workingRow(
    BuildContext context,
    AgentsRoomMember member,
    AppLocalizations l,
  ) {
    return Semantics(
      key: const ValueKey<String>('room-working'),
      label: l.agentsGroupWorking(_name(member.agentId, member.handle)),
      child: Padding(
        padding: const EdgeInsets.only(top: kBubbleGapBetweenGroups, bottom: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 3),
              child: _senderRow(context, member.agentId, member.handle),
            ),
            const MessengerTypingIndicator(),
          ],
        ),
      ),
    );
  }

  /// The room is still talking: the chat's own typing pill, where the next
  /// turn will sit.
  Widget _runningRow(BuildContext context) => const Padding(
    padding: EdgeInsets.only(top: 6, bottom: 2),
    child: Align(
      alignment: Alignment.centerLeft,
      child: MessengerTypingIndicator(),
    ),
  );

  /// Why the exchange ended: one quiet centred line, in the same voice the
  /// thread's other system lines use (the automation wake and the quiet work
  /// line in `message_bubble/layout.dart`). Never a rule across the thread.
  Widget _stopLine(
    BuildContext context,
    AgentsRoomStop stop,
    AppLocalizations l,
  ) {
    final ThemeData theme = Theme.of(context);
    final bool failed = stop == AgentsRoomStop.turnFailed;
    final Color color = failed
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    final TextStyle style =
        (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(
          color: color,
        );
    return Padding(
      padding: const EdgeInsets.only(top: kBubbleGapBetweenGroups, bottom: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          AppIcon(
            failed
                ? Icons.error_outline
                : (stop == AgentsRoomStop.noAddressee
                      ? Icons.alternate_email_rounded
                      : Icons.check_circle_outline),
            size: 14,
            color: color,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              roomStopLabel(stop, l),
              style: style,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

/// A file a group member shared (CHAT-177 phase 2). The turn reads
/// `Shared file NAME (SIZE bytes). ref: {...}`, and the reference carries
/// `sha256`, `name`, `size` and `host_id`. The file stays on its computer;
/// the chip only names it.
@immutable
class RoomSharedFile {
  const RoomSharedFile({
    required this.name,
    required this.size,
    required this.sha256,
    this.hostId,
  });

  final String name;
  final int size;
  final String sha256;

  /// The computer the file lives on, or null when the reference names none.
  final String? hostId;

  static final RegExp _ref = RegExp(r'ref:\s*(\{.*\})\s*$', dotAll: true);

  /// The reference at the end of [text], or null when there is none.
  static RoomSharedFile? tryParse(String text) {
    if (!text.contains('ref:')) return null;
    final RegExpMatch? match = _ref.firstMatch(text);
    if (match == null) return null;
    try {
      final String? body = match.group(1);
      if (body == null) return null;
      final Object? raw = jsonDecode(body);
      if (raw is! Map) return null;
      final Object? name = raw['name'];
      final Object? size = raw['size'];
      final Object? sha = raw['sha256'];
      final Object? host = raw['host_id'];
      if (name is! String || name.isEmpty || sha is! String || sha.isEmpty) {
        return null;
      }
      if (size is! num || size < 0) return null;
      return RoomSharedFile(
        name: name,
        size: size.toInt(),
        sha256: sha,
        hostId: host is String && host.isNotEmpty ? host : null,
      );
    } catch (_) {
      return null;
    }
  }

  /// [text] without a trailing file reference, or [text] when it has none
  /// (the chip names the file, the bubble keeps the sentence).
  static String withoutRef(String text) {
    final RegExpMatch? match = _ref.firstMatch(text);
    if (match == null || tryParse(text) == null) return text;
    final String head = text.substring(0, match.start).trim();
    return head.isEmpty ? text : head;
  }

  /// The size for people: bytes, KB, MB or GB.
  String get sizeLabel {
    if (size < 1024) return '$size B';
    const List<String> units = <String>['KB', 'MB', 'GB'];
    double value = size / 1024;
    int unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value < 10 ? 1 : 0)} ${units[unit]}';
  }
}

/// A flat chip with the file icon, the name, the size and the computer the
/// file lives on (only while two or more computers are paired). No action:
/// the agents fetch the file themselves.
class RoomSharedFileChip extends StatelessWidget {
  const RoomSharedFileChip({super.key, required this.file, this.labels});

  final RoomSharedFile file;

  /// The computer labels. Null reads [AgentsHostLabels.instance].
  final AgentsHostLabels? labels;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AgentsHostLabels source = labels ?? AgentsHostLabels.instance;
    return ListenableBuilder(
      listenable: source,
      builder: (BuildContext context, Widget? _) {
        final String? computer = file.hostId == null
            ? null
            : source.labelFor(file.hostId);
        final String detail = computer == null
            ? file.sizeLabel
            : '${file.sizeLabel} · $computer';
        return Container(
          key: const ValueKey<String>('room-shared-file'),
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              HugeIcon(HugeIcons.file01, size: 20, color: scheme.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Room between the last message and the composer: the phone chat's gap
/// ([ComposerMetrics.transcriptGap]).
const double _kBottomGap = ComposerMetrics.transcriptGap;

/// The rough height of a turn for [_RoomThreadViewState._looksLong]: a
/// base for the bubble and its gaps, and a share per character.
const double _kRowBase = 48;
const double _kPxPerChar = 0.5;

/// How close to the bottom still counts as "at the bottom": new messages
/// are followed from here, not from further up.
const double _kStickDistance = 48;

/// The thread scrolls like the phone chat (CHAT-286): it opens at the newest
/// message, follows new ones while the reader is at the bottom, and leaves
/// the reader alone once they scrolled up.
///
/// The same bottom-anchored shape as the chat transcript
/// (`ChatScrollMixin.buildAnchoredTranscript`): the rows present when the
/// thread opens grow upwards from a center line, so offset 0 is already the
/// bottom and the rows above are never laid out on the way down; rows that
/// arrive later grow downwards below the line. A thread that fits on one
/// screen goes back to the plain top-aligned list.
class _RoomThreadViewState extends State<RoomThreadView> {
  static const Key _centerKey = ValueKey<String>('room-thread-center');

  final ScrollController _scroll = ScrollController();

  /// How many rows grow upwards from the center line.
  int _split = 0;

  /// The turns that were there when the thread was anchored. When one of
  /// them is replaced (a reloaded history), the thread is anchored again.
  List<AgentsRoomTurn> _anchored = const <AgentsRoomTurn>[];

  /// Keys the history sliver: a new anchor starts its layout at the newest
  /// row instead of walking there from the old children.
  int _epoch = 0;

  /// True while the reader is at the bottom: new content is followed.
  bool _stick = true;

  bool _anchorPending = true;

  @override
  void didUpdateWidget(RoomThreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roomId != widget.roomId ||
        oldWidget.roomName != widget.roomName) {
      _stick = true;
      _anchorPending = true;
      return;
    }
    // The first turns of a thread that was empty, or a history that
    // replaced the turns on screen: open at the bottom again.
    if (oldWidget.turns.isEmpty && widget.turns.isNotEmpty) {
      _anchorPending = true;
      return;
    }
    final List<AgentsRoomTurn> now = widget.turns;
    if (now.length < _anchored.length) {
      _anchorPending = true;
      return;
    }
    for (int i = 0; i < _anchored.length; i++) {
      if (!identical(now[i], _anchored[i])) {
        _anchorPending = true;
        return;
      }
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Whether the turns clearly need more than a screen. A short thread
  /// keeps the plain top-aligned list from its first frame: anchored, it
  /// would sit at the bottom of an empty view until the check after the
  /// frame (the same rough guess as `ChatScrollMixin`'s).
  bool _looksLong(double viewport) {
    double estimate = 0;
    for (final AgentsRoomTurn turn in widget.turns) {
      estimate += _kRowBase + turn.text.length * _kPxPerChar;
      if (estimate > viewport * 1.5) return true;
    }
    return false;
  }

  /// Split at [rowCount] rows (0: the plain list), and land at the bottom.
  void _anchor(int rowCount) {
    _anchorPending = false;
    _split = rowCount;
    _anchored = List<AgentsRoomTurn>.of(widget.turns);
    _epoch++;
    _stick = true;
    // Offset 0 of an anchored list is the bottom of the history. A plain
    // list keeps its offset; the follow below takes it to the bottom.
    if (rowCount > 0 && _scroll.hasClients) {
      _scroll.position.correctPixels(0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _afterAnchor());
  }

  /// A short thread goes back to the plain list; a long one shows its tail
  /// (the stop line, the bottom padding) below the center line.
  void _afterAnchor() {
    if (!mounted || !_scroll.hasClients) return;
    if (_split > 0 && _scroll.position.minScrollExtent >= 0) {
      setState(() {
        _split = 0;
        _epoch++;
      });
      _scroll.jumpTo(0);
    }
    // The jump above reports a scroll; the thread still opens at its bottom.
    _stick = true;
    _followToBottom();
  }

  /// Jump to the bottom after the next layout, and again while the bottom
  /// still moves (rows below the line size themselves on their first
  /// layout).
  void _followToBottom([int tries = 3]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_stick) return;
      final ScrollPosition position = _scroll.position;
      final double max = position.maxScrollExtent;
      if ((max - position.pixels).abs() > 0.5) {
        position.jumpTo(max);
        if (tries > 1) _followToBottom(tries - 1);
      }
    });
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      final ScrollMetrics m = n.metrics;
      _stick = m.maxScrollExtent - m.pixels <= _kStickDistance;
    }
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification n) {
    // The list got longer or shorter without a scroll (a new message, a
    // picture that sized itself): keep the bottom in view if it was.
    if (n.depth == 0 && _stick) _followToBottom();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final Widget list = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        // The messages keep the reading measure, centred, like a Sidekick
        // thread on a wide window.
        final double side = math.max(12, (width - kRoomReadingMeasure) / 2);
        // The lane a bubble may fill: the whole width, as in a Sidekick
        // thread. The name rides above the bubble, not in a gutter beside it.
        final double lane = width - 2 * side;
        final ({List<Widget> rows, Widget? tail}) content = widget._content(
          context,
          lane,
        );
        final List<Widget> rows = content.rows;
        final Widget? tail = content.tail;
        if (_anchorPending) {
          final double viewport = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : MediaQuery.sizeOf(context).height;
          _anchor(_looksLong(viewport) ? rows.length : 0);
        }
        final int split = math.min(_split, rows.length);
        final int count = rows.length + (tail == null ? 0 : 1);
        Widget at(int i) =>
            i < rows.length ? rows[i] : tail ?? const SizedBox();

        // The top inset comes from the frame: under a floating header the
        // Scaffold puts the header's height here, so the list starts below
        // the header but still scrolls behind it. The bottom keeps the phone
        // chat's gap above the composer, and clears the gesture bar when
        // the frame reports one (no composer under the thread).
        final double top = 12 + MediaQuery.paddingOf(context).top;
        final double bottom =
            _kBottomGap + MediaQuery.paddingOf(context).bottom;
        return NotificationListener<ScrollMetricsNotification>(
          onNotification: _onMetrics,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: CustomScrollView(
              key: const ValueKey<String>('room-thread-list'),
              controller: _scroll,
              center: _centerKey,
              // With history above the line the line sits at the bottom
              // edge; without any, it is the top of an ordinary list.
              anchor: split > 0 ? 1.0 : 0.0,
              slivers: <Widget>[
                SliverPadding(
                  key: ValueKey<String>('room-thread-history-$_epoch'),
                  // The far end of an upward sliver is the visual top.
                  padding: EdgeInsets.fromLTRB(
                    side,
                    split > 0 ? top : 0,
                    side,
                    0,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (BuildContext context, int j) => at(split - 1 - j),
                      childCount: split,
                    ),
                  ),
                ),
                SliverPadding(
                  key: _centerKey,
                  padding: EdgeInsets.fromLTRB(
                    side,
                    split > 0 ? 0 : top,
                    side,
                    bottom,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (BuildContext context, int j) => at(split + j),
                      childCount: math.max(0, count - split),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    final String? id = widget.roomId;
    return id == null ? list : AgentThreadAccent(agentId: id, child: list);
  }
}

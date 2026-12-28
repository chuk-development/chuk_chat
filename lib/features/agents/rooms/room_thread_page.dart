/// A live group conversation (§16.1/4c): subscribes to the relay client's
/// inbound and keeps the whole conversation — every message the user sent,
/// every member's turn and every handoff, across exchanges — in a
/// [RoomThreadView], the way a group chat reads. The host's `room_history`
/// (the whole stored conversation) replaces the local list; a send appends
/// the user's line at once; `room_working` shows who is typing.
///
/// [RoomThreadView] is a pure render; this is the stateful half that turns a
/// stream of `room_turn` / `room_done` events into the list it draws. The stream
/// is injected, so a test drives it with a fake controller and the shell drives
/// it with the real relay socket — the same widget either way.
///
/// Frames carry a `room_id` (§16.1 4b-relay), so this keeps only the ones for
/// [roomId] and ignores the rest — several rooms can stream over the one socket
/// without crossing wires.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/features/chat/composer/composer_metrics.dart';
import 'package:chuk_chat/features/chat/composer/composer_send_button.dart';
import 'package:chuk_chat/features/chat/composer/composer_targets.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/rooms/agents_room_hosts.dart';
import 'package:chuk_chat/features/chat/composer/chat_composer_box.dart';
import 'package:chuk_chat/shared/text/mention_text.dart';
import 'package:chuk_chat/features/agents/rooms/room_mention_picker.dart';
import 'package:chuk_chat/features/agents/rooms/room_thread_view.dart';

/// The Sidekick composer's send target (`chat_ui_mobile.dart`).
const double _kSendWidth = ComposerSendButton.chatWidth;
const double _kSendHeight = ComposerSendButton.chatHeight;

class RoomThreadPage extends StatefulWidget {
  const RoomThreadPage({
    super.key,
    required this.roomId,
    required this.roomName,
    this.userMessage,
    this.emptyHint,
    required this.inbound,
    this.members = const <AgentsRoomMember>[],
    this.agents = const <AgentsAgent>[],
    this.rebind,
    this.onSend,
    this.onStop,
    this.onReady,
    this.composerPill,
  });

  /// The room this page shows. Frames for any other room on the shared socket
  /// are ignored, so several rooms can stream at once without crossing wires.
  final String roomId;

  final String roomName;

  /// The room's members, shown in the header strip and offered by the
  /// composer's `@mention` picker. Empty means no picker: there is nobody to
  /// mention.
  final List<AgentsRoomMember> members;

  /// The roster, only so the mention picker can show a member's display name
  /// and role instead of the bare handle. A member with no agent here still
  /// gets a row, labelled by its handle, so an empty list costs nothing.
  final List<AgentsAgent> agents;

  /// What the user already posted to the room, shown at the top. Null for a
  /// room opened fresh: nothing runs then until the user sends.
  final String? userMessage;

  /// The empty room's line, shown until something is sent or a turn arrives
  /// ([RoomThreadView.emptyHint]).
  final String? emptyHint;

  /// The relay client's inbound event stream. Room turns and the room's end are
  /// picked out of it; every other event is ignored here (they belong to the
  /// agent thread).
  final Stream<AgentsRelayInbound> inbound;

  /// The shared transport, if the caller wants the page to follow it. When set,
  /// a reconnect (the value changes to a fresh controller) makes the page
  /// re-subscribe to the new inbound and re-run [onReady] — seamless recovery on
  /// a changing network. When null the page uses [inbound] once and shows the
  /// reconnect banner if that stream dies (the tests' path).
  final ValueListenable<AgentsRelayController?>? rebind;

  /// Sends a message to the room (starts an exchange). When null the composer is
  /// hidden — the page is read-only.
  final void Function(String message)? onSend;

  /// Stops the running exchange after the current turn (`room_stop`). When
  /// set, a Stop button takes the send target's place while the group runs.
  final VoidCallback? onStop;

  /// Called once after the page subscribes, so the caller can request the stored
  /// history (which then arrives as a `room_history` event on [inbound]).
  final VoidCallback? onReady;

  /// The pill that names the group in the composer's action row (the phone,
  /// CHAT-447). Null: the row holds only the send target.
  final ComposerPillBuilder? composerPill;

  @override
  State<RoomThreadPage> createState() => _RoomThreadPageState();
}

class _RoomThreadPageState extends State<RoomThreadPage> {
  // The whole conversation, in order: the user's lines, the members' turns
  // and the lead's handoffs. The caller's [userMessage] opens it.
  late final List<AgentsRoomTurn> _entries = <AgentsRoomTurn>[
    if (widget.userMessage case final String first) AgentsRoomTurn.user(first),
  ];
  // Marks the members' @handles while they are typed (CHAT-286).
  /// The composer box: the pill's panel opens above it.
  final GlobalKey _composerFrame = GlobalKey(debugLabel: 'roomComposer');

  late final MentionTextEditingController _composer =
      MentionTextEditingController(handles: roomMentionHandles(widget.members));
  AgentsRoomStop? _stop;
  // Running only once something was sent: an opened room shows no typing
  // dots before anyone said anything. A turn that arrives says it runs.
  late bool _running = widget.userMessage != null;
  bool _disconnected = false;
  StreamSubscription<AgentsRelayInbound>? _sub;
  // The member working right now (`room_working`), until its turn lands.
  AgentsRoomMember? _working;

  // --- the @mention picker -------------------------------------------------
  //
  // The token the caret is in right now, the rows it matches and which of them
  // is highlighted. All three are null/empty when the picker is closed, so
  // "_mentionToken != null" is the one question the composer asks.
  MentionToken? _mentionToken;
  List<MentionEntry> _mentionMatches = const <MentionEntry>[];
  int _mentionIndex = 0;
  // Escape closed the picker on the token that starts here. It stays closed
  // while the caret is still in that same token, and opens again at the next
  // one — otherwise the next keystroke would undo the dismissal.
  int? _dismissedAt;

  @override
  void initState() {
    super.initState();
    _composer.addListener(_syncMention);
    _subscribe(_currentInbound());
    widget.rebind?.addListener(_onRebind);
    // Subscribe first, then ask — so a fast history reply cannot arrive before
    // the listener is attached.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onReady?.call());
  }

  @override
  void didUpdateWidget(covariant RoomThreadPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A member added or removed: the composer marks the new set.
    _composer.handles = roomMentionHandles(widget.members);
  }

  @override
  void dispose() {
    widget.rebind?.removeListener(_onRebind);
    _sub?.cancel();
    _composer.removeListener(_syncMention);
    _composer.dispose();
    super.dispose();
  }

  /// The inbound to listen to now: the live controller's when following one,
  /// else the fixed stream passed in.
  Stream<AgentsRelayInbound> _currentInbound() =>
      widget.rebind != null ? _fromRebind() : widget.inbound;

  Stream<AgentsRelayInbound> _fromRebind() {
    final controller = widget.rebind!.value;
    // No controller yet -> a stream that never emits; the rebind listener will
    // swap us onto the real one the moment it arrives.
    return controller?.inbound ?? const Stream<AgentsRelayInbound>.empty();
  }

  void _subscribe(Stream<AgentsRelayInbound> stream) {
    _sub?.cancel();
    _sub = stream.listen(_onInbound, onDone: _onStreamClosed);
  }

  void _onRebind() {
    // The transport changed (a reconnect). Follow it: re-subscribe to the new
    // inbound, drop the disconnected state, and re-run onReady so the room is
    // re-synced and its history re-requested on the fresh socket.
    if (!mounted) return;
    final controller = widget.rebind!.value;
    if (controller == null) {
      _onStreamClosed();
      return;
    }
    setState(() => _disconnected = false);
    _subscribe(controller.inbound);
    widget.onReady?.call();
  }

  Widget _reconnectBanner(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            AppIcon(
              Icons.wifi_off,
              size: 16,
              color: theme.colorScheme.onErrorContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _l10n.agentsGroupConnectionChanged,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  AppLocalizations get _l10n =>
      AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));

  void _send() {
    final text = _composer.text.trim();
    final onSend = widget.onSend;
    if (text.isEmpty || onSend == null || _disconnected) return;
    onSend(text);
    setState(() {
      // A new exchange in the same conversation: the user's line joins the
      // list (the earlier turns stay), and the group runs again.
      _entries.add(AgentsRoomTurn.user(text));
      _stop = null;
      _working = null;
      _running = true;
      _composer.clear();
    });
  }

  void _stopRun() {
    final onStop = widget.onStop;
    if (onStop == null || !_running || _disconnected) return;
    onStop();
  }

  /// The app's id for an agent id the home host sent (CHAT-177: a
  /// computer's own agent comes back as `host:cowork-host`).
  String _appId(String wireId) =>
      AgentsRoomHosts.appAgentIdIn(widget.members, wireId);

  /// The app's own model of one relay turn.
  AgentsRoomTurn _turnFrom(AgentsRelayRoomTurn t) => AgentsRoomTurn(
    round: t.round,
    agentId: _appId(t.agentId),
    handle: t.handle,
    text: t.text,
    kind: AgentsRoomTurnKind.fromWire(t.kind),
    routedBy: t.routedMode == null
        ? null
        : AgentsRoomRouting(
            mode: t.routedMode ?? '',
            confidence: t.routedConfidence,
            fallback: t.routedFallback,
          ),
    toAgentId: switch (t.toAgentId) {
      final String id => _appId(id),
      null => null,
    },
    toHandle: t.toHandle,
  );

  /// Whether [turn] is the user line this page already appended on send (a
  /// host that echoes the user's message live must not draw it twice).
  bool _echoOfLastUserLine(AgentsRoomTurn turn) {
    for (int i = _entries.length - 1; i >= 0; i--) {
      final AgentsRoomTurn e = _entries[i];
      if (e.isUser) return e.text == turn.text;
      if (e.kind == AgentsRoomTurnKind.agent) return false;
    }
    return false;
  }

  // --- the @mention picker -------------------------------------------------

  bool get _mentionOpen => _mentionToken != null && _mentionMatches.isNotEmpty;

  /// Every row the room offers, `@all` first. Rebuilt per keystroke: a room has
  /// a handful of members, and a cached list would go stale on a rename.
  List<MentionEntry> get _mentionEntries =>
      mentionEntriesFor(members: widget.members, agents: widget.agents);

  /// Read the composer and decide whether the picker is open, and on what.
  void _syncMention() {
    if (!mounted) return;
    final TextSelection sel = _composer.selection;
    final MentionToken? token =
        (widget.members.isEmpty ||
            _disconnected ||
            !sel.isValid ||
            !sel.isCollapsed)
        ? null
        : activeMentionToken(_composer.text, sel.baseOffset);
    // A token that was dismissed stays dismissed until the caret leaves it.
    if (token != null && _dismissedAt == token.start) {
      if (_mentionToken != null) setState(_clearMentionState);
      return;
    }
    if (token == null) {
      if (_mentionToken != null || _dismissedAt != null) {
        setState(() {
          _clearMentionState();
          _dismissedAt = null;
        });
      }
      return;
    }
    final List<MentionEntry> matches = filterMentions(
      _mentionEntries,
      token.query,
    );
    // Keep the highlight on the same handle while the list narrows, so a row
    // does not change under a finger that is already on the way to Enter.
    final String? wanted =
        _mentionOpen && _mentionIndex < _mentionMatches.length
        ? _mentionMatches[_mentionIndex].handle
        : null;
    final int keep = wanted == null
        ? -1
        : matches.indexWhere((MentionEntry e) => e.handle == wanted);
    setState(() {
      _dismissedAt = null;
      _mentionToken = matches.isEmpty ? null : token;
      _mentionMatches = matches;
      _mentionIndex = keep >= 0 ? keep : 0;
    });
  }

  void _clearMentionState() {
    _mentionToken = null;
    _mentionMatches = const <MentionEntry>[];
    _mentionIndex = 0;
  }

  /// Escape, or a tap anywhere outside the composer.
  void _closeMention() {
    if (_mentionToken == null) return;
    setState(() {
      _dismissedAt = _mentionToken!.start;
      _clearMentionState();
    });
  }

  void _moveMention(int delta) {
    if (!_mentionOpen) return;
    final int n = _mentionMatches.length;
    setState(() => _mentionIndex = (_mentionIndex + delta + n) % n);
  }

  /// Write the handle into the composer. Setting the value fires the listener,
  /// which finds no open token after the trailing space and closes the picker.
  void _acceptMention(MentionEntry entry) {
    final MentionToken? token = _mentionToken;
    if (token == null) return;
    final MentionEdit edit = applyMention(
      text: _composer.text,
      token: token,
      handle: entry.handle,
    );
    _composer.value = TextEditingValue(
      text: edit.text,
      selection: TextSelection.collapsed(offset: edit.caret),
    );
  }

  /// The composer's keys, read before the text field sees them.
  ///
  /// This node sits between the field and the app's default text shortcuts, so
  /// what it handles never reaches them: with the picker open Enter picks a
  /// handle instead of sending — the one failure mode worth the extra node.
  KeyEventResult _onComposerKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (!_mentionOpen) return KeyEventResult.ignored;
      _closeMention();
      return KeyEventResult.handled;
    }
    if (_mentionOpen) {
      if (key == LogicalKeyboardKey.arrowDown) {
        _moveMention(1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _moveMention(-1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.tab) {
        _acceptMention(_mentionMatches[_mentionIndex]);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // Picker closed: plain Enter sends, Shift+Enter still writes a newline.
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _send();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The soft keyboard's action key. It never reaches [_onComposerKey], so it
  /// has to make the same choice: accept a highlighted handle, else send.
  void _onSubmitted() {
    if (_mentionOpen) {
      _acceptMention(_mentionMatches[_mentionIndex]);
      return;
    }
    _send();
  }

  void _onInbound(AgentsRelayInbound event) {
    if (!mounted) return;
    switch (event) {
      // Before the turn case: a working signal is not a turn.
      case AgentsRelayRoomWorking(:final roomId, :final agentId, :final handle):
        if (roomId != widget.roomId) break;
        setState(() {
          if (!_disconnected) _running = true;
          _stop = null;
          _working = AgentsRoomMember(agentId: _appId(agentId), handle: handle);
        });
      case AgentsRelayRoomTurn(:final roomId):
        if (roomId != widget.roomId) break; // another room on the same socket
        final AgentsRoomTurn turn = _turnFrom(event);
        setState(() {
          // A live turn means the room is talking, also when the exchange
          // was started somewhere else.
          if (_stop == null && !_disconnected) _running = true;
          if (turn.isUser && _echoOfLastUserLine(turn)) return;
          if (turn.kind == AgentsRoomTurnKind.agent &&
              _working?.agentId == turn.agentId) {
            _working = null;
          }
          _entries.add(turn);
        });
      // Before the history case: the host's group list is not a history.
      case AgentsRelayRoomList():
        break;
      case AgentsRelayRoomHistory(:final roomId, :final turns):
        if (roomId != widget.roomId) break;
        setState(() {
          // History is the whole stored conversation: it replaces the list.
          // An empty one is a group with nothing stored yet; keep what is on
          // screen then (a send may be on its way).
          if (turns.isEmpty) return;
          _entries
            ..clear()
            ..addAll(turns.map(_turnFrom));
          _running = false;
          _working = null;
        });
      case AgentsRelayRoomDone(:final roomId, :final reason):
        if (roomId != widget.roomId) break;
        setState(() {
          _stop = AgentsRoomStop.fromWire(reason);
          _running = false;
          _working = null;
        });
      default:
        // Not a room event — it belongs to the agent thread, not here.
        break;
    }
  }

  void _onStreamClosed() {
    // The controller's inbound stream closed — the socket was rebuilt (a
    // reconnect on a changing network). This page is bound to the dead stream,
    // so it can receive nothing more; say so plainly rather than hanging on a
    // silent room. Reopening the room binds to the live socket again.
    if (!mounted) return;
    setState(() {
      _disconnected = true;
      _running = false;
      _working = null;
    });
  }

  /// The Sidekick's composer (`chat_ui_mobile.dart` `_buildSearchBar`): the
  /// same box, the same field, the same pill and the same send target at the
  /// end of the action row. Only the key handling is the group's, because
  /// only a group has @mentions; Stop takes the send target's place while
  /// the group runs.
  Widget _composerBox(BuildContext context, AppLocalizations l, bool stop) {
    return ChatComposerBox(
      key: _composerFrame,
      field: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _kSendHeight),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Focus(
            // Not a stop on the way round the screen: it only reads the keys
            // the field is about to get. It must stay DIRECTLY around the
            // field, or the picker loses Enter.
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onComposerKey,
            child: ChatComposerField(
              controller: _composer,
              maxLines: 6,
              // Once the socket is gone there is nowhere to send: disable
              // the field so the user is not typing into a dead room.
              enabled: !_disconnected,
              hintText: _disconnected
                  ? l.agentsGroupReopenToSend
                  : l.agentsGroupMessageHint,
              onSubmitted: _onSubmitted,
            ),
          ),
        ),
      ),
      actions: <Widget>[
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: widget.composerPill?.call(context, _composerFrame),
          ),
        ),
        const SizedBox(width: ComposerMetrics.targetGap),
        ComposerSendButton(
          controller: _composer,
          // Always a live target: [_send] itself ignores an empty field, and
          // a send right after typing must not wait for the next frame.
          liveWhenEmpty: true,
          onSend: _disconnected ? () {} : _send,
          onStop: _stopRun,
          stopping: stop,
          width: _kSendWidth,
          height: _kSendHeight,
          radius: _kSendHeight / 2,
          sendIcon: Icons.arrow_upward_rounded,
          iconSize: 26,
          stopIconSize: 22,
          sendIconScaleY: 0.95,
          semanticsId: stop ? 'room_stop_button' : 'send_button',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = _l10n;
    Widget thread = RoomThreadView(
      roomName: widget.roomName,
      roomId: widget.roomId,
      emptyHint: widget.emptyHint,
      turns: List<AgentsRoomTurn>.unmodifiable(_entries),
      members: widget.members,
      agents: widget.agents,
      stop: _stop,
      running: _running,
      working: _working,
    );
    final bool showStop = _running && !_disconnected && widget.onStop != null;
    Widget? banner;
    if (_disconnected) {
      // The banner takes the top of the page. Keep it below a floating
      // header, and start the list right under the banner.
      banner = SafeArea(bottom: false, child: _reconnectBanner(context));
      thread = MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: thread,
      );
    }
    if (widget.onSend == null) {
      return banner == null
          ? thread
          : Column(
              children: [
                banner,
                Expanded(child: thread),
              ],
            );
    }
    // The composer's SafeArea clears the gesture bar; the thread above it
    // must not reserve that room a second time.
    thread = MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: thread,
    );
    return Column(
      children: [
        ?banner,
        Expanded(child: thread),
        // One region around the picker and the composer: a tap anywhere else
        // closes the picker, the way a dropdown closes when you look away.
        TapRegion(
          onTapOutside: (_) => _closeMention(),
          child: SafeArea(
            top: false,
            child: Center(
              // The Sidekick composer's width on a wide window: the reading
              // measure, centred under the messages.
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: kRoomReadingMeasure,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_mentionOpen) ...[
                        RoomMentionPicker(
                          entries: _mentionMatches,
                          selected: _mentionIndex,
                          onPick: _acceptMention,
                        ),
                        const SizedBox(height: 8),
                      ],
                      _composerBox(context, l, showStop),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

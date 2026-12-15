part of '../relay_events.dart';

/// One member's turn in a group room (§16.1). Streamed live as the room talks.
class AgentsRelayRoomTurn extends AgentsRelayInbound {
  const AgentsRelayRoomTurn({
    required this.roomId,
    required this.round,
    required this.agentId,
    required this.handle,
    required this.text,
    this.kind = 'agent',
    this.routedMode,
    this.routedConfidence,
    this.routedFallback = false,
    this.toAgentId,
    this.toHandle,
  });

  /// Which room this turn belongs to, so the app routes it to the right open
  /// room when several run at once.
  final String roomId;

  final int round;
  final String agentId;
  final String handle;
  final String text;

  /// `agent` (a member's answer), `user` (what the user sent; history only)
  /// or `handoff` (the lead handed [text] to [toHandle]).
  final String kind;

  /// `routed_by.mode` (`auto` / `lead`), or null when the host sent none.
  final String? routedMode;

  /// `routed_by.confidence`, 0..1.
  final double? routedConfidence;

  /// `routed_by.fallback`: auto routing was unsure, the fallback answered.
  final bool routedFallback;

  /// For a handoff: the member the task went to.
  final String? toAgentId;
  final String? toHandle;
}

/// A group member just started its turn (`room_working`). It extends
/// [AgentsRelayRoomTurn] only because [AgentsRelayInbound] is sealed and the
/// thread view switches over it exhaustively; it is not a turn and carries no
/// text. Match it BEFORE [AgentsRelayRoomTurn].
class AgentsRelayRoomWorking extends AgentsRelayRoomTurn {
  const AgentsRelayRoomWorking({
    required super.roomId,
    required super.agentId,
    required super.handle,
  }) : super(round: 0, text: '', kind: 'working');
}

/// One group as the host's `room_list` names it.
@immutable
class AgentsRelayRoomListEntry {
  const AgentsRelayRoomListEntry(this.payload);

  /// The raw entry: `room_id`, `name`, `members` [{agent_id, handle}],
  /// `agent_to_agent`, `responder`, `lead_agent_id`, `fallback_agent_id`,
  /// `bulletin`, `workdir`. `AgentsRoom.fromJson` reads it.
  final Map<String, Object?> payload;
}

/// Every group the host keeps (`room_list`, the answer to
/// `room_list_request`). It extends [AgentsRelayRoomHistory] only because
/// [AgentsRelayInbound] is sealed and the thread view switches over it
/// exhaustively; its [roomId] is empty, so no open group takes it for its own
/// history. Match it BEFORE [AgentsRelayRoomHistory].
class AgentsRelayRoomList extends AgentsRelayRoomHistory {
  const AgentsRelayRoomList({required this.rooms})
    : super(roomId: '', turns: const <AgentsRelayRoomTurn>[]);

  final List<AgentsRelayRoomListEntry> rooms;
}

/// A group-room exchange ended. [reason] is a raw stop string from the host
/// (`no_more_mentions` / `rounds_exhausted` / `messages_exhausted` / `stopped` /
/// `turn_failed`); the UI maps it through `AgentsRoomStop.fromWire`.
class AgentsRelayRoomDone extends AgentsRelayInbound {
  const AgentsRelayRoomDone({
    required this.roomId,
    required this.reason,
    this.messagesSent,
    this.rounds,
  });

  /// Which room ended.
  final String roomId;

  final String reason;
  final int? messagesSent;
  final int? rounds;
}

/// A room's stored transcript, replayed on request (§16.1). Replaces whatever
/// the page currently shows for [roomId] with [turns].
class AgentsRelayRoomHistory extends AgentsRelayInbound {
  const AgentsRelayRoomHistory({required this.roomId, required this.turns});

  final String roomId;
  final List<AgentsRelayRoomTurn> turns;
}

/// Turns a `room_turn` frame into a [AgentsRelayRoomTurn], or null when a
/// field is missing or the wrong type. Dropped, never thrown.
AgentsRelayRoomTurn? _roomTurnFromPayload(Map<String, dynamic> payload) {
  final roomId = payload['room_id'];
  if (roomId is! String) return null;
  return _roomTurnFrom(roomId, payload);
}

/// One turn of a `room_turn` frame or of a `room_history` list. A `user`
/// or `handoff` entry may come without a round (it is not a member's turn
/// in the host's loop); an agent turn must carry one.
AgentsRelayRoomTurn? _roomTurnFrom(String roomId, Map raw) {
  final agentId = raw['agent_id'];
  final handle = raw['handle'];
  final text = raw['text'];
  final rawKind = raw['kind'];
  final kind = rawKind is String && rawKind.isNotEmpty ? rawKind : 'agent';
  final round = relayWireInt(raw['round']) ?? (kind == 'agent' ? null : 0);
  if (round == null) return null;
  if (kind == 'agent' && (agentId is! String || handle is! String)) {
    return null;
  }
  final routed = raw['routed_by'];
  String? routedMode;
  double? confidence;
  var fallback = false;
  if (routed is Map) {
    final mode = routed['mode'];
    if (mode is String && mode.isNotEmpty) routedMode = mode;
    final c = routed['confidence'];
    if (c is num) confidence = c.toDouble();
    fallback = routed['fallback'] == true;
  }
  final toAgentId = raw['to_agent_id'];
  final toHandle = raw['to_handle'];
  return AgentsRelayRoomTurn(
    roomId: roomId,
    round: round,
    agentId: agentId is String ? agentId : '',
    handle: handle is String ? handle : '',
    text: text is String ? text : '',
    kind: kind,
    routedMode: routedMode,
    routedConfidence: confidence,
    routedFallback: fallback,
    toAgentId: _nonEmptyString(toAgentId),
    toHandle: _nonEmptyString(toHandle),
  );
}

/// Turns a `room_history` frame into a [AgentsRelayRoomHistory], or null when
/// malformed. Each turn is parsed like a live `room_turn`; a bad turn in the
/// list is skipped, not fatal.
AgentsRelayRoomHistory? _roomHistoryFromPayload(Map<String, dynamic> payload) {
  final roomId = payload['room_id'];
  final rawTurns = payload['turns'];
  if (roomId is! String || rawTurns is! List) return null;
  final turns = <AgentsRelayRoomTurn>[];
  for (final raw in rawTurns) {
    if (raw is! Map) continue;
    final turn = _roomTurnFrom(roomId, raw);
    if (turn != null) turns.add(turn);
  }
  return AgentsRelayRoomHistory(roomId: roomId, turns: turns);
}

/// Decodes the host's transcript events independently of the connection.
/// Dart requires all direct subtypes of a sealed class in the same library.
/// The parts below group those types by protocol responsibility.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/storage/agents_run_cost.dart'; // F1: cost
import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/features/tools/skills/agents_skill.dart';

part 'events/automations_and_skills.dart';
part 'events/messages.dart';
part 'events/requests.dart';
part 'events/rooms.dart';
part 'events/roster.dart';
part 'events/runs.dart';
part 'events/tools.dart';

/// A decoded, opened frame delivered from the executor into the thread.
sealed class AgentsRelayInbound {
  const AgentsRelayInbound();
}

/// The run and thread a live frame came from (CHAT-80), as the host stamped
/// them on it. Both null for a host that does not stamp them, and for a frame
/// the app made itself. Several runs stream at once (one per agent, and a
/// reply next to running work), so a stream keeps only its own run's frames.
({String? sessionKey, String? runId}) agentsRelayRoute(
  AgentsRelayInbound event,
) => _agentsRelayRoutes[event] ?? (sessionKey: null, runId: null);

final Expando<({String? sessionKey, String? runId})> _agentsRelayRoutes =
    Expando<({String? sessionKey, String? runId})>('agentsRelayRoute');

/// Stamps [event] with a route, as [AgentsRelayClient] does for a host frame.
/// Test seam: a fake controller hands events over without a frame.
@visibleForTesting
AgentsRelayInbound debugRouteAgentsRelay(
  AgentsRelayInbound event, {
  String? sessionKey,
  String? runId,
}) {
  _agentsRelayRoutes[event] = (sessionKey: sessionKey, runId: runId);
  return event;
}

/// A host clock value (unix seconds, float) as a local [DateTime]. Null for
/// anything that is not a number.
DateTime? epochSecondsToDateTime(Object? value) {
  if (value is! num) return null;
  return DateTime.fromMillisecondsSinceEpoch(
    (value * 1000).round(),
    isUtc: true,
  ).toLocal();
}

// ── own browser ──
/// The `run_state.browser_target` value for the user's own browser. Any other
/// value is the sandbox browser.
const String kBrowserTargetUserBrowser = 'user_browser';

/// The `run_state.browser_target` value for the sandbox browser.
const String kBrowserTargetSandbox = 'sandbox';

/// Reads `run_state.browser_target`: [kBrowserTargetUserBrowser], or
/// [kBrowserTargetSandbox] for every other string (an unknown value means
/// the sandbox). Null when the host left it out (an old host).
String? parseBrowserTarget(Object? raw) {
  if (raw is! String) return null;
  return raw == kBrowserTargetUserBrowser
      ? kBrowserTargetUserBrowser
      : kBrowserTargetSandbox;
}
// ── end own browser ──

/// Legacy hosts can send counters, timestamps and row ids as decimal strings.
int? relayWireInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

String? _nonEmptyString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// Decode a thread event with its original route. Unrecognized payloads,
/// including transport control messages, have no thread event.
AgentsRelayInbound? decodeAgentsRelayEvent(Map<String, dynamic> payload) {
  final sessionKey = _nonEmptyString(payload['session_key']);
  final runId = _nonEmptyString(payload['run_id']);
  final event = _decodeEvent(payload, sessionKey, runId);
  if (event != null) {
    _agentsRelayRoutes[event] = (sessionKey: sessionKey, runId: runId);
  }
  return event;
}

AgentsRelayInbound? _decodeEvent(
  Map<String, dynamic> payload,
  String? sessionKey,
  String? runId,
) {
  // A replay stream re-sends stored turns marked ``replay`` so the UI renders
  // them as history, not as a live run. The flag rides every replayed event.
  final replay = payload['replay'] == true;
  // The replay cursor. Every replayed event carries it; a live event may.
  final mid = relayWireInt(payload['mid']);
  switch (payload['type']) {
    case 'delta':
      final text =
          payload['text'] ?? payload['delta'] ?? payload['content'] ?? '';
      return AgentsRelayDelta(
        '$text',
        replay: replay,
        mid: mid,
        sentAt: epochSecondsToDateTime(payload['created_at']),
      );
    case 'user':
      // Only a replay carries the user's own turn back (the live client wrote
      // it locally). Surfaced so a reconnected/reinstalled client rebuilds both
      // sides of the thread.
      final text = payload['text'] ?? payload['content'] ?? '';
      final Object? source = payload['source'];
      final Object? answerTo = payload['answer_to_pending_question'];
      return AgentsRelayUser(
        '$text',
        replay: replay,
        mid: mid,
        sentAt: epochSecondsToDateTime(payload['created_at']),
        source: _nonEmptyString(source),
        answerToPendingQuestion: _nonEmptyString(answerTo),
        attachments: _userAttachments(payload['attachments']),
      );
    case 'user_saved':
      // CHAT-200: the id of the prompt row this run just stored. Live
      // only; `user_mid`, not `mid`, so it never moves a replay cursor.
      final int? userMid = relayWireInt(payload['user_mid']);
      if (userMid != null && !replay) {
        return AgentsRelayUserSaved(
          userMid: userMid,
          sessionKey: sessionKey,
          runId: runId,
        );
      }
    case 'context':
      // A row nobody typed (a goal round, a loaded skill, a settled
      // subagent, the plan rules): a chip, never a user bubble.
      return AgentsRelayContext.fromPayload(payload);
    case 'reaction':
      return AgentsRelayReaction.fromPayload(payload);
    case 'message':
      // CHAT-79: a chat message the agent sent while it keeps working
      // (`send_message`): its own bubble, never part of the answer.
      final Object? said = payload['text'];
      if (said is String && said.trim().isNotEmpty) {
        return AgentsRelayMessage(
          said,
          replay: replay,
          mid: mid,
          sentAt: epochSecondsToDateTime(
            payload['sent_at'] ?? payload['created_at'],
          ),
          sessionKey: sessionKey,
          runId: runId,
        );
      }
    case 'reasoning':
      final text = payload['text'] ?? payload['reasoning'] ?? '';
      return AgentsRelayReasoning(
        '$text',
        replay: replay,
        mid: mid,
        sentAt: epochSecondsToDateTime(payload['created_at']),
      );
    case 'task_ack':
      // The host's answer to one `task` frame. Nothing is rendered from it
      // directly: it either clears the app's record of an unacknowledged
      // send, or it tells the thread the send failed and why.
      return AgentsRelayTaskAck.fromPayload(payload);
    case 'heartbeat':
      // Proof of life. Nothing is rendered from it: it only stops the app
      // from reading a long prefill or a long command as a dead host.
      final elapsed = payload['elapsed'];
      return AgentsRelayHeartbeat(
        runId: payload['run_id'] is String ? payload['run_id'] as String : null,
        sessionKey: payload['session_key'] is String
            ? payload['session_key'] as String
            : null,
        seq: relayWireInt(payload['seq']) ?? 0,
        elapsedSeconds: elapsed is num ? elapsed.toDouble() : null,
        phase: _nonEmptyString(payload['phase']),
        tool: _nonEmptyString(payload['tool']),
        retry: AgentsHostRetry.fromPayload(payload['retry']),
      );
    case 'tool':
      return AgentsRelayTool.fromPayload(payload);
    case 'file':
      return _fileFromPayload(payload);
    case 'browser_data':
      final data = payload['data'];
      if (data is String && data.isNotEmpty) {
        try {
          return AgentsRelayBrowserData(base64.decode(data));
        } on FormatException {
          // A corrupt chunk is dropped, not fatal — the stream continues.
        }
      }
    case 'browser_view':
      return AgentsRelayBrowserView(
        status: '${payload['status'] ?? 'error'}',
        message: '${payload['message'] ?? ''}',
        password: payload['password'] as String?,
        inspectionStream: payload['inspection_stream'] as String?,
        vncAvailable: payload['vnc_available'] == true,
        reason: payload['reason'] is String ? payload['reason'] as String : '',
      );
    case 'approval_request':
      return AgentsRelayApprovalRequest.fromPayload(payload);
    case 'secret_request':
      return AgentsRelaySecretRequest.fromPayload(payload);
    case 'automation':
      return AgentsRelayAutomation.fromPayload(payload);
    case 'automation_list':
      return AgentsRelayAutomationList.fromPayload(payload);
    case 'documents':
      return AgentsRelayDocuments(payload);
    case 'skills_list':
      return AgentsRelaySkillsList.fromPayload(payload);
    // ── skill proposals ──
    case 'skill_proposal':
      return AgentsRelaySkillProposal.fromPayload(payload);
    case 'agent_list':
      return AgentsRelayAgentList.fromPayload(payload);
    case 'thread_read_state':
      // #117: the shared read records; the shell feeds AgentReadMarks.
      return AgentsRelayThreadReadState.fromPayload(payload);
    case 'run_state':
      return AgentsRelayRunState.fromPayload(payload);
    case 'done':
      final iterations = payload['iterations'];
      final finalAnswer = payload['final_answer'];
      final reason = payload['reason'];
      final tokens = payload['tokens_spent'] ?? payload['tokensSpent'];
      return AgentsRelayDone(
        finalAnswer: finalAnswer is String ? finalAnswer : null,
        sessionKey: payload['session_key'] is String
            ? payload['session_key'] as String
            : null,
        hostNotified: payload['host_notified'] == true,
        reason: reason is String ? reason : null,
        error:
            payload['error'] is String &&
                (payload['error'] as String).trim().isNotEmpty
            ? payload['error'] as String
            : null,
        iterations: iterations is int
            ? iterations
            : (iterations is num ? iterations.toInt() : null),
        tokensSpent: tokens is int
            ? tokens
            : (tokens is num ? tokens.toInt() : null),
        replay: replay,
        runId: runId,
        whileAway: payload['while_away'] == true,
        startedAt: epochSecondsToDateTime(payload['started_at']),
        finishedAt: epochSecondsToDateTime(payload['finished_at']),
        firstMid: relayWireInt(payload['first_mid']),
        lastMid: relayWireInt(payload['last_mid']),
        hasMore: payload['has_more'] == true,
        oldestMid: relayWireInt(payload['oldest_mid']),
        pageBeforeId: relayWireInt(payload['before_id']),
        cost: AgentsRunCost.fromJson(payload['cost']), // F1: cost
        inputReturned: payload['input_returned'] == true,
        hostRetry: AgentsHostRetry.fromPayload(payload['retry']),
      );
    case 'error':
      return AgentsRelayRunError(
        '${payload['message'] ?? 'Unknown error'}',
        sessionKey: sessionKey,
        runId: runId,
        retry: AgentsHostRetry.fromPayload(payload['retry']),
      );
    case 'debug_context':
      final sessionKey = payload['session_key'];
      return AgentsRelayDebugContext(
        sessionKey: sessionKey is String ? sessionKey : '',
        round: relayWireInt(payload['round']),
        payload: payload,
      );
    case 'subagent':
      return _subagentFromPayload(payload);
    case 'room_turn':
      return _roomTurnFromPayload(payload);
    case 'room_history':
      return _roomHistoryFromPayload(payload);
    case 'room_working':
      final roomId = payload['room_id'];
      final agentId = payload['agent_id'];
      final handle = payload['handle'];
      if (roomId is String && agentId is String) {
        return AgentsRelayRoomWorking(
          roomId: roomId,
          agentId: agentId,
          handle: handle is String ? handle : '',
        );
      }
    case 'room_list':
      final rawRooms = payload['rooms'];
      if (rawRooms is List) {
        return AgentsRelayRoomList(
          rooms: <AgentsRelayRoomListEntry>[
            for (final Object? r in rawRooms)
              if (r is Map)
                AgentsRelayRoomListEntry(
                  r.map((Object? k, Object? v) => MapEntry('$k', v)),
                ),
          ],
        );
      }
    case 'room_done':
      final roomId = payload['room_id'];
      final reason = payload['reason'];
      if (roomId is String && reason is String) {
        return AgentsRelayRoomDone(
          roomId: roomId,
          reason: reason,
          messagesSent: relayWireInt(payload['messages_sent']),
          rounds: relayWireInt(payload['rounds']),
        );
      }
  }
  return null;
}

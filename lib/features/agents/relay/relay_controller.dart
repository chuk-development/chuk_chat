import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/relay_events.dart';

/// Where the relay client is in its lifecycle. Drives the UI directly.
enum AgentsRelayPhase {
  /// Nothing connected yet.
  idle,

  /// Opening the socket.
  connecting,

  /// Socket open, running the pairing ceremony.
  pairing,

  /// Paired: channel key established, host device approved, frames flow.
  paired,

  /// A failure the user must see (connect refused, pairing aborted).
  error,

  /// The socket closed after having been paired.
  closed,
}

/// Immutable snapshot of the relay client state, exposed as a [ValueListenable].
@immutable
class AgentsRelayState {
  const AgentsRelayState({
    required this.phase,
    this.detail,
    this.sas,
    this.peerDeviceId,
  });

  final AgentsRelayPhase phase;

  /// Human-readable status or error message (safe to show).
  final String? detail;

  /// The short authentication string, for optional on-screen reassurance.
  final String? sas;

  /// The approved host device id, once paired.
  final String? peerDeviceId;

  bool get isPaired => phase == AgentsRelayPhase.paired;

  @override
  bool operator ==(Object other) =>
      other is AgentsRelayState &&
      other.phase == phase &&
      other.detail == detail &&
      other.sas == sas &&
      other.peerDeviceId == peerDeviceId;

  @override
  int get hashCode => Object.hash(phase, detail, sas, peerDeviceId);
}

/// How many turn rows a full replay asks for first (docs/WIRE_CONTRACT.md,
/// "Replay paging"): enough for a screenful and a scroll, small enough to
/// paint a long thread at once. Older pages follow while the host has more.
const int kReplayPageSize = 200;

/// Transport surface the UI depends on, so widget tests can drive a fake
/// without a socket or a real pairing ceremony.
abstract interface class AgentsRelayController {
  /// Current lifecycle state; rebuild the UI when it changes.
  ValueListenable<AgentsRelayState> get state;

  /// Opened frames from the executor (deltas, tools, done, error).
  Stream<AgentsRelayInbound> get inbound;

  /// Connects, joins [pairingCode]'s channel, and runs the joiner ceremony
  /// against [hostUrl]. Throws (and moves to [AgentsRelayPhase.error]) on any
  /// pairing failure.
  Future<void> connect({required Uri hostUrl, required String pairingCode});

  /// Reconnects to an already-paired host with NO code, running the mutual
  /// signed-nonce reconnect handshake against the host and resuming the sealed
  /// channel from the stored channel key. Throws (and moves to
  /// [AgentsRelayPhase.error]) if the handshake fails (e.g. an imposter host).
  Future<void> reconnect({
    required Uri hostUrl,
    required AgentsStoredPairing pairing,
  });

  /// The trust established by the last successful [connect] / [reconnect], for
  /// the caller to persist. Null until paired.
  AgentsStoredPairing? get establishedTrust;

  /// Hands the executor the account token over the sealed channel.
  Future<void> provisionAccount(AccountSession session);

  /// Seals and sends a task prompt. [sessionKey] selects the thread on the
  /// executor side: one agent, many threads (§4). The executor resumes the
  /// append-only session that key routes to.
  ///
  /// [modelId], [providerSlug] and [reasoningEffort] name the model the task
  /// runs on, chosen per send in the composer's mode picker. Each is optional:
  /// an empty or null value is left off the frame, so the host keeps its own
  /// default. A non-empty [providerSlug] pins the model to one provider; an
  /// empty one lets the host route.
  ///
  /// [debug] rides only when the developer's "capture model context" toggle is
  /// on. It asks the executor to echo back the raw context it sent to the model
  /// as a `debug_context` event; left false the frame carries no `debug` key, so
  /// an old host and a normal send both behave exactly as before.
  ///
  /// [regenerate] says this task REPLACES the last answer instead of asking a
  /// new question — the Retry button. The host then drops the turn being
  /// retried before it stores this prompt, so the conversation holds the
  /// question once and the newest answer rather than one copy per attempt.
  ///
  /// [taskId] names THIS SEND. Every distinct send mints a fresh one — each
  /// tool-loop pass, each regenerate, each continue — because the host dedupes
  /// strictly: a second frame carrying an id it has already taken is answered
  /// `duplicate` and is NOT run, so two passes sharing an id would leave the
  /// second one silently undone, which is the very failure this exists to fix.
  /// The id is reused for ONE reason only: re-sending a send that was never
  /// acknowledged. That is what makes a blind re-send after a reconnect safe.
  ///
  /// The host answers every task that carries one with a `task_ack`
  /// ([AgentsRelayTaskAck]), so "no ack" means "the frame never arrived" and
  /// nothing else. Left off the frame when null, so a host too old to know the
  /// key behaves exactly as before.
  Future<void> sendTask(
    String prompt, {
    String sessionKey,
    String? modelId,
    String? providerSlug,
    String? reasoningEffort,
    bool debug,
    bool regenerate,
    String? taskId,
    // ── F1: approvals + cost ──
    /// "Run anyway": this one task may go over the agent's weekly budget
    /// (docs/WIRE_CONTRACT.md, "The stop at 100 %"). Sent only when true and
    /// only to a host that names `cost_budget`.
    bool budgetOverride,
    // ── end F1 ──
    /// The `blob_id`s of files already uploaded with `attachment_put`
    /// (docs/WIRE_CONTRACT.md, "Attachments to Agents"). Empty leaves the
    /// key off the frame.
    List<String> attachments,

    /// The prompt is a transcribed voice note, wholly or in part
    /// (docs/WIRE_CONTRACT.md, "Topic memory"). Sent only when true.
    bool voice,
  });

  /// Creates the room on the host so a later [sendRoomTask] can find it (§16.1).
  /// [members] is `[{agent_id, handle}]` in room order.
  ///
  /// [agentToAgent] is the room's "agents may reply to each other" policy.
  /// True is what a room has always done, so the key rides ONLY when it is
  /// false: an old host that does not know the key keeps behaving exactly as
  /// before.
  ///
  /// [settings] are the group's optional keys (`responder`, `lead_agent_id`,
  /// `fallback_agent_id`, `bulletin`, `workdir`); a key that is absent leaves
  /// the host's stored value alone.
  Future<void> createRoom(
    String roomId,
    String name,
    List<Map<String, String>> members, {
    bool agentToAgent,
    Map<String, Object?> settings,
  });

  /// Flips [roomId]'s `agent_to_agent` policy on the host (§16.1).
  Future<void> setRoomAgentToAgent(String roomId, bool enabled);

  /// Changes a group's settings on the host (`room_settings`). Only the keys
  /// in [settings] change; see [createRoom] for the keys.
  Future<void> setRoomSettings(String roomId, Map<String, Object?> settings);

  /// Asks the host for every group it keeps (`room_list_request`); the answer
  /// arrives on [inbound] as [AgentsRelayRoomList].
  Future<void> requestRoomList();

  /// Stops [roomId]'s running exchange after the current turn (`room_stop`).
  Future<void> stopRoom(String roomId);

  /// Seals and sends a group-room task (§16.1): the host looks [roomId]'s
  /// members up and drives them, streaming `room_turn` / `room_done` back.
  Future<void> sendRoomTask(String roomId, String message);

  /// Tells the host to forget [roomId] — drop it and its transcript (§16.1).
  Future<void> deleteRoom(String roomId);

  /// Renames [roomId] on the host (§16.1).
  Future<void> renameRoom(String roomId, String name);

  /// Registers an agent the app created on the host's roster, so its name
  /// outlives this install (bead cowork-817; `agent_create`, WIRE_CONTRACT
  /// "Agent names").
  // ── templates ──
  /// [template] is the optional `template` object of an agent made from a
  /// template (`{"id", "persona"}`, WIRE_CONTRACT "Agent templates"): the
  /// host writes the persona into the new agent's soul.md.
  Future<void> createAgent(
    String agentId,
    String name, {
    Map<String, Object?>? template,
  });
  // ── end templates ──

  /// Renames an agent on the host's roster (bead cowork-817; `agent_rename`).
  Future<void> renameAgent(String agentId, String name);

  /// Asks the host for every agent name it keeps (`agent_list` request;
  /// the answer arrives on [inbound] as [AgentsRelayAgentList]).
  Future<void> requestAgentList();

  /// Adds a member to [roomId] on the host (§16.1). [hostId] is the
  /// member's computer when it is not the group's home host (CHAT-177 phase
  /// 2); [agentId] is then the id that computer knows.
  Future<void> addRoomMember(
    String roomId,
    String agentId,
    String handle, {
    String? hostId,
  });

  /// Removes a member from [roomId] on the host (§16.1).
  Future<void> removeRoomMember(String roomId, String agentId);

  /// Asks the host to replay [roomId]'s stored transcript; the host answers with
  /// a `room_history` event (§16.1).
  Future<void> requestRoomHistory(String roomId);

  /// Asks the executor to abort the run in [sessionKey] — the controller side of
  /// the two-tier kill switch (§7.1).
  ///
  /// The stop **names its target**, and the thread key is the name the app has:
  /// it chose it when it sent the task, and it knows it before the first event of
  /// the run comes back. A stop that named nothing would have to mean "abort
  /// whatever is running", which loses an invisible race — the run the user meant
  /// can finish while the frame is in flight, and the next task in that thread
  /// would be the one that died.
  ///
  /// The UI must not treat this as "stopped": it is a request. The run is only
  /// over when a `done` or `error` event arrives.
  Future<void> requestStop({String sessionKey});

  /// Ask the executor to re-stream [sessionKey]'s whole stored transcript (the
  /// server is the truth). Use it when the client has no local transcript for the
  /// thread — a fresh install, or a reconnect after the app was cleared.
  ///
  /// The events come back marked as replay: `user` / `delta` / `tool` in stored
  /// order, then a `done` with reason `replay`. The UI renders them as history —
  /// it must NOT show a running spinner or a Stop phase, and must not add a
  /// "done" card for the closing `done`. An unknown thread replays as an empty
  /// stream (just the `done`), so it is always safe to ask.
  ///
  /// The stream opens with a `run_state` ([AgentsRelayRunState]) saying whether
  /// a run for the thread is in flight on the host right now.
  ///
  /// [afterId] is the replay cursor: the highest `mid` the app has already
  /// stored for this thread. Only messages with `mid > afterId` come back. The
  /// default `0` replays the whole history (a fresh install). The frame carries
  /// `after_id` only when it is greater than zero, so a full replay looks
  /// exactly as it did before to an old host.
  ///
  /// Sent automatically on (re)connect for the session keys a replay-sessions
  /// provider reports (see [AgentsRelayClient]'s constructor); call this directly
  /// for an on-demand re-hydrate.
  Future<void> requestReplay({
    String sessionKey,
    int afterId,
    int beforeId,
    int limit,
  });

  /// Tell the host the app rendered the live `done` of [runId] (§ run
  /// detachment). The host marks the run seen, so a later replay does not flag
  /// it `while_away` and it can skip a push notification.
  ///
  /// Best-effort: a lost ack only costs a redundant "Answer ready" badge, so the
  /// caller may ignore a failure.
  Future<void> sendRunAck(String runId);

  /// Ask the executor to start streaming the sandbox browser's screen over the
  /// sealed channel (§9.1), so the user can watch and take control (e.g. to log
  /// in). Status comes back as [AgentsRelayBrowserView]; pixels as
  /// [AgentsRelayBrowserData].
  /// Opens the screen view. [sessionKey] names the thread whose box to look
  /// in: with one container per agent, a start without it makes the
  /// executor guess, and it guesses the primary environment — almost never
  /// the box the browser is in (bead cowork-5eo6).
  Future<void> startBrowserView({String? sessionKey});

  /// Ask the executor to stop the live browser view and tear the stream down.
  Future<void> stopBrowserView();

  /// Forward raw RFB client bytes (the viewer's handshake and every pointer/key
  /// event) to the sandbox browser (§9.1).
  Future<void> sendBrowserData(Uint8List bytes);

  /// Answer a [AgentsRelayApprovalRequest]: approve or deny one here.now
  /// publish, correlated by [approvalId]. The run is blocked until this arrives;
  /// a denial (or no answer within the executor's timeout) does not publish.
  Future<void> sendApprovalDecision({
    required String approvalId,
    required bool approved,
    // ── F1: approvals + cost ──
    /// What the answer covers (`once`, `always_this_agent`,
    /// `always_this_site`, `deny`). Only for a request that named `options`;
    /// left off for an old host's publish and a takeover.
    String? scope,
    // ── end F1 ──
  });

  /// Hand the host the user's WHOLE secret set (docs/WIRE_CONTRACT.md,
  /// "Secrets"): after a provision, after every change, and as the answer to
  /// a [AgentsRelaySecretRequest] (then with its [requestId]). The host
  /// replaces what it holds; a name missing here is gone on the host too.
  Future<void> sendSecrets({
    required Map<String, String> values,
    required int revision,
    String? requestId,
  });

  /// Tears the client down.
  Future<void> dispose();
}

abstract interface class AgentsDocumentsControl {
  Future<void> requestDocuments(String sessionKey, {String? id});
}

/// The shared read state of threads (#117; docs/WIRE_CONTRACT.md). The
/// answers and broadcasts arrive on [AgentsRelayController.inbound] as
/// [AgentsRelayThreadReadState]. An old host ignores all three frames.
abstract interface class AgentsThreadReadsControl {
  /// `thread_reads_get`: the host answers with a full `thread_read_state`.
  Future<void> requestThreadReads();

  /// `thread_read`: [source] is `open` (the user opened the thread) or
  /// `auto` (a visible, focused view rendered the finished run [runId]).
  Future<void> sendThreadRead(
    String sessionKey, {
    String? runId,
    required String source,
  });

  /// `thread_unread`: the user marked the thread unread.
  Future<void> sendThreadUnread(String sessionKey);
}

/// Sends an agent's avatar PNG to the host (`agent_avatar_set`,
/// docs/agents/NOTIFICATIONS.md "Avatar on the host"). The host uses it as
/// the icon of its desktop toast.
abstract interface class AgentsAvatarControl {
  /// [pngBase64] is the base64 of a PNG of at most 128 KB.
  Future<void> setAgentAvatar(String agentId, String pngBase64);
}

/// Asks the host what an agent runs on and what it has spent
/// (docs/WIRE_CONTRACT.md, "Agent status"). Answered with one
/// [AgentsRelayAgentStatus] on `inbound`.
abstract interface class AgentsAgentStatusControl {
  Future<void> requestAgentStatus(String sessionKey);

  /// The host's answers, and the push it sends when a run of that agent
  /// ends. Its own stream, not `inbound`: [AgentsRelayInbound] is sealed and
  /// every exhaustive switch over it would have to grow a case for a frame
  /// that only the control panel reads.
  Stream<AgentsRelayAgentStatus> get agentStatus;
}

/// Hosts that work together (CHAT-177 phase 2, docs/WIRE_CONTRACT.md "Hosts
/// that work together"): what one host can do, and the three app-to-host
/// peer frames. Its own interface, like [AgentsAvatarControl]: test fakes of
/// [AgentsRelayController] need not grow it.
abstract interface class AgentsHostPeersControl {
  /// What this host named in its last `host_route.capabilities`. Empty until
  /// it says, and again after every new socket.
  ValueListenable<Set<String>> get capabilities;

  /// Sends one `host_peer_introduce` / `host_peer_forget` / `host_peer_list`
  /// and returns the host's terminal `host_peer_list`. One request at a
  /// time per host (the answer carries no request id). Throws when the link
  /// is down or no answer came within [timeout].
  Future<Map<String, dynamic>> hostPeerRequest(
    Map<String, dynamic> frame, {
    Duration timeout,
  });
}

/// The "the user sees it" ack (docs/WIRE_CONTRACT.md, `run_ack`;
/// docs/research/AGENT_UX_2026-12-02.md, F1/F2). The host stops a push only
/// for an ack with `visible: true`. Its own interface, like
/// [AgentsAvatarControl]: test fakes of [AgentsRelayController] need not
/// grow it.
abstract interface class AgentsSeenAckControl {
  /// One `run_ack` that names the run, the approval card or the key request
  /// the user sees (or, with [visible] false, only rendered) on this device.
  Future<void> sendSeenAck({
    String? runId,
    String? approvalId,
    String? secretRequestId,
    required bool visible,
  });
}

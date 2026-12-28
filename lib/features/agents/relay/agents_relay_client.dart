/// Agents relay client — the app's transport for a LOCAL run.
///
/// This is the controller (phone/desktop) side of the local relay protocol.
/// It opens one WebSocket to a local host, joins a channel, runs the pairing
/// **joiner** ceremony (§15: joiner = desktop) against the host initiator,
/// then seals/opens Agents frames (§14) over the now-authenticated channel.
///
/// ## Wire protocol (must match the Python host byte for byte)
///
///  * Connect a WebSocket to `ws://<host>:<port>` (default `ws://127.0.0.1:8787`).
///  * First message: `{"type":"join","channel":"<channel_id>","role":"controller"}`.
///    `channel_id` is the part of the pairing code before the **last** `-`.
///  * Pairing envelope:
///    `{"type":"pairing","step":"commit|pubkey|reveal|confirm-d|confirm-c|
///    device-d|device-c","data":{...}}` — `data` is the exact map the Dart
///    pairing state machine produces/consumes. The joiner (this app) sends
///    `pubkey`, `confirm-d` and `device-d`; it consumes `commit`, `reveal`,
///    `confirm-c` and `device-c`.
///  * Sealed frame envelope: `{"type":"frame","frame":"<base64>"}` where the
///    base64 payload is the UTF-8 of [AgentsFrame.toJsonString]
///    ([_frameToWire] / [_frameFromWire]).
///
/// The transport is decoupled from any UI. The WebSocket is injected through a
/// [RelaySocket] seam and a [RelaySocketConnector], so the whole flow is
/// testable against a fake in-Dart executor without a real server.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart' show SimpleKeyPair;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthState;

import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/chat/services/chat_reaction_service.dart';
import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/features/tools/skills/agents_skill.dart';
import 'package:chuk_chat/features/tools/skills/skill_proposal.dart'; // skill proposals
import 'package:chuk_chat/features/agents/roster/agent_appearance.dart'; // CHAT-303
import 'package:chuk_chat/features/agents/pairing/agents_approved_devices.dart';
import 'package:chuk_chat/features/agents/relay/agents_frame.dart';
import 'package:chuk_chat/features/agents/relay/agents_frame_codec.dart';
import 'package:chuk_chat/features/agents/relay/agents_frame_fragments.dart';
import 'package:chuk_chat/features/tools/computer/computer_tool_results.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_reconnect.dart';
import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';
import 'package:chuk_chat/features/agents/relay/agents_resume_trace.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_cost.dart'; // F1: cost
import 'package:chuk_chat/features/agents/thread/agents_thread_modes.dart';
import 'package:chuk_chat/features/agents/services/agents_controller_session.dart';
import 'package:chuk_chat/features/agents/thread/agents_derived_threads.dart';
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart'
    show AgentsCloudRelayAddress;
import 'package:chuk_chat/features/agents/relay/agents_heal_channel.dart';
import 'package:chuk_chat/features/agents/pairing/agents_host_session.dart';
import 'package:chuk_chat/features/agents/pairing/agents_host_update.dart'; // CHAT-263
import 'package:chuk_chat/features/agents/relay/agents_voice_call_frames.dart';
import 'package:chuk_chat/features/agents/services/executor_provisioning.dart';
import 'package:chuk_chat/features/connectors/herenow/herenow_store.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_probe_control.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_service.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_store.dart';
import 'package:chuk_chat/features/authentication/services/session_refresh_scheduler.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/agents/relay/relay_controller.dart';
import 'package:chuk_chat/features/agents/relay/relay_events.dart';
import 'package:chuk_chat/features/agents/relay/relay_socket.dart';

export 'package:chuk_chat/features/agents/relay/relay_controller.dart';
export 'package:chuk_chat/features/agents/relay/relay_events.dart';
export 'package:chuk_chat/features/agents/relay/relay_socket.dart';

/// The real transport. Also an [ExecutorTransport]: [provisionAccount] shapes
/// the payload through [ExecutorProvisioning], which calls back into
/// [sendAuthentication] to seal and send it over this WebSocket.
class AgentsRelayClient
    implements
        AgentsRelayController,
        AgentsSeenAckControl,
        AgentsLinkProbe,
        AgentsLinkRefresh,
        ExecutorTransport,
        AgentsAutomationControl,
        // ── F2: automations + cost totals ──
        AgentsAutomationEditControl,
        // ── end F2 ──
        AgentsDocumentsControl,
        AgentsAvatarControl,
        AgentsThreadReadsControl,
        AgentsAgentStatusControl,
        AgentsHostPeersControl,
        AgentsSkillsControl,
        McpProbeControl,
        AgentsSkillProposalControl, // skill proposals
        AgentsVoiceCallControl {
  AgentsRelayClient({
    required this._deviceId,
    required this._signingKeyPair,
    this._connector = defaultRelaySocketConnector,
    this._flightConnector,
    AgentsApprovedDevices? approvedDevices,
    this._keyVersion = 1,
    this._nowMs,
    this._pairingTimeout = const Duration(seconds: 30),
    this._mcpStore,
    this._hereNowStore,
    this._secretsForwarder,
    this._mailKeyForwarder,
    this.onTrustUpdated,
    this._replaySessions,
    this._sessionSource,
    this._authChanges,
    this._sessionAdopter,
    SessionRefreshScheduler? scheduler,
    this._hostSessionMinter,
  }) : _approvedDevices = approvedDevices ?? AgentsApprovedDevices.empty(),
       _scheduler = scheduler ?? SessionRefreshScheduler.instance;

  final String _deviceId;
  final Future<void> Function(AgentsStoredPairing trust)? onTrustUpdated;
  final SimpleKeyPair _signingKeyPair;
  final RelaySocketConnector _connector;

  /// Opens the socket of a cloud reconnect with the `controller_resume` on
  /// board. Null: [_connector] opens it and the client sends the resume itself.
  final RelayFlightConnector? _flightConnector;
  final AgentsApprovedDevices _approvedDevices;

  /// The user's UI-configured MCP servers. When set, each task frame carries the
  /// non-empty forward payloads (`[{id, name, url, auth, access_token?, oauth?}]`)
  /// so the executor can stand up an authenticated per-session `MCPManager`
  /// (WS-D). Null (or an empty store) leaves `mcp_servers` off the frame, which
  /// keeps an old host happy and costs nothing when the user configured no
  /// connectors.
  final McpStore? _mcpStore;

  /// Where an `mcp_credentials` frame is applied. Swappable in tests so the
  /// frame can be asserted without the app-wide connector store.
  ///
  /// The frame is the return half of the forward payload: the host renews the
  /// OAuth tokens while the app is closed, and a provider that rotates refresh
  /// tokens kills the device's copy in the act. It is state, not something to
  /// render, so it never reaches the inbound stream.
  @visibleForTesting
  static Future<int> Function(Map<String, dynamic> payload) mcpCredentialsSink =
      McpService.applyRotatedCredentials;

  /// Where an `mcp_tools` frame is applied. Same seam as the credentials sink,
  /// for the same reason: the app cannot discover an MCP server's tools itself,
  /// the host reports them, and a test must be able to assert the frame without
  /// the app-wide store.
  static Future<int> Function(Map<String, dynamic> payload) mcpToolsSink =
      McpService.applyToolsFrame;

  /// Where an `agent_permissions` reply goes (docs/WIRE_CONTRACT.md, "Agent
  /// permissions"). `AgentsPermissionsService` sets it; null drops the frame.
  /// A sink like [mcpToolsSink], not a case of the sealed [AgentsRelayInbound]:
  /// only the permissions section reads this frame.
  static void Function(Map<String, dynamic> payload)? agentPermissionsSink;

  /// Where the host's `memory_transfer` answer goes (the reply to a
  /// `memory_import` / `memory_export`, CHAT-267). `SidekickMemoryTransfer`
  /// sets it; null drops the frame.
  static void Function(Map<String, dynamic> payload)? memoryTransferSink;

  /// Where an `agent_appearance` push goes (CHAT-303, docs/WIRE_CONTRACT.md,
  /// "Agent appearance"): into the profile store. A seam for tests.
  @visibleForTesting
  static Future<bool> Function(Map<String, dynamic> payload)
  agentAppearanceSink = applyAgentAppearanceFrame;

  // ── F2: automations + cost totals ──
  /// Where the host's `automation_saved` answer goes (the reply to an
  /// `automation_create` / `automation_update`). `AutomationsSource` sets it;
  /// null drops the frame. A sink like [agentPermissionsSink]: only the
  /// automations source reads it.
  static void Function(Map<String, dynamic> payload)? automationSavedSink;

  /// Sees every `done` frame, so `AutomationsSource` can read
  /// `automation_result` (a fired `on_change` run's verdict) before the
  /// `result` event arrives. Null drops it.
  static void Function(Map<String, dynamic> payload)? automationDoneSink;
  // ── end F2 ──

  // ── own browser ──
  /// Where the host's `user_browser_status` push goes (docs/WIRE_CONTRACT.md,
  /// "Inbound: user_browser_status"). `AgentsPermissionsService` sets it;
  /// null drops the frame. A sink like [agentPermissionsSink]: the status is
  /// host-wide, not a transcript event.
  static void Function(Map<String, dynamic> payload)? userBrowserStatusSink;
  // ── end own browser ──

  // ── dashboard ──
  /// Where the host's `dashboard_state` and `dashboard_error` frames go
  /// (docs/DASHBOARD.md §5). `DashboardController` sets it; null drops them.
  static void Function(Map<String, dynamic> payload)? dashboardSink;
  // ── end dashboard ──

  /// What the paired host said it can do beyond the base contract
  /// (`host_route.capabilities`). Empty until it says; a host from before the
  /// field never does, so a feature gated on it stays off there.
  /// The host capability that says it understands `agent_delete`.
  static const String agentDeleteCapability = 'agent_delete';

  /// The host capability that says it keeps avatars (`agent_avatar_set`).
  static const String agentAvatarCapability = 'agent_avatar';

  /// The host capability that says it shares read records (#117):
  /// `thread_reads_get`, `thread_read`, `thread_unread`. A host without it
  /// refuses them as unknown types, so they are never sent there (CHAT-261).
  static const String threadReadsCapability = 'thread_reads';

  /// `error.code` of a frame the host refused because it does not know its
  /// type. Not a run failure (CHAT-261).
  static const String unsupportedTypeCode = 'unsupported_type';

  /// A `thread_reads_get` asked for before this host's `host_route` said what
  /// it can do. Sent once the route names [threadReadsCapability].
  bool _threadReadsDeferred = false;

  ///
  /// Since CHAT-177 this is the PRIMARY computer's set (the conversation on
  /// screen): a client bound to a secondary link leaves it alone. Every
  /// client keeps its own set in [capabilities], and [capabilitiesByHost]
  /// keeps the last set of every computer by its relay device id.
  static final ValueNotifier<Set<String>> hostCapabilities =
      ValueNotifier<Set<String>>(const <String>{});

  /// The host capability that says it links to other hosts of the account
  /// (`host_peer_*` frames, group members with `host_id`).
  static const String hostPeersCapability = 'host_peers';

  /// The last `host_route.capabilities` of every computer, keyed by its relay
  /// device id (`cw_device`). Kept when a computer goes offline: it is what
  /// it said last, for the group editor.
  static final ValueNotifier<Map<String, Set<String>>> capabilitiesByHost =
      ValueNotifier<Map<String, Set<String>>>(const <String, Set<String>>{});

  /// Test seam: forget every computer's capabilities.
  @visibleForTesting
  static void resetCapabilitiesByHost() =>
      capabilitiesByHost.value = const <String, Set<String>>{};

  final ValueNotifier<Set<String>> _capabilities = ValueNotifier<Set<String>>(
    const <String>{},
  );

  @override
  ValueListenable<Set<String>> get capabilities => _capabilities;

  /// Whether this client is the transport of a secondary link (another
  /// computer than the one on screen). Such a client must not write the
  /// primary's [hostCapabilities].
  bool get _isSecondary =>
      AgentsRelayLinks.instance.isSecondaryController(this);

  /// A new socket: forget what the last host said it can do until this one
  /// says so in its `host_route`.
  void _forgetCapabilities() {
    _capabilities.value = const <String>{};
    if (!_isSecondary && hostCapabilities.value.isNotEmpty) {
      hostCapabilities.value = const <String>{};
    }
  }

  // ── host peers (CHAT-177 phase 2) ──
  Future<void> _hostPeerChain = Future<void>.value();
  Completer<Map<String, dynamic>>? _hostPeerPending;
  String? _hostPeerPendingType;

  @override
  Future<Map<String, dynamic>> hostPeerRequest(
    Map<String, dynamic> frame, {
    Duration timeout = const Duration(seconds: 20),
  }) {
    final Future<Map<String, dynamic>> next = _hostPeerChain.then(
      (_) => _hostPeerOnce(frame, timeout),
    );
    _hostPeerChain = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Map<String, dynamic>> _hostPeerOnce(
    Map<String, dynamic> frame,
    Duration timeout,
  ) async {
    final Completer<Map<String, dynamic>> answer =
        Completer<Map<String, dynamic>>();
    _hostPeerPending = answer;
    final Object? type = frame['type'];
    _hostPeerPendingType = type is String ? type : null;
    try {
      await _sendFramePayload(frame);
      return await answer.future.timeout(timeout);
    } finally {
      if (identical(_hostPeerPending, answer)) {
        _hostPeerPending = null;
        _hostPeerPendingType = null;
      }
    }
  }

  /// The host's `host_peer_list` answer: completes the request in flight. An
  /// answer that names another request (a late one) is dropped.
  void _onHostPeerList(Map<String, dynamic> payload) {
    final Completer<Map<String, dynamic>>? pending = _hostPeerPending;
    if (pending == null || pending.isCompleted) return;
    final Object? request = payload['request'];
    if (request is String &&
        _hostPeerPendingType != null &&
        request != _hostPeerPendingType) {
      return;
    }
    pending.complete(Map<String, dynamic>.of(payload));
  }
  // ── end host peers ──

  /// Seals and sends one host control frame that has no typed method here
  /// (`agent_permissions_get` / `agent_permissions_set`). Throws when not
  /// paired, like every send.
  Future<void> sendControlFrame(Map<String, dynamic> payload) =>
      _sendFramePayload(payload);

  /// The user's here.now publishing setting. When the connector is enabled, each
  /// task frame carries `{enabled, approval}` under `herenow`, so the executor
  /// registers the publish tool and applies the approval policy. Null (or a
  /// disabled store) leaves the key off the frame, so an old host and a user who
  /// never enabled it both keep working, and no publish tool is registered.
  final HereNowStore? _hereNowStore;

  /// Forwards the user's secret set after every provision
  /// (docs/WIRE_CONTRACT.md, "Secrets"): a host that restarted holds what the
  /// device holds. Null (tests, a bare client) forwards nothing; the app
  /// passes `SecretsService.instance.forwardToHost`.
  final Future<void> Function()? _secretsForwarder;

  /// Hands the host the user's mail key after every provision
  /// (docs/AGENT_MAIL.md §6.1), through this client. Null (tests, a bare
  /// client) sends nothing; the app passes
  /// `AgentMailKeyHandover.instance.forwardTo`.
  final Future<void> Function(AgentsRelayClient client)? _mailKeyForwarder;

  /// Supplies the session keys whose transcript must be replayed after a
  /// (re)connect — the threads the caller has no local transcript for. Called
  /// once the channel is paired; the client sends one `replay` per key, at most
  /// once per connection. Null (the default) means the caller drives replay
  /// itself via [requestReplay] and nothing is sent automatically, so an old
  /// caller behaves exactly as before.
  final Iterable<String> Function()? _replaySessions;

  /// Session keys already auto-replayed on the current socket, so a provider that
  /// still lists a thread does not replay it twice. Cleared on each new connect
  /// or reconnect, because a fresh socket is a fresh transcript budget.
  final Set<String> _autoReplayed = <String>{};

  /// Completes once this connection has provisioned the account, or once
  /// [provisionGateTimeout] has passed without one.
  ///
  /// A replay is the first thing a reattaching view asks for, and it used to
  /// arrive before the account token did — the host logs "expected
  /// account_authentication, got 'replay'" and answers a replay it cannot yet
  /// attribute. Holding the replay for the provision costs nothing (it is the
  /// same round trip either way) and puts the two frames in the order the host
  /// documents. The timeout is the escape hatch: a caller that never provisions
  /// (a test, an unauthenticated flow) still gets its transcript.
  Completer<void>? _provisionGate;

  /// How long a replay waits for the account provision before going anyway.
  ///
  /// Settable only so a test that never provisions does not wait the full
  /// ten seconds per frame; the app never changes it.
  @visibleForTesting
  static Duration provisionGateTimeout = const Duration(seconds: 10);
  final int _keyVersion;
  final int Function()? _nowMs;
  final Duration _pairingTimeout;

  /// Token freshness (docs/WIRE_CONTRACT.md, bead cowork-c91). The host must
  /// never run a task on a stale account token, so this client keeps it fresh
  /// on its own, whatever view is mounted:
  ///
  ///  * every Supabase token refresh re-sends `account_authentication` at once
  ///    (also while a task runs — it is a control frame, the host swaps the
  ///    tokens in place);
  ///  * a host `reprovision_request` is answered with a fresh session;
  ///  * a host `account_session_rotated` is adopted and acked.
  ///
  /// [sessionSource] reads/refreshes the account session; null falls back to
  /// the live Supabase session when Supabase is initialised. [authChanges] is
  /// the auth event stream; null falls back to Supabase's. Both are injectable
  /// so a test drives them with no Supabase.
  final AccountSessionSource? _sessionSource;
  final Stream<AuthState>? _authChanges;
  StreamSubscription<AuthState>? _authSub;

  /// Adopts a refresh token the host rotated while no app was attached
  /// (`account_session_rotated`): exchanges it for a live session and makes it
  /// the app's own. Null falls back to Supabase `setSession`. Injectable so a
  /// test can assert the adoption with no Supabase.
  final Future<AccountSession?> Function(String refreshToken)? _sessionAdopter;

  /// [accessToken] is the rotated pair's access token. Handed it, gotrue
  /// restores the pair through `/user`: nothing is spent, and a pair the server
  /// rejects does not cost the app its own session. Without it — or once it has
  /// expired — gotrue falls back to `/token`, and there is the trap
  /// (bead cowork-2n1): gotrue-dart 2.27.1 clears the stored session and fires
  /// `signedOut(sessionExpired)` on ANY non-retryable `/token` failure, even
  /// when the app's own access token is still perfectly good. Adopting the
  /// host's rotated pair could therefore sign the user out of an app that was
  /// working — which is exactly what happened.
  Future<AccountSession?> Function(String)? _effectiveSessionAdopter({
    String? accessToken,
  }) {
    final adopter = _sessionAdopter;
    if (adopter != null) return adopter;
    if (!SupabaseService.isInitialized) return null;
    return (String refreshToken) async {
      final response = await SupabaseService.auth.setSession(
        refreshToken,
        accessToken: (accessToken == null || accessToken.isEmpty)
            ? null
            : accessToken,
      );
      final session = response.session;
      return session == null ? null : AccountSession.fromSupabase(session);
    };
  }

  /// The access token the host was last given, so an unchanged token is not
  /// re-sent and an older one never overwrites a newer one.
  String? _provisionedAccessToken;

  /// Mints a session of the host's own (`POST /v2/agents/host-session`) when
  /// the host asks with `host_session_request`. Null falls back to the real
  /// API when Supabase is initialised. Injectable so a test needs no network.
  final AgentsHostSessionMinter? _hostSessionMinter;

  /// The mint in flight, so two requests in a row cost one API call.
  Future<void>? _hostSessionInFlight;

  /// When a host session was last handed over. The host asks at most every
  /// 30 s; this keeps a burst of asks (a reconnect storm) from minting more.
  DateTime? _hostSessionSentAt;

  /// The shortest gap between two mints for this client.
  static const Duration _hostSessionMinInterval = Duration(seconds: 20);

  /// The app's token-refresh scheduler (bead cowork-2n1). This client tells it
  /// whether the host is attached and lends it [_reattachForScheduler], so a
  /// refresh while the host is away first lets the relay reattach and adopt a
  /// pair the host rotated, instead of spending a token that may be dead.
  final SessionRefreshScheduler _scheduler;

  late final Future<void> Function() _reattachForScheduler = _reattach;

  /// Reconnects with the stored trust (no code) and re-provisions the current
  /// session. No-op while paired, disposed, or never paired.
  Future<void> _reattach() async {
    if (_disposed || _state.value.isPaired) return;
    // A dial already in progress (connecting / pairing): do not race it.
    if (_socket != null) return;
    final trust = _establishedTrust;
    if (trust == null) return;
    await reconnect(hostUrl: trust.hostUrl, pairing: trust);
    final session = _effectiveSessionSource?.current();
    if (session != null && !_disposed) await provisionAccount(session);
  }

  void _publishAttachment(AgentsRelayPhase phase) {
    switch (phase) {
      case AgentsRelayPhase.paired:
        _scheduler.hostAttached = true;
        _scheduler.reconnectHost = _reattachForScheduler;
      case AgentsRelayPhase.closed:
      case AgentsRelayPhase.error:
        // Only a lost host counts as "away"; a first pairing that never
        // succeeded is no pairing at all.
        if (_establishedTrust != null) _scheduler.hostAttached = false;
      case AgentsRelayPhase.idle:
      case AgentsRelayPhase.connecting:
      case AgentsRelayPhase.pairing:
        break;
    }
  }

  AccountSessionSource? get _effectiveSessionSource {
    final source = _sessionSource;
    if (source != null) return source;
    return SupabaseService.isInitialized
        ? const SupabaseAccountSession()
        : null;
  }

  Stream<AuthState>? get _effectiveAuthChanges {
    final stream = _authChanges;
    if (stream != null) return stream;
    return SupabaseService.isInitialized
        ? SupabaseService.auth.onAuthStateChange
        : null;
  }

  final ValueNotifier<AgentsRelayState> _state =
      ValueNotifier<AgentsRelayState>(
        const AgentsRelayState(phase: AgentsRelayPhase.idle),
      );
  final StreamController<AgentsRelayInbound> _inbound =
      StreamController<AgentsRelayInbound>.broadcast();

  RelaySocket? _socket;
  StreamSubscription<dynamic>? _sub;
  AgentsPairing? _pairing;
  AgentsReconnect? _reconnect;
  AgentsControllerSession? _controllerSession;
  AgentsStoredPairing? _establishedTrust;

  /// The authenticated host device, set by BOTH the first pairing and a code-free
  /// reconnect. Reading it off `_pairing` alone was a bug: after a reconnect
  /// there is no pairing session, so provisioning threw "Cannot provision before
  /// pairing completes" and every auto-reconnect died before serving a task.
  String? _peerDeviceId;
  Completer<void>? _pairingDone;

  /// Serialises inbound pairing steps so awaited transitions never overlap.
  Future<void> _pairingQueue = Future<void>.value();

  /// Serialises inbound sealed frames (bead chuk_chat-zhhd). Opening a frame
  /// awaits signature and decryption, and a large frame takes longer than a
  /// small one. Opened side by side, a small frame could commit its sequence
  /// number first, and the replay guard then drops the large frame before it
  /// (a `file`, or a part of one) as replayed. One at a time keeps the order
  /// the host sent.
  Future<void> _frameQueue = Future<void>.value();

  /// Joins the parts of a payload the host split because it was too large for
  /// one relay frame (docs/WIRE_CONTRACT.md, "Fragments").
  final AgentsFragmentAssembler _fragments = AgentsFragmentAssembler();
  AgentsFrameSealer? _sealer;
  AgentsFrameOpener? _opener;
  bool _disposed = false;

  @override
  ValueListenable<AgentsRelayState> get state => _state;

  @override
  Stream<AgentsRelayInbound> get inbound => _inbound.stream;

  final StreamController<AgentsRelayAgentStatus> _agentStatus =
      StreamController<AgentsRelayAgentStatus>.broadcast();

  @override
  Stream<AgentsRelayAgentStatus> get agentStatus => _agentStatus.stream;

  @override
  AgentsStoredPairing? get establishedTrust => _establishedTrust;

  /// The channel id is everything before the last '-' in the pairing code.
  static String channelIdOf(String pairingCode) {
    final dash = pairingCode.lastIndexOf('-');
    if (dash <= 0 || dash >= pairingCode.length - 1) {
      throw const FormatException('Malformed pairing code');
    }
    return pairingCode.substring(0, dash);
  }

  /// [url] without its query. A relay address carries the pairing channel
  /// (key material) or the host's device id in the query, and neither belongs
  /// in a log line.
  static String _logSafe(Uri url) =>
      '${url.scheme}://${url.authority}${url.path}';

  /// First pairing and reconnect need the same clean socket state. The
  /// caller must initialize the handshake before it starts listening.
  Future<RelaySocket> _dial(
    Uri hostUrl, {
    AgentsStoredPairing? trust,
    String? firstFlight,
  }) async {
    _set(const AgentsRelayState(phase: AgentsRelayPhase.connecting));

    final RelaySocket socket;
    try {
      final url = trust == null
          ? hostUrl
          : await _reconnectDialUrl(hostUrl, trust);
      final RelayFlightConnector? flight = _flightConnector;
      socket = flight != null && firstFlight != null
          ? await flight(url, firstFlight)
          : await _connector(url);
    } catch (e) {
      // The socket's own text is for the log; the state says it plainly.
      if (kDebugMode) debugPrint('[agents-relay] dial failed: $e');
      _fail('Could not reach your computer.');
      rethrow;
    }
    if (_disposed) {
      // Disposed while the dial ran (a cloud dial can wait for an offline
      // host): this socket has no owner, so it must not stay open.
      unawaited(socket.close());
      throw StateError('AgentsRelayClient is disposed');
    }
    _socket = socket;
    // A fresh socket is a fresh transcript budget: let auto-replay fire again.
    _autoReplayed.clear();
    // And maybe a different host: forget what the last one said it can do
    // until this one says so in its `host_route`.
    _forgetCapabilities();
    _provisionGate = Completer<void>();
    return socket;
  }

  Completer<void> _listenForPairing(RelaySocket socket) {
    final done = Completer<void>();
    _pairingDone = done;
    _sub = socket.incoming.listen(
      _onData,
      onError: (Object e, StackTrace _) => _failPairing(e),
      onDone: _onSocketDone,
      cancelOnError: false,
    );
    return done;
  }

  void _joinChannel(RelaySocket socket, String channelId) {
    socket.send(
      jsonEncode(<String, dynamic>{
        'type': 'join',
        'channel': channelId,
        'role': 'controller',
      }),
    );
  }

  void _installFrameCodec(
    Uint8List channelKey,
    AgentsApprovedDevices approved,
  ) {
    _sealer = AgentsFrameSealer.withChannelKey(
      channelKey: channelKey,
      keyVersion: _keyVersion,
      deviceId: _deviceId,
      signingKeyPair: _signingKeyPair,
    );
    _opener = AgentsFrameOpener.withChannelKey(
      channelKey: channelKey,
      keyVersion: _keyVersion,
      approvedDevices: approved,
    );
  }

  @override
  Future<void> connect({
    required Uri hostUrl,
    required String pairingCode,
  }) async {
    if (_disposed) throw StateError('AgentsRelayClient is disposed');
    if (_socket != null) throw StateError('Already connected');

    final String channelId;
    _controllerSession = null;
    _reconnect = null;
    try {
      channelId = channelIdOf(pairingCode);
    } on FormatException catch (e) {
      _fail('Invalid pairing code');
      throw StateError(e.message);
    }

    final socket = await _dial(hostUrl);
    if (kDebugMode) {
      debugPrint('[agents-relay] socket connected to ${_logSafe(hostUrl)}');
    }

    // 1. Build the joiner BEFORE listening, so the first inbound envelope
    //    (the host's commit) can never race an unset pairing session.
    _pairing = await AgentsPairing.joiner(
      deviceId: _deviceId,
      deviceKeyPair: _signingKeyPair,
      pairingCode: pairingCode,
      approvedDevices: _approvedDevices,
      nowMs: _nowMs,
    );

    final done = _listenForPairing(socket);

    // 2. Join the channel as the controller. The host initiator drives the
    //    ceremony from here; _handlePairing reacts to each envelope it sends.
    _joinChannel(socket, channelId);
    _set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.pairing,
        detail: 'Pairing with host…',
      ),
    );

    try {
      await done.future.timeout(_pairingTimeout);
    } catch (e) {
      // A ceremony that approved the peer and then failed leaves nothing.
      _pairing?.rollbackPeerApproval();
      _fail(_pairingErrorText(e));
      await _closeSocket();
      rethrow;
    }

    // 3. Paired: repoint the frame codec at the fresh channel key (§14).
    final pairing = _pairing!;
    final channelKey = pairing.channelKey;
    _installFrameCodec(channelKey, pairing.approvedDevices);
    // Capture the trust the caller persists so the next launch reconnects with
    // no code: the host's device key + the established channel key.
    final peerDeviceId = pairing.peerDeviceId;
    _peerDeviceId = peerDeviceId;
    final peerPublicKey = peerDeviceId == null
        ? null
        : pairing.approvedDevices.lookup(peerDeviceId);
    if (peerDeviceId != null && peerPublicKey != null) {
      _establishedTrust = AgentsStoredPairing(
        hostUrl: hostUrl,
        channelId: channelId,
        channelKey: channelKey,
        peerDeviceId: peerDeviceId,
        peerPublicKey: peerPublicKey,
      );
    }
    if (hostUrl.path == '/v2/relay/ws' && _establishedTrust != null) {
      final controller = AgentsControllerSession(
        _deviceId,
        _signingKeyPair,
        _establishedTrust!,
      );
      _controllerSession = controller;
      final resumed = Completer<void>();
      _pairingDone = resumed;
      socket.send(jsonEncode(await controller.resume()));
      try {
        await resumed.future.timeout(_pairingTimeout);
      } catch (error) {
        // The ceremony approved the host, but the host never finished the
        // controller session (it went away). Nothing of this attempt is
        // kept: no approval, no trust to persist.
        pairing.rollbackPeerApproval();
        _establishedTrust = null;
        _controllerSession = null;
        _fail(_pairingErrorText(error));
        await _closeSocket();
        rethrow;
      }
      _installFrameCodec(controller.trafficKey!, pairing.approvedDevices);
    }
    _set(
      AgentsRelayState(
        phase: AgentsRelayPhase.paired,
        sas: pairing.sas,
        peerDeviceId: pairing.peerDeviceId,
        detail: 'Paired',
      ),
    );
    // Now paired: re-hydrate any thread the caller has no local transcript for.
    _maybeAutoReplay();
  }

  @override
  Future<void> reconnect({
    required Uri hostUrl,
    required AgentsStoredPairing pairing,
  }) async {
    if (_disposed) throw StateError('AgentsRelayClient is disposed');
    if (_socket != null) throw StateError('Already connected');

    // The resume needs nothing from the network, so it is made first and can
    // ride with the relay sign-in (CHAT-444). The host still has to answer it
    // with a signed challenge over this nonce before anything else is sent.
    final AgentsControllerSession? controllerSession =
        hostUrl.path == '/v2/relay/ws'
        ? AgentsControllerSession(_deviceId, _signingKeyPair, pairing)
        : null;
    final String? resume = controllerSession == null
        ? null
        : jsonEncode(await controllerSession.resume());

    final socket = await _dial(hostUrl, trust: pairing, firstFlight: resume);
    AgentsResumeTrace.mark('relay client: transport ready, resuming session');
    if (kDebugMode) {
      debugPrint(
        '[agents-relay] reconnecting to ${_logSafe(hostUrl)} (no code)',
      );
    }

    // Build the reconnect joiner BEFORE listening so the host's reconnect-hello
    // can never race an unset session.
    _controllerSession = controllerSession;
    _reconnect = controllerSession != null
        ? null
        : AgentsReconnect.joiner(
            deviceId: _deviceId,
            deviceKeyPair: _signingKeyPair,
            peerDeviceId: pairing.peerDeviceId,
            peerPublicKey: pairing.peerPublicKey,
            channelId: pairing.channelId,
          );

    final done = _listenForPairing(socket);

    if (resume != null) {
      final bool sent =
          socket is RelayFirstFlight &&
          (socket as RelayFirstFlight).firstFlightSent;
      if (!sent) socket.send(resume);
    } else {
      _joinChannel(socket, pairing.channelId);
    }
    _set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.pairing,
        detail: 'Reconnecting…',
      ),
    );

    try {
      await done.future.timeout(_pairingTimeout);
      AgentsResumeTrace.mark('relay client: host session resumed');
    } catch (e) {
      _fail(_pairingErrorText(e));
      await _closeSocket();
      rethrow;
    }

    // Every cloud controller has a fresh traffic key and independent replay
    // guard. The encrypted account pairing is only a recovery capability.
    final trafficKey = _controllerSession?.trafficKey ?? pairing.channelKey;
    final approved = AgentsApprovedDevices.empty()
      ..approve(pairing.peerDeviceId, pairing.peerPublicKey);
    _installFrameCodec(trafficKey, approved);
    _establishedTrust = pairing;
    _peerDeviceId = pairing.peerDeviceId;
    _set(
      AgentsRelayState(
        phase: AgentsRelayPhase.paired,
        peerDeviceId: pairing.peerDeviceId,
        detail: 'Reconnected',
      ),
    );
    // Now reconnected: re-hydrate any thread with no local transcript.
    _maybeAutoReplay();
  }

  @override
  Future<void> provisionAccount(AccountSession session) {
    // Works after a first pairing AND after a code-free reconnect.
    final peerDeviceId = _peerDeviceId;
    if (peerDeviceId == null || !_state.value.isPaired) {
      throw StateError('Cannot provision before pairing completes');
    }
    // Route the token through ExecutorProvisioning, which shapes the payload
    // and calls back into sendAuthentication over this sealed transport.
    _provisionedAccessToken = session.accessToken;
    // From the first provision on, keep the host's token fresh on our own.
    _startAuthWatch();
    final sent = ExecutorProvisioning(
      this,
    ).provision(ExecutorHandle(deviceId: peerDeviceId, label: 'host'), session);
    // Let a waiting replay through either way: a provision that failed is not
    // a reason to leave the user without a transcript.
    // The caller receives `sent`'s error. Consume it on this separate cleanup
    // future too, so a socket closing during login cannot report it unhandled.
    unawaited(sent.whenComplete(_openProvisionGate).catchError((Object _) {}));
    // The secret set rides right behind the token, every time: the host
    // replaces its copy with ours. Best-effort; a failure is retried by the
    // next provision or the next change on the settings page.
    final forward = _secretsForwarder;
    if (forward != null) {
      unawaited(sent.then((_) => forward()).catchError((Object _) {}));
    }
    // The mail key rides behind the token too (docs/AGENT_MAIL.md §6.1):
    // idempotent on the host, so a re-provision may send it again.
    final mailKey = _mailKeyForwarder;
    if (mailKey != null) {
      unawaited(sent.then((_) => mailKey(this)).catchError((Object _) {}));
    }
    return sent;
  }

  // --- token freshness (docs/WIRE_CONTRACT.md, cowork-c91) --------------------

  void _startAuthWatch() {
    if (_authSub != null || _disposed) return;
    final stream = _effectiveAuthChanges;
    if (stream == null) return;
    _authSub = stream.listen(_onAuthChange, onError: (Object _) {});
  }

  void _onAuthChange(AuthState state) {
    final event = state.event;
    if (event != AuthChangeEvent.tokenRefreshed &&
        event != AuthChangeEvent.signedIn) {
      return;
    }
    final session = state.session;
    if (session == null || session.accessToken.isEmpty) return;
    unawaited(_reprovision(AccountSession.fromSupabase(session)));
  }

  /// Send [session] to the host unless it is the token the host already holds.
  /// Best-effort: a send that fails (socket gone) is retried by the next
  /// refresh, the next request, or the next reconnect's provision.
  Future<void> _reprovision(AccountSession session) async {
    if (_disposed || !_state.value.isPaired) return;
    if (session.accessToken == _provisionedAccessToken) return;
    try {
      await provisionAccount(session);
    } catch (_) {
      // Nothing to surface: the host asks again, or the next refresh lands.
    }
  }

  /// The host cannot use its token (expired, or its own refresh failed) and
  /// asks for a fresh one. Refresh first when the token is known to be expired.
  Future<void> _answerReprovisionRequest(Map<String, dynamic> payload) async {
    final source = _effectiveSessionSource;
    if (source == null) return;
    final reason = '${payload['reason'] ?? ''}';
    AccountSession? session;
    if (reason == 'token_expired' || reason == 'refresh_failed') {
      try {
        session = await source.refresh();
      } catch (_) {
        session = null;
      }
    }
    session ??= source.current();
    if (session == null) return;
    // A request is an explicit ask: answer even with the same token, so the
    // host gets a definite frame instead of silence.
    _provisionedAccessToken = null;
    await _reprovision(session);
  }

  /// The host refreshed on its own while no app was attached. Supabase rotates
  /// the refresh token on every refresh, so the app's stored copy is dead: adopt
  /// the host's pair, then ack with an `account_authentication`. Idempotent —
  /// when the app already holds a newer session it keeps its own and still acks,
  /// so the host stops re-sending.
  Future<void> _adoptRotatedSession(Map<String, dynamic> payload) async {
    final refresh = payload['refresh_token'];
    if (refresh is! String || refresh.isEmpty) return;
    final access = payload['access_token'];
    final rotatedExpiresAt = relayWireInt(payload['expires_at']);
    final current = _effectiveSessionSource?.current();
    AccountSession? adopted;
    final appIsNewer =
        current != null &&
        current.expiresAt != null &&
        rotatedExpiresAt != null &&
        current.expiresAt! > rotatedExpiresAt &&
        current.refreshToken != refresh;
    if (appIsNewer) {
      adopted = current;
    } else {
      final adopter = _effectiveSessionAdopter(
        accessToken: access is String ? access : null,
      );
      if (adopter != null) {
        try {
          adopted = await adopter(refresh);
        } catch (_) {
          adopted = null;
        }
      }
      // No adopter, or the exchange failed: the host's pair is still the only
      // live one, so ack with it as-is rather than leave the host waiting.
      adopted ??= AccountSession(
        accessToken: access is String ? access : (current?.accessToken ?? ''),
        refreshToken: refresh,
        userId: current?.userId ?? '',
        expiresAt: rotatedExpiresAt,
      );
    }
    // No token, or no idea whose token it is (no current session and no
    // adopter): stay silent rather than ack with an empty `user_id`, which the
    // host would read as a change of user (docs/WIRE_CONTRACT.md,
    // "account_session_rotated"; review F5).
    if (adopted.accessToken.isEmpty || adopted.userId.isEmpty) return;
    _provisionedAccessToken = null; // the ack must go out even if unchanged
    await _reprovision(adopted);
  }

  /// The host asked for an account session of its own
  /// (`host_session_request`). Mint one through the API with this app's own
  /// session and hand it over. Best-effort: on failure the host keeps what it
  /// has and asks again later, so there is nothing to show the user.
  Future<void> _answerHostSessionRequest() {
    final inFlight = _hostSessionInFlight;
    if (inFlight != null) return inFlight;
    final sentAt = _hostSessionSentAt;
    if (sentAt != null &&
        DateTime.now().difference(sentAt) < _hostSessionMinInterval) {
      return Future<void>.value();
    }
    final future = _mintAndSendHostSession().whenComplete(() {
      _hostSessionInFlight = null;
    });
    _hostSessionInFlight = future;
    return future;
  }

  Future<void> _mintAndSendHostSession() async {
    if (_disposed || !_state.value.isPaired) return;
    final peerDeviceId = _peerDeviceId;
    final source = _effectiveSessionSource;
    final minter = _effectiveHostSessionMinter;
    if (peerDeviceId == null || source == null || minter == null) return;
    AccountSession? session;
    try {
      // Refreshes only when the access token is about to lapse.
      session = await source.refresh();
    } catch (_) {
      session = null;
    }
    session ??= source.current();
    if (session == null || session.accessToken.isEmpty) return;
    AgentsHostSession? grant;
    try {
      grant = await minter(session);
    } catch (_) {
      grant = null;
    }
    if (grant == null || _disposed || !_state.value.isPaired) {
      if (kDebugMode) debugPrint('[agents-relay] host session not minted');
      return;
    }
    try {
      await ExecutorProvisioning(this).provisionHostSession(
        ExecutorHandle(deviceId: peerDeviceId, label: 'host'),
        grant,
      );
      _hostSessionSentAt = DateTime.now();
      if (kDebugMode) debugPrint('[agents-relay] host session handed over');
    } catch (_) {
      // The socket went away; the host asks again on the next connect.
    }
  }

  AgentsHostSessionMinter? get _effectiveHostSessionMinter {
    final minter = _hostSessionMinter;
    if (minter != null) return minter;
    return SupabaseService.isInitialized ? mintAgentsHostSession : null;
  }

  /// The URL a reconnect dials. For the cloud relay it carries the heal
  /// channel of this pairing, so the socket can claim a host that is parked
  /// because its account session died (agents_heal_channel.dart). The marker
  /// is stripped before the socket opens; the relay never sees it in a URL.
  static Future<Uri> _reconnectDialUrl(
    Uri hostUrl,
    AgentsStoredPairing pairing,
  ) async {
    final address = AgentsCloudRelayAddress.tryParse(hostUrl);
    if (address == null ||
        address.pairingChannel != null ||
        address.targetDeviceId == null) {
      return hostUrl;
    }
    try {
      final heal = await deriveAgentsHealChannel(
        pairing.channelKey,
        pairing.channelId,
      );
      return AgentsCloudRelayAddress(
        base: address.base,
        targetDeviceId: address.targetDeviceId,
        healChannel: heal,
      ).toUri();
    } catch (_) {
      return hostUrl;
    }
  }

  @override
  Future<void> sendAuthentication(
    ExecutorHandle target,
    Map<String, dynamic> payload,
  ) => _sendFramePayload(payload);

  @override
  Future<void> sendTask(
    String prompt, {
    String sessionKey = 'default',
    String? modelId,
    String? providerSlug,
    String? reasoningEffort,
    bool debug = false,
    bool regenerate = false,
    String? taskId,
    bool budgetOverride = false, // F1: approvals + cost
    List<String> attachments = const <String>[],
    bool voice = false,
  }) async {
    // Auth first, then the work — the same gate as a replay and an agent list,
    // and for a worse reason. Right after a reconnect this frame could overtake
    // its own `account_authentication`, and a host that is not provisioned for
    // the current controller session used to drop a `task` on the floor: no
    // run, no log, no error frame. The prompt was simply gone.
    await _awaitProvisionGate();
    if (_disposed) return;
    // The user's UI-configured MCP servers, resolved with their live bearers at
    // launch. Empty (or no store) leaves the key off the frame, so an old host
    // and a user with no connectors both keep working unchanged.
    final mcpServers = _mcpStore == null
        ? const <Map<String, dynamic>>[]
        : await _mcpStore.forwardPayloads();
    // The here.now connector setting, when the user enabled it. Null leaves the
    // `herenow` key off the frame, so the executor registers no publish tool.
    final herenow = _hereNowStore == null
        ? null
        : await _hereNowStore.forwardPayload();
    // Plan mode (docs/WIRE_CONTRACT.md, "Plan mode"): the app has no
    // plan-mode button any more. A thread that the host still keeps in plan
    // mode gets `plan: false`, so it falls back to the normal mode; every
    // other task leaves the key off.
    final plan = AgentsThreadModes.instance.planFlagFor(sessionKey);
    // CHAT-288 (docs/REACTIONS.md): the user's reactions on this thread's
    // agent messages since the last task. The agent reads them once, on this
    // turn. None leaves the key off, so an old host sees the old frame.
    final List<Map<String, String>> reactions = ChatReactionService.instance
        .takeFeedback(sessionKey);
    // A new turn: the agent's live reaction belonged to the last one.
    ChatReactionService.instance.setLiveAgentReaction(sessionKey, null);
    await _sendFramePayload(<String, dynamic>{
      'type': 'task',
      'plan': ?plan,
      'prompt': prompt,
      'session_key': sessionKey,
      // The app's id for this send. It rides only when the caller has one, so
      // an old host sees the frame it has always seen.
      if (taskId != null && taskId.isNotEmpty) 'task_id': taskId,
      // Each model field rides along only when the composer set it, so an
      // old host and an unconfigured send both keep the host's own default.
      if (modelId != null && modelId.isNotEmpty) 'model': modelId,
      if (providerSlug != null && providerSlug.isNotEmpty)
        'provider': providerSlug,
      if (reasoningEffort != null && reasoningEffort.isNotEmpty)
        'reasoning_effort': reasoningEffort,
      if (mcpServers.isNotEmpty) 'mcp_servers': mcpServers,
      // Null (disabled connector) drops the key via the null-aware element.
      'herenow': ?herenow,
      // Only a debug send carries the flag, so an old host and a normal send
      // both keep the frame exactly as it was.
      if (debug) 'debug': true,
      // Same rule: a retry says so, everything else leaves the key off.
      if (regenerate) 'regenerate': true,
      // F1: "Run anyway" after a budget refusal, to a host that keeps budgets.
      if (budgetOverride && hostCapabilities.value.contains('cost_budget'))
        'budget_override': true,
      // Files uploaded before the task, by `blob_id`. Only a task with files
      // carries the key, so an old host sees the frame it always saw.
      if (attachments.isNotEmpty)
        'attachments': <Map<String, String>>[
          for (final String blobId in attachments)
            <String, String>{'blob_id': blobId},
        ],
      if (reactions.isNotEmpty) 'reactions': reactions,
      // The host's memory keeps the source as a voice note. An old host
      // ignores the key.
      if (voice) 'voice': true,
    });
  }

  @override
  Future<void> createRoom(
    String roomId,
    String name,
    List<Map<String, String>> members, {
    bool agentToAgent = true,
    Map<String, Object?> settings = const <String, Object?>{},
  }) => _sendFramePayload(<String, dynamic>{
    'type': 'room_create',
    'room_id': roomId,
    'name': name,
    'members': members,
    // Only a room that turned the policy OFF says so, so an old host sees the
    // frame it has always seen.
    if (!agentToAgent) 'agent_to_agent': false,
    ...roomSettingsWire(settings),
  });

  @override
  Future<void> setRoomAgentToAgent(String roomId, bool enabled) =>
      _sendFramePayload(<String, dynamic>{
        'type': 'room_set_agent_to_agent',
        'room_id': roomId,
        'enabled': enabled,
      });

  @override
  Future<void> setRoomSettings(String roomId, Map<String, Object?> settings) =>
      _sendFramePayload(<String, dynamic>{
        'type': 'room_settings',
        'room_id': roomId,
        ...roomSettingsWire(settings),
      });

  /// A host drops roster requests that reach it before account
  /// authentication, leaving the app without names until the next pairing.
  Future<void> _sendAfterProvision(Map<String, dynamic> payload) async {
    await _awaitProvisionGate();
    if (_disposed) return;
    return _sendFramePayload(payload);
  }

  @override
  Future<void> requestRoomList() =>
      _sendAfterProvision(<String, dynamic>{'type': 'room_list_request'});

  @override
  Future<void> stopRoom(String roomId) => _sendFramePayload(<String, dynamic>{
    'type': 'room_stop',
    'room_id': roomId,
  });

  /// The group settings keys the host knows, from [settings]: unknown keys
  /// are dropped, a mode must be one of the four and the instructions are
  /// cut to [_kRoomBulletinMax] characters. A null lead or fallback rides as
  /// null (it clears the member on the host).
  @visibleForTesting
  static Map<String, Object?> roomSettingsWire(Map<String, Object?> settings) {
    final out = <String, Object?>{};
    final responder = settings['responder'];
    if (responder is String &&
        const <String>{
          'everyone',
          'mentions',
          'auto',
          'lead',
        }.contains(responder)) {
      out['responder'] = responder;
    }
    for (final key in const <String>['lead_agent_id', 'fallback_agent_id']) {
      if (!settings.containsKey(key)) continue;
      final v = settings[key];
      out[key] = v is String && v.isNotEmpty ? v : null;
    }
    final bulletin = settings['bulletin'];
    if (bulletin is String) {
      out['bulletin'] = bulletin.length > _kRoomBulletinMax
          ? bulletin.substring(0, _kRoomBulletinMax)
          : bulletin;
    }
    final workdir = settings['workdir'];
    if (workdir is String) out['workdir'] = workdir;
    return out;
  }

  /// The longest `bulletin` the host keeps (WIRE_CONTRACT).
  static const int _kRoomBulletinMax = 12000;

  @override
  Future<void> sendRoomTask(String roomId, String message) =>
      _sendFramePayload(<String, dynamic>{
        'type': 'room_task',
        'room_id': roomId,
        'message': message,
      });

  @override
  Future<void> deleteRoom(String roomId) => _sendFramePayload(<String, dynamic>{
    'type': 'room_delete',
    'room_id': roomId,
  });

  @override
  Future<void> renameRoom(String roomId, String name) => _sendFramePayload(
    <String, dynamic>{'type': 'room_rename', 'room_id': roomId, 'name': name},
  );

  // ── templates ──
  @override
  Future<void> createAgent(
    String agentId,
    String name, {
    Map<String, Object?>? template,
  }) async {
    // Auth first, like [requestAgentList]: an `agent_create` that overtakes
    // the account authentication is dropped by the host, and the agent
    // then exists on this device only (bead chuk_chat-41k1).
    await _awaitProvisionGate();
    if (_disposed) return;
    return _sendFramePayload(<String, dynamic>{
      'type': 'agent_create',
      'agent_id': agentId,
      'name': name,
      // Additive: an older host ignores the key and creates a plain agent.
      if (template != null && template.isNotEmpty) 'template': template,
    });
  }
  // ── end templates ──

  @override
  Future<void> renameAgent(String agentId, String name) =>
      _sendAfterProvision(<String, dynamic>{
        'type': 'agent_rename',
        'agent_id': agentId,
        'name': name,
      });

  @override
  Future<void> setAgentAvatar(String agentId, String pngBase64) =>
      _sendAfterProvision(<String, dynamic>{
        'type': 'agent_avatar_set',
        'agent_id': agentId,
        'png_b64': pngBase64,
      });

  @override
  Future<void> requestAgentList() =>
      _sendAfterProvision(<String, dynamic>{'type': 'agent_list'});

  @override
  Future<void> requestThreadReads() async {
    // Auth first, like [requestAgentList].
    await _awaitProvisionGate();
    if (_disposed) return;
    final Set<String> named = _capabilities.value;
    if (named.isEmpty) {
      // The host has not said what it can do yet (its `host_route` answers
      // `agent_list`): ask once it has, and only if it can (CHAT-261).
      _threadReadsDeferred = true;
      return;
    }
    if (!named.contains(threadReadsCapability)) {
      _logNoThreadReads('thread_reads_get');
      return;
    }
    return _sendFramePayload(<String, dynamic>{'type': 'thread_reads_get'});
  }

  /// Whether this host takes the read-record frames (#117, CHAT-261). An
  /// older host refused them as unknown types, and the app drew the refusal
  /// as the open chat's error.
  bool get _hostTakesThreadReads =>
      _capabilities.value.contains(threadReadsCapability);

  void _logNoThreadReads(String type) {
    if (kDebugMode) {
      debugPrint(
        '[agents-relay] $type not sent: the host does not name '
        '$threadReadsCapability',
      );
    }
  }

  @override
  Future<void> sendThreadRead(
    String sessionKey, {
    String? runId,
    required String source,
  }) async {
    await _awaitProvisionGate();
    if (_disposed) return;
    if (!_hostTakesThreadReads) {
      _logNoThreadReads('thread_read');
      return;
    }
    return _sendFramePayload(<String, dynamic>{
      'type': 'thread_read',
      'session_key': sessionKey,
      if (runId != null && runId.isNotEmpty) 'run_id': runId,
      'source': source,
    });
  }

  @override
  Future<void> sendThreadUnread(String sessionKey) async {
    await _awaitProvisionGate();
    if (_disposed) return;
    if (!_hostTakesThreadReads) {
      _logNoThreadReads('thread_unread');
      return;
    }
    return _sendFramePayload(<String, dynamic>{
      'type': 'thread_unread',
      'session_key': sessionKey,
    });
  }

  @override
  Future<void> addRoomMember(
    String roomId,
    String agentId,
    String handle, {
    String? hostId,
  }) => _sendFramePayload(<String, dynamic>{
    'type': 'room_add_member',
    'room_id': roomId,
    'agent_id': agentId,
    'handle': handle,
    // Only a member of another computer says so: an old host sees the frame
    // it has always seen.
    if (hostId != null && hostId.isNotEmpty) 'host_id': hostId,
  });

  @override
  Future<void> removeRoomMember(String roomId, String agentId) =>
      _sendFramePayload(<String, dynamic>{
        'type': 'room_remove_member',
        'room_id': roomId,
        'agent_id': agentId,
      });

  @override
  Future<void> requestRoomHistory(String roomId) => _sendFramePayload(
    <String, dynamic>{'type': 'room_history_request', 'room_id': roomId},
  );

  @override
  Future<bool> probeLink({
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final RelaySocket? socket = _socket;
    if (_disposed || socket == null || !_state.value.isPaired) return false;
    // A socket that cannot be asked (the local relay of a desktop host) is
    // treated as unknown: the caller then replaces it, as before.
    if (socket is! RelaySocketProbe) return false;
    try {
      return await (socket as RelaySocketProbe).probe(timeout);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> requestStop({String sessionKey = 'default'}) =>
      _sendFramePayload(<String, dynamic>{
        'type': 'stop',
        // The executor matches this against the session key of the run it is
        // working on. A bare `{"type":"stop"}` — what this used to send — named
        // no run at all, so nothing could act on it.
        'session_key': sessionKey,
      });

  /// Let any replay waiting on the account provision proceed. Idempotent.
  void _openProvisionGate() {
    final gate = _provisionGate;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  /// Waits for the account provision of this connection, or for
  /// [provisionGateTimeout] — see [_provisionGate]. Returns at once when
  /// there is no gate or it is already open.
  Future<void> _awaitProvisionGate() async {
    final gate = _provisionGate;
    if (gate == null || gate.isCompleted) return;
    try {
      await gate.future.timeout(provisionGateTimeout);
    } on TimeoutException {
      // Nobody provisioned. Send anyway; that is the old behaviour.
    }
  }

  @override
  Future<void> requestReplay({
    String sessionKey = 'default',
    int afterId = 0,
    int beforeId = 0,
    int limit = 0,
  }) async {
    // Auth first, then replay — see [_provisionGate].
    await _awaitProvisionGate();
    if (_disposed) return;
    // Replay paging (docs/WIRE_CONTRACT.md, Bead cowork-axx): a full replay
    // asks for the newest page only, so a long thread paints at once; the
    // loader then fetches the older pages with `beforeId`. A delta replay
    // (`afterId` > 0) is never paged. An old host ignores both keys.
    final int effectiveLimit = limit > 0
        ? limit
        : (afterId == 0 ? kReplayPageSize : 0);
    return _sendFramePayload(<String, dynamic>{
      'type': 'replay',
      'session_key': sessionKey,
      // A cursor of zero means "the whole history", which is what a frame
      // without the key already means to the executor. Sending it only when
      // it advances keeps a full replay byte-identical to the old frame.
      if (afterId > 0) 'after_id': afterId,
      if (beforeId > 0) 'before_id': beforeId,
      if (effectiveLimit > 0) 'limit': effectiveLimit,
    });
  }

  // ── dashboard ──
  /// Asks the host for the whole dashboard (docs/DASHBOARD.md §5).
  Future<void> sendDashboardGet() =>
      _sendFramePayload(<String, dynamic>{'type': 'dashboard_get'});

  /// Sends one tap on the dashboard. [op] carries `op_id`, `action`, `id` and
  /// the action's arguments; the type is set here.
  Future<void> sendDashboardOp(Map<String, dynamic> op) =>
      _sendFramePayload(<String, dynamic>{...op, 'type': 'dashboard_op'});
  // ── end dashboard ──

  @override
  Future<void> sendRunAck(String runId) =>
      // A sealed control frame, sent the same way as a stop: no running phase,
      // nothing to await — the host just marks the run seen.
      _sendFramePayload(<String, dynamic>{'type': 'run_ack', 'run_id': runId});

  @override
  Future<void> sendSeenAck({
    String? runId,
    String? approvalId,
    String? secretRequestId,
    required bool visible,
  }) => _sendFramePayload(<String, dynamic>{
    'type': 'run_ack',
    'run_id': ?runId,
    'approval_id': ?approvalId,
    'secret_request_id': ?secretRequestId,
    'visible': visible,
    'device_id': _deviceId,
  });

  /// Send one `replay` per session key the provider reports, at most once per
  /// socket. Fire-and-forget: a failed replay must never break the just-paired
  /// channel, so each send swallows its error. A null provider is a no-op, so a
  /// caller that drives replay itself sees no automatic frames.
  void _maybeAutoReplay() {
    final provider = _replaySessions;
    if (provider == null) return;
    for (final key in provider()) {
      if (key.isEmpty || _autoReplayed.contains(key)) continue;
      _autoReplayed.add(key);
      unawaited(requestReplay(sessionKey: key).catchError((Object _) {}));
    }
  }

  @override
  Future<void> startBrowserView({String? sessionKey}) =>
      _sendFramePayload(<String, dynamic>{
        'type': 'browser_start',
        if (sessionKey != null && sessionKey.isNotEmpty)
          'session_key': sessionKey,
      });

  @override
  Future<void> stopBrowserView() =>
      _sendFramePayload(<String, dynamic>{'type': 'browser_stop'});

  @override
  Future<void> sendBrowserData(Uint8List bytes) => _sendFramePayload(
    <String, dynamic>{'type': 'browser_data', 'data': base64.encode(bytes)},
  );

  @override
  Future<void> sendApprovalDecision({
    required String approvalId,
    required bool approved,
    String? scope, // F1: approvals + cost
  }) =>
      // A sealed control frame, sent the same way as a stop: the executor
      // correlates it by `approval_id` and resolves the blocked publish.
      _sendFramePayload(<String, dynamic>{
        'type': 'approval_decision',
        'approval_id': approvalId,
        'approved': approved,
        // F1: only an answer to a card with options says what it covers, so
        // an old host and a takeover see the frame they always saw.
        if (scope != null && scope.isNotEmpty) 'scope': scope,
      });

  @override
  Future<void> sendVoiceCallState({
    required String callId,
    required String state,
  }) =>
      // A sealed control frame like `approval_decision` (docs/WIRE_CONTRACT.md,
      // "The agent calls the user"): no terminal, the host echoes the state.
      _sendFramePayload(
        AgentsVoiceCallFrames.stateFrame(callId: callId, state: state),
      );

  @override
  Future<void> sendAutomationControl({
    required String id,
    required String action,
  }) =>
      // A sealed control frame like a stop (docs/WIRE_CONTRACT.md,
      // "Automations"): no terminal, the host answers with the event.
      _sendFramePayload(<String, dynamic>{
        'type': 'automation_control',
        'id': id,
        'action': action,
      });

  // ── F2: automations + cost totals ──
  @override
  Future<void> sendAutomationCreate(Map<String, dynamic> frame) =>
      // Answered with ONE terminal `automation_saved` (docs/WIRE_CONTRACT.md,
      // "Event triggers"), like an `automation_list`.
      _sendFramePayload(<String, dynamic>{
        ...frame,
        'type': 'automation_create',
      });

  @override
  Future<void> sendAutomationUpdate(Map<String, dynamic> frame) =>
      _sendFramePayload(<String, dynamic>{
        ...frame,
        'type': 'automation_update',
      });
  // ── end F2 ──

  @override
  Future<void> requestAutomationList({String? sessionKey}) =>
      _sendFramePayload(<String, dynamic>{
        'type': 'automation_list',
        if (sessionKey != null && sessionKey.isNotEmpty)
          'session_key': sessionKey,
      });

  @override
  Future<void> sendSkillControl({
    required String name,
    required String action,
  }) =>
      // Answered with a fresh `skills_list` on the same request stream
      // (docs/WIRE_CONTRACT.md, "Skills").
      _sendFramePayload(<String, dynamic>{
        'type': 'skill_control',
        'name': name,
        'action': action,
      });

  @override
  Future<void> requestSkillsList() =>
      _sendFramePayload(<String, dynamic>{'type': 'skills_list'});

  // ── skill proposals ──
  /// How long a decision waits for its `skill_proposal_result`. A host that
  /// predates the frame answers with an `error` that names no proposal, so
  /// the wait is what ends it.
  @visibleForTesting
  static Duration skillProposalDecisionTimeout = const Duration(seconds: 30);

  /// Decisions on the way, by proposal id. A second tap on the same card
  /// shares the first one's answer instead of sending again.
  final Map<String, Completer<AgentsSkillProposalResult>>
  _skillProposalDecisions = <String, Completer<AgentsSkillProposalResult>>{};

  @override
  Future<AgentsSkillProposalResult> sendSkillProposalDecision({
    required String proposalId,
    required bool accept,
    String? name,
    String? description,
    String? body,
  }) async {
    final Completer<AgentsSkillProposalResult>? running =
        _skillProposalDecisions[proposalId];
    if (running != null) return running.future;
    final completer = Completer<AgentsSkillProposalResult>();
    _skillProposalDecisions[proposalId] = completer;
    try {
      // A request like `skills_list`: the host answers on the same request
      // stream with one terminal `skill_proposal_result`.
      await _sendFramePayload(<String, dynamic>{
        'type': 'skill_proposal_decision',
        'proposal_id': proposalId,
        'accept': accept,
        'name': ?name,
        'description': ?description,
        'body': ?body,
      });
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[agents-relay] skill decision not sent: $error');
      }
      _settleSkillProposalDecision(
        AgentsSkillProposalResult.failed(proposalId, 'not_sent'),
      );
      return completer.future;
    }
    return completer.future.timeout(
      skillProposalDecisionTimeout,
      onTimeout: () {
        final result = AgentsSkillProposalResult.failed(
          proposalId,
          'no_answer',
        );
        _settleSkillProposalDecision(result);
        return result;
      },
    );
  }

  void _completeSkillProposalDecision(Map<String, dynamic> payload) {
    final result = AgentsSkillProposalResult.fromPayload(payload);
    if (result == null) return;
    _settleSkillProposalDecision(result);
  }

  void _settleSkillProposalDecision(AgentsSkillProposalResult result) {
    final completer = _skillProposalDecisions.remove(result.proposalId);
    if (completer != null && !completer.isCompleted) completer.complete(result);
  }

  /// Ends every decision still waiting: this client is going away, and its
  /// socket carries no answer any more.
  void _failSkillProposalDecisions() {
    for (final MapEntry<String, Completer<AgentsSkillProposalResult>> entry
        in _skillProposalDecisions.entries.toList()) {
      if (!entry.value.isCompleted) {
        entry.value.complete(
          AgentsSkillProposalResult.failed(entry.key, 'closed'),
        );
      }
    }
    _skillProposalDecisions.clear();
  }
  // ── end skill proposals ──

  @override
  Future<void> probeMcpServers(
    List<Map<String, dynamic>> servers, {
    List<Map<String, String>> signedOut = const <Map<String, String>>[],
  }) =>
      // Answered with one terminal `mcp_tools` frame, like a skills list
      // (docs/WIRE_CONTRACT.md, "mcp_probe").
      _sendFramePayload(<String, dynamic>{
        'type': 'mcp_probe',
        'mcp_servers': servers,
        if (signedOut.isNotEmpty) 'mcp_signed_out': signedOut,
      });

  @override
  Future<void> requestAgentStatus(String sessionKey) =>
      // Answered with one terminal `agent_status` frame, like a skills list
      // (docs/WIRE_CONTRACT.md, "Agent status").
      _sendFramePayload(<String, dynamic>{
        'type': 'agent_status',
        'session_key': sessionKey,
      });

  @override
  Future<void> requestDocuments(String sessionKey, {String? id}) =>
      _sendFramePayload(<String, dynamic>{
        'type': id == null ? 'documents_list' : 'document_read',
        'session_key': sessionKey,
        'id': ?id,
      });

  @override
  Future<void> sendSecrets({
    required Map<String, String> values,
    required int revision,
    String? requestId,
  }) =>
      // The whole set, sealed like every other frame; the host replaces its
      // copy. Never logged: this is the one frame that carries the values.
      _sendFramePayload(<String, dynamic>{
        'type': 'secrets',
        'entries': <Map<String, String>>[
          for (final name in values.keys.toList()..sort())
            <String, String>{'name': name, 'value': values[name]!},
        ],
        'revision': revision,
        if (requestId != null && requestId.isNotEmpty) 'request_id': requestId,
      });

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _failSkillProposalDecisions(); // skill proposals
    if (_controllerSession?.authenticated == true && _state.value.isPaired) {
      try {
        await _sendFramePayload({'type': 'controller_close'});
      } catch (_) {
        // A vanished connection is closed already.
      }
    }
    _disposed = true;
    final Completer<Map<String, dynamic>>? peerAnswer = _hostPeerPending;
    if (peerAnswer != null && !peerAnswer.isCompleted) {
      peerAnswer.completeError(StateError('Link closed'));
    }
    if (identical(_scheduler.reconnectHost, _reattachForScheduler)) {
      // Our hooks, not a successor client's: withdraw them.
      _scheduler.reconnectHost = null;
      _scheduler.hostAttached = null;
    }
    await _authSub?.cancel();
    _authSub = null;
    await _sub?.cancel();
    await _socket?.close();
    _socket = null;
    if (!_inbound.isClosed) await _inbound.close();
    if (!_agentStatus.isClosed) await _agentStatus.close();
    _state.dispose();
    _capabilities.dispose();
  }

  // --- internals -------------------------------------------------------------

  void _onData(dynamic raw) {
    final Map<String, dynamic> env;
    try {
      final decoded = jsonDecode(
        raw is String ? raw : utf8.decode(raw as List<int>),
      );
      if (decoded is! Map<String, dynamic>) return;
      env = decoded;
    } catch (_) {
      return; // A malformed frame from the relay is dropped, never fatal.
    }

    final type = env['type'];
    final controller = _controllerSession;
    if (controller != null) {
      if (type == 'controller_frame') {
        if (controller.authenticated &&
            env['connection'] == controller.connection) {
          _enqueueFrame(env);
        }
      } else if (type == 'controller_challenge' || type == 'controller_ready') {
        _pairingQueue = _pairingQueue
            .then((_) async {
              if (type == 'controller_challenge') {
                final proof = await controller.challenge(env);
                if (proof != null) _socket?.send(jsonEncode(proof));
              } else if (await controller.ready(env)) {
                final done = _pairingDone;
                if (done != null && !done.isCompleted) done.complete();
              }
            })
            .catchError(_failPairing);
      }
      return;
    }
    if (type == 'frame') {
      _enqueueFrame(env);
      return;
    }
    if (type == 'pairing' && !(_state.value.isPaired)) {
      // Serialise pairing steps. The host sends confirm-c and device-c
      // back-to-back; handling them concurrently would run onPeerDeviceKey
      // (device-c) before the awaited onConfirmC (confirm-c) has transitioned
      // the state to `confirmed`, throwing wrongState. Chain each step after
      // the previous one completes.
      _pairingQueue = _pairingQueue
          .then(
            (_) => _reconnect != null
                ? _handleReconnect(env)
                : _handlePairing(env),
          )
          .catchError(_failPairing);
    }
  }

  Future<void> _handleReconnect(Map<String, dynamic> env) async {
    final reconnect = _reconnect;
    if (reconnect == null) return;
    final step = env['step'];
    final data = env['data'];
    if (step is! String || data is! Map) return;
    final msg = data.cast<String, dynamic>();
    if (kDebugMode) debugPrint('[agents-relay] recv reconnect step=$step');

    switch (step) {
      case 'reconnect-hello':
        _sendPairing('reconnect-response', await reconnect.onHello(msg));
      case 'reconnect-confirm':
        await reconnect.onConfirm(msg);
        if (reconnect.authenticated) {
          final done = _pairingDone;
          if (done != null && !done.isCompleted) done.complete();
        }
      default:
        break;
    }
  }

  Future<void> _handlePairing(Map<String, dynamic> env) async {
    final pairing = _pairing;
    if (pairing == null) return;
    final step = env['step'];
    final data = env['data'];
    if (step is! String || data is! Map) return;
    final msg = data.cast<String, dynamic>();
    if (kDebugMode) debugPrint('[agents-relay] recv pairing step=$step');

    switch (step) {
      case 'commit':
        pairing.onCommit(msg);
        _sendPairing('pubkey', pairing.createPubkey());
      case 'reveal':
        _sendPairing('confirm-d', await pairing.onReveal(msg));
      case 'confirm-c':
        await pairing.onConfirmC(msg);
        // Reveal our own device key (device-d). The host reveals device-c.
        _sendPairing('device-d', await pairing.createDeviceKey());
        _maybeCompletePairing();
      case 'device-c':
        await pairing.onPeerDeviceKey(msg);
        _maybeCompletePairing();
      default:
        // Unknown pairing step: ignore rather than abort.
        break;
    }
  }

  void _maybeCompletePairing() {
    if (_pairing?.state == AgentsPairingState.completed) {
      final done = _pairingDone;
      if (done != null && !done.isCompleted) done.complete();
    }
  }

  void _sendPairing(String step, Map<String, dynamic> data) {
    if (kDebugMode) debugPrint('[agents-relay] send pairing step=$step');
    _socket?.send(
      jsonEncode(<String, dynamic>{
        'type': 'pairing',
        'step': step,
        'data': data,
      }),
    );
  }

  void _enqueueFrame(Map<String, dynamic> env) {
    _frameQueue = _frameQueue.then((_) => _handleFrame(env)).catchError((
      Object error,
    ) {
      // One bad frame must never stop the frames after it.
      if (kDebugMode) {
        debugPrint('[agents-relay] frame failed: ${error.runtimeType}');
      }
    });
  }

  Future<void> _handleFrame(Map<String, dynamic> env) async {
    final opener = _opener;
    if (opener == null) return;
    final wire = env['frame'];
    if (wire is! String) return;

    final AgentsFrame frame;
    try {
      frame = _frameFromWire(wire);
    } catch (_) {
      return; // Malformed / not a frame — drop.
    }

    final Uint8List plaintext;
    try {
      plaintext = await opener.open(frame);
    } on AgentsFrameRejectedException {
      return; // Hostile or replayed frame — drop silently, never render.
    }

    final Map<String, dynamic> decoded;
    try {
      final value = jsonDecode(utf8.decode(plaintext));
      if (value is! Map<String, dynamic>) return;
      decoded = value;
    } catch (_) {
      return;
    }
    // A part of a split payload waits for the other parts; the whole payload
    // is dispatched once, as if it had come in one frame.
    final payload = _fragments.add(decoded);
    if (payload == null) return;
    _dispatch(payload);
  }

  void _deliverEvent(Map<String, dynamic> payload) {
    final event = decodeAgentsRelayEvent(payload);
    if (event != null) _inbound.add(event);
  }

  void _dispatch(Map<String, dynamic> payload) {
    if (_inbound.isClosed) return;
    // Agent modes (goal, plan, todo, questions) and the inbox's "waits on
    // you": a store of their own, fed beside the switch below.
    AgentsThreadModes.instance.ingest(payload);
    // Signed host updates (CHAT-263): the primary computer's release.
    if (!_isSecondary) AgentsHostUpdates.instance.ingest(payload);
    switch (payload['type']) {
      case 'host_route':
        final trust = _establishedTrust;
        final value = payload['url'];
        final url = value is String ? Uri.tryParse(value) : null;
        // This is inside a verified host frame, never an API routing hint.
        if (trust != null &&
            url != null &&
            url.scheme == 'wss' &&
            url.path == '/v2/relay/ws' &&
            (url.queryParameters['cw_device']?.isNotEmpty ?? false)) {
          final migrated = AgentsStoredPairing(
            hostUrl: url,
            channelId: trust.channelId,
            channelKey: trust.channelKey,
            peerDeviceId: trust.peerDeviceId,
            peerPublicKey: trust.peerPublicKey,
          );
          _establishedTrust = migrated;
          final sink = onTrustUpdated;
          if (sink != null) unawaited(sink(migrated).catchError((Object _) {}));
        }
        final capabilities = payload['capabilities'];
        if (capabilities is List) {
          final named = <String>{
            for (final Object? c in capabilities)
              if (c is String && c.isNotEmpty) c,
          };
          if (!setEquals(named, _capabilities.value)) {
            _capabilities.value = named;
          }
          if (!_isSecondary && !setEquals(named, hostCapabilities.value)) {
            hostCapabilities.value = named;
          }
          if (_threadReadsDeferred) {
            _threadReadsDeferred = false;
            if (named.contains(threadReadsCapability)) {
              unawaited(
                _sendFramePayload(<String, dynamic>{'type': 'thread_reads_get'})
                    .catchError((Object _) {}),
              );
            } else {
              _logNoThreadReads('thread_reads_get');
            }
          }
          // CHAT-177: every computer's set, by its relay device id.
          final String? hostId =
              url?.queryParameters['cw_device'] ??
              _establishedTrust?.relayDeviceId;
          if (hostId != null &&
              hostId.isNotEmpty &&
              hostId != 'cowork-host' &&
              !setEquals(named, capabilitiesByHost.value[hostId])) {
            capabilitiesByHost.value = <String, Set<String>>{
              ...capabilitiesByHost.value,
              hostId: named,
            };
          }
        }
      case 'host_peer_list':
        _onHostPeerList(payload);
      case 'chat_tool_result':
        // A normal chat's command on this computer (docs/WIRE_CONTRACT.md,
        // "Chat tools"): the waiting ComputerToolClient takes it by call_id.
        ComputerToolResults.add(payload);
      case 'automation':
        // A fire in a chat of its own (`run_session_key`): the inbox lists
        // that chat as a thread of the owning agent.
        AgentsDerivedThreads.instance.ingestAutomation(payload);
        _deliverEvent(payload);
      case 'automation_saved':
        automationSavedSink?.call(payload);
      // Terminal replies to the app's own requests (checkpoints, the login
      // vault, attachment chunks): a service waits on them, nothing renders.
      case 'checkpoints':
      case 'checkpoint_rewound':
      case 'thread_forked':
      case 'login_vault':
      case 'attachment_ack':
      case 'browser_inspected':
      // The Sidekick's topic memory (docs/agents/TOPIC_MEMORY.md).
      case 'memory_topics_result':
      case 'memory_topic_result':
      case 'memory_search_result':
      case 'memory_edit_result':
      case 'memory_versions_result':
      case 'memory_version_result':
      case 'memory_restore_result':
      case 'memory_names_result':
      case 'memory_changed':
        AgentsReplyFrames.instance.add(payload);
      case 'skill_proposal_result':
        _completeSkillProposalDecision(payload);
      case 'agent_status':
        if (!_agentStatus.isClosed) {
          _agentStatus.add(AgentsRelayAgentStatus.fromPayload(payload));
        }
      case 'agent_permissions':
        agentPermissionsSink?.call(payload);
      case 'memory_transfer':
        memoryTransferSink?.call(payload);
      case 'agent_appearance':
        // CHAT-303: the agent changed its own figure or picture.
        unawaited(agentAppearanceSink(payload));
      // ── own browser ──
      case 'user_browser_status':
        userBrowserStatusSink?.call(payload);
      // ── end own browser ──
      // ── dashboard ──
      case 'dashboard_state':
      case 'dashboard_error':
        dashboardSink?.call(payload);
      // ── end dashboard ──
      // The app has no messenger channels (Telegram was removed from the
      // UI): a host that still pushes `agent_channel` is ignored.
      case 'agent_channel':
        break;
      case 'done':
        automationDoneSink?.call(
          payload,
        ); // F2: automations (on_change verdict)
        _deliverEvent(payload);
      // ── F1: approvals + cost ──
      case 'budget_warning':
        // A notice, not a transcript event: [AgentsRelayInbound] is sealed,
        // and the threads read the notices from one place, deduplicated per
        // agent, week and level.
        final warning = AgentsBudgetWarning.fromPayload(payload);
        if (warning != null) AgentsBudgetNotices.instance.add(warning);
      // ── end F1 ──
      case 'reprovision_request':
        // The host wants a fresh account token. Answered here, never surfaced:
        // there is nothing for the user to see or decide.
        unawaited(_answerReprovisionRequest(payload));
      case 'account_session_rotated':
        // The host rotated the session while the app was away: adopt and ack.
        unawaited(_adoptRotatedSession(payload));
      case 'host_session_request':
        // The host wants a session of its own. Answered here, never surfaced.
        unawaited(_answerHostSessionRequest());
      case AgentsVoiceCallFrames.incomingType:
      case AgentsVoiceCallFrames.stateType:
        // The agent calls the user: routed by type, never a run event.
        AgentsVoiceCallFrames.instance.deliver(payload);
      case 'mcp_tools':
        // What the host's connectors answered with. Not surfaced either: the
        // list simply stops claiming a working server has no tools.
        unawaited(mcpToolsSink(payload));
      case 'mcp_credentials':
        // Not rendered and not surfaced: the user did nothing and has nothing
        // to decide. It only has to land in the keychain and the mirror before
        // the next task forwards a refresh token the provider has already
        // killed.
        unawaited(mcpCredentialsSink(payload));
      case 'error' when payload['code'] == unsupportedTypeCode:
        // The host does not know a frame type the app sent (an older host,
        // CHAT-261). It names no thread and ended no run: it is protocol
        // skew, not an error of the chat on screen.
        if (kDebugMode) {
          debugPrint(
            '[agents-relay] host refused frame type '
            '${payload['request_type']}: unsupported',
          );
        }
      default:
        _deliverEvent(payload);
    }
  }

  // Outbound frames are strictly FIFO. `seal` takes its `seq` synchronously
  // but the send happens after an await, so two in-flight sends could reach
  // the wire out of order; the opener enforces strictly increasing seq and
  // would reject the loser (for browser_data that is a hole in the RFB stream
  // and the executor tears the view down). Chaining every send through one
  // future keeps seal+send in call order. A failed send does not poison the
  // chain; its caller still sees the error.
  Future<void> _sendChain = Future<void>.value();

  Future<void> _sendFramePayload(Map<String, dynamic> payload) {
    final next = _sendChain.then((_) => _sendFramePayloadNow(payload));
    _sendChain = next.catchError((Object _) {});
    return next;
  }

  /// Test seam: awaited before each seal so a test can delay or fail one send
  /// and prove the FIFO chain. Null in production.
  @visibleForTesting
  static Future<void> Function(Map<String, dynamic> payload)? debugBeforeSeal;

  Future<void> _sendFramePayloadNow(Map<String, dynamic> payload) async {
    final sealer = _sealer;
    final socket = _socket;
    if (sealer == null || socket == null || !_state.value.isPaired) {
      throw StateError('Not paired');
    }
    final hook = debugBeforeSeal;
    if (hook != null) {
      await hook(payload);
    }
    final frame = await sealer.seal(utf8.encode(jsonEncode(payload)));
    socket.send(
      jsonEncode(<String, dynamic>{
        'type': _controllerSession == null ? 'frame' : 'controller_frame',
        'frame': _frameToWire(frame),
      }),
    );
  }

  void _onSocketDone() {
    if (kDebugMode) {
      debugPrint(
        '[agents-relay] socket closed (paired=${_state.value.isPaired})',
      );
    }
    // The socket is gone: let go of it, or `reconnect` keeps refusing with
    // "Already connected" and the scheduler's `reconnectHost` hook (bead
    // cowork-2n1) can never re-attach after a host drop (review F4).
    unawaited(_sub?.cancel());
    _sub = null;
    _socket = null;
    // Parts from this socket can never complete: the host sends the parts of
    // one payload together, and a new link starts new payloads.
    _fragments.clear();
    final done = _pairingDone;
    if (done != null && !done.isCompleted) {
      done.completeError(
        StateError('Host closed the connection during pairing'),
      );
      return;
    }
    if (_state.value.isPaired) {
      _set(
        const AgentsRelayState(
          phase: AgentsRelayPhase.closed,
          detail: 'Disconnected',
        ),
      );
    }
  }

  @override
  Future<void> refreshLink() async {
    final socket = _socket;
    if (_disposed || socket == null || !_state.value.isPaired) return;
    // The same path a socket the relay closed takes: the state goes to
    // `closed` and the normal reconnect dials again with a new handshake.
    _onSocketDone();
    try {
      await socket.close();
    } catch (_) {
      // A socket that is gone already is closed.
    }
  }

  void _failPairing(Object error) {
    if (kDebugMode) debugPrint('[agents-relay] PAIRING FAILED: $error');
    final done = _pairingDone;
    if (done != null && !done.isCompleted) done.completeError(error);
  }

  void _fail(String detail) {
    _set(AgentsRelayState(phase: AgentsRelayPhase.error, detail: detail));
  }

  Future<void> _closeSocket() async {
    await _sub?.cancel();
    _sub = null;
    await _socket?.close();
    _socket = null;
  }

  void _set(AgentsRelayState next) {
    if (_disposed) return;
    _state.value = next;
    _publishAttachment(next.phase);
  }

  /// The state's detail after a failed pairing: plain words only. The
  /// rejection's name goes to the debug log.
  static String _pairingErrorText(Object error) {
    if (kDebugMode) debugPrint('[agents-relay] pairing error: $error');
    if (error is TimeoutException) {
      return 'Your computer did not answer in time. Pair again.';
    }
    if (error is AgentsPairingException) return error.userMessage;
    return 'The pairing did not finish. Pair again.';
  }

  /// A sealed frame as it rides the relay: base64 of the frame's JSON text.
  static String _frameToWire(AgentsFrame frame) =>
      base64.encode(utf8.encode(frame.toJsonString()));

  static AgentsFrame _frameFromWire(String wire) =>
      AgentsFrame.fromJsonString(utf8.decode(base64.decode(wire)));
}

import 'dart:async';
import 'dart:convert';

import 'package:chuk_chat/services/settings/mobile_chat_preferences.dart';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import 'package:chuk_chat/widgets/agent_thread_accent.dart';

import 'package:chuk_chat/ui/expressive/icon_map.dart';

import 'package:chuk_chat/models/agents_agent.dart';
import 'package:chuk_chat/models/app_shell_config.dart';
import 'package:chuk_chat/platform_config.dart';
import 'package:chuk_chat/platform_specific/chat/chat_ui_desktop.dart';
import 'package:chuk_chat/platform_specific/chat/chat_ui_mobile.dart';
import 'package:chuk_chat/platform_specific/mobile/mobile_layout.dart';
import 'package:chuk_chat/services/account_session.dart';
import 'package:chuk_chat/services/app_theme_service.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/storage/chat_origin.dart';
import 'package:chuk_chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/services/streaming_manager.dart';
import 'package:chuk_chat/services/agents/agent_file_saver.dart';
import 'package:chuk_chat/services/agents/agent_profile_store.dart';
import 'package:chuk_chat/services/agents/chat_debug_export.dart';
import 'package:chuk_chat/pages/agents_login_vault_page.dart'
    show showLoginVaultSheet;
import 'package:chuk_chat/pages/agents_pairing_page.dart';
import 'package:chuk_chat/services/agents/agents_cloud_relay.dart';
import 'package:chuk_chat/services/agents/agents_invite_pairing.dart';
import 'package:chuk_chat/services/agents/agents_login_vault.dart';
import 'package:chuk_chat/services/agents/agents_pairing_uri.dart';
import 'package:chuk_chat/services/agents/agents_pairing_store.dart';
import 'package:chuk_chat/services/agents/agents_relay_client.dart';
import 'package:chuk_chat/services/agents/agents_host_links.dart';
import 'package:chuk_chat/services/agents/agents_relay_link.dart';
import 'package:chuk_chat/services/agents/agents_replay_loader.dart';
import 'package:chuk_chat/services/agents/agents_resume_trace.dart';
import 'package:chuk_chat/services/agents/agents_task_outbox.dart';
import 'package:chuk_chat/services/agents/agents_outbox_flusher.dart';
import 'package:chuk_chat/services/agents/agents_chat_transport.dart';
import 'package:chuk_chat/services/mcp/mcp_service.dart';
import 'package:chuk_chat/services/agents/agents_run_ledger.dart';
import 'package:chuk_chat/services/agents/agents_run_cost.dart'; // F1
import 'package:chuk_chat/services/agents/agents_thread_composer.dart'; // F1
import 'package:chuk_chat/services/agents/agents_command_prefix.dart';
import 'package:chuk_chat/services/agents/agents_thread_modes.dart';
import 'package:chuk_chat/widgets/agents_mode_bar.dart';
import 'package:chuk_chat/widgets/agents_plan_review_card.dart';
import 'package:chuk_chat/widgets/agents_question_card.dart';
import 'package:chuk_chat/l10n/app_localizations.dart'; // F1
import 'package:chuk_chat/services/agents/agents_shell_status.dart';
import 'package:chuk_chat/services/notifications/agents_notifications.dart';
import 'package:chuk_chat/services/offline_retry_manager.dart';
import 'package:chuk_chat/services/secrets/secrets_service.dart';
import 'package:chuk_chat/services/settings/verbose_service.dart';
import 'package:chuk_chat/services/automations/automations_source.dart';
import 'package:chuk_chat/services/automations/agents_automation.dart';
import 'package:chuk_chat/widgets/ask_user_card.dart';
import 'package:chuk_chat/widgets/automation_card.dart';
import 'package:chuk_chat/widgets/chat_documents_panel.dart';
import 'package:chuk_chat/widgets/agents_thread_header.dart';
import 'package:chuk_chat/widgets/agents_checkpoints_sheet.dart'; // checkpoints
import 'package:chuk_chat/widgets/agents_save_login_offer.dart';
import 'package:chuk_chat/widgets/agents_takeover_card.dart';
import 'package:chuk_chat/widgets/agents_action_approval_card.dart'; // F1
import 'package:chuk_chat/widgets/agents_attachment_chips.dart';
// ── skill proposals ──
import 'package:chuk_chat/services/skills/skill_proposals_source.dart';
import 'package:chuk_chat/widgets/agents_skill_proposal_card.dart';
// ── end skill proposals ──
import 'package:chuk_chat/widgets/agents_budget_notice.dart'; // F1
import 'package:chuk_chat/widgets/agent_control_panel.dart' // F1
    show WeeklyBudgetField;
import 'package:chuk_chat/services/agents/agents_permissions_service.dart'; // F1
import 'package:chuk_chat/services/agents/agents_approval_grants.dart';
import 'package:chuk_chat/services/agents/agents_draft_history.dart';
import 'package:chuk_chat/widgets/agents_user_browser.dart'; // own browser
import 'package:chuk_chat/widgets/app_notification.dart';
import 'package:chuk_chat/widgets/browser_view_page.dart';

/// Room a desktop thread keeps above its first message for the header that
/// floats over it: the whole band, fade included, so the first message
/// starts fully clear of it. The list still scrolls up behind the band.
const double kAgentsThreadHeaderInset = AgentsThreadHeader.height;

/// The Agents chat surface: the imported chuk_chat chat screen, wired to the
/// agent running on the user's own host.
///
/// This widget owns two halves that never mix:
///
///  * **The transport.** Building the [AgentsRelayController], the pairing /
///    connect bar, auto-reconnect with a watchdog, provisioning the account
///    token, and asking the host to replay the thread. None of that is on
///    screen once the socket is up: the connection is not the user's job.
///  * **The window.** Once paired the body IS `ChukChatUIDesktop` /
///    `ChukChatUIMobile` — chuk_chat's renderer, imported verbatim. It reads
///    the thread out of [ChatStorageService] (the local instant-paint cache
///    the replay loader fills) and sends through
///    `WebSocketChatService.sendStreamingChat`, which is Agents's relay
///    adapter. Nothing about the chat is drawn here.
///
/// One view serves many threads. [threadKey] is the executor's `session_key`
/// AND the imported screen's `selectedChatId` — one id, so a send, a replay and
/// a cache row all name the same thing.
///
/// All transport lives behind [AgentsRelayController], so the UI is the same
/// whether it drives a real socket or a fake in a widget test.
/// `--dart-define=AGENTS_DEV_HOST=ws://127.0.0.1:8787` turns the manual
/// host and pairing-code fields on for a local developer run. Empty (every
/// normal build) keeps them out of the app.
const String kAgentsDevHostUrl = String.fromEnvironment('AGENTS_DEV_HOST');

/// What an Agents transcript shows, the same on the phone and the desktop
/// (CHAT-287): the work rows with the debug view ([verbose]) or the
/// reader's "Show activity" switch, the thinking with the debug view or
/// "Show thinking". The agent's own machinery (a skill list, a loaded
/// skill) is not in here: it shows only in the debug view
/// (`agentsShowsContextRow`).
({bool showToolCalls, bool showThinking}) agentsTranscriptFlags({
  required bool verbose,
  required MobileChatPreferences preferences,
}) => (
  showToolCalls: verbose || preferences.showActivity,
  showThinking: verbose || preferences.showThinking,
);

class AgentsThreadView extends StatefulWidget {
  const AgentsThreadView({
    super.key,
    required this.controllerBuilder,
    required this.sessionSource,
    this.pairingStore,
    this.hostId,
    this.devHostUrl = kAgentsDevHostUrl,
    this.threadKey = 'default',
    this.fileSaver = const DownloadsAgentFileSaver(),
    this.onRunStateChanged,
    this.onActivity,
    this.onPaired,
    this.onController,
    this.onOpenModelScreen,
    this.shellConfig,
    this.title,
    this.onOpenAgentScreen,
    this.agent,
    this.onOpenAgent,
    this.profiles,
    this.menuActions = const <AgentsThreadAction>[],
    this.onTogglePanel,
    this.panelOpen = false,
    this.topInset = 0,
    this.phoneLayout = false,
    this.linkReport,
    this.emptyState,
    this.openBrowserView,
    this.unreadSince,
    this.onUnreadSeen,
  });

  /// When the reader last had this thread open, before this visit; the chat
  /// offers a jump to the first message written after it (bead
  /// chuk_chat-f5wd). Null: nothing was new.
  final DateTime? unreadSince;

  /// The first new message was on screen.
  final VoidCallback? onUnreadSeen;

  /// Opens the live browser view for a takeover card. Null opens
  /// [BrowserViewPage]; tests pass a fake so no VNC bridge starts.
  final Future<void> Function(
    BuildContext context,
    AgentsRelayController controller,
    String sessionKey,
  )?
  openBrowserView;

  /// Builds the transport controller. Async because a real client generates a
  /// device signing key first. Widget tests return a fake synchronously. Called
  /// again to get a fresh controller after a disconnect.
  final Future<AgentsRelayController> Function() controllerBuilder;

  /// Supplies the account session that gets provisioned once paired.
  final AccountSessionSource sessionSource;

  /// Called with the live transport controller whenever it is built or rebuilt,
  /// so a parent (the shell) can share the one socket — e.g. to feed a room
  /// thread the same inbound stream. The parent must not dispose it; this view
  /// owns its lifecycle.
  final void Function(AgentsRelayController controller)? onController;

  /// Persistent trust store. When provided and a pairing is stored, the view
  /// auto-reconnects with no code and offers a separate "Forget" action. When
  /// null the view has no persistence: it always shows the code connect form
  /// (the legacy behaviour, used by widget tests that inject a fake controller).
  final AgentsPairingStore? pairingStore;

  /// The computer this view talks to (CHAT-177): the host id of the open
  /// agent's computer (`AgentsStoredPairing.hostId`). Null takes the
  /// computer used last. A change moves the view's link to that computer:
  /// it takes the computer's open socket from [AgentsHostLinks] when there is
  /// one, and hands its old socket back for the computer it leaves.
  final String? hostId;

  /// A developer's escape hatch, never the product path: with a non-empty
  /// value the connect bar also shows a host address and a pairing-code field
  /// for a same-machine host. Defaults to the `AGENTS_DEV_HOST` dart-define,
  /// which no release build sets, so users see no address, port or code
  /// field — pairing is the QR code, restored from the cloud after sign-in.
  final String devHostUrl;

  /// The executor-side session this view talks to (§4: many threads per agent),
  /// and the imported screen's chat id.
  final String threadKey;

  /// Where a file card writes when the user saves.
  ///
  /// Kept for API compatibility with the callers. A relayed file now lands in
  /// the local blob store and renders as the imported `sandboxArtifact` card,
  /// which has its own download action, so nothing in this view reads it.
  final AgentFileSaver fileSaver;

  /// Reports whether a run is in flight, and for which thread, so the roster can
  /// show "working" against the right agent. Driven off [AgentsRunLedger].
  final void Function(String threadKey, bool running)? onRunStateChanged;

  /// Reports that something happened in [threadKey], for "last active".
  final void Function(String threadKey, DateTime when)? onActivity;

  /// Reports the host device id the moment the transport is paired, so the
  /// roster can list the agent that really runs over there.
  final void Function(String peerDeviceId)? onPaired;

  /// Opens the full model catalogue — the composer's "More models" row calls
  /// it. Wired by the shell to the settings Model page.
  final VoidCallback? onOpenModelScreen;

  /// chuk_chat's shell config, handed down from the shell (bead cowork-8y2).
  /// The imported screen reads its display flags from it; null (a widget
  /// test) falls back to the verbose toggle.
  final AppShellConfig? shellConfig;

  /// The agent this thread belongs to, handed to the desktop chat screen.
  /// Null before one is selected.
  final String? title;

  /// Opens the live view of the agent's screen. Null parks the target.
  final VoidCallback? onOpenAgentScreen;

  /// The agent this thread belongs to: its face, name and status sit at
  /// the left of the desktop header. Null before one is selected.
  final AgentsAgent? agent;

  /// Tap on the agent in the desktop header: the shell's details pane.
  final VoidCallback? onOpenAgent;

  /// The agent faces' store, handed to the desktop header's pill.
  final AgentProfileStore? profiles;

  /// The desktop header's "…" menu: the actions the SHELL owns (details,
  /// copy full chat, profile, rename). Documents, Call and Screen are the
  /// header's own chips.
  final List<AgentsThreadAction> menuActions;

  /// The desktop shell's details sidebar. When set, the header shows one
  /// sidebar chip on the right instead of Documents, Screen and "…", and the
  /// routines leave the top of the thread: the sidebar lists them.
  final VoidCallback? onTogglePanel;

  /// Whether that sidebar is open.
  final bool panelOpen;

  /// On a phone: the height of the floating chrome over the chat. The chat
  /// reserves it inside its scroll view, so the messages pass under the chips.
  final double topInset;

  /// Force chuk's phone screen. The mobile shell sets it below the phone
  /// breakpoint on every platform, so a narrow desktop window renders the
  /// phone layout too — that is how the layout is checked on Linux.
  final bool phoneLayout;

  /// Where this view publishes what it knows about the link: not read yet, no
  /// pairing, connecting, offline, connected. The shell turns it into the
  /// status it shows while there is no conversation (agents_shell_status.dart).
  /// Written after the frame, never during a build.
  final ValueNotifier<AgentsLinkReport>? linkReport;

  /// Shown in place of the chat while no thread is selected ([threadKey] is
  /// empty). The shell builds it from the link status; it carries the "Add
  /// your computer" and Reconnect actions, so the bottom connect bar stands
  /// down while it is on screen. Null keeps the old empty area.
  final Widget? emptyState;

  @override
  State<AgentsThreadView> createState() => AgentsThreadViewState();
}

class AgentsThreadViewState extends State<AgentsThreadView>
    with WidgetsBindingObserver {
  bool _wasBackgrounded = false;

  /// Armed by a resume that KEPT its socket: fires when the host has not
  /// answered the post-resume replay in [resumeHostAnswerTimeout]. See
  /// [_awaitHostAfterResume].
  Timer? _resumeHostTimer;

  /// The controller [_resumeHostTimer] watches. A timer that outlives a
  /// controller swap must not tear down the new one.
  AgentsRelayController? _resumeHostController;
  bool _rebuildingForResume = false;
  late final TextEditingController _hostController;
  final TextEditingController _codeController = TextEditingController();

  AgentsRelayController? _controller;
  StreamSubscription<AgentsRelayInbound>? _inboundSub;

  /// What a send of this thread could not do (images left out).
  StreamSubscription<AgentsSendNotice>? _sendNoticeSub;

  final AgentsRelayLink _link = AgentsRelayLink.instance;
  final AgentsRunLedger _ledger = AgentsRunLedger.instance;
  final AgentsReplayLoader _loader = AgentsReplayLoader.instance;

  /// Mirrors [VerboseService.instance]: the single source of truth for the two
  /// views (§"quiet by default, full log on demand"). It drives the imported
  /// screen's `showToolCalls` / `showTps`, so turning the toggle on or off in
  /// Settings reflows the transcript live, and it rides each task as
  /// `debug: true` so the executor echoes the raw model context.
  ///
  /// The thinking block is part of verbose too: the quiet view shows only
  /// the answer (owner, 2026-12-07), whatever chuk_chat's own "show
  /// reasoning" setting says. The thoughts stay in the debug UI
  /// (`agents-host debug`).
  bool _verbose = false;

  /// The replay revision this view has painted for [AgentsThreadView.threadKey].
  /// The imported screen reads its rows once, in `initState`, so a replay that
  /// rewrites the cache under it has to remount it — the revision is the key.
  int _revision = 0;

  /// Extra turns of the same key, for rows that arrive from the CACHE rather
  /// than from a replay. Only a completed replay moves the loader's revision,
  /// so a screen that mounted on a cache miss — the SQLite read landed a beat
  /// after the mount, which is the whole cold-start case — would keep its
  /// empty transcript for the rest of the session (bead cowork-91pn).
  int _cacheRevision = 0;

  /// The chat screen's identity. It moves ONLY when the screen has to read
  /// its rows again for the thread it already shows — a replay that rewrote
  /// the cache ([_revision]) or rows that arrived after an empty mount
  /// ([_cacheRevision]). A thread switch does not move it: the screen stays
  /// mounted and loads the new thread through its own `selectedChatId`
  /// update, the way chuk_chat switches chats. Rebuilding the whole screen on
  /// every switch (element tree, render tree, semantics) was the biggest
  /// frame of an agent switch.
  int _screenGeneration = 0;

  /// Watches the chat store for the late arrival described above.
  StreamSubscription<String?>? _storeSub;

  /// Whether this thread already had rows in memory when the screen mounted.
  /// True means the screen is showing a transcript, and a later cache write is
  /// then the app's OWN write (a send, a live turn) — never a reason to remount
  /// and throw away what the reader is looking at or typing.
  bool _mountedWithRows = false;

  /// The loader revision the screen was mounted at for this thread. A thread
  /// opened by a switch mounts at whatever revision an earlier replay left,
  /// not at 0, so "no revision painted yet" is "still at this one".
  int _revisionAtMount = 0;

  /// A here.now publish waiting on the user. The run is BLOCKED on the executor
  /// until it is answered, so it is a standing card, not a fleeting prompt.
  AgentsRelayApprovalRequest? _approval;
  bool? _approvalDecision;

  /// A browser takeover (an [_approval] with action `browser_takeover`): the
  /// user opened the live view at least once for it, so the card also offers
  /// "Done".
  bool _takeoverVisited = false;

  /// The takeover is answered and the card says the agent continues. It
  /// goes away with the run's next frame, or when the run ends.
  bool _takeoverContinuing = false;

  /// CHAT-197: the site of a login takeover the user just finished, offered
  /// for the login vault ("Save login for <site>") until saved or dismissed.
  String? _saveLoginOrigin;

  // ── F1: approvals + cost ──
  /// The option the user picked on a per-action approval card ([_approval]
  /// with `options`). The card then says what the answer covered until the
  /// run moves on.
  String? _approvalScope;

  /// The draft the open approval revises, if any (bead chuk_chat-gkt9).
  AgentsDraft? _approvalPreviousDraft;

  /// The host refused this thread's last task: the agent's weekly budget
  /// is used up. The notice stays at the end of the thread until the next
  /// task or a thread switch.
  ({String message, String? prompt})? _budgetRefusal;
  // ── end F1 ──

  // ── own browser ──
  /// Which browser this thread's agent drives, from its last `run_state`
  /// (`browser_target`): `user_browser`, `sandbox`, or null before a host
  /// said (or an old host). Reset on a thread switch.
  String? _browserTarget;

  /// The host's status of the user's browser lives here (host-wide, with
  /// the `user_browser_status` push). Captured once, so dispose removes the
  /// listener from the same instance it was added to.
  late final AgentsPermissionsService _userBrowserService;

  /// A `get` for the user-browser status went out for this thread.
  bool _askedUserBrowser = false;
  // ── end own browser ──

  /// Guards against opening the browser view twice from one card.
  bool _browserViewOpen = false;

  /// This thread's schedules and watchers (docs/WIRE_CONTRACT.md,
  /// "Automations"), drawn as a strip above the chat while any is active or
  /// paused. The source folds live and replayed events; this view only reads.
  final AutomationsSource _automations = AutomationsSource.instance;
  // ── skill proposals ──
  final SkillProposalsSource _skillProposals = SkillProposalsSource.instance;

  void _onSkillProposalsChanged() {
    if (mounted) setState(() {});
  }

  // ── end skill proposals ──
  bool _automationsCollapsed = true;

  /// A `request_secrets` waiting on the user (docs/WIRE_CONTRACT.md,
  /// "Secrets"). The run is BLOCKED on the executor until a `secrets` frame
  /// with this request id goes back, so it is a standing card too. One field
  /// per name; the values leave this view only through [SecretsService].
  AgentsRelaySecretRequest? _secretRequest;
  final Map<String, TextEditingController> _secretFields =
      <String, TextEditingController>{};
  bool _secretsBusy = false;

  /// Run ids already acknowledged, so a rebuild cannot ack the same run twice.
  final Set<String> _ackedRuns = <String>{};

  /// F1/F2 (docs/research/AGENT_UX_2026-12-02.md): a finished run, an
  /// approval card or a key request this view rendered while the user did
  /// not see it. The host pushes after 15 s unless a `run_ack` with
  /// `visible: true` comes; if the user looks within that time, it is sent
  /// then. Key = `run:<id>`, `approval:<id>` or `secret:<id>`.
  final Map<
    String,
    ({String? run, String? approval, String? secret, int ticks})
  >
  _unseen =
      <String, ({String? run, String? approval, String? secret, int ticks})>{};
  final Set<String> _seenSent = <String>{};
  Timer? _seenTimer;

  String? _localError;
  bool _busy = false;

  /// Whether the local chat cache has been read once.
  ///
  /// The imported chat screen looks its thread up in [ChatStorageService]'s
  /// in-memory map the moment it mounts. When the map has not been filled yet
  /// the lookup misses, and the screen does not wait — it treats the miss as
  /// "new chat", clears its messages and drops the id (`_activeChatId = null`),
  /// so nothing ever loads it again. That is the history that flashes up and
  /// then stays gone (bead cowork-8yb): the mount raced `loadFromCache`.
  ///
  /// So the chat area waits for this one read before it mounts the screen. It
  /// is metadata only and it is local, so the wait is a frame or two.
  bool _cacheReady = false;
  final _startupState = ValueNotifier<AgentsRelayState>(
    const AgentsRelayState(phase: AgentsRelayPhase.connecting),
  );

  /// The persisted trust, loaded once at startup. Non-null means "already
  /// paired": auto-reconnect, hide the code form, offer Forget.
  AgentsStoredPairing? _storedPairing;

  /// Whether the stored pairing has been read. Before that the link is
  /// "starting", not "unpaired": a paired device must not flash the call to
  /// add a computer on every launch.
  bool _pairingLoaded = false;

  /// The last report handed to [AgentsThreadView.linkReport], and whether a
  /// post-frame write is already queued.
  AgentsLinkReport? _publishedLink;
  bool _linkWriteQueued = false;

  /// The user tapped Disconnect: stay down until they act, no auto-reconnect.
  bool _manuallyDisconnected = false;

  Timer? _autoReconnectTimer;
  int _reconnectAttempts = 0;

  /// The transport phase this view last saw. It is how "we just became paired"
  /// is told from "we were already paired and the notifier fired again", which
  /// is what keeps an unacknowledged task to exactly one re-send per reconnect.
  AgentsRelayPhase? _lastPhase;

  /// How many reconnects have been tried since the link was last up.
  ///
  /// Not [_reconnectAttempts]: that one is the backoff dial, and the watchdog
  /// resets it every few seconds so recovery stays prompt. This one only ever
  /// resets on a real pairing, so it is what tells a hiccup (the socket is
  /// already on its way back) from a host that is genuinely not there —
  /// which is when the bottom bar earns its place again.
  int _failedReconnects = 0;

  /// A safety net that periodically forces a reconnect when the app is down but
  /// paired. The event-driven path (`_onStateChanged` on a `closed` transition →
  /// `_scheduleAutoReconnect`) can be missed after a host process restart: a
  /// dropped socket that never surfaces as a clean `closed` transition, a rebuild
  /// that throws, or a stuck in-flight flag all leave the app idle on a dead
  /// link. This watchdog re-arms the reconnect whenever the controller is in a
  /// down phase (`closed`/`error`) with a stored pairing and nothing already in
  /// flight — so recovery never depends on a single fragile transition.
  Timer? _watchdogTimer;

  /// Capped exponential backoff for auto-reconnect after an unexpected drop
  /// (CHAT-220): 250 ms, 500 ms, 1 s, 2 s, then 4 s at most. The cap is low
  /// on purpose. A host that is offline costs no redials at all, because the
  /// cloud socket stays open and waits for the host
  /// (`AgentsCloudRelaySocket.offlineHosts`); so the dials that fail here
  /// fail on the network or the relay, and the app must be back within
  /// seconds when those return.
  static const Duration _baseBackoff = Duration(milliseconds: 250);
  static const Duration _maxBackoff = Duration(seconds: 4);

  /// The cap after a refused sign-in. A retry cannot fix that soon, so it
  /// waits longer and does not load the relay.
  static const Duration _authBackoff = Duration(seconds: 30);

  /// Whether the last dial failed on the sign-in (see [_authBackoff]).
  bool _lastDialRefused = false;

  /// Whether the relay says that the host of this view is offline. Only then
  /// does the view say "offline"; a link that only reconnects says
  /// "Connecting…" (CHAT-220).
  bool get _isHostOffline {
    final AgentsStoredPairing? pairing = _storedPairing;
    if (pairing == null) return false;
    final Set<String> offline = AgentsCloudRelaySocket.offlineHosts.value;
    return offline.contains(pairing.hostId) ||
        offline.contains(pairing.peerDeviceId);
  }

  void _onOfflineHostsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    // The embedded chat screen persists under this key; route it to the
    // Agents store and queue whatever the key looks like.
    ChatOrigin.claimAgentsThread(widget.threadKey);
    _registerApprovalThread();
    WidgetsBinding.instance.addObserver(this);
    _hostController = TextEditingController(text: widget.devHostUrl);
    // The link's fan-out outlives every controller, so this one subscription
    // survives reconnects. It carries only what this view still owns: the
    // approval prompt and the live `run_ack`.
    _inboundSub = _link.inbound.listen(_onInbound);
    _sendNoticeSub = AgentsChatTransport.notices.listen(_onSendNotice);
    _loader.attach();
    // ── skill proposals ──
    // The cards at the end of the thread read the app-wide source, which
    // keeps every proposal under its thread across thread switches.
    _skillProposals.attach();
    _skillProposals.addListener(_onSkillProposalsChanged);
    // ── end skill proposals ──
    _running = _ledger.isRunning(widget.threadKey);
    _ledger.addListener(_onLedgerChanged);
    // Runs already in flight (a remount): the shell hears of them after the
    // first frame, not during this build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportRunStates();
    });
    // A run that goes quiet is asked about rather than animated for ever.
    _ledger.onRunSilent = _onRunSilent;
    // A task the host has not acknowledged at all is SENT AGAIN rather than
    // waited on: nothing about it says it ever arrived.
    _ledger.onTaskUnacknowledged = _onTaskUnacknowledged;
    _ledger.onLinkSuspect = _onLinkSuspect;
    _reconcileOnOpen();
    _loader.addListener(_onLoaderChanged);
    _automations.attach();
    _automations.addListener(_onAutomationsChanged);
    AgentsBudgetNotices.instance.addListener(_onBudgetNotices); // F1
    // Agent modes: goal, plan, todo, questions, sandbox fallback.
    AgentsThreadModes.instance.addListener(_onModesChanged);
    // ── own browser ──
    _userBrowserService = AgentsPermissionsService.instance..attach();
    _userBrowserService.addListener(_onUserBrowserChanged);
    // ── end own browser ──
    _revision = _loader.revisionFor(widget.threadKey);
    _revisionAtMount = _revision;
    _storeSub = ChatStorageService.changes.listen(_onChatStoreChanged);
    // The Retry button in the imported bubble calls
    // `OfflineRetryManager.instance.retryNow()`. With no host on the other end
    // that must mean "go get the host": the manager has no transport of its
    // own, so this view lends it one for as long as it is mounted.
    OfflineRetryManager.instance.registerReconnect(
      () => reconnect(force: true),
    );
    _bootstrap();
    // The verbose flag is one shared singleton: mirror it now and rebuild on
    // every change.
    VerboseService.instance.addListener(_onVerboseChanged);
    _loadVerbose();
    // The "show reasoning" setting reflows the transcript live, like chuk.
    AppThemeService.instance.addListener(_onThemeChanged);
    MobileChatPreferences.instance.addListener(_onThemeChanged);
    unawaited(MobileChatPreferences.instance.load());
    AgentsCloudRelaySocket.offlineHosts.addListener(_onOfflineHostsChanged);
    // Safety net (see [_watchdogTimer]): re-arm reconnect on a slow cadence.
    _watchdogTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _watchdogTick(),
    );
  }

  @override
  void didUpdateWidget(AgentsThreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _registerApprovalThread();
    final String? nextHost = widget.hostId;
    if (nextHost != null &&
        nextHost != oldWidget.hostId &&
        nextHost != _storedPairing?.hostId) {
      unawaited(_switchHost(nextHost));
    }
    if (oldWidget.threadKey != widget.threadKey) {
      ChatOrigin.claimAgentsThread(widget.threadKey);
      _running = _ledger.isRunning(widget.threadKey);
      _reconcileOnOpen();
      // A different conversation. Point the link and the cache at it and ask
      // the host for whatever this client is missing.
      if (widget.threadKey.isNotEmpty) {
        _link.sessionKey.value = widget.threadKey;
        ChatStorageService.selectedChatId = widget.threadKey;
      }
      _revision = _loader.revisionFor(widget.threadKey);
      _revisionAtMount = _revision;
      _cacheRevision = 0;
      _mountedWithRows = _threadHasRows;
      _approval = null;
      _approvalDecision = null;
      _takeoverVisited = false;
      _takeoverContinuing = false;
      _saveLoginOrigin = null; // CHAT-197
      _approvalScope = null; // F1
      _budgetRefusal = null; // F1
      _browserTarget = null; // own browser
      _askedUserBrowser = false; // own browser
      _clearSecretRequest();
      // The old thread no longer shows the card its run waits on. After the
      // frame: this runs during a build, and the ledger's listeners rebuild.
      final String oldKey = oldWidget.threadKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ledger.setWaitingForUser(oldKey, false);
        if (mounted) _syncWaitingForUser();
      });
      _requestReplay();
      if (!_mountedWithRows) unawaited(_readSwitchedThread(widget.threadKey));
    }
  }

  /// A switch to a thread with no rows in memory reads its local copy, the
  /// way [_warmCache] does for the first thread. The rows land through the
  /// store's change event and [_onChatStoreChanged] remounts the screen on
  /// them; without this read a thread missing from memory stayed empty until
  /// the host happened to send something new.
  Future<void> _readSwitchedThread(String key) async {
    try {
      await ChatStorageService.loadFullChat(key);
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[cowork-thread] thread cache read failed: $error');
      }
    }
    if (!mounted || widget.threadKey != key) return;
    _onChatStoreChanged(key);
  }

  @override
  void dispose() {
    _replayWhenIdleTimer?.cancel();
    _seenTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    OfflineRetryManager.instance.registerFlush(widget.threadKey, null);
    OfflineRetryManager.instance.registerReconnect(null);
    _autoReconnectTimer?.cancel();
    _watchdogTimer?.cancel();
    AgentsCloudRelaySocket.offlineHosts.removeListener(_onOfflineHostsChanged);
    _cancelResumeHostWait();
    VerboseService.instance.removeListener(_onVerboseChanged);
    AppThemeService.instance.removeListener(_onThemeChanged);
    _skillProposals.removeListener(_onSkillProposalsChanged); // skill proposals
    MobileChatPreferences.instance.removeListener(_onThemeChanged);
    _ledger.removeListener(_onLedgerChanged);
    // Tear-offs of the same method on the same state object compare equal,
    // so this only clears the hook when it is still ours.
    if (_ledger.onRunSilent == _onRunSilent) _ledger.onRunSilent = null;
    if (_ledger.onTaskUnacknowledged == _onTaskUnacknowledged) {
      _ledger.onTaskUnacknowledged = null;
    }
    if (_ledger.onLinkSuspect == _onLinkSuspect) _ledger.onLinkSuspect = null;
    _loader.removeListener(_onLoaderChanged);
    _automations.removeListener(_onAutomationsChanged);
    AgentsBudgetNotices.instance.removeListener(_onBudgetNotices); // F1
    AgentsThreadModes.instance.removeListener(_onModesChanged);
    _userBrowserService.removeListener(_onUserBrowserChanged); // own browser
    _controller?.state.removeListener(_onStateChanged);
    // The link must not keep pointing at a controller that is disposed
    // below: the background link (AgentsBackgroundLink) only opens a link
    // of its own while none is bound.
    if (_controller != null && identical(_link.controller.value, _controller)) {
      _link.unbind();
    }
    _startupState.dispose();
    _inboundSub?.cancel();
    _sendNoticeSub?.cancel();
    _storeSub?.cancel();
    _controller?.dispose();
    _hostController.dispose();
    _codeController.dispose();
    _clearSecretRequest();
    super.dispose();
  }

  // --- lifecycle -------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      AgentsResumeTrace.start();
      AgentsResumeTrace.mark(
        'thread view resume: phase=${_controller?.state.value.phase.name}',
      );
      unawaited(_onResumed());
    }
  }

  /// How long a resume waits for the old socket to answer before it is
  /// replaced. The relay answers a ping in one round trip; a socket that does
  /// not answer in this time is treated as dead.
  static const Duration resumeProbeTimeout = Duration(milliseconds: 1500);

  /// How long a kept socket has for the HOST to answer the post-resume replay
  /// before it is replaced after all. See [_awaitHostAfterResume].
  static const Duration resumeHostAnswerTimeout = Duration(seconds: 2);

  /// The app is in front again (bead chuk_chat-kl8x).
  ///
  /// The thread stays on screen exactly as the local cache and the last live
  /// events left it; nothing here blanks it or waits before painting. What
  /// this decides is only what happens to the socket:
  ///
  ///  * **It still answers.** Android keeps the process (and the socket) alive
  ///    through the foreground service while a run streams, so the events of
  ///    the run, its final answer included, are already here or arrive the
  ///    moment the process runs again. The socket is KEPT, and a delta replay
  ///    reconciles with the host in the background. Replacing it used to throw
  ///    away the frames still buffered on it and made the reader wait for a new
  ///    dial, relay sign-in, host handshake and full replay — measured at
  ///    1.1 s to the relay sign-in alone on the emulator, before the host had
  ///    said anything.
  ///  * **It is gone or does not answer.** Replace it at once, as before.
  ///
  /// The probe only proves the app-to-relay leg: the relay answers the ping
  /// itself. A host that restarted while the app was away has no traffic key
  /// for this controller session and drops every sealed frame. So a kept
  /// socket is on probation until the host answers the replay asked for here
  /// ([_awaitHostAfterResume]); the queued prompts wait for that answer.
  Future<void> _onResumed() async {
    final AgentsRelayController? controller = _controller;
    if (controller != null &&
        controller.state.value.isPaired &&
        controller is AgentsLinkProbe) {
      bool alive = false;
      try {
        alive = await (controller as AgentsLinkProbe).probeLink(
          timeout: resumeProbeTimeout,
        );
      } catch (error) {
        // A probe that throws (the socket is closed, a send failed on a
        // half-open one) means a dead socket: replace it below.
        if (kDebugMode) {
          debugPrint(
            '[AgentsThreadView] resume probe failed: ${error.runtimeType}',
          );
        }
        alive = false;
      }
      if (!mounted) return;
      if (alive &&
          identical(controller, _controller) &&
          controller.state.value.isPaired) {
        AgentsResumeTrace.mark('resume: socket answered, kept');
        // Background reconcile: a delta from the cursor. Rows the live stream
        // already painted are folded, not repainted. Its answer is also the
        // end-to-end check: the outbox goes out once the host has answered.
        if (widget.threadKey.isNotEmpty) {
          _awaitHostAfterResume(controller);
          _requestReplay();
          return;
        }
        unawaited(_flushOutbox(controller));
        return;
      }
      AgentsResumeTrace.mark('resume: socket did not answer, replacing');
    }
    if (!mounted) return;
    // Android may leave a suspended socket marked paired. Replace it on
    // resume rather than waiting for a heartbeat or an old backoff timer.
    if (_storedPairing != null && !_manuallyDisconnected) {
      unawaited(reconnect(force: true));
      return;
    }
    // Still paired and nothing to reconnect: the queue may still hold a
    // prompt typed while the phone was away. The `paired` transition is not
    // the only moment a flush is owed — that transition may never come
    // again on a socket that stayed up (bead cowork-i7sd follow-up). Each
    // entry has its own backoff, so a resume cannot hammer the host.
    final current = _controller;
    if (current != null && current.state.value.isPaired) {
      unawaited(_flushOutbox(current));
    }
  }

  /// Puts a kept socket on probation after a resume.
  ///
  /// The relay answers the resume probe itself, so a pong says nothing about
  /// the host. The failure this closes: the host process restarts while the
  /// app is in the background and registers with the relay again under the
  /// same device id. The relay replaces the registration and announces only
  /// `executor_status` `online: true` (api_server
  /// `routers/cowork/cowork_ws.py`, `register_executor` +
  /// `broadcast_executor_status`); the late cleanup of the old host socket
  /// does not announce `online: false`, because `unregister_executor` in
  /// `routers/cowork/cowork_relay.py` refuses to remove the new entry. The app
  /// closes only on `online: false` (`agents_cloud_relay.dart`,
  /// `executor_status`), so its socket stays "paired" while the new host,
  /// which has no traffic key for this controller session, drops every sealed
  /// frame. The host has no sealed no-op to ask instead: its cloud relay
  /// answers a `ping` as a relay control frame
  /// (`agents/host/src/chuk_agents_host/cloud_relay.py`), not end to end.
  ///
  /// So the replay [_onResumed] asks for is the check: its `run_state` header
  /// (or its closing replay `done`) can only come from a host that holds the
  /// current key. No answer in [resumeHostAnswerTimeout] means the host on the
  /// other end is not the one this socket shook hands with, and the old forced
  /// reconnect runs. Nothing here blocks the paint: the thread stays on screen
  /// from the cache while the timer runs.
  void _awaitHostAfterResume(AgentsRelayController controller) {
    _cancelResumeHostWait();
    _resumeHostController = controller;
    _resumeHostTimer = Timer(resumeHostAnswerTimeout, () {
      final AgentsRelayController? watched = _resumeHostController;
      _resumeHostTimer = null;
      _resumeHostController = null;
      if (!mounted || !identical(watched, _controller)) return;
      AgentsResumeTrace.mark('resume: host did not answer, replacing');
      if (_storedPairing != null && !_manuallyDisconnected) {
        unawaited(reconnect(force: true));
      }
    });
  }

  void _cancelResumeHostWait() {
    _resumeHostTimer?.cancel();
    _resumeHostTimer = null;
    _resumeHostController = null;
  }

  /// True for a frame that answers this thread's replay: the `run_state`
  /// header that opens it, or the `done` that closes it.
  bool _answersReplay(AgentsRelayInbound event) => switch (event) {
    AgentsRelayRunState(:final sessionKey) => sessionKey == widget.threadKey,
    AgentsRelayDone() =>
      event.isReplay &&
          (event.sessionKey == null || event.sessionKey == widget.threadKey),
    _ => false,
  };

  /// The host answered the post-resume replay: the kept socket reaches it end
  /// to end, so what was typed while the app was away can go out now.
  void _onHostAnsweredAfterResume() {
    final AgentsRelayController? watched = _resumeHostController;
    _cancelResumeHostWait();
    AgentsResumeTrace.mark('resume: host answered, socket confirmed');
    if (watched != null &&
        identical(watched, _controller) &&
        watched.state.value.isPaired) {
      unawaited(_flushOutbox(watched));
    }
  }

  /// Load any stored pairing first, then build the controller. If a pairing is
  /// stored, auto-reconnect with no code; otherwise show the connect form.
  Future<void> _bootstrap() async {
    // Warm the instant-paint cache before the chat screen mounts, so a known
    // thread paints from disk instead of waiting for the host's replay.
    //
    // From the cache, not from the cloud: `loadChats` pulls every chat out of
    // Supabase and decrypts them all, on every mount. `loadFromCache` reads the
    // local metadata and returns at once, and the thread the reader actually
    // opened is loaded by the chat screen itself through `loadFullChat`, which
    // is cache-first anyway.
    unawaited(_warmCache());
    unawaited(_loader.load());
    // An empty key means "nothing selected yet"; pointing the link and the
    // store at it would only name a conversation that does not exist.
    if (widget.threadKey.isNotEmpty) {
      _link.sessionKey.value = widget.threadKey;
      ChatStorageService.selectedChatId = widget.threadKey;
    }

    final store = widget.pairingStore;
    if (store != null) {
      try {
        _storedPairing =
            await store.loadPairing(hostId: widget.hostId) ??
            await store.loadPairing();
        _setPrimaryHost(_storedPairing?.hostId);
      } catch (_) {
        // A storage failure (locked keystore, missing plugin in a test) simply
        // means "not paired yet" — fall back to the code connect form.
        _storedPairing = null;
      }
      if (_storedPairing != null && mounted) {
        _hostController.text = _storedPairing!.hostUrl.toString();
      }
    }
    if (mounted) setState(() => _pairingLoaded = true);
    if (!await _tryBuildController()) {
      // No transport yet. A paired device keeps trying on its own (the
      // watchdog re-arms the reconnect while there is no controller); an
      // unpaired one builds it again when the user adds a computer.
      if (_storedPairing != null) _scheduleAutoReconnect();
      return;
    }
    if (_storedPairing != null) {
      await _reconnect();
    }
  }

  /// Makes [hostId] the primary link's computer (CHAT-177) and remembers it
  /// as the computer used last.
  void _setPrimaryHost(String? hostId) {
    AgentsRelayLinks.instance.setPrimaryHost(hostId);
    if (hostId != null) {
      unawaited(
        widget.pairingStore?.markUsed(hostId).catchError((Object _) {}),
      );
    }
  }

  /// Moves the view to the computer [hostId]: the open agent lives there.
  ///
  /// The computer's socket is usually open already (a secondary link of
  /// [AgentsHostLinks]); the view takes it, so the switch costs no handshake.
  /// The socket of the computer the view leaves goes back to the supervisor
  /// while it is still good. Without an open socket the view dials as on a
  /// reconnect.
  Future<void> _switchHost(String hostId) async {
    final AgentsPairingStore? store = widget.pairingStore;
    if (store == null || _busy) return;
    AgentsStoredPairing? next;
    try {
      next = await store.loadPairing(hostId: hostId);
    } catch (_) {
      next = null;
    }
    if (!mounted || next == null || widget.hostId != hostId) return;
    if (_storedPairing?.hostId == hostId) return;
    final AgentsStoredPairing? leaving = _storedPairing;
    final AgentsRelayController? old = _controller;
    final AgentsHostLinks? hostLinks = AgentsHostLinks.current;
    final AgentsRelayController? adopted = hostLinks?.takeController(hostId);
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    _reconnectAttempts = 0;
    _failedReconnects = 0;
    _manuallyDisconnected = false;
    setState(() {
      _storedPairing = next;
      _localError = null;
    });
    _setPrimaryHost(hostId);
    final bool handBack =
        old != null &&
        leaving != null &&
        hostLinks != null &&
        old.state.value.isPaired;
    if (adopted != null) {
      _swapController(adopted, disposeOld: !handBack);
      if (handBack) hostLinks.adopt(leaving.hostId, old);
      // The adopted link is paired already: run the paired path (replay,
      // outbox) for this view.
      _lastPhase = null;
      _onStateChanged();
      return;
    }
    if (handBack) {
      old.state.removeListener(_onStateChanged);
      setState(() => _controller = null);
      if (identical(_link.controller.value, old)) _link.unbind();
      hostLinks.adopt(leaving.hostId, old);
    }
    await reconnect(force: true);
  }

  /// Puts [next] in place of the live controller and points the link at it.
  void _swapController(AgentsRelayController next, {required bool disposeOld}) {
    final AgentsRelayController? old = _controller;
    old?.state.removeListener(_onStateChanged);
    next.state.addListener(_onStateChanged);
    setState(() => _controller = next);
    _link.bind(next);
    widget.onController?.call(next);
    if (old != null && disposeOld) unawaited(old.dispose());
  }

  /// [_buildController], with a failure turned into state the user can see
  /// and act on instead of an unhandled error and an empty screen.
  Future<bool> _tryBuildController() async {
    try {
      await _buildController();
      return _controller != null;
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          '[cowork-thread] transport build failed: ${error.runtimeType}',
        );
      }
      if (mounted) {
        setState(
          () => _localError = _storedPairing == null
              ? 'Agents could not start the connection. Try again.'
              : _kComputerAway,
        );
      }
      return false;
    }
  }

  /// Reads the local chat cache once and then lets the chat area mount. A
  /// cache that cannot be read is not a reason to withhold the chat — the
  /// host's replay still fills it — so a failure opens the gate too.
  Future<void> _warmCache() async {
    try {
      await ChatStorageService.loadFromCache();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[cowork-thread] chat cache warm failed: $error');
      }
    }
    // The metadata read above fills the sidebar, not this thread. The screen
    // looks its thread up in memory ONCE on mount and treats a miss as a new
    // chat, so the one thread the reader actually opened is read in full
    // before the gate opens: that is what puts the conversation on screen in
    // the first frame of a cold start, with no socket and no cloud (bead
    // cowork-91pn). A miss is not an error — the host's replay still fills it.
    if (widget.threadKey.isNotEmpty) {
      try {
        await ChatStorageService.loadFullChat(widget.threadKey);
      } catch (error) {
        if (kDebugMode) {
          debugPrint('[cowork-thread] thread cache read failed: $error');
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _mountedWithRows = _threadHasRows;
      _cacheReady = true;
    });
  }

  /// Whether the store holds a transcript for this thread right now.
  bool get _threadHasRows {
    if (widget.threadKey.isEmpty) return false;
    final rows = ChatStorageService.getChatById(widget.threadKey)
        ?.messagesOrNull;
    return rows != null && rows.isNotEmpty;
  }

  Future<void> _buildController() async {
    final controller = await widget.controllerBuilder();
    if (!mounted) {
      controller.dispose();
      return;
    }
    controller.state.addListener(_onStateChanged);
    setState(() => _controller = controller);
    _link.bind(controller);
    widget.onController?.call(controller);
  }

  /// Tears down the live controller and spins up a fresh one, without touching
  /// the stored pairing or the conversation.
  Future<void> _rebuildController() async {
    final old = _controller;
    // Build the replacement FIRST, then swap it in with a single setState. This
    // never leaves the tree pointing at a controller whose state notifier we are
    // about to dispose — repointing and disposing in the wrong order tears the
    // ValueListenableBuilder off a disposed notifier and unmounts the view.
    final controller = await widget.controllerBuilder();
    if (!mounted) {
      controller.dispose();
      return;
    }
    old?.state.removeListener(_onStateChanged);
    controller.state.addListener(_onStateChanged);
    setState(() => _controller = controller);
    // Re-point the link. The open adapter / replay subscriptions ride the
    // link's own long-lived stream, so a run in flight is never torn off.
    _link.bind(controller);
    widget.onController?.call(controller);
    // Tear the old transport down in the background: it is fully detached now.
    if (old != null) unawaited(old.dispose());
  }

  /// Watches the transport state for an unexpected drop after being paired, and
  /// schedules a capped-backoff auto-reconnect when a pairing is stored.
  void _onStateChanged() {
    final controller = _controller;
    if (controller == null) return;
    final state = controller.state.value;
    final phase = state.phase;
    final bool wasPaired = _lastPhase == AgentsRelayPhase.paired;
    _lastPhase = phase;
    if (phase == AgentsRelayPhase.paired) {
      AgentsResumeTrace.mark('transport paired');
      _reconnectAttempts = 0;
      // The link is up, so the failures behind us are history: a single drop
      // months later must not walk straight into the "it is really broken" bar.
      _failedReconnects = 0;
      final peer = state.peerDeviceId;
      if (peer != null) widget.onPaired?.call(peer);
      _link.bind(controller);
      _link.sessionKey.value = widget.threadKey;
      ChatStorageService.selectedChatId = widget.threadKey;
      // The server holds the whole thread, always. Asking on every pair is
      // cheap (the cursor makes it a delta) and it is what makes a reinstall,
      // a new device and a reconnect all land on the same transcript.
      _requestReplay();
      // Then, and only then, the prompts that were typed while the socket was
      // down. Replay first: the host's transcript is the base every local row
      // aligns against, and a prompt sent before it races its own echo back up
      // the wire (beads cowork-i7sd, cowork-4rpt).
      //
      // The same closure is what the Retry button runs: while a host is on the
      // other end, "retry" means "send the backlog now", not "reconnect".
      //
      // Retry is a user action, so it also takes back what gave up on its
      // own: a failed entry of this thread is pending again first.
      OfflineRetryManager.instance.registerFlush(widget.threadKey, () async {
        await AgentsTaskOutbox.requeueFailed(widget.threadKey);
        return _flushOutbox(controller);
      });
      // The prompts queued while the link was down — the open thread's and
      // every other thread's — go out through ONE flushAll. It runs on every
      // paired notification, not only the transition: a prompt queued in the
      // window between two notifications has no other ride. The per-thread
      // flush stays only for the Retry button (a user action): both send
      // what they see before removing it, so running both at the same moment
      // would hand the same prompt to the host twice — the claim a flush
      // holds on its thread is what makes that impossible.
      unawaited(_flushAllThreads(controller, fresh: !wasPaired));
      // Only on the TRANSITION into `paired`: the notifier fires for other
      // reasons while the link stays up, and each of those would redo this
      // work.
      if (!wasPaired) {
        // The connectors the host last dialled may have failed for want of a
        // network that has since come back: an outage scars every row with
        // "not reachable", and nothing else clears the scar until the user
        // reopens the connector list. Ask the host now, so a link that
        // returns also returns a truthful connector list.
        unawaited(McpService.probe());
        // Last, the tasks that DID go to a socket and were never
        // acknowledged. The host dedupes by `task_id`, so a copy costs an
        // extra `duplicate` ack rather than a second run — but the app must
        // not lean on that to be correct.
        unawaited(_resendUnacknowledged(controller));
      }
      return;
    }
    // Not paired any more: the normal reconnect takes over from a resume
    // probation, and Retry falls back to fetching the host.
    _cancelResumeHostWait();
    OfflineRetryManager.instance.registerFlush(widget.threadKey, null);
    if ((phase == AgentsRelayPhase.closed || phase == AgentsRelayPhase.error) &&
        _storedPairing != null &&
        !_manuallyDisconnected) {
      // A run belongs to the host process, not to this socket: a dropped
      // connection does NOT end it, so the run phase is left exactly as it is.
      _scheduleAutoReconnect();
    }
  }

  /// Sends what the user typed while the host was unreachable.
  ///
  /// Nothing is retried forever: [AgentsTaskOutbox] marks an entry failed
  /// after its own attempt cap (and keeps it), so one prompt the host will
  /// never take cannot block the queue behind it.
  Future<int> _flushOutbox(AgentsRelayController controller) async {
    final String sessionKey = widget.threadKey;
    if (sessionKey.isEmpty) return 0;
    try {
      final int sent = await AgentsTaskOutbox.flush(
        sessionKey,
        (task) => AgentsOutboxFlusher.sendQueued(controller, task),
      );
      if (sent > 0 && kDebugMode) {
        debugPrint(
          '[agents-outbox] sent $sent queued prompt(s) for $sessionKey',
        );
      }
      return sent;
    } catch (error) {
      // A flush that fails leaves the queue where it is; the next pair tries
      // again. It must never take the reconnect down with it.
      if (kDebugMode) {
        debugPrint('[agents-outbox] flush failed for $sessionKey: $error');
      }
      return 0;
    }
  }

  /// Every thread's queued prompts, each into the conversation it was typed
  /// in — not only this view's. The paired transition and the watchdog (a
  /// backed-off send coming due) dial in here. [AgentsOutboxFlusher] does the
  /// same app-wide; the per-session claim inside [AgentsTaskOutbox.flush] and
  /// the stored `task_id` of every entry make a double run harmless.
  ///
  /// [fresh] marks the moment the link came back: then nothing waits out an
  /// old backoff (CHAT-220).
  Future<void> _flushAllThreads(
    AgentsRelayController controller, {
    bool fresh = false,
  }) async {
    await AgentsOutboxFlusher.flushAllVia(controller, fresh: fresh);
  }

  /// Sends every task of this thread the host has not acknowledged again.
  ///
  /// This is the half of the fix the outbox could never do. The outbox holds
  /// what the socket REFUSED; these went out and vanished — a half-open socket
  /// whose `send()` reported success, or a host that dropped the frame because
  /// it was not provisioned for the controller session yet. Nothing told the
  /// app, so nothing could retry, and the message was simply gone.
  ///
  /// The re-send carries the ORIGINAL `task_id`. The host dedupes on it and
  /// answers `duplicate` for a task it already took, so a task that did arrive
  /// is never run twice — and the app paints nothing for a `duplicate`, so the
  /// thread never grows a second bubble either.
  ///
  /// Nothing is retried for ever: a task that has used up its attempts
  /// becomes a failed outbox entry, and its bubble offers Retry and Delete.
  Future<void> _resendUnacknowledged(AgentsRelayController controller) async {
    final String sessionKey = widget.threadKey;
    if (sessionKey.isEmpty) return;
    try {
      await AgentsPendingTasks.resend(sessionKey, (PendingTask task) async {
        if (!mounted || !controller.state.value.isPaired) {
          // The link went away again mid-flush. Throwing stops the loop and
          // leaves everything that is left recorded for the next pairing.
          throw StateError('the link went down during the re-send');
        }
        _ledger.taskSent(sessionKey, task.taskId);
        await controller.sendTask(
          task.prompt,
          sessionKey: sessionKey,
          modelId: task.modelId,
          providerSlug: task.providerSlug,
          reasoningEffort: task.reasoningEffort,
          taskId: task.taskId,
          attachments: task.blobIds,
        );
      });
    } catch (error) {
      // A failed re-send leaves the record where it is; the next pairing tries
      // again. It must never take the reconnect down with it.
      if (kDebugMode) {
        debugPrint('[agents-pending] resend failed for $sessionKey: $error');
      }
    }
  }

  /// The ledger's pre-run window expired: this task has no `task_ack`, no
  /// heartbeat and no run, and the socket says we are paired. Send it again.
  void _onTaskUnacknowledged(String sessionKey) {
    if (!mounted || sessionKey != widget.threadKey) return;
    final controller = _controller;
    if (controller == null || !controller.state.value.isPaired) return;
    unawaited(_resendUnacknowledged(controller));
  }

  /// The re-send got no answer either: drop the socket. The reconnect opens a
  /// new session with the host, and its paired transition sends the task
  /// again ([_resendUnacknowledged]).
  void _onLinkSuspect(String sessionKey) {
    if (!mounted || sessionKey != widget.threadKey) return;
    final controller = _controller;
    if (controller == null || !controller.state.value.isPaired) return;
    if (controller is AgentsLinkRefresh) {
      unawaited((controller as AgentsLinkRefresh).refreshLink());
      return;
    }
    unawaited(_resendUnacknowledged(controller));
  }

  /// The answer text a finish notification previews. Stays on the device.
  String? _answerForNotification(AgentsRelayDone event) =>
      answerForNotification(
        finalAnswer: event.finalAnswer,
        runId: event.runId,
        stopped: event.wasStopped,
        rows: ChatStorageService.getChatById(widget.threadKey)?.messagesOrNull,
      );

  /// What a finish notification previews: the run's own final answer, else
  /// the last answer row of the thread, but only when that row belongs to
  /// this run (its run meta carries [runId]). A stopped run, a run with no
  /// answer, or a turn that is not saved yet has no row of its own, and the
  /// last answer row is then an older turn's: no preview at all. A stopped
  /// run shows no answer.
  @visibleForTesting
  static String? answerForNotification({
    required String? finalAnswer,
    required String? runId,
    required bool stopped,
    required List<ChatMessage>? rows,
  }) {
    if (stopped) return null;
    if (finalAnswer != null && finalAnswer.trim().isNotEmpty) {
      return finalAnswer;
    }
    if (runId == null || runId.isEmpty) return null;
    if (rows == null || rows.isEmpty) return null;
    final last = rows.last;
    if (last.role != 'assistant') return null;
    if (!_rowCarriesRun(last, runId)) return null;
    return last.text;
  }

  /// Whether [row]'s run meta call ([kAgentsRunMetaTool]) names [runId]. The
  /// call rides in the row's tool calls or inside its content blocks.
  static bool _rowCarriesRun(ChatMessage row, String runId) {
    bool walk(Object? node) {
      if (node is Map) {
        if (node['name'] == kAgentsRunMetaTool) {
          final Object? args = node['arguments'];
          if (args is Map && args['run_id'] == runId) return true;
        }
        return node.values.any(walk);
      }
      if (node is List) return node.any(walk);
      return false;
    }

    for (final String? raw in <String?>[row.toolCalls, row.contentBlocks]) {
      if (raw == null || raw.isEmpty) continue;
      try {
        if (walk(jsonDecode(raw))) return true;
      } catch (_) {
        // A row with broken JSON is not proof of anything.
      }
    }
    return false;
  }

  /// Asks the host to re-stream this thread from the replay cursor.
  /// CHAT-79/80: a replay is due once no local stream owns the thread.
  bool _replayAfterRun = false;
  Timer? _replayWhenIdleTimer;

  /// Ask for a FULL replay as soon as this thread streams nothing locally:
  /// a note the agent sent ([AgentsRelayMessage]) and the answer of work
  /// that ran next to a reply are drawn from the host's copy, each as its
  /// own bubble. Full, because the cursor already moved past their rows.
  void _replayWhenIdle({int tries = 0}) {
    _replayWhenIdleTimer?.cancel();
    _replayWhenIdleTimer = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      final runtime = ChatRuntimeRegistry.instance.lookup(widget.threadKey);
      final bool busy =
          runtime?.isStreaming.value == true ||
          runtime?.isSending.value == true;
      if (busy && tries < 400) {
        _replayWhenIdle(tries: tries + 1);
        return;
      }
      _replayAfterRun = false;
      _loader.invalidateCursor(widget.threadKey);
      _requestReplay();
    });
  }

  void _requestReplay() {
    final controller = _controller;
    if (controller == null || !controller.state.value.isPaired) return;
    final sessionKey = widget.threadKey;
    // Nothing is selected: there is no conversation to replay, and asking for
    // one would mint a cursor namespace for a key nobody ever writes.
    if (sessionKey.isEmpty) return;
    final afterId = _loader.cursorFor(sessionKey);
    AgentsResumeTrace.mark('replay requested (after_id=$afterId)');
    _loader.expect(sessionKey, afterId: afterId);
    unawaited(
      controller
          .requestReplay(sessionKey: sessionKey, afterId: afterId)
          .catchError((Object _) {}),
    );
  }

  /// Force a reconnect if we are paired-but-down and nothing is already trying.
  /// Cheap and idempotent: it does nothing while paired, connecting, or when a
  /// reconnect timer / in-flight attempt already exists.
  void _watchdogTick() {
    if (!mounted) return;
    // The run ceiling rides this tick rather than a timer of the ledger's own:
    // the ledger is process-wide, and a timer it armed would go on firing long
    // after the thread that cared about the run was gone. A run that has
    // produced nothing for minutes is asked about here, and declared lost if
    // nothing answers (bead cowork-gnr8).
    _ledger.sweep();
    final AgentsRelayController? controller = _controller;
    if (controller != null && controller.state.value.isPaired) {
      // A prompt whose send failed is waiting out its backoff in a queue this
      // view may not belong to. Nothing else re-looks at the other threads'
      // queues, so the watchdog does: anything due anywhere goes out now.
      unawaited(() async {
        if (await AgentsTaskOutbox.anyDue()) {
          await _flushAllThreads(controller);
        }
      }());
    }
    if (widget.pairingStore == null || _storedPairing == null) return;
    if (_manuallyDisconnected || _busy || _autoReconnectTimer != null) return;
    final phase = _controller?.state.value.phase;
    final down =
        phase == null ||
        phase == AgentsRelayPhase.closed ||
        phase == AgentsRelayPhase.error;
    if (!down) return;
    // A fresh, prompt attempt (reset the backoff so recovery is not delayed by
    // earlier failures); _scheduleAutoReconnect is the single dial path. A
    // refused sign-in keeps its long wait: a fast retry cannot fix it.
    if (!_lastDialRefused) _reconnectAttempts = 0;
    _scheduleAutoReconnect();
  }

  void _scheduleAutoReconnect() {
    if (_autoReconnectTimer != null || widget.pairingStore == null) return;
    final exponent = _reconnectAttempts.clamp(0, 8);
    final Duration cap = _lastDialRefused ? _authBackoff : _maxBackoff;
    final delayMs = (_baseBackoff.inMilliseconds * (1 << exponent)).clamp(
      0,
      cap.inMilliseconds,
    );
    _reconnectAttempts++;
    _failedReconnects++;
    // Counted as a failure the moment it is scheduled, so the user-facing
    // "offline" state follows the retries rather than a phase transition.
    if (mounted) setState(() {});
    _autoReconnectTimer = Timer(Duration(milliseconds: delayMs), () async {
      _autoReconnectTimer = null;
      if (!mounted || _storedPairing == null || _manuallyDisconnected) return;
      // A fresh controller per attempt: the client is single-shot per socket.
      try {
        await _rebuildController();
      } catch (error) {
        if (kDebugMode) {
          debugPrint(
            '[cowork-thread] transport rebuild failed: ${error.runtimeType}',
          );
        }
        if (mounted) setState(() => _localError = _kComputerAway);
        return;
      }
      await _reconnect();
    });
  }

  /// Reconnects the current controller to the stored host with no code, then
  /// re-provisions the account token so tasks can run again.
  Future<void> _reconnect() async {
    final controller = _controller;
    final stored = _storedPairing;
    // `mounted` too: the auto-reconnect timer awaits `_rebuildController`
    // first, and the view can be disposed during that await (review F6).
    if (!mounted || controller == null || stored == null || _busy) return;
    setState(() {
      _localError = null;
      _busy = true;
      _manuallyDisconnected = false;
    });
    try {
      // The authenticated host may have migrated our loopback trust to its
      // cloud route since this view was mounted. Do not keep dialling a stale
      // in-memory URL after a host restart.
      final latest = await widget.pairingStore?.reloadPairing(stored) ?? stored;
      if (!mounted) return;
      _storedPairing = latest;
      _setPrimaryHost(latest.hostId);
      AgentsResumeTrace.mark('reconnect: pairing loaded');
      await controller.reconnect(hostUrl: latest.hostUrl, pairing: latest);
      _lastDialRefused = false;
      AgentsResumeTrace.mark('reconnect: relay handshake done');
      final session = widget.sessionSource.current();
      if (session != null) {
        await controller.provisionAccount(session);
        AgentsResumeTrace.mark('reconnect: account provisioned');
      }
    } catch (error) {
      _lastDialRefused =
          error is AgentsCloudRelayException &&
          (error.code == 'auth_error' || error.code == 'no_session');
      if (mounted) setState(() => _localError = _connectionFailureText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Retry stored trust without exposing transport controls in the chat.
  Future<void> reconnect({bool force = false}) async {
    if (_busy ||
        _rebuildingForResume ||
        (!force && _controller?.state.value.isPaired == true)) {
      return;
    }
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    _manuallyDisconnected = false;
    _reconnectAttempts = 0;
    _rebuildingForResume = true;
    if (mounted) setState(() {});
    try {
      AgentsResumeTrace.mark('forced reconnect: rebuilding controller');
      await _rebuildController();
      AgentsResumeTrace.mark('forced reconnect: controller built');
      await _reconnect();
      AgentsResumeTrace.mark('forced reconnect: done');
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[cowork-thread] reconnect failed: ${error.runtimeType}');
      }
      if (mounted) setState(() => _localError = _kComputerAway);
    } finally {
      _rebuildingForResume = false;
      if (mounted) setState(() {});
    }
  }

  /// Opens the "Add your computer" flow (the QR scan). Public so the shell's
  /// status panel can start it; the pairing ceremony lives here with the
  /// transport. Builds the transport first when an earlier build failed.
  Future<void> openPairing() async {
    if (_busy) return;
    if (_controller == null && !await _tryBuildController()) return;
    if (!mounted) return;
    setState(() => _localError = null);
    await _openPairingScreen();
  }

  Future<void> _connect() async {
    final controller = _controller;
    if (controller == null || _busy) return;
    final host = _hostController.text.trim();
    final code = _codeController.text.trim();
    if (host.isEmpty || code.isEmpty) {
      setState(() => _localError = 'Enter both a host and a pairing code.');
      return;
    }
    setState(() {
      _localError = null;
      _busy = true;
    });
    try {
      await controller.connect(hostUrl: Uri.parse(host), pairingCode: code);
      // Paired: hand the executor the account token (ExecutorProvisioning).
      final session = widget.sessionSource.current();
      if (session != null) {
        await controller.provisionAccount(session);
      }
      // Persist the trust so the next launch reconnects with no code.
      await _persistTrust(controller);
    } catch (error) {
      // The pairing failure is already reflected in controller.state; a
      // provisioning failure is surfaced here.
      if (mounted) setState(() => _localError = _pairingFailureText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _persistTrust(
    AgentsRelayController controller, {
    Uri? hostUrl,
  }) async {
    final trust = await persistAgentsTrust(
      controller: controller,
      store: widget.pairingStore,
      hostUrl: hostUrl,
    );
    if (trust != null && mounted) {
      setState(() => _storedPairing = trust);
      _setPrimaryHost(trust.hostId);
    }
  }

  /// The QR path, and the whole of what a phone ever does to get linked: open
  /// the camera, scan the code the computer shows, done. The typed code lands
  /// here too — same invite, same ceremony, same result.
  Future<void> _pairFromInvite(AgentsPairingInvite invite) async {
    final controller = _controller;
    if (controller == null || _busy) return;
    setState(() {
      _localError = null;
      _busy = true;
    });
    // A pending auto-reconnect would rebuild the controller under the
    // ceremony and dispose the one that runs it, as in [reconnect].
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    try {
      await _runInvitePairing(controller, invite);
    } catch (error) {
      if (mounted) setState(() => _localError = _pairingFailureText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The install page's way in: the same pairing as [_pairFromInvite], on this
  /// view's own transport, so the view picks up the new trust exactly as it
  /// does after a scan. Unlike the scan path it THROWS on failure, because the
  /// install page shows the failure itself. Builds the transport first when
  /// there is none yet.
  Future<AgentsStoredPairing?> pairWithInvite(
    AgentsPairingInvite invite,
  ) async {
    if (_busy) {
      throw const AgentsCloudRelayException(
        'Agents is busy. Try again in a moment.',
        code: 'busy',
      );
    }
    if (_controller == null && !await _tryBuildController()) {
      throw const AgentsCloudRelayException(
        'Agents could not start the connection. Try again.',
        code: 'no_transport',
      );
    }
    final controller = _controller;
    if (!mounted || controller == null) {
      throw const AgentsCloudRelayException(
        'Agents could not start the connection. Try again.',
        code: 'no_transport',
      );
    }
    setState(() {
      _localError = null;
      _busy = true;
    });
    // A pending auto-reconnect would rebuild the controller under the
    // ceremony and dispose the one that runs it, as in [reconnect].
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    try {
      return await _runInvitePairing(controller, invite);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The shared sequence ([pairAgentsFromInvite]) plus this view's own record
  /// of the trust it saved.
  Future<AgentsStoredPairing?> _runInvitePairing(
    AgentsRelayController controller,
    AgentsPairingInvite invite,
  ) async {
    final trust = await pairAgentsFromInvite(
      controller: controller,
      invite: invite,
      sessionSource: widget.sessionSource,
      store: widget.pairingStore,
    );
    if (trust != null && mounted) {
      setState(() => _storedPairing = trust);
      _setPrimaryHost(trust.hostId);
    }
    return trust;
  }

  /// One plain sentence for whatever went wrong. The user is not shown a code,
  /// a URL or an exception type — there is nothing they could do with any of it.
  static String _pairingFailureText(Object error) {
    if (error is AgentsCloudRelayException) return error.message;
    return 'That did not work. Make sure Agents is running on your computer, '
        'then scan the code again.';
  }

  /// The same for a reconnect of a computer that is already paired.
  static String _connectionFailureText(Object error) {
    if (error is AgentsCloudRelayException) return error.message;
    return _kComputerAway;
  }

  static const String _kComputerAway =
      'Your Sidekicks are offline. Reconnecting on its own…';

  /// What the connect bar says about the transport. The relay's own detail
  /// ("Bad state: Host closed the connection during pairing", a socket
  /// error) is for a log, not for a person, so it is never shown.
  String? _connectionBanner(AgentsRelayState state) {
    if (_localError != null) return _localError;
    return switch (state.phase) {
      AgentsRelayPhase.error when _storedPairing == null =>
        'Pairing did not work. Scan the code on your computer again.',
      AgentsRelayPhase.error || AgentsRelayPhase.closed => _kComputerAway,
      _ => null,
    };
  }

  Future<void> _openPairingScreen() async {
    final invite = await AgentsPairingPage.show(context);
    if (invite == null || !mounted) return;
    await _pairFromInvite(invite);
  }

  /// Deletes the stored trust — the next connection needs a fresh code again —
  /// and drops the live connection.
  /// Asks before removing the computer. The pairing is mirrored to the
  /// account, so removing it here unlinks every device on this account; the
  /// dialog says so, because one tap on an error bar used to do it silently.
  Future<void> _confirmForget() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this computer?'),
        content: const Text(
          'This unlinks your computer from your account on every device. '
          'To use it again you have to add it once more.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey<String>('agents-remove-computer-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _forget();
  }

  Future<void> _forget() async {
    _autoReconnectTimer?.cancel();
    _autoReconnectTimer = null;
    _manuallyDisconnected = false;
    _reconnectAttempts = 0;
    _failedReconnects = 0;
    final AgentsStoredPairing? removed = _storedPairing;
    final AgentsPairingStore? store = widget.pairingStore;
    if (store != null) {
      if (removed != null) {
        await store.removePairing(removed.hostId);
      } else {
        await store.clear();
      }
    }
    _codeController.clear();
    // Another computer is still paired: the view moves to it instead of
    // asking for a new one.
    AgentsStoredPairing? next;
    try {
      next = await store?.loadPairing();
    } catch (_) {
      next = null;
    }
    if (next != null) {
      _setPrimaryHost(next.hostId);
      if (mounted) {
        setState(() {
          _storedPairing = next;
          _localError = null;
          _busy = false;
        });
      }
      await reconnect(force: true);
      return;
    }
    _setPrimaryHost(null);
    // Drop the trust from the UI in the same frame the store loses it, so the
    // reconnect bar cannot outlive the pairing it belongs to.
    if (mounted) {
      setState(() {
        _storedPairing = null;
        _localError = null;
        _busy = false;
      });
    }
    await _rebuildController();
  }

  /// Load the persisted verbose flag once at startup. Never throws: a failure
  /// leaves the quiet default, so a normal send is unchanged.
  Future<void> _loadVerbose() async {
    await VerboseService.instance.load();
    if (mounted) setState(() => _verbose = VerboseService.instance.enabled);
  }

  void _onVerboseChanged() {
    if (mounted) setState(() => _verbose = VerboseService.instance.enabled);
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  // --- the inbound this view still owns ---------------------------------------

  void _onInbound(AgentsRelayInbound event) {
    if (!mounted) return;
    if (AgentsResumeTrace.active) {
      AgentsResumeTrace.mark('inbound ${event.runtimeType}');
    }
    if (_resumeHostTimer != null && _answersReplay(event)) {
      _onHostAnsweredAfterResume();
    }
    switch (event) {
      case AgentsRelayApprovalRequest():
        // A here.now publish is waiting on the user, and the run is blocked on
        // the executor until we answer. The imported renderer records it as an
        // `ask_user` line (through the ledger), but that card only becomes
        // tappable once the turn is idle — which it will not be while the run
        // waits. So the decision is offered here, above the chat.
        //
        // Another agent's run asked: its own view prompts, not this one
        // (review F9). A host that does not say which thread means this one.
        final forThread = event.sessionKey;
        if (forThread != null && forThread != widget.threadKey) return;
        if (event.isTakeover) {
          _onTakeoverRequest(event);
          return;
        }
        // A replayed request that is already decided, or whose run is over,
        // is history: never prompt for it (bead cowork-266).
        // Drafts (a mail, a connector call) are kept per thread, replays
        // included, so a revised draft can mark what changed (bead
        // chuk_chat-gkt9).
        final AgentsDraft? previousDraft = AgentsDraftHistory.instance
            .previousFor(widget.threadKey, event);
        AgentsDraftHistory.instance.record(widget.threadKey, event);
        if (event.replay &&
            (event.isDecided || !_ledger.isRunning(widget.threadKey))) {
          return;
        }
        // The host closed the wait itself (timeout, Stop): the SAME request
        // comes back decided. Close the open card; never prompt for it
        // (docs/WIRE_CONTRACT.md, "Closed by timeout or stop", bead B11).
        if (event.isDecided) {
          _onApprovalClosed(event);
          return;
        }
        setState(() {
          _approval = event;
          _approvalPreviousDraft = previousDraft;
          _approvalDecision = null;
          _approvalScope = null; // F1
          _takeoverVisited = false;
          _takeoverContinuing = false;
        });
        _syncWaitingForUser();
        _noteSeen(approval: event.approvalId);
      case AgentsRelaySecretRequest():
        // The model asked for keys by name and the run waits on the answer.
        // Another agent's run asked: its own view prompts, not this one.
        final forThread = event.sessionKey;
        if (forThread != null && forThread != widget.threadKey) return;
        // Names the user has set are shown as "set", never as a value.
        unawaited(SecretsService.instance.load());
        setState(() {
          _clearSecretRequest();
          _secretRequest = event;
          for (final name in event.names) {
            _secretFields[name] = TextEditingController();
          }
        });
        _syncWaitingForUser();
        _noteSeen(secret: event.requestId);
      case AgentsRelayDone():
        if (event.isReplay) return;
        if (event.sessionKey != null && event.sessionKey != widget.threadKey) {
          return;
        }
        // CHAT-80: the reply next to running work ended. Its own stream
        // shows it; the running work keeps the thread's ledger entry.
        final String sideKey = agentsSideLedgerKey(widget.threadKey);
        final AgentsRun? side = _ledger.runFor(sideKey);
        final String? doneRun = event.runId;
        if (side != null && doneRun != null && side.runId == doneRun) {
          if (_ledger.isRunning(sideKey)) {
            _ledger.finish(
              sideKey,
              finalAnswer: event.finalAnswer,
              reason: event.reason,
              runId: doneRun,
              inputReturned: event.inputReturned,
            );
          }
          return;
        }
        final AgentsRun? main = _ledger.runFor(widget.threadKey);
        if (doneRun != null &&
            main != null &&
            main.runId != null &&
            main.runId != doneRun &&
            !_ledger.isRunning(widget.threadKey)) {
          // A run this thread does not track (the work the user sent a
          // side message next to, after its entry ended): its answer comes
          // with the replay.
          _replayWhenIdle();
          return;
        }
        // The run is over: a takeover it waited on has nothing left to wait
        // for.
        _clearTakeover();
        final runtime = ChatRuntimeRegistry.instance.lookup(widget.threadKey);
        final localStreamActive =
            runtime?.isStreaming.value == true ||
            runtime?.isSending.value == true;
        // ── F1: approvals + cost ──
        _clearActionApproval();
        if (event.isBudgetExceeded) {
          _onBudgetRefused(
            event,
            ownTask:
                localStreamActive ||
                _ledger.runFor(widget.threadKey)?.taskId != null,
          );
        }
        // ── end F1 ──
        // A terminal ENDS the run, whatever else is going on. The adapter's
        // own subscription is gone after a stop or a page teardown, so this is
        // often the only listener left to see it; leaving the run open here is
        // what left the thread typing for ever (bead cowork-gnr8). Finishing
        // twice is harmless — the ledger's terminal is idempotent — and the
        // replay is still only asked for when no local stream owns the turn.
        if (_ledger.isRunning(widget.threadKey)) {
          _ledger.finish(
            widget.threadKey,
            finalAnswer: event.finalAnswer,
            reason: event.reason,
            runId: event.runId,
            startedAt: event.startedAt,
            finishedAt: event.finishedAt,
            inputReturned: event.inputReturned,
          );
          if (!localStreamActive && !event.hostNotified) {
            _requestReplay();
          } else if (localStreamActive &&
              (_replayAfterRun ||
                  _ledger.runFor(agentsSideLedgerKey(widget.threadKey)) !=
                      null)) {
            // CHAT-79/80: a note the agent sent, or work that ended next to
            // a live reply: once the stream is done, the replay draws each
            // as its own bubble.
            _replayWhenIdle();
          }
        } else if (localStreamActive || _replayAfterRun) {
          _replayWhenIdle();
        }
        if (event.hostNotified) {
          // Background runs have no manual chat stream subscription.
          _requestReplay();
          return;
        }
        // Tell the host the live completion was rendered, so a later replay does
        // not flag the run `while_away`. Best effort: a lost ack only costs a
        // redundant "Answer ready" badge, so a failure is swallowed.
        final runId = event.runId;
        if (runId != null && _controller != null && _ackedRuns.add(runId)) {
          // F1: "seen" only when the user sees this thread now; else the
          // host still pushes (to the phone) unless the user looks in time.
          _noteSeen(run: runId);
        }
        // WS-7 anti-duplicate rule, app side: the host saw a controller and
        // does not push, so if the app is in the background the toast is
        // ours. The service reads the lifecycle; in the foreground it is a
        // no-op.
        unawaited(
          AgentsNotifications.instance.onLiveDone(
            widget.threadKey,
            runId: runId,
            answer: _answerForNotification(event),
            stopped: event.wasStopped,
          ),
        );
      case AgentsRelayTaskAck():
        // The reader's half of this lives in the adapter, which turns a
        // rejection into a failed bubble. What is done HERE is the bookkeeping
        // that has to happen even when no chat stream is listening any more —
        // a task re-sent by [_resendUnacknowledged] after a reconnect, an app
        // that was restarted between the send and the answer. Without it the
        // record would stay and the same task would go out again on the next
        // pairing, for ever.
        if (event.sessionKey != null && event.sessionKey != widget.threadKey) {
          return;
        }
        if (event.isHeld) {
          _ledger.taskAcknowledged(
            widget.threadKey,
            taskId: event.taskId,
            runId: event.runId,
          );
          unawaited(
            AgentsPendingTasks.clear(
              widget.threadKey,
              event.taskId,
            ).catchError((Object _) {}),
          );
        } else {
          // Refused. The record goes either way: re-sending a frame the host
          // has already refused for a reason it will refuse it for again is
          // not a retry, it is a loop.
          unawaited(
            AgentsPendingTasks.clear(
              widget.threadKey,
              event.taskId,
            ).catchError((Object _) {}),
          );
        }
      case AgentsRelayHeartbeat(:final phase, :final retry):
        // A host that says what the run is doing (`heartbeat.phase`) feeds
        // the status line above the answer; one that does not changes
        // nothing here — the adapter already counts the heartbeat itself.
        if (phase != null) {
          final String beatKey = event.sessionKey ?? widget.threadKey;
          final AgentsRun? sideRun = _ledger.runFor(
            agentsSideLedgerKey(beatKey),
          );
          _ledger.hostPhase(
            // CHAT-80: a beat of the reply next to running work is its own.
            sideRun != null &&
                    event.runId != null &&
                    sideRun.runId == event.runId
                ? agentsSideLedgerKey(beatKey)
                : beatKey,
            phase: phase,
            tool: event.tool,
            retry: retry,
          );
        }
      case AgentsRelayDelta(:final replay) ||
          AgentsRelayReasoning(:final replay) ||
          AgentsRelayTool(:final replay) ||
          AgentsRelayFile(:final replay) ||
          AgentsRelaySubagent(:final replay):
        // The agent is moving again: an answered takeover card has said
        // "continues" long enough.
        if (!replay && _takeoverContinuing) _clearTakeover();
        // F1: the same for an answered approval card, and a new run means
        // the budget refusal before it is history.
        if (!replay) _clearAnsweredActionApproval();
        if (!replay && _budgetRefusal != null) {
          setState(() => _budgetRefusal = null);
        }
      case AgentsRelayRunError():
        if (event.sessionKey == null || event.sessionKey == widget.threadKey) {
          _clearTakeover();
        }
      // ── own browser ──
      case AgentsRelayMessage(:final replay):
        // CHAT-79: the running bubble shows the note now; after the run a
        // replay draws it as its own bubble.
        if (!replay &&
            (event.sessionKey == null ||
                event.sessionKey == widget.threadKey)) {
          _replayAfterRun = true;
        }
      case AgentsRelayRunState():
        _onBrowserTarget(event);
      // ── end own browser ──
      case AgentsRelayUser():
      case AgentsRelayContext():
      case AgentsRelayDebugContext():
      case AgentsRelayRoomTurn():
      case AgentsRelayRoomDone():
      case AgentsRelayRoomHistory():
      case AgentsRelayBrowserData():
      case AgentsRelayBrowserView():
      case AgentsRelayAutomation():
      case AgentsRelayAutomationList():
      case AgentsRelayDocuments():
      case AgentsRelaySkillsList():
      case AgentsRelaySkillProposal(): // skill proposals: SkillProposalsSource
      case AgentsRelayAgentList():
      case AgentsRelayThreadReadState(): // #117: the shell feeds the read marks
      case AgentsRelayReaction(): // CHAT-288: the transport and replay own it
      case AgentsRelayUserSaved(): // CHAT-200: the send's own stream
        // Transcript events belong to the adapter and the replay loader; room
        // and browser frames to the shell's own pages; automation frames to
        // the automations source; the agent names (agent_list) to the
        // shell's roster. Nothing to do here.
        break;
    }
  }

  void _clearSecretRequest() {
    for (final c in _secretFields.values) {
      c.dispose();
    }
    _secretFields.clear();
    _secretRequest = null;
    _secretsBusy = false;
  }

  /// Save what the user typed and answer the host. An empty field for a name
  /// that is already set keeps the stored value; an empty field for an unset
  /// name stays missing. The frame carries the request id, so the blocked run
  /// continues whatever was (not) entered.
  Future<void> _submitSecretRequest() async {
    final request = _secretRequest;
    if (request == null || _secretsBusy) return;
    setState(() => _secretsBusy = true);
    final entered = <String, String>{
      for (final e in _secretFields.entries)
        if (e.value.text.isNotEmpty) e.key: e.value.text,
    };
    try {
      if (entered.isEmpty) {
        await SecretsService.instance.answerUnchanged(request.requestId);
      } else {
        await SecretsService.instance.setMany(
          entered,
          requestId: request.requestId,
        );
      }
    } catch (_) {
      // The host times out on its own; nothing to surface.
    }
    if (!mounted) return;
    setState(_clearSecretRequest);
    _syncWaitingForUser();
  }

  /// The user does not have (or want to give) the keys: tell the host so the
  /// run continues with `missing` instead of waiting out the timeout.
  Future<void> _skipSecretRequest() async {
    final request = _secretRequest;
    if (request == null || _secretsBusy) return;
    setState(() => _secretsBusy = true);
    try {
      await SecretsService.instance.answerUnchanged(request.requestId);
    } catch (_) {
      // See above.
    }
    if (!mounted) return;
    setState(_clearSecretRequest);
    _syncWaitingForUser();
  }

  /// Answer a here.now publish approval. Idempotent: once a decision is sent
  /// the buttons are gone, so the executor never gets two answers for one
  /// publish.
  void _decideApproval(bool approved, {String? scope}) {
    final request = _approval;
    if (request == null || _approvalDecision != null) return;
    unawaited(
      _controller
          ?.sendApprovalDecision(
            approvalId: request.approvalId,
            approved: approved,
            // F1: only a card with options says what the answer covers.
            scope: request.hasOptions ? scope : null,
          )
          .catchError((Object _) {}),
    );
    setState(() {
      _approvalDecision = approved;
      // A takeover answered "done" says the agent continues until the
      // run's next frame; one answered "skip" simply goes.
      if (request.isTakeover) {
        if (approved) {
          _takeoverContinuing = true;
          _saveLoginOrigin = _saveLoginOfferFor(request) ?? _saveLoginOrigin;
        } else {
          _approval = null;
        }
      }
    });
    _syncWaitingForUser();
  }

  /// CHAT-197: the site to offer for the login vault after [request] ended
  /// "done", or null: not a login, no https origin, or already saved.
  String? _saveLoginOfferFor(AgentsRelayApprovalRequest request) {
    final String? origin = saveLoginOriginFor(request);
    if (origin == null) return null;
    final bool saved = AgentsLoginVault.instance.entries.any(
      (AgentsLoginEntry e) => e.origin == origin,
    );
    return saved ? null : origin;
  }

  /// Opens the vault sheet with the site filled in. The user types the
  /// username and the password; the offer goes once a login is saved.
  Future<void> _saveOfferedLogin() async {
    final String? origin = _saveLoginOrigin;
    if (origin == null) return;
    final AgentsLoginEntry? saved = await showLoginVaultSheet(
      context,
      vault: AgentsLoginVault.instance,
      initialOrigin: origin,
    );
    if (!mounted || saved == null) return;
    setState(() => _saveLoginOrigin = null);
  }

  /// A browser takeover from the host (`approval_request` with action
  /// `browser_takeover`, docs/WIRE_CONTRACT.md "Browser takeover").
  ///
  /// A fresh, open request shows the card. The SAME request coming back
  /// decided — the host saw the step done by itself, or the wait ran out —
  /// resolves it: "done" says the agent continues, anything else closes
  /// the card. A replayed request is history unless the run still waits.
  void _onTakeoverRequest(AgentsRelayApprovalRequest event) {
    final AgentsRelayApprovalRequest? current = _approval;
    if (event.isDecided) {
      if (current == null || current.approvalId != event.approvalId) return;
      if (event.isApproved) {
        setState(() {
          _approvalDecision = true;
          _takeoverContinuing = true;
          // The host saw the sign-in done by itself (`auto`).
          _saveLoginOrigin = _saveLoginOfferFor(current) ?? _saveLoginOrigin;
        });
        _syncWaitingForUser();
      } else {
        _clearTakeover();
      }
      return;
    }
    if (event.replay && !_ledger.isRunning(widget.threadKey)) return;
    if (current != null && current.approvalId == event.approvalId) {
      // A reconnect's replay of the card already on screen: keep what the
      // user already did with it.
      return;
    }
    setState(() {
      _approval = event;
      _approvalDecision = null;
      _takeoverVisited = false;
      _takeoverContinuing = false;
    });
    _syncWaitingForUser();
    _noteSeen(approval: event.approvalId);
  }

  /// How many 1 s checks a rendered, unseen item waits for the user to look
  /// (a little under the host's 15 s clock).
  static const int _seenWindowTicks = 14;

  /// Tells the host the user sees [run] / [approval] / [secret], now or as
  /// soon as the thread is visible within [_seenWindowTicks] seconds (F1, F2). An older
  /// controller without [AgentsSeenAckControl] gets the plain `run_ack`.
  void _noteSeen({String? run, String? approval, String? secret}) {
    final controller = _controller;
    if (controller == null) return;
    if (controller is! AgentsSeenAckControl) {
      if (run != null) {
        unawaited(controller.sendRunAck(run).catchError((Object _) {}));
      }
      return;
    }
    final String key = run != null
        ? 'run:$run'
        : approval != null
        ? 'approval:$approval'
        : 'secret:$secret';
    if (_seenSent.contains(key) || _unseen.containsKey(key)) return;
    _unseen[key] = (
      run: run,
      approval: approval,
      secret: secret,
      ticks: _seenWindowTicks,
    );
    _flushSeen();
    if (_unseen.isNotEmpty) {
      _seenTimer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => _flushSeen(tick: true),
      );
    }
  }

  void _flushSeen({bool tick = false}) {
    final Object? controller = _controller;
    if (tick) {
      for (final entry in _unseen.entries.toList()) {
        final String key = entry.key;
        final item = entry.value;
        if (item.ticks <= 0) {
          _unseen.remove(key);
        } else {
          _unseen[key] = (
            run: item.run,
            approval: item.approval,
            secret: item.secret,
            ticks: item.ticks - 1,
          );
        }
      }
    }
    if (controller is AgentsSeenAckControl &&
        _unseen.isNotEmpty &&
        AgentsNotifications.instance.isThreadVisible(widget.threadKey)) {
      for (final entry in _unseen.entries) {
        _seenSent.add(entry.key);
        unawaited(
          controller
              .sendSeenAck(
                runId: entry.value.run,
                approvalId: entry.value.approval,
                secretRequestId: entry.value.secret,
                visible: true,
              )
              .catchError((Object _) {}),
        );
      }
      _unseen.clear();
    }
    if (_unseen.isEmpty) {
      _seenTimer?.cancel();
      _seenTimer = null;
    }
  }

  /// The host closed [event] without the user's answer (timeout, Stop) and
  /// sent it again, decided. The open card for that id loses its buttons and
  /// says why; a card the user already answered keeps the answer. A closing
  /// frame for a card not on screen changes nothing.
  void _onApprovalClosed(AgentsRelayApprovalRequest event) {
    final AgentsRelayApprovalRequest? current = _approval;
    if (current == null || current.approvalId != event.approvalId) return;
    if (_approvalDecision != null) return;
    setState(() {
      _approval = event;
      _approvalDecision = event.isApproved;
    });
    _syncWaitingForUser();
  }

  /// Takes a takeover card off the thread, whatever state it was in.
  void _clearTakeover() {
    final AgentsRelayApprovalRequest? current = _approval;
    if (current == null || !current.isTakeover) return;
    setState(() {
      _approval = null;
      _approvalDecision = null;
      _takeoverVisited = false;
      _takeoverContinuing = false;
    });
    _syncWaitingForUser();
  }

  /// Tells the ledger whether this thread's run waits on a card here, so the
  /// status line above the answer says "Waiting for you" instead of counting
  /// a wait the agent is not responsible for.
  void _syncWaitingForUser() {
    final String key = widget.threadKey;
    if (key.isEmpty) return;
    final bool waiting =
        (_approval != null && _approvalDecision == null) ||
        _secretRequest != null ||
        (AgentsThreadModes.instance.questionOf(key)?.isAnswerable ?? false);
    _ledger.setWaitingForUser(key, waiting);
  }

  /// Opens the live browser view for the takeover card, in control: the
  /// user signs in or solves the check themselves while the run waits.
  Future<void> _openTakeoverBrowser() async {
    final AgentsRelayController? controller = _controller;
    if (controller == null || !controller.state.value.isPaired) return;
    if (_browserViewOpen) return;
    _browserViewOpen = true;
    setState(() => _takeoverVisited = true);
    try {
      final opener = widget.openBrowserView;
      if (opener != null) {
        await opener(context, controller, widget.threadKey);
      } else {
        await BrowserViewPage.open(
          context,
          controller,
          sessionKey: widget.threadKey,
        );
      }
    } finally {
      _browserViewOpen = false;
    }
  }

  /// Tells the user what a send of this thread could not do: its files
  /// cannot go to the host as they are, so nothing was sent.
  void _onSendNotice(AgentsSendNotice notice) {
    if (!mounted || notice.sessionKey != widget.threadKey) return;
    switch (notice.kind) {
      case AgentsSendNoticeKind.attachmentsRefused:
        final String text = agentsAttachmentRefusalLabel(
          AppLocalizations.of(context),
          notice.failure,
          name: notice.name,
        );
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  /// Copies the WHOLE thread to the clipboard for debugging (bd cowork-338):
  /// the full transcript, every tool call and command, every artifact, and the
  /// collected `debug_context` payloads, as one structured JSON blob.
  ///
  /// The export itself lives in [ChatDebugExport] so the shell's top-right
  /// action and this view run the same code. Public so a caller holding a
  /// `GlobalKey<AgentsThreadViewState>` can fire it.
  Future<void> copyFullChat() async {
    final note = await ChatDebugExport.copyToClipboard(
      threadKey: widget.threadKey,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(note)));
  }

  /// The ledger is the run's truth: it knows a run is in flight whether this
  /// client started it or adopted it from a `run_state` header.
  bool _running = false;

  /// The threads [AgentsThreadView.onRunStateChanged] last heard as running.
  final Set<String> _reportedRunning = <String>{};

  /// Tells the shell about every thread whose run started or ended, not only
  /// the one on screen (CHAT-256). Before, only the open thread's change was
  /// reported, and a switch reset [_running] without a report: a run that
  /// ended while another thread was open kept its agent "working" in the
  /// sidebar for good, and one that started there never showed.
  void _reportRunStates() {
    final Set<String> now = _ledger.runningSessions.toSet();
    final List<String> ended = _reportedRunning.difference(now).toList();
    final List<String> started = now.difference(_reportedRunning).toList();
    _reportedRunning
      ..removeAll(ended)
      ..addAll(started);
    final void Function(String, bool)? report = widget.onRunStateChanged;
    if (report == null) return;
    for (final String key in ended) {
      report(key, false);
    }
    for (final String key in started) {
      report(key, true);
    }
  }

  DateTime? _lastObservedRunActivity;

  void _onLedgerChanged() {
    if (!mounted) return;
    _reportRunStates();
    final running = _ledger.isRunning(widget.threadKey);
    final bool runningChanged = running != _running;
    if (runningChanged) {
      setState(() => _running = running);
      if (!running) {
        _onRunClosed();
        _clearTakeover();
      }
    }
    final DateTime? ownActivity = _ledger
        .runFor(widget.threadKey)
        ?.lastActivity;
    if (runningChanged ||
        (ownActivity != null && ownActivity != _lastObservedRunActivity)) {
      _lastObservedRunActivity = ownActivity;
      widget.onActivity?.call(widget.threadKey, ownActivity ?? DateTime.now());
    }
    _syncRevision();
  }

  /// A run just ended and left the thread with nothing to show. Never silence:
  /// the reader must be able to tell "stopped" from "still thinking" (bead
  /// cowork-gnr8), so the same line the replay loader writes for the host's
  /// stored terminal is written here for the live one.
  ///
  /// It also puts the composer back to the send target. The wording of the
  /// line is shared with the loader, so the host's copy of the same line folds
  /// into this one on the next replay instead of doubling it
  /// (`appendWithoutRepeats` compares sender and text).
  void _onRunClosed() {
    final key = widget.threadKey;
    // After the frame, not on a timer: a timer would outlive the tree, and the
    // work here is only ever a follow-up to a run that is already over.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.threadKey != key) return;
      final run = _ledger.runFor(key);
      if (run == null || run.running) return;
      _releaseStaleComposer(key);
      final outcome = run.outcome;
      if (outcome == null || !run.endedWithoutAnswer) return;
      // Queued, not failed: the stream said so already.
      if (run.reason == kAgentsQueuedReason) return;
      final notice = run.endNotice;
      if (notice == null) return;
      // An open chat stream ends its own turn with this line (CHAT-122);
      // writing it here as well would put it in the thread twice.
      if (StreamingManager().isStreaming(key)) return;
      // Appended to what is on disk. If the imported screen saves the turn it
      // was drawing a moment later, its save wins and the line is simply not
      // there — the host's own copy of it comes back with the next replay,
      // where the loader writes the same wording (`agentsRunEndNotice`).
      unawaited(_loader.appendNotice(key, notice));
    });
  }

  /// The composer goes back to the send target when the run is over.
  ///
  /// The imported screen reads its send-in-flight flag from the thread's
  /// [ChatRuntime], and clears it when the stream finalizes. A stream that was
  /// cancelled instead — the page was disposed while the answer was still
  /// coming — never finalizes, so the flag stays up and the next mount of the
  /// screen shows the red stop target on a thread where nothing runs. The run
  /// is over here, so the flag has nothing left to protect.
  void _releaseStaleComposer(String key) {
    final runtime = ChatRuntimeRegistry.instance.lookup(key);
    if (runtime == null) return;
    if (!runtime.isSending.value && !runtime.isStreaming.value) return;
    // A local stream that is still live owns the turn; leave it alone.
    if (StreamingManager().isStreaming(key)) return;
    runtime.endStream();
  }

  /// The run for [sessionKey] has produced nothing for the ledger's ceiling.
  /// Ask the host what happened to it: the `run_state` header of the answer
  /// either revives the run (the host is still on it) or reconciles it away.
  /// If nothing answers, the ledger's own grace declares it lost.
  void _onRunSilent(String sessionKey) {
    if (!mounted || sessionKey != widget.threadKey) return;
    _requestReplay();
  }

  /// The thread is being opened. A run the ledger still draws as live is
  /// checked against what the host says before the dots come back.
  ///
  /// While paired the check is the replay this view asks for anyway: its
  /// `run_state` header either adopts the run or reconciles it away. With no
  /// socket there is nobody to ask, so a run that has produced nothing for
  /// longer than the ceiling is declared lost rather than animated again.
  void _reconcileOnOpen() {
    final key = widget.threadKey;
    final run = _ledger.runFor(key);
    if (run == null || !run.running) return;
    if (_controller?.state.value.isPaired ?? false) return;
    if (DateTime.now().difference(run.lastActivity) < AgentsRunLedger.ceiling) {
      return;
    }
    _ledger.markLost(key);
  }

  void _onLoaderChanged() {
    if (!mounted) return;
    // A delta replay found no local rows to append to: the loader forgot the
    // cursor, and this view asks for the whole thread again (review F2).
    if (_loader.takeReplayWanted(widget.threadKey)) _requestReplay();
    // A run that finished while nobody was attached just replayed into this
    // thread: the answer is on screen, so the host's notification row is
    // consumed and any OS toast for the thread is cleared (WS-7). Acted on
    // ONCE: the flag is cleared first (it notifies, and re-entry sees it
    // down), so a later loader change does not cancel a fresh toast for the
    // next run (review F8). The run id lets a second answer be told from a
    // re-replay of the first (review F7).
    if (_loader.answerReadyFor(widget.threadKey)) {
      final String? runId = _loader.answerReadyRunFor(widget.threadKey);
      _loader.clearAnswerReady(widget.threadKey);
      unawaited(
        AgentsNotifications.instance.onAnswerReplayed(
          widget.threadKey,
          runId: runId,
        ),
      );
    }
    _syncRevision();
  }

  /// The chat cache changed. Remount the screen ONLY when this thread's rows
  /// arrived after it had already mounted with nothing — the cold-start miss.
  ///
  /// Three conditions, all of them load-bearing:
  ///  * the event names THIS thread (a bulk event, id null, names every one);
  ///  * the screen currently has no rows, so nothing on screen is lost;
  ///  * no run is in flight — the same guard [_syncRevision] uses, and for the
  ///    same reason: a remount would eat the answer streaming in right now.
  void _onChatStoreChanged(String? changedId) {
    if (!mounted) return;
    final key = widget.threadKey;
    if (key.isEmpty) return;
    if (changedId != null && changedId != key) return;
    if (_ledger.isRunning(key)) return;
    final chat = ChatStorageService.getChatById(key);
    if (chat == null || !chat.isFullyLoaded || chat.messages.isEmpty) return;
    if (!_screenIsEmpty) return;
    // The composer's draft goes on to the new screen.
    AgentsThreadComposer.markRemount(widget.threadKey);
    setState(() {
      _cacheRevision++;
      _screenGeneration++;
    });
  }

  /// Whether the screen on the tree is showing an empty transcript. The
  /// imported screen owns its rows; what this view can say is that it has
  /// painted no revision of them yet, which is exactly the mount-on-a-miss
  /// case the remount is for.
  bool get _screenIsEmpty =>
      !_mountedWithRows && _revision == _revisionAtMount && _cacheRevision == 0;

  /// Adopt a new replay revision — but never while a run is in flight: the
  /// remount would throw away the answer streaming into the screen right now.
  /// The ledger notifies when the run ends, and this runs again.
  void _syncRevision() {
    final revision = _loader.revisionFor(widget.threadKey);
    if (revision == _revision) return;
    if (_ledger.isRunning(widget.threadKey)) {
      AgentsResumeTrace.mark('replay revision $revision held: run in flight');
      return;
    }
    AgentsResumeTrace.mark('replay revision $revision painted (remount)');
    // The composer's draft goes on to the new screen.
    AgentsThreadComposer.markRemount(widget.threadKey);
    setState(() {
      _revision = revision;
      _screenGeneration++;
    });
  }

  // --- build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // checkpoints: "Wait until <Agent> is done" names the agent.
    final String? checkpointAgent = widget.agent?.name;
    if (widget.threadKey.isNotEmpty && checkpointAgent != null) {
      agentsThreadAgentNames[widget.threadKey] = checkpointAgent;
    }
    final controller = _controller;
    return ValueListenableBuilder<AgentsRelayState>(
      valueListenable: controller?.state ?? _startupState,
      builder: (context, state, _) {
        final connected = state.phase == AgentsRelayPhase.paired;
        _publishLink(_linkReportFor(state));
        final approval = _approval;
        final secretRequest = _secretRequest;
        final automations = _automations.liveForSession(widget.threadKey);
        final showAutomations = connected && automations.isNotEmpty;
        // Keep the renderer at the same keyed position across connection
        // changes: local history, scroll position and drafts remain available.
        final bool desktop = _useDesktopChat(context);
        final bool showCards =
            showAutomations &&
            widget.onTogglePanel == null &&
            !_automationsCollapsed &&
            (desktop || MobileChatPreferences.instance.showActivity);
        // The desktop header floats over the top of the chat on a fade from
        // the page colour, as the phone's top bar does: the messages scroll
        // up behind it and disappear before they reach a chip. Only the
        // first row starts below the header's row, so nothing covers it.
        final Widget chat = _buildChat(
          context,
          desktopTopInset: desktop ? kAgentsThreadHeaderInset : 0,
        );
        final Widget body = desktop
            ? Stack(
                children: [
                  Positioned.fill(child: chat),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _buildHeader(
                      context,
                      state,
                      showAutomations ? automations : null,
                    ),
                  ),
                ],
              )
            : chat;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!desktop && _hasBarAboveChat) SizedBox(height: widget.topInset),
            if (connected &&
                approval != null &&
                !approval.isTakeover &&
                !approval.hasOptions) // F1: those draw in the transcript
              _buildApprovalBar(context, approval),
            if (connected && secretRequest != null)
              _buildSecretRequestBar(context, secretRequest),
            if (showCards) _buildAutomationCards(context, automations),
            Expanded(key: const ValueKey('persistent-chat'), child: body),
            if (_useDesktopChat(context) &&
                !connected &&
                controller != null &&
                // The status panel carries the product actions; only the
                // developer's same-machine row still needs the bar there.
                (!_showsEmptyState || widget.devHostUrl.isNotEmpty) &&
                _showConnectBar)
              _buildConnectBar(context, state),
          ],
        );
      },
    );
  }

  // --- the header ------------------------------------------------------------

  /// The top bar of a desktop thread, the phone's in desktop form: the
  /// agent (face, name, status) on the left; Documents, Call and Screen on
  /// the right; the shell's other actions behind "…"
  /// ([AgentsThreadView.menuActions]).
  ///
  /// [automations] is null when there is nothing running, which is what hides
  /// the chip.
  Widget _buildHeader(
    BuildContext context,
    AgentsRelayState state,
    List<AgentsAutomation>? automations,
  ) {
    final bool threadOpen = widget.threadKey.isNotEmpty;
    return AgentsThreadHeader(
      agent: threadOpen ? widget.agent : null,
      onOpenAgent: widget.onOpenAgent,
      profiles: widget.profiles,
      showScreenTarget: threadOpen,
      onOpenScreen: widget.onOpenAgentScreen,
      // own browser: that browser has no screen here.
      usesUserBrowser: _browserTarget == kBrowserTargetUserBrowser,
      connection: switch (state.phase) {
        AgentsRelayPhase.paired => AgentsThreadConnection.live,
        AgentsRelayPhase.connecting ||
        AgentsRelayPhase.pairing ||
        AgentsRelayPhase.idle => AgentsThreadConnection.connecting,
        AgentsRelayPhase.error ||
        AgentsRelayPhase.closed => AgentsThreadConnection.down,
      },
      // A device with no pairing reconnects nowhere: the status panel and the
      // connect bar carry its way in.
      onReconnect: _storedPairing == null
          ? null
          : () => unawaited(reconnect(force: true)),
      automationLabel: automations == null
          ? null
          : _automationLabel(automations),
      automationPaused:
          automations != null &&
          automations.length == 1 &&
          automations.first.isPaused,
      automationExpanded: !_automationsCollapsed,
      onToggleAutomations: automations == null
          ? null
          : () =>
                setState(() => _automationsCollapsed = !_automationsCollapsed),
      // A thread's documents: none before a thread is open.
      onOpenDocuments: threadOpen ? () => _openDocuments(context) : null,
      // The shell decides what the menu holds: with no agent selected it
      // is only Copy full chat, whose export still says what the link is
      // doing.
      onTogglePanel: widget.onTogglePanel,
      panelOpen: widget.panelOpen,
      menuActions: <AgentsThreadAction>[
        ...widget.menuActions,
        // checkpoints: the thread's pins of the agent's files.
        if (threadOpen)
          AgentsThreadAction(
            icon: Icons.history,
            tooltip: AppLocalizations.of(context)?.ckTitle ?? 'Checkpoints',
            onPressed: () => unawaited(openCheckpoints()),
          ),
      ],
    );
  }

  // ── checkpoints ──
  /// Opens the "Checkpoints" sheet of this thread. Public so the phone's
  /// "…" chip (the shell) can open it.
  Future<void> openCheckpoints() {
    final String key = widget.threadKey;
    if (key.isEmpty) return Future<void>.value();
    return showAgentsCheckpointsSheet(
      context,
      sessionKey: key,
      agentName: widget.agent?.name ?? '',
    );
  }
  // ── end checkpoints ──

  /// One automation reads as itself; several read as a count, because the
  /// chip has room for one name and no more.
  String _automationLabel(List<AgentsAutomation> automations) {
    if (automations.length > 1) return '${automations.length} automations';
    final a = automations.first;
    return '${a.name} · ${a.isPaused ? 'Paused' : 'Active'}';
  }

  void _openDocuments(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => ChatDocumentsPanel(
        sessionKey: widget.threadKey,
        controller: _controller,
      ),
    );
  }

  /// The imported chuk_chat renderer. Everything Agents-specific about it is in
  /// these arguments:
  ///
  ///  * `selectedChatId` is the thread key, so the screen's chat id, the
  ///    executor's session key and the cache row all name one thing.
  ///  * `toolCallingEnabled` / `toolDiscoveryMode` are **false**: the host runs
  ///    every tool, the client must never dispatch one.
  ///  * the three "show" flags follow the verbose toggle — quiet by default,
  ///    full log on demand.
  Widget _buildChat(BuildContext context, {double desktopTopInset = 0}) {
    // Do not mount the screen before the cache is readable: it would look its
    // thread up, miss, and throw the history away for the rest of the session
    // (see [_cacheReady]). Deliberately blank rather than a spinner — the wait
    // is a frame or two, and a spinner that flashes on every launch reads as
    // trouble.
    // No thread selected (a first launch with no roster and no host). The
    // shell no longer invents a placeholder key, so there is nothing to open;
    // mounting the screen on an empty id would give the cache a row nobody
    // asked for and a replay cursor for a conversation that does not exist.
    // The shell's status panel says what is going on instead: an empty chat
    // area read as a broken app (the "blank Agents window").
    if (widget.threadKey.isEmpty) {
      return widget.emptyState ?? const SizedBox.expand();
    }
    if (!_cacheReady) return const SizedBox.expand();
    final config = widget.shellConfig;
    // The screen reads its rows once, on mount (and on a `selectedChatId`
    // change). A replay that rewrote the cache of the thread on screen bumps
    // the generation, which changes the key, which remounts it on fresh rows.
    // A thread switch keeps the key (see [_screenGeneration]).
    final key = ValueKey<String>('agents-chat-$_screenGeneration');
    final bool desktop = _useDesktopChat(context);
    // A browser takeover is part of the run, so it sits where the run is: in
    // the transcript, after the last message. It scrolls with the messages,
    // covers none of them, and leaves the run status in view.
    final AgentsRelayApprovalRequest? approval = _approval;
    final Widget? takeover = approval != null && approval.isTakeover
        ? _buildTakeoverCard(context, approval, dense: desktop)
        : _transcriptCards(context, dense: desktop); // F1
    // The user's bubbles take the agent's colour (CHAT-52).
    Widget withAccent(Widget chat) =>
        AgentThreadAccent(agentId: widget.agent?.id, child: chat);
    // One rule for both layouts (CHAT-287): the phone and the desktop draw
    // the same transcript, only sized for the screen.
    final ({bool showToolCalls, bool showThinking}) show =
        agentsTranscriptFlags(
          verbose: _verbose,
          preferences: MobileChatPreferences.instance,
        );
    if (desktop) {
      return withAccent(
        ChukChatUIDesktop(
          key: key,
          onToggleSidebar: _noopToggleSidebar,
          selectedChatId: widget.threadKey,
          onChatIdChanged: _onChatIdChanged,
          isSidebarExpanded: false,
          isCompactMode: false,
          showReasoningTokens: show.showThinking,
          // An Agents answer names no model and no provider (CHAT-256); the
          // bubble drops them in an Agents thread whatever this says.
          showModelInfo: false,
          showTps: false,
          showToolCalls: show.showToolCalls,
          toolCallingEnabled: false,
          toolDiscoveryMode: false,
          autoSendVoiceTranscription:
              config?.autoSendVoiceTranscription ?? false,
          onOpenModelSettings: widget.onOpenModelScreen == null
              ? null
              : () async => widget.onOpenModelScreen!(),
          agentsThread: true,
          agentsTitle: widget.title,
          topInset: desktopTopInset,
          transcriptFooter: takeover,
          hostRunActive: _ledger.isRunning(widget.threadKey),
          composerAbove: _composerAbove(dense: true),
          composerSeat: _composerSeat(context, dense: true),
          unreadSince: widget.unreadSince,
          onUnreadSeen: widget.onUnreadSeen,
        ),
      );
    }
    return withAccent(
      ChukChatUIMobile(
        key: key,
        messengerMode: true,
        hostRunActive: _ledger.isRunning(widget.threadKey),
        // Reserve chrome inside the scrollable, not above its viewport: messages
        // can pass behind the floating contact pill like the messenger reference.
        // Action-required bars remain below the header and own their inset.
        topInset: _hasBarAboveChat ? 0 : widget.topInset,
        transcriptFooter: takeover,
        composerAbove: _composerAbove(dense: false),
        composerSeat: _composerSeat(context, dense: false),
        agentsTitle: widget.title,
        unreadSince: widget.unreadSince,
        onUnreadSeen: widget.onUnreadSeen,
        onToggleSidebar: _noopToggleSidebar,
        selectedChatId: widget.threadKey,
        onChatIdChanged: _onChatIdChanged,
        isSidebarExpanded: false,
        showReasoningTokens: show.showThinking,
        showModelInfo: false,
        showTps: false,
        showToolCalls: show.showToolCalls,
        toolCallingEnabled: false,
        toolDiscoveryMode: false,
        autoSendVoiceTranscription: config?.autoSendVoiceTranscription ?? false,
      ),
    );
  }

  /// Whether a bar (an approval or a secret request) sits above the phone
  /// chat. The bar then owns the header inset; the takeover card does not
  /// count, because it lives inside the transcript.
  bool get _hasBarAboveChat {
    final AgentsRelayApprovalRequest? approval = _approval;
    return (approval != null && !approval.isTakeover && !approval.hasOptions) ||
        _secretRequest != null;
  }

  /// The sidebar is the shell's (the Agents roster), not the chat screen's.
  void _noopToggleSidebar() {}

  /// Agents's chat id is the thread key and never changes under the screen, so
  /// this only keeps the shared selection pointer honest.
  void _onChatIdChanged(String? id) {
    ChatStorageService.selectedChatId = id ?? widget.threadKey;
  }

  /// Desktop chrome for desktop, web and tablets; the phone layout only for a
  /// real phone-sized mobile screen. Same rule as chuk's `root_wrapper_io`
  /// ([MobileLayout.isPhoneSize] on a touch device).
  bool _useDesktopChat(BuildContext context) {
    if (widget.phoneLayout) return false;
    if (kPlatformMobile) return false;
    if (!MobileLayout.isTouchPlatform) return true;
    return !MobileLayout.isPhone(context);
  }

  // --- how the connection shows -----------------------------------------------

  /// The connection is not something the user manages. Once paired the socket
  /// is simply up, it comes back on its own after a drop, and the app never
  /// waits to be told to reconnect — so the whole state is the small dot in the
  /// header: nothing sits on top of the chat, and a connect in flight no longer
  /// draws a progress bar either. A bar that appears for a second on every
  /// launch reads as breakage; the dot does not (bead cowork-y6q).

  /// Whether the bottom bar has anything worth saying.
  ///
  /// A device with no pairing needs the code form — that is the one case where
  /// the user must act. A paired device reconnects by itself, so the bar earns
  /// its place only once that has visibly failed, or once the user disconnected
  /// on purpose. Anything in between is chatter about a socket that is already
  /// on its way back.
  /// The shell's status panel is on screen in place of the chat.
  bool get _showsEmptyState =>
      widget.threadKey.isEmpty && widget.emptyState != null;

  /// What the link is, in the words the shell's status panel uses. The
  /// bottom bar's own rule ([_showConnectBar]) decides when "connecting"
  /// becomes "offline": after a few failed tries, or a manual disconnect.
  AgentsLinkReport _linkReportFor(AgentsRelayState state) {
    if (!_pairingLoaded) return AgentsLinkReport.initial;
    final bool busy = _busy || _rebuildingForResume;
    if (_storedPairing == null) {
      return AgentsLinkReport(
        AgentsLinkState.unpaired,
        busy: _busy,
        message:
            _localError ??
            (state.phase == AgentsRelayPhase.error
                ? 'Pairing did not work. Scan the code on your computer again.'
                : null),
      );
    }
    if (_controller != null && state.phase == AgentsRelayPhase.paired) {
      return const AgentsLinkReport(AgentsLinkState.connected);
    }
    // "Offline" only when it is true: the user disconnected, or the relay
    // says the host is not there. A link that fails to dial is still
    // "connecting" (CHAT-220).
    if (_manuallyDisconnected || _isHostOffline) {
      final String? error = _localError;
      return AgentsLinkReport(
        AgentsLinkState.offline,
        busy: busy,
        // The panel already says "make sure it is on"; only a different,
        // more specific sentence is worth a second line.
        message: error == _kComputerAway ? null : error,
      );
    }
    return AgentsLinkReport(AgentsLinkState.connecting, busy: busy);
  }

  /// Hands [report] to the shell after this frame, once per change.
  void _publishLink(AgentsLinkReport report) {
    final ValueNotifier<AgentsLinkReport>? sink = widget.linkReport;
    if (sink == null || report == _publishedLink) return;
    _publishedLink = report;
    if (_linkWriteQueued) return;
    _linkWriteQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _linkWriteQueued = false;
      final AgentsLinkReport? latest = _publishedLink;
      if (!mounted || latest == null) return;
      widget.linkReport?.value = latest;
    });
  }

  bool get _showConnectBar {
    if (_storedPairing == null) return true;
    return _manuallyDisconnected || _failedReconnects >= 3 || _isHostOffline;
  }

  // --- the standing secret request --------------------------------------------

  /// One field per name the model asked for. A name already set shows a
  /// "set" badge and may be left blank; values are typed obscured and go
  /// nowhere but [SecretsService]. Skip answers `missing` for the open names.
  Widget _buildSecretRequestBar(
    BuildContext context,
    AgentsRelaySecretRequest request,
  ) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: ValueListenableBuilder<List<String>>(
          valueListenable: SecretsService.instance.names,
          builder: (context, setNames, _) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    AppIcon(
                      Icons.key_outlined,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'The agent needs API keys',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (request.purpose.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    request.purpose,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                for (final name in request.names)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TextField(
                      key: ValueKey<String>('secret-field-$name'),
                      controller: _secretFields[name],
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      enabled: !_secretsBusy,
                      decoration: InputDecoration(
                        labelText: name,
                        isDense: true,
                        border: const OutlineInputBorder(),
                        helperText: setNames.contains(name)
                            ? 'Already set. Leave blank to keep it.'
                            : null,
                        suffixIcon: setNames.contains(name)
                            ? const AppIcon(Icons.check, size: 18)
                            : null,
                      ),
                      onSubmitted: (_) => _submitSecretRequest(),
                    ),
                  ),
                Text(
                  'The agent never sees a value; outputs show '
                  '[REDACTED:NAME]. Values under 8 characters are not masked.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilledButton(
                      onPressed: _secretsBusy ? null : _submitSecretRequest,
                      child: const Text('Save keys'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _secretsBusy ? null : _skipSecretRequest,
                      child: const Text('Skip'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // --- this thread's automations -----------------------------------------------

  void _onAutomationsChanged() {
    if (mounted) setState(() {});
  }

  /// The active and paused automations of this thread, with Pause / Resume /
  /// Cancel — the list the header's chip opens. Nothing changes until the
  /// host's event lands; the source folds it and this view repaints.
  Widget _buildAutomationCards(
    BuildContext context,
    List<AgentsAutomation> automations,
  ) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final a in automations)
            AutomationCard(
              key: ValueKey<String>('thread-automation-${a.id}'),
              automation: a,
              compact: true,
              onPause: () => _automations.control(a.id, 'pause'),
              onResume: () => _automations.control(a.id, 'resume'),
              onCancel: () => _automations.control(a.id, 'cancel'),
            ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  // --- the browser takeover ---------------------------------------------------

  Widget _buildTakeoverCard(
    BuildContext context,
    AgentsRelayApprovalRequest request, {
    required bool dense,
  }) {
    final AgentsRelayController? controller = _controller;
    final bool canOpen = controller != null && controller.state.value.isPaired;
    return AgentsTakeoverCard(
      request: request,
      agentName: widget.title ?? widget.agent?.name ?? '',
      stage: _takeoverContinuing
          ? AgentsTakeoverStage.continuing
          : AgentsTakeoverStage.waiting,
      visited: _takeoverVisited,
      onOpenBrowser: canOpen ? () => unawaited(_openTakeoverBrowser()) : null,
      onDone: () => _decideTakeover(true),
      onSkip: () => _decideTakeover(false),
      dense: dense,
    );
  }

  /// Answers the takeover card. With no relay controller, or one that is not
  /// paired right now, the answer cannot reach the host, so the card stays
  /// and the run keeps waiting on the user; a short notice says why.
  void _decideTakeover(bool approved) {
    // A controller whose socket is closed or reconnecting cannot deliver the
    // answer either: the send would fail silently, the card would go and the
    // host would keep waiting. Treat it like no controller at all.
    final AgentsRelayController? controller = _controller;
    if (controller == null || !controller.state.value.isPaired) {
      AppNotifications.show(
        context,
        'Not connected to your computer — try again when it is back',
        duration: const Duration(seconds: 3),
      );
      return;
    }
    _decideApproval(approved);
  }

  // ── F1: approvals + cost ──────────────────────────────────────────────────

  /// What sits at the end of the transcript besides a takeover: a per-action
  /// approval card, a budget refusal, a budget warning. Null when there is
  /// none, so the screen keeps no empty footer.
  Widget? _transcriptCards(BuildContext context, {required bool dense}) {
    final AgentsBudgetWarning? warning = AgentsBudgetNotices.instance.forThread(
      widget.threadKey,
    );
    final refusal = _budgetRefusal;
    // own browser
    final UserBrowserNotice? browserNotice = _userBrowserNotice();
    final String? saveLogin = _saveLoginOrigin;
    final List<Widget> cards = <Widget>[
      // CHAT-197: "Save login for <site>" after a finished login takeover.
      if (saveLogin != null)
        AgentsSaveLoginOffer(
          origin: saveLogin,
          dense: dense,
          onSave: () => unawaited(_saveOfferedLogin()),
          onDismiss: () => setState(() => _saveLoginOrigin = null),
        ),
      // ── own browser ──
      if (browserNotice != null)
        AgentsUserBrowserNoticeView(
          notice: browserNotice,
          dense: dense,
          onSetUp: () => unawaited(
            showUserBrowserSetupSheet(
              context,
              agentId: _userBrowserAgentId,
              service: _userBrowserService,
            ),
          ),
          // ── browser resume ──
          onAllowAgain: _userBrowserService.userBrowserResumeSupported
              ? () => unawaited(
                  allowUserBrowserAgain(context, _userBrowserService),
                )
              : null,
          allowAgainBusy: _userBrowserService.resumingUserBrowser,
          // ── end browser resume ──
        ),
      // ── end own browser ──
      if (warning != null)
        AgentsBudgetWarningNotice(
          warning: warning,
          onDismiss: () =>
              AgentsBudgetNotices.instance.dismiss(widget.threadKey),
        ),
      if (refusal != null)
        AgentsBudgetRefusalCard(
          message: refusal.message,
          dense: dense,
          onRunAnyway: refusal.prompt == null ? null : _runAnyway,
          onChangeBudget: _openBudgetSheet,
        ),
      // An answered question, as the user's own bubble, while its run goes
      // on (the in-time answer is not a transcript row of its own).
      if (_answeredQuestion() case final AgentsQuestionRequest answered)
        AgentsQuestionAnsweredBubble(request: answered),
      // ── skill proposals ──
      // "Save as skill?" The run does not wait on it, so it stays after the
      // run ended until the user answers (docs/WIRE_CONTRACT.md, "Skill
      // proposals").
      for (final SkillProposalEntry entry in _skillProposals.forThread(
        widget.threadKey,
      ))
        AgentsSkillProposalCard(
          key: ValueKey<String>('skill-proposal-${entry.proposalId}'),
          entry: entry,
          dense: dense,
          onDecide:
              ({
                required bool accept,
                String? name,
                String? description,
                String? body,
              }) => _skillProposals.decide(
                entry.proposalId,
                accept: accept,
                name: name,
                description: description,
                body: body,
              ),
        ),
      // ── end skill proposals ──
    ];
    if (cards.isEmpty) return null;
    if (cards.length == 1) return cards.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 0; i < cards.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
          cards[i],
        ],
      ],
    );
  }

  /// Answers a per-action approval card with one of the host's options.
  /// `deny` is a no for this call; every other option allows it and says how
  /// far (docs/WIRE_CONTRACT.md, "Per-action approvals").
  void _decideActionApproval(String option) {
    final AgentsRelayApprovalRequest? request = _approval;
    if (request == null || _approvalDecision != null) return;
    // A closed socket would drop the answer while the card went away and the
    // host kept waiting. Treat it like no controller at all.
    final AgentsRelayController? controller = _controller;
    if (controller == null || !controller.state.value.isPaired) {
      AppNotifications.show(
        context,
        AppLocalizations.of(context)?.approvalNotConnected ??
            'Not connected to your computer. Try again when it is back.',
        duration: const Duration(seconds: 3),
      );
      return;
    }
    final bool approved = option != AgentsRelayApprovalRequest.scopeDeny;
    AgentsThreadModes.instance.approvalAnswered(
      request.sessionKey ?? widget.threadKey,
      request.approvalId,
    );
    void record() => _ledger.decideApproval(
      request.sessionKey ?? widget.threadKey,
      request.approvalId,
      approved: approved,
      scope: option,
      site: request.site,
    );
    if (option == AgentsRelayApprovalRequest.scopeAlwaysPrefix) {
      // "Always allow git push": the typed decision has no remember_prefix,
      // so the frame goes out whole (docs/WIRE_CONTRACT.md, "Shell command
      // rules"). The run records the answer once the frame left.
      setState(() {
        _approvalDecision = true;
        _approvalScope = option;
      });
      _syncWaitingForUser();
      unawaited(
        _sendWholeApprovalDecision(
          request,
          approved: true,
          scope: option,
          rememberPrefix: approvalCommandPrefix(request),
          onSent: record,
        ),
      );
      return;
    }
    _decideApproval(approved, scope: option);
    record();
    setState(() => _approvalScope = option);
  }

  /// Sends a whole `approval_decision` frame (the fields the typed
  /// controller method lacks). The card already shows the answer; when the
  /// frame cannot be sent the answer is taken back, the approval waits on
  /// the user again and the user learns why, so the host never waits on an
  /// answer that never left.
  Future<void> _sendWholeApprovalDecision(
    AgentsRelayApprovalRequest request, {
    required bool approved,
    String? scope,
    String? rememberPrefix,
    String? feedback,
    bool planReview = false,
    VoidCallback? onSent,
  }) async {
    final bool ok = await AgentsThreadModes.instance.sendApprovalDecision(
      approvalId: request.approvalId,
      approved: approved,
      scope: scope,
      rememberPrefix: rememberPrefix,
      feedback: feedback,
    );
    if (ok) {
      onSent?.call();
      return;
    }
    _reopenApproval(request, planReview: planReview);
  }

  /// An answer to [request] did not leave: the card is open again.
  void _reopenApproval(
    AgentsRelayApprovalRequest request, {
    bool planReview = false,
  }) {
    AgentsThreadModes.instance.approvalReopened(
      request.sessionKey ?? widget.threadKey,
      request.approvalId,
      planReview: planReview,
    );
    if (!mounted || _approval?.approvalId != request.approvalId) return;
    setState(() {
      _approvalDecision = null;
      _approvalScope = null;
    });
    _syncWaitingForUser();
    AppNotifications.show(
      context,
      AppLocalizations.of(context)?.approvalNotConnected ??
          'Not connected to your computer. Try again when it is back.',
      duration: const Duration(seconds: 3),
    );
  }

  // ── agent modes ──────────────────────────────────────────────────────────

  void _onModesChanged() {
    if (!mounted) return;
    setState(() {});
    _syncWaitingForUser();
  }

  /// The latest question of this thread, once answered, while its run goes
  /// on. Null otherwise.
  AgentsQuestionRequest? _answeredQuestion() {
    final AgentsQuestionRequest? q = AgentsThreadModes.instance.questionOf(
      widget.threadKey,
    );
    if (q == null || !q.isAnswered || q.answers.isEmpty) return null;
    return _ledger.isRunning(widget.threadKey) ? q : null;
  }

  /// The goal strip, the todo card and the sandbox
  /// banner, above the composer.
  Widget? _composerAbove({required bool dense}) {
    if (widget.threadKey.isEmpty) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AgentsModeBar(
          threadKey: widget.threadKey,
          dense: dense,
          onGoalControlFailed: () {
            if (!mounted) return;
            AppNotifications.show(
              context,
              AppLocalizations.of(context)?.agentsNotConnected ??
                  'Not connected to your computer. Try again when it is back.',
              duration: const Duration(seconds: 3),
            );
          },
        ),
        // CHAT-198: the files of a send going out to the host, per file,
        // right above the composer that sent them (not above the chat).
        AgentsUploadStrip(sessionKey: widget.threadKey),
      ],
    );
  }

  /// What takes the composer's seat while the run waits on the user: a plan
  /// review, a per-action approval, or a question. Null keeps the composer.
  Widget? _composerSeat(BuildContext context, {required bool dense}) {
    if (widget.threadKey.isEmpty) return null;
    final AgentsRelayApprovalRequest? approval = _approval;
    if (approval != null && approval.hasOptions && !approval.isTakeover) {
      if (approval.isPlanReview) {
        return AgentsPlanReviewCard(
          key: ValueKey<String>('plan-review-${approval.approvalId}'),
          request: approval,
          decision: _approvalDecision,
          dense: dense,
          maxPlanHeight: dense ? 360 : 240,
          onDecide: _decidePlanReview,
        );
      }
      return AgentsActionApprovalCard(
        key: ValueKey<String>('approval-${approval.approvalId}'),
        request: approval,
        agentName: widget.title ?? widget.agent?.name ?? '',
        decision: _approvalScope,
        dense: dense,
        previousDraft: _approvalPreviousDraft,
        onSelect: _decideActionApproval,
        // Enter / Esc on a desktop keyboard.
        keyboardShortcuts: dense,
      );
    }
    final AgentsQuestionRequest? question = AgentsThreadModes.instance
        .questionOf(widget.threadKey);
    if (question != null && question.isAnswerable) {
      return AgentsQuestionCard(
        key: ValueKey<String>('question-${question.questionId}'),
        request: question,
        dense: dense,
        onVisible: (bool visible) => unawaited(
          AgentsThreadModes.instance.setAskVisible(
            question.questionId,
            visible,
          ),
        ),
        onSubmit: (List<AgentsQuestionAnswer> answers) =>
            AgentsThreadModes.instance.answerQuestion(question, answers),
      );
    }
    return null;
  }

  /// Approve / Keep planning on a plan review. Once only.
  void _decidePlanReview(bool approved, String? feedback) {
    final AgentsRelayApprovalRequest? request = _approval;
    if (request == null || _approvalDecision != null) return;
    final AgentsRelayController? controller = _controller;
    if (controller == null || !controller.state.value.isPaired) {
      AppNotifications.show(
        context,
        AppLocalizations.of(context)?.agentsNotConnected ??
            'Not connected to your computer. Try again when it is back.',
        duration: const Duration(seconds: 3),
      );
      return;
    }
    AgentsThreadModes.instance.approvalAnswered(
      request.sessionKey ?? widget.threadKey,
      request.approvalId,
    );
    setState(() {
      _approvalDecision = approved;
      _approvalScope = approved ? 'approve' : 'keep_planning';
    });
    _syncWaitingForUser();
    unawaited(
      _sendWholeApprovalDecision(
        request,
        approved: approved,
        feedback: approved ? null : feedback,
        planReview: true,
      ),
    );
  }
  // ── end agent modes ──

  /// Takes a per-action approval card off the thread, answered or not: the
  /// run ended, so nothing waits on it any more.
  void _clearActionApproval() {
    final AgentsRelayApprovalRequest? current = _approval;
    if (current == null || !current.hasOptions || current.isTakeover) return;
    setState(() {
      _approval = null;
      _approvalDecision = null;
      _approvalScope = null;
    });
    _syncWaitingForUser();
  }

  /// The agent moved on after an answered card: the card has said what the
  /// answer covered long enough.
  void _clearAnsweredActionApproval() {
    // An answered card, or one the host closed (timeout, Stop).
    if (_approvalScope == null && !(_approval?.isDecided ?? false)) return;
    _clearActionApproval();
  }

  /// The host refused this thread's task: the agent's weekly budget is
  /// used up. The host's sentence becomes a notice at the end of the thread.
  /// "Run anyway" is offered only for the user's own task: a schedule or a
  /// mail that was refused has nothing to send again from here.
  void _onBudgetRefused(AgentsRelayDone event, {required bool ownTask}) {
    final String? prompt = ownTask ? _lastPrompt() : null;
    setState(() {
      _budgetRefusal = (message: event.finalAnswer ?? '', prompt: prompt);
    });
  }

  /// The prompt the refused task carried: the newest user message of this
  /// thread, or the one the host named for a run it adopted.
  String? _lastPrompt() {
    final runtime = ChatRuntimeRegistry.instance.lookup(widget.threadKey);
    final List<Map<String, String>> rows =
        runtime?.messages.value ?? const <Map<String, String>>[];
    for (int i = rows.length - 1; i >= 0; i--) {
      if (rows[i]['sender'] != 'user') continue;
      final String text = (rows[i]['text'] ?? '').trim();
      if (text.isNotEmpty) return text;
    }
    final String? detached = _ledger
        .runFor(widget.threadKey)
        ?.detachedPrompt
        ?.trim();
    return detached == null || detached.isEmpty ? null : detached;
  }

  /// "Run anyway": the same task once more, over the budget. It goes through
  /// the chat screen's own send path, so it streams like any other turn; the
  /// one-shot override makes that task carry `budget_override: true`.
  void _runAnyway() {
    final String? prompt = _budgetRefusal?.prompt;
    if (prompt == null) return;
    AgentsBudgetOverride.arm(widget.threadKey);
    if (!AgentsThreadComposer.send(widget.threadKey, prompt)) {
      AgentsBudgetOverride.disarm(widget.threadKey);
      AppNotifications.show(
        context,
        AppLocalizations.of(context)?.budgetRunAnywayFailed ??
            'Could not send it again. Open the thread and try once more.',
        duration: const Duration(seconds: 3),
      );
      return;
    }
    setState(() => _budgetRefusal = null);
  }

  void _onBudgetNotices() {
    if (mounted) setState(() {});
  }

  // ── own browser ──
  /// The agent the user-browser status is about: its agent id, which is
  /// also its thread key.
  String get _userBrowserAgentId => widget.agent?.id ?? widget.threadKey;

  /// Tells the approval rows in this thread which agent an Undo applies
  /// to (bead chuk_chat-aupy).
  void _registerApprovalThread() {
    final String? agentId = widget.agent?.id;
    if (agentId == null) return;
    AgentsApprovalGrants.instance.registerThread(widget.threadKey, agentId);
  }

  void _onUserBrowserChanged() {
    if (mounted) setState(() {});
  }

  /// A `run_state` for this thread says which browser the agent drives.
  /// When it is the user's own and the app has no status yet, it asks the
  /// host once (the push keeps it fresh after that).
  void _onBrowserTarget(AgentsRelayRunState event) {
    if (event.sessionKey != widget.threadKey) return;
    final String? target = event.browserTarget;
    if (target == null) return;
    if (target != _browserTarget && mounted) {
      setState(() => _browserTarget = target);
    }
    if (target == kBrowserTargetUserBrowser &&
        _userBrowserService.userBrowserStatus == null &&
        !_askedUserBrowser) {
      _askedUserBrowser = true;
      unawaited(_userBrowserService.refresh(_userBrowserAgentId));
    }
  }

  /// What the end of the thread says about the user's browser, or null.
  UserBrowserNotice? _userBrowserNotice() {
    final String agentId = _userBrowserAgentId;
    return userBrowserNoticeFor(
      status: _userBrowserService.userBrowserStatus,
      heldByOther: _userBrowserService.userBrowserHeldByOther(agentId),
      browserTarget: _browserTarget,
      permissionOn: _userBrowserService.confirmedOf(agentId)?.userBrowser,
      running: _running,
    );
  }
  // ── end own browser ──

  /// "Change budget": the agent's weekly budget field in a sheet, the same
  /// field the details pane shows. The host's answer fills it; a new value
  /// applies from the next task.
  Future<void> _openBudgetSheet() async {
    final String agentId = widget.agent?.id ?? widget.threadKey;
    final AgentsPermissionsService service = AgentsPermissionsService.instance;
    service.attach();
    unawaited(service.refresh(agentId));
    final ThemeData theme = Theme.of(context);
    final AppLocalizations? l = AppLocalizations.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(36)),
      ),
      builder: (BuildContext sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            key: const ValueKey<String>('agents-budget-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                l?.budgetWeeklyLabel ?? 'Weekly budget',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              WeeklyBudgetField(agentId: agentId, service: service),
            ],
          ),
        ),
      ),
    );
  }

  // ── end F1 ──────────────────────────────────────────────────────────────

  // --- the standing approval --------------------------------------------------

  /// A here.now publish the user must answer before the blocked run continues.
  /// It reuses the imported [AskUserCard], so the two option buttons look and
  /// behave exactly like the ones the renderer draws for an `ask_user` call.
  Widget _buildApprovalBar(
    BuildContext context,
    AgentsRelayApprovalRequest request,
  ) {
    final theme = Theme.of(context);
    final decision = _approvalDecision;
    final files = request.fileCount == 1
        ? '1 file'
        : '${request.fileCount} files';
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                AppIcon(
                  Icons.public,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Publish to the web?',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${request.name.isEmpty ? request.path : request.name} · $files · '
              '${_humanBytes(request.totalBytes)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (request.public)
              Text(
                'This site will be PUBLIC — anyone with the link can view it.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            if (decision == null)
              AskUserCard(
                options: const <String>['Publish', 'Deny'],
                onSelect: (answer) => _decideApproval(answer == 'Publish'),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Row(
                  children: [
                    AppIcon(
                      decision ? Icons.check_circle_outline : Icons.block,
                      size: 16,
                      color: decision
                          ? theme.colorScheme.primary
                          : theme.hintColor,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      decision
                          ? 'Published'
                          : (request.isDecided
                                ? AgentsActionApprovalCard.closedLabel(
                                    AppLocalizations.of(context),
                                    request,
                                  )
                                : 'Denied'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: decision
                            ? theme.colorScheme.primary
                            : theme.hintColor,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 1024 -> "1.0 KB". A plain binary size, no locale or package dependency.
  static String _humanBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = <String>['KB', 'MB', 'GB'];
    double value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(1)} ${units[unit]}';
  }

  // --- bottom bar: the connect affordance ------------------------------------

  Widget _buildConnectBar(BuildContext context, AgentsRelayState state) {
    final theme = Theme.of(context);
    final banner = _connectionBanner(state);
    // Already paired once: no code form. A compact reconnect + forget bar.
    if (widget.pairingStore != null && _storedPairing != null) {
      return _buildReconnectBar(context, banner);
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Add your computer to start chatting.',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.hintColor),
              ),
            ),
            // The one path a person takes: scan the code the computer shows.
            // A computer paired before is restored from the account after
            // sign-in and never shows this bar.
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FilledButton.icon(
                key: const ValueKey<String>('agents-add-computer'),
                onPressed: _busy ? null : _openPairingScreen,
                icon: const AppIcon(Icons.qr_code_scanner),
                label: const Text('Add your computer'),
              ),
            ),
            if (banner != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    AppIcon(
                      Icons.error_outline,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        banner,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                ),
              ),
            // The developer's same-machine path, only with AGENTS_DEV_HOST set
            // at build time. No product build shows an address, a port or a
            // code field.
            if (widget.devHostUrl.isNotEmpty) _buildDevConnectRow(),
          ],
        ),
      ),
    );
  }

  Widget _buildDevConnectRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          flex: 5,
          child: TextField(
            controller: _hostController,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Host',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 4,
          child: TextField(
            controller: _codeController,
            enabled: !_busy,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Pairing code',
              hintText: 'chan1234-428913',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onSubmitted: (_) => _connect(),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _busy ? null : _connect,
          child: _busy
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Connect'),
        ),
      ],
    );
  }

  /// The bottom bar shown when the app is paired but not currently connected:
  /// a status line plus Reconnect (keeps the pairing). Removing the computer
  /// (deletes the pairing) is in the overflow menu, behind a confirmation.
  Widget _buildReconnectBar(BuildContext context, String? banner) {
    final theme = Theme.of(context);
    final reconnecting = _busy;
    // A paired device never shows why a dial failed (owner, 2026-11-12): the
    // app keeps redialling on its own, so the bar only says that, calmly.
    final String status = _isHostOffline
        ? 'Your Sidekicks are offline. They connect again when your computer '
              'is on.'
        : 'Connecting…';
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                status,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            // Removing the computer is rare and account-wide, so it is not a
            // button next to Reconnect on an error bar. It sits one step away,
            // behind a menu and a confirmation.
            PopupMenuButton<String>(
              key: const ValueKey<String>('agents-reconnect-more'),
              tooltip: 'More',
              enabled: !reconnecting,
              icon: const Icon(Icons.more_vert),
              onSelected: (_) => _confirmForget(),
              itemBuilder: (context) => const <PopupMenuEntry<String>>[
                PopupMenuItem<String>(
                  value: 'remove',
                  child: Text('Remove this computer…'),
                ),
              ],
            ),
            const SizedBox(width: 4),
            // No Reconnect button (owner, 2026-11-12): the app redials on its
            // own (_scheduleAutoReconnect), so the bar only shows that it does.
            Icon(
              Icons.sync,
              key: const ValueKey<String>('agents-reconnect-spinner'),
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

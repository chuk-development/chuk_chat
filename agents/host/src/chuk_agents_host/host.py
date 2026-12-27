"""LocalHost — wires the relay, roster, pairing, and task server into one host.

This is the whole platform on one machine, no production relay:

- a :class:`~chuk_agents_host.relay.LocalRelay` (blind localhost WebSocket router),
- a :class:`~chuk_agents_manager.RosterStore` with a persistent per-agent workspace,
- a :class:`~chuk_agents_crypto.Pairing` **initiator** whose code the app types in,
- a :class:`~chuk_agents_host.party.HostParty` that pairs, provisions the account
  token, and serves tasks through the real :class:`~chuk_agents_executor.Executor`.

For production the model wiring is built from the provisioned Supabase token
(``resolve_backend_model_wiring`` reads ``/v1/models_info`` once and returns both
the default factory and the per-task selector). Tests inject
``model_factory_override``, which wires no selector, so no credits are spent and
nothing hits prod even when a task names a model.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import threading
import time
from pathlib import Path
from typing import Any, Callable, Iterable

from chuk_agents_runtime import DEFAULT_MODEL_ID, StateStore, SupabaseSession, fetch_models_info
from chuk_agents_runtime import mcp_client
from chuk_agents_runtime.cost import PriceBook
from chuk_agents_runtime.model_retry import PausePolicy
from chuk_agents_runtime.dashboard import DashboardStore
from chuk_agents_runtime.agent_mail import ORIGIN_MAIL, ORIGIN_MAIL_UNTRUSTED
from chuk_agents_runtime.hindsight_service import (
    configure_memory_service,
    shared_memory_service,
    shutdown_memory_service,
)
from chuk_agents_runtime.topic_service import (
    configure_topic_memory,
    shared_topic_memory,
    shutdown_topic_memory,
)
from chuk_agents_crypto import (
    ApprovedDevices,
    AgentsFrameOpener,
    AgentsFrameSealer,
    Pairing,
    ReconnectHandshake,
)
from chuk_agents_manager import (
    Agent,
    ContainerSupervisor,
    RoomBinding,
    RoomStore,
    RoomTranscriptStore,
    RosterStore,
)
from chuk_agents_sandbox import BaseEnvironment, enforced_permissions, make_environment
from chuk_agents_sandbox.docker import default_image, image_has_browser

from chuk_agents_executor import (
    ModelFactory,
    ModelSelect,
    SecretsVault,
    encode_payload,
    frame_to_b64,
    resolve_backend_model_wiring,
)
from chuk_agents_executor.attachments import MAX_TOTAL_BYTES
from chuk_agents_executor.protocol import (
    AUTOMATION_UPDATE_KEYS,
    THREAD_READS_CAPABILITY,
    USER_BROWSER,
    browser_target,
)
from chuk_agents_executor.user_browser import (
    PANEL_ORIGIN,
    RESUME_CAPABILITY as USER_BROWSER_RESUME_CAPABILITY,
    RESUME_FRAME as USER_BROWSER_RESUME_FRAME,
    panel_prompt,
    shared_broker,
    shared_status,
)

from .account_store import AccountStore
from .agent_mail import (
    KEY_FILE as AGENT_MAIL_KEY_FILE,
    STATE_FILE as AGENT_MAIL_STATE_FILE,
    AgentMailService,
    MailKeyStore,
)
from .agent_permissions import (
    APPROVALS_CAPABILITY,
    BUDGET_CAPABILITY,
    BudgetBridge,
    CAPABILITY as AGENT_PERMISSIONS_CAPABILITY,
    FILE_NAME as AGENT_PERMISSIONS_FILE,
    FRAMES as AGENT_PERMISSION_FRAMES,
    ActionApprovalsBridge,
    AgentPermissionsStore,
    handle_permissions_frame,
    host_defaults,
    permissions_env_factory,
    permissions_payload,
    restart_watchers,
)
from .host_credential import (
    KIND_ACCESS_ONLY,
    KIND_HOST,
    TYPE_HOST_SESSION_REQUEST,
    decide as decide_provision,
    derive_heal_channel,
    refresh_is_dead,
    stored_kind,
)
from .cloud_relay import (
    DEFAULT_RELAY_BASE_URL,
    CloudRelayTransport,
    new_pairing_channel,
    relay_ws_url,
)
from .identity import HOST_DEVICE_ID, derive_channel_id, load_or_create_identity
from .install_token import TOKEN_DIGITS, InstallToken
from .pairing_store import HostPairingStore, HostTrust
from .pairing_uri import pairing_uri
from .party import HostParty
from .cloud_party import CloudHostParty
from .protocol import ROLE_CONTROLLER
from .relay import EVENT_JOIN, EVENT_LEAVE, LocalRelay
from .transport import LocalRelayTransport
from .room_agents import RoomAgentPool
from .peer_hub import CAPABILITY as HOST_PEERS_CAPABILITY, PeerHub
from .mcp_keeper import KIND_MCP_TOKEN, AccountGrantKeeper
from .peers_store import KIND_CLOUD, KIND_PC, PEERS_FILE, PeerStore, clean_name
from .shared_files import SharedFileStore
from chuk_agents_config import resolve_state_home

from .room_service import RoomService, dispatch_room_frame
from .coworker_names import (
    AGENT_DELETE_CAPABILITY,
    CoworkerNameStore,
    agent_list_answer,
    handle_agent_frame,
    host_agent_id,
)
from .coworker_templates import seed_persona, template_seed
from .secrets_key import mail_key_at_rest_key, mcp_grants_at_rest_key, secrets_at_rest_key
from .seed_skills import seed_skills_dir, seed_workspace_skills
from .desktop_notify import DesktopNotifier
from .avatars import AVATAR_CAPABILITY, AVATAR_SET_FRAME, AvatarStore
from . import memory_topics, memory_transfer
from .chat_tools import CHAT_TOOL_FRAME, ChatWorkspaces
from chuk_agents_runtime.automations import owner_session_key

from .automations import AutomationManager
from .proactive import ProactiveManager, daily_journal_writer
from .webhooks import OUTCOME_OTHER_AGENT, OUTCOME_OTHER_DEVICE
from .calls import CallService
from .notification_text import DEFAULT_COWORKER, coworker_name, upstream_text
from .notify import SupabaseNotifier
from .upstream_incident import STATE_FILE as UPSTREAM_INCIDENT_FILE, UpstreamIncident
from .serve import TaskServer
from .updates.service import UPDATE_CAPABILITY, UPDATE_FRAME, build_update_service

# Bead cowork-sq3: how long a run that ended with an app attached may go
# without the app's ``run_ack`` before it is announced as finished while away.
RUN_ACK_TIMEOUT_SECONDS = float(os.environ.get("AGENTS_RUN_ACK_TIMEOUT_SECONDS", "15") or 15)
#: CHAT-265: how often one run's ack clock may start again because the relay
#: pipe (or the app's session) went down or came back while it ran. A clock
#: that only ran out because the pipe was away must not push.
MAX_RUN_ACK_EXTENSIONS = 3

#: The kinds of "push unless the user sees it" clocks (F1, F2, F9 of
#: docs/research/AGENT_UX_2026-12-02.md). ``run``: a finished run waits for a
#: visible ``run_ack``; ``approval`` and ``secret``: a card waits for the
#: visible ack of the app that shows it.
WAIT_RUN = "run"
WAIT_APPROVAL = "approval"
WAIT_SECRET = "secret"

#: A task a host restart cut off is started again only when it began less
#: than this long ago (F3). Older, or when it cannot start in that time: it is
#: reported as stopped, with a push.
RESUME_WINDOW_SECONDS = float(os.environ.get("AGENTS_RESUME_WINDOW_SECONDS", "3600") or 3600)

#: How often the host tries to start the pending resume runs and, on a cloud
#: host, to build its task server without the app (F6).
RESUME_POLL_SECONDS = 5.0
BOOT_PROVISION_RETRY_SECONDS = 30.0

#: The run origin of such a restart. It is a user run for the notifications
#: (``run_ack`` clock), and it is never resumed again (no loop).
ORIGIN_RESUME = "resume"

#: The note the resume run gets. The tool calls of the cut-off run already
#: carry an "unknown outcome" result, so the agent checks before it repeats.
RESUME_PROMPT = (
    "[The computer restarted while you worked on the task above. Check what is "
    "already done, then finish the task. Do not repeat a step that already "
    "worked.]"
)

#: For help texts only. The real default is resolved by
#: :func:`chuk_agents_config.resolve_state_home`: ``$AGENTS_HOME``, else
#: ``$XDG_DATA_HOME/chuk-agents``. Not ``~/.agents``: other tools own that one.
DEFAULT_WORKSPACE = "~/.local/share/chuk-agents"
KEY_VERSION = 1

#: The two pipes the party can run on
#: (docs/notes/implemented/2026-09-09-plan-cloud-pairing-transport.md).
#: ``cloud`` is the product default — a phone on mobile data can only ever reach
#: the host through the relay. ``local`` is the same-machine developer path and
#: stays the default of *this class* so the in-process test suite never dials out;
#: the CLI passes ``cloud`` unless ``--local-relay`` is given.
TRANSPORT_LOCAL = "local"
TRANSPORT_CLOUD = "cloud"
DEFAULT_SYSTEM_PROMPT = "You are an Agents agent running on the user's own machine."

#: The cheap model that picks who answers in a group in ``auto`` mode.
ROOM_AUTO_MODEL_ID = "deepseek/deepseek-v4.1-flash-1017"
#: How long the group picker may take before the fallback member answers.
#: Measured 2026-11-20 through api.chuk.chat with reasoning off: 1.1 to 1.9 s
#: per pick, so the 1.5 s of the design would fall back about half the time.
ROOM_AUTO_TIMEOUT_SECONDS = 2.5

#: While parked on the heal channel, how often the host tries its dead refresh
#: token once more. A refusal can be a misread network fault; this makes sure a
#: host never stays parked when its credential would in fact work again.
HEAL_RETRY_SECONDS = 600.0

#: The shortest gap between two ``host_session_request`` frames. The app mints
#: on each one, and the API rate-limits minting, so asking in a loop only burns
#: that budget.
HOST_SESSION_REQUEST_INTERVAL_SECONDS = 30.0

#: The most browser panel runs the host waits on for an answer. A run whose
#: end never reaches the host (a crash, a lost frame) would else stay in the
#: map for the life of the host; the oldest is dropped first.
MAX_PANEL_RUNS = 64


def _agent_dirname(agent_id: str, limit: int = 32) -> str:
    """A filesystem-safe, collision-free directory name for one agent id.

    The readable part is for the person who opens the folder; the digest is what
    makes it unique, because two agents can carry the same name and an id can
    hold characters a path must not.
    """
    kept = [c if (c.isalnum() or c in "-_.") else "-" for c in agent_id]
    slug = "".join(kept).strip("-.")[:limit] or "agent"
    digest = hashlib.sha256(agent_id.encode("utf-8")).hexdigest()[:8]
    return f"{slug}-{digest}"


def _legacy_workspace_roots(state_home: Path) -> tuple[str, ...]:
    """The directories under which an unlabelled container is this host's.

    A container from before the ``cowork.owner`` label carries only its
    workspace mount. It is this host's when that mount lies under the host's
    state directory. Both spellings are kept, because the mount label is an
    ``abspath`` and the state directory can sit behind a symlink.
    """
    roots: list[str] = []
    for candidate in (os.path.abspath(str(state_home)), str(state_home.resolve())):
        if candidate not in roots:
            roots.append(candidate)
    return tuple(roots)


class LocalHost:
    """One local host: relay + roster + pairing + supervised executor."""

    def __init__(
        self,
        *,
        port: int = 8787,
        workspace_dir: str | None = None,
        model_id: str = DEFAULT_MODEL_ID,
        provider_slug: str | None = None,
        reasoning_effort: str | None = None,
        sandbox_kind: str = "local",
        # ``--sandbox auto`` found no docker and fell back to local (bead B10).
        sandbox_fallback: bool = False,
        # The host-side Playwright MCP entry for a host without a container
        # (CHAT-278). Ignored on docker, where the image has the browser.
        local_browser_mcp: dict | None = None,
        host_addr: str = "127.0.0.1",
        agent_name: str | None = None,
        supabase_url: str | None = None,
        anon_key: str | None = None,
        # Deterministic pairing code for tests; random otherwise.
        channel_id: str | None = None,
        digits: str | None = None,
        sas_digits: int = 6,
        # Deliberate re-pair: drop any stored trust at startup and mint a fresh,
        # single-use code (``cowork-host --pair``).
        force_repair: bool = False,
        # The install token from the Chuk app (``connect --token``). It sets the
        # pairing channel, the §15 channel id and the digits, and it implies a
        # re-pair. See :mod:`chuk_agents_host.install_token`.
        install_token: InstallToken | None = None,
        # Which pipe the party runs on. See TRANSPORT_* above for why this class
        # defaults to the loopback relay while the CLI defaults to the cloud.
        transport: str = TRANSPORT_LOCAL,
        relay_base_url: str = DEFAULT_RELAY_BASE_URL,
        # Called after an unclaimed pairing channel expired and a fresh code was
        # minted, so whoever printed the first one prints the new one.
        on_pairing_reset: Callable[[], None] | None = None,
        # Test seam: skip the real Supabase/backend and use this factory.
        model_factory_override: ModelFactory | None = None,
        logger: Callable[[str], None] | None = None,
    ) -> None:
        self._log = logger or (lambda _msg: None)
        # Start the memory sidecar once a session exists (``agents-host run``
        # turns it on; see ``_warm_memory_service``).
        self.warm_memory = False
        # With an install token the app already knows the channel and the code.
        # The host must use exactly those values, and it must keep them when the
        # relay drops the parked channel: the app claims the same channel again.
        self._install_token = install_token
        if install_token is not None:
            force_repair = True
            channel_id = install_token.channel
            digits = install_token.digits
            sas_digits = TOKEN_DIGITS
        self._transport_kind = (
            TRANSPORT_CLOUD if transport == TRANSPORT_CLOUD else TRANSPORT_LOCAL
        )
        self._relay_base_url = relay_base_url or DEFAULT_RELAY_BASE_URL
        self._on_pairing_reset = on_pairing_reset
        self._host_addr = host_addr
        self._model_id = model_id
        self._provider_slug = provider_slug
        self._reasoning_effort = reasoning_effort
        self._sandbox_kind = sandbox_kind
        self._sandbox_fallback = bool(sandbox_fallback) and sandbox_kind != "docker"
        # The image every container of this host runs. ``AGENTS_SANDBOX_IMAGE``
        # still wins; with nothing set the browser image is taken when it is
        # built on this machine, because it is the base image plus the watchable
        # browser (§9.1).
        self._sandbox_image = default_image() if sandbox_kind == "docker" else None
        # The Playwright MCP + watchable browser (§9.1) ship in the browser image
        # only. Ask the image, not its tag: a tag saying "browser" proves
        # nothing, and an own build that does not say it can still carry the
        # launcher (bead cowork-3i5c).
        self._browser_mcp = self._sandbox_image is not None and image_has_browser(
            self._sandbox_image
        )
        # No container, no image browser: the Playwright MCP runs on this
        # machine instead, when it can (CHAT-278; every Cloud Computer box).
        # The CLI builds it (``local_browser.local_browser_mcp_entry``); a test
        # host gets none, so no test starts a real browser server.
        self._local_browser_mcp = (
            dict(local_browser_mcp) if local_browser_mcp and sandbox_kind != "docker" else None
        )
        self._supabase_url = supabase_url
        self._anon_key = anon_key
        self._model_factory_override = model_factory_override
        # The provisioned account session, set once a model factory is resolved
        # from the token. The task server forwards its live access token to the
        # executor so ``appSession`` MCP connectors authenticate server-side.
        self._session: SupabaseSession | None = None

        # ``None`` is the default state directory. A legacy one (``~/.cowork``,
        # or host files at the top of ``~/.agents``) is moved there, once,
        # before anything reads the device seed, the account token or the
        # secret vault. An explicit path is used as given.
        self._workspace = resolve_state_home(workspace_dir, logger=self._log)
        # CHAT-290: no local command ever sees the state home (device key,
        # account token, vault, pairing, databases), wherever it lives. The
        # agents' workspaces inside it are bound back one by one.
        from chuk_agents_sandbox.bwrap import hide_path

        hide_path(self._workspace)
        # Private git dirs and rewind ledgers of the agents' workspaces live
        # here, outside every workspace (security review H3).
        from chuk_agents_runtime.workspace_git import GIT_STATE_DIRNAME, set_git_state_home

        set_git_state_home(self._workspace / GIT_STATE_DIRNAME)
        self._agents_dir = self._workspace / "agents"
        self._agents_dir.mkdir(parents=True, exist_ok=True)
        self._roster_path = str(self._workspace / "roster.db")
        self._db_path = str(self._workspace / "executor-state.db")
        # The user's Home dashboard (docs/DASHBOARD.md): ONE document for the
        # host, shared by every agent (the task server's executor and every
        # room member). Every stored change is pushed to the attached apps.
        self._dashboard = DashboardStore(self._db_path)
        self._dashboard.add_listener(self._on_dashboard_change)
        # Bead cowork-sq3: a live ``done`` the app never acknowledged. One timer
        # per run, armed when the run ends with an app attached, cancelled by
        # its ``run_ack``; on expiry the run is treated as finished while away
        # and announced like one (desktop toast + cloud push, deduped by
        # ``notified_at``). Guarded: the executor's serve thread arms, the
        # ack arrives on the same thread, the timer fires on its own.
        self._ack_pending: dict[str, threading.Timer] = {}
        self._ack_lock = threading.Lock()
        # CHAT-265: when each clock was (re)armed (monotonic) and how often a
        # run clock was started again because the pipe changed meanwhile.
        self._ack_armed_at: dict[str, float] = {}
        self._ack_extended: dict[str, int] = {}
        # The user's own browser (docs/WIRE_CONTRACT.md, "The user's own
        # browser"): the last ``user_browser_status`` pushed, so an unchanged
        # status is not sent twice, and the runs a message from the add-on's
        # panel started (run id -> agent name), answered in the panel.
        self._browser_lock = threading.Lock()
        self._browser_last_push: dict | None = None
        self._panel_runs: dict[str, str] = {}
        # The app-free kill switch (§7.1): `touch ~/.agents/ESTOP` stops the run.
        self._estop_path = str(self._workspace / "ESTOP")

        self._roster = RosterStore(self._roster_path)
        self._agent = self._load_or_create_agent(agent_name)
        # The names the user chose in the app (docs/WIRE_CONTRACT.md, "Agent
        # names"): own table in the roster file, own connection (any thread).
        self._coworker_names = CoworkerNameStore(self._roster_path, device_id=HOST_DEVICE_ID)
        # Each agent's face, sent by the app (``agent_avatar_set``): the icon
        # of the desktop toast (docs/agents/NOTIFICATIONS.md).
        self._avatars = AvatarStore(Path(self._workspace) / "avatars")
        # Chat tools (docs/agents/BOX_FOR_CHATS.md): a normal chat runs
        # commands in a fenced folder of its own. Idle folders go after 30 days.
        self._chat_tools = ChatWorkspaces()
        self._chat_tools.warm_up()
        self._chat_tools.start_sweeper()

        # Group rooms (§16.1). The stores are SQLite files (opened per party
        # thread, like the roster); the binding is pure-Python and thread-safe,
        # so it is a persistent field. Rooms outlive a single pairing session.
        self._room_store_path = str(self._workspace / "rooms.db")
        self._room_transcript_path = str(self._workspace / "room-transcript.db")
        self._room_binding = RoomBinding()
        # The multi-agent half of a room (docs/ROOMS_GOING_LIVE.md): one executor
        # + ControllerSession per member, because the executor serving the room
        # frame cannot also serve itself a turn. Built here and kept for the
        # host's life — members come and go inside it, on demand — while the
        # model wiring is read live, so the first room after a provision uses the
        # account that provisioned it.
        self._model_factory: ModelFactory | None = None
        self._model_select: ModelSelect | None = None

        # Per-agent permissions (docs/WIRE_CONTRACT.md, "Agent permissions"):
        # the host keeps them, every per-agent sandbox reads them through a
        # provider at a task's start. Everything is allowed by default; the
        # user's own browser follows the old host-wide switch until the user
        # sets it per agent.
        self._permissions = AgentPermissionsStore(
            self._workspace / AGENT_PERMISSIONS_FILE,
            defaults=host_defaults(user_browser=browser_target() == USER_BROWSER),
            log=self._log,
        )
        # Per-action approvals (docs/WIRE_CONTRACT.md, "Per-action
        # approvals"): kept in the same store, read by the executor at every
        # class action. A lasting decision is announced to every device.
        self._action_approvals = ActionApprovalsBridge(
            self._permissions,
            self._agent_key,
            on_change=self._on_approvals_changed,
            log=self._log,
        )
        # Cost per run and weekly budget (docs/WIRE_CONTRACT.md, "Cost per run
        # and weekly budget"): the budget sits in the same store; the price
        # list is the account's ``/v1/models_info``, read at provisioning.
        self._budget = BudgetBridge(
            self._permissions,
            self._agent_key,
            agent_keys=self._agent_keys,
            on_warning=self._on_budget_warning,
            log=self._log,
        )
        self._price_book: PriceBook | None = None

        # The container lifecycle (§6) is only built for the docker backend: one
        # labelled container per agent, its workspace bind-mounted, reused across
        # turns. The local backend has no lifecycle to supervise.
        self._containers: ContainerSupervisor | None = None
        if sandbox_kind == "docker":
            # The resolver is keyed by agent id on purpose (bead cowork-jo2):
            # a lambda that ignored it would bind-mount the host agent's
            # workspace into EVERY agent's container, so two agents would
            # read and write each other's files even with two containers.
            # Owned by THIS host (its state directory), so the start-up reaper
            # removes only this host's leftovers and never the live containers
            # of another host on the same machine (bead chuk_chat-6mg). A
            # container from before the owner label is this host's when its
            # workspace mount lies under this state directory.
            self._containers = ContainerSupervisor(
                workspace_resolver=self._workspace_for_agent,
                image=self._sandbox_image,
                owner=str(self._workspace.resolve()),
                legacy_workspace_roots=_legacy_workspace_roots(self._workspace),
                # Each box gets its agent's permissions (sudo, network, the
                # workspace mode) at creation, and is rebuilt when they change.
                env_factory=permissions_env_factory(self._permissions),
            )
        # The environments handed out per agent, so one agent keeps ONE box
        # across its turns. The host agent's own environment is built when the
        # task server is, and registered here under every name it answers to.
        self._environments: dict[str, BaseEnvironment] = {}

        self._identity = load_or_create_identity(self._workspace / "host_device.key")
        # The OAuth grants of the forwarded connectors (``mcp-grants.json``)
        # hold live refresh tokens: the store seals them under a key from the
        # same identity. Set before any executor gives the store its file.
        mcp_client.GRANTS.set_key(mcp_grants_at_rest_key(self._identity))
        self._device_id = HOST_DEVICE_ID

        # The user's secret set (docs/WIRE_CONTRACT.md, "Secrets"): one per
        # user, global for every agent and session on this host. Held in
        # memory, written at rest under a key derived from the host identity,
        # loaded here so a restart with no app attached still has the keys.
        # ``secrets_vault.env`` is the one reader of the values (the sandbox
        # child processes, and cowork-94's watcher processes).
        self._secrets_vault = SecretsVault(
            path=self._workspace / "secrets.enc",
            key=secrets_at_rest_key(self._identity),
        )
        loaded = self._secrets_vault.load()
        if loaded:
            self._log(f"[cowork-host] loaded {loaded} secret name(s) at rest")

        # Built here, after the secret set exists: a room turn is a normal agent
        # run and gets the same secrets every other turn does.
        self._room_agents = RoomAgentPool(
            binding=self._room_binding,
            model_wiring=lambda _agent_id: (self._model_factory, self._model_select),
            environment_factory=self._environment_for,
            db_dir=self._workspace / "room-agents",
            system_prompt=lambda _agent_id: (
                self._agent.persona or DEFAULT_SYSTEM_PROMPT
            ),
            workspace_for=self._workspace_for_agent,
            estop_path=self._estop_path,
            secrets=self._secrets_vault,
            logger=self._log,
            dashboard=self._dashboard,
            agent_name_for=self._browser_coworker_name,
            # A member answers in a group on its own model, as it does alone.
            model_for=self._stored_agent_model,
            # The peer tools (CHAT-177), read per run: none without peers.
            peer_tools_for=lambda agent_id, key: self._peer_tools_for(agent_id, key),
            # GitHub #35: a member follows its agent's approval policy; the
            # room's session keys (room ids) all map to that one agent.
            action_approvals_for=lambda agent_id: ActionApprovalsBridge(
                self._permissions,
                lambda _key, _id=agent_id: self._agent_key(_id),
                log=self._log,
            ),
        )

        # Persistent trust: after the first §15 pairing this file holds the stable
        # channel, the channel key and the app's approved device key, so every
        # later connection reconnects with no code.
        self._store = HostPairingStore(self._workspace / "paired.json")
        # The relay identity and the account token (§15 step 7), 0600 next to the
        # trust. The device id is minted here so the host has one before anything
        # is provisioned; the token is what every later relay handshake carries.
        self._account = AccountStore(self._workspace / "account.json")
        self._relay_device_id = self._account.device_id()
        # Hosts that work together (CHAT-177): the peers the app introduced,
        # the shared files, and the peer route over the cloud relay.
        self._cloud_transport: CloudRelayTransport | None = None
        self._room_service: RoomService | None = None
        self._peer_hub = PeerHub(
            own_host_id=self._relay_device_id,
            identity=self._identity,
            store=PeerStore(self._workspace / PEERS_FILE),
            shared=SharedFileStore(self._workspace / "shared-files"),
            send_frame=self._send_peer_frame,
            host_name=_host_display_name,
            host_kind=_host_kind(),
            run_task=self._room_agents.run_task,
            list_agents=self._peer_roster_rows,
            is_own_agent=self._serves_agent,
            workspace_for=self._workspace_for_agent,
            room_post=self._room_post,
            log=self._log,
        )
        # One host per account keeps the MCP sign-ins (CHAT-387): the others
        # ask it for access tokens over the peer route and never refresh.
        self._grant_broker: AccountGrantKeeper | None = None
        if self._relay_device_id:
            self._grant_broker = AccountGrantKeeper(
                self._peer_hub,
                own_host_id=self._relay_device_id,
                own_kind=_host_kind(),
                log=self._log,
            )
            self._peer_hub.rpc.register(KIND_MCP_TOKEN, self._grant_broker.serve)
            mcp_client.GRANTS.broker = self._grant_broker
            self._grant_broker.keeper_id()
        # Which session the host holds (host_credential.py): its own ("host"),
        # the app's ("app", the old way), or only an access token. And whether
        # GoTrue has refused its refresh token, which sends the relay dial to the
        # heal channel instead of offering a dead token forever.
        self._credential_kind: str | None = None
        self._credential_dead = False
        self._heal_retry_at = 0.0
        self._host_session_asked_at: float | None = None
        if force_repair:
            self._store.clear()
            # A deliberate re-pair may hand this host to a different account, and
            # the relay only ever routes within one account. Keeping the old token
            # would park the host where the new app cannot reach it, so the
            # unauthenticated pairing path is opened again — once, as always.
            self._account.clear_token()
            self._trust: HostTrust | None = None
        else:
            self._trust = self._store.load()
        # After a forced re-pair has cleared the token, so a stale kind cannot
        # outlive the credential it described.
        self._credential_kind = stored_kind(self._account.token())

        # The channel id is STABLE across restarts: an explicit override wins (for
        # tests), else the stored pairing's channel, else a deterministic value
        # derived from the host's long-term key. A stable channel is what lets the
        # app find this same host again after either side restarts.
        resolved_channel_id = (
            channel_id
            or (self._trust.channel_id if self._trust is not None else None)
            or derive_channel_id(self._identity)
        )
        if not resolved_channel_id or "-" in resolved_channel_id:
            raise ValueError("channel_id must be non-empty and must not contain '-'")

        self._sas_digits = sas_digits
        self._channel_id = resolved_channel_id
        # The pairing code is guarded because it is mutated from the party thread
        # (the moment a pairing completes) and read from the relay's peer-event
        # threads (when a controller joins).
        self._code_lock = threading.Lock()
        self._pairing_code: str | None = None
        self._digits: str | None = None
        if self._trust is None:
            # Never paired: mint the ONE code this host will ever offer. A
            # throwaway session normalises and validates the parts (and picks
            # random digits when not pinned), so the rules live in one place.
            probe = Pairing.initiator(
                device_id=self._device_id,
                device_identity=self._identity,
                sas_digits=sas_digits,
                channel_id=self._channel_id,
                digits=digits,
            )
            self._pairing_code = probe.pairing_code
            self._digits = probe.pairing_code.rpartition("-")[2]
        # else: a trust record exists, so NO code is generated at all. There is
        # nothing to print, nothing to type, and nothing an attacker can replay —
        # the only way in is the signed reconnect handshake.

        # The pairing channel: the relay routing id the unauthenticated bootstrap
        # socket is parked on, 256 CSPRNG bits, minted per host process while this
        # host still has a code to offer. It is a bearer capability — it rides in
        # the QR and is NEVER logged.
        self._pairing_channel: str | None = None
        if self._pairing_code is not None:
            # With an install token the app claims the token's channel, so the
            # host parks there. Without one, a fresh random channel is minted.
            self._pairing_channel = (
                install_token.channel
                if install_token is not None
                else new_pairing_channel()
            )

        self._relay = LocalRelay(
            host_addr, port, logger=self._log, on_peer_event=self._on_peer_event
        )
        self._party: HostParty | None = None
        # The sealer of the current controller session (set when its task server
        # is built), for host-originated frames such as reprovision_request.
        self._sealer: AgentsFrameSealer | None = None
        # An ``account_session_rotated`` frame the app has not acknowledged yet
        # (bead cowork-c91): the host refreshed on its own while no controller
        # was attached, so the app's pair is dead until it adopts this one.
        self._pending_session_rotation: dict | None = None
        self._port = port

    def _pairing_factory(self) -> Pairing | None:
        """Mint a fresh initiator session — new ephemeral keys, new expiry, new
        (empty) trust store — for the printed code. One per controller connection,
        so an interrupted attempt never leaves the next one facing an expired
        session.

        Returns ``None`` once the code has been **consumed**: a code buys exactly
        one successful pairing. After that this host only accepts the signed
        reconnect handshake, and a new code needs ``cowork-host --pair``."""
        with self._code_lock:
            code = self._pairing_code
            digits = self._digits
        if code is None or digits is None:
            return None
        return Pairing.initiator(
            device_id=self._device_id,
            device_identity=self._identity,
            sas_digits=self._sas_digits,
            channel_id=self._channel_id,
            digits=digits,
        )

    def _burn_pairing_code(self) -> bool:
        """Destroy the pairing code so it can never be used a second time.
        Returns True if a live code was destroyed."""
        with self._code_lock:
            burned = self._pairing_code is not None
            self._pairing_code = None
            self._digits = None
            # The pairing channel dies with the code: it was only ever the
            # bootstrap capability for THIS pairing.
            self._pairing_channel = None
        return burned

    def _reconnect_factory(
        self,
    ) -> tuple[ReconnectHandshake, bytes, ApprovedDevices] | None:
        """Mint a fresh reconnect initiator from the stored trust, or ``None`` when
        no pairing is stored (so the party pairs from a code instead)."""
        trust = self._trust
        if trust is None:
            return None
        handshake = ReconnectHandshake.initiator(
            device_id=self._device_id,
            device_identity=self._identity,
            peer_device_id=trust.peer_device_id,
            peer_public_key=trust.peer_public_key,
            channel_id=self._channel_id,
        )
        return handshake, trust.channel_key, trust.approved_devices()

    def _persist_pairing(self, pairing: Pairing) -> None:
        """Store the trust record from a freshly completed pairing so the next
        connection reconnects with no code. Also flips this host into reconnect
        mode in-process, for the very next controller.

        The code is burned FIRST, before anything that could fail: a code that has
        bought one pairing is dead even if persisting the trust then fails."""
        if self._burn_pairing_code():
            self._log("pairing code consumed — it will never be accepted again")
        peer_device_id = pairing.peer_device_id
        peer_public_key = (
            None
            if peer_device_id is None
            else pairing.approved_devices.lookup(peer_device_id)
        )
        if peer_device_id is None or peer_public_key is None:
            self._log(
                "paired but the peer device key is missing; trust NOT stored — "
                "re-pair with `cowork-host --pair`"
            )
            return
        trust = HostTrust(
            channel_id=self._channel_id,
            channel_key=pairing.channel_key,
            peer_device_id=peer_device_id,
            peer_public_key=peer_public_key,
        )
        self._store.save(trust)
        self._trust = trust
        self._log("pairing persisted; future connections reconnect with no code")

    @property
    def has_stored_pairing(self) -> bool:
        """True when a trust record exists, so the host reconnects (no code)."""
        return self._trust is not None

    @property
    def sandbox_summary(self) -> str:
        """One line for the banner: what the agent runs in, and whether it can
        drive a browser the user can take over.

        Printed because the failure it describes is silent otherwise: a host on
        the local backend simply has no browser, and the first sign of that used
        to be an "unknown tool" deep inside a run (bead cowork-3i5c).
        """
        if self._sandbox_kind != "docker":
            if self._sandbox_fallback:
                return (
                    f"{self._sandbox_kind} — FALLBACK: --sandbox auto found no docker "
                    "(no container, so no isolation and no watchable browser)"
                )
            if self._local_browser_mcp:
                return f"{self._sandbox_kind} (no container; headless browser on this machine)"
            return f"{self._sandbox_kind} (no container, so no watchable browser)"
        if self._browser_mcp:
            return f"docker {self._sandbox_image} (browser ready)"
        return (
            f"docker {self._sandbox_image} "
            "(no browser in this image; build agents-browser:latest)"
        )

    def forget_pairing(self) -> bool:
        """Delete the stored trust and mint one fresh, single-use pairing code —
        the deliberate "pair a new device" action behind ``cowork-host --pair``.
        Returns True if a stored record was removed."""
        removed = self._store.clear()
        self._trust = None
        # The account token goes with the trust: a new device may be a new
        # account, and a stale token would park this host on the wrong one.
        self._account.clear_token()
        self._credential_kind = None
        self._credential_dead = False
        probe = Pairing.initiator(
            device_id=self._device_id,
            device_identity=self._identity,
            sas_digits=self._sas_digits,
            channel_id=self._channel_id,
        )
        with self._code_lock:
            self._pairing_code = probe.pairing_code
            self._digits = probe.pairing_code.rpartition("-")[2]
            self._pairing_channel = new_pairing_channel()
        return removed

    def _on_peer_event(self, channel: str, role: str, event: str, token: int) -> None:
        """Relay callback: route controller join/leave to the party so it can
        mint a fresh session per connection and reset on disconnect."""
        if role != ROLE_CONTROLLER:
            return
        party = self._party
        if party is None:
            return
        if event == EVENT_JOIN:
            party.on_controller_joined(token)
        elif event == EVENT_LEAVE:
            party.on_controller_left(token)

    # -- setup helpers ---------------------------------------------------

    def _load_or_create_agent(self, agent_name: str | None) -> Agent:
        if agent_name is not None:
            existing = self._roster.get_by_name(agent_name)
            if existing is not None:
                agent = existing
            else:
                agent = self._roster.create(
                    workspace_dir="",  # filled in below with the real path
                    persona=DEFAULT_SYSTEM_PROMPT,
                    name=agent_name,
                )
        else:
            roster_agents = self._roster.list()
            agent = (
                roster_agents[0]
                if roster_agents
                else self._roster.create(persona=DEFAULT_SYSTEM_PROMPT, workspace_dir="")
            )
        # Each agent owns a real workspace directory under the host.
        workspace = self._agents_dir / agent.name
        workspace.mkdir(parents=True, exist_ok=True)
        # Drop the shipped seed skills in so a fresh agent can act on a
        # YouTube link (and future seeds) out of the box. Non-destructive: an
        # agent's own skills are never overwritten.
        seeded = seed_workspace_skills(workspace)
        if seeded:
            self._log(f"[cowork-host] seeded skills for {agent.name}: {', '.join(seeded)}")
        # The other agents' workspaces get new and updated built-in seeds
        # once per boot too; otherwise they are seeded only when created.
        self._seed_other_workspaces(workspace)
        if agent.workspace_dir != str(workspace):
            updated = self._roster.update(agent.id, workspace_dir=str(workspace))
            if updated is not None:
                agent = updated
        return agent

    def _seed_other_workspaces(self, own: Path) -> None:
        """Seed every other agent workspace under the agents directory.

        Once per boot, so a new seed skill or a newer built-in reaches an
        agent that already exists. Non-destructive like the first seed
        (see :mod:`chuk_agents_host.seed_skills`). Never raises.
        """
        try:
            entries = sorted(p for p in self._agents_dir.iterdir() if p.is_dir())
        except OSError:
            return
        for workspace in entries:
            if workspace == own or not (workspace / "skills").is_dir():
                continue
            try:
                seeded = seed_workspace_skills(workspace)
            except Exception:  # noqa: BLE001 — a broken seed must not stop the host
                continue
            if seeded:
                self._log(
                    f"[cowork-host] seeded skills for {workspace.name}: {', '.join(seeded)}"
                )

    # -- lifecycle -------------------------------------------------------

    def start(self) -> None:
        """Start the relay and the host party. Non-blocking."""
        self._reap_orphan_containers()
        self._background_stop = threading.Event()
        self._sweep_orphan_runs()
        # The user's own browser (docs/WIRE_CONTRACT.md, "The user's own
        # browser"): listen for the add-on from the start, on local unix
        # sockets only, so the app's pairing status is live before a task.
        try:
            broker = shared_broker()
            if broker is not None:
                self._wire_user_browser(broker)
        except Exception as exc:  # noqa: BLE001 — never blocks startup
            self._log(f"user browser broker did not start: {type(exc).__name__}")
        # Long-term memory (§12): with `memory.backend = hindsight` one
        # Hindsight sidecar serves every executor of this host. Configured here,
        # started lazily by the first memory use, stopped in `stop()`.
        configure_memory_service(
            state_home=self._workspace,
            session_provider=lambda: self._session,
            logger=self._log,
        )
        # The topic memory (docs/agents/TOPIC_MEMORY.md): ``None`` while
        # ``AGENTS_TOPIC_MEMORY`` is off. When it is on, no agent uses the
        # sidecar above, so that one is not warmed up.
        topics = configure_topic_memory(
            state_home=self._workspace,
            session_provider=lambda: self._session,
            logger=self._log,
            on_change=self._on_topic_memory_change,
            on_files_done=self._on_memory_files_done,
        )
        if topics is not None:
            topics.start()
            # Every Sidekick with a folder, so that the takeover of its old
            # memory does not wait for its first task.
            own = self._agent.workspace_dir or str(self._agents_dir / self._agent.name)
            others = [self._agents_dir / _agent_dirname(str(r["agent_id"])) for r in self._coworker_names.list()]
            for folder in (Path(own), *others):
                if folder.is_dir():
                    topics.register(folder)
        # The desktop channel for "your answer is ready" when no app is attached
        # (docs/WIRE_CONTRACT.md). Needs no cloud; a no-op without a display.
        self._desktop_notifier = DesktopNotifier()
        # The cloud channel (P7): a row with the user's own token, then the
        # Edge Function pushes to the user's devices. Best-effort, outboxed.
        # The answer preview goes sealed, once per stored pairing.
        self._notifier = SupabaseNotifier(
            session_provider=lambda: self._session,
            user_id_provider=lambda: getattr(self, "_user_id", "") or "",
            agent_provider=lambda: (self._agent.id, self._agent.name),
            db_path=self._db_path,
            desktop=self._desktop_notifier,
            logger=self._log,
            trusts_provider=self._stored_trusts,
            agent_id_for=self._app_agent_id,
            avatar_for=self._avatars.icon_for,
            # Parked pushes and ack clocks survive a restart (F4, F9).
            outbox_path=str(self._workspace / "push-outbox.db"),
        )
        # Retries parked pushes with backoff, also with no app (F4).
        self._notifier.start()
        # Incident 2026-12-25: one notice when the AI service pauses, one
        # when it is back, however many runs parked (``_on_upstream_status``).
        self._upstream_incident = UpstreamIncident(
            self._workspace / UPSTREAM_INCIDENT_FILE,
            on_paused=lambda info: self._notify_upstream(info, resumed=False),
            on_resumed=lambda info: self._notify_upstream(info, resumed=True),
            logger=self._log,
        )
        # Clocks a stopped host left armed fire now or later (F9).
        self._restore_waits()
        # Tasks the restart cut off: resumed or reported (F3).
        self._start_resume_worker()
        # Automations (docs/WIRE_CONTRACT.md, "Automations"): the clock, the
        # watcher supervisor and the self-wake watchdog. Started before the
        # party: a persisted watcher must run again whether or not an app
        # ever connects; a fire before provisioning is retried per tick.
        vault = getattr(self, "_secrets_vault", None)
        self._automations = AutomationManager(
            db_path=self._db_path,
            workspace=self._agent.workspace_dir or str(self._agents_dir / self._agent.name),
            fire=self._fire_automation,
            busy=self._automation_busy,
            send=self._send_host_payload,
            # Watchers run in this host agent's box: its ``secrets_env``
            # permission decides whether they get the secret set.
            env_provider=self._watcher_env if vault is not None else None,
            # Only a container sandbox needs the environment (for the
            # ``docker exec`` prefix); a local watcher is a local process.
            environment_provider=(
                self._make_environment if self._containers is not None else None
            ),
            estop_path=self._estop_path,
            logger=self._log,
            # A URL watch fetches from the host: the agent's ``network``
            # switch decides whether it may (docs/WIRE_CONTRACT.md, "Event
            # triggers").
            network_allowed=lambda: bool(self._permissions.get(self._agent.id).network),
            # Inbound webhooks (docs/WIRE_CONTRACT.md, "Inbound webhooks"):
            # an event addressed to another agent or host is not ours.
            webhook_scope=self._webhook_scope,
        )
        # Background jobs (docs/WIRE_CONTRACT.md, "Interactive shell and
        # background commands"): the same trigger tail, a second consumer. A
        # finished job wakes the agent through the executor's job router.
        self._automations.register_trigger_consumer("job", self._on_job_trigger)
        try:
            self._automations.start()
        except Exception as exc:  # noqa: BLE001 — automations must not block startup
            self._log(f"could not start automations: {type(exc).__name__}: {exc}")
        # The proactive agent (CHAT-182, docs/agents/PROACTIVE.md): heartbeat,
        # quiet hours, nudge rules, morning brief. Its rows live in the
        # automations table; the tools reach it through ``SessionAutomations``.
        try:
            workspace = self._agent.workspace_dir or str(self._agents_dir / self._agent.name)
            self._proactive = ProactiveManager(
                automations=self._automations,
                workspace=workspace,
                db_path=self._db_path,
                fire=self._fire_automation,
                busy=self._automation_busy,
                deliver=self._deliver_queued_push,
                logger=self._log,
                journal_writer=daily_journal_writer(workspace),
                housekeeping=self._topic_memory_tick,
            )
            self._automations.proactive = self._proactive
            self._proactive.start()
        except Exception as exc:  # noqa: BLE001 — never blocks startup
            self._proactive = None
            self._log(f"could not start the proactive agent: {type(exc).__name__}: {exc}")
        # Forwarded MCP sign-ins: the host is the one side that renews them
        # (docs/MCP_CONNECTORS.md). The keeper renews an idle grant once a day
        # so its refresh token never times out, and a grant that dies sends
        # one notice.
        if self._on_mcp_grant_dead not in mcp_client.GRANTS.dead_listeners:
            mcp_client.GRANTS.dead_listeners.append(self._on_mcp_grant_dead)
        self._grant_keeper = mcp_client.GrantKeeper()
        self._grant_keeper.start()
        # The agent calls the user (docs/WIRE_CONTRACT.md, "The agent calls the
        # user"): the call registry and the sealed ``voice_call_incoming`` ring
        # to every attached controller. With no app attached, the desktop toast
        # is the only nudge (a no-op without a display).
        self._calls = CallService(
            send=self._send_host_payload,
            agent_resolver=self._call_agent,
            desktop=self._desktop_notifier.notify,
            logger=self._log,
        )
        # Agent mail (docs/AGENT_MAIL.md §7): the mail key, fetch, claim and
        # start the mail runs; the client for the mail tools. It fetches now,
        # on every relay connect, ``agent_mail`` frame and new mail key, and
        # every 5 minutes. The mail key (§6.1) is kept at rest in its own
        # file under a key derived from the host identity, never in the
        # secret vault (whose values reach every sandbox process). Off on the
        # offline test seam (an injected model) and with AGENTS_AGENT_MAIL=0,
        # so no test ever reaches the mail API.
        self._agent_mail: AgentMailService | None = None
        if (
            self._model_factory_override is None
            and os.environ.get("AGENTS_AGENT_MAIL", "1") != "0"
        ):
            self._agent_mail = AgentMailService(
                # The provisioned session only: the dispatcher starts nothing
                # before a task server exists, and that builds the session.
                session_provider=lambda: self._session,
                submit=self._submit_mail_run,
                ready=lambda: self._mail_executor() is not None,
                busy=self._mail_session_busy,
                # Mail automations (docs/WIRE_CONTRACT.md, "Event triggers"):
                # a claimed mail that matches a ``mail`` row fires it.
                on_mail=self._offer_mail_to_automations,
                main_session=host_agent_id(self._device_id),
                state_path=self._workspace / AGENT_MAIL_STATE_FILE,
                logger=self._log,
                key_store=MailKeyStore(
                    self._workspace / AGENT_MAIL_KEY_FILE,
                    at_rest_key=mail_key_at_rest_key(self._identity),
                    log=self._log,
                ),
            )
            self._agent_mail.start()
        # Chat-network gateways (CHAT-184, docs/agents/GATEWAYS.md): each is
        # off until its bot token is stored. Runs go to the same executor.
        self._gateways = []
        try:
            from .gateways import build_gateways
            from .gateways.host_bridge import HostBridge

            self._gateways = build_gateways(
                HostBridge(self), self._workspace, self._identity, log=self._log
            )
            for gateway in self._gateways:
                gateway.start()
        except Exception as exc:  # noqa: BLE001 — a gateway never stops the host
            self._log(f"gateways not started: {type(exc).__name__}")
        transport, controller_token, reconnect_pipe = self._build_transport()
        party_class = CloudHostParty if self._transport_kind == TRANSPORT_CLOUD else HostParty
        extra = (
            {
                "trust_provider": lambda: self._trust,
                # docs/AGENT_MAIL.md §6.1: the sealed ``agent_mail_key`` frame
                # is taken at the party, before the provision gate, so the
                # key never rides through the executor's ticket table.
                "mail_key_handler": self._on_mail_key_frame,
            }
            if party_class is CloudHostParty
            else {}
        )
        self._party = party_class(
            **extra,
            transport=transport,
            channel_id=self._channel_id,
            pairing_factory=self._pairing_factory,
            device_id=self._device_id,
            device_identity=self._identity,
            key_version=KEY_VERSION,
            build_task_server=self._build_task_server,
            logger=self._log,
            controller_token=controller_token,
            reconnect=reconnect_pipe,
            # CHAT-265: spread the redials of many hosts after a relay restart.
            jitter=0.2 if reconnect_pipe else 0.0,
            reconnect_factory=self._reconnect_factory,
            on_pair_established=self._persist_pairing,
            on_reprovision=self._on_reprovision,
            on_auth_rejected=self._refresh_rejected_token,
        )
        self._party.start()
        # A cloud host serves automations, gateways and resumes after a
        # restart without waiting for the app (F6).
        self._start_boot_provision()
        # Signed automatic updates (CHAT-263, docs/agents/HOST_UPDATES.md).
        # Off in a developer checkout and with AGENTS_AUTO_UPDATE=0.
        self.restart_requested = threading.Event()
        self._after_stop_hooks: list[Callable[[], None]] = []
        self._updates = build_update_service(
            is_idle=self._update_idle,
            relay_state=self._update_relay_state,
            health_probe=self._update_health,
            request_restart=self._request_restart,
            notify=self._send_host_payload,
            log=self._log,
        )
        self._updates.start()

    def _build_transport(self):
        """Open the pipe this host runs on and return it with its controller-token
        source and its redial policy.

        Cloud: nothing is bound locally at all — the host *dials out*, which is
        the only shape that works when both ends sit behind carrier NAT. Local:
        the blind loopback relay comes up first and reports peers itself.
        """
        if self._transport_kind == TRANSPORT_CLOUD:
            transport = CloudRelayTransport(
                device_id=self._relay_device_id,
                channel_id=self._channel_id,
                base_url=self._relay_base_url,
                token_provider=self._relay_access_token,
                pairing_channel_provider=self._current_pairing_channel,
                heal_channel_provider=self._current_heal_channel,
                on_controller_event=self._on_cloud_controller_event,
                on_pairing_expired=self._on_pairing_channel_expired,
                # docs/AGENT_MAIL.md §7: an ``agent_mail`` frame, or a fresh
                # authenticated connect, means "fetch the mail now".
                on_agent_mail=self._on_agent_mail_signal,
                # docs/WIRE_CONTRACT.md, "Inbound webhooks": a forwarded call
                # to a webhook automation's URL.
                on_webhook=self._on_webhook_event,
                # Hosts that work together (CHAT-177): frames from peer hosts
                # and the relay's refusals of ours.
                on_peer=self._peer_hub.on_relay_peer,
                on_peer_error=self._peer_hub.on_relay_error,
                # With an install token the channel is fixed: nothing is
                # scanned, and an expiry means "park on it again", not "print a
                # fresh code".
                fixed_pairing_channel=self._install_token is not None,
                logger=self._log,
            )
            self._cloud_transport = transport
            # The cloud relay reports no peer list to an executor, so there is no
            # controller to adopt at connect time; presence comes from traffic.
            return transport, None, True
        self._relay.start()
        self._port = self._relay.port
        transport = LocalRelayTransport(url=self.url, channel_id=self._channel_id)
        return (
            transport,
            lambda: self._relay.current_peer_token(self._channel_id, ROLE_CONTROLLER),
            False,
        )

    def _on_pairing_channel_expired(self) -> None:
        """The relay dropped an unclaimed pairing channel after its five minutes.

        Not a network error: redialling the same channel would only be refused
        again. So a fresh channel AND a fresh code are minted — the old code was
        never used, and a code is per pairing attempt anyway — and whoever printed
        the first one is asked to print this one. The user who walked away comes
        back to a new code, not to a dead terminal.

        A host that has been paired in the meantime keeps its trust and mints
        nothing: there is no code to replace.
        """
        if self._trust is not None:
            return
        token = self._install_token
        if token is not None:
            # The app knows only the token's channel and code, and it keeps its
            # claim open for the full install window. So the host parks on the
            # SAME channel again and keeps the same code. The connect deadline,
            # not the relay, decides when to stop.
            with self._code_lock:
                if self._pairing_code is None:
                    return  # used in the meantime: nothing to re-park
                self._pairing_code = token.pairing_code
                self._digits = token.digits
                self._pairing_channel = token.channel
            self._log("the Chuk app has not confirmed this computer yet; waiting again")
            return
        probe = Pairing.initiator(
            device_id=self._device_id,
            device_identity=self._identity,
            sas_digits=self._sas_digits,
            channel_id=self._channel_id,
        )
        with self._code_lock:
            self._pairing_code = probe.pairing_code
            self._digits = probe.pairing_code.rpartition("-")[2]
            self._pairing_channel = new_pairing_channel()
        self._log("the pairing code expired unused; here is a fresh one")
        if self._on_pairing_reset is not None:
            try:
                self._on_pairing_reset()
            except Exception as exc:  # noqa: BLE001 - printing must not kill the pipe
                self._log(f"could not report the fresh pairing code: {exc}")

    def _on_cloud_controller_event(self, event: str, token: int) -> None:
        """The cloud pipe derived a controller join / leave from its traffic. Same
        two calls the loopback relay's peer events make, same party code."""
        party = self._party
        if party is None:
            return
        if event == EVENT_JOIN:
            party.on_controller_joined(token)
        elif event == EVENT_LEAVE:
            party.on_controller_left(token)

    def stop(self) -> None:
        stop_event = getattr(self, "_background_stop", None)
        if stop_event is not None:
            stop_event.set()
        updates = getattr(self, "_updates", None)
        if updates is not None:
            updates.stop()
        keeper = getattr(self, "_grant_keeper", None)
        if keeper is not None:
            keeper.stop()
        if getattr(self, "_grant_broker", None) is not None and (
            mcp_client.GRANTS.broker is self._grant_broker
        ):
            mcp_client.GRANTS.broker = None
        try:
            mcp_client.GRANTS.dead_listeners.remove(self._on_mcp_grant_dead)
        except ValueError:
            pass
        proactive = getattr(self, "_proactive", None)
        if proactive is not None:
            proactive.stop()
        automations = getattr(self, "_automations", None)
        if automations is not None:
            automations.stop()
        calls = getattr(self, "_calls", None)
        if calls is not None:
            calls.stop()
        mail = getattr(self, "_agent_mail", None)
        if mail is not None:
            mail.stop()
        for gateway in getattr(self, "_gateways", None) or []:
            try:
                gateway.stop()
            except Exception:  # noqa: BLE001
                pass
        # Room members first: each is an executor thread of its own, and stopping
        # them unregisters their senders, so nothing is left registered as
        # reachable once this host is down.
        self._room_agents.shutdown()
        self._peer_hub.shutdown()
        if self._party is not None:
            self._party.stop()
            self._party = None
        self._relay.stop()
        # The in-memory timers only: their rows stay, and the next start
        # fires what is due (F9).
        self._cancel_ack_timers()
        notifier = getattr(self, "_notifier", None)
        close = getattr(notifier, "close", None)
        if callable(close):
            try:
                close()
            except Exception:  # noqa: BLE001
                pass
        if self._containers is not None:
            # Releases the handles. The agent's own container is deliberately left
            # in place: it is the box the agent installed into, and the next start
            # reuses it (§6). Task-scoped children are removed by their cleanup.
            self._containers.shutdown()
        self._roster.close()
        self._coworker_names.close()
        # After every executor: their last turns are handed over by then.
        shutdown_topic_memory()
        # After every executor: their queued memory writes drain first.
        shutdown_memory_service()

    def _sweep_orphan_runs(self) -> None:
        """A run still ``running`` in the store was cut off by a crash or a
        restart of this host. Close it as failed so no client ever sees a stale
        run as live (docs/WIRE_CONTRACT.md)."""
        try:
            store = StateStore(self._db_path)
            try:
                # Read first: the sweep closes them (F3 resumes or reports).
                try:
                    cut_off = store.open_runs()
                except Exception:  # noqa: BLE001 — an old store: sweep only
                    cut_off = []
                swept = store.sweep_orphan_runs()
            finally:
                store.close()
        except Exception as exc:  # noqa: BLE001 — a sweep must not block startup
            self._log(f"could not sweep orphan runs: {type(exc).__name__}: {exc}")
            return
        if swept:
            self._log(f"closed {swept} run(s) left running by a previous host process")
        self._queue_resumes(cut_off)

    # -- tasks a restart cut off (F3) ---------------------------------------

    def _queue_resumes(self, runs: list[dict]) -> None:
        """Pick what to do with each run a restart cut off. One resume per
        thread, only for a run the user or an automation started less than
        :data:`RESUME_WINDOW_SECONDS` ago (a run parked on a paused AI service:
        for the pause window from when it parked), never for a resume run itself. The
        rest is reported as stopped. The list is kept in a file, so a second
        restart before the resume ran does not lose it."""
        path = self._workspace / "pending-resumes.json"
        pending = self._load_pending_resumes()
        now = time.time()
        known = {entry.get("run_id") for entry in pending}
        for row in runs:
            run_id = str(row.get("run_id") or "")
            origin = str(row.get("origin") or "")
            session_key = str(row.get("session_key") or "")
            if not run_id or not session_key or run_id in known:
                continue
            if origin not in ("app", "automation", ""):
                # A goal round, a job wake or a mail run owns its own retry;
                # a resume run is never resumed again.
                continue
            entry = {
                "run_id": run_id,
                "session_key": session_key,
                "origin": origin or "app",
                "started_at": float(row.get("started_at") or now),
                "automation_id": row.get("automation_id"),
            }
            if row.get("parked_at"):
                # Incident 2026-12-25: the run was parked on a paused AI
                # service. It is resumed for as long as the pause window
                # lasts from when it parked, not only for one hour.
                entry["parked_at"] = float(row["parked_at"])
            pending.append(entry)
            known.add(run_id)
        self._pending_resumes = pending
        self._save_pending_resumes(path)

    def _load_pending_resumes(self) -> list[dict]:
        path = self._workspace / "pending-resumes.json"
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            return []
        return [e for e in data if isinstance(e, dict)] if isinstance(data, list) else []

    def _save_pending_resumes(self, path: Path | None = None) -> None:
        path = path or self._workspace / "pending-resumes.json"
        pending = getattr(self, "_pending_resumes", [])
        try:
            if pending:
                tmp = path.with_suffix(".tmp")
                tmp.write_text(json.dumps(pending))
                os.replace(tmp, path)
            elif path.exists():
                path.unlink()
        except OSError as exc:
            self._log(f"could not store the pending resumes: {type(exc).__name__}")

    def _start_resume_worker(self) -> None:
        if not getattr(self, "_pending_resumes", None):
            return
        stop = getattr(self, "_background_stop", None) or threading.Event()

        def loop() -> None:
            while getattr(self, "_pending_resumes", None) and not stop.is_set():
                try:
                    self._process_resumes()
                except Exception as exc:  # noqa: BLE001 — never takes the host down
                    self._log(f"resume pass failed: {type(exc).__name__}")
                stop.wait(RESUME_POLL_SECONDS)

        threading.Thread(target=loop, name="agents-resume", daemon=True).start()

    def _process_resumes(self) -> None:
        """Start each pending resume once the executor is there; report the
        ones that ran out of time. Thread-safe enough: one worker thread."""
        pending = list(getattr(self, "_pending_resumes", []))
        if not pending:
            return
        now = time.time()
        executor = self._mail_executor()
        left: list[dict] = []
        resumed_threads: set[str] = set()
        for entry in pending:
            session_key = str(entry.get("session_key") or "")
            if entry.get("parked_at"):
                too_old = now - float(entry["parked_at"]) > PausePolicy.from_env().window
            else:
                too_old = now - float(entry.get("started_at") or 0) > RESUME_WINDOW_SECONDS
            if session_key in resumed_threads:
                continue  # one resume per thread covers every cut-off run of it
            if too_old:
                self._report_stopped(entry)
                continue
            if executor is None:
                left.append(entry)
                continue
            try:
                run_id = executor.submit_task(
                    session_key,
                    RESUME_PROMPT,
                    {"origin": ORIGIN_RESUME, "resumes": entry.get("run_id")},
                )
            except Exception as exc:  # noqa: BLE001 — report instead of losing it
                self._log(f"could not resume run {entry.get('run_id')}: {type(exc).__name__}")
                self._report_stopped(entry)
                continue
            resumed_threads.add(session_key)
            self._log(f"resumed run {entry.get('run_id')} as {run_id} after a restart")
        self._pending_resumes = left
        self._save_pending_resumes()

    def _report_stopped(self, entry: dict) -> None:
        notifier = getattr(self, "_notifier", None)
        notify = getattr(notifier, "notify_task_stopped", None)
        if not callable(notify):
            return
        try:
            notify(
                {
                    "run_id": entry.get("run_id"),
                    "session_key": entry.get("session_key"),
                    "automation_id": entry.get("automation_id"),
                }
            )
        except Exception as exc:  # noqa: BLE001
            self._log(f"could not report a stopped task: {type(exc).__name__}")

    # -- the task server without the app (F6) --------------------------------

    def _start_boot_provision(self) -> None:
        """A paired cloud host builds its task server from the stored account
        token, so automations, gateways, mail and resumes work after a restart
        before any app connects. A failure (no network, a dead token) is
        retried; the app's own provision still works as before."""
        if self._transport_kind != TRANSPORT_CLOUD or self._trust is None:
            return
        if os.environ.get("AGENTS_BOOT_PROVISION", "1") == "0":
            return
        party = self._party
        provision = getattr(party, "provision_at_boot", None)
        if not callable(provision):
            return
        stop = getattr(self, "_background_stop", None) or threading.Event()

        def loop() -> None:
            while not stop.is_set():
                current = self._party
                if current is None or current.task_server is not None:
                    return
                token = self._boot_token()
                if token is not None:
                    try:
                        if current.provision_at_boot(token):
                            self._log("task server started from the stored account (no app needed)")
                            return
                    except Exception as exc:  # noqa: BLE001 — retried
                        self._log(f"could not start the task server without the app: {type(exc).__name__}")
                stop.wait(BOOT_PROVISION_RETRY_SECONDS)

        threading.Thread(target=loop, name="agents-boot-provision", daemon=True).start()

    def _boot_token(self) -> dict | None:
        """The stored account token with the live (refreshed) session pair, or
        ``None`` when there is none or it is dead."""
        if self._credential_dead:
            return None
        token = self._account.token()
        if not isinstance(token, dict) or not token.get("access_token"):
            return None
        access = self._relay_access_token()
        if not access:
            return None
        session = self._session
        merged = {**token, "type": "account_authentication", "access_token": access}
        if session is not None:
            if session.refresh_token:
                merged["refresh_token"] = session.refresh_token
            if session.expires_at is not None:
                merged["expires_at"] = session.expires_at
        return merged

    def _reap_orphan_containers(self) -> None:
        """Remove containers a killed previous run left behind (§6 orphan reaper).

        Startup is the only safe moment for this: nothing of ours is running yet,
        so every managed container found is by definition an orphan.
        """
        if self._containers is None:
            return
        reaped = self._containers.reap_orphans()
        if reaped:
            self._log(
                f"reaped {len(reaped)} orphaned agent container(s) from a previous run"
            )

    # -- observable pairing info ----------------------------------------

    @property
    def port(self) -> int:
        return self._port

    @property
    def url(self) -> str:
        """Where the app reaches this host: the relay endpoint on the cloud pipe,
        the loopback relay on the developer one."""
        if self._transport_kind == TRANSPORT_CLOUD:
            return relay_ws_url(self._relay_base_url)
        return f"ws://{self._host_addr}:{self._port}"

    def set_pairing_reset_listener(self, listener: Callable[[], None] | None) -> None:
        """Be told when an expired pairing code was replaced by a fresh one, so
        the new code reaches the same place the first one was printed."""
        self._on_pairing_reset = listener

    @property
    def transport_kind(self) -> str:
        """``"cloud"`` or ``"local"`` — which pipe the party runs on."""
        return self._transport_kind

    @property
    def relay_base_url(self) -> str:
        return self._relay_base_url

    @property
    def relay_device_id(self) -> str:
        """The uuid4 the relay routes on. Not the crypto device id."""
        return self._relay_device_id

    @property
    def channel_id(self) -> str:
        return self._channel_id

    @property
    def uses_install_token(self) -> bool:
        """True when this host pairs with an install token from the app."""
        return self._install_token is not None

    @property
    def pairing_channel(self) -> str | None:
        """The bootstrap channel this host's unauthenticated socket is parked on,
        or ``None`` once the code is used (or when a stored pairing means none was
        ever minted). Key material: print it, never log it."""
        with self._code_lock:
            return self._pairing_channel

    def _current_pairing_channel(self) -> str | None:
        return self.pairing_channel

    @property
    def pairing_uri(self) -> str | None:
        """The one line a QR encodes, or ``None`` when there is nothing to pair.

        ``cowork://pair?c=<pairing channel>&k=<code>&r=<relay base url>`` — the
        scan path and the type-it-in path carry the same payload.
        """
        with self._code_lock:
            code = self._pairing_code
            channel = self._pairing_channel
        if not code or not channel:
            return None
        return pairing_uri(
            pairing_channel=channel, code=code, relay_base_url=self._relay_base_url
        )

    @property
    def pairing_code(self) -> str | None:
        """The one code this host will accept, or ``None`` once it has been used
        (or when a stored pairing means no code was ever minted)."""
        with self._code_lock:
            return self._pairing_code

    @property
    def agent(self) -> Agent:
        return self._agent

    @property
    def device_id(self) -> str:
        return self._device_id

    @property
    def party(self) -> HostParty | None:
        return self._party

    @property
    def secrets_vault(self) -> SecretsVault:
        """The user's secret set (docs/WIRE_CONTRACT.md, "Secrets"). Callers
        that start a child process take ``secrets_vault.env()``; nothing else
        reads the values."""
        return self._secrets_vault

    # -- model factory + task server wiring (called by HostParty) --------

    def _make_environment(self) -> BaseEnvironment:
        """This host agent's own execution environment.

        ``docker`` goes through the supervisor, so the agent gets **its** labelled
        container with the workspace bind-mounted and reused across turns.
        ``local`` runs on the host itself in the same workspace directory.
        """
        return self._environment_for(self._agent.id)

    # -- one sandbox per agent (§6, bead cowork-jo2) ---------------------

    def _primary_agent_ids(self) -> tuple[str, ...]:
        """The keys that mean "this host's own agent".

        The app calls it ``host:<device id>`` (the id it got at pairing), the
        roster calls it by its row id, and a client that names no session at all
        gets it too. All three are ONE agent and therefore one box.
        """
        return ("", "default", self._agent.id, host_agent_id(self._device_id))

    def _app_agent_id(self, session_key: str) -> str:
        """The app's agent id for a thread: a registered agent is its own
        session key; every other key is this host's own agent
        (``host:<device id>``). The avatar file and the sealed preview use it."""
        owner = owner_session_key(session_key)
        return owner if self._is_own_coworker(owner) else host_agent_id(self._device_id)

    def _stored_trusts(self) -> list[HostTrust]:
        """Every stored pairing. The host keeps one (``paired.json``)."""
        trust = getattr(self, "_trust", None)
        return [trust] if trust is not None else []

    def _is_own_coworker(self, agent_id: str) -> bool:
        """True when the app registered this id as an agent of its own.

        The app sends ``agent_create`` for every agent the user makes, with
        the id that is also its ``session_key``. That registration is what makes
        a key an agent; a key nobody registered — an old client's ``default``,
        a thread key from a test double — stays on this host's own agent, which
        is what it has always been. Guessing the other way round would hand a
        typo its own container and its own empty workspace.
        """
        if not agent_id or agent_id in self._primary_agent_ids():
            return False
        try:
            return any(
                row.get("agent_id") == agent_id and not row.get("host")
                for row in self._coworker_names.list()
            )
        except Exception:  # noqa: BLE001 — an unreadable roster is not a new agent
            return False

    def _agent_key(self, session_key: str) -> str:
        """The agent a session key belongs to: itself, or this host's agent.
        A chat a schedule opened (``<owner>#auto-<id>``, docs/WIRE_CONTRACT.md,
        "Automation guards") belongs to its owner's agent."""
        session_key = owner_session_key(session_key)
        return session_key if self._is_own_coworker(session_key) else self._agent.id

    def _agent_keys(self, session_keys: Iterable[str]) -> dict[str, str]:
        """:meth:`_agent_key` for many session keys from ONE roster read (the
        budget's spend sums cover every thread the store knows)."""
        keys = list(session_keys)
        primary = self._primary_agent_ids()
        try:
            coworkers = {
                row.get("agent_id")
                for row in self._coworker_names.list()
                if not row.get("host")
            }
        except Exception:  # noqa: BLE001 — an unreadable roster is not a new agent
            coworkers = set()
        owners = {key: owner_session_key(key) for key in keys}
        return {
            key: owners[key]
            if owners[key] and owners[key] not in primary and owners[key] in coworkers
            else self._agent.id
            for key in keys
        }

    def _stored_agent_model(self, agent_id: str) -> dict | None:
        """The agent's own model (docs/agents/AGENT_MODEL.md), or ``None``."""
        try:
            store = StateStore(self._db_path)
            try:
                data = store.load_feature(agent_id, "agent_model")
            finally:
                store.close()
        except Exception:  # noqa: BLE001 — the default model, not no turn
            return None
        if not isinstance(data, dict) or not isinstance(data.get("id"), str):
            return None
        return {k: v for k, v in data.items() if isinstance(v, str) and v.strip()}

    def _room_auto_ask(self):
        """The picker of a group in ``auto`` mode: one short call to the cheap
        model (:data:`ROOM_AUTO_MODEL_ID`). ``None`` before an account is
        provisioned; the group then answers with its fallback member."""
        select, factory = self._model_select, self._model_factory
        if select is None and factory is None:
            return None

        def ask(system: str, user: str) -> str:
            client = (
                select(ROOM_AUTO_MODEL_ID, None, "none")
                if select is not None
                else factory()
            )
            response = client.complete(
                [
                    {"role": "system", "content": system},
                    {"role": "user", "content": user},
                ]
            )
            return response.text or ""

        return ask

    # -- hosts that work together (CHAT-177) ---------------------------------

    def _send_peer_frame(self, frame: dict) -> bool:
        """One ``peer`` frame to the relay. Only the cloud pipe has a peer
        route; the loopback relay has no other host."""
        transport = self._cloud_transport
        return transport.send_peer_frame(frame) if transport is not None else False

    def _serves_agent(self, agent_id: str) -> bool:
        """True for an agent of this host that a peer may give a task to."""
        return agent_id in self._primary_agent_ids()[2:] or self._is_own_coworker(agent_id)

    def _peer_roster_rows(self) -> list[dict]:
        """This host's agents for a peer's ``agent_list``: id, name and the
        start of the persona (``memory/soul.md``)."""
        rows: list[dict] = []
        try:
            names = self._coworker_names.list()
        except Exception:  # noqa: BLE001 — an empty roster, not a dead frame
            names = []
        seen: set[str] = set()
        for row in names:
            agent_id = row.get("agent_id")
            if not isinstance(agent_id, str) or not agent_id or agent_id in seen:
                continue
            seen.add(agent_id)
            rows.append({
                "agent_id": agent_id,
                "name": row.get("name") or agent_id,
                "persona": self._persona_summary(agent_id),
            })
        own = host_agent_id(self._device_id)
        if own not in seen:
            rows.append({
                "agent_id": own,
                "name": self._agent.name,
                "persona": self._persona_summary(own),
            })
        return rows

    def _persona_summary(self, agent_id: str) -> str:
        try:
            soul = Path(self._workspace_for_agent(agent_id)) / "memory" / "soul.md"
            return soul.read_text(encoding="utf-8")[:200].strip()
        except (OSError, UnicodeDecodeError):
            return ""

    def _peer_tools_for(self, agent_id: str, session_key: str):
        """The peer tools of one run, or ``None`` while no peer is linked (the
        prompt then carries none of them)."""
        hub = getattr(self, "_peer_hub", None)
        if hub is None or not hub.has_peers():
            return None
        return hub.tools_for(agent_id, session_key)

    def _room_members_ready(self, room_id: str, members) -> None:
        """Bring a group's members online: a local member gets its own
        executor (the pool); a member on a peer host gets a sender over the
        peer route."""
        local = [m for m in members if not m.host_id or m.host_id == self._relay_device_id]
        self._room_agents.ensure_room(room_id, local)
        for member in members:
            if member.host_id and member.host_id != self._relay_device_id:
                self._room_binding.register(
                    member.agent_id,
                    self._peer_hub.remote_sender(member.host_id, member.agent_id, room_id),
                )

    def _room_member_name(self, agent_id: str) -> str:
        """A member's name: this host's name for it, else the name its own
        host gave it (the cached peer roster)."""
        cached = self._peer_hub.cached_name(agent_id)
        if cached and not self._serves_agent(agent_id):
            return cached
        return self._browser_coworker_name(agent_id)

    def _room_post(self, room_id: str, agent_id: str, text: str) -> bool:
        service = self._room_service
        return service.post_note(room_id, agent_id, text) if service is not None else False

    def _memory_transfer_handler(self) -> memory_transfer.MemoryTransfer:
        """The import/export handler (CHAT-267). Only an agent this host
        keeps (its own agent or one of its coworkers) gets a workspace; an
        unknown id is refused, never mapped to the host's own agent."""
        handler = getattr(self, "_memory_transfer", None)
        if handler is None:
            handler = self._memory_transfer = memory_transfer.MemoryTransfer(
                self._kept_workspace, log=self._log
            )
        return handler

    def _kept_workspace(self, agent_id: str) -> str | None:
        """The workspace of an agent that this host keeps, else ``None``."""
        own = (self._agent.id, host_agent_id(self._device_id))
        if agent_id in own or self._is_own_coworker(agent_id):
            return self._workspace_for_agent(agent_id)
        return None

    @staticmethod
    def _topic_memory_tick() -> None:
        service = shared_topic_memory()
        if service is not None:
            service.tick()

    def _topic_memory_handler(self) -> memory_topics.TopicMemoryFrames:
        """The topic memory frames, with the same rule for agents as the
        import: an unknown id is refused."""
        handler = getattr(self, "_topic_memory", None)
        if handler is None:
            handler = self._topic_memory = memory_topics.TopicMemoryFrames(
                self._kept_workspace, shared_topic_memory, log=self._log
            )
        return handler

    def _on_topic_memory_change(self, workspace: Path, paths: list[str]) -> None:
        """The memory of one Sidekick changed: ``memory_changed`` to the app."""
        agent_id = next(
            (
                row["agent_id"] for row in self._coworker_names.list()
                if isinstance(row.get("agent_id"), str) and self._is_own_coworker(row["agent_id"])
                and workspace.name == _agent_dirname(row["agent_id"])
            ),
            host_agent_id(self._device_id),
        )
        self._send_host_payload({"type": memory_topics.CHANGED, "agent_id": agent_id, "paths": paths})

    def _on_memory_files_done(self, session_key: str, status: dict) -> bool:
        """The files that the user gave are read: the agent tells the result.
        False while no executor runs; the memory asks again later."""
        from chuk_agents_runtime.topic_store import files_done_message

        return bool(self._submit_session_task(session_key, files_done_message(status), {"origin": "job"}))

    def _workspace_for_agent(self, agent_id: str) -> str:
        """The host directory an agent works in — one per agent, never shared.

        The host's own agent keeps the directory it always had. Every other
        agent gets ``<agents dir>/<name>-<digest of its id>``: the digest is
        what makes it collision-free, because an agent name is whatever the
        user typed and two of them can read alike.
        """
        if self._agent_key(agent_id) == self._agent.id:
            return self._agent.workspace_dir or str(self._agents_dir / self._agent.name)
        workspace = self._agents_dir / _agent_dirname(agent_id)
        if not workspace.exists():
            workspace.mkdir(parents=True, exist_ok=True)
            # Only on the first look: the shipped seed skills go in once, so a
            # new agent can act out of the box. Re-seeding on every call
            # would put a disk walk behind a status request.
            seeded = seed_workspace_skills(workspace)
            if seeded:
                self._log(
                    f"[cowork-host] seeded skills for {agent_id}: {', '.join(seeded)}"
                )
        return str(workspace)

    def _agent_home_for(self, agent_key: str) -> str:
        """``<state home>/homes/<digest>``: the directory a local agent sees
        as ``$HOME`` under bwrap. One per agent, mode 0700, inside the
        hidden state home, so no other agent's command can reach it."""
        import hashlib

        digest = hashlib.sha256(agent_key.encode("utf-8")).hexdigest()[:24]
        home = self._workspace / "homes" / digest
        home.mkdir(parents=True, exist_ok=True, mode=0o700)
        return str(home)

    def _environment_for(self, session_key: str) -> BaseEnvironment:
        """That agent's sandbox: its own container, its own workspace.

        Cached per agent, so one agent talks to the SAME box across its
        turns. With the docker backend the box is a container labelled with that
        agent id (``cowork.agent``); with the local backend it is that agent's
        own directory. Either way two agents never share one.
        """
        key = self._agent_key(session_key)
        existing = self._environments.get(key)
        if existing is not None:
            return existing
        workdir = self._workspace_for_agent(key)
        if self._containers is not None:
            environment = self._containers.environment(key)
        else:
            # The local backend enforces ``secrets_env`` only (it runs on the
            # host itself); the docker one enforces every permission.
            environment = make_environment(
                "local",
                workdir=workdir,
                policy_provider=self._permissions.provider_for(key),
                sandbox_fallback=self._sandbox_fallback,
                # The agent's own persistent home under bwrap (CHAT-290):
                # what it installs and configures survives the call and a
                # host restart, as in its docker box.
                home_dir=self._agent_home_for(key),
            )
        self._environments[key] = environment
        return environment

    def _make_model_wiring(
        self, token: dict
    ) -> tuple[ModelFactory, ModelSelect | None]:
        """Build the default model factory and, in production, the per-task model
        selector. The mock/override path returns no selector, so an offline run
        always uses the injected factory and spends no credits regardless of what
        model a task names."""
        if self._model_factory_override is not None:
            self._log("using injected model factory (no backend, no credits)")
            return self._model_factory_override, None
        supabase_url = token.get("supabase_url") or self._supabase_url
        anon_key = token.get("anon_key") or self._anon_key
        if not supabase_url or not anon_key:
            raise RuntimeError(
                "no Supabase URL / anon key: set --supabase-url and --anon-key "
                "(or SUPABASE_URL / SUPABASE_ANON_KEY) or provide them in the token"
            )
        expires_at = token.get("expires_at")
        session = SupabaseSession(
            access_token=token.get("access_token", ""),
            refresh_token=token.get("refresh_token", ""),
            supabase_url=supabase_url,
            anon_key=anon_key,
            # Without the deadline the session believes it never expires and the
            # relay handshake keeps offering a dead JWT (bead cowork-fm8w).
            expires_at=(
                float(expires_at)
                if isinstance(expires_at, (int, float)) and not isinstance(expires_at, bool)
                else None
            ),
        )
        # Keep the live session so the task server can hand its (refreshable)
        # access token to the executor for appSession MCP connectors.
        self._session = session
        # Who may refresh depends on whose session this is (_wire_session).
        self._wire_session(session)
        # The memory sidecar needs the session; start it now, not on the
        # first task's recall (bead chuk_chat-4xc5): it takes ~6 s to come
        # up, and the first task after a restart recalled nothing.
        self._warm_memory_service()
        # A (re)connecting app that already adopted a rotated pair acks it here.
        self._note_incoming_token(token)
        # The account owner, for the notification rows (owner-only RLS).
        self._user_id = str(token.get("user_id") or "")
        self._log("resolving a model from the account (one /v1/models_info call)...")
        models = fetch_models_info(session)
        # The same list prices every run (chuk_agents_runtime.cost): the
        # ``pricing`` the API bills with, per provider.
        self._price_book = PriceBook(models)
        return resolve_backend_model_wiring(
            session, preferred_model_id=self._model_id,
            preferred_provider=self._provider_slug, reasoning_effort=self._reasoning_effort,
            models=models,
        )

    def _build_task_server(
        self,
        opener: AgentsFrameOpener,
        sealer: AgentsFrameSealer,
        token: dict,
        party: HostParty,
    ) -> TaskServer:
        # This session's sealer, for frames the host itself originates.
        self._sealer = sealer
        # §15 step 7 landed. Which pair the host runs on is decided here
        # (host_credential.py): its own independent session when it has a live
        # one, else what the frame carries. Asking for an independent session
        # goes out first, so a model resolve that fails below does not lose it.
        token, want_host_session = self._provision_token(token)
        if want_host_session:
            self._ask_for_host_session("provisioned_without_own_session")
        model_factory, model_select = self._make_model_wiring(token)
        # Room members are built off the same wiring (docs/ROOMS_GOING_LIVE.md):
        # the pool reads these live, so a member started for the next room runs
        # on the account this connection provisioned.
        self._model_factory = model_factory
        self._model_select = model_select
        # A fresh controller connection: hand over any pair the host rotated
        # while nobody was attached (unless this provision already carried it).
        self._flush_pending_session_rotation()
        # ...and every call that still rings (docs/WIRE_CONTRACT.md, "The agent
        # calls the user"): the app may have reconnected after a network drop.
        self._resend_ringing_calls()
        # The first moment a mail run can start (docs/AGENT_MAIL.md §7). The
        # mail thread retries shortly until this task server is up.
        self._on_agent_mail_signal("provisioned")
        environment = self._make_environment()
        # A fresh roster connection, opened in the party thread that will use it
        # (sqlite3 connections are single-thread). It reads the same roster file.
        serve_roster = RosterStore(self._roster_path)

        # A RoomService for this session: the room stores are opened here, in the
        # party thread that will use them (sqlite3 is single-thread), reading the
        # same files across sessions; the binding is the host's persistent one.
        # ``emit`` seals a room reply and sends it to the app over this session's
        # channel, the same path the executor's own results take.
        # The task server is built below; ``emit`` reads it at call time and
        # uses its ordered path (bead chuk_chat-9i41) once it exists.
        built: list[TaskServer] = []

        def emit(payload: dict) -> None:
            if built and built[0].send_host_payload(payload, sealer):
                return
            sealed = sealer.seal(encode_payload(payload))
            party.send_result_frame(frame_to_b64(sealed.to_bytes()))

        room_service = RoomService(
            room_store=RoomStore(self._room_store_path),
            binding=self._room_binding,
            emit=emit,
            transcript=RoomTranscriptStore(self._room_transcript_path),
            # The missing call of docs/ROOMS_GOING_LIVE.md: one executor per
            # member, started on demand and registered in the binding, so a
            # member answers instead of reporting offline. A member on a peer
            # host (CHAT-177) gets a sender over the peer route instead.
            members_ready=self._room_members_ready,
            local_host_id=self._relay_device_id,
            # Groups (docs/ROOMS_GOING_LIVE.md, "Groups"): the cheap model of
            # ``auto`` mode, the lead's hand-off tool, the members' names, and
            # an exchange on its own thread so this session's frame loop stays
            # free while members work.
            ask_model=self._room_auto_ask,
            arm_handoff=self._room_agents.arm_handoff,
            name_for=self._room_member_name,
            background=True,
            auto_timeout=ROOM_AUTO_TIMEOUT_SECONDS,
        )
        self._room_service = room_service

        task_server = TaskServer(
            roster=serve_roster,
            agent_id=self._agent.id,
            opener=opener,
            sealer=sealer,
            environment=environment,
            # One sandbox per agent (bead cowork-jo2): every session key that is
            # not this host's own agent gets its own container/workspace.
            environment_factory=self._environment_for,
            model_factory=model_factory,
            model_select=model_select,
            db_path=self._db_path,
            send_frame=party.send_result_frame,
            send_routed_frame=getattr(party, "send_routed_result", None),
            system_prompt=self._agent.persona or DEFAULT_SYSTEM_PROMPT,
            workspace=self._agent.workspace_dir or None,
            estop_path=self._estop_path,
            on_room_frame=lambda payload: dispatch_room_frame(room_service, payload),
            # appSession MCP connectors (GitHub etc.) authenticate server-side
            # with the account token; read it live off the session so a refresh
            # carries to the next task.
            account_token_provider=(
                (lambda: self._session.access_token if self._session else None)
            ),
            account_session_provider=lambda: self._session,
            browser_mcp=self._browser_mcp,
            local_browser_mcp=self._local_browser_mcp,
            # Run ownership (docs/WIRE_CONTRACT.md): the run outlives the socket;
            # the host is told when it ends, when it waits on an approval, and
            # when a later account frame carries fresh tokens.
            on_run_finished=self._on_run_finished,
            on_approval_pending=self._on_approval_pending,
            on_account_frame=self._on_reprovision,
            # The app rendered a live ``done`` (docs/WIRE_CONTRACT.md,
            # ``run_ack``): disarm that run's while-away timer.
            on_run_ack=self._on_run_ack,
            # Incident 2026-12-25: a run parked because the AI service is
            # paused, and the first answer after it (one push per incident).
            on_upstream_status=self._on_upstream_status,
            # The secret set every task injects and masks against.
            secrets=self._secrets_vault,
            on_secret_request_pending=self._on_secret_request_pending,
            # Automations: the manager for the session-scoped tools, and the
            # app's control / list frames.
            automations=getattr(self, "_automations", None),
            on_automation_frame=self._on_automation_frame,
            # Skills (docs/WIRE_CONTRACT.md, "Skills"): the executor answers the
            # app's ``skills_list`` / ``skill_control`` itself; the seed root
            # tells it which of the workspace's skills are the shipped ones.
            skills_seed_root=(lambda d: str(d) if d else None)(seed_skills_dir()),
            # A finished background job's ``job`` frame, when no run of its
            # session is live to carry it.
            job_frame_sender=self._send_host_payload,
            # Agent names (docs/WIRE_CONTRACT.md, "Agent names").
            on_agent_frame=self._on_agent_frame,
            # The agent calls the user (docs/WIRE_CONTRACT.md, "The agent calls
            # the user"): ``call_user`` / ``call_status`` and the app's
            # ``voice_call_state``.
            calls=getattr(self, "_calls", None),
            on_call_frame=self._on_call_frame,
            # Agent mail (docs/AGENT_MAIL.md §7): the mail tools, and the
            # restricted run of an unknown mail.
            agent_mail=getattr(self, "_agent_mail", None),
            # Per-action approvals (docs/WIRE_CONTRACT.md, "Per-action
            # approvals"): each agent's policy and the store for "always".
            action_approvals=getattr(self, "_action_approvals", None),
            # Cost per run and weekly budget (docs/WIRE_CONTRACT.md): read live,
            # so a re-provision's fresh price list applies to the next run.
            price_book=lambda: getattr(self, "_price_book", None),
            budget=getattr(self, "_budget", None),
            # The Home dashboard (docs/DASHBOARD.md): the host's one store, and
            # the name the user gave each agent, stamped as ``by``.
            dashboard=self._dashboard,
            agent_name_for=self._browser_coworker_name,
            # Hosts that work together (CHAT-177).
            peer_tools_for=lambda key: self._peer_tools_for(self._agent_key(key), key),
            on_host_peer_frame=self._peer_hub.handle_app_frame,
        )
        built.append(task_server)
        return task_server

    # -- run ownership hooks (docs/WIRE_CONTRACT.md) ----------------------

    def _on_reprovision(self, token: dict) -> None:
        """A later ``account_authentication`` frame: refresh the live Supabase
        session in place. The model factory closes over this object, so every
        later model call carries the new token with no rebuild. This is also
        the fix for a host token going stale when the app rotates its refresh
        token mid-session."""
        # Every connection provisions, so this is also a controller that
        # (re)attached: hand it the calls that still ring. Before the session
        # check, because a host on an injected model has no session.
        self._resend_ringing_calls()
        session = self._session
        if session is None or not isinstance(token, dict):
            return
        decision = decide_provision(
            token, current_kind=self._credential_kind, dead=self._credential_dead
        )
        if not decision.adopt:
            # The host holds its own live session. The app's token (an old app's
            # whole pair, or a new app's access token) changes nothing: storing
            # it would put the host back on the app's refresh-token family.
            user_id = token.get("user_id")
            if isinstance(user_id, str) and user_id:
                self._user_id = user_id
            return
        previous = (session.access_token, session.refresh_token, self._credential_kind)
        access = token.get("access_token")
        refresh = token.get("refresh_token")
        if isinstance(access, str) and access:
            session.access_token = access
        if isinstance(refresh, str) and refresh:
            session.refresh_token = refresh
        expires = token.get("expires_at")
        if isinstance(expires, (int, float)) and not isinstance(expires, bool):
            session.expires_at = float(expires)
        user_id = token.get("user_id")
        if isinstance(user_id, str) and user_id:
            self._user_id = user_id
        self._credential_kind = decision.kind
        self._credential_dead = False
        if decision.persist:
            self._persist_account_token(token, kind=decision.kind)
        if decision.kind == KIND_HOST:
            # A pair the host rotated in the app's family is not the host's
            # concern any more: stop offering it to the app.
            self._pending_session_rotation = None
            self._log("the host now runs on its own account session")
            if previous[2] == KIND_HOST and previous[1] != session.refresh_token:
                self._revoke_session_quietly(previous[0], session)
        else:
            self._log("account session refreshed in place from a new token frame")
        if decision.want_host_session:
            self._ask_for_host_session("provisioned_without_own_session")
        # An app that adopted our rotated pair sends it back: that is the ack.
        self._note_incoming_token(token)
        # Wake a refresh that is waiting for exactly this frame (c91).
        session.mark_reprovisioned()
        # A fresh token is the moment to retry what could not be delivered.
        notifier = getattr(self, "_notifier", None)
        if notifier is not None:
            notifier.flush_outbox()

    # -- account session: who refreshes, and how the pair stays in sync (c91) --

    def _persist_account_token(self, token: dict, *, kind: str | None = None) -> None:
        """Write the account credential to ``account.json`` (0600).

        Called on every path that changes the pair — the first provision, a later
        ``account_authentication``, and the host's own rotation — because the
        relay handshake needs a token that is still alive at the *next* process
        start, not only in this one."""
        if kind is not None and isinstance(token, dict):
            token = {**token, "session_kind": kind}
        try:
            if self._account.save_token(token):
                self._log("account token persisted for the next relay handshake")
        except OSError as exc:
            self._log(f"could not persist the account token: {exc}")

    def _account_session(self) -> SupabaseSession | None:
        """The live account session, built from the persisted token when nothing
        has provisioned one yet.

        This is what lets a host that has been running alone for months still
        hold a valid access token: the existing :class:`SupabaseSession` owns the
        three freshness paths (bead cowork-c91) and this only makes sure one
        exists before any app has connected. It is replaced, not duplicated, by
        the session the next provisioning builds.
        """
        if self._session is not None:
            return self._session
        token = self._account.token()
        if token is None:
            return None
        supabase_url = token.get("supabase_url") or self._supabase_url
        anon_key = token.get("anon_key") or self._anon_key
        if not supabase_url or not anon_key:
            self._log(
                "a token is stored but no Supabase URL / anon key: cannot refresh "
                "it (set --supabase-url / --anon-key)"
            )
            return None
        session = SupabaseSession(
            access_token=str(token.get("access_token") or ""),
            refresh_token=str(token.get("refresh_token") or ""),
            supabase_url=str(supabase_url),
            anon_key=str(anon_key),
            expires_at=(
                float(token["expires_at"])
                if isinstance(token.get("expires_at"), (int, float))
                and not isinstance(token.get("expires_at"), bool)
                else None
            ),
        )
        self._credential_kind = stored_kind(token)
        self._wire_session(session)
        self._session = session
        self._warm_memory_service()
        self._user_id = str(token.get("user_id") or getattr(self, "_user_id", "") or "")
        return session

    def _warm_memory_service(self) -> None:
        """Start the Hindsight sidecar in the background once a session
        exists. Non-blocking, idempotent, and a no-op for another backend.
        Only the real host (``agents-host run``) sets :attr:`warm_memory`; a
        host built in a test never spawns the sidecar this way."""
        if not getattr(self, "warm_memory", False) or shared_topic_memory() is not None:
            return
        try:
            service = shared_memory_service()
            if service is not None:
                service.wait_ready(0)
        except Exception:  # noqa: BLE001 — memory is optional; never fail provisioning
            pass

    def _refresh_rejected_token(self, token: str) -> bool:
        """The relay refused this access token. Refresh that exact token once and
        report whether the next dial is a new attempt.

        True means redial immediately: either the credential changed, or GoTrue
        refused the refresh token for good and the next dial parks on the heal
        channel instead. False leaves the ordinary backoff in place, so a relay
        that is down (or a GoTrue that is down) is not hammered.
        """
        session = self._account_session()
        if session is None:
            return False
        if self._credential_kind == KIND_ACCESS_ONLY:
            # An access token with no refresh token behind it: nothing can
            # renew it here, only the app can.
            self._mark_credential_dead("the refused access token has no refresh token")
            return self._trust is not None
        try:
            session.refresh(reason="relay_rejected", seen_token=token)
        except Exception as exc:  # noqa: BLE001 - a failed refresh must not kill the pipe
            self._log(f"could not refresh the refused account token: {type(exc).__name__}: {exc}")
            if refresh_is_dead(exc):
                self._mark_credential_dead("GoTrue refused the refresh token")
                return self._trust is not None
            return False
        fresh = session.access_token or ""
        return bool(fresh and fresh != token)

    def _relay_access_token(self) -> str | None:
        """A CURRENT access token for the relay handshake, or ``None`` while this
        host has never been provisioned (so it bootstraps by pairing instead) or
        while its credential is dead (so it parks on the heal channel).

        An expired token is refreshed through the session — the same single path
        every other caller uses. A refresh that fails on the network is not
        fatal here: the stale token is still offered, the relay answers
        ``auth_error``, and the party redials with backoff. A refresh GoTrue
        refuses for good is different: offering that token again can never work,
        and it is the only credential the relay would have taken from this host,
        so a paired host parks on its heal channel instead (host_credential.py).
        """
        session = self._account_session()
        if session is None:
            return None
        if self._credential_kind == KIND_ACCESS_ONLY and session.is_expired():
            self._mark_credential_dead(
                "the app's access token expired and no refresh token is held"
            )
        if self._credential_dead and self._trust is not None:
            return self._retry_dead_credential(session)
        if session.is_expired():
            try:
                session.refresh(reason="token_expired")
            except Exception as exc:  # noqa: BLE001 - a failed refresh must not kill the pipe
                self._log(f"could not refresh the account token: {type(exc).__name__}: {exc}")
                if refresh_is_dead(exc):
                    self._mark_credential_dead("GoTrue refused the refresh token")
                    if self._trust is not None:
                        return None
        return session.access_token or None

    # -- a dead credential, and the heal channel (host_credential.py) ------

    def _retry_dead_credential(self, session: SupabaseSession) -> str | None:
        """Try a dead refresh token once more, at most every HEAL_RETRY_SECONDS.

        Returns the fresh access token when GoTrue took it after all, else None
        (the dial then parks on the heal channel)."""
        now = time.monotonic()
        if now < self._heal_retry_at or self._credential_kind == KIND_ACCESS_ONLY:
            return None
        self._heal_retry_at = now + HEAL_RETRY_SECONDS
        try:
            session.refresh(reason="heal_retry")
        except Exception as exc:  # noqa: BLE001 - still dead is the expected answer
            self._log(f"the account session is still dead ({type(exc).__name__})")
            return None
        self._credential_dead = False
        self._log("the account session works again; leaving the heal channel")
        return session.access_token or None

    def _mark_credential_dead(self, why: str) -> None:
        """Record that the held session can never be refreshed again."""
        if self._credential_dead:
            return
        self._credential_dead = True
        self._heal_retry_at = time.monotonic() + HEAL_RETRY_SECONDS
        if self._trust is not None:
            self._log(
                f"the account session is dead ({why}); the host now waits on its "
                "heal channel for a paired app to renew it — no new pairing needed"
            )
        else:
            self._log(f"the account session is dead ({why}) and this host is not paired")
        if self._controller_attached():
            self._ask_for_host_session("credential_dead")

    def _on_session_refresh_failed(self, exc: Exception) -> None:
        """The session's own refresh against GoTrue failed (any caller)."""
        if refresh_is_dead(exc):
            self._mark_credential_dead("GoTrue refused the refresh token")

    def _current_heal_channel(self) -> str | None:
        """The heal channel to park on, or None while a credential works.

        Only a paired host has one: it is derived from the channel key the paired
        app also holds, and that app is the only one that can use it."""
        trust = self._trust
        if trust is None:
            return None
        if not self._credential_dead and self._account_session() is not None:
            return None
        try:
            return derive_heal_channel(trust.channel_key, trust.channel_id)
        except ValueError as exc:
            self._log(f"cannot derive the heal channel: {exc}")
            return None

    def _ask_for_host_session(self, reason: str) -> bool:
        """Ask the attached app to mint this host a session of its own
        (``host_session_request``). At most once per interval: the app calls the
        API on each ask, and the API limits how often it mints."""
        now = time.monotonic()
        asked = self._host_session_asked_at
        if asked is not None and now - asked < HOST_SESSION_REQUEST_INTERVAL_SECONDS:
            return False
        sent = self._send_host_payload({"type": TYPE_HOST_SESSION_REQUEST, "reason": reason})
        if sent:
            self._host_session_asked_at = now
            self._log(f"asked the app for an account session of the host's own ({reason})")
        return sent

    def _provision_token(self, token: dict) -> tuple[dict, bool]:
        """The pair the task server is built on, and whether to ask the app for an
        independent session. Persists what the decision says to persist."""
        decision = decide_provision(
            token, current_kind=self._credential_kind, dead=self._credential_dead
        )
        if not decision.adopt:
            chosen = dict(self._account.token() or {})
            # The live session wins over the file: a write that failed must not
            # rebuild the host on a stale or empty pair.
            live = self._session
            if live is not None and live.access_token:
                chosen["access_token"] = live.access_token
                if live.refresh_token:
                    chosen["refresh_token"] = live.refresh_token
                if live.expires_at is not None:
                    chosen["expires_at"] = live.expires_at
            for key in ("supabase_url", "anon_key", "user_id"):
                if not chosen.get(key) and token.get(key):
                    chosen[key] = token[key]
            return chosen, False
        self._credential_kind = decision.kind
        self._credential_dead = False
        if decision.persist:
            self._persist_account_token(token, kind=decision.kind)
        return token, decision.want_host_session

    def _wire_session(self, session: SupabaseSession) -> None:
        """Who may refresh this session, and what happens when it rotates.

        * The host's own session: the host refreshes it whenever it needs to.
          Nobody else holds that refresh token, so there is nothing to report.
        * The app's session (an old app): the c91 rule — with the app attached
          the app is the token source, alone the host refreshes and reports the
          rotated pair back.
        * An access token only: never refreshed here; the app is asked.
        """
        session.may_self_refresh = lambda: self._credential_kind == KIND_HOST or (
            self._credential_kind != KIND_ACCESS_ONLY and not self._controller_attached()
        )
        session.request_reprovision = self._request_reprovision
        session.on_self_refreshed = self._on_session_self_refreshed
        session.on_refresh_failed = self._on_session_refresh_failed

    def _revoke_session_quietly(self, access_token: str, session: SupabaseSession) -> None:
        """Sign out the host's previous own session, best effort, off-thread.

        A new independent session replaced it, so the old one is only a live
        credential nobody uses. Skipped when the two cannot be told apart."""
        old_id = _jwt_session_id(access_token)
        if old_id is None or old_id == _jwt_session_id(session.access_token):
            return
        url = f"{session.supabase_url.rstrip('/')}/auth/v1/logout"
        anon_key = session.anon_key

        def _run() -> None:
            try:
                import httpx

                with httpx.Client(timeout=10.0) as client:
                    client.post(
                        url,
                        params={"scope": "local"},
                        headers={
                            "apikey": anon_key,
                            "Authorization": f"Bearer {access_token}",
                        },
                    )
            except Exception:  # noqa: BLE001,S110 - hygiene only; nothing depends on it
                pass

        threading.Thread(target=_run, name="agents-host-revoke", daemon=True).start()

    def _send_host_payload(self, payload: dict) -> bool:
        """Seal a host-originated payload with the current session's sealer and
        send it to the attached app. False when there is no session or no
        controller (the party drops frames while none is attached)."""
        party, sealer = self._party, self._sealer
        if isinstance(party, CloudHostParty):
            sealer = party._sealer
        if party is None or sealer is None or not self._controller_attached():
            return False
        try:
            # One ordered path with the executor's own frames (bead
            # chuk_chat-9i41): both seal with this sealer, so a host frame sent
            # around the result pump could overtake an executor frame sealed
            # before it, and the app would drop that one as a replay.
            ordered = getattr(getattr(party, "_task_server", None), "send_host_payload", None)
            if ordered is not None and ordered(payload, sealer):
                return True
            sealed = sealer.seal(encode_payload(payload))
            party.send_result_frame(frame_to_b64(sealed.to_bytes()))
            return True
        except Exception as exc:  # noqa: BLE001 — a relay hiccup must not raise into a refresh
            self._log(f"could not send {payload.get('type')}: {type(exc).__name__}")
            return False

    def _request_reprovision(self, reason: str) -> None:
        """Ask the attached app for a fresh token pair (docs/WIRE_CONTRACT.md
        ``reprovision_request``). The app answers with a normal
        ``account_authentication`` frame, which lands in ``_on_reprovision``.
        A host that holds only an access token also asks for a session of its
        own, since nothing else can ever renew it."""
        self._log(f"asking the app to re-provision ({reason})")
        self._send_host_payload({"type": "reprovision_request", "reason": reason})
        if self._credential_kind == KIND_ACCESS_ONLY:
            self._ask_for_host_session(reason)

    def _on_session_self_refreshed(self, session: SupabaseSession) -> None:
        """The host refreshed on its own (no controller attached) and GoTrue
        rotated the pair — the app's copy is now dead. Report the new pair
        (``account_session_rotated``): now if someone is attached, else pending
        until the next connect, until the app acks by sending it back.

        The host's own session is different: nobody else holds that refresh
        token, so the rotated pair is only persisted, never reported."""
        from datetime import UTC, datetime

        # Any refresh GoTrue accepted proves the credential is alive again.
        self._credential_dead = False
        if self._credential_kind == KIND_HOST:
            self._persist_account_token(
                {
                    "access_token": session.access_token,
                    "refresh_token": session.refresh_token,
                    **({"expires_at": session.expires_at} if session.expires_at else {}),
                },
                kind=KIND_HOST,
            )
            self._log("the host refreshed its own account session")
            return

        payload = {
            "type": "account_session_rotated",
            "access_token": session.access_token,
            "refresh_token": session.refresh_token,
            "rotated_at": datetime.now(UTC).isoformat(),
        }
        if session.expires_at is not None:
            payload["expires_at"] = session.expires_at
        self._pending_session_rotation = payload
        self._persist_account_token(payload)
        self._log("account session refreshed by the host; reporting the rotated pair")
        self._flush_pending_session_rotation()

    def _flush_pending_session_rotation(self) -> None:
        """Send the unacknowledged rotated pair if a controller is attached. The
        frame stays pending until acked — a send while detached is dropped by the
        party, and we cannot know delivery, only adoption."""
        pending = self._pending_session_rotation
        if pending is not None:
            self._send_host_payload(pending)

    def _note_incoming_token(self, token: dict) -> None:
        """An ``account_authentication`` frame carrying the refresh token the host
        rotated to means the app adopted the pair: the rotation is acknowledged."""
        pending = self._pending_session_rotation
        if pending is None or not isinstance(token, dict):
            return
        # A new app never sends a refresh token, so its ack is the adopted
        # access token; an old app still sends the pair back.
        refresh = token.get("refresh_token")
        access = token.get("access_token")
        if (refresh and refresh == pending.get("refresh_token")) or (
            access and access == pending.get("access_token")
        ):
            self._pending_session_rotation = None
            self._log("rotated account session acknowledged by the app")

    def _controller_attached(self) -> bool:
        party = self._party
        return bool(party is not None and party.controller_attached)

    def _on_run_finished(self, summary: dict) -> None:
        """A run ended on this host. With an app attached the user is watching
        the stream; with none, tell them another way. Here: the desktop
        notification. The cloud push is added by the notification phase on the
        same hook. The notification never carries the answer.

        A fired automation (``origin == "automation"``) is unattended by
        definition: the desktop toast fires even with a controller attached
        (its ``done`` says ``host_notified`` so the app draws no second one);
        the cloud push still only when nobody is attached."""
        # One line per run in the host log: where the time went between the
        # task frame and the answer (bead chuk_chat-4xc5).
        timing = summary.get("timing") if isinstance(summary, dict) else None
        if isinstance(timing, str) and timing:
            self._log(timing)
        # A message from the browser panel is answered in the panel. Only
        # when the panel got it: else the usual toast / push.
        if self._answer_browser_panel(summary):
            return
        # A gateway run (CHAT-184) was answered in its chat already.
        run_id = str(summary.get("run_id") or "") if isinstance(summary, dict) else ""
        if run_id and any(
            g.owns_run(run_id) for g in getattr(self, "_gateways", None) or []
        ):
            return
        origin = summary.get("origin") if isinstance(summary, dict) else None
        outcome = summary.get("automation_result") if isinstance(summary, dict) else None
        if isinstance(outcome, dict) and outcome.get("changed") is False:
            # "Notify only on change" (docs/WIRE_CONTRACT.md, "Event
            # triggers"): the run found nothing new. No toast, no push; the
            # app shows the run collapsed.
            self._log(f"automation {summary.get('automation_id')}: no change, not notified")
            return
        proactive = getattr(self, "_proactive", None)
        if proactive is not None and origin == "automation":
            # CHAT-182: a silent heartbeat, a repeated nudge, the daily cap,
            # and the quiet hours (queued until they end).
            try:
                if proactive.filter_run(summary):
                    return
            except Exception as exc:  # noqa: BLE001 — the gate fails open
                self._log(f"proactive gate failed: {type(exc).__name__}: {exc}")
        if origin == ORIGIN_MAIL_UNTRUSTED:
            # The restricted run of an unknown mail (docs/AGENT_MAIL.md §7)
            # ends as the note on the mail, which the app shows. No toast and
            # no push.
            return
        goal = summary.get("goal") if isinstance(summary, dict) else None
        if isinstance(goal, dict) and goal.get("continues") is True:
            # docs/WIRE_CONTRACT.md, "Goal mode": the next goal round is
            # already queued. One notification when the goal ends, not one
            # per round.
            self._log(f"goal {goal.get('id')}: round {goal.get('rounds_started')} done, continuing")
            return
        attached = self._controller_attached()
        # ``automation``, ``job``, ``mail`` and ``goal`` runs are unattended
        # by definition.
        automation = origin in ("automation", "job", ORIGIN_MAIL, "goal")
        if not attached and not automation and self._pipe_briefly_away():
            # CHAT-265: the relay pipe dropped a moment ago with an app on
            # it; it is usually back within seconds and the app replays the
            # run. Give it the ack window (extended once the pipe is back)
            # instead of pushing at once.
            self._arm_ack_timer(summary)
            return
        if attached and not automation:
            # The user is (supposedly) watching. Hold the announcement until the
            # app confirms it rendered the ``done`` (``run_ack``); if that never
            # comes, the answer must not stay unannounced (Bead cowork-sq3).
            self._arm_ack_timer(summary)
            return
        notifier = getattr(self, "_notifier", None)
        if notifier is None:
            return
        if attached:
            # Attached + automation: desktop only, once per run, with the
            # answer preview and the agent's avatar.
            notify = getattr(notifier, "notify_desktop_only", None)
            if getattr(self, "_desktop_notifier", None) is not None and callable(notify):
                notify(summary)
            return
        # Desktop toast + cloud push, one per run, on a background thread.
        notifier.notify_run_finished(summary)

    # -- run_ack delivery confirmation (Bead cowork-sq3) -------------------

    def _arm_ack_timer(self, summary: dict) -> None:
        """Start the while-away clock for a run that ended with an app attached.
        A second ``done`` for the same run (a retry) restarts the clock."""
        run_id = str(summary.get("run_id") or "") if isinstance(summary, dict) else ""
        if not run_id:
            return
        self._arm_wait(run_id, WAIT_RUN, summary, RUN_ACK_TIMEOUT_SECONDS)

    def _wait_store(self):
        """The durable clock store (the notifier's outbox), or ``None``."""
        store = getattr(getattr(self, "_notifier", None), "outbox", None)
        return store if hasattr(store, "arm") else None

    def _arm_wait(self, key: str, kind: str, data: dict, delay: float, *, persist: bool = True) -> None:
        """Push ``data`` after ``delay`` seconds unless a visible ack comes.
        The clock is also a row (F9): a host stop does not lose it."""
        timer = threading.Timer(max(0.0, delay), self._on_wait_due, args=(key, kind, data))
        timer.daemon = True
        with self._ack_lock:
            old = self._ack_pending.pop(key, None)
            self._ack_pending[key] = timer
            self._ack_armed_at[key] = time.monotonic()
        if old is not None:
            old.cancel()
        store = self._wait_store()
        if persist and store is not None:
            try:
                store.arm(key, kind, data, time.time() + delay)
            except Exception as exc:  # noqa: BLE001 — the in-memory clock still runs
                self._log(f"could not store an ack clock: {type(exc).__name__}")
        timer.start()

    def _disarm_wait(self, key: str) -> bool:
        with self._ack_lock:
            timer = self._ack_pending.pop(key, None)
            self._ack_armed_at.pop(key, None)
            self._ack_extended.pop(key, None)
        if timer is not None:
            timer.cancel()
        store = self._wait_store()
        if store is not None:
            try:
                store.disarm(key)
            except Exception:  # noqa: BLE001
                pass
        return timer is not None

    def _restore_waits(self) -> None:
        """Clocks a stopped host left armed (F9). A run clock fires now when
        it is due, else it is armed for the rest of its time. An approval or
        key clock is dropped: its run died with the host, and F3 reports it."""
        store = self._wait_store()
        if store is None:
            return
        try:
            waits = store.waits()
        except Exception:  # noqa: BLE001
            return
        now = time.time()
        for key, kind, data, due_at in waits:
            if kind != WAIT_RUN:
                store.disarm(key)
                continue
            self._arm_wait(key, kind, data, max(0.0, due_at - now), persist=False)

    def _on_run_ack(self, payload: dict) -> None:
        """An app acked a ``done`` or a card. Only an ack that says the user
        SEES it (``visible: true``: the app is in the foreground and that
        thread is on screen) stops the push (F1). An app that only rendered it
        (a desktop window in the background, a phone with the screen off)
        does not, so the phone still rings."""
        if not isinstance(payload, dict):
            return
        if payload.get("visible") is not True:
            return
        run_id = str(payload.get("run_id") or "")
        if run_id:
            self._disarm_wait(run_id)
        approval_id = str(payload.get("approval_id") or "")
        if approval_id:
            self._disarm_wait(f"{WAIT_APPROVAL}:{approval_id}")
        secret_id = str(payload.get("secret_request_id") or "")
        if secret_id:
            self._disarm_wait(f"{WAIT_SECRET}:{secret_id}")

    def _on_ack_timeout(self, run_id: str, summary: dict) -> None:
        """Kept for callers of the old name: a run clock that ran out."""
        self._on_wait_due(run_id, WAIT_RUN, summary)

    def _on_wait_due(self, key: str, kind: str, data: dict) -> None:
        """No visible ack within the window: the app was attached but nobody
        looked (backgrounded, a desktop window nobody uses, a socket
        half-open, a lost frame). Push like a detached event. A run is pushed
        once (``notified_at``); ``seen_at`` stays unset, so the next replay
        says ``while_away`` too."""
        if kind == WAIT_RUN and self._extend_run_wait(key, kind, data):
            return
        with self._ack_lock:
            self._ack_armed_at.pop(key, None)
            self._ack_extended.pop(key, None)
            if self._ack_pending.pop(key, None) is None:
                return  # acked or cancelled in the meantime
        store = self._wait_store()
        if store is not None:
            try:
                store.disarm(key)
            except Exception:  # noqa: BLE001
                pass
        notifier = getattr(self, "_notifier", None)
        if notifier is None:
            return
        try:
            if kind == WAIT_APPROVAL:
                self._log(f"approval {key}: not seen within {RUN_ACK_TIMEOUT_SECONDS:.0f}s, notifying")
                notifier.notify_approval_pending(data)
            elif kind == WAIT_SECRET:
                notify = getattr(notifier, "notify_secret_request", None)
                if callable(notify):
                    notify(data)
            else:
                self._log(f"run {key}: no run_ack within {RUN_ACK_TIMEOUT_SECONDS:.0f}s, notifying")
                notifier.notify_run_finished(data)
        except Exception:  # noqa: BLE001 — a notifier must never take the host down
            pass

    def _pipe_briefly_away(self) -> bool:
        """The relay pipe is down, went down less than a minute ago, and an
        app was attached when it went (CHAT-265)."""
        party = getattr(self, "_party", None)
        if party is None or bool(getattr(party, "link_up", True)):
            return False
        if not getattr(party, "present_at_drop", False):
            return False
        changed = float(getattr(party, "link_changed_at", 0.0) or 0.0)
        return changed > 0 and time.monotonic() - changed < 60.0

    def _extend_run_wait(self, key: str, kind: str, data: dict) -> bool:
        """Start a run's ack clock again instead of pushing, when the clock
        ran while the relay pipe was away (CHAT-265). True when re-armed.

        The app can only ack what it received. When the pipe went down or
        came back, or the app's session started again, after the clock was
        armed, the app gets a full :data:`RUN_ACK_TIMEOUT_SECONDS` from that
        moment; with the pipe still down, one more window to come back. At
        most :data:`MAX_RUN_ACK_EXTENSIONS` times per run, so a pipe that
        flaps for ever still ends in a push."""
        party = getattr(self, "_party", None)
        if party is None:
            return False
        changed = float(getattr(party, "link_changed_at", 0.0) or 0.0)
        with self._ack_lock:
            if key not in self._ack_pending:
                return False  # acked or cancelled in the meantime
            armed = self._ack_armed_at.get(key)
            used = self._ack_extended.get(key, 0)
        if armed is None or changed <= armed or used >= MAX_RUN_ACK_EXTENSIONS:
            return False
        if bool(getattr(party, "link_up", True)):
            delay = changed + RUN_ACK_TIMEOUT_SECONDS - time.monotonic()
        else:
            delay = RUN_ACK_TIMEOUT_SECONDS
        if delay <= 0.05:
            return False
        self._log(
            f"run {key}: relay pipe changed while waiting for run_ack; "
            f"waiting {delay:.0f}s more"
        )
        self._arm_wait(key, kind, data, delay)
        with self._ack_lock:
            self._ack_extended[key] = used + 1
        return True

    def _cancel_ack_timers(self) -> None:
        with self._ack_lock:
            timers = list(self._ack_pending.values())
            self._ack_pending.clear()
        for timer in timers:
            timer.cancel()

    # -- automations (docs/WIRE_CONTRACT.md, "Automations") ---------------

    def _fire_automation(self, session_key: str, prompt: str, meta: dict) -> str | None:
        """Start the task a fired automation asks for. ``None`` when the host
        has no provisioned task server yet (restarted, no app since): the
        manager retries at its next tick."""
        party = self._party
        server = party.task_server if party is not None else None
        if server is None:
            return None
        executor = server.supervisor.executor(self._agent.id)
        if executor is None:
            return None
        return executor.submit_task(session_key, prompt, meta)

    def _deliver_queued_push(self, summary: dict) -> None:
        """A run that ended in the quiet hours: announced now that they ended
        (CHAT-182). Desktop toast and cloud push, like any unattended run."""
        notifier = getattr(self, "_notifier", None)
        if notifier is not None:
            notifier.notify_run_finished(summary)

    def _automation_busy(self, session_key: str) -> bool:
        """True while that thread still has an automation/user run queued or
        in flight. A watcher reports on its own cadence, which is faster than
        a model round: without this gate every report starts another run and
        the queue grows until the numbers on screen are hours old."""
        party = self._party
        server = party.task_server if party is not None else None
        if server is None:
            return False
        executor = server.supervisor.executor(self._agent.id)
        if executor is None:
            return False
        return executor.has_live_run(session_key)

    # -- agent mail (docs/AGENT_MAIL.md §7) --------------------------------

    def _mail_executor(self):
        """The executor a mail run goes to, or ``None`` before the host is
        provisioned (restarted, no app since)."""
        party = self._party
        server = party.task_server if party is not None else None
        if server is None:
            return None
        return server.supervisor.executor(self._agent.id)

    def _submit_mail_run(self, session_key: str, prompt: str, meta: dict) -> str | None:
        executor = self._mail_executor()
        if executor is None:
            return None
        return executor.submit_task(session_key, prompt, meta)

    def _mail_session_busy(self, session_key: str) -> bool:
        executor = self._mail_executor()
        return bool(executor is not None and executor.has_live_run(session_key))

    def _on_agent_mail_signal(self, reason: str) -> None:
        """The relay said "fetch the mail" (an ``agent_mail`` frame), or the
        relay connected again. The fetch runs on the mail thread."""
        mail = getattr(self, "_agent_mail", None)
        if mail is not None:
            mail.wake(reason)
        updates = getattr(self, "_updates", None)
        if updates is not None and reason == "connected":
            # The health check after an update waits for this (CHAT-263).
            updates.note_relay_connected()

    # -- signed automatic updates (CHAT-263, docs/agents/HOST_UPDATES.md) --

    def _update_idle(self) -> bool:
        """No task queued or in flight in any agent of this host."""
        server = getattr(self._party, "task_server", None)
        if server is None:
            return True
        supervisor = server.supervisor
        for agent_id in supervisor.running():
            executor = supervisor.executor(agent_id)
            if executor is not None and executor.has_any_live_run():
                return False
        return True

    def _update_relay_state(self) -> bool | None:
        """None when no relay connect is expected (a local relay, or not
        paired yet): the health check then skips that part."""
        if self._transport_kind != TRANSPORT_CLOUD or self._trust is None:
            return None
        # The connect may have come before the service existed; the service
        # also counts the connects it is told about.
        link = getattr(getattr(self, "_cloud_transport", None), "_link", None)
        return bool(
            link is not None and link.claimed and not getattr(link, "_closed", False)
        )

    def _update_health(self) -> tuple[bool, str]:
        """The health probe after a restart into a new release: one no-op
        host frame (the agent list) and, once provisioned, a running
        executor."""
        answer = self._on_agent_frame({"type": "agent_list"})
        if not isinstance(answer, (list, dict)):
            return False, "the no-op frame got no answer"
        server = getattr(self._party, "task_server", None)
        if server is not None and not server.supervisor.running():
            return False, "no executor is running"
        return True, "ok"

    def _request_restart(self, after_stop: Callable[[], None] | None) -> None:
        if after_stop is not None:
            self._after_stop_hooks.append(after_stop)
        self.restart_requested.set()

    def run_after_stop_hooks(self) -> None:
        """After :meth:`stop`, before the process exits for a restart: the
        ``current`` switch of an update."""
        for hook in getattr(self, "_after_stop_hooks", []):
            try:
                hook()
            except Exception as exc:  # noqa: BLE001 - the old release starts again
                self._log(f"update: switch failed: {type(exc).__name__}: {exc}")

    def _on_mail_key_frame(self, payload: dict) -> str:
        """The sealed ``agent_mail_key`` app frame (docs/AGENT_MAIL.md §6.1).
        Returns what became of it for the frame ledger: ``stored``,
        ``unchanged``, ``invalid``, or ``not_enabled`` without a mail service.
        The frame gets no answer."""
        mail = getattr(self, "_agent_mail", None)
        if mail is None:
            return "not_enabled"
        return mail.accept_key_frame(payload)

    def _offer_mail_to_automations(self, mail: dict) -> bool:
        """A claimed mail (opened summary, HostView shape). True when a
        ``mail`` automation took it."""
        manager = getattr(self, "_automations", None)
        if manager is None:
            return False
        return manager.offer_mail(mail)

    def _on_webhook_event(self, frame: dict) -> str:
        """A ``webhook_event`` relay frame. Returns the outcome word for the
        frame ledger (``queued``, ``filtered``, ``unknown_webhook``, ...)."""
        manager = getattr(self, "_automations", None)
        if manager is None:
            return "not_enabled"
        return manager.offer_webhook(frame)

    def _webhook_scope(self, agent_id: str | None, device_id: str | None) -> str | None:
        """Whether a ``webhook_event`` is for this host. ``device_id`` is the
        relay executor id the server routes by; ``agent_id`` must be this
        host's own agent or an agent the app registered here. ``None`` = ours."""
        if device_id and device_id != getattr(self, "_relay_device_id", None):
            return OUTCOME_OTHER_DEVICE
        if agent_id and agent_id not in self._primary_agent_ids() and not self._is_own_coworker(agent_id):
            return OUTCOME_OTHER_AGENT
        return None

    def _on_job_trigger(self, record: dict) -> None:
        """A ``kind: job`` line in the trigger file: a background job ended
        (docs/WIRE_CONTRACT.md, "The wake-up"). Handed to the executor's job
        router, which wakes the model. With no provisioned task server the
        line is dropped here; the executor's start-up sweep (``.exit`` without
        ``.woken``) catches the job once the app has provisioned the host."""
        party = self._party
        server = party.task_server if party is not None else None
        if server is None:
            self._log(f"[jobs] job {record.get('job_id')} ended but the host is not provisioned; swept at the next task server")
            return
        executor = server.supervisor.executor(self._agent.id)
        if executor is None:
            return
        try:
            outcome = executor.job_finished(record)
        except Exception as exc:  # noqa: BLE001 — the tail must keep running
            self._log(f"[jobs] wake for {record.get('job_id')} failed: {type(exc).__name__}: {exc}")
            return
        self._log(f"[jobs] job {record.get('job_id')} exit {record.get('exit_code')} -> {outcome}")

    def _on_automation_frame(self, payload: dict) -> list[dict] | dict | None:
        """The app's ``automation_control`` / ``automation_list`` /
        ``automation_create`` / ``automation_update``. The app is the user: it
        may manage every automation of this host, so no session scope is
        applied here (the tools apply it)."""
        manager = getattr(self, "_automations", None)
        if manager is None or not isinstance(payload, dict):
            return None
        kind = payload.get("type")
        if kind in ("automation_create", "automation_update"):
            return _echo_request_id(payload, self._save_automation(manager, kind, payload))
        if payload.get("type") == "automation_list":
            key = payload.get("session_key")
            return manager.list(key if isinstance(key, str) and key else None)
        automation_id = payload.get("id")
        action = payload.get("action")
        if isinstance(automation_id, str) and isinstance(action, str):
            result = manager.control(None, automation_id, action)
            if not result.get("ok"):
                self._log(f"automation {action} {automation_id}: {result.get('error')}")
        return None

    @staticmethod
    def _save_automation(manager: AutomationManager, kind: str, payload: dict) -> dict:
        if kind == "automation_create":
            return manager.create(payload)
        automation_id = payload.get("id")
        if not isinstance(automation_id, str) or not automation_id:
            return {"ok": False, "error": "id is required"}
        changes = {k: payload[k] for k in AUTOMATION_UPDATE_KEYS if k in payload}
        return manager.update(None, automation_id, changes)

    def _on_agent_frame(self, payload: dict) -> list[dict] | dict:
        """The app's ``agent_create`` / ``agent_rename`` / ``agent_list``: keep
        the name, answer with the current list. The ``agent_permissions_*``
        frames ride the same hook and are answered with one dict."""
        if isinstance(payload, dict) and payload.get("type") == CHAT_TOOL_FRAME:
            # A normal chat's command on this computer: one chat_tool_result.
            return self._chat_tools.handle(payload)
        if isinstance(payload, dict) and payload.get("type") in AGENT_PERMISSION_FRAMES:
            return self._on_permissions_frame(payload)
        if isinstance(payload, dict) and payload.get("type") == USER_BROWSER_RESUME_FRAME:
            return self._on_user_browser_resume()
        if isinstance(payload, dict) and payload.get("type") == UPDATE_FRAME:
            # Signed automatic updates (CHAT-263): status, install, check,
            # policy. Answered with one ``host_update_status``.
            updates = getattr(self, "_updates", None)
            if updates is None:
                return {"type": "host_update_status", "state": "disabled", "error": "not started"}
            return updates.handle_frame(payload)
        if isinstance(payload, dict) and payload.get("type") in memory_transfer.FRAMES:
            # Sidekick import/export (CHAT-267, memory_transfer.py): the
            # reviewed memory of another assistant in, this agent's memory
            # out. Answered with one ``memory_transfer``.
            return self._memory_transfer_handler().handle_frame(payload)
        if isinstance(payload, dict) and payload.get("type") in memory_topics.FRAMES:
            return self._topic_memory_handler().handle_frame(payload)
        if isinstance(payload, dict) and payload.get("type") == AVATAR_SET_FRAME:
            # The agent's face for the desktop toast (docs/agents/
            # NOTIFICATIONS.md). Answered with one small ``agent_avatar``.
            answer = self._avatars.handle_frame(payload)
            if not answer.get("ok"):
                self._log(f"agent avatar {answer.get('agent_id')!r}: {answer.get('error')}")
            return answer
        # Announce the actual API routing UUID through the authenticated
        # channel. It is NOT the crypto identity (usually "cowork-host").
        self._send_host_payload({
            "type": "host_route",
            "url": f"{relay_ws_url(self._relay_base_url)}?cw_device={self._relay_device_id}",
            # What this host can do beyond the base contract. The app sends a
            # frame of a named feature only to a host that names it.
            "capabilities": [
                AGENT_PERMISSIONS_CAPABILITY,
                APPROVALS_CAPABILITY,
                BUDGET_CAPABILITY,
                USER_BROWSER_RESUME_CAPABILITY,
                # ``agent_delete`` (docs/WIRE_CONTRACT.md, "Agent names").
                AGENT_DELETE_CAPABILITY,
                # ``agent_avatar_set`` (docs/agents/NOTIFICATIONS.md).
                AVATAR_CAPABILITY,
                # ``memory_import`` / ``memory_export`` (CHAT-267).
                memory_transfer.CAPABILITY,
                # ``memory_topics`` and its kind, only while the switch is on.
                *([memory_topics.CAPABILITY] if shared_topic_memory() is not None else []),
                # ``host_peer_*`` and group members with ``host_id`` (CHAT-177).
                HOST_PEERS_CAPABILITY,
                # ``thread_reads_get`` / ``thread_read`` / ``thread_unread``
                # (#117). An older host refused them as unknown types, and the
                # app showed that as the open chat's error (CHAT-261).
                THREAD_READS_CAPABILITY,
                # ``chat_tool`` (docs/WIRE_CONTRACT.md, "Chat tools"), plus
                # whether bwrap fences it and which document tools exist.
                *self._chat_tools.capabilities(),
                # ``host_update`` frames and the ``host_release`` object
                # below (CHAT-263, docs/agents/HOST_UPDATES.md).
                *([UPDATE_CAPABILITY] if getattr(self, "_updates", None) is not None else []),
            ],
            # The largest file that ``attachment_put`` takes. An older host
            # names none and takes 25 MiB.
            "attachment_max_bytes": MAX_TOTAL_BYTES,
            # Which release this host runs, and whether a newer signed one
            # exists. Read-only for the app (CHAT-263).
            **(
                {"host_release": self._updates.route_info()}
                if getattr(self, "_updates", None) is not None
                else {}
            ),
        })
        names = handle_agent_frame(self._coworker_names, payload, log=self._log)
        self._seed_template_persona(payload)
        # The full answer carries ``deleted`` too, so every app drops an agent
        # that was deleted on another device or on the host itself.
        return agent_list_answer(self._coworker_names, names)

    # -- agent templates (lib/features/agents/roster/agent_templates.dart) -

    def _seed_template_persona(self, payload: dict) -> None:
        """An ``agent_create`` with a ``template``: write its persona into the
        new agent's soul.md (docs/WIRE_CONTRACT.md, "Agent templates").

        Runs after the name store registered the id, so the workspace is the
        agent's own and never this host's agent. Best-effort: a failure is
        logged, and the agent still exists with the default persona.
        """
        seed = template_seed(payload)
        if seed is None:
            return
        template_id, persona = seed
        agent_id = payload.get("agent_id")
        if not isinstance(agent_id, str) or not self._is_own_coworker(agent_id):
            return
        try:
            workspace = self._workspace_for_agent(agent_id)
            if seed_persona(workspace, persona, template_id=template_id):
                self._log(f"[agent-templates] {agent_id}: persona from {template_id!r}")
        except Exception as exc:  # noqa: BLE001 — a persona must not fail a create
            self._log(f"[agent-templates] {agent_id}: persona not written: {exc}")

    def _submit_session_task(self, session_key: str, prompt: str, meta: dict) -> str | None:
        """Start a task the host itself was asked for (the browser panel): a
        normal run of that agent's one session. ``None`` while the host has
        no provisioned task server (restarted, no app since)."""
        party = self._party
        server = party.task_server if party is not None else None
        if server is None:
            return None
        executor = server.supervisor.executor(self._agent.id)
        if executor is None:
            return None
        return executor.submit_task(session_key, prompt, meta)

    def _watcher_env(self) -> dict[str, str]:
        """The secret set for an automation watcher, or nothing when the host
        agent's ``secrets_env`` permission is off (docs/WIRE_CONTRACT.md,
        "Agent permissions")."""
        if not self._permissions.get(self._agent.id).secrets_env:
            return {}
        return self._secrets_vault.env()

    def _permission_key(self, agent_id: str) -> str | None:
        """The sandbox an app agent id's permissions belong to, or ``None``.

        ``host:<device id>``, the roster id and ``default`` are this host's own
        agent; a registered agent is itself. Any other id is unknown here —
        a stale or deleted agent — and must not change the host agent."""
        if agent_id in self._primary_agent_ids():
            return self._agent.id
        return agent_id if self._is_own_coworker(agent_id) else None

    def _on_approvals_changed(self, key: str, approvals) -> None:
        """A lasting approval decision changed an agent's policy: send the
        whole current set to every attached device, like a ``set``, so the
        app's settings show the new "always"."""
        agent_id = host_agent_id(self._device_id) if key == self._agent.id else key
        self._send_host_payload(
            permissions_payload(
                agent_id,
                self._permissions.get(key),
                enforced=self._enforced_permissions(),
                approvals=approvals,
                budget_weekly=self._permissions.budget(key),
            )
            | {"sandbox": self.sandbox_status()}
        )

    def _local_kind(self) -> str:
        """``local`` or ``local-bwrap``: whether this host's local commands
        run inside bubblewrap (``AGENTS_LOCAL_ISOLATION``)."""
        from chuk_agents_sandbox.bwrap import wants_bwrap

        try:
            return "local-bwrap" if wants_bwrap() else "local"
        except Exception:  # noqa: BLE001 — a failed probe is plain local
            return "local"

    def _enforced_permissions(self) -> dict[str, bool]:
        return enforced_permissions(
            "docker" if self._containers is not None else self._local_kind()
        )

    def sandbox_status(self) -> dict[str, Any]:
        """The host-wide sandbox fact the app shows (docs/WIRE_CONTRACT.md,
        "Sandbox fallback", bead B10): the backend in force, what was asked
        for, and whether ``auto`` had to fall back to local."""
        if self._containers is not None:
            kind = "docker"
        elif self._sandbox_kind == "docker":
            kind = "docker"
        else:
            kind = self._local_kind()
        body: dict[str, Any] = {"kind": kind, "fallback": self._sandbox_fallback}
        if self._sandbox_fallback:
            body["requested"] = "auto"
        return body

    def _on_permissions_frame(self, payload: dict) -> dict:
        """``agent_permissions_get`` / ``_set`` (docs/WIRE_CONTRACT.md, "Agent
        permissions"). A change applies from the next task. The reply to a
        change also goes to every attached device, so a second phone shows
        the new switches. Switching the host agent's secrets off restarts its
        automation watchers, which got the secret set when they started."""
        reply, before, after = handle_permissions_frame(
            self._permissions,
            payload,
            key_for=self._permission_key,
            enforced=self._enforced_permissions(),
            log=self._log,
        )
        reply["sandbox"] = self.sandbox_status()
        self._attach_user_browser_status(payload, reply)
        if after is not None:
            self._send_host_payload(reply)
            key = self._permission_key(str(payload.get("agent_id") or ""))
            if (
                key == self._agent.id
                and before is not None
                and before.secrets_env
                and not after.secrets_env
            ):
                automations = getattr(self, "_automations", None)
                if automations is not None:
                    restart_watchers(automations, log=self._log)
        return reply

    def _attach_user_browser_status(self, payload: dict, reply: dict) -> None:
        """Add ``user_browser`` (docs/WIRE_CONTRACT.md, "The user's own
        browser") to an ``agent_permissions`` reply: is the bridge registered,
        is the add-on connected, which browser, is it in use or stopped. Reads
        only; ``start`` begins listening."""
        permissions = reply.get("permissions")
        if not isinstance(permissions, dict):
            return
        try:
            status = shared_status()
        except Exception as exc:  # noqa: BLE001 — a status never breaks the reply
            self._log(f"user browser status failed: {type(exc).__name__}")
            return
        key = self._permission_key(str(payload.get("agent_id") or "")) or ""
        reply["user_browser"] = self._user_browser_block(status, key)

    def _user_browser_block(self, status: dict, key: str | None = None) -> dict:
        """The app's ``user_browser`` block from the broker's status.

        The broker knows the holder by its session key (a thread key). The
        app gets ``in_use_by`` with the app's agent id and the agent's
        name instead, never the thread key. ``in_use_by_this_agent`` (only
        with ``key``, a permission key) maps the holder to its agent
        first: the host's own agent runs under ``host:<device id>`` or an old
        thread key, while its permission key is the roster id."""
        block = dict(status)
        holder = block.pop("holder", None)
        block["in_use"] = bool(holder)
        if holder:
            agent_id, name = self._call_agent(str(holder))
            block["in_use_by"] = {"agent_id": agent_id, "name": name}
        else:
            block["in_use_by"] = None
        if key is not None:
            block["in_use_by_this_agent"] = bool(holder) and bool(key) and (
                self._agent_key(str(holder)) == key
            )
        return block

    # -- the user's own browser: push, names, the panel ---------------------

    def _wire_user_browser(self, broker) -> None:
        """Hook this host into the process's browser broker: status pushes to
        the app, agent names for the strip on the page, and the panel's
        messages."""
        broker.add_change_listener(self._on_user_browser_change)
        broker.set_name_resolver(self._browser_coworker_name)
        broker.set_page_message_handler(self._on_browser_page_message)

    def _on_user_browser_resume(self) -> dict:
        """``user_browser_resume``: the user tapped "Allow again" in the app.
        Lift the broker's Stop like the add-on's ``browser_resume`` does and
        answer with the fresh status. The lift also pushes
        ``user_browser_status`` to every attached app (a second phone). With
        no broker in this process there is nothing to lift; the answer still
        says how things are."""
        broker = shared_broker(start=False)
        if broker is not None and broker.running:
            if broker.resume_by_user():
                self._log("user browser: Stop lifted from the app")
        try:
            block = self._user_browser_block(shared_status())
        except Exception as exc:  # noqa: BLE001 — a status never breaks the reply
            self._log(f"user browser status failed: {type(exc).__name__}")
            return {"type": "user_browser_status", "error": "user browser status failed"}
        return {"type": "user_browser_status", "user_browser": block}

    def _browser_coworker_name(self, session_key: str) -> str:
        return self._call_agent(session_key)[1]

    def _on_dashboard_change(self, document: dict) -> None:
        """A tool or an app op stored a change: push ``dashboard_state`` to
        the attached apps (docs/DASHBOARD.md §5). Nobody attached is fine: the
        app sends ``dashboard_get`` on every attach."""
        if not self._send_host_payload({"type": "dashboard_state", "dashboard": document}):
            self._log(f"dashboard version {document.get('version')} not pushed: no app attached")

    def _on_user_browser_change(self, _status: dict | None = None) -> None:
        """The add-on came or went, an agent took or left the browser, or
        Stop flipped: push ``user_browser_status`` to the attached apps, once
        per real change (docs/WIRE_CONTRACT.md, "The user's own browser")."""
        try:
            block = self._user_browser_block(shared_status())
        except Exception as exc:  # noqa: BLE001 — a status never breaks the broker
            self._log(f"user browser status failed: {type(exc).__name__}")
            return
        with self._browser_lock:
            if block == self._browser_last_push:
                return
            self._browser_last_push = block
        if not self._send_host_payload({"type": "user_browser_status", "user_browser": block}):
            # Nobody heard it: the next change sends again, also when equal.
            with self._browser_lock:
                if self._browser_last_push is block:
                    self._browser_last_push = None

    def _on_browser_page_message(self, session: str | None, frame: dict) -> dict:
        """The user typed in the add-on's side panel ("Talk to Agents about
        this page"). It becomes a normal run of the agent that holds the
        browser, or last held it; with none, of this host's own agent.
        The task starts with ``[from your browser panel]`` and carries the
        page as data. The answer goes back to the panel."""
        prompt = panel_prompt(frame if isinstance(frame, dict) else {})
        if prompt is None:
            return {"ok": False, "error": "the message was empty."}
        session_key = str(session) if session else host_agent_id(self._device_id)
        _agent_id, name = self._call_agent(session_key)
        try:
            run_id = self._submit_session_task(session_key, prompt, {"origin": PANEL_ORIGIN})
        except Exception as exc:  # noqa: BLE001 — the panel gets a sentence
            self._log(f"browser panel task failed: {type(exc).__name__}")
            run_id = None
        if not run_id:
            return {
                "ok": False,
                "coworker": name,
                "error": "the Agents host is not ready yet. Open the Agents app once, then try again.",
            }
        with self._browser_lock:
            self._panel_runs[str(run_id)] = name
            # Insertion order is age: drop the oldest past the cap.
            while len(self._panel_runs) > MAX_PANEL_RUNS:
                self._panel_runs.pop(next(iter(self._panel_runs)))
        self._log(f"browser panel: message started run {run_id}")
        return {"ok": True, "coworker": name}

    def _answer_browser_panel(self, summary: dict) -> bool:
        """Send the answer of a panel run to the panel. True when the add-on
        took it."""
        if not isinstance(summary, dict) or summary.get("origin") != PANEL_ORIGIN:
            return False
        run_id = str(summary.get("run_id") or "")
        with self._browser_lock:
            name = self._panel_runs.pop(run_id, None)
        if name is None:
            return False
        answer = summary.get("final_answer")
        if isinstance(answer, str) and answer.strip():
            text = answer.strip()
        elif str(summary.get("reason") or "") == "interrupted":
            text = "Stopped."
        elif summary.get("error"):
            text = "The run failed. The details are in the Agents app."
        else:
            text = "Done, with no answer in words. The run is in the Agents app."
        if len(text) > 8000:
            text = text[:8000].rstrip() + " [...] The full answer is in the Agents app."
        broker = shared_broker(start=False)
        return broker is not None and broker.send_to_extension(
            {"type": "page_reply", "coworker": name, "text": text}
        )

    # -- the agent calls the user (docs/WIRE_CONTRACT.md) -----------------

    def _call_agent(self, session_key: str) -> tuple[str, str]:
        """The app's agent id and the name the user gave it, for a ringing
        call. A registered agent is its own session key; any other key is
        this host's own agent (``host:<device id>``). Never the roster
        codename: the fallback is the generic label."""
        session_key = owner_session_key(session_key)
        agent_id = (
            session_key if self._is_own_coworker(session_key) else host_agent_id(self._device_id)
        )
        name = coworker_name(self._roster_path, session_key=agent_id, device_id=self._device_id)
        return agent_id, name or DEFAULT_COWORKER

    def _resend_ringing_calls(self) -> None:
        """A controller (re)attached: send it every call that still rings."""
        calls = getattr(self, "_calls", None)
        if calls is None:
            return
        try:
            calls.resend_ringing()
        except Exception as exc:  # noqa: BLE001 — a ring must never break a provision
            self._log(f"could not re-send ringing calls: {type(exc).__name__}")

    def _on_call_frame(self, payload: dict) -> None:
        """The app's ``voice_call_state``: accepted, declined or ended."""
        calls = getattr(self, "_calls", None)
        if calls is not None:
            calls.handle_frame(payload)

    def _on_secret_request_pending(self, info: dict) -> None:
        """A run is blocked on ``request_secrets``. The same rule as an
        approval (F2): with an app attached, push unless the app acks within
        the window that the dialog is on screen; with none, push now. The
        cloud push reaches a phone also from a cloud box with no desktop.
        Names only, never a value (there is none yet)."""
        if not isinstance(info, dict):
            return
        request_id = str(info.get("request_id") or "")
        if self._controller_attached() and request_id:
            self._arm_wait(f"{WAIT_SECRET}:{request_id}", WAIT_SECRET, dict(info), RUN_ACK_TIMEOUT_SECONDS)
            return
        notifier = getattr(self, "_notifier", None)
        notify = getattr(notifier, "notify_secret_request", None)
        if callable(notify):
            try:
                notify(info)
            except Exception:  # noqa: BLE001 — a push must never take a run down
                pass
            return
        desktop = getattr(self, "_desktop_notifier", None)
        if desktop is None:
            return
        names = info.get("names")
        listed = ", ".join(str(n) for n in names) if isinstance(names, list) else ""
        try:
            desktop.notify(
                f"{self._agent.name} needs an API key",
                f"Open the app to enter: {listed}" if listed else "Open the app to enter it",
            )
        except Exception:  # noqa: BLE001 — a toast must never take a run down
            pass

    def _on_upstream_status(self, payload: dict) -> None:
        """A run parked because the AI service is paused, or a parked run got
        its first answer (the executor's ``on_upstream_status``). The runs go
        on by themselves; the user hears it once per incident."""
        incident = getattr(self, "_upstream_incident", None)
        if incident is None or not isinstance(payload, dict):
            return
        incident.note(payload)

    def _notify_upstream(self, info: dict, *, resumed: bool) -> None:
        notifier = getattr(self, "_notifier", None)
        notify = getattr(notifier, "notify_upstream", None)
        if callable(notify):
            notify(info, resumed=resumed)
            return
        desktop = getattr(self, "_desktop_notifier", None)
        if desktop is not None:
            desktop.notify(*upstream_text(resumed=resumed))

    def _on_budget_warning(self, payload: dict) -> None:
        """An agent's week reached 80 % or 100 % of its budget
        (docs/WIRE_CONTRACT.md, "Cost per run and weekly budget"). The frame
        went out on the run's stream; the push goes always, once per level
        and week, because a scheduled run has no stream at all."""
        notifier = getattr(self, "_notifier", None)
        if notifier is None:
            return
        notify = getattr(notifier, "notify_budget", None)
        if callable(notify):
            notify(payload)

    def _on_mcp_grant_dead(self, info: dict) -> None:
        """A forwarded connector's sign-in died (the provider refused the
        refresh token for good). The grant store calls this once per dead
        token; the one push tells the user which connector and opens its
        Reconnect. There is no way to sign in again without them: an OAuth
        consent needs a person in a browser."""
        self._log(f"connector sign-in expired: {info.get('name')} ({info.get('reason')})")
        notifier = getattr(self, "_notifier", None)
        notify = getattr(notifier, "notify_connector_expired", None)
        if callable(notify):
            try:
                notify(info)
            except Exception as exc:  # noqa: BLE001 — a notice must never take the host down
                self._log(f"connector notice failed: {type(exc).__name__}")

    def _on_approval_pending(self, info: dict) -> None:
        """A run is blocked on an approval (a publish, a per-action approval,
        a takeover, a plan review, a question). F2: "attached" is only a
        guess (a locked phone keeps its socket, a desktop window nobody
        looks at), so with an app attached the push waits
        :data:`RUN_ACK_TIMEOUT_SECONDS` for the app's visible ack of the card
        and goes when none comes. With no app it goes now.

        ``expired: true``: nobody answered in time and the step was denied.
        That is pushed too, once, so the user knows what was skipped."""
        if not isinstance(info, dict):
            return
        approval_id = str(info.get("approval_id") or "")
        notifier = getattr(self, "_notifier", None)
        if info.get("expired") is True:
            if approval_id:
                self._disarm_wait(f"{WAIT_APPROVAL}:{approval_id}")
            notify = getattr(notifier, "notify_approval_expired", None)
            if callable(notify):
                try:
                    notify(info)
                except Exception:  # noqa: BLE001
                    pass
            return
        if self._controller_attached() and approval_id:
            self._arm_wait(
                f"{WAIT_APPROVAL}:{approval_id}", WAIT_APPROVAL, dict(info), RUN_ACK_TIMEOUT_SECONDS
            )
            return
        if notifier is not None:
            notifier.notify_approval_pending(info)

    @property
    def estop_path(self) -> str:
        """The file-sentinel ESTOP for this host (§7.1), the way to stop a run
        **without the app**: ``touch ~/.agents/ESTOP``.

        Every run and every subagent on this host checks it at the top of each
        round, so an engaged sentinel ends the current run and refuses new work
        until the file is removed again. It needs no phone, no pairing and no
        network — a shell on this machine is enough, which is what makes it the
        fallback when the app is the thing that is broken.
        """
        return self._estop_path


def _echo_request_id(payload: dict, result: dict) -> dict:
    """Copy the app's ``request_id`` of an ``automation_create`` /
    ``automation_update`` into the answer, so ``automation_saved`` carries it
    back and the app matches the answer to its request (an answer that comes
    after the app gave up must not complete the next request). Additive: an
    app that sends none gets an answer without one."""
    request_id = payload.get("request_id")
    if not isinstance(request_id, str) or not request_id or not isinstance(result, dict):
        return result
    return {**result, "request_id": request_id[:128]}


def _jwt_session_id(token: str | None) -> str | None:
    """The ``session_id`` claim of a Supabase JWT, read without verifying it.
    Used only to tell two sessions apart before a best-effort sign-out."""
    if not isinstance(token, str) or token.count(".") != 2:
        return None
    body = token.split(".")[1]
    body += "=" * (-len(body) % 4)
    try:
        claims = json.loads(base64.urlsafe_b64decode(body))
    except Exception:  # noqa: BLE001 - an unreadable token has no session id
        return None
    value = claims.get("session_id") if isinstance(claims, dict) else None
    return value if isinstance(value, str) and value else None


def _host_display_name() -> str:
    """This host's name in agent texts (CHAT-177): ``AGENTS_HOST_NAME``, else
    the machine's host name. The app shows its own name for each host."""
    import socket

    raw = os.environ.get("AGENTS_HOST_NAME") or ""
    if not raw.strip():
        try:
            raw = socket.gethostname()
        except OSError:
            raw = ""
    return clean_name(raw)


def _host_kind() -> str:
    """``cloud`` when ``AGENTS_HOST_KIND=cloud`` (the cloud box sets it), else
    ``pc``."""
    return KIND_CLOUD if os.environ.get("AGENTS_HOST_KIND", "").strip() == KIND_CLOUD else KIND_PC

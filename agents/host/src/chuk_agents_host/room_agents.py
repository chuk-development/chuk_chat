"""Room agents — one executor per room member (§16.1/4b).

``RoomBinding`` knows *which* member is reachable; this is what makes one
reachable. It is the piece ``docs/ROOMS_GOING_LIVE.md`` calls the multi-agent
host: for every agent that is about to speak in a room, start **its own**
:class:`~chuk_agents_executor.Executor` on **its own** loopback link, wrap a
:class:`~chuk_agents_executor.ControllerSession` around the other end, and register
that as the member's task sender.

Why a second executor at all
----------------------------
The executor that carries the app's frames is the one inside ``on_room_frame``
when a room runs. It is single-threaded per task, so it cannot serve itself a
room turn — it would wait for an answer it is the one who has to produce. Every
room member therefore needs a runtime that is **not** the serving one. That is
this pool.

What a member costs
-------------------
A pooled member is one Python thread, one sealed in-process link, and one SQLite
file. It is **not** a second sandbox: the environment comes from the host's own
per-agent factory, so an agent keeps the one box it already had (§6, bead
cowork-jo2) whether the app drives it or a room does. Members are started **on
demand** — when a room task names them — and kept warm after that, so a six-member
room that nobody opens costs nothing at all.

Lifecycle
---------
``ensure_room`` starts what a room needs and registers each sender in the
binding; ``release`` unregisters one member and stops its executor; ``shutdown``
does that for all of them. A member that cannot be started is simply not
registered, which the room renders as its offline placeholder — one member
failing never takes a room down.
"""

from __future__ import annotations

import hashlib
import threading
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from pathlib import Path

from chuk_agents_crypto import (
    ApprovedDevices,
    AgentsFrameOpener,
    AgentsFrameSealer,
    DeviceIdentity,
    derive_channel_key,
    generate_x25519_keypair,
)
from chuk_agents_manager import RoomBinding, RoomMember
from chuk_agents_sandbox import BaseEnvironment

from chuk_agents_executor import (
    ControllerSession,
    Executor,
    ModelFactory,
    ModelSelect,
    SecretsVault,
    loopback_pair,
    make_room_task_sender,
)

#: How long one member's turn may take before the room treats it as no reply.
#: A room turn is a whole agent run, so this is generous, but it is bounded:
#: without it a wedged member would stall the whole exchange.
DEFAULT_TURN_TIMEOUT_SECONDS = 180.0

#: The frame key version this pool's in-process links use. Local to the pool —
#: these frames never leave the process.
KEY_VERSION = 1

#: Returns the model wiring to build one member's executor with, or ``(None, None)``
#: while the host has not provisioned an account yet. It takes the agent id, so a
#: host that one day gives an agent its own model can answer per member — and a
#: test can script a different model per member.
ModelWiringProvider = Callable[
    [str], "tuple[ModelFactory | None, ModelSelect | None]"
]


@dataclass(frozen=True, slots=True)
class _Link:
    """One sealed in-process link: the two sides of a pairing that never happened
    over a wire, because both ends live in this process."""

    controller_sealer: AgentsFrameSealer
    controller_opener: AgentsFrameOpener
    executor_sealer: AgentsFrameSealer
    executor_opener: AgentsFrameOpener


def _sealed_link(agent_id: str) -> _Link:
    """Run the pairing math for one member's private link.

    Both ends are in this process, so the X25519 exchange and the mutual device
    approval happen here rather than over a relay. The frames are still sealed
    and still signed: the executor's default-deny opener is not bypassed for a
    local peer, it is simply handed the one device it should accept.
    """
    controller_private, controller_public = generate_x25519_keypair()
    executor_private, executor_public = generate_x25519_keypair()
    channel_key = derive_channel_key(controller_private, executor_public)
    assert channel_key == derive_channel_key(executor_private, controller_public)

    controller_device = f"room-controller:{agent_id}"
    executor_device = f"room-executor:{agent_id}"
    controller_identity = DeviceIdentity.generate()
    executor_identity = DeviceIdentity.generate()

    controller_approved = ApprovedDevices()
    controller_approved.approve(executor_device, executor_identity.public_key)
    executor_approved = ApprovedDevices()
    executor_approved.approve(controller_device, controller_identity.public_key)

    return _Link(
        controller_sealer=AgentsFrameSealer(
            channel_key=channel_key,
            key_version=KEY_VERSION,
            device_id=controller_device,
            signing_identity=controller_identity,
        ),
        controller_opener=AgentsFrameOpener(
            channel_key=channel_key,
            key_version=KEY_VERSION,
            approved_devices=controller_approved,
        ),
        executor_sealer=AgentsFrameSealer(
            channel_key=channel_key,
            key_version=KEY_VERSION,
            device_id=executor_device,
            signing_identity=executor_identity,
        ),
        executor_opener=AgentsFrameOpener(
            channel_key=channel_key,
            key_version=KEY_VERSION,
            approved_devices=executor_approved,
        ),
    )


@dataclass
class _Agent:
    """One running room member: its executor, its controller, and the room whose
    session key its sender currently writes to."""

    agent_id: str
    executor: Executor
    controller: ControllerSession
    room_id: str
    #: One turn at a time: the controller reads one stream, so two callers
    #: (a group and an ``ask_agent`` from a peer) must not collect at once.
    turn_lock: threading.Lock = field(default_factory=threading.Lock)


class RoomAgentPool:
    """The host's per-member executors, and their registration in the binding.

    Thread-safe: rooms run on a party thread while ``shutdown`` may arrive on the
    main one, so the member table is guarded. Starting a member is done inside
    the lock on purpose — two rooms naming the same agent at once must not
    race two executors onto one SQLite file.
    """

    def __init__(
        self,
        *,
        binding: RoomBinding,
        model_wiring: ModelWiringProvider,
        environment_factory: Callable[[str], BaseEnvironment],
        db_dir: str | Path,
        system_prompt: Callable[[str], str] | str,
        workspace_for: Callable[[str], str] | None = None,
        estop_path: str | None = None,
        secrets: SecretsVault | None = None,
        turn_timeout: float = DEFAULT_TURN_TIMEOUT_SECONDS,
        logger: Callable[[str], None] | None = None,
        dashboard=None,
        agent_name_for: Callable[[str], str] | None = None,
        model_for: Callable[[str], "dict | None"] | None = None,
        peer_tools_for: Callable[[str, str], object] | None = None,
        action_approvals_for: Callable[[str], object] | None = None,
    ) -> None:
        self._binding = binding
        # The member's own approval policy (GitHub #35): ``agent_id`` -> the
        # host's ``ActionApprovalsBridge`` for that agent. A room turn has no
        # one to answer a card, so its executor refuses every ``ask`` at once;
        # ``deny`` and the user's tightened classes hold as in the agent's
        # own chat. ``None`` only in tests that build a bare pool.
        self._action_approvals_for = action_approvals_for
        # Agents on the user's other computers (CHAT-177): the peer tools of
        # ``(agent_id, session_key)``, or ``None``.
        self._peer_tools_for = peer_tools_for
        # The member's own model (docs/agents/AGENT_MODEL.md), read per turn.
        self._model_for = model_for
        # The lead's hand-off backend while it leads a running exchange
        # (§16.1 lead mode); read by its executor when a run starts.
        self._handoffs: dict[str, object] = {}
        self._model_wiring = model_wiring
        self._environment_factory = environment_factory
        self._db_dir = Path(db_dir)
        self._system_prompt = (
            system_prompt
            if callable(system_prompt)
            else (lambda _agent_id, _p=system_prompt: _p)
        )
        self._workspace_for = workspace_for
        self._estop_path = estop_path
        self._secrets = secrets
        self._turn_timeout = turn_timeout
        # The host's one Home dashboard (docs/DASHBOARD.md): a room member is
        # an agent of the host, so it writes the same document.
        self._dashboard = dashboard
        self._agent_name_for = agent_name_for
        self._log = logger or (lambda _msg: None)
        self._agents: dict[str, _Agent] = {}
        self._lock = threading.RLock()

    # -- state -----------------------------------------------------------

    @property
    def running_ids(self) -> frozenset[str]:
        with self._lock:
            return frozenset(self._agents)

    def arm_handoff(self, agent_id: str, backend: object | None) -> None:
        """Give ``agent_id``'s next runs the ``hand_off_tasks`` tool bound to
        ``backend``, or (``None``) take it away again."""
        with self._lock:
            if backend is None:
                self._handoffs.pop(agent_id, None)
            else:
                self._handoffs[agent_id] = backend

    def _handoff_for(self, agent_id: str) -> object | None:
        with self._lock:
            return self._handoffs.get(agent_id)

    # -- lifecycle -------------------------------------------------------

    def ensure_room(
        self, room_id: str, members: Iterable[RoomMember]
    ) -> frozenset[str]:
        """Bring every member of ``room_id`` online and return the ids that are.

        Idempotent: a member already running is re-registered against this room's
        session key (``room:<room_id>``) so its turns land in that room's own
        thread on the executor side rather than in another room's. A member that
        fails to start is left out — the room runs with it offline instead of
        not running at all.
        """
        online: set[str] = set()
        for member in members:
            if self.ensure_member(room_id, member.agent_id):
                online.add(member.agent_id)
        return frozenset(online)

    def ensure_member(self, room_id: str, agent_id: str) -> bool:
        """Start (or re-point) one member and register its sender. ``False`` when
        it could not be started — no model wiring yet, or the executor refused."""
        if not agent_id:
            return False
        with self._lock:
            existing = self._agents.get(agent_id)
            if existing is None:
                started = self._start(agent_id, room_id)
                if started is None:
                    return False
                existing = started
            elif existing.room_id != room_id:
                existing.room_id = room_id
            self._binding.register(
                agent_id,
                self._locked_sender(existing, f"room:{room_id}"),
            )
            return True

    def _locked_sender(self, agent: _Agent, session_key: str):
        """A task sender for ``agent`` on ``session_key`` that runs one turn
        at a time. A turn that cannot get the agent within the turn timeout
        (it is busy elsewhere) gives no reply."""
        sender = make_room_task_sender(
            agent.controller,
            session_key=session_key,
            timeout=self._turn_timeout,
            model_for=(
                (lambda _id=agent.agent_id: self._model_for(_id))
                if self._model_for is not None
                else None
            ),
        )

        def send(prompt: str) -> str | None:
            if not agent.turn_lock.acquire(timeout=self._turn_timeout):
                return None
            try:
                return sender(prompt)
            finally:
                agent.turn_lock.release()

        return send

    def run_task(self, agent_id: str, prompt: str, session_key: str) -> str | None:
        """Run one turn of ``agent_id`` on ``session_key`` outside a group (a
        question from another agent, a task from a peer host, CHAT-177). The
        member is started on demand and is NOT registered in the binding.
        ``None`` when it cannot run or gave no answer."""
        if not agent_id:
            return None
        with self._lock:
            agent = self._agents.get(agent_id)
            if agent is None:
                agent = self._start(agent_id, session_key)
        if agent is None:
            return None
        return self._locked_sender(agent, session_key)(prompt)

    def release(self, agent_id: str) -> None:
        """Take one member offline: unregister its sender first, then stop its
        executor. In that order, so no turn is ever routed at a runtime that is
        already on its way down."""
        with self._lock:
            agent = self._agents.pop(agent_id, None)
        self._binding.unregister(agent_id)
        if agent is None:
            return
        try:
            agent.executor.stop()
        except Exception as exc:  # noqa: BLE001 — a stuck member must not block
            self._log(
                f"[cowork-host] room member {agent_id} did not stop cleanly: "
                f"{type(exc).__name__}: {exc}"
            )

    def shutdown(self) -> None:
        """Stop every member and clear the binding of them."""
        with self._lock:
            ids = list(self._agents)
        for agent_id in ids:
            self.release(agent_id)

    # -- internals -------------------------------------------------------

    def _start(self, agent_id: str, room_id: str) -> _Agent | None:
        model_factory, model_select = self._model_wiring(agent_id)
        if model_factory is None:
            # No account provisioned yet: there is nothing to run a turn on, so
            # the member stays offline rather than a half-built executor being
            # registered as reachable.
            self._log(
                f"[cowork-host] room member {agent_id} stays offline: "
                "no model wiring yet"
            )
            return None
        try:
            environment = self._environment_factory(agent_id)
        except Exception as exc:  # noqa: BLE001 — one member, not the room
            self._log(
                f"[cowork-host] no sandbox for room member {agent_id}: "
                f"{type(exc).__name__}: {exc}"
            )
            return None

        link = _sealed_link(agent_id)
        controller_endpoint, executor_endpoint = loopback_pair()
        self._db_dir.mkdir(parents=True, exist_ok=True)
        executor = Executor(
            name=f"room:{agent_id}",
            endpoint=executor_endpoint,
            opener=link.executor_opener,
            sealer=link.executor_sealer,
            environment=environment,
            # Deliberately no ``environment_factory``: this executor serves ONE
            # agent, and its session keys are room ids. A factory here would hand
            # every room its own box and undo "one agent, one sandbox".
            db_path=str(self._db_dir / f"{_db_name(agent_id)}.db"),
            model_factory=model_factory,
            model_select=model_select,
            system_prompt=self._system_prompt(agent_id),
            workspace=(
                self._workspace_for(agent_id)
                if self._workspace_for is not None
                else None
            ),
            estop_path=self._estop_path,
            secrets=self._secrets,
            dashboard=self._dashboard,
            agent_name_for=(
                (lambda _key, _id=agent_id: self._agent_name_for(_id))
                if self._agent_name_for is not None
                else None
            ),
            room_handoff_for=lambda _key, _id=agent_id: self._handoff_for(_id),
            action_approvals=(
                self._action_approvals_for(agent_id)
                if self._action_approvals_for is not None
                else None
            ),
            approvals_unattended=True,
            peer_tools_for=(
                (lambda key, _id=agent_id: self._peer_tools_for(_id, key))
                if self._peer_tools_for is not None
                else None
            ),
        )
        try:
            executor.start()
        except Exception as exc:  # noqa: BLE001 — one member, not the room
            self._log(
                f"[cowork-host] could not start room member {agent_id}: "
                f"{type(exc).__name__}: {exc}"
            )
            return None

        agent = _Agent(
            agent_id=agent_id,
            executor=executor,
            controller=ControllerSession(
                endpoint=controller_endpoint,
                sealer=link.controller_sealer,
                opener=link.controller_opener,
            ),
            room_id=room_id,
        )
        self._agents[agent_id] = agent
        self._log(f"[cowork-host] room member {agent_id} is online")
        return agent


def _db_name(agent_id: str, limit: int = 48) -> str:
    """A filesystem-safe name for one member's state file. Mirrors the host's own
    agent-directory rule: a readable slug plus a digest, because an agent id is
    whatever the app minted and may hold characters a path must not."""
    kept = [c if (c.isalnum() or c in "-_.") else "-" for c in agent_id]
    slug = "".join(kept).strip("-.")[:limit] or "agent"
    digest = hashlib.sha256(agent_id.encode("utf-8")).hexdigest()[:8]
    return f"{slug}-{digest}"

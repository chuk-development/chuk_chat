"""The Executor (task 2).

Composes the agent loop, a real sandbox, and Agents frame crypto into one unit
that:

1. receives an **encrypted** ``run_task`` frame off its transport endpoint,
2. opens it with a :class:`~chuk_agents_crypto.AgentsFrameOpener` (default deny —
   only approved devices get in),
3. runs the agent loop against a real sandbox ``BaseEnvironment``, and
4. streams every delta / tool / done event back as **encrypted** frames sealed
   with a :class:`~chuk_agents_crypto.AgentsFrameSealer`.

Streaming is genuinely incremental and needs no change to ``chuk_agents_runtime``:

- a :class:`StreamingModelClient` wraps the injected model and emits a ``delta``
  the moment a turn produces assistant text;
- the :class:`SandboxEnvironment` shim emits a ``tool`` event the moment a
  command returns.

A :class:`MockModelClient` drives the loop in tests; a real backend client is
injected in production via ``model_factory``.

Stop (§7.1, §16)
----------------
The app's Stop button is a sealed ``stop`` frame, and it is wired all the way
down:

1. **Two threads, not one.** The serve thread only parses frames; tasks run on a
   worker thread. Running a task on the serve thread — as this once did — is why
   a stop could not arrive at all: the frame sat in the transport queue until the
   run it was meant to abort had already finished.
2. **One task at a time.** The worker is a single thread over a queue, so the
   shared sandbox and session db keep exactly the serial behaviour they had.
3. **The run registry** maps the relay ``requestId`` *and* the session key of
   every accepted task to its :class:`~chuk_agents_runtime.KillSwitch`. A stop names one
   of the two and fires that switch; a stop that matches nothing is a no-op and
   says so in its ack.
4. **Cancel in flight.** The switch's listeners kill the command running in the
   sandbox and the model call in flight, so a stop pressed during a ten-minute
   ``run_command`` does not wait ten minutes. The loop then ends with
   ``StopReason.INTERRUPTED`` and the task closes with a normal ``done`` event
   carrying ``reason: "interrupted"`` — the terminal the app already renders.

Because the switch belongs to the task and is handed to ``build_runtime``, the
same interrupt reaches every subagent under it (§7.6) without this module
knowing anything about the tree.

The second way to stop a run — no app, no relay — is the file-sentinel ESTOP:
start the executor with ``estop_path`` and ``touch`` that file. See
:class:`chuk_agents_runtime.KillSwitch`.
"""

from __future__ import annotations

import base64
import contextvars
import json
import logging
import os
import queue
import secrets
import sqlite3
import subprocess
import threading
import time
from collections.abc import Callable
from contextlib import closing, contextmanager, nullcontext
from dataclasses import dataclass, field, replace as dataclass_replace
from pathlib import Path
from typing import Any
from uuid import uuid4

from chuk_agents_runtime import (
    HereNowConfig,
    KillSwitch,
    StopReason,
    MCPManager,
    MCPToolCache,
    MCPToolInfo,
    browser_servers,
    ModelClient,
    ModelResponse,
    PublishRequest,
    SkillSettingsStore,
    StateStore,
    SubagentConfig,
    SubagentLimits,
    TranscriptExporter,
    WorkspaceMount,
    apply_skill_control,
    build_runtime,
    close_cached_memories,
    configs_from_entries,
    open_browser_gui,
    redact_secrets,
    run_stamp_fields,
    skills_inventory,
)
from chuk_agents_runtime.state import ORIGIN_APP as ORIGIN_APP_INPUT
from chuk_agents_runtime.state import run_end_reason
from chuk_agents_runtime.sources import STEERED_KEY
from chuk_agents_runtime.agent_mail import (
    KEY_FRAME_TYPE,
    ORIGIN_MAIL,
    ORIGIN_MAIL_UNTRUSTED,
    PROFILE_MAIL_UNTRUSTED,
    RESTRICTED_INSTRUCTIONS,
    RESTRICTED_TOOL_NAMES,
    MailBinding,
    NoSandbox,
    valid_id,
)
from chuk_agents_runtime.automations import is_transient_failure
from chuk_agents_runtime.memory_hindsight import bank_id_for_workspace
from chuk_agents_runtime.telemetry import get_tracer
from chuk_agents_runtime.telemetry import run_scope as trace_run_scope
from chuk_agents_runtime.mcp_client import BROWSER_OPEN_TOOL, auto_open_enabled
from chuk_agents_runtime import mcp_client as _mcp_grants
from chuk_agents_runtime.action_policy import (
    ActionApprovals,
    ActionDecision,
    ActionPolicy,
    ActionRequest,
    CREATE_AGENTS,
    PAYMENT,
    SCOPE_CHAT,
    SCOPE_PREFIX,
    parse_scope,
    user_browser_policy,
)
from chuk_agents_runtime import chat_grants as _chat_grants
from chuk_agents_runtime.takeover import (
    STATUS_DONE as TAKEOVER_DONE,
    STATUS_SKIPPED as TAKEOVER_SKIPPED,
    STATUS_STOPPED as TAKEOVER_STOPPED,
    STATUS_TIMEOUT as TAKEOVER_TIMEOUT,
    TakeoverWatch,
    current_tab_url,
    host_of,
)
from chuk_agents_runtime.runtime import SKILLS_DIRNAME
from chuk_agents_runtime.acp_runner import detect_backends
from chuk_agents_runtime.skill_proposals import (
    SkillDraft,
    SkillProposalStore,
    decide_skill_proposal,
)
from chuk_agents_runtime.background_review import (
    learning_due,
    nudge_intervals,
    review_enabled,
    run_background_review,
    tools_in,
)
from chuk_agents_runtime.skill_manage import DirectSkillSink
from chuk_agents_runtime.skill_selffix import (
    FAILURE_REASONS as SELFFIX_FAILURE_REASONS,
    run_skill_selffix,
    selffix_enabled,
)
from chuk_agents_runtime.run_modes import (
    RunModeState,
    load_modes,
    normalize_switch,
    parse_mode_prefix,
    resolve_run_mode,
    run_mode_payload,
)
from chuk_agents_runtime.reactions import normalize_reactions
from chuk_agents_runtime.skill_curator import curate_skills
from chuk_agents_runtime.skills import load_skills
from chuk_agents_runtime.model_routes import ModelRoutes, clean_routes, resolve_routes
from chuk_agents_runtime.cost import (
    BUDGET_EXCEEDED,
    BUDGET_OK,
    CURRENCY,
    LINE_AUX,
    LINE_BROWSER,
    LINE_RUN,
    budget_state,
    cost_block,
    day_start,
    metered,
    month_start,
    monthly_cap_refusal_text,
    round_eur,
    with_context,
    usage_split,
    week_start,
)
from chuk_agents_crypto import (
    AgentsFrameOpener,
    AgentsFrameRejected,
    AgentsFrameSealer,
)
from chuk_agents_manager import decode_frames, encode_frame, make_request, make_response
from chuk_agents_sandbox import DEFAULT_USER, BaseEnvironment, make_environment

from .environment import SandboxEnvironment
from .secrets import SecretsVault
from .login_vault import LOGIN_VAULT_FRAMES, handle_login_vault_frame
from .vault_frames import VAULT_FRAMES, handle_vault_frame, vault_guard
from .shell import JobWakeRouter
from . import box_browser as _box_browser
from .browser_inspection import pick_function, picked_selector
from . import user_browser as _user_browser
from .box_browser import TOOLS_FILE, BoxBrowser, box_of
from chuk_agents_runtime.ask_user import (
    NO_TIMEOUT as QUESTION_NO_TIMEOUT,
    clean_answers,
    late_answer_prompt,
)
from chuk_agents_runtime.goal import GoalController
from chuk_agents_runtime.plan_mode import (
    DECISION_APPROVE,
    DECISION_KEEP_PLANNING,
    DECISION_STOPPED,
    DECISION_TIMEOUT,
    PlanMode,
    PlanState,
    parse_plan_prefix,
)
from chuk_agents_runtime.sources import source_for_origin
from chuk_agents_runtime.todo import load_todos

from .goal_driver import ORIGIN_GOAL, GoalDriver, default_max_rounds
from .protocol import (
    ACTION_BROWSER_TAKEOVER,
    ACTION_PLAN_REVIEW,
    QUESTION_ANSWERED,
    QUESTION_PENDING,
    QUESTION_STOPPED,
    goal_payload,
    plan_mode_payload,
    plan_review_request_payload,
    question_request_payload,
    todo_payload,
    APPROVAL_AUTO,
    APPROVAL_BY_USER,
    APPROVAL_STOPPED,
    APPROVAL_TIMEOUT,
    PHASE_MODEL,
    PHASE_PREPARING,
    PHASE_QUEUED,
    PHASE_TOOL,
    PHASE_RETRYING,
    PHASE_WAITING_USER,
    INBOUND_METHODS,
    MAX_BROWSER_CHUNK,
    METHOD_EVENT,
    SANDBOX_BROWSER,
    USER_BROWSER,
    action_approval_request_payload,
    approval_class_fields,
    approval_outcome_fields,
    approval_request_payload,
    b64_to_frame,
    browser_data_payload,
    browser_state_from_tool,
    browser_target,
    browser_view_payload,
    debug_context_payload,
    decode_payload,
    automation_list_payload,
    automation_saved_payload,
    agent_list_payload,
    agent_status_payload,
    budget_warning_payload,
    REASON_BUDGET_EXCEEDED,
    delta_payload,
    done_payload,
    encode_payload,
    error_payload,
    extension_mcp_entry,
    file_payload,
    fragment_plaintexts,
    frame_to_b64,
    heartbeat_payload,
    mcp_credentials_payload,
    mcp_tools_payload,
    reasoning_payload,
    run_state_payload,
    secret_request_payload,
    skill_proposal_payload,
    skill_proposal_result_payload,
    skills_list_payload,
    stop_ack_payload,
    subagent_payload,
    takeover_request_payload,
    tool_payload,
    unsupported_type_payload,
)

logger = logging.getLogger(__name__)

# What a task's model fields read in the log and the runs row when it named
# nothing: the host decides.
HOST_DEFAULT = "host-default"

#: The origin of a run the user started in the chat (a ``task`` frame). Only
#: such a run may send mail with ``user_requested`` (docs/AGENT_MAIL.md §2).
ORIGIN_APP = "app"

#: Runs nobody watches live: the host announces their end itself.
UNATTENDED_ORIGINS = ("automation", "job", ORIGIN_MAIL, "goal")

#: A late answer to an ``ask_user`` question that ran out
#: (docs/WIRE_CONTRACT.md, "Questions to the user"): a new turn of the session.
ORIGIN_ANSWER = "answer"

#: How long a plan review waits for the user (docs/WIRE_CONTRACT.md, "Plan
#: mode"). Past it the agent stays in plan mode and says the plan waits.
PLAN_REVIEW_WAIT_SECONDS = 30 * 60

#: Late-answerable questions kept in memory (oldest dropped first).
MAX_LATE_QUESTIONS = 200
#: The longest an ``ask_user`` card on screen (``ask_visible``) pauses the
#: wait. A dead app (crashed, killed in the background, socket gone) never
#: sends ``visible: false``; without this cap the run would hold the session's
#: one worker until ``RUN_MAX_SECONDS``.
MAX_VISIBLE_PAUSE_SECONDS = 30 * 60.0

#: Origins whose task frame carries no ``mcp_servers`` (no app sent it): they
#: run with the connectors the session already has.
CONNECTORLESS_ORIGINS = (
    "automation", ORIGIN_MAIL, _user_browser.PANEL_ORIGIN, "goal", "answer",
)

#: Origins a lighter context may serve (docs/WIRE_CONTRACT.md, "Cost per run
#: and weekly budget"): a fired schedule / watcher and a background job wake.
#: A mail run is a conversation and keeps its full context.
LIGHT_CONTEXT_ORIGINS = ("automation", "job")

#: The operator's opt-in for that lighter context (no memory recall, no fact
#: extraction): ``1`` / ``true`` / ``yes`` / ``on``. Off by default, because an
#: automation that leans on what the agent remembers would answer worse.
LIGHT_CONTEXT_ENV = "AGENTS_AUTOMATION_LIGHT_CONTEXT"


def budget_refusal_text(*, spent: float, budget: float, interactive: bool) -> str:
    """The sentence a run the weekly budget refused answers with."""
    head = (
        f"Weekly budget reached: this agent spent \u20ac{spent:.2f} of its "
        f"\u20ac{budget:.2f} budget this week."
    )
    if interactive:
        return (
            head + " Nothing was run. Choose \"Run anyway\" to go over the budget "
            "once, or raise the budget in the agent's settings."
        )
    return (
        head + " This run was skipped. Raise the budget in the agent's settings "
        "to let it run again."
    )


def light_context_enabled() -> bool:
    return os.environ.get(LIGHT_CONTEXT_ENV, "").strip().lower() in ("1", "true", "yes", "on")


#: The background review (CHAT-279, Hermes model): every 10 user turns
#: (memory) or 10 model rounds (skills) a cheap clone of the model reads the
#: session and writes MEMORY.md / USER.md entries and a skill at once
#: (:mod:`chuk_agents_runtime.background_review`). On by default;
#: ``AGENTS_BACKGROUND_REVIEW=0`` turns it off. ``AGENTS_SKILL_PROPOSALS=1``
#: sends the skill through the old ``skill_proposal`` card instead.
BACKGROUND_REVIEW_ENV = "AGENTS_BACKGROUND_REVIEW"
#: The nudge counters, per session, in the workspace's ``.agents`` folder.
LEARNING_STATE = (".agents", "learning.json")

#: The skill curator (Hermes H5): archive workspace skills unused for this
#: many days (never deletes; seeds and ``pinned`` skills are kept). Unset or
#: not a positive number = off. Runs at most once per ``CURATOR_INTERVAL_SECONDS``.
SKILL_CURATOR_DAYS_ENV = "AGENTS_SKILL_CURATOR_DAYS"
CURATOR_INTERVAL_SECONDS = 86_400.0


def background_review_enabled() -> bool:
    return review_enabled()


def _skill_sink_is_card() -> bool:
    from chuk_agents_runtime.runtime import skill_proposals_enabled

    return skill_proposals_enabled()


def skill_curator_days() -> float | None:
    raw = os.environ.get(SKILL_CURATOR_DAYS_ENV, "").strip()
    try:
        days = float(raw)
    except ValueError:
        return None
    return days if days > 0 else None


#: Model rounds of a restricted mail run: read, note, maybe a draft, archive.
MAIL_RESTRICTED_MAX_ITERATIONS = 8

#: Wall clock of a restricted mail run. It shares the one task worker with the
#: user's own chat, and an unknown sender decides when it starts.
MAIL_RESTRICTED_MAX_SECONDS = 300.0

#: The store of the restricted mail runs, next to the executor's own. Their
#: transcripts hold untrusted mail text, so they must not be in the store a
#: full run searches (``search_chats``) or replays (docs/AGENT_MAIL.md §2).
MAIL_UNTRUSTED_DB = "mail-untrusted.db"

# A fresh model per task. MockModelClient is single-use (it pops a script), so
# the factory hands back a new one each time; a real client can be reused.
ModelFactory = Callable[[], ModelClient]

# A per-task model builder. Given the ``(model, provider, reasoning_effort)`` a
# task asked for, it returns the ModelClient to run that task on. Wired only in
# production; when it is None, or a task names nothing, the default ModelFactory
# is used instead. So the mock/offline path (no select wired) always runs the
# injected factory and spends no credits, and an old client that sends no model
# keeps working.
ModelSelect = Callable[[str | None, str | None, str | None], ModelClient]

#: The file next to the executor's state database that keeps the last tool
#: list of every forwarded MCP server (:class:`MCPToolCache`).
MCP_TOOLS_CACHE_FILE = "mcp-tools-cache.json"
#: The OAuth grants of the forwarded connectors, shared by every session and
#: probe of this process and kept over a restart (bead chuk_chat-mj2o).
MCP_GRANTS_FILE = "mcp-grants.json"
#: The agent's own model (CHAT-36): the frame that sets it, its answer, and
#: the ``session_features`` kind that stores it.
AGENT_MODEL_SET = "agent_model_set"
#: App -> host: an agent's avatar PNG (docs/agents/NOTIFICATIONS.md).
AGENT_AVATAR_SET = "agent_avatar_set"
#: The app's update frame (CHAT-263): status / install / check / policy.
HOST_UPDATE = "host_update"
#: Sidekick import/export (CHAT-267): the host writes and reads the memory.
MEMORY_TRANSFER_FRAMES = ("memory_import", "memory_export")
#: The topic memory (chuk_agents_host.memory_topics): the host answers each with
#: one ``<type>_result``.
TOPIC_MEMORY_FRAMES = ("memory_topics", "memory_topic", "memory_search", "memory_edit")
AGENT_MODEL_REPLY = "agent_model"
AGENT_MODEL_FEATURE = "agent_model"
#: The sealed connector list of each session (CHAT-37), next to the grants.
MCP_FORWARDED_FILE = "mcp-forwarded.json"

# Fields of a forwarded ``mcp_servers`` entry that ROTATE without the connector
# changing (docs/WIRE_CONTRACT.md, "A rotated token is not a changed connector"):
# the device's live bearer, and inside the ``oauth`` block the refresh token and
# its informational expiry. They are dropped from the cache signature below.
# Everything else — name, url, auth kind, token_endpoint, client_id, client_secret,
# resource, scope, issuer — identifies the connector and stays in the hash.
_ROTATING_TOP_LEVEL = ("access_token",)
_ROTATING_OAUTH = ("refresh_token", "expires_at")


def _mcp_signature(mcp_servers: list[dict]) -> str:
    """The cache key for a session's MCPManager: the forwarded list, minus the
    rotating credential fields, serialized canonically.

    Hashing the raw list meant every task after a token refresh rebuilt the
    manager — transport threads torn down and restarted, tool lists re-fetched —
    although not one connector had changed. Only a real change (a connector
    added, removed, re-pointed, re-authorized with a different client) should
    do that. Non-dict entries pass through untouched; an unserializable list
    falls back to ``repr`` rather than failing the task.
    """
    projected: list = []
    for entry in mcp_servers:
        if not isinstance(entry, dict):
            projected.append(entry)
            continue
        clean = {k: v for k, v in entry.items() if k not in _ROTATING_TOP_LEVEL}
        oauth = clean.get("oauth")
        if isinstance(oauth, dict):
            clean["oauth"] = {k: v for k, v in oauth.items() if k not in _ROTATING_OAUTH}
        projected.append(clean)
    try:
        return json.dumps(projected, sort_keys=True, default=str)
    except (TypeError, ValueError):
        return repr(projected)


def _entry_meta(mcp_servers: list[dict]) -> dict[str, dict]:
    """``name -> {id?, name, url}`` from the forwarded entries: the device's own
    identity for each connector, echoed back verbatim in ``mcp_credentials`` so
    the app can match its record (``id`` is the stable connector id the client
    sends additively; an old client sends none and the app falls back to url+name).
    Python never interprets ``id``."""
    meta: dict[str, dict] = {}
    for entry in mcp_servers:
        if not isinstance(entry, dict):
            continue
        name = str(entry.get("name") or "").strip()
        if not name:
            continue
        item: dict = {"name": name, "url": str(entry.get("url") or "")}
        if entry.get("id"):
            item["id"] = str(entry["id"])
        meta[name] = item
    return meta


class StreamingModelClient:
    """Wraps a ``ModelClient`` and reports the assistant text as deltas and the
    model's thinking as reasoning deltas.

    If the inner client can stream (it exposes a settable ``on_delta`` /
    ``on_reasoning``, like the backend client), we hand it the callbacks so each
    chunk reaches the UI **as it arrives** — real token-by-token streaming.
    Otherwise (e.g. the mock client) we fall back to emitting the whole turn's
    text (and reasoning) once, so the UI still updates. Tool-only turns carry no
    text and emit nothing either way; a turn's reasoning is emitted regardless,
    since a thinking model reasons about its tool calls too."""

    def __init__(
        self,
        inner: ModelClient,
        *,
        on_delta: Callable[[str], None] | None = None,
        on_reasoning: Callable[[str], None] | None = None,
    ) -> None:
        self._inner = inner
        self._on_delta = on_delta
        self._on_reasoning = on_reasoning
        # Prefer live per-chunk streaming when the inner client supports it.
        self._inner_streams = False
        if on_delta is not None and hasattr(inner, "on_delta"):
            inner.on_delta = on_delta  # type: ignore[attr-defined]
            self._inner_streams = True
        # The thinking channel has its own seam and its own flag: a client that
        # streams content may still only accumulate reasoning (an older backend
        # client), in which case the fallback below emits it once at the end.
        self._inner_streams_reasoning = False
        if on_reasoning is not None and hasattr(inner, "on_reasoning"):
            inner.on_reasoning = on_reasoning  # type: ignore[attr-defined]
            self._inner_streams_reasoning = True

    @property
    def inner(self) -> ModelClient:
        """The wrapped client. The Pydantic AI loop reads it to build the HTTP
        model from the same session and model choice
        (``chuk_agents_runtime.pai.wiring.openai_model_from_client``); the
        sinks this wrapper set on it become the loop's delta / reasoning sinks."""
        return self._inner

    def set_tools(self, tools: list[dict] | None) -> None:
        """Forward the native tool set to the inner client (§ native tool calls).
        ``build_runtime`` calls this on the model it was handed; the seam mirrors
        ``on_delta`` so the inner backend client gets its ``tools`` array."""
        inner = self._inner
        if hasattr(inner, "set_tools"):
            inner.set_tools(tools)  # type: ignore[attr-defined]

    @property
    def traced_tools(self) -> list[dict] | None:
        """Forward the inner client's wire ``tools`` array, so the run trace can
        price the tool schemas even though the loop only ever sees the wrapper."""
        return getattr(self._inner, "traced_tools", None)

    def complete(self, messages: list[dict]) -> ModelResponse:
        response = self._inner.complete(messages)
        # Fallback only: the inner already streamed each chunk, so emitting the
        # full text again here would duplicate it in the thread. Reasoning goes
        # first — that is the order the model produced it in, and the order the
        # UI shows it (thinking block above the answer).
        if self._on_reasoning is not None and not self._inner_streams_reasoning:
            reasoning = response.raw.get("reasoning") if response.raw else None
            if isinstance(reasoning, str) and reasoning:
                self._on_reasoning(reasoning)
        if (
            self._on_delta is not None
            and not self._inner_streams
            and response.text
        ):
            self._on_delta(response.text)
        return response


class _SkillProposalSink:
    """The ``propose_skill`` sink of one run (docs/WIRE_CONTRACT.md, "Skill
    proposals"): store the draft, persist the ``skill_proposal`` frame in the
    thread (so a replay shows the card), stream it live."""

    def __init__(
        self,
        executor: "Executor",
        request_id: str,
        run: "_Run",
        session_key: str,
        *,
        live: bool = True,
        origin: str | None = None,
    ) -> None:
        self._executor = executor
        self._request_id = request_id
        self._run = run
        self._session_key = session_key
        # A background review runs after the ``done``: its card is persisted
        # for the replay only, never sent on the closed stream.
        self._live = live
        self._origin = origin

    def submit(self, draft: SkillDraft, *, skills_root: str) -> dict:
        executor = self._executor
        with closing(SkillProposalStore(executor._db_path)) as store:
            proposal_id = store.add(
                draft,
                session_key=self._session_key,
                skills_root=skills_root,
                run_id=self._run.run_id,
            )
            payload = skill_proposal_payload(
                proposal_id=proposal_id,
                agent_id=self._session_key,
                name=draft.name,
                description=draft.description,
                body=draft.body,
                kind=draft.kind,
                origin=self._origin,
            )
            mid = executor._persist_event(self._session_key, payload)
            store.set_event_mid(proposal_id, mid)
        if self._live:
            executor._event(self._request_id, payload)
        return {"ok": True, "proposal_id": proposal_id}


@dataclass
class _Run:
    """One accepted task: what a ``stop`` can name, and the switch it fires.

    It is registered when the frame is accepted, not when the worker picks it up,
    so a stop can also name a task that is still queued: the switch is already
    live and the loop's first poll ends the run without one model call.
    """

    request_id: str
    session_key: str
    prompt: str
    kill: KillSwitch
    # The forwarded UI-configured MCP connections for this task (§9, §10), or
    # ``None`` when the frame carried none. Captured at accept time so the worker
    # thread builds the session's MCPManager before the loop starts.
    mcp_servers: list[dict] | None = None
    # The forwarded here.now connector setting ({"enabled", "approval"}) or
    # ``None``. Disabled/absent -> no publish tool is registered for this task.
    herenow: dict | None = None
    # The debug "copy raw context" flag (§ debug tap). True -> the executor wires
    # a debug observer that streams one ``debug_context`` event per model round;
    # absent/false -> no observer and zero overhead.
    debug: bool = False
    # Set by the wall-clock guard (``RUN_MAX_SECONDS``) when it fired this run's
    # kill switch, so the loop's ``interrupted`` is reported as ``timeout``.
    timed_out: bool = False
    # The model this task named, its provider slug, and its reasoning effort, as
    # the app's mode selector sent them. All ``None`` -> the task named nothing
    # and runs on the executor's default ``model_factory``. Captured at accept
    # time, like everything else the frame carried.
    model: str | None = None
    provider: str | None = None
    reasoning_effort: str | None = None
    # "Replace the last answer", not "ask again": the app's Retry button sends
    # the same prompt a second time, and without this the stored conversation
    # keeps every attempt (docs/WIRE_CONTRACT.md, ``task``). Absent/false ->
    # today's behavior, so an older client is unaffected.
    regenerate: bool = False
    # docs/WIRE_CONTRACT.md: the host-side id of this run and when it was
    # accepted. The relay request id is per socket, so it cannot name a run
    # across a reconnect; this id can.
    run_id: str = ""
    started_at: float = 0.0
    # Steering (docs/WIRE_CONTRACT.md, "Steering"): a message the user typed
    # while a run of this agent works goes INTO that run, like a coding agent
    # (no second run, no copy of the history). ``steered_into`` is the run it
    # went into, while it waits for that run's end; ``steer_mid`` the id of
    # the user row written into that run's thread (``None`` while the run has
    # not written its own prompt row yet).
    steered_into: "_Run | None" = None
    steer_mid: int | None = None
    # On a run that takes steers: the steered tasks it carries, and whether
    # it still takes new ones (closed for good once the run ended).
    steers: list = field(default_factory=list)
    steer_closed: bool = False
    #: The final answer, once the run has one.
    final_answer: str | None = None
    # How the run ended (``done.reason`` / the ``error`` text), for the
    # steered tasks that end with it.
    end_reason: str | None = None
    end_error: str | None = None
    # ``loop.last_request_mid`` when the run ended: a steered row above it
    # came too late for any model request of the run.
    request_mid: int = 0
    # The run's trace context, so a steer that arrives on the serve thread is
    # traced inside this run (``agents-host trace <run id>``).
    trace_ctx: Any = None
    # When the worker took the run off the queue (wall clock). With
    # ``started_at`` it splits the wait before preparation into queue time and
    # the sandbox lease (the pre-run trace, bead chuk_chat-4xc5).
    dequeued_at: float = 0.0
    # The run's one-line timing summary (``_PreRunClock.summary``), handed to
    # the host's ``on_run_finished`` so it reaches the host log.
    timing: str | None = None
    # Who started this run (docs/WIRE_CONTRACT.md, "Automations"): ``app`` for
    # a task frame, ``automation`` for a fired schedule / watcher trigger. An
    # automation run is notified on even with a controller attached.
    origin: str = "app"
    automation_id: str | None = None
    # The run profile (docs/AGENT_MAIL.md §2, §7). ``None`` is a normal run.
    # ``mail_untrusted`` is the restricted run of ONE mail from an unknown
    # sender: no shell, no files, no browser, no memory, no MCP, only the four
    # tools of that mail.
    profile: str | None = None
    mail_message_id: str | None = None
    # docs/WIRE_CONTRACT.md, "Cost per run and weekly budget": the user
    # confirmed in the app to run over the agent's weekly budget once. Only
    # a task frame (origin ``app``) can carry it.
    budget_override: bool = False
    # docs/WIRE_CONTRACT.md, "Topic memory": the prompt is a transcribed voice
    # note. The memory then keeps it as one.
    voice: bool = False
    # The model / provider the run's client really called (what its cost is
    # priced on), and the ``cost`` block of its ``done``.
    priced_model: str | None = None
    priced_provider: str | None = None
    cost: dict | None = None
    # Set once ``_finish_automation`` asked the host. A run ends once, so the
    # host hears it once even when a later step of the run fails.
    automation_finished: bool = False
    # docs/WIRE_CONTRACT.md, "Plan mode": the task's switch (``True`` on,
    # ``False`` off, ``None`` no change), applied when the run starts.
    plan: bool | None = None
    # CHAT-183, run modes (run_modes.py): the task's switch (a name, ``""``
    # to clear, ``None`` no change) and the mode this run resolved.
    mode: str | None = None
    run_mode: Any = None
    # CHAT-288 (docs/REACTIONS.md): the user's reactions since the last reply,
    # from the task's ``reactions`` field. One context row for this run.
    reactions: list = field(default_factory=list)
    # docs/WIRE_CONTRACT.md, "Goal mode": the round number of a goal round.
    goal_round: int | None = None
    # Typed fields of the prompt row (``answer_to_pending_question``).
    row_extra: dict | None = None
    #: docs/WIRE_CONTRACT.md, "Attachments to Agents": the task's finished
    #: uploads (inbox metadata); the prompt names their paths.
    attachments: list | None = None
    #: The app's ``task_id`` of this prompt (research #106): stable over every
    #: resend of one message, so a known id is answered with this run.
    task_id: str | None = None
    #: The id of the run's user row once the loop wrote it (research #107).
    user_mid: int | None = None
    #: Incident 2026-12-25: the run is parked while the AI service is paused
    #: (``model_retry.is_upstream_paused``). When its current wait began
    #: (monotonic), how long it was parked in all, and how much of that the
    #: wall-clock guard already added to the run's budget.
    parked_since: float | None = None
    parked_total: float = 0.0
    parked_credited: float = 0.0
    #: The run holds one of the executor's parallel slots (``_lane_loop``).
    #: A parked run gives its slot back while it waits (``slot_parked``), so
    #: the other agents are not blocked by a paused upstream.
    holds_slot: bool = False
    slot_parked: bool = False
    #: The wall-clock guard's live timer (re-armed while the run is parked)
    #: and the run's end, after which it never fires again.
    guard_timer: Any = None
    guard_closed: bool = False


#: How soon the wall-clock guard looks again when it fires on a parked run.
PARKED_GUARD_RECHECK_S = 60.0


class _PreRunClock:
    """Times the executor's preparation of one run (bead chuk_chat-4xc5).

    A first task after a host restart once spent ~9 s between the task frame
    and the loop's ``task_received`` with nothing in the trace to say where.
    Each step from the accepted frame to ``loop.run`` is now a trace phase with
    its duration (``task_accepted`` = queue + sandbox lease, ``model_ready``,
    ``mcp_ready``, ``runtime_built``), and :meth:`summary` is the one log line
    per run that adds the loop's own timings. Created inside the run's trace
    scope, so every phase carries the run id.
    """

    def __init__(self, run: "_Run") -> None:
        now = time.time()
        dequeued = run.dequeued_at or now
        self.laps: dict[str, float] = {
            "queue": max(0.0, (dequeued - run.started_at) * 1000) if run.started_at else 0.0,
            "lease": max(0.0, (now - run.dequeued_at) * 1000) if run.dequeued_at else 0.0,
        }
        self._run = run
        self._mark = time.monotonic()
        #: ``build_runtime``'s own steps (``loop.build_laps``), set once built.
        self.build_laps: dict[str, float] = {}
        tracer = get_tracer()
        if tracer.enabled:
            tracer.emit(
                "task_accepted",
                ms=round(self.laps["queue"] + self.laps["lease"], 3),
                queue_ms=round(self.laps["queue"], 3),
                lease_ms=round(self.laps["lease"], 3),
                origin=run.origin,
            )

    def lap(self, phase: str, **fields: Any) -> float:
        """Close the step that ends now; returns its milliseconds."""
        now = time.monotonic()
        ms = (now - self._mark) * 1000
        self._mark = now
        self.laps[phase] = ms
        tracer = get_tracer()
        if tracer.enabled:
            tracer.emit(phase, ms=round(ms, 3), **fields)
        return ms

    @property
    def pre_run_ms(self) -> float:
        return sum(self.laps.values())

    def summary(self, timings: Any = None, *, reason: str | None = None) -> str:
        laps = self.laps
        line = (
            f"run {self._run.run_id or self._run.request_id} timing: "
            f"pre-run {self.pre_run_ms:.0f} ms (queue {laps.get('queue', 0.0):.0f}, "
            f"lease {laps.get('lease', 0.0):.0f}, model {laps.get('model_ready', 0.0):.0f}, "
            f"mcp {laps.get('mcp_ready', 0.0):.0f}, "
            f"build {laps.get('bindings_ready', 0.0) + laps.get('runtime_built', 0.0):.0f})"
        )
        # CHAT-257: what the build was made of (bindings, then each step of
        # ``build_runtime``). Only names and numbers.
        if "bindings_ready" in laps or self.build_laps:
            parts = [f"bind {laps.get('bindings_ready', 0.0):.0f}"]
            parts += [f"{step} {ms:.0f}" for step, ms in self.build_laps.items()]
            line += f" [build: {', '.join(parts)}]"
        if timings is not None:
            first = getattr(timings, "first_token_ms", None)
            line += (
                f" | loop: recall {getattr(timings, 'recall_ms', 0.0):.0f}, "
                f"prepare {getattr(timings, 'prepare_ms', 0.0):.0f}, "
                f"model {getattr(timings, 'model_wait_ms', 0.0):.0f} "
                f"({getattr(timings, 'model_calls', 0)} calls, first token "
                f"{'-' if first is None else f'{first:.0f}'}), "
                f"tools {getattr(timings, 'tool_ms', 0.0):.0f}"
            )
        if reason:
            line += f" | {reason}"
        return line


def _mcp_trace_fields(manager: Any) -> dict[str, Any]:
    """What the ``mcp_ready`` phase says about a session's connectors."""
    if manager is None:
        return {"servers": 0}
    try:
        connections = dict(getattr(manager, "connections", {}) or {})
        pending = manager.pending() if callable(getattr(manager, "pending", None)) else []
        usable = [n for n in connections if manager.is_alive(n)]
        tools = sum(len(getattr(connections[n], "tools", []) or []) for n in usable)
    except Exception:  # noqa: BLE001 — a trace field must never break a run
        return {}
    return {
        "servers": len(connections),
        "usable": len(usable),
        "pending": len(pending),
        "tools": tools,
    }


def _human_failure(exc: BaseException) -> str:
    """The error text of a run that failed without a user message (CHAT-82).
    Was "loop failed: APIError": a class name, nothing a reader can act on.
    The class name stays in brackets for the log reader."""
    return (
        "The task stopped because of an unexpected error. Send the message "
        f"again; if it happens again, pick another model. ({type(exc).__name__})"
    )


class _Heartbeat:
    """The ``heartbeat`` emitter of one run (``protocol.py``), phase-aware.

    Armed when the task is accepted (docs/WIRE_CONTRACT.md,
    ``heartbeat.phase``): the first beat goes out at once (seq 1, phase
    ``queued`` or ``preparing``), one more on every phase change, and the
    fixed interval in between. A thread, not a chain of timers: it wakes on its
    own switch, so stopping it is one ``set()`` and the run never waits on a
    pending timer. ``cancel`` marks it stopped under the same lock every beat
    takes, so no beat can land *after* the run's terminal — a frame for a
    request the app has already closed.
    """

    def __init__(
        self,
        emit: Callable[[dict], None],
        *,
        interval: float,
        run_id: str,
        session_key: str,
        phase: str,
    ) -> None:
        self._emit = emit
        self._interval = interval
        self._run_id = run_id
        self._session_key = session_key
        self._phase = phase
        self._tool: str | None = None
        self._seq = 0
        self._started = time.monotonic()
        self._lock = threading.Lock()
        self._stopped = False
        self._stop = threading.Event()
        #: Open user waits (approval, secret, takeover) and the phase each
        #: one interrupted; the outermost wait restores it.
        self._waits = 0
        self._before_wait: tuple[str, str | None] = (phase, None)
        #: The pending retry of a failed model call (phase ``retrying``):
        #: the loop's dict plus the monotonic time it was set.
        self._retry: tuple[dict, float] | None = None
        self._thread: threading.Thread | None = None

    @property
    def phase(self) -> str:
        return self._phase

    @property
    def tool(self) -> str | None:
        return self._tool

    def start(self, name: str) -> None:
        self._beat()
        self._thread = threading.Thread(target=self._run, name=name, daemon=True)
        self._thread.start()

    def _run(self) -> None:
        while not self._stop.wait(self._interval):
            if not self._beat():
                return

    def _beat(self) -> bool:
        """Send one beat with the current phase. Caller may hold no lock."""
        with self._lock:
            return self._beat_locked()

    def _beat_locked(self) -> bool:
        if self._stopped:
            return False
        self._seq += 1
        try:
            self._emit(
                heartbeat_payload(
                    run_id=self._run_id,
                    session_key=self._session_key,
                    seq=self._seq,
                    elapsed=time.monotonic() - self._started,
                    phase=self._phase,
                    tool=self._tool,
                    retry=self._retry_fields(),
                )
            )
        except Exception:  # noqa: BLE001 — a dead socket ends the beat,
            self._stopped = True  # never the run
            self._stop.set()
            return False
        return True

    def set_phase(self, phase: str, tool: str | None = None) -> None:
        """A phase change goes out at once; the same phase again sends
        nothing. While a user wait is open the change is kept for when it
        closes (the run is still waiting on the user)."""
        tool = tool if phase == PHASE_TOOL else None
        with self._lock:
            if self._waits and phase != PHASE_WAITING_USER:
                self._before_wait = (phase, tool)
                return
            if (phase, tool) == (self._phase, self._tool):
                return
            self._phase, self._tool = phase, tool
            self._beat_locked()

    def _retry_fields(self) -> dict | None:
        """The ``retry`` object of a beat: counts down on every beat."""
        if self._phase != PHASE_RETRYING or self._retry is None:
            return None
        info, since = self._retry
        passed = time.monotonic() - since
        fields: dict[str, Any] = {
            "attempt": int(info.get("attempt") or 1),
            "in": round(max(0.0, float(info.get("delay") or 0.0) - passed), 1),
            "reason": str(info.get("reason") or ""),
            "gives_up_in": round(max(0.0, float(info.get("gives_up_in") or 0.0) - passed), 1),
        }
        if info.get("paused"):
            # Incident 2026-12-25: parked on a paused AI service. The app
            # shows "Paused, continues automatically", not an error.
            fields["paused"] = True
            if isinstance(info.get("retry_at"), str):
                fields["retry_at"] = info["retry_at"]
        return fields

    def set_retry(self, info: dict | None) -> None:
        """A failed model call waits (``info``) or its next attempt starts
        (``None``). Goes out at once."""
        with self._lock:
            if info is None:
                if self._retry is None:
                    return
                self._retry = None
                if self._phase == PHASE_RETRYING:
                    self._phase, self._tool = PHASE_PREPARING, None
                    self._beat_locked()
                return
            self._retry = (dict(info), time.monotonic())
            self._phase, self._tool = PHASE_RETRYING, None
            self._beat_locked()

    def enter_wait(self) -> None:
        with self._lock:
            self._waits += 1
            if self._waits > 1:
                return
            self._before_wait = (self._phase, self._tool)
            self._phase, self._tool = PHASE_WAITING_USER, None
            self._beat_locked()

    def leave_wait(self) -> None:
        with self._lock:
            if self._waits == 0:
                return
            self._waits -= 1
            if self._waits:
                return
            phase, tool = self._before_wait
            if (phase, tool) == (self._phase, self._tool):
                return
            self._phase, self._tool = phase, tool
            self._beat_locked()

    def cancel(self, *, join_timeout: float = 2.0) -> None:
        with self._lock:
            self._stopped = True
            self._stop.set()
        thread = self._thread
        if thread is not None and thread is not threading.current_thread():
            thread.join(join_timeout)


#: How long a here.now publish waits for the user before it gives up and denies.
#: Long enough to walk to the phone and read the prompt; bounded so a run cannot
#: hang forever on an approval nobody will ever answer.
APPROVAL_WAIT_SECONDS = 600.0

#: Wall-clock guard for a run (Bead cowork-qxa): a run that keeps going after
#: the app detached has no other upper bound on the host. After this many
#: seconds the executor fires the run's kill switch; the loop stops at its next
#: poll and the run closes with ``reason == "timeout"`` (persisted, notified,
#: rendered by the app like a stop). Generous by default; ``0`` disables it.
RUN_MAX_SECONDS = float(os.environ.get("AGENTS_RUN_MAX_SECONDS", "7200") or 0)


def _env_int(name: str, default: int) -> int:
    """An integer from the environment; ``default`` when unset or bad."""
    try:
        return int(os.environ.get(name, "") or default)
    except ValueError:
        return default


#: Steering: the ``done.reason`` / ``runs.reason`` of a message that went
#: into a running run (docs/WIRE_CONTRACT.md, "Steering").
STEERED_REASON = "steered"


def _clip(text: str, limit: int) -> str:
    text = " ".join(str(text or "").split())
    return text if len(text) <= limit else text[: limit - 1] + "…"
#: The ``done.reason`` of a run the guard stopped (docs/WIRE_CONTRACT.md, ``done``).
RUN_TIMEOUT_REASON = "timeout"

#: ``done.reason`` of a run the host stopped because it is shutting down
#: (research #116): not the user's Stop, so the app says what happened.
HOST_SHUTDOWN_REASON = "host_shutdown"

#: How often a running task says "still here" (the ``heartbeat`` frame, see
#: ``protocol.py``). Nothing else on the stream proves a silent run is alive: a
#: model reading a 290k-token prompt sends no token until the prefill is done,
#: and a shell command sends none while it runs. Ten seconds is short enough
#: that a client can keep a tight idle window and still never mistake a working
#: run for a dead one, and cheap enough to be free (one small sealed frame).
#: ``0`` (``AGENTS_HEARTBEAT_SECONDS=0``) disables the emitter entirely.
HEARTBEAT_SECONDS = float(os.environ.get("AGENTS_HEARTBEAT_SECONDS", "10") or 0)

#: Live answer streaming (CHAT-249, audit item 10): the model's text and
#: reasoning chunks of a run are sent at most once per this many milliseconds
#: per run, as one ``delta`` / ``reasoning`` frame with the chunks joined.
#: Before, every chunk was its own sealed frame (scrub, seal, base64, JSON,
#: relay, decrypt on the phone): 50-200 frames a second per run. The first
#: chunk after a quiet window goes out at once, so the first token is not
#: delayed; any other frame of the run (tool, heartbeat, approval, terminal)
#: sends the buffered text first, so the order on the wire stays the same.
#: ``AGENTS_STREAM_COALESCE_MS=0`` sends every chunk alone, as before.
STREAM_COALESCE_MS_ENV = "AGENTS_STREAM_COALESCE_MS"
STREAM_COALESCE_MS = 100.0
#: A buffer this long is sent at once, whatever the clock says.
STREAM_COALESCE_MAX_CHARS = 4096


def _stream_coalesce_seconds() -> float:
    raw = os.environ.get(STREAM_COALESCE_MS_ENV)
    try:
        value = STREAM_COALESCE_MS if raw is None or raw.strip() == "" else float(raw)
    except ValueError:
        value = STREAM_COALESCE_MS
    return max(0.0, value) / 1000.0


#: A user wait (approval, question, secret, takeover) with an ESTOP sentinel
#: configured looks at the file this often; the answer and the run's Stop wake
#: it at once (CHAT-249). Was a 0.1 s poll: 600 wake-ups a minute per wait.
USER_WAIT_SLICE_S = 1.0
#: The serve and task threads wait this long for work before they look at
#: the stop flag again. ``stop()`` wakes both at once (a sentinel in each
#: queue), so this only bounds a stop whose wake-up went to another reader.
IDLE_WAIT_S = 30.0


class _WakeEvent(threading.Event):
    """A ``threading.Event`` that also sets the events linked to it, so one
    wait can wake on several things (the answer and the run's Stop)."""

    def __init__(self) -> None:
        super().__init__()
        self._links: list[threading.Event] = []
        self._links_lock = threading.Lock()

    def link(self, other: threading.Event) -> None:
        with self._links_lock:
            self._links.append(other)
        if self.is_set():
            other.set()

    def unlink(self, other: threading.Event) -> None:
        with self._links_lock:
            try:
                self._links.remove(other)
            except ValueError:
                pass

    def set(self) -> None:
        super().set()
        with self._links_lock:
            links = list(self._links)
        for other in links:
            other.set()


@dataclass
class _StreamBuffer:
    """The not-yet-sent text chunks of one run (one kind at a time)."""

    #: ``delta`` or ``reasoning``; ``None`` while empty.
    kind: str | None = None
    parts: list[str] = field(default_factory=list)
    chars: int = 0
    #: When the last text frame of this run went out (monotonic).
    last_sent: float = float("-inf")
    #: When the flusher sends the buffer; ``None`` = nothing scheduled.
    deadline: float | None = None
    #: ``run_id`` / ``session_key`` the frame names (read when buffered).
    owner: dict[str, Any] = field(default_factory=dict)


#: How long a browser takeover (``request_takeover``) waits for the user
#: before it gives up (docs/WIRE_CONTRACT.md, "Browser takeover"). Longer than
#: an approval: a 2FA code can take a while to arrive.
TAKEOVER_WAIT_SECONDS = float(
    os.environ.get("AGENTS_TAKEOVER_WAIT_SECONDS", "900") or 900
)
#: How often the page URL is read while a takeover waits, to notice that the
#: sign-in page is gone (``decision_reason: "auto"``).
TAKEOVER_POLL_SECONDS = 2.5


#: How long ``request_secrets`` waits for the user before it reports every
#: open name as missing. Same window as an approval: walk to the phone, read
#: the dialog, paste a key.
SECRET_REQUEST_TIMEOUT = 600.0


@dataclass
class _PendingSecretRequest:
    """One in-flight ``secret_request`` (docs/WIRE_CONTRACT.md, "Secrets"):
    the worker waits on ``event``, the serve thread sets it when a ``secrets``
    frame answers (by ``request_id``, or by carrying every name asked for).
    Kept in memory only — never a row — and re-sent on a replay of its
    session while the run still waits."""

    request_id: str
    session_key: str
    names: list[str]
    purpose: str
    #: The relay request id of the task whose stream carries the frame.
    stream_request_id: str
    event: threading.Event = field(default_factory=_WakeEvent)


def _run_error(run: "_Run", message: str, *, input_returned: bool = False) -> dict[str, Any]:
    """The ``error`` that ends one run. It names the run and its thread: the
    app ends that stream only, and an ``error`` that names no run (a refused
    control frame) ends none. ``input_returned``: the run failed before its
    first step and the prompt waits, unanswered, in the thread (#107)."""
    payload = {**error_payload(message), "session_key": run.session_key}
    if getattr(run, "run_id", None):
        payload["run_id"] = run.run_id
    if input_returned:
        payload["input_returned"] = True
    return payload


#: The longest ``task_id`` the executor keeps (docs/WIRE_CONTRACT.md, "Task
#: acknowledgement": an opaque string of at most 64 characters).
MAX_TASK_ID_CHARS = 64


def _task_id_of(payload: dict) -> str | None:
    """The app's ``task_id`` of a task frame, or ``None`` (an old app sends
    none and keeps exactly the old behaviour)."""
    value = payload.get("task_id")
    if isinstance(value, str) and 0 < len(value) <= MAX_TASK_ID_CHARS:
        return value
    return None


#: Why the host, not the loop, wrote a prompt into the thread (the ``returned``
#: field of that user row, research #107).
RETURNED_BEFORE_START = "failed_before_start"


def _input_owner(run: "_Run") -> str:
    """Who owns the run's input, for the ``runs.origin`` column: ``app`` only
    for a prompt the user typed. A restricted mail run names its profile."""
    return run.origin if run.profile is None else str(run.profile)


#: What ``request_secrets`` tells the model when the user switched the agent's
#: ``secrets_env`` permission off (docs/WIRE_CONTRACT.md, "Agent permissions").
SECRETS_OFF_MESSAGE = (
    "secrets are switched off for this agent: the user turned off the "
    "'Secrets as env vars' permission in the app, so no key reaches this "
    "sandbox. Ask the user to switch it on; it applies from the next task."
)


class _SecretsOff:
    """The ``SecretsAccess`` of an agent whose ``secrets_env`` is off.

    No names for the model, and a ``request`` that explains instead of asking
    (the registry turns the exception into the tool's error envelope).
    ``env`` still returns the vault's values, because it is also what the
    runtime builds its result scrubber from: a value an earlier task wrote into
    a file must stay masked. They cannot reach the sandbox: the environment's
    policy snapshot drops every per-command variable while ``secrets_env`` is
    off (``BaseEnvironment.run``), and the tmux server and the jobs of the old
    box are gone with it (a changed ``secrets_env`` rebuilds the box)."""

    def __init__(self, vault: SecretsVault) -> None:
        self._vault = vault

    def names(self) -> list[str]:
        return []

    def env(self) -> dict[str, str]:
        return self._vault.env()

    def scrub_values(self) -> dict[str, str]:
        return self._vault.scrub_values()

    def login_entries(self) -> list[dict]:
        return self._vault.login_entries()

    def card_entries(self) -> list[dict]:
        return self._vault.card_entries()

    def contact_entries(self) -> list[dict]:
        return self._vault.contact_entries()

    def request(self, names: list[str], purpose: str) -> dict[str, str]:
        raise PermissionError(SECRETS_OFF_MESSAGE)


#: The tools whose approval may remember a command prefix (item 9).
_SHELL_APPROVAL_TOOLS = frozenset({"run_command"})


@dataclass
class _PendingApproval:
    """One in-flight publish approval: the worker waits on ``event``, the serve
    thread writes ``approved`` and sets it. Default is deny, so a lost decision
    or a torn-down wait resolves to "do not publish"."""

    event: threading.Event = field(default_factory=_WakeEvent)
    approved: bool = False
    #: The persisted ``approval_request`` row (docs/WIRE_CONTRACT.md,
    #: cowork-266), patched with the outcome once; None when nothing was stored.
    mid: int | None = None
    closed: bool = False
    #: Set once by whoever decides first (the user's ``approval_decision``,
    #: or a takeover the host resolved itself); a second decision is a no-op.
    decided: bool = False
    lock: threading.Lock = field(default_factory=threading.Lock)
    #: The answers the request offered (per-action approvals); empty for a
    #: request without classes, whose answer is only yes or no.
    options: tuple[str, ...] = ()
    #: What the user's answer covered (``once`` / ``always_this_agent`` /
    #: ``always_this_site`` / ``always_this_prefix`` / ``deny``), set with the
    #: decision.
    scope: str = "once"
    #: The thread this approval belongs to, so a ``remember_prefix`` on the
    #: decision (item 9) is stored for the right agent.
    session_key: str | None = None
    #: The tool the request is about (an action request's ``tool``), so a
    #: ``remember_prefix`` is only stored for a shell command approval.
    tool: str = ""
    #: A plan review's "Keep planning" text (docs/WIRE_CONTRACT.md, "Plan mode").
    feedback: str = ""

    def decide(self, approved: bool, scope: Any = None) -> bool:
        """Record a decision; False when one was already recorded. ``scope``
        is the app's raw value: it is checked against ``options``."""
        with self.lock:
            if self.decided:
                return False
            self.decided = True
            self.scope = parse_scope(approved, scope, self.options or None)
            # A yes whose scope is "deny" is a deny: never approve it.
            self.approved = approved is True and self.scope != "deny"
            return True


@dataclass
class _PendingQuestion:
    """One ``ask_user`` batch (docs/WIRE_CONTRACT.md, "Questions to the
    user"). The worker waits on ``event`` while the run waits; after the wait
    ran out the entry stays (``late``) so a later answer starts a new turn."""

    call_id: str
    session_key: str
    questions: list
    timeout: int
    payload: dict
    event: threading.Event = field(default_factory=_WakeEvent)
    answers: list | None = None
    #: The card is on screen (``ask_visible``): the wait does not count down,
    #: for at most ``MAX_VISIBLE_PAUSE_SECONDS`` from ``visible_since``.
    visible: bool = False
    visible_since: float | None = None
    #: The wait ran out; the run went on. A later answer becomes a new turn.
    late: bool = False
    #: Answered (in time or late) or withdrawn: nothing more to do.
    closed: bool = False
    mid: int | None = None
    lock: threading.Lock = field(default_factory=threading.Lock)


class _RfbClientFramer:
    """Frames the app's client->server RFB bytes and lets only protocol through.

    The view is a sealed tunnel, but "only VNC bytes" should be a property the
    executor ENFORCES, not one it trusts the client for. Client->server RFB is
    easy to frame without decoding pixels: after the fixed handshake every
    message starts with a type byte and has a fixed or self-describing length.
    Allowed: SetPixelFormat(0), SetEncodings(2), FramebufferUpdateRequest(3),
    KeyEvent(4), PointerEvent(5). ClientCutText(6) — the one message that
    carries arbitrary host data (a clipboard) — is DROPPED. Anything else is a
    protocol violation and the framer fails closed: ``feed`` returns None and
    the owner tears the view down.

    Handshake (RFB 3.8 as our client speaks it): 12-byte ProtocolVersion, then
    a 1-byte security type — 2 (VNC auth) is followed by a 16-byte challenge
    response, 1 (None) by nothing — then a 1-byte ClientInit. Bytes may arrive
    split across sealed chunks, so the framer buffers partial messages.

    Server->client is left opaque on purpose: framing it would need the full
    Tight/raw rectangle decoder, and the client already discards ServerCutText.
    """

    _ALLOWED_FIXED = {0: 20, 3: 10, 4: 8, 5: 6}
    _SET_ENCODINGS = 2
    _CLIENT_CUT_TEXT = 6
    _MAX_BUFFER = 1024 * 1024  # a stuck partial message must not grow forever

    def __init__(self) -> None:
        self._buf = bytearray()
        self._phase = "version"
        self.dropped_cut_text = 0
        # RFB 3.3 has no client security-type selection byte (the server
        # dictates); 3.7/3.8 do. Learned from the client's version string.
        self._client_selects_security = True

    def feed(self, data: bytes) -> bytes | None:
        """Return the bytes safe to forward, or None on a protocol violation."""
        self._buf.extend(data)
        if len(self._buf) > self._MAX_BUFFER:
            return None
        out = bytearray()
        while True:
            consumed, forward = self._next()
            if consumed is None:
                return None
            if consumed == 0:
                break
            if forward:
                out.extend(self._buf[:consumed])
            del self._buf[:consumed]
        return bytes(out)

    def _next(self) -> tuple[int | None, bool]:
        """(bytes consumed, forward?) for the next complete unit; (0, _) if
        incomplete; (None, _) on violation."""
        buf = self._buf
        if self._phase == "version":
            if len(buf) < 12:
                return 0, False
            if not buf.startswith(b"RFB ") or buf[11:12] != b"\n":
                return None, False
            try:
                major = int(buf[4:7])
                minor = int(buf[8:11])
            except ValueError:
                return None, False
            # RFB 3.3 is not framable from the client side alone: the server
            # picks the security type silently, so we cannot know whether a
            # 16-byte VNC-auth response follows. Our client speaks 3.8; refuse
            # 3.3 outright (fail closed) rather than guess and desync.
            if (major, minor) < (3, 7):
                return None, False
            self._client_selects_security = True
            self._phase = "security"
            return 12, True
        if self._phase == "security":
            if len(buf) < 1:
                return 0, False
            sec = buf[0]
            if sec == 2:  # VNC auth: 16-byte DES response follows
                self._phase = "auth"
            elif sec == 1:
                self._phase = "clientinit"
            else:
                return None, False
            return 1, True
        if self._phase == "auth":
            if len(buf) < 16:
                return 0, False
            self._phase = "clientinit"
            return 16, True
        if self._phase == "clientinit":
            if len(buf) < 1:
                return 0, False
            self._phase = "messages"
            return 1, True
        # messages
        if len(buf) < 1:
            return 0, False
        mtype = buf[0]
        if mtype in self._ALLOWED_FIXED:
            n = self._ALLOWED_FIXED[mtype]
            return (n, True) if len(buf) >= n else (0, False)
        if mtype == self._SET_ENCODINGS:
            if len(buf) < 4:
                return 0, False
            n = 4 + 4 * int.from_bytes(buf[2:4], "big")
            return (n, True) if len(buf) >= n else (0, False)
        if mtype == self._CLIENT_CUT_TEXT:
            if len(buf) < 8:
                return 0, False
            n = 8 + int.from_bytes(buf[4:8], "big")
            if len(buf) < n:
                return 0, False
            self.dropped_cut_text += 1
            return n, False  # consumed, NOT forwarded
        return None, False  # unknown client message: fail closed


class _VncBridge:
    """A live byte pipe between the app and x11vnc inside the agent's container.

    One `docker exec -i <container> socat STDIO TCP:127.0.0.1:<port>` process
    reaches x11vnc's localhost RFB port (§9.1). A reader thread pumps its stdout
    out to the app as `browser_data` frames; `feed` writes the app's RFB-client
    bytes to its stdin. Nothing here parses RFB — the pipe is opaque both ways;
    the Flutter side speaks the protocol.

    Self-closing: when socat exits (the user closed the view, or x11vnc / the
    container went away) the reader drains, calls `on_closed`, and stops. The
    executor kills it on stop, on ESTOP, and on an explicit `browser_stop`.
    """

    def __init__(
        self,
        argv: list[str],
        *,
        emit: Callable[[bytes], None],
        on_closed: Callable[[], None],
        chunk_size: int = 64 * 1024,
        autostart: bool = True,
    ) -> None:
        self._emit = emit
        self._on_closed = on_closed
        self._chunk = chunk_size
        self._closed = threading.Event()
        self._write_lock = threading.Lock()
        #: True once x11vnc has said ANYTHING down this pipe. It is the line
        #: between "the view was live and the link dropped" — worth dialling
        #: back in — and "socat never reached x11vnc", where a retry is just a
        #: slower way to report the same failure (bead cowork-c0zd).
        self.saw_bytes = False
        self._proc = subprocess.Popen(  # noqa: S603 — argv is built by us, not user input
            argv,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        self._reader = threading.Thread(target=self._pump, name="vnc-pump", daemon=True)
        # ``autostart=False`` lets the owner register the bridge BEFORE the pump
        # can fire ``on_closed`` — otherwise a socat that dies instantly reports
        # its close to an owner that has not stored the bridge yet, the teardown
        # finds nothing, and a dead bridge is then registered as live.
        if autostart:
            self.start()

    def start(self) -> None:
        """Start the reader thread. Idempotent."""
        if not self._reader.is_alive() and not self._closed.is_set():
            try:
                self._reader.start()
            except RuntimeError:
                pass  # already started

    def _pump(self) -> None:
        out = self._proc.stdout
        # `read1` returns as soon as ANY bytes are available (up to chunk), so a
        # framebuffer update is forwarded at once — a plain `read(n)` on a pipe
        # blocks until n bytes or EOF, which would stall the whole stream.
        read = getattr(out, "read1", None) if out is not None else None
        try:
            while not self._closed.is_set():
                chunk = read(self._chunk) if read is not None else b""
                if not chunk:
                    break  # socat closed: x11vnc/container gone or view ended
                self.saw_bytes = True
                try:
                    self._emit(chunk)
                except Exception:  # noqa: BLE001 — a send failure must not wedge the pump
                    break
        finally:
            if not self._closed.is_set():
                # The pipe died on its own (not an explicit close): tell the owner
                # so it can drop the registry entry and notify the app.
                self._closed.set()
                try:
                    self._on_closed()
                except Exception:  # noqa: BLE001
                    pass

    def feed(self, data: bytes) -> None:
        """Write the app's RFB-client bytes into the pipe. Silent if it is gone."""
        if self._closed.is_set():
            return
        stdin = self._proc.stdin
        if stdin is None:
            return
        try:
            with self._write_lock:
                stdin.write(data)
                stdin.flush()
        except (BrokenPipeError, ValueError, OSError):
            # The far end closed mid-write; the reader will report the close.
            pass

    def close(self) -> None:
        """Tear the pipe down. Idempotent."""
        self._closed.set()
        proc = self._proc
        try:
            if proc.stdin is not None:
                proc.stdin.close()
        except (OSError, ValueError):
            pass
        try:
            proc.terminate()
            proc.wait(timeout=2)
        except (subprocess.TimeoutExpired, OSError, ValueError):
            try:
                proc.kill()
            except OSError:
                pass


class _Stopwatch:
    """Milliseconds per step of one code path, for a single log line.

    Small on purpose: "where do the seconds go" is a question that has to be
    answerable on the user's own machine, from the executor log, without a
    profiler and without a rebuild.
    """

    def __init__(self) -> None:
        self._t0 = time.monotonic()
        self._last = self._t0
        self._marks: list[tuple[str, float]] = []

    def mark(self, label: str) -> None:
        now = time.monotonic()
        self._marks.append((label, (now - self._last) * 1000.0))
        self._last = now

    def report(self) -> str:
        parts = [f"{label} {ms:.0f}ms" for label, ms in self._marks]
        parts.append(f"total {(self._last - self._t0) * 1000.0:.0f}ms")
        return ", ".join(parts)


def _pid1_start(stat: str) -> str | None:
    """The start time of PID 1 from a ``/proc/1/stat`` line, or ``None``.

    Field 22 (``starttime``, clock ticks after boot). Read after the closing
    parenthesis of the command name, which may itself hold spaces. A restart of
    the container gives a new PID 1 and so a new value.
    """
    try:
        value = stat.rsplit(")", 1)[1].split()[19]
    except (IndexError, AttributeError):
        return None
    return value if value.isdecimal() else None


def _script_window_count(stdout: bytes | None) -> int | None:
    """The ``WINDOWS=<n>`` line ``agents-vnc-up`` prints, or ``None``.

    The fallback for a box the executor cannot count on itself. ``-1`` is the
    script's own "could not tell" and is passed through as the number it is, so
    the caller can keep treating a negative count as unknown.
    """
    try:
        for line in (stdout or b"").decode("utf-8", "replace").splitlines():
            if line.startswith("WINDOWS="):
                return int(line[len("WINDOWS=") :].strip())
    except (AttributeError, ValueError):
        return None
    return None


def is_agent_session_key(session_key: str) -> bool:
    """Whether ``session_key`` is an agent's own thread: the app's agent id,
    ``local:<name>:<n>:<random>`` or ``host:<device id>`` (docs/WIRE_CONTRACT.md,
    "Agent names"). Room members, children and the bare ``default`` are not."""
    if not isinstance(session_key, str):
        return False
    head, sep, rest = session_key.partition(":")
    return bool(sep and rest) and head in ("local", "host")


def _as_agent_list(rows: Any) -> dict[str, Any]:
    """The host hook's answer as one ``agent_list`` payload: a full dict
    (with ``deleted``) passes through, a bare list of names is wrapped."""
    if isinstance(rows, dict) and rows.get("type") == "agent_list":
        agents = rows.get("agents")
        deleted = rows.get("deleted")
        return agent_list_payload(
            agents if isinstance(agents, list) else [],
            deleted if isinstance(deleted, list) else None,
        )
    return agent_list_payload(rows if isinstance(rows, list) else [])


class _AgentMessage:
    """The ``send_message`` backend of one run (CHAT-79): a ``message`` frame
    on the run's own stream, stored as an event row first so a replay shows
    it as its own bubble (docs/WIRE_CONTRACT.md, "send_message")."""

    def __init__(self, executor: "Executor", request_id: str, session_key: str, run_id: str) -> None:
        self._executor = executor
        self._request_id = request_id
        self._session_key = session_key
        self._run_id = run_id

    def send(self, text: str) -> dict:
        payload = {
            "type": "message",
            "text": self._executor._scrub_text(text),
            "session_key": self._session_key,
            "run_id": self._run_id,
            "sent_at": time.time(),
        }
        try:
            self._executor._emit_persisted(self._request_id, self._session_key, payload)
        except Exception as exc:  # noqa: BLE001 — the run goes on either way
            return {"ok": False, "error": f"could not send: {type(exc).__name__}"}
        return {"ok": True}


class _AgentReaction:
    """The ``react`` backend of one run (CHAT-288, docs/REACTIONS.md): a
    ``reaction`` frame on the run's own stream, stored as an event row so a
    replay puts the emoji on the user's message again."""

    def __init__(self, executor: "Executor", request_id: str, session_key: str, run_id: str) -> None:
        self._executor = executor
        self._request_id = request_id
        self._session_key = session_key
        self._run_id = run_id

    def react(self, emoji: str) -> dict:
        payload = {
            "type": "reaction",
            "emoji": emoji,
            "target": "user",
            "session_key": self._session_key,
            "run_id": self._run_id,
            "sent_at": time.time(),
        }
        try:
            self._executor._emit_persisted(self._request_id, self._session_key, payload)
        except Exception as exc:  # noqa: BLE001 — the run goes on either way
            return {"ok": False, "error": f"could not send: {type(exc).__name__}"}
        return {"ok": True}


class _AgentNaming:
    """The ``rename_self`` backend of one agent (chuk_agents_runtime.agent_naming)."""

    def __init__(self, executor: "Executor", session_key: str) -> None:
        self._executor = executor
        self._session_key = session_key

    def current_name(self) -> str | None:
        hook = self._executor._agent_name_for
        if hook is None:
            return None
        try:
            name = hook(self._session_key)
        except Exception:  # noqa: BLE001 — a name never breaks a run
            return None
        return str(name) if name else None

    def rename(self, name: str) -> dict:
        return self._executor._apply_self_rename(self._session_key, name)


class _SidekickCreator:
    """The ``create_sidekicks`` backend of one run (CHAT-303): one approval
    card for the whole batch, then the agents through the host's name hook
    (docs/WIRE_CONTRACT.md, "Create sidekicks")."""

    def __init__(self, executor: "Executor", request_id: str, kill: KillSwitch, session_key: str) -> None:
        self._executor = executor
        self._request_id = request_id
        self._kill = kill
        self._session_key = session_key

    def create(self, sidekicks: list[dict[str, str]], reason: str) -> dict:
        return self._executor._create_sidekicks(
            self._request_id, self._kill, self._session_key, sidekicks, reason
        )


class _AgentAppearance:
    """The ``set_appearance`` backend of one agent (CHAT-303,
    chuk_agents_runtime.agent_appearance): bound to the run's own agent id,
    so a model can only ever change its own look."""

    def __init__(self, executor: "Executor", session_key: str) -> None:
        self._executor = executor
        self._session_key = session_key

    def resolve(self, path: str) -> Path | None:
        return self._executor._workspace_file(self._session_key, path)

    def apply(self, *, round: bool | None, picture: Any, clear_picture: bool) -> dict:
        return self._executor._push_appearance(
            self._session_key, round=round, picture=picture, clear_picture=clear_picture
        )


#: The ``template.id`` a sidekick's persona is seeded under (the host's log
#: line and the soul.md marker; ``coworker_templates``).
SIDEKICK_TEMPLATE_ID = "sidekick"
#: Names the card title spells out before "and N more".
SIDEKICK_SUMMARY_NAMES = 5


def sidekick_summary(sidekicks: list[dict[str, str]]) -> str:
    """The card's one line: "Create 5 sidekicks: QA, Concept Art, ..."."""
    names = [str(s.get("name") or "") for s in sidekicks if s.get("name")]
    count = len(sidekicks)
    head = "Create 1 sidekick" if count == 1 else f"Create {count} sidekicks"
    shown = ", ".join(names[:SIDEKICK_SUMMARY_NAMES])
    more = len(names) - SIDEKICK_SUMMARY_NAMES
    if more > 0:
        shown += f" and {more} more"
    return f"{head}: {shown}" if shown else head


def mint_agent_id(name: str, index: int) -> str:
    """A new agent id in the app's own shape (``local:<name>:<n>:<random>``,
    ``AgentRosterSource.addAgent``), so the app treats it like one it made."""
    return f"local:{name.strip()}:{index}:{secrets.randbelow(1 << 30)}"


class Executor:
    """One executor bound to one transport endpoint and one sandbox.

    The sandbox environment and db file persist for the executor's life, so
    successive tasks resume the same session and share the same workspace. Each
    task builds a fresh loop (fresh model + registry) over that shared state.
    """

    def __init__(
        self,
        *,
        name: str,
        endpoint,  # LoopbackEndpoint (send + recv)
        opener: AgentsFrameOpener,
        sealer: AgentsFrameSealer,
        environment: BaseEnvironment,
        environment_factory: Callable[[str], BaseEnvironment] | None = None,
        db_path: str,
        model_factory: ModelFactory,
        model_select: ModelSelect | None = None,
        system_prompt: str | None = None,
        workspace: str | None = None,
        media_mount: WorkspaceMount | None = None,
        max_iterations: int = 50,
        poll_interval: float = 0.1,
        estop_path: str | None = None,
        subagent_sandbox: str | None = None,
        subagent_sandbox_options: dict | None = None,
        subagent_limits: SubagentLimits | None = None,
        on_room_frame: Callable[[dict], None] | None = None,
        account_token_provider: Callable[[], str | None] | None = None,
        account_session_provider: Callable[[], Any] | None = None,
        browser_mcp: bool = False,
        local_browser_mcp: dict | None = None,
        on_run_finished: Callable[[dict], None] | None = None,
        on_approval_pending: Callable[[dict], None] | None = None,
        on_account_frame: Callable[[dict], None] | None = None,
        on_run_ack: Callable[[dict], None] | None = None,
        on_upstream_status: Callable[[dict], None] | None = None,
        run_max_seconds: float | None = None,
        heartbeat_seconds: float | None = None,
        takeover_url_source: Callable[[str], str | None] | None = None,
        secrets: SecretsVault | None = None,
        on_secret_request_pending: Callable[[dict], None] | None = None,
        automations=None,
        on_automation_frame: Callable[[dict], dict | None] | None = None,
        job_frame_sender: Callable[[dict], Any] | None = None,
        skills_seed_root: str | None = None,
        on_agent_frame: Callable[[dict], list | None] | None = None,
        calls=None,
        on_call_frame: Callable[[dict], Any] | None = None,
        agent_mail=None,
        action_approvals=None,
        approvals_unattended: bool = False,
        price_book=None,
        budget=None,
        dashboard=None,
        agent_name_for: Callable[[str], str] | None = None,
        room_handoff_for: Callable[[str], Any] | None = None,
        peer_tools_for: Callable[[str], Any] | None = None,
        on_host_peer_frame: Callable[[dict], dict | None] | None = None,
    ) -> None:
        self._name = name
        # Agents on the user's other computers (CHAT-177): the host answers,
        # per session key, the backend of ``share_file`` / ``fetch_file`` /
        # ``send_file_to_agent`` / ``ask_agent``, or ``None`` (no peers).
        self._peer_tools_for = peer_tools_for
        # The app's ``host_peer_*`` frames (CHAT-177), answered by the host
        # with one ``host_peer_list``. ``None`` -> those frames are unknown.
        self._on_host_peer_frame = on_host_peer_frame
        # A group lead's ``hand_off_tasks`` (§16.1, lead mode): the host's
        # room pool answers, per session key, the running exchange's backend
        # while this agent leads one, else ``None``.
        self._room_handoff_for = room_handoff_for
        self._endpoint = endpoint
        self._opener = opener
        self._sealer = sealer
        self._environment = environment
        self._env_shim = SandboxEnvironment(environment)
        # One sandbox per agent (§6, bead cowork-jo2). A ``session_key`` IS an
        # agent id on the app side, so every session that is not this executor's
        # own agent gets its OWN environment from the factory — its own
        # container and its own workspace. Without the factory (tests, the
        # single-agent path) every session shares ``environment``, which is the
        # old behaviour.
        self._environment_factory = environment_factory
        self._session_envs: dict[str, BaseEnvironment] = {}
        self._session_shims: dict[str, SandboxEnvironment] = {}
        # What each session's last run really ran on (docs/WIRE_CONTRACT.md,
        # "Agent status"). Recorded from the client the executor built, so a
        # status frame never has to build one of its own to have an answer.
        self._model_identities: dict[str, dict[str, Any]] = {}
        # Re-entrant: ``_shim_for`` holds it while it asks ``_environment_for``
        # for the same session's box.
        self._env_lock = threading.RLock()
        self._db_path = db_path
        self._model_factory = model_factory
        # Per-task model selection (§ model picker). ``None`` in the offline/mock
        # path, so a task that names a model there still runs on the injected
        # factory and never builds a backend client — no credits are spent.
        self._model_select = model_select
        self._system_prompt = system_prompt
        self._workspace = workspace
        # The host directory the sandbox workspace really is, for the host-side
        # ffmpeg passthrough (§9). Left unset, the media tools are not registered
        # and cost nothing in the prompt.
        self._media_mount = media_mount
        self._max_iterations = max_iterations
        self._poll = poll_interval
        # The file-sentinel half of the kill switch (§7.1). Every task's switch is
        # built with it, so one ``touch`` stops the run and its whole subagent
        # tree with no app and no network involved.
        self._estop_path = estop_path
        # Subagents (§7.6) are opt-in per executor, because a child is a second
        # sandbox and a second model stream — a cost the operator says yes to.
        # ``subagent_sandbox`` is the *kind* ("local" / "docker"), and each child
        # is built through the sandbox factory with its own task id, so with
        # docker one subagent is one container (§6).
        self._subagent_sandbox = subagent_sandbox
        self._subagent_sandbox_options = dict(subagent_sandbox_options or {})
        self._subagent_limits = subagent_limits
        # Group-room frames (§16.1) are not this agent's own work: they carry no
        # prompt for the loop, and their responses are the host's to stream (the
        # room drives several agents, not just this one). So the executor opens
        # and validates them like any frame — default deny still applies — then
        # hands the decoded payload up to the host, which routes it to the
        # RoomService. None means rooms are not enabled on this host.
        self._on_room_frame = on_room_frame
        # The account bearer for ``appSession`` MCP connectors (§10). A callable,
        # not a fixed string, so a token refreshed on the SupabaseSession carries
        # to the next task. ``None`` -> appSession connectors get no bearer and
        # simply fail to authenticate (never a crash). ``oauth`` connectors do
        # not need this: their device token is forwarded in the frame.
        self._account_token_provider = account_token_provider
        self._account_session_provider = account_session_provider
        # Give every task the Playwright MCP (§9.1) when the sandbox is the
        # browser image: the agent drives a headed Chromium the user can watch
        # over VNC. Off on the browser-free base image, where the launcher script
        # does not exist. The server runs INSIDE the container (the runtime is
        # host-side), reached over `docker exec` stdio — see `_browser_mcp_entry`.
        self._browser_mcp = browser_mcp
        # A host with no container (the local sandbox, every Cloud Computer
        # box) runs the Playwright MCP on its own machine instead, headless
        # (CHAT-278, ``chuk_agents_host.local_browser``). Used only when the
        # sandbox browser above is off; same server name, same tool names.
        self._local_browser_mcp = dict(local_browser_mcp) if local_browser_mcp else None
        # Its known tool list (CHAT-265): offered from the tool cache before
        # the server has answered, so a run never waits ~4 s for node to
        # start. Taken out of the entry: it is not part of the server config.
        seed = self._local_browser_mcp.pop("seed_tools", None) if self._local_browser_mcp else None
        self._local_browser_seed: list[dict] = [
            t for t in (seed or []) if isinstance(t, dict) and isinstance(t.get("name"), str)
        ]
        # Run-ownership hooks (docs/WIRE_CONTRACT.md). A run belongs to this
        # process, not to a socket. The host uses these to notify the user when
        # a run ends with no app attached, to react to a pending approval, to
        # re-provision tokens when a second account frame arrives mid-session,
        # and to learn that the app saw a live ``done``. All optional; a raising
        # hook is swallowed so a notifier can never take a run down.
        self._on_run_finished = on_run_finished
        # In-process observers of every outbound event (CHAT-184 gateways):
        # ``fn(payload)`` with the plaintext, scrubbed payload. Added and
        # removed with :meth:`add_event_listener`.
        self._event_listeners: list[Callable[[dict], None]] = []
        self._on_approval_pending = on_approval_pending
        self._on_account_frame = on_account_frame
        self._on_run_ack = on_run_ack
        # Incident 2026-12-25: a run parked because the AI service is paused,
        # and the first answer after it (``{"state": "paused" | "resumed",
        # "run_id", "session_key", "origin", ...}``). The host tells the user
        # once per incident.
        self._on_upstream_status = on_upstream_status
        # Guards ``_Run.holds_slot`` / ``slot_parked`` (a parked run gives its
        # parallel slot back while it waits).
        self._slot_lock = threading.Lock()
        # The wall-clock guard (Bead cowork-qxa); ``None`` = the module default.
        self._run_max_seconds = RUN_MAX_SECONDS if run_max_seconds is None else float(run_max_seconds)
        # The run heartbeat (``protocol.heartbeat_payload``); ``None`` = the
        # module default, ``0`` = off.
        self._heartbeat_seconds = (
            HEARTBEAT_SECONDS if heartbeat_seconds is None else float(heartbeat_seconds)
        )
        # The live heartbeat of every accepted run, by relay request id. Armed
        # at accept (``_enqueue_run``), stopped by the run's terminal.
        self._beats: dict[str, _Heartbeat] = {}
        self._beats_lock = threading.Lock()
        # Where a waiting browser takeover reads the page URL from, to close
        # itself when the sign-in page is gone (docs/WIRE_CONTRACT.md,
        # "Browser takeover"). ``None`` = the session's Playwright MCP server.
        self._takeover_url_source = takeover_url_source
        # The user's secret set (docs/WIRE_CONTRACT.md, "Secrets"), owned by
        # the host and shared by every task: ``run_command`` / ``python`` get
        # the values as child environment, the model gets ``set`` / ``missing``,
        # and the vault's scrubber masks every value in every frame sealed
        # below (``_seal_b64_parts``). ``None`` -> no secrets tools, no masking.
        self._secrets = secrets
        self._secret_scrubber = secrets.scrubber() if secrets is not None else None
        # In-flight ``secret_request``s, by their own request id. The worker
        # (inside the tool) registers one and blocks; the serve thread resolves
        # it when the app's ``secrets`` frame lands.
        self._secret_requests: dict[str, _PendingSecretRequest] = {}
        self._secret_requests_lock = threading.Lock()
        # Like ``on_approval_pending``: a run is blocked on the user and no app
        # may be attached to show the dialog.
        self._on_secret_request_pending = on_secret_request_pending
        # Automations (docs/WIRE_CONTRACT.md, "Automations"): the host's manager
        # (``bound(session_key)`` gives a task its session-scoped tools) and the
        # hook that answers the app's ``automation_control`` / ``automation_list``
        # frames. ``None`` -> no automation tools, those frames are unknown.
        self._automations = automations
        self._on_automation_frame = on_automation_frame
        # Agent names (docs/WIRE_CONTRACT.md, "Agent names"): the host
        # keeps the names the user chose in the app. The hook takes an
        # ``agent_create`` / ``agent_rename`` / ``agent_list`` payload and
        # returns the current list (each answered with one ``agent_list``).
        # ``None`` -> those frames are unknown.
        self._on_agent_frame = on_agent_frame
        # Per-action approvals (docs/WIRE_CONTRACT.md, "Per-action
        # approvals"): the host's store of each agent's approval policy.
        # ``policy_for(session_key)`` reads it, ``remember(session_key,
        # action_class, scope, site)`` stores a lasting decision. ``None``
        # (the tests): only here.now in ``ask`` mode asks.
        self._action_approvals = action_approvals
        # ``True`` when nobody watches this executor's controller (a room
        # member, GitHub #35): a class in ``ask`` is refused at once
        # ("unattended") instead of waiting on a card no one can answer.
        self._approvals_unattended = bool(approvals_unattended)
        # Cost per run and weekly budget (docs/WIRE_CONTRACT.md, "Cost per run
        # and weekly budget"): ``price_book`` prices the usage
        # (chuk_agents_runtime.cost.PriceBook, or a zero-argument callable that
        # returns the current one); ``budget`` is the host's per-agent
        # budget (``agent_key`` / ``budget_weekly`` / ``first_notice`` /
        # ``notify``). Either ``None``: no price, no budget.
        self._price_book = price_book
        self._budget = budget
        # The agent calls the user (docs/WIRE_CONTRACT.md, "The agent calls
        # the user"): the host's call service (``bound(session_key)`` gives a
        # task ``call_user`` / ``call_status``) and the hook that takes the
        # app's ``voice_call_state`` frame. ``None`` -> no call tools, and the
        # frame is unknown.
        self._calls = calls
        self._on_call_frame = on_call_frame
        # The user's Home dashboard (docs/DASHBOARD.md): ONE store per host.
        # The host hands in its own and pushes ``dashboard_state`` itself
        # after every change. Without one (the tests, a bare executor) the
        # executor keeps the store in its own state database and pushes on its
        # own ordered path. ``agent_name_for`` names the agent of a session,
        # stamped as ``by`` on the widgets its tool changes.
        self._agent_name_for = agent_name_for
        self._dashboard_owned = dashboard is None
        if dashboard is None and db_path and db_path != ":memory:":
            from chuk_agents_runtime.dashboard import DashboardStore

            dashboard = DashboardStore(db_path)
            dashboard.add_listener(self._push_dashboard)
        self._dashboard = dashboard
        # Agent mail (docs/AGENT_MAIL.md §7): the host's mail service.
        # ``client()`` gives the REST client, or ``None`` when the host has no
        # account session or no mailbox; then no mail tool is registered.
        self._agent_mail = agent_mail
        # Skills (docs/WIRE_CONTRACT.md, "Skills"): the app lists and switches
        # the workspace's skills through ``skills_list`` / ``skill_control``.
        # The executor answers both itself from ``<workspace>/skills`` and the
        # ``skill_settings`` table of its own state database (the one
        # ``build_runtime`` reads); ``skills_seed_root`` (the repository's
        # shipped ``skills/``) only decides which rows are "builtin".
        self._skills_seed_root = skills_seed_root
        # Background jobs (docs/WIRE_CONTRACT.md, "Interactive shell and
        # background commands"): the host's trigger tail hands a finished
        # job to ``job_finished``; the router wakes the model — into the
        # running turn, or as a new task of the session. ``job_frame_sender``
        # streams the ``job`` frame when no run of the session is live (the
        # host's own sender to an attached app); ``None`` -> persisted only.
        self._jobs = JobWakeRouter(self, workspace=workspace, send_host=job_frame_sender)
        # The frame codec is per app session: a reconnecting app mints a fresh
        # sealer (its seq guard restarts), so the host hands us a fresh opener /
        # sealer pair through ``rebind_codec`` while the run registry, the
        # sandbox and the MCP managers stay untouched. Guarded because the serve
        # thread reads it while the party thread swaps it.
        self._codec_lock = threading.RLock()
        # Replay and a live run's stream are mutually exclusive (see
        # ``_handle_replay``). Re-entrant: a replay emits through ``_event``.
        self._emit_lock = threading.RLock()
        # Live text coalescing (``STREAM_COALESCE_MS``): the buffers, by relay
        # request id, guarded by ``_emit_lock`` (every send happens under it,
        # so a flush can never overtake or fall behind another frame). The
        # flusher thread starts with the first buffered chunk and sleeps on
        # the condition until the next deadline: no wake-up while idle.
        self._stream_coalesce = _stream_coalesce_seconds()
        self._stream_buffers: dict[str, _StreamBuffer] = {}
        self._stream_cond = threading.Condition(self._emit_lock)
        self._stream_flusher: threading.Thread | None = None
        self._stream_flusher_stop = False
        # MCP managers live per session (§9): one manager owns the transport
        # threads for a session's forwarded servers, is reused across that
        # session's tasks, and is closed on executor stop. Guarded because the
        # worker builds it while ``stop`` closes it.
        self._mcp_managers: dict[str, MCPManager] = {}
        self._mcp_signatures: dict[str, str] = {}
        # Per session: the connectors the app forwarded with the session's last
        # task that carried a list. A run that comes with none (an automation,
        # a mail, the browser panel) uses it, so the browser entry
        # is added to the session's connectors instead of replacing them.
        self._mcp_forwarded: dict[str, list[dict]] = {}
        # The last tool list of every forwarded server, next to the state db
        # (bead chuk_chat-4xc5): a new session's manager offers those tools at
        # once and dials in the background, instead of holding the first model
        # call until every connector answered (~8.5 s with five connectors).
        self._mcp_tool_cache = MCPToolCache(
            os.path.join(os.path.dirname(os.path.abspath(db_path)), MCP_TOOLS_CACHE_FILE)
            if db_path and db_path != ":memory:"
            else None
        )
        # One record per OAuth grant for the whole process: a refresh by one
        # session must not kill the copy of another one. Fastmail rotates the
        # refresh token AND the access token at each refresh, so separate
        # copies per session (and per probe) killed each other.
        if db_path and db_path != ":memory:" and _mcp_grants.GRANTS.path is None:
            _mcp_grants.GRANTS.set_path(
                os.path.join(os.path.dirname(os.path.abspath(db_path)), MCP_GRANTS_FILE)
            )
            _mcp_grants.FORWARDED.set_path(
                os.path.join(os.path.dirname(os.path.abspath(db_path)), MCP_FORWARDED_FILE)
            )
        # Per session, per connector: the refresh token the connector was
        # STARTED with (the device's forward at build time). It is the reference
        # that tells a device re-sign-in (new token ≠ baseline → adopt) apart
        # from a stale device payload after the host rotated the token itself
        # (device token == baseline while the host holds a newer one → keep).
        self._mcp_refresh_baseline: dict[str, dict[str, str | None]] = {}
        # Per session, per connector: EVERY refresh token the device has ever
        # forwarded. A token the device sends that was never seen is a genuine
        # re-sign-in; a token that was seen before is a replay of an old payload
        # and must not roll a newer grant back.
        self._mcp_refresh_seen: dict[str, dict[str, set[str]]] = {}
        # Per session, per connector: the identity the device forwarded (its
        # stable ``id`` plus name/url), echoed back verbatim in the
        # ``mcp_credentials`` back-channel so the app can match its record.
        self._mcp_entry_meta: dict[str, dict[str, dict]] = {}
        # Per session, per connector: a ``mcp_credentials`` frame the app has not
        # acknowledged yet (ack = the device forwards the rotated token back).
        # Re-sent at every task start and replay until then — there is no durable
        # outbox, and a frame sent while the controller was detached is dropped.
        self._mcp_pending_credentials: dict[str, dict[str, dict]] = {}
        # Per session: the request id of the task currently running, so a rotation
        # that happens mid-task can ride the live event stream immediately.
        self._mcp_active_request: dict[str, str] = {}
        self._mcp_lock = threading.Lock()
        # One sandbox browser server per box (container), shared by every
        # session of the agent that runs there, started on first use
        # (bead chuk_chat-wrdv, :mod:`chuk_agents_executor.box_browser`).
        # Each session's manager holds the box's object in place of its own
        # connection. Guarded by ``_mcp_lock``.
        self._box_browsers: dict[str, BoxBrowser] = {}
        #: The sandbox behind each box name an entry was built with, so the
        #: box browser can bring that container up on first use.
        self._box_envs: dict[str, BaseEnvironment] = {}

        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._worker: threading.Thread | None = None
        self._rx = b""

        # Accepted-but-not-finished tasks, by relay request id. Guarded because
        # the serve thread writes it (accept, stop) while the worker clears it.
        self._runs: dict[str, _Run] = {}
        self._runs_lock = threading.Lock()
        # Research #106: (session key, task id) of prompts this executor
        # refused before it admitted them (an attachment it did not have). A
        # resend of such an id is NOT a duplicate; the host party asks here.
        self._refused_tasks: set[tuple[str, str]] = set()
        # ``None`` in the queue only wakes the worker (``stop``).
        self._queue: "queue.Queue[_Run | None]" = queue.Queue()
        # CHAT-80: one worker per agent (session key), not one for the whole
        # executor. Runs of one agent stay in order; two agents run at once,
        # up to ``_max_parallel``. ``_lane_current`` is the run each lane
        # works on now (what a new message is steered into).
        self._lanes: dict[str, "queue.Queue[_Run]"] = {}
        self._lane_current: dict[str, _Run] = {}
        self._lanes_lock = threading.Lock()
        self._max_parallel = max(1, _env_int("AGENTS_MAX_PARALLEL_RUNS", 4))
        self._parallel = threading.BoundedSemaphore(self._max_parallel)
        # Steering: guards ``_Run.steers`` / ``steer_closed`` / ``steer_mid``
        # between the serve thread (a new message) and the lane (run start,
        # run end).
        self._steer_lock = threading.Lock()

        # In-flight here.now publish approvals, by approval id. The worker thread
        # (inside the publish tool) registers one and blocks on its event; the
        # serve thread resolves it when the app's ``approval_decision`` lands.
        # Guarded because the two threads touch it.
        self._approvals: dict[str, _PendingApproval] = {}
        self._approvals_lock = threading.Lock()
        # docs/WIRE_CONTRACT.md, "Goal mode": the driver owns the
        # process-local armed set. A new process arms nothing.
        self._goal_driver = GoalDriver(self, db_path)
        self._goal_max_rounds = default_max_rounds()
        # docs/WIRE_CONTRACT.md, "Questions to the user": open questions by
        # call id, and the ones that ran out and may still be answered.
        self._questions: dict[str, _PendingQuestion] = {}
        self._questions_lock = threading.Lock()

        # The live browser view (§9.1), at most one per executor (one agent, one
        # sandbox Chromium). Set on `browser_start`, fed by `browser_data`, torn
        # down on `browser_stop`, on the pipe dying, and on executor stop. Guarded
        # because it is touched from the serve thread and the pump's close hook.
        self._vnc: _VncBridge | None = None
        self._vnc_stream_id: str = ""
        self._vnc_framer: _RfbClientFramer | None = None
        # Bumped by every browser_start / browser_stop / executor stop. A start
        # runs OFF the serve thread (agents-vnc-up can take seconds and must not
        # stall `stop` and every other frame behind it); when it finally has a
        # bridge it only registers it if no newer start/stop happened meanwhile.
        self._vnc_generation = 0
        self._vnc_lock = threading.Lock()
        self._inspection_lock = threading.Lock()
        #: What a dropped pipe needs to dial back in: ``(prefix, container,
        #: request_id, session_key)`` of the live view, or None when no view is
        #: meant to be running. A mobile link drops; the view must come back by
        #: itself instead of staying dead until the user closes the page
        #: (bead cowork-c0zd). Written under ``_vnc_lock`` next to ``_vnc``.
        self._vnc_route: tuple[list[str], str, str, str | None] | None = None
        # Whether the agent has a browser window right now (Bead cowork-vzm):
        # derived from its Playwright tool calls and from what agents-vnc-up
        # counts on the display. Pushed to the app as `browser_view`
        # opened/closed on every change and carried in every `run_state`, so the
        # app shows its browser button only while there is something to see.
        self._browser_open = False
        self._browser_last_session: str | None = None
        #: ``{container: (checked_at, present)}`` of the last window probes.
        #: Per box, because one executor can watch several sandboxes and a
        #: single slot would answer for the wrong one.
        self._browser_window_probe: dict[str, tuple[float, bool]] = {}

    @property
    def name(self) -> str:
        return self._name

    # -- lifecycle -------------------------------------------------------
    def start(self) -> None:
        """Spawn the serve loop and the task worker as background daemon threads."""
        if self._thread is not None and self._thread.is_alive():
            return
        self._stop.clear()
        self._prepare_state_file()
        self._start_worker()
        self._thread = threading.Thread(
            target=self._serve, name=f"executor-{self._name}", daemon=True
        )
        self._thread.start()
        # Jobs that ended while no executor was up (a host restart) are woken
        # now, as new tasks of their sessions. Guarded: a sweep must never keep
        # the executor from starting.
        try:
            swept = self._jobs.sweep()
            if swept:
                logger.info("woke %d background job(s) that ended while the host was down", swept)
        except Exception as exc:  # noqa: BLE001
            logger.info("job sweep failed: %s", type(exc).__name__)

    def _prepare_state_file(self) -> None:
        """Create or migrate the state file now, not on the first task.

        Opening a store runs the schema script, the additive ``runs`` column
        migrations and the search-index backfill, and a new file is switched to
        WAL, which costs several fsyncs. Paid lazily, all of that landed on the
        serve thread inside the first task frame, so on a busy disk the first
        question after a start sat there for seconds before it became a run.
        A failure here is not fatal: every later open retries the same steps.
        """
        if not self._db_path:
            return
        try:
            StateStore(self._db_path).close()
        except Exception as exc:  # noqa: BLE001 — never keep the executor from starting
            logger.info("state file not prepared at start: %s", type(exc).__name__)

    def stop(self, *, join_timeout: float = 5.0) -> None:
        """Signal both loops, join them, and release the sandbox.

        Interrupts every live run first: a task in flight would otherwise hold the
        worker for as long as the model and its commands want, and the join would
        expire while a run kept writing to a channel nobody reads.
        """
        self._stop.set()
        # A live browser view holds a `docker exec` pipe; drop it before the
        # container is released so no socat outlives the executor. Bump the
        # generation too, so a browser_start still bringing x11vnc up on its
        # own thread never registers a bridge into a stopped executor.
        with self._vnc_lock:
            self._vnc_generation += 1
        self._vnc_teardown(reason="stopped", notify=False)
        # The sandbox goes with us; the next replay's run_state says so.
        self._browser_open = False
        self._browser_last_session = None
        for run in self._live_runs():
            run.kill.interrupt()
        # The serve and task threads block until there is work (CHAT-249):
        # wake both so the joins below return at once.
        self._queue.put(None)
        wake = getattr(self._endpoint, "wake", None)
        if callable(wake):
            try:
                wake()
            except Exception:  # noqa: BLE001 — the join timeout still bounds it
                pass
        serve, worker = self._thread, self._worker
        self._thread = self._worker = None
        for thread in (serve, worker):
            if thread is not None:
                thread.join(join_timeout)
        # A run that had started unwinds on its lane thread, which is not
        # joined above: give it the same time to send its own ``done``
        # (``host_shutdown``, research #116) before it is called never-run.
        deadline = time.monotonic() + join_timeout
        while time.monotonic() < deadline and any(
            run.dequeued_at for run in self._live_runs()
        ):
            time.sleep(0.02)
        # A run that already sent its terminal still releases its sandbox
        # lease on the lane (``_execute_run`` returns after the ``done``).
        # The stop used to take at least one 0.1 s poll, which hid that
        # tail; now that it returns at once, wait for it (CHAT-249).
        while time.monotonic() < deadline:
            with self._lanes_lock:
                busy = bool(self._lane_current)
            if not busy:
                break
            time.sleep(0.01)
        # Anything still registered never ran: say so instead of leaving the
        # controller waiting for a terminal that will never come.
        for run in self._live_runs():
            self._forget(run.request_id)
            self._terminal(
                run.request_id,
                _run_error(run, "executor stopped before the task ran"),
            )
        # Every terminal above sent its run's last text; the flusher can go.
        self._stop_stream_flusher()
        # Per-session MCP managers own transport threads (and stdio subprocesses);
        # close them so nothing outlives the executor.
        self._close_mcp_managers()
        # Drain idle model sockets retained across tasks. Active leases are
        # closed, rather than recached, when their interrupted tasks unwind.
        for factory in (self._model_factory, self._model_select):
            close = getattr(factory, "close", None)
            if callable(close):
                try:
                    close()
                except Exception:  # noqa: BLE001 — teardown must not mask stop
                    pass
        # The per-workspace mem0 handles are cached for the life of the process
        # (memory.py) so a second task can reopen the same embedded Qdrant. Close
        # and forget them here, or the storage lock outlives the executor that
        # owned the workspace and the next start hits "already accessed".
        try:
            close_cached_memories()
        except Exception:  # noqa: BLE001 — teardown must not mask the stop
            pass
        for env in self._session_environments():
            try:
                env.cleanup()
            except Exception:  # noqa: BLE001 — one bad box must not block the rest
                pass

    def serve_forever(self) -> None:
        """Run the serve loop on the calling thread (for a subprocess entry
        point). Prefer :meth:`start` for in-process use."""
        self._stop.clear()
        self._start_worker()
        self._serve()

    def _start_worker(self) -> None:
        if self._worker is not None and self._worker.is_alive():
            return
        self._worker = threading.Thread(
            target=self._work, name=f"executor-{self._name}-task", daemon=True
        )
        self._worker.start()

    def rebind_codec(
        self, opener: AgentsFrameOpener, sealer: AgentsFrameSealer
    ) -> None:
        """Swap the frame codec for a new app session (docs/WIRE_CONTRACT.md).

        The app mints a fresh sealer per socket, so after a reconnect the old
        opener would reject every frame on its seq guard. Only the codec
        changes: queued and running tasks, the sandbox and the per-session MCP
        managers all stay as they are — that is what lets a run outlive the
        socket it was started from.
        """
        with self._codec_lock:
            self._opener = opener
            self._sealer = sealer

    # -- serve loop ------------------------------------------------------
    def _serve(self) -> None:
        """Read the host's envelopes for as long as this executor lives.

        Every iteration is guarded. This thread is the only way a task reaches
        the executor, and it is never restarted: before the guard, one
        unparseable line or one unexpected exception ended it for good and every
        later frame the user sent was ignored in perfect silence — a whole
        session of messages that arrive and become nothing. A bad line is worth
        a log line, never the pipe.
        """
        while not self._stop.is_set():
            try:
                self._serve_once()
            except Exception as exc:  # noqa: BLE001 - the reader must not die
                logger.warning(
                    "executor serve loop recovered from %s: %s",
                    type(exc).__name__,
                    exc,
                )

    def _serve_once(self) -> None:
        # Blocks until a frame comes (or ``stop`` wakes it): no idle polling
        # on an endpoint that can be woken (CHAT-249).
        wakeable = callable(getattr(self._endpoint, "wake", None))
        data = self._endpoint.recv(timeout=IDLE_WAIT_S if wakeable else self._poll)
        if not data:
            return
        self._rx += data
        try:
            frames, self._rx = decode_frames(self._rx)
        except Exception as exc:  # noqa: BLE001 - one bad line, not the pipe
            # The buffer is poisoned: the same bytes would fail on every later
            # read, so the reader would go deaf for the rest of the session.
            logger.warning("dropping an unparseable read buffer: %s", exc)
            self._rx = b""
            return
        for frame in frames:
            if (
                frame.get("type") == "request"
                and frame.get("method") in INBOUND_METHODS
            ):
                self._handle_frame(frame)
            else:
                # Nothing reaches this loop by accident: the host wraps every
                # app frame in a ``run_task`` request. An envelope that lands
                # here and is skipped is a frame the user sent and will never
                # get an answer to, so it says so.
                logger.warning(
                    "envelope ignored request=%s type=%r method=%r",
                    frame.get("requestId"),
                    frame.get("type"),
                    frame.get("method"),
                )

    def _work(self) -> None:
        """Hand accepted tasks to their agent's lane (CHAT-80).

        One lane (worker thread) per session key: the runs of one agent stay
        in order, because they share its sandbox and its thread. Different
        agents run at once, up to ``AGENTS_MAX_PARALLEL_RUNS``. A message the
        user types while the agent works never gets here: it is steered into
        the running run (:meth:`_steer_target`).
        """
        while not self._stop.is_set():
            try:
                run = self._queue.get(timeout=IDLE_WAIT_S)
            except queue.Empty:
                continue
            if run is None:  # ``stop`` woke us
                continue
            with self._lanes_lock:
                lane = self._lanes.get(run.session_key)
                fresh = lane is None
                if fresh:
                    lane = self._lanes[run.session_key] = queue.Queue()
                lane.put(run)
            if fresh:
                threading.Thread(
                    target=self._lane_loop,
                    args=(run.session_key, lane),
                    name=f"executor-{self._name}-lane",
                    daemon=True,
                ).start()

    def _lane_loop(self, session_key: str, lane: "queue.Queue[_Run]") -> None:
        """The runs of one agent, one after the other. Ends after a quiet
        minute; the next task starts a new lane."""
        while not self._stop.is_set():
            try:
                run = lane.get(timeout=max(self._poll, 60.0))
            except queue.Empty:
                with self._lanes_lock:
                    if lane.empty() and self._lanes.get(session_key) is lane:
                        self._lanes.pop(session_key, None)
                        return
                continue
            self._parallel.acquire()
            with self._slot_lock:
                run.holds_slot, run.slot_parked = True, False
            try:
                with self._lanes_lock:
                    self._lane_current[session_key] = run
                try:
                    self._execute_run(run)
                finally:
                    with self._lanes_lock:
                        if self._lane_current.get(session_key) is run:
                            self._lane_current.pop(session_key, None)
                    # The messages steered into this run end with it, or
                    # (too late for its last model request) run next.
                    self._settle_steers(run, lane)
            finally:
                self._drop_slot(run)

    # -- parallel slots of parked runs (incident 2026-12-25) ---------------
    def _drop_slot(self, run: _Run) -> None:
        """The run ended: give its slot back, unless a parked wait already did."""
        with self._slot_lock:
            held = run.holds_slot and not run.slot_parked
            run.holds_slot = run.slot_parked = False
        if held:
            self._parallel.release()

    def _park_slot(self, run: _Run) -> None:
        """A parked run waits on a paused upstream: free its slot meanwhile,
        so an agent whose model still answers is not queued behind it."""
        with self._slot_lock:
            if not run.holds_slot or run.slot_parked:
                return
            run.slot_parked = True
        self._parallel.release()

    def _unpark_slot(self, run: _Run) -> None:
        """The parked run tries again: take a slot first (it may wait behind
        other runs, as any run does). A Stop while it waits ends the wait; the
        run then ends without a slot."""
        with self._slot_lock:
            if not run.slot_parked:
                return
        while not self._parallel.acquire(timeout=0.5):
            if run.kill.interrupted() or self._stop.is_set():
                with self._slot_lock:
                    run.holds_slot = run.slot_parked = False
                return
        with self._slot_lock:
            run.slot_parked = False

    def _on_model_retry(self, run: _Run, request_id: str, info: dict | None) -> None:
        """The loop's retry observer (CHAT-31). The beat says when the next
        attempt comes; a parked wait (``info["paused"]``) also frees the run's
        slot and stops its wall clock, and both come back with the attempt."""
        paused = isinstance(info, dict) and bool(info.get("paused"))
        if paused:
            if run.parked_since is None:
                run.parked_since = time.monotonic()
        elif run.parked_since is not None:
            run.parked_total += max(0.0, time.monotonic() - run.parked_since)
            run.parked_since = None
        self._set_retry(request_id, info)
        if paused:
            self._park_slot(run)
        elif info is None:
            self._unpark_slot(run)

    def _on_upstream(self, run: _Run, state: str, info: dict) -> None:
        """The loop's upstream observer: the run parked (``paused``) or got
        its first answer after the pause (``resumed``). The run row keeps
        ``parked_at`` while it is parked, so a host restart can resume it
        (``host._process_resumes``); the host hook tells the user."""
        if run.run_id and state in ("paused", "resumed"):
            try:
                with closing(StateStore(self._db_path)) as store:
                    store.set_run_parked(run.run_id, time.time() if state == "paused" else None)
            except Exception:  # noqa: BLE001 — a note on the row, never the run
                logger.debug("parked_at not stored run=%s", run.run_id, exc_info=True)
        payload = {
            "state": state,
            "run_id": run.run_id,
            "session_key": run.session_key,
            "origin": run.origin,
            "automation_id": run.automation_id,
        }
        for key in ("reason", "retry_at", "paused_for"):
            if isinstance(info, dict) and info.get(key) is not None:
                payload[key] = info[key]
        self._call_hook(self._on_upstream_status, payload)

    def _execute_run(self, run: _Run) -> None:
        """One run, start to terminal. Never raises."""
        # Off the queue: the run builds its context from here on.
        run.dequeued_at = time.time()
        self._set_phase(run.request_id, PHASE_PREPARING)
        # The run's sandbox lease (docs/WIRE_CONTRACT.md, "Agent
        # permissions"): the policy is snapshot here, and the box cannot
        # change under this run — not even for a room turn that shares it.
        # A restricted mail run touches no sandbox, so it leases none.
        leased = (
            None
            if run.profile == PROFILE_MAIL_UNTRUSTED
            else self._lease_sandbox(run.session_key)
        )
        try:
            self._run_task(run)
        except Exception as exc:  # noqa: BLE001 — one bad task must not kill the worker
            # ``_run_task`` builds the model (a per-task ``ModelSelect`` can
            # raise on an unknown model id) and the runtime BEFORE its own
            # try/finally. Left uncaught, that exception would end this
            # worker thread for the rest of the executor's life: no terminal
            # frame for the app, and every later task queued forever. So the
            # failure becomes an ``error`` terminal and the worker lives on.
            message = f"task failed: {type(exc).__name__}: {exc}"
            # The run never reached _run_task's finally, so unbind the shim
            # hook it had already pointed at this request (hygiene: the next
            # task rebinds it anyway, but a stale binding is a stale binding).
            try:
                self._shim_for(run.session_key).on_run = None
            except Exception:  # noqa: BLE001 — never mask the real failure
                pass
            run.end_reason, run.end_error = "failed", message
            # The durable record closes first (docs/WIRE_CONTRACT.md): an
            # app that reconnects later must see this run as failed too.
            self._record_run(run, failed=message)
            # The host's automation bookkeeping ends with the run. A no-op
            # when the run already finished it before the crash.
            automation_result = self._finish_automation(run, ok=False)
            # Research #107: it failed before its first step; the prompt
            # stays in the thread instead of vanishing with the run.
            returned = self._give_back_input(run)
            self._terminal(run.request_id, _run_error(run, message, input_returned=returned))
            self._call_hook(
                self._on_run_finished,
                self._run_summary(
                    run,
                    reason="failed",
                    final_answer=None,
                    error=message,
                    automation_result=automation_result,
                ),
            )
        finally:
            self._release_sandbox(leased)
            self._forget(run.request_id)
            # A job wake queued for this run that its turn never consumed
            # becomes a new task of the session (docs/WIRE_CONTRACT.md,
            # "The wake-up", 5). Guarded like every hook.
            try:
                self._jobs.flush_after_run(run.session_key)
            except Exception as exc:  # noqa: BLE001
                logger.info("job flush failed: %s", type(exc).__name__)

    # -- one sandbox per agent (§6, bead cowork-jo2) ----------------------
    def _is_primary_session(self, session_key: str | None) -> bool:
        """True when the session runs in this executor's own environment.

        ``None`` and the empty key are the executor's own box; so is every key
        when no factory was wired (the single-agent path and the tests).
        """
        return self._environment_factory is None or not session_key

    def _environment_for(self, session_key: str | None) -> BaseEnvironment:
        """The sandbox of ``session_key`` — one per agent, created on demand.

        The factory decides what "its own" means: the docker backend hands back
        a container labelled with that agent id, the local backend a directory
        of its own. Cached, because the box must be the SAME one across the
        agent's turns — that is the whole point of a per-agent sandbox.
        """
        if self._is_primary_session(session_key):
            return self._environment
        key = str(session_key)
        with self._env_lock:
            env = self._session_envs.get(key)
            if env is None:
                env = self._environment_factory(key)  # type: ignore[misc]
                self._session_envs[key] = env
            return env

    def _shim_for(self, session_key: str | None) -> SandboxEnvironment:
        """The agent-runtime adapter around :meth:`_environment_for`."""
        if self._is_primary_session(session_key):
            return self._env_shim
        key = str(session_key)
        with self._env_lock:
            shim = self._session_shims.get(key)
            if shim is None:
                shim = SandboxEnvironment(self._environment_for(key))
                self._session_shims[key] = shim
            return shim

    def _workspace_for(self, session_key: str | None) -> str | None:
        """The host directory of that agent's sandbox.

        A per-agent container bind-mounts a per-agent workspace, so the runtime
        must be told about that directory and not about the executor's own.
        """
        if self._is_primary_session(session_key):
            return self._workspace
        env = self._environment_for(session_key)
        return getattr(env, "workspace", None) or self._workspace

    def _session_environments(self) -> list[BaseEnvironment]:
        """Every sandbox this executor owns: its own plus one per served agent."""
        with self._env_lock:
            envs = list(self._session_envs.values())
        return [self._environment, *envs]

    # -- inbound frames --------------------------------------------------
    def _handle_frame(self, frame: dict) -> None:
        """Open one sealed controller frame and dispatch on its payload type."""
        request_id = frame.get("requestId", "")
        params = frame.get("params", {}) or {}
        raw_b64 = params.get("frame", "")

        try:
            sealed = b64_to_frame(raw_b64)
        except (ValueError, TypeError):
            logger.warning("frame rejected request=%s: malformed envelope", request_id)
            self._terminal(request_id, error_payload("malformed envelope frame"))
            return

        # Open the encrypted frame. Default deny: an unapproved device or a bad
        # signature dies here and never reaches the loop — which is also what
        # keeps a stranger from stopping somebody else's run.
        with self._codec_lock:
            opener = self._opener
        try:
            plaintext = opener.open(sealed)
        except AgentsFrameRejected as exc:
            # A rejected frame is a lost message. It used to log nothing at all,
            # so a task that died on the replay guard, on a stale one-use ticket
            # or on a key-version mismatch looked exactly like a task that never
            # arrived. The rejection name is structure, not content, and it is
            # the difference between a five-minute diagnosis and a blind one.
            logger.warning(
                "frame rejected request=%s: %s", request_id, exc.rejection.value
            )
            self._terminal(request_id, error_payload(f"rejected: {exc.rejection.value}"))
            return

        try:
            payload = decode_payload(plaintext)
            kind = payload.get("type")
        except (json.JSONDecodeError, TypeError, AttributeError):
            logger.warning("frame rejected request=%s: bad payload", request_id)
            self._terminal(request_id, error_payload("bad payload"))
            return

        if kind == "stop":
            self._handle_stop(request_id, payload)
            return
        if kind in ("dashboard_get", "dashboard_op"):
            # The Home dashboard (docs/DASHBOARD.md §5): answered with one
            # terminal ``dashboard_state`` or ``dashboard_error``. A stored
            # op is also pushed to every attached app by the store's listener.
            self._handle_dashboard_frame(request_id, payload)
            return
        if kind in ("documents_list", "document_read"):
            from chuk_agents_runtime.chat_documents import DocumentStore, workspace_documents, read_workspace_document
            session_key = str(payload.get("session_key") or "default")
            try:
                documents = DocumentStore(self._db_path, session_key)
                if kind == "documents_list":
                    result = {"documents": [
                        {k: d[k] for k in ("id", "title", "kind", "version", "updated_at")}
                        for d in documents.list()
                    ] + workspace_documents(self._workspace_for(session_key))}
                else:
                    document_id = str(payload.get("id") or "")
                    session_workspace = self._workspace_for(session_key)
                    doc = (read_workspace_document(session_workspace, document_id)
                           if document_id.startswith("file:") and session_workspace
                           else documents.read(document_id))
                    result = {"selected": doc}
            except Exception as exc:
                result = {"error": str(exc), "id": payload.get("id")}
            self._terminal(request_id, {"type": "documents", "session_key": session_key, **result})
            return
        if self._handle_browser_kind(kind, request_id, payload):
            return
        if kind == "replay":
            # A reconnecting/reinstalled client re-streams a thread's transcript
            # from the server (the source of truth). It runs like a task in that
            # it opens and closes one request stream, so it keeps this request id.
            self._handle_replay(request_id, payload)
            return
        if kind in ("thread_reads_get", "thread_read", "thread_unread"):
            # Research #117: the shared read position per thread. Answered
            # with one terminal ``thread_read_state``, which the host sends to
            # every attached device, not only to the one that asked.
            self._handle_thread_read_frame(kind, request_id, payload)
            return
        if kind == "approval_decision":
            # The user's answer to a pending here.now publish. A control frame
            # like a stop: it resolves a wait, it does not open or close a task,
            # so there is no request-scoped terminal to send.
            self._resolve_approval(payload)
            return
        if kind == "attachment_put":
            # docs/WIRE_CONTRACT.md, "Attachments to Agents": one chunk of a
            # picture or file; answered with one terminal ``attachment_ack``.
            self._handle_attachment_put(request_id, payload)
            return
        if kind in ("checkpoints_list", "checkpoint_rewind", "thread_fork"):
            # docs/WIRE_CONTRACT.md, "Checkpoints, rewind and fork". Each is
            # answered with one terminal frame.
            self._handle_checkpoint_frame(kind, request_id, payload)
            return
        if kind == "goal_control":
            # The user pauses, resumes or clears the goal (docs/WIRE_CONTRACT.md,
            # "Goal mode"). Answered with one terminal ``goal`` frame.
            self._handle_goal_control(request_id, payload)
            return
        if kind == "question_answer":
            # The user's answer to an ``ask_user`` card: wakes the waiting
            # call, or (after the wait ran out) starts a new turn. A control
            # frame like approval_decision: no terminal.
            self._handle_question_answer(payload)
            return
        if kind == "ask_visible":
            # The question card is on screen or not: the wait pauses while it is.
            self._handle_ask_visible(payload)
            return
        if kind == AGENT_MODEL_SET:
            # The agent's own model (CHAT-36): stored on the host so every
            # run of the thread, scheduled ones included, uses it. Answered
            # with one terminal ``agent_model`` frame.
            self._handle_agent_model_set(request_id, payload)
            return
        if kind == "secrets":
            # The user's whole secret set (docs/WIRE_CONTRACT.md, "Secrets"):
            # replace what the vault holds and wake a tool waiting for it. A
            # control frame like approval_decision: no terminal.
            self._handle_secrets(payload)
            return
        if kind in LOGIN_VAULT_FRAMES:
            # The browser login vault (Hermes H32): set / delete / list,
            # answered with one terminal ``login_vault`` frame that never
            # holds a password or a TOTP key.
            self._terminal(
                request_id, handle_login_vault_frame(self._secrets, kind, payload)
            )
            return
        if kind in VAULT_FRAMES:
            # Vault payment cards and contacts (CHAT-185): one terminal
            # ``payment_vault`` / ``contact_vault`` frame, never a card number.
            self._terminal(request_id, handle_vault_frame(self._secrets, kind, payload))
            return
        if kind in ("automation_control", "automation_list", "automation_create", "automation_update"):
            # The user manages the automations of this host (docs/WIRE_CONTRACT.md,
            # "Automations"). A control is like a stop (no terminal; the state
            # change comes back as an ``automation`` event); a list request is
            # answered with one terminal frame, like a replay.
            self._handle_automation_frame(kind, request_id, payload)
            return
        if kind in ("agent_create", "agent_rename", "agent_delete", "agent_list"):
            # The agent names the host keeps (docs/WIRE_CONTRACT.md,
            # "Agent names"). Every one of the three is answered with the
            # current list as one terminal frame, like a replay.
            self._handle_agent_frame(request_id, payload)
            return
        if kind in ("host_peer_introduce", "host_peer_forget", "host_peer_list"):
            # The app links this host with another host of the account
            # (CHAT-177, docs/WIRE_CONTRACT.md, "Hosts that work together").
            # Only a sealed frame of the paired app gets this far. Answered
            # with one terminal ``host_peer_list``.
            self._handle_host_peer_frame(request_id, payload)
            return
        if kind == "agent_status":
            # What this agent runs on, what it has spent and how long it has
            # been at it (docs/WIRE_CONTRACT.md, "Agent status"). Answered with
            # one terminal frame, like a skills list: every figure measured.
            self._handle_agent_status(request_id, payload)
            return
        if kind in ("agent_permissions_get", "agent_permissions_set"):
            # What this agent may do in its sandbox (docs/WIRE_CONTRACT.md,
            # "Agent permissions"). The host keeps them; answered with one
            # terminal ``agent_permissions`` frame.
            self._handle_permissions_frame(request_id, payload)
            return
        if kind == HOST_UPDATE:
            # Signed automatic updates (CHAT-263, docs/agents/HOST_UPDATES.md):
            # the host's update service answers with one terminal
            # ``host_update_status``. The frame carries an action word only.
            self._handle_host_update(request_id, payload)
            return
        if kind in MEMORY_TRANSFER_FRAMES:
            # Sidekick import/export (CHAT-267, chuk_agents_host.memory_transfer):
            # answered with one terminal ``memory_transfer``.
            self._handle_memory_transfer(request_id, payload)
            return
        if kind in TOPIC_MEMORY_FRAMES:
            self._handle_topic_memory(request_id, payload)
            return
        if kind == AGENT_AVATAR_SET:
            # The agent's face for the host's desktop toast
            # (docs/agents/NOTIFICATIONS.md). The host keeps the PNG and
            # answers with one terminal ``agent_avatar``.
            self._handle_agent_avatar_set(request_id, payload)
            return
        if kind == "user_browser_resume":
            # "Allow again" in the app (docs/WIRE_CONTRACT.md, "The user's own
            # browser"): the host lifts the Stop and answers with one terminal
            # ``user_browser_status``. Only a sealed frame of the paired app
            # gets this far.
            self._handle_user_browser_resume(request_id, payload)
            return
        if kind == "chat_tool":
            # A normal chat runs a command on this computer (docs/WIRE_CONTRACT.md,
            # "Chat tools"). The host's chat_tools module answers with one
            # terminal ``chat_tool_result``, on its own thread.
            self._handle_chat_tool(request_id, payload)
            return
        if kind == "mcp_probe":
            # The app just connected a server (or opened the connector list) and
            # wants to know what it holds. Answered with one terminal
            # ``mcp_tools`` frame; the dial itself runs on its own thread.
            self._handle_mcp_probe(request_id, payload)
            return
        if kind == "skill_proposal_decision":
            # The user saved (maybe edited) or dismissed a skill the agent
            # proposed (docs/WIRE_CONTRACT.md, "Skill proposals"). Answered
            # with one terminal ``skill_proposal_result``.
            self._handle_skill_proposal_decision(request_id, payload)
            return
        if kind in ("skills_list", "skill_control"):
            # The user manages the skills of this host (docs/WIRE_CONTRACT.md,
            # "Skills"). Both are answered with one terminal ``skills_list``
            # frame, like a replay: the list is the truth after any control.
            self._handle_skills_frame(kind, request_id, payload)
            return
        if kind == "voice_call_state":
            # The app answered, declined or hung up a call the agent started
            # (docs/WIRE_CONTRACT.md, "The agent calls the user"). A control
            # frame like approval_decision: no terminal. Without the host hook
            # it is an unknown frame.
            if self._on_call_frame is None:
                self._terminal(request_id, error_payload("calls not enabled"))
                return
            self._call_hook(self._on_call_frame, payload)
            return
        if kind == "run_ack":
            # The app saw a live ``done`` for this run. Record it so a later
            # replay does not flag the run as finished "while away", and tell
            # the host so it skips a completion notification.
            self._handle_run_ack(payload)
            return
        if kind == "account_authentication":
            # A second account frame mid-session (token rotation, a
            # re-provision after a reconnect). It is not a task: route it up to
            # the host, which refreshes its session in place. No terminal — it
            # is a control frame like a stop.
            self._call_hook(self._on_account_frame, payload)
            return
        if kind == KEY_FRAME_TYPE:
            # The mail key from the app (docs/AGENT_MAIL.md §6.1). The cloud
            # party takes it before it gets here; this is the local relay's
            # path. Handed to the host's mail service; idempotent, and like a
            # stop it gets no terminal.
            self._handle_mail_key(request_id, payload)
            return
        if kind == "task" or kind is None:
            # ``None`` keeps the original contract: the first frames of this
            # protocol carried a prompt and no type.
            self._accept_task(request_id, payload)
            return
        if isinstance(kind, str) and kind.startswith("room_"):
            # Forwarded to the host, which owns the room. No request-scoped
            # terminal here: a room's replies (room_turn / room_done /
            # room_history) are streamed by the host on their own, not as this
            # frame's response.
            if self._on_room_frame is not None:
                self._on_room_frame(payload)
            else:
                self._terminal(request_id, error_payload("rooms not enabled"))
            return
        logger.warning(
            "frame rejected request=%s: unknown payload type %r", request_id, kind
        )
        self._terminal(request_id, unsupported_type_payload(kind))

    def _accept_task(self, request_id: str, payload: dict) -> None:
        try:
            prompt = payload["prompt"]
            session_key = payload.get("session_key", "default")
        except (KeyError, TypeError):
            self._terminal(request_id, error_payload("bad task payload"))
            return
        # The prompt must be text. Checked HERE, before the runs row is written:
        # a non-string prompt used to slip into the durable record under the
        # swallowing except below (or lose the record silently) and only fail
        # later in the worker. Refuse it up front with a terminal the app renders.
        if not isinstance(prompt, str):
            self._terminal(
                request_id,
                {
                    **error_payload(
                        f"bad task payload: prompt must be a string, got {type(prompt).__name__}"
                    ),
                    # Names the thread, so the app ends that stream and no other.
                    "session_key": str(session_key),
                },
            )
            return
        raw_servers = payload.get("mcp_servers")
        mcp_servers = list(raw_servers) if isinstance(raw_servers, list) else None
        raw_herenow = payload.get("herenow")
        herenow = dict(raw_herenow) if isinstance(raw_herenow, dict) else None
        # What model this task asked for, exactly as the app's mode selector sends
        # it. Any of the three may be absent; absent means "the host decides".
        model = payload.get("model") or None
        provider = payload.get("provider") or None
        reasoning_effort = payload.get("reasoning_effort") or None
        # The agent's own model, when the host stores one, wins over what the
        # task names (CHAT-36): a reinstalled app forgot it and sends its
        # default. Every app change reaches the host first (``agent_model_set``).
        stored = self._agent_model(str(session_key))
        if stored is not None:
            model = stored["id"]
            provider = stored.get("provider")
            reasoning_effort = stored.get("reasoning_effort")
        task_id = _task_id_of(payload)
        # Research #106: a resend of a prompt this thread already took is
        # answered with the run it became — even after a host restart, when
        # the host party's memory of the id is gone.
        if task_id is not None and self._answer_known_task(
            request_id, str(session_key), task_id
        ):
            return
        run = _Run(
            request_id=request_id,
            session_key=str(session_key),
            prompt=prompt,
            task_id=task_id,
            # Built here, not in the loop, so a stop that arrives while the task
            # is still queued has something to fire.
            kill=KillSwitch(self._estop_path),
            mcp_servers=mcp_servers,
            herenow=herenow,
            debug=bool(payload.get("debug")),
            model=str(model) if model is not None else None,
            provider=str(provider) if provider is not None else None,
            reasoning_effort=(
                str(reasoning_effort) if reasoning_effort is not None else None
            ),
            regenerate=bool(payload.get("regenerate")),
            budget_override=payload.get("budget_override") is True,
            voice=payload.get("voice") is True,
            run_id=uuid4().hex,
            started_at=time.time(),
        )
        # docs/WIRE_CONTRACT.md, "Attachments to Agents": finished uploads by
        # ``blob_id``. An unknown one refuses the task, so the app uploads it
        # again instead of the agent answering without the file.
        raw_attachments = payload.get("attachments")
        if raw_attachments:
            from .attachments import AttachmentError, AttachmentInbox, row_attachments

            try:
                workspace_dir = self._workspace_for(str(session_key))
                if not workspace_dir:
                    raise AttachmentError("this agent has no workspace for attachments")
                attached = AttachmentInbox(workspace_dir).resolve_task(raw_attachments)
            except AttachmentError as exc:
                # The error path checks again (research #106): a parallel
                # copy of this prompt may have been admitted meanwhile, and
                # then the answer is that run, not an error.
                if task_id is not None and self._answer_known_task(
                    request_id, str(session_key), task_id
                ):
                    return
                if task_id is not None:
                    self._refused_tasks.add((str(session_key), task_id))
                self._terminal(
                    request_id,
                    {**error_payload(f"attachments: {exc}"), "session_key": str(session_key)},
                )
                return
            run.attachments = attached
            run.row_extra = {**(run.row_extra or {}), "attachments": row_attachments(attached)}
        # docs/WIRE_CONTRACT.md, "Plan mode": the ``plan`` flag, or a
        # ``/plan`` prefix (``/plan off`` leaves). Applied when the run starts.
        # CHAT-288: reactions since the last reply ride on the next task.
        run.reactions = normalize_reactions(payload.get("reactions"))
        raw_plan = payload.get("plan")
        if isinstance(raw_plan, bool):
            run.plan = raw_plan
        switch, stripped = parse_plan_prefix(prompt)
        if switch is not None:
            run.plan = switch
            run.prompt = stripped
        # CHAT-183: the ``mode`` field or a ``/mode <name>`` prefix. The mode
        # sticks to the chat; it is applied when the run starts.
        run.mode = normalize_switch(payload.get("mode"))
        mode_switch, mode_stripped = parse_mode_prefix(run.prompt)
        if mode_switch is not None:
            run.mode = mode_switch
            run.prompt = mode_stripped
        # A run of the same question is already in flight for this session:
        # refuse the copy rather than pay for the same answer twice.
        #
        # Found on 2026-09-13 from this user's own ``runs`` table: three rows,
        # identical prompt, 05:12:00 / 05:13:01 / 05:14:04, all in flight at
        # once. He typed it once. The app had declared the first stream dead at
        # its 60-second idle timeout and re-sent, while the host had never
        # stopped working on it — so every slow answer was billed two or three
        # times at the provider and the copies competed with the original,
        # which is part of why a slow turn felt even slower.
        #
        # The identity used is the pair (session key, prompt). A ``task_id``
        # from a newer app is caught earlier, in the host party, but this rule
        # has to hold for an app build that predates it — his phone's does.
        # Nobody deliberately asks the identical question twice while the first
        # is still running, so the rule cannot refuse a legitimate send; a
        # different follow-up still queues normally.
        #
        # Concurrency, decided explicitly: runs of one session stay serialised.
        # One executor owns one sandbox and one session db, and ``_work`` pops
        # one run at a time, so a second run of a session waits rather than
        # interleaving its history writes with the first. This rule refuses the
        # duplicate outright; it does not change that ordering for anything else.
        # Compare the prompt the run stores (``/plan`` prefix stripped): a
        # re-sent ``/plan add login`` must match the run asking ``add login``.
        live = self._run_in_flight(str(session_key), run.prompt)
        if live is not None:
            logger.warning(
                "duplicate task refused request=%s session=%s: the same prompt "
                "is already in flight as run=%s",
                request_id,
                session_key,
                live.run_id,
            )
            self._answer_live_duplicate(request_id, str(session_key), live)
            return
        self._admit_task(request_id, run)

    def _answer_live_duplicate(self, request_id: str, session_key: str, live: "_Run") -> None:
        """The prompt is already in flight as ``live``: name that run, then
        close this request with ``done`` ``duplicate`` so the app adopts it."""
        self._event(
            request_id,
            run_state_payload(
                str(session_key),
                "running",
                run_id=live.run_id,
                started_at=live.started_at,
                prompt=live.prompt,
                browser_open=self._browser_open,
                vnc_available=self._vnc_available(str(session_key)),
                browser_target=self._browser_target_name(str(session_key)),
            ),
        )
        # Close this request so the sender is not left waiting on a stream
        # that will never open. The answer arrives on the original run.
        self._terminal(
            request_id,
            done_payload(
                final_answer=None,
                reason="duplicate",
                iterations=0,
                run_id=live.run_id,
                session_key=str(session_key),
            ),
        )

    def _admit_task(self, request_id: str, run: "_Run") -> None:
        """Admit one checked task: record it, queue it."""
        task_id = run.task_id
        # Checked again after the attachments were resolved (research #106):
        # two parallel resends admit only one run. The serve thread admits
        # one frame at a time, and the run is registered in ``_runs`` below
        # before the next frame is read, so check and admit cannot interleave.
        if task_id is not None:
            if self._answer_known_task(request_id, run.session_key, task_id):
                return
            self._refused_tasks.discard((run.session_key, task_id))
        # One line per accepted task naming the model it will run on — never the
        # prompt. This is what makes a live run provable from the host log.
        logger.info(
            "task accepted request=%s session=%s run=%s model=%s provider=%s "
            "reasoning_effort=%s",
            request_id,
            run.session_key,
            run.run_id,
            run.model or HOST_DEFAULT,
            run.provider or HOST_DEFAULT,
            run.reasoning_effort or HOST_DEFAULT,
        )
        # A user task resets the job wake cap of its session
        # (docs/WIRE_CONTRACT.md, "The wake-up", 7).
        try:
            self._jobs.user_task(run.session_key)
        except Exception:  # noqa: BLE001 — bookkeeping must not refuse a task
            pass
        self._enqueue_run(run)

    def _run_in_flight(self, session_key: str, prompt: str) -> "_Run | None":
        """The run of ``session_key`` that is already asking ``prompt``, if any.

        Queued counts as in flight: the copy would be answered twice either way,
        and the second copy is exactly what must not be paid for.
        """
        with self._runs_lock:
            for run in self._runs.values():
                if run.session_key == session_key and run.prompt == prompt:
                    return run
        return None

    # -- read and unread per thread (research #117) -------------------------

    def _handle_thread_read_frame(self, kind: str, request_id: str, payload: dict) -> None:
        from chuk_agents_runtime import thread_reads

        session_key = payload.get("session_key")
        try:
            with closing(StateStore(self._db_path)) as store:
                if kind == "thread_reads_get":
                    answer = thread_reads.read_state_payload(
                        thread_reads.all_thread_states(store), full=True
                    )
                elif not isinstance(session_key, str) or not session_key:
                    answer = error_payload(f"{kind}: session_key missing")
                elif kind == "thread_unread":
                    entry = thread_reads.mark_unread(store, session_key)
                    answer = thread_reads.read_state_payload(
                        [entry] if entry else [], full=False
                    )
                else:
                    run_id = payload.get("run_id")
                    entry = thread_reads.mark_read(
                        store,
                        session_key,
                        run_id=run_id if isinstance(run_id, str) and run_id else None,
                        source=str(payload.get("source") or thread_reads.SOURCE_AUTO),
                    )
                    # Nothing moved: an empty list tells the asker so, and
                    # costs the other devices nothing to read.
                    answer = thread_reads.read_state_payload(
                        [entry] if entry else [], full=False
                    )
        except Exception as exc:  # noqa: BLE001 — answer, never kill the serve loop
            answer = error_payload(f"{kind} failed: {type(exc).__name__}")
        self._terminal(request_id, answer)

    def _emit_thread_read_state(self, run: "_Run") -> None:
        """The run closed: its thread's latest finished turn moved. Every
        attached device hears it on the run's stream (broadcast by the host),
        so a phone and a desktop show the same unread dot. Best-effort."""
        from chuk_agents_runtime import thread_reads

        if run.profile is not None:
            return  # a restricted mail run streams nothing (AGENT_MAIL.md §7)
        try:
            with closing(StateStore(self._db_path)) as store:
                entry = thread_reads.thread_state(store, run.session_key)
        except Exception:  # noqa: BLE001 — bookkeeping must not mask a result
            return
        if entry is not None:
            self._event(
                run.request_id, thread_reads.read_state_payload([entry], full=False)
            )

    # -- prompt idempotency (research #106) --------------------------------

    def _live_task(self, session_key: str, task_id: str) -> "_Run | None":
        with self._runs_lock:
            for run in self._runs.values():
                if run.session_key == session_key and run.task_id == task_id:
                    return run
        return None

    def _stored_task(self, session_key: str, task_id: str) -> dict | None:
        """The ``runs`` row that answers ``task_id`` in this thread. Persisted
        and bounded per thread (``StateStore.run_for_task_id``), so it survives
        a host restart. A store failure is "not known": the task then runs."""
        try:
            with closing(StateStore(self._db_path)) as store:
                return store.run_for_task_id(session_key, task_id)
        except Exception:  # noqa: BLE001 — bookkeeping must not refuse a task
            return None

    def task_known(self, session_key: str, task_id: str) -> dict | None:
        """What the host party asks before it acks a ``task_id``: ``None`` when
        this thread never took it, else ``{"run_id", "state"}``. ``state`` is
        ``refused`` for an id the executor turned away before it admitted it
        (the app may send it again), else the run's state."""
        if (session_key, task_id) in self._refused_tasks:
            return {"run_id": None, "state": "refused"}
        live = self._live_task(session_key, task_id)
        if live is not None:
            return {"run_id": live.run_id, "state": "running"}
        row = self._stored_task(session_key, task_id)
        if row is None:
            return None
        return {"run_id": row.get("run_id"), "state": row.get("state")}

    def _answer_known_task(self, request_id: str, session_key: str, task_id: str) -> bool:
        """Answer a resend of a prompt this thread already took, and return
        True; False when the id is new. A live run is adopted (``done``
        ``duplicate``); a closed run sends its stored end again, marked
        ``resent``, so the app draws the answer it missed."""
        live = self._live_task(session_key, task_id)
        if live is not None:
            logger.warning(
                "known task refused request=%s session=%s: task id already runs as run=%s",
                request_id,
                session_key,
                live.run_id,
            )
            self._answer_live_duplicate(request_id, session_key, live)
            return True
        row = self._stored_task(session_key, task_id)
        if row is None:
            return False
        logger.warning(
            "known task refused request=%s session=%s: task id already ran as run=%s",
            request_id,
            session_key,
            row.get("run_id"),
        )
        if row.get("state") == "running":
            # Recorded as running but not live here: a run the sweep has not
            # closed yet. Adopt it like a live one; its end comes on replay.
            self._terminal(
                request_id,
                done_payload(
                    final_answer=None,
                    reason="duplicate",
                    iterations=0,
                    run_id=row.get("run_id"),
                    session_key=session_key,
                ),
            )
            return True
        reason, error = run_end_reason(row)
        payload = done_payload(
            final_answer=row.get("final_answer"),
            reason=reason,
            iterations=int(row.get("iterations") or 0),
            tokens_spent=int(row.get("tokens_spent") or 0),
            run_id=row.get("run_id"),
            run_stamps=run_stamp_fields(row),
            session_key=session_key,
        )
        if error:
            payload["error"] = error
        payload["resent"] = True
        self._terminal(request_id, payload)
        return True

    def _enqueue_run(self, run: _Run) -> None:
        """Record the run, then queue it. Shared by a task frame and a fired
        automation, so both go through the ONE worker queue of this executor
        and are serialized per sandbox."""
        # Record the run before it is queued (docs/WIRE_CONTRACT.md): from here
        # on it exists on the host whether or not the socket survives. A store
        # failure never refuses the task; the run just has no durable record.
        try:
            with closing(StateStore(self._db_path)) as store:
                store.begin_run(
                    run.run_id,
                    store.route(run.session_key),
                    run.session_key,
                    # A key the user pasted into the prompt is masked before it
                    # becomes a row (docs/WIRE_CONTRACT.md, "Secrets").
                    self._scrub_text(run.prompt),
                    # Recorded so the run can prove later which model it ran on.
                    model=run.model,
                    provider=run.provider,
                    reasoning_effort=run.reasoning_effort,
                    task_id=run.task_id,
                    origin=_input_owner(run),
                )
        except Exception:  # noqa: BLE001 — bookkeeping must not block a task
            pass
        # Steering: a message the user types while this agent works goes
        # into the running run (its next model request reads it), instead of
        # waiting behind it or starting a second run next to it.
        host = self._steer_target(run)
        if host is not None:
            with self._runs_lock:
                self._runs[run.request_id] = run
            if run.profile != PROFILE_MAIL_UNTRUSTED:
                self._arm_heartbeat(run, PHASE_MODEL)
            if self._steer(run, host):
                return
            # The run ended in between: this message is a run of its own.
            with self._runs_lock:
                self._runs.pop(run.request_id, None)
        with self._runs_lock:
            # A run waits only behind runs of its own agent (its lane).
            behind = any(
                other.session_key == run.session_key for other in self._runs.values()
            )
            self._runs[run.request_id] = run
        # The first heartbeat, at once (docs/WIRE_CONTRACT.md,
        # ``heartbeat.phase``). Not for a restricted mail run: nobody watches
        # its stream, and it never had one.
        if run.profile != PROFILE_MAIL_UNTRUSTED:
            self._arm_heartbeat(run, PHASE_QUEUED if behind else PHASE_PREPARING)
        self._queue.put(run)

    # -- steering (docs/WIRE_CONTRACT.md, "Steering") ----------------------
    def _steer_target(self, run: _Run) -> "_Run | None":
        """The running run a new task is steered into, or ``None`` (then it
        waits in its lane as before). Only a message the user typed (no Retry,
        no profile) in an agent's own thread, while that agent's lane works on
        a run the user started too. A Retry, an automation, a mail run, or a
        message next to an automation's run waits in the lane."""
        if (
            run.origin != "app"
            or run.regenerate
            or run.profile is not None
            or run.budget_override
            or not is_agent_session_key(run.session_key)
        ):
            return None
        with self._lanes_lock:
            current = self._lane_current.get(run.session_key)
        if (
            current is None
            or current.origin != "app"
            or current.profile is not None
            or current.steer_closed
        ):
            return None
        with self._runs_lock:
            if current.request_id not in self._runs:
                return None
        return current

    def _steer(self, run: _Run, host: _Run) -> bool:
        """Hand ``run``'s message to ``host``. After its current tool round
        the host's loop writes it into the thread (:meth:`_steer_provider`)
        and its next model request reads it (the history is rebuilt from the
        store before every request). No second run starts. False when
        ``host`` no longer takes steers."""
        with self._steer_lock:
            if host.steer_closed:
                return False
            run.steered_into = host
            host.steers.append(run)
        self._trace_steer(host, "user_steered", run)
        logger.info(
            "task %s steered into run %s (session %s)",
            run.request_id,
            host.run_id,
            run.session_key,
        )
        return True

    def _write_steer_row(self, run: _Run, host: _Run) -> bool:
        """Write the steered row of ``run`` into the thread (call under
        ``_steer_lock``, on the host's loop thread) and tell the app its id
        (``user_saved``)."""
        if run.steer_mid is not None:
            return True
        prompt = run.prompt
        if run.attachments:
            from .attachments import prompt_with_attachments

            prompt = prompt_with_attachments(prompt, run.attachments, vision=False)
        row: dict[str, Any] = {
            "role": "user",
            "content": self._scrub_text(prompt),
            STEERED_KEY: True,
        }
        for key, value in (run.row_extra or {}).items():
            if key not in ("role", "content") and value is not None:
                row[key] = value
        try:
            with closing(StateStore(self._db_path)) as store:
                mid = store.append_message(store.route(host.session_key), "user", row)
        except Exception as exc:  # noqa: BLE001 — then it runs on its own after
            logger.info("steer row failed: %s", type(exc).__name__)
            return False
        run.steer_mid = run.user_mid = int(mid)
        self._record_user_mid(run)
        self._event(
            run.request_id,
            {"type": "user_saved", "user_mid": int(mid), "session_key": run.session_key},
        )
        return True

    def _steer_provider(self, host: _Run):
        """A context provider of ``host``'s loop. The loop calls it after
        each tool round, before the next model request: the messages steered
        into the run since then go into the thread here, after the round's
        tool results, so the rows never land in the middle of a round. A
        message that arrives during the run's last model request (its final
        answer) is never written here; it runs on its own after
        (:meth:`_settle_steers`)."""

        def deliver() -> list[dict]:
            with self._steer_lock:
                pending = [r for r in host.steers if r.steer_mid is None]
                written = [r for r in pending if self._write_steer_row(r, host)]
            for run in written:
                self._trace_steer(host, "steer_delivered", run)
            return []

        return deliver

    def _settle_steers(self, host: _Run, lane: "queue.Queue[_Run]") -> None:
        """``host`` ended. Close it for steers, then end each message steered
        into it: a message one of its model requests read ends with it (a
        ``done`` with its answer); a message that came too late for its last
        request (written after it, or never written) runs next in the lane,
        as a normal run of its own."""
        with self._steer_lock:
            host.steer_closed = True
            steers, host.steers = list(host.steers), []
        stopped = host.kill.interrupted() or self._stop.is_set()
        for run in steers:
            run.steered_into = None
            seen = run.steer_mid is not None and run.steer_mid <= host.request_mid
            if seen:
                self._end_steered(run, host)
            elif stopped:
                self._end_steered_unread(run, host)
            else:
                self._requeue_steered(run, host, lane)

    def _end_steered(self, run: _Run, host: _Run) -> None:
        """A steered message the run read ends with that run: the same end
        (its answer, its reason, its error), on the message's own stream,
        plus ``steered_into``. Its ``runs`` row closes as ``steered``."""
        self._trace_steer(host, "steer_answered", run)
        self._close_steered_row(run, host.final_answer)
        if not self._take_live(run):
            return
        if host.end_error is not None:
            payload = _run_error(run, host.end_error)
        else:
            payload = done_payload(
                final_answer=host.final_answer,
                reason=host.end_reason or StopReason.FINISHED.value,
                iterations=0,
                tokens_spent=0,
                run_id=run.run_id,
                run_stamps=self._run_stamps(run),
                session_key=run.session_key,
            )
        payload["steered_into"] = host.run_id
        self._terminal(run.request_id, payload)

    def _end_steered_unread(self, run: _Run, host: _Run) -> None:
        """The run was stopped before any model request read the message.
        It stays in the thread, unanswered (research #107), for the next run."""
        self._trace_steer(host, "steer_unread", run)
        if run.steer_mid is None:
            self._give_back_input(run)
        self._close_steered_row(run, None)
        if not self._take_live(run):
            return
        payload = done_payload(
            final_answer=None,
            reason=host.end_reason or StopReason.INTERRUPTED.value,
            iterations=0,
            tokens_spent=0,
            run_id=run.run_id,
            run_stamps=self._run_stamps(run),
            session_key=run.session_key,
            input_returned=True,
        )
        payload["steered_into"] = host.run_id
        self._terminal(run.request_id, payload)

    def _requeue_steered(self, run: _Run, host: _Run, lane: "queue.Queue[_Run]") -> None:
        """The run gave its last answer before it could read the message: the
        steered row goes, and the message runs next in the lane as a normal
        run (it writes its own prompt row). Nothing is lost."""
        self._trace_steer(host, "steer_requeued", run)
        if run.steer_mid is not None:
            try:
                with closing(StateStore(self._db_path)) as store:
                    store.delete_message(store.route(run.session_key), run.steer_mid)
                    if run.run_id:
                        store.clear_run_user_mid(run.run_id)
            except Exception as exc:  # noqa: BLE001 — the run still answers it
                logger.info("steer row removal failed: %s", type(exc).__name__)
        run.steer_mid = run.user_mid = None
        with self._runs_lock:
            live = run.request_id in self._runs
        if not live:
            return
        self._set_phase(run.request_id, PHASE_QUEUED)
        lane.put(run)

    def _take_live(self, run: _Run) -> bool:
        """Drop ``run`` from the registry; False when it was gone already (an
        executor stop answered it), so it gets exactly one terminal."""
        with self._runs_lock:
            live = self._runs.pop(run.request_id, None) is not None
        self._stop_beat(run.request_id)
        return live

    def _close_steered_row(self, run: _Run, answer: str | None) -> None:
        if not run.run_id:
            return
        try:
            with closing(StateStore(self._db_path)) as store:
                store.finish_run(
                    run.run_id,
                    reason=STEERED_REASON,
                    final_answer=self._scrub_text(answer) if answer else None,
                    iterations=0,
                    tokens_spent=0,
                )
        except Exception:  # noqa: BLE001 — bookkeeping must not block a terminal
            pass

    def _run_stamps(self, run: _Run) -> dict[str, Any]:
        if not run.run_id:
            return {}
        try:
            with closing(StateStore(self._db_path)) as store:
                return run_stamp_fields(store.get_run(run.run_id))
        except Exception:  # noqa: BLE001
            return {}

    def _trace_steer(self, host: _Run, phase: str, run: _Run, **fields: Any) -> None:
        """One trace event in ``host``'s trace: a message went into it, ended
        with it, or ran on its own. Inside the host's trace context when the
        host has one, so ``agents-host trace <run id>`` shows it at its time."""
        tracer = get_tracer()
        if not tracer.enabled:
            return

        def emit() -> None:
            tracer.emit(
                phase,
                steer_run_id=run.run_id,
                steer_request_id=run.request_id,
                into_run_id=host.run_id,
                mid=run.steer_mid,
                request_mid=host.request_mid or None,
                prompt_chars=len(run.prompt or ""),
                text=tracer.text(run.prompt),
                **fields,
            )

        try:
            ctx = host.trace_ctx
            if ctx is not None:
                ctx.copy().run(emit)
            else:
                emit()
        except Exception:  # noqa: BLE001 — a trace never fails a message
            pass

    # -- automations (docs/WIRE_CONTRACT.md, "Automations") ---------------
    def _automation_model(
        self, session_key: str, owner: object
    ) -> tuple[str | None, str | None, str | None]:
        """Pinned models win over history. A new scheduled thread falls back
        to its owner's choices when it has none of its own."""
        keys = [session_key]
        if isinstance(owner, str) and owner and owner != session_key:
            keys.append(owner)
        for key in keys:
            stored = self._agent_model(key)
            if stored:
                return stored["id"], stored.get("provider"), stored.get("reasoning_effort")
        try:
            with closing(StateStore(self._db_path)) as store:
                for key in keys:
                    last = store.latest_run(key)
                    if last:
                        return (
                            last.get("model") or None,
                            last.get("provider") or None,
                            last.get("reasoning_effort") or None,
                        )
        except Exception:  # noqa: BLE001 — no history, host default
            pass
        return None, None, None

    def submit_task(self, session_key: str, prompt: str, meta: dict | None = None) -> str:
        """Enqueue a host-initiated task and return its run id."""
        meta = dict(meta or {})
        profile = meta.get("profile") or None
        # A restricted mail run uses the host default (docs/AGENT_MAIL.md §7).
        model = provider = effort = None
        if profile != PROFILE_MAIL_UNTRUSTED:
            model, provider, effort = self._automation_model(session_key, meta.get("mode_session_key"))
        # ``app`` is the origin of a task frame the user sent, and it grants
        # ``user_requested`` on mail (docs/AGENT_MAIL.md §2). Only
        # ``_accept_task`` makes such a run; a submitted task never does.
        origin = str(meta.get("origin") or "automation")
        if origin == ORIGIN_APP:
            logger.warning("submit_task refused origin=app; the run is an automation")
            origin = "automation"
        run = _Run(
            request_id=f"auto-{uuid4().hex[:12]}",
            session_key=str(session_key),
            prompt=prompt,
            kill=KillSwitch(self._estop_path),
            model=model,
            provider=provider,
            reasoning_effort=effort,
            run_id=uuid4().hex,
            started_at=time.time(),
            # ``automation`` (a fired schedule / watcher trigger) unless the
            # caller says otherwise (``job``: a background command reporting;
            # ``mail`` / ``mail_untrusted``: an incoming mail).
            origin=ORIGIN_MAIL_UNTRUSTED if profile == PROFILE_MAIL_UNTRUSTED else origin,
            automation_id=str(meta.get("automation_id") or "") or None,
            profile=str(profile) if profile else None,
            mail_message_id=valid_id(meta.get("message_id")),
        )
        # docs/WIRE_CONTRACT.md, "Goal mode": a goal round knows its number
        # (the ``blocked`` rule counts rounds).
        if origin == ORIGIN_GOAL:
            try:
                run.goal_round = int(meta.get("goal_round") or 0) or None
            except (TypeError, ValueError):
                run.goal_round = None
        answered = meta.get("answer_to_pending_question")
        if isinstance(answered, str) and answered:
            run.row_extra = {"answer_to_pending_question": answered}
        # The prompt of an automation the user created, stored on the row for
        # the auto reviewer (``auto_review.USER_PROMPT_KEY``). Only the host
        # sets it, only for ``created_by == "user"``; never read by the model.
        user_prompt = meta.get("user_prompt")
        if run.origin == "automation" and isinstance(user_prompt, str) and user_prompt.strip():
            from chuk_agents_runtime.auto_review import USER_PROMPT_KEY

            run.row_extra = {**(run.row_extra or {}), USER_PROMPT_KEY: user_prompt.strip()[:8_000]}
        logger.info(
            "automation task accepted request=%s session=%s run=%s automation=%s model=%s",
            run.request_id,
            run.session_key,
            run.run_id,
            run.automation_id,
            run.model or HOST_DEFAULT,
        )
        self._enqueue_run(run)
        return run.run_id

    def _handle_automation_frame(self, kind: str, request_id: str, payload: dict) -> None:
        hook = self._on_automation_frame
        if hook is None:
            self._terminal(request_id, error_payload("automations not enabled"))
            return
        try:
            answer = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(request_id, error_payload(f"automation frame failed: {type(exc).__name__}"))
            return
        if kind == "automation_list":
            rows = answer if isinstance(answer, list) else []
            self._terminal(request_id, automation_list_payload(rows))
        elif kind in ("automation_create", "automation_update"):
            # docs/WIRE_CONTRACT.md, "Event triggers": one terminal with the
            # saved row or the error, like a list.
            result = answer if isinstance(answer, dict) else {"ok": False, "error": "no answer"}
            self._terminal(request_id, automation_saved_payload(result))

    def _handle_dashboard_frame(self, request_id: str, payload: dict) -> None:
        store = self._dashboard
        if store is None:
            self._terminal(request_id, {
                "type": "dashboard_error", "op_id": str(payload.get("op_id") or ""),
                "message": "dashboard not enabled",
            })
            return
        from chuk_agents_runtime.dashboard import handle_dashboard_frame

        try:
            answer = handle_dashboard_frame(store, payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad store
            logger.warning("dashboard frame failed: %s", type(exc).__name__)
            answer = {"type": "dashboard_error", "op_id": str(payload.get("op_id") or ""),
                      "message": f"dashboard failed: {type(exc).__name__}"}
        self._terminal(request_id, answer)

    def _push_dashboard(self, document: dict) -> None:
        """The executor's own store changed: push ``dashboard_state`` to every
        attached app on the ordered path (only when the host gave no store)."""
        with self._codec_lock:
            sealer = self._sealer
        try:
            self.emit_host_payload({"type": "dashboard_state", "dashboard": document}, sealer)
        except Exception as exc:  # noqa: BLE001 — a push never breaks a write
            logger.info("dashboard push failed: %s", type(exc).__name__)

    def _dashboard_agent_name(self, session_key: str) -> str:
        hook = self._agent_name_for
        if hook is not None:
            try:
                name = hook(session_key)
                if name:
                    return str(name)
            except Exception:  # noqa: BLE001 — a name never breaks a run
                pass
        return self._name

    def _handle_agent_frame(self, request_id: str, payload: dict) -> None:
        hook = self._on_agent_frame
        if hook is None:
            self._terminal(request_id, error_payload("agent names not enabled"))
            return
        try:
            rows = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(request_id, error_payload(f"agent frame failed: {type(exc).__name__}"))
            return
        self._terminal(request_id, _as_agent_list(rows))

    def _peer_tools_backend(self, session_key: str):
        """The peer tools for this run (CHAT-177), or ``None``."""
        hook = self._peer_tools_for
        if hook is None:
            return None
        try:
            return hook(session_key)
        except Exception:  # noqa: BLE001 — no tools, never a dead run
            return None

    def _handle_host_peer_frame(self, request_id: str, payload: dict) -> None:
        """Hand ``host_peer_introduce`` / ``_forget`` / ``_list`` to the host
        and send its ``host_peer_list`` as the terminal. Never a bare
        ``error``: the app reads that as the end of a run."""
        failure = {"type": "host_peer_list", "ok": False, "peers": []}
        hook = self._on_host_peer_frame
        if hook is None:
            self._terminal(request_id, {**failure, "error": "host peers not enabled"})
            return
        try:
            answer = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(request_id, {**failure, "error": f"host peers failed: {type(exc).__name__}"})
            return
        if not isinstance(answer, dict) or answer.get("type") != "host_peer_list":
            answer = {**failure, "error": "host peers not enabled"}
        self._terminal(request_id, answer)

    def _room_handoff_backend(self, session_key: str):
        """``hand_off_tasks`` for this run: only while the host says this
        agent leads a running group exchange on ``session_key``."""
        hook = self._room_handoff_for
        if hook is None:
            return None
        try:
            return hook(session_key)
        except Exception:  # noqa: BLE001 — no tool, never a dead run
            return None

    def _agent_naming_backend(self, session_key: str):
        """``rename_self`` for the agent of ``session_key`` (the app's agent
        id: ``local:...`` or ``host:...``). ``None`` when the host keeps no
        names or the session is not an agent's own thread (a room, a child)."""
        hook = self._on_agent_frame
        if hook is None or not is_agent_session_key(session_key):
            return None
        return _AgentNaming(self, session_key)

    def _apply_self_rename(self, session_key: str, name: str) -> dict:
        """The agent renamed itself: store the name through the host's hook,
        exactly like an app ``agent_rename``, and push the new ``agent_list``
        to every attached app so each roster shows it at once."""
        hook = self._on_agent_frame
        if hook is None:
            return {"ok": False, "error": "agent names are not kept on this host"}
        try:
            rows = hook({"type": "agent_rename", "agent_id": session_key, "name": name})
        except Exception as exc:  # noqa: BLE001 — a name never breaks a run
            return {"ok": False, "error": f"rename failed: {type(exc).__name__}"}
        answer = _as_agent_list(rows)
        stored = next(
            (row.get("name") for row in answer.get("agents", [])
             if isinstance(row, dict) and row.get("agent_id") == session_key),
            None,
        )
        if stored != name:
            return {"ok": False, "error": "the host did not keep the name"}
        with self._codec_lock:
            sealer = self._sealer
        pushed = False
        if sealer is not None:
            try:
                pushed = self.emit_host_payload(answer, sealer)
            except Exception as exc:  # noqa: BLE001 — the name is stored anyway
                logger.info("agent_list push failed: %s", type(exc).__name__)
        return {"ok": True, "name": name, "pushed": pushed}

    def _appearance_backend(self, session_key: str):
        """``set_appearance`` for the agent of ``session_key`` (CHAT-303), or
        ``None``: same rule as ``rename_self`` (an agent's own thread on a
        host that keeps agent names)."""
        if self._on_agent_frame is None or not is_agent_session_key(session_key):
            return None
        return _AgentAppearance(self, session_key)

    def _workspace_file(self, session_key: str, path: str) -> Path | None:
        """The host path of ``path`` in the agent's workspace, or ``None``
        when it points outside. ``path`` may be relative or use the path the
        agent's tools see (a container's mount point)."""
        root_text = self._workspace_for(session_key)
        if not root_text or not isinstance(path, str) or not path.strip():
            return None
        root = Path(root_text).resolve()
        text = path.strip()
        try:
            seen = getattr(self._environment_for(session_key), "prompt_workspace", None)
        except Exception:  # noqa: BLE001 — without it only host paths map
            seen = None
        for prefix in (seen, root_text, str(root)):
            if isinstance(prefix, str) and prefix and (text == prefix or text.startswith(prefix.rstrip("/") + "/")):
                text = text[len(prefix.rstrip("/")):].lstrip("/")
                break
        candidate = (root / text).resolve()
        if candidate != root and root not in candidate.parents:
            return None
        return candidate

    def _push_appearance(
        self, session_key: str, *, round: bool | None, picture: Any, clear_picture: bool
    ) -> dict:
        """Push one ``agent_appearance`` frame (docs/WIRE_CONTRACT.md, "Agent
        appearance") to every attached app. Only the keys that change are
        on it; ``picture: null`` clears the picture."""
        payload: dict[str, Any] = {"type": "agent_appearance", "agent_id": session_key}
        if round is not None:
            payload["round"] = bool(round)
        if picture is not None:
            mime, data = picture
            payload["picture"] = {"mime": mime, "data": base64.b64encode(data).decode("ascii")}
        elif clear_picture:
            payload["picture"] = None
        with self._codec_lock:
            sealer = self._sealer
        if sealer is None:
            return {"ok": True, "pushed": False}
        try:
            pushed = self.emit_host_payload(payload, sealer)
        except Exception as exc:  # noqa: BLE001 — a look never breaks a run
            return {"ok": False, "error": f"could not send: {type(exc).__name__}"}
        return {"ok": True, "pushed": bool(pushed)}

    def _sidekick_backend(self, run: "_Run", request_id: str, session_key: str):
        """``create_sidekicks`` for this run (CHAT-303), or ``None``: only an
        agent's own thread on a host that keeps agent names, never a
        restricted mail run, never where no one can answer the card."""
        if (
            self._on_agent_frame is None
            or self._approvals_unattended
            or not is_agent_session_key(session_key)
            or run.profile == PROFILE_MAIL_UNTRUSTED
        ):
            return None
        return _SidekickCreator(self, request_id, run.kill, session_key)

    def _create_sidekicks(
        self,
        request_id: str,
        kill: KillSwitch,
        session_key: str,
        sidekicks: list[dict[str, str]],
        reason: str,
    ) -> dict:
        """Ask once, then register every agent with the host (an
        ``agent_create`` with the persona as its template, exactly what the
        app sends), push the new ``agent_list`` and start each first task in
        the new agent's own thread (docs/WIRE_CONTRACT.md, "Create
        sidekicks")."""
        hook = self._on_agent_frame
        if hook is None:
            return {"ok": False, "error": "this host keeps no agents"}
        details: dict[str, Any] = {
            # Everything the user approves, whole: the app shows name, role
            # and first task; the persona rides along for "show all".
            "sidekicks": [
                {
                    "name": s["name"],
                    "role": s["role"],
                    "persona": s["persona"],
                    **({"first_task": s["first_task"]} if s.get("first_task") else {}),
                }
                for s in sidekicks
            ],
            "count": len(sidekicks),
        }
        if reason:
            details["reason"] = reason
        request = ActionRequest(
            CREATE_AGENTS, "create_sidekicks", sidekick_summary(sidekicks), details
        )
        decision = self._make_approval_gate(request_id, kill, session_key)(request)
        if not decision:
            return {"ok": False, "denied": True}
        created: list[dict[str, Any]] = []
        failed: list[dict[str, str]] = []
        answer: dict[str, Any] | None = None
        try:
            known = len(_as_agent_list(hook({"type": "agent_list"})).get("agents", []))
        except Exception:  # noqa: BLE001 — the index only makes the id readable
            known = 0
        for offset, sidekick in enumerate(sidekicks):
            agent_id = mint_agent_id(sidekick["name"], known + offset)
            try:
                rows = hook({
                    "type": "agent_create",
                    "agent_id": agent_id,
                    "name": sidekick["name"],
                    "template": {"id": SIDEKICK_TEMPLATE_ID, "persona": sidekick["persona"]},
                })
            except Exception as exc:  # noqa: BLE001 — the others are still made
                failed.append({"name": sidekick["name"], "error": type(exc).__name__})
                continue
            answer = _as_agent_list(rows)
            if not any(
                isinstance(row, dict) and row.get("agent_id") == agent_id
                for row in answer.get("agents", [])
            ):
                failed.append({"name": sidekick["name"], "error": "the host did not keep it"})
                continue
            created.append({"agent_id": agent_id, "name": sidekick["name"]})
        if answer is not None:
            # Every attached app adds the new agents to its roster at once.
            with self._codec_lock:
                sealer = self._sealer
            if sealer is not None:
                try:
                    self.emit_host_payload(answer, sealer)
                except Exception as exc:  # noqa: BLE001 — the agents exist anyway
                    logger.info("agent_list push failed: %s", type(exc).__name__)
        tasks = {s["name"]: s.get("first_task") for s in sidekicks}
        for entry in created:
            task = tasks.get(entry["name"])
            if not task:
                continue
            try:
                self.submit_task(entry["agent_id"], task, {"origin": "automation"})
                entry["first_task_started"] = True
            except Exception as exc:  # noqa: BLE001 — the agent exists without it
                logger.info("sidekick first task failed: %s", type(exc).__name__)
                entry["first_task_started"] = False
        result: dict[str, Any] = {"ok": bool(created), "created": created}
        if failed:
            result["failed"] = failed
        if created:
            result["note"] = (
                "They are in the user's roster now, each with its own chat. "
                "Tell the user in one or two sentences."
            )
        else:
            result["error"] = "no sidekick could be created"
        return result

    def _handle_permissions_frame(self, request_id: str, payload: dict) -> None:
        """Hand ``agent_permissions_get`` / ``_set`` to the host's agent hook
        (the host keeps the permissions) and send its answer as the terminal."""
        # Never a bare ``error``: the app reads that as the end of a run.
        agent_id = payload.get("agent_id")
        failure = {
            "type": "agent_permissions",
            "agent_id": agent_id if isinstance(agent_id, str) else "",
            "applies_from": "next_task",
        }
        hook = self._on_agent_frame
        if hook is None:
            self._terminal(request_id, {**failure, "error": "agent permissions not enabled"})
            return
        try:
            answer = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(
                request_id, {**failure, "error": f"agent permissions failed: {type(exc).__name__}"}
            )
            return
        if not isinstance(answer, dict) or answer.get("type") != "agent_permissions":
            answer = {**failure, "error": "agent permissions not enabled"}
        self._terminal(request_id, answer)

    def _handle_memory_transfer(self, request_id: str, payload: dict) -> None:
        """Hand ``memory_import`` / ``memory_export`` to the host's agent hook
        and send its ``memory_transfer`` as the terminal. Never a bare
        ``error``: the app reads that as the end of a run."""
        agent_id = payload.get("agent_id")
        transfer_id = payload.get("transfer_id")
        failure = {
            "type": "memory_transfer",
            "action": "export" if payload.get("type") == "memory_export" else "import",
            "agent_id": agent_id if isinstance(agent_id, str) else "",
            "transfer_id": transfer_id if isinstance(transfer_id, str) else "",
            "ok": False,
            "error": "memory transfer not enabled",
        }
        hook = self._on_agent_frame
        if hook is None:
            self._terminal(request_id, failure)
            return
        try:
            answer = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(
                request_id, {**failure, "error": f"memory transfer failed: {type(exc).__name__}"}
            )
            return
        if not isinstance(answer, dict) or answer.get("type") != "memory_transfer":
            answer = failure
        self._terminal(request_id, answer)

    def _handle_topic_memory(self, request_id: str, payload: dict) -> None:
        """Hand a topic memory frame to the host's agent hook, off the frame
        loop: a search waits for an embedding. Never a bare ``error``: the app
        reads that as the end of a run."""
        kind = f"{payload['type']}_result"
        failure = {"type": kind, "ok": False, "error": "topic memory not enabled"}
        for key in ("agent_id", "request_id"):
            failure[key] = payload[key] if isinstance(payload.get(key), str) else ""
        hook = self._on_agent_frame
        if hook is None:
            self._terminal(request_id, failure)
            return

        def work() -> None:
            try:
                answer = hook(payload)
            except Exception as exc:  # noqa: BLE001 — an answer, never a dead frame
                answer = {**failure, "error": f"topic memory failed: {type(exc).__name__}"}
            if not isinstance(answer, dict) or answer.get("type") != kind:
                answer = failure
            try:
                self._terminal(request_id, answer)
            except Exception as exc:  # noqa: BLE001
                logger.info("topic memory answer failed: %s", type(exc).__name__)

        threading.Thread(target=work, name=f"topic-memory-{request_id[:8]}", daemon=True).start()

    def _handle_agent_avatar_set(self, request_id: str, payload: dict) -> None:
        """Hand ``agent_avatar_set`` to the host's agent hook (the host keeps
        the file) and send its ``agent_avatar`` as the terminal. Never a bare
        ``error``: the app reads that as the end of a run."""
        agent_id = payload.get("agent_id")
        failure = {
            "type": "agent_avatar",
            "agent_id": agent_id if isinstance(agent_id, str) else "",
            "ok": False,
            "error": "agent avatars not enabled",
        }
        hook = self._on_agent_frame
        if hook is None:
            self._terminal(request_id, failure)
            return
        try:
            answer = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(
                request_id, {**failure, "error": f"agent avatar failed: {type(exc).__name__}"}
            )
            return
        if not isinstance(answer, dict) or answer.get("type") != "agent_avatar":
            answer = failure
        self._terminal(request_id, answer)

    def _handle_host_update(self, request_id: str, payload: dict) -> None:
        """Hand ``host_update`` to the host's agent hook and send its
        ``host_update_status`` as the terminal. Never a bare ``error``."""
        failure = {"type": "host_update_status", "state": "disabled", "error": "updates not enabled"}
        hook = self._on_agent_frame
        if hook is None:
            self._terminal(request_id, failure)
            return
        try:
            answer = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(request_id, {**failure, "error": f"update failed: {type(exc).__name__}"})
            return
        if not isinstance(answer, dict) or answer.get("type") != "host_update_status":
            answer = failure
        self._terminal(request_id, answer)

    def _handle_user_browser_resume(self, request_id: str, payload: dict) -> None:
        """Hand ``user_browser_resume`` to the host's agent hook (the host
        runs the browser broker) and send its ``user_browser_status`` as the
        terminal. Never a bare ``error``: the app reads that as a run's end."""
        failure = {"type": "user_browser_status", "error": "user browser not enabled"}
        hook = self._on_agent_frame
        if hook is None:
            self._terminal(request_id, failure)
            return
        try:
            answer = hook(payload)
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad hook
            self._terminal(
                request_id,
                {**failure, "error": f"user browser resume failed: {type(exc).__name__}"},
            )
            return
        if not isinstance(answer, dict) or answer.get("type") != "user_browser_status":
            answer = failure
        self._terminal(request_id, answer)

    # -- cost per run and weekly budget (docs/WIRE_CONTRACT.md) -----------
    def _current_price_book(self) -> Any:
        """The price list (``PriceBook``) or ``None`` when there is none. A
        callable is read each time, so a list the host re-read applies."""
        book = self._price_book
        if callable(book):
            try:
                book = book()
            except Exception:  # noqa: BLE001 — no price, never a failed run
                return None
        if book is None or not callable(getattr(book, "cost", None)) or not book:
            return None
        return book

    def _price(self, model: str | None, provider: str | None, prompt: int,
               completion: int, cached: int) -> float | None:
        book = self._current_price_book()
        if book is None or not (prompt or completion):
            return None
        try:
            return book.cost(
                model, provider,
                prompt_tokens=prompt, completion_tokens=completion, cached_tokens=cached,
            )
        except Exception:  # noqa: BLE001 — bookkeeping must not mask a result
            return None

    def _price_run(self, run: _Run, timings: Any) -> float | None:
        """What the run's own model calls cost, or ``None`` (no price)."""
        if timings is None:
            return None
        return self._price(
            run.priced_model,
            run.priced_provider,
            int(getattr(timings, "prompt_tokens", 0) or 0),
            int(getattr(timings, "completion_tokens", 0) or 0),
            int(getattr(timings, "cached_tokens", 0) or 0),
        )

    def _usage_sink(self, run: _Run):
        """Where a housekeeping client's call goes: one priced
        ``usage_lines`` row that names this run, written when the call ends
        (also on a background thread after the run)."""
        if not run.run_id:
            return None
        db_path = self._db_path

        def sink(kind: str, model: str | None, provider: str | None, usage: Any) -> None:
            prompt, completion, cached = usage_split(usage)
            if not (prompt or completion):
                return
            eur = self._price(model, provider, prompt, completion, cached)
            with closing(StateStore(db_path)) as store:
                store.add_usage_line(
                    run_id=run.run_id,
                    session_key=run.session_key,
                    kind=kind,
                    model=model,
                    provider=provider,
                    prompt_tokens=prompt,
                    completion_tokens=completion,
                    cached_tokens=cached,
                    cost_eur=eur,
                )

        return sink

    def _agent_of(self, session_key: str) -> str:
        """The agent a session belongs to (the host's key), or the key
        itself when no budget bridge is wired."""
        key_for = getattr(self._budget, "agent_key", None)
        if callable(key_for):
            try:
                return str(key_for(session_key))
            except Exception:  # noqa: BLE001
                pass
        return session_key

    def _agents_of(self, session_keys: set[str]) -> dict[str, str]:
        """:meth:`_agent_of` for many sessions at once. A bridge with
        ``agent_keys`` answers from ONE roster read; an older bridge is asked
        key by key."""
        keys_for = getattr(self._budget, "agent_keys", None)
        if callable(keys_for):
            try:
                found = keys_for(sorted(session_keys))
                return {key: str(found.get(key, key)) for key in session_keys}
            except Exception:  # noqa: BLE001 — fall back to one key at a time
                pass
        return {key: self._agent_of(key) for key in session_keys}

    def _budget_of(self, session_key: str) -> float:
        """The agent's ``budget_weekly`` in euro; 0 = none."""
        get = getattr(self._budget, "budget_weekly", None)
        if not callable(get):
            return 0.0
        try:
            value = float(get(session_key) or 0.0)
        except Exception:  # noqa: BLE001 — a broken store is "no budget"
            return 0.0
        return value if value > 0 else 0.0

    def _spend_since(self, session_key: str, *since: float) -> list[float]:
        """Euro the agent of ``session_key`` spent since each ``since``,
        over every thread of that agent."""
        try:
            with closing(StateStore(self._db_path)) as store:
                maps = [store.spend_by_session(start) for start in since]
        except Exception:  # noqa: BLE001 — no record, no spend
            return [0.0 for _ in since]
        keys = {key for by in maps for key in by}
        agents = self._agents_of(keys | {session_key})
        agent = agents.get(session_key, session_key)
        owned = {key for key in keys if key == session_key or agents.get(key, key) == agent}
        return [sum(eur for key, eur in by.items() if key in owned) for by in maps]

    def _monthly_cap_refusal(self, run: _Run) -> dict | None:
        """The facts of a refusal when the agent or the whole account on this
        host is at its monthly spending cap (CHAT-181), else ``None``. The
        cap is hard: ``budget_override`` does not lift it."""
        caps = getattr(self._budget, "caps_monthly", None)
        if not callable(caps):
            return None
        try:
            agent_cap, account_cap = (float(v or 0.0) for v in caps(run.session_key))
        except Exception:  # noqa: BLE001 — a broken store is "no cap"
            return None
        if agent_cap <= 0 and account_cap <= 0:
            return None
        month = month_start()
        if agent_cap > 0:
            (spent,) = self._spend_since(run.session_key, month)
            if spent >= agent_cap:
                return self._cap_facts(run, spent, agent_cap, month, account=False)
        if account_cap > 0:
            try:
                with closing(StateStore(self._db_path)) as store:
                    spent = sum(store.spend_by_session(month).values())
            except Exception:  # noqa: BLE001 — no record, no spend
                spent = 0.0
            if spent >= account_cap:
                return self._cap_facts(run, spent, account_cap, month, account=True)
        return None

    def _cap_facts(
        self, run: _Run, spent: float, cap: float, month: float, *, account: bool
    ) -> dict:
        logger.info(
            "run=%s session=%s refused: monthly %s cap %.2f EUR reached (%.4f)",
            run.run_id, run.session_key, "account" if account else "agent", cap, spent,
        )
        return {
            "spent": spent, "budget": cap, "week": month,
            "agent": self._agent_of(run.session_key), "monthly": True,
            "message": monthly_cap_refusal_text(spent=spent, cap=cap, account=account),
        }

    def _budget_refusal(self, run: _Run) -> dict | None:
        """The facts of a refusal when the agent is at or over its weekly
        budget and this run may not go over it, else ``None``. Only a task
        the user sent with ``budget_override`` may go over (once). The
        monthly cap (CHAT-181) is checked first and is never overridden."""
        capped = self._monthly_cap_refusal(run)
        if capped is not None:
            return capped
        budget = self._budget_of(run.session_key)
        if budget <= 0:
            return None
        week = week_start()
        (spent,) = self._spend_since(run.session_key, week)
        if spent < budget:
            return None
        if run.origin == ORIGIN_APP and run.budget_override:
            logger.info(
                "run=%s session=%s goes over the weekly budget (%.4f of %.2f EUR): "
                "the user confirmed it",
                run.run_id, run.session_key, spent, budget,
            )
            return None
        return {"spent": spent, "budget": budget, "week": week,
                "agent": self._agent_of(run.session_key)}

    def _refuse_for_budget(self, run: _Run, over: dict) -> None:
        """End a run the weekly budget refused, before it built or spent
        anything: a ``done`` with reason ``budget_exceeded`` and a sentence
        for the user, a closed ``runs`` row, the usual finished hook."""
        request_id, session_key = run.request_id, run.session_key
        message = over.get("message") or budget_refusal_text(
            spent=over["spent"], budget=over["budget"], interactive=run.origin == ORIGIN_APP
        )
        logger.info(
            "run=%s session=%s origin=%s refused: weekly budget %.2f EUR reached (%.4f)",
            run.run_id, session_key, run.origin, over["budget"], over["spent"],
        )
        if not over.get("monthly"):
            # The monthly cap ends the run with its own sentence; a
            # ``budget_warning`` names the WEEKLY budget, so it is not sent.
            self._notify_budget(run, request_id, BUDGET_EXCEEDED, over)
        stamps: dict[str, Any] = {}
        if run.run_id:
            try:
                with closing(StateStore(self._db_path)) as store:
                    store.finish_run(
                        run.run_id,
                        reason=REASON_BUDGET_EXCEEDED,
                        final_answer=message,
                        iterations=0,
                        tokens_spent=0,
                    )
                    stamps = run_stamp_fields(store.get_run(run.run_id))
            except Exception:  # noqa: BLE001 — bookkeeping must not block the answer
                stamps = {}
        # A refused automation run ends on the host like a failed one.
        automation_result = self._finish_automation(run, ok=False)
        self._stop_beat(request_id)
        self._terminal(
            request_id,
            done_payload(
                final_answer=message,
                reason=REASON_BUDGET_EXCEEDED,
                iterations=0,
                tokens_spent=0,
                run_id=run.run_id,
                run_stamps=stamps,
                host_notified=run.origin in UNATTENDED_ORIGINS,
                session_key=session_key,
                automation_result=automation_result,
            ),
        )
        self._forget(request_id)
        self._call_hook(
            self._on_run_finished,
            self._run_summary(
                run,
                reason=REASON_BUDGET_EXCEEDED,
                final_answer=message,
                automation_result=automation_result,
            ),
        )

    def _refuse_restricted_for_budget(self, run: _Run, over: dict) -> None:
        """End a restricted mail run the weekly budget refused, the way that
        run ends on a failure: a closed ``runs`` row without an answer and
        the finished hook. No frame on its request id, no ``budget_warning``
        and no push: nobody watches that stream (docs/AGENT_MAIL.md §7)."""
        logger.info(
            "run=%s session=%s origin=%s refused: weekly budget %.2f EUR reached (%.4f)",
            run.run_id, run.session_key, run.origin, over["budget"], over["spent"],
        )
        if run.run_id:
            try:
                with closing(StateStore(self._db_path)) as store:
                    store.finish_run(
                        run.run_id,
                        reason=REASON_BUDGET_EXCEEDED,
                        final_answer=None,
                        iterations=0,
                        tokens_spent=0,
                    )
            except Exception:  # noqa: BLE001 — bookkeeping must not kill the worker
                pass
        automation_result = self._finish_automation(run, ok=False)
        self._forget(run.request_id)
        self._call_hook(
            self._on_run_finished,
            self._run_summary(
                run,
                reason=REASON_BUDGET_EXCEEDED,
                final_answer=None,
                automation_result=automation_result,
            ),
        )

    def _check_budget(self, run: _Run, request_id: str) -> None:
        """After a run: warn once when the agent's week reached 80 % or
        100 % of its budget. Best effort."""
        try:
            budget = self._budget_of(run.session_key)
            if budget <= 0:
                return
            week = week_start()
            (spent,) = self._spend_since(run.session_key, week)
            level = budget_state(spent, budget)
            if level == BUDGET_OK:
                return
            self._notify_budget(
                run, request_id, level,
                {"spent": spent, "budget": budget, "week": week,
                 "agent": self._agent_of(run.session_key)},
            )
        except Exception:  # noqa: BLE001 — a warning must not take a run down
            logger.debug("budget check failed", exc_info=True)

    def _notify_budget(self, run: _Run, request_id: str, level: str, over: dict) -> None:
        """One ``budget_warning`` per agent, level and week: on the run's
        stream, and to the host's ``notify`` (the push)."""
        bridge = self._budget
        first = getattr(bridge, "first_notice", None)
        if callable(first):
            try:
                if not first(over["agent"], over["week"], level):
                    return
            except Exception:  # noqa: BLE001
                return
        payload = budget_warning_payload(
            agent_id=over["agent"],
            session_key=run.session_key,
            level=level,
            spent_eur=over["spent"],
            budget_eur=over["budget"],
            week_starts_at=over["week"],
        )
        try:
            self._event(request_id, payload)
        except Exception:  # noqa: BLE001 — no stream, the push still goes
            pass
        notify = getattr(bridge, "notify", None)
        if callable(notify):
            try:
                notify({**payload, "origin": run.origin, "run_id": run.run_id})
            except Exception as exc:  # noqa: BLE001
                logger.info("budget push failed: %s", type(exc).__name__)

    def _status_cost(self, session_key: str, rows: list[dict]) -> dict | None:
        """The ``cost`` block of ``agent_status``: this thread's total and
        last run, the agent's today and this week, and its budget. Absent
        when nothing was ever priced for the agent and it has no budget."""
        budget = self._budget_of(session_key)
        today_at, week_at = day_start(), week_start()
        session_total, today, week = self._spend_since(session_key, 0.0, today_at, week_at)
        try:
            with closing(StateStore(self._db_path)) as store:
                own = store.spend_by_session(0.0).get(session_key)
                last_eur = None
                for row in reversed(rows):
                    run_id = row.get("run_id")
                    if not run_id:
                        continue
                    block = cost_block(store.usage_lines(str(run_id)))
                    if block and "eur" in block:
                        last_eur = block["eur"]
                    break
        except Exception:  # noqa: BLE001 — no record, no block
            return None
        if not session_total and not budget and self._current_price_book() is None:
            return None
        body: dict[str, Any] = {
            "currency": CURRENCY,
            "session_total": round_eur(own or 0.0),
            "today": round_eur(today),
            "week": round_eur(week),
            "week_starts_at": week_at,
        }
        if last_eur is not None:
            body["last_run"] = last_eur
        if budget > 0:
            body["budget_weekly"] = budget
            body["budget_state"] = budget_state(week, budget)
        return body

    # -- agent status (docs/WIRE_CONTRACT.md, "Agent status") -------------
    def _handle_agent_status(self, request_id: str, payload: dict) -> None:
        """Answer one ``agent_status`` request with measured figures only."""
        session_key = str(payload.get("session_key") or "default")
        self._terminal(request_id, self._agent_status(session_key))

    def _push_agent_status(self, request_id: str, session_key: str) -> None:
        """Send the session's status on a stream that is still open.

        Fired after a run ends, so the panel's figures move with the work
        instead of only when the user reopens it. Best effort: a status frame
        must never be able to take a run down.
        """
        try:
            self._event(request_id, self._agent_status(session_key))
        except Exception:  # noqa: BLE001 — telemetry, not the result
            pass

    def _agent_status(self, session_key: str) -> dict:
        """The measured state of one session: model, spend, clock, sandbox.

        Every figure comes from a record of something that happened — the
        ``runs`` rows of this session and the sandbox this executor really
        handed that session. A block that cannot be measured is left out of the
        frame entirely, so the app never has to guess whether a zero is a zero.
        """
        rows = self._session_runs(session_key)
        model = self._status_model(session_key, rows)
        tokens = self._status_tokens(rows)
        runtime = self._status_runtime(rows)
        return agent_status_payload(
            session_key=session_key,
            model=model,
            tokens=tokens,
            runtime=runtime,
            sandbox=self._status_sandbox(session_key),
            cost=self._status_cost(session_key, rows),
        )

    def _session_runs(self, session_key: str) -> list[dict]:
        """Every ``runs`` row of one session, oldest first.

        Read straight off the state file: the aggregate is a read of a table the
        wire contract already defines, and a failed read means "no figures",
        never a failed frame.
        """
        if not self._db_path or not os.path.exists(self._db_path):
            return []
        try:
            with closing(sqlite3.connect(self._db_path)) as conn:
                conn.row_factory = sqlite3.Row
                cursor = conn.execute(
                    "SELECT run_id, state, tokens_spent, started_at, finished_at, model, "
                    "provider, reasoning_effort FROM runs WHERE session_key=? "
                    "ORDER BY started_at, rowid",
                    (session_key,),
                )
                return [dict(row) for row in cursor.fetchall()]
        except sqlite3.Error:
            return []

    def _status_model(self, session_key: str, rows: list[dict]) -> dict | None:
        """What this session last ran on.

        The run row is the first answer: it is what the task asked for. A task
        that named nothing has NULL there, and then the answer is the client the
        executor really built for that session's last run — recorded as it was
        built, so no model is ever constructed just to fill a status frame.
        ``None`` when the session has never run: the panel then shows no model
        rather than a guess.
        """
        stored = self._agent_model(session_key)
        if stored is not None:
            return {**stored, "source": "agent"}
        for row in reversed(rows):
            model_id = row.get("model")
            if model_id:
                body = {"id": str(model_id), "source": "run"}
                if row.get("provider"):
                    body["provider"] = str(row["provider"])
                if row.get("reasoning_effort"):
                    body["reasoning_effort"] = str(row["reasoning_effort"])
                return body
        observed = self._model_identities.get(session_key)
        return dict(observed) if observed else None

    def _note_model_identity(self, session_key: str, client: Any) -> None:
        """Remember what a session's run actually ran on.

        Called once per task with the client the executor built, so the status
        frame can name the host's default model without building a second one.
        A client that exposes no id (a mock) records nothing.
        """
        model_id = getattr(client, "model_id", None)
        if not model_id:
            return
        body: dict[str, Any] = {"id": str(model_id), "source": "run"}
        provider = getattr(client, "provider_slug", None)
        if provider:
            body["provider"] = str(provider)
        effort = getattr(client, "reasoning_effort", None)
        if effort:
            body["reasoning_effort"] = str(effort)
        self._model_identities[session_key] = body

    @staticmethod
    def _status_tokens(rows: list[dict]) -> dict | None:
        """What the session has spent, summed off the runs it really made.

        ``None`` when the session has no run at all: an empty thread has not
        spent zero tokens, it has spent nothing that was ever measured.
        """
        if not rows:
            return None
        total = sum(int(row.get("tokens_spent") or 0) for row in rows)
        last = int(rows[-1].get("tokens_spent") or 0)
        return {"total": total, "runs": len(rows), "last_run": last}

    @staticmethod
    def _status_runtime(rows: list[dict]) -> dict | None:
        """The session's clock: when it first ran, and how long it has worked.

        ``active_seconds`` is time the agent was actually running, summed over
        its runs — not wall-clock since the thread was opened, which would only
        measure how long ago the user first said hello.
        """
        if not rows:
            return None
        now = time.time()
        started = min(float(row.get("started_at") or now) for row in rows)
        active = 0.0
        running = False
        current = 0.0
        for row in rows:
            begin = float(row.get("started_at") or 0.0)
            end = row.get("finished_at")
            if end is None:
                if row.get("state") == "running" and begin:
                    running = True
                    current = max(0.0, now - begin)
                    active += current
                continue
            active += max(0.0, float(end) - begin)
        body = {
            "started_at": started,
            "active_seconds": active,
            "runs": len(rows),
            "running": running,
        }
        if running:
            body["current_seconds"] = current
        return body

    def _status_sandbox(self, session_key: str) -> dict | None:
        """The box this session runs in — the per-agent container, or the local
        directory (§6, bead cowork-jo2). It is what makes "one container per
        agent" visible instead of merely claimed."""
        try:
            env = self._environment_for(session_key)
        except Exception:  # noqa: BLE001 — no box to name
            return None
        workspace = getattr(env, "workspace", None)
        container = getattr(env, "container_name", None)
        body: dict[str, Any] = {"kind": "docker" if container else "local"}
        if container:
            body["container"] = str(container)
            container_id = getattr(env, "container_id", None)
            if container_id:
                body["container_id"] = str(container_id)[:12]
        if workspace:
            body["workspace"] = str(workspace)
        # ``--sandbox auto`` fell back to local (bead B10): the app must be
        # able to say that this agent runs without a container.
        if getattr(env, "sandbox_fallback", False) is True:
            body["fallback"] = True
            body["requested"] = "auto"
        if not container and getattr(env, "isolated", False) is True:
            body["isolation"] = "bwrap"
        return body

    def _handle_skills_frame(self, kind: str, request_id: str, payload: dict) -> None:
        root = (
            str(Path(self._workspace) / SKILLS_DIRNAME) if self._workspace else None
        )
        try:
            with closing(SkillSettingsStore(self._db_path)) as settings:
                if kind == "skill_control":
                    body = apply_skill_control(
                        root,
                        settings,
                        name=payload.get("name"),
                        action=payload.get("action"),
                        seed_root=self._skills_seed_root,
                    )
                else:
                    body = skills_inventory(
                        root, settings=settings, seed_root=self._skills_seed_root
                    )
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad store
            self._terminal(request_id, error_payload(f"skills frame failed: {type(exc).__name__}"))
            return
        self._terminal(request_id, skills_list_payload(body["skills"], body["errors"]))

    # -- skill proposals (docs/WIRE_CONTRACT.md, "Skill proposals") -------
    def _user_saved_sink(self, request_id: str, run: "_Run", session_key: str):
        """The loop's ``user_row_observer``: one live ``user_saved`` frame with
        the stored prompt row's id (docs/WIRE_CONTRACT.md, "Checkpoints,
        rewind and fork")."""

        def sink(mid: int) -> None:
            # Research #107: from here on the prompt is in the thread, so a
            # crash no longer needs to give it back.
            run.user_mid = int(mid)
            self._record_user_mid(run)
            self._event(
                request_id,
                {"type": "user_saved", "user_mid": int(mid), "session_key": session_key},
            )

        return sink

    def _record_user_mid(self, run: "_Run") -> None:
        if not run.run_id or run.user_mid is None:
            return
        try:
            with closing(StateStore(self._db_path)) as store:
                store.set_run_user_mid(run.run_id, run.user_mid)
        except Exception:  # noqa: BLE001 — bookkeeping must not fail a run
            pass

    def _give_back_input(self, run: "_Run") -> bool:
        """Research #107: the run ended before its first model step. Make sure
        the user's prompt is in the thread, unanswered, so the next run of the
        thread reads it, and return True (the ``done`` then says
        ``input_returned``). False for input the user did not type (a goal
        round, a schedule, a mail own their retry)."""
        if _input_owner(run) != ORIGIN_APP_INPUT:
            return False
        if run.user_mid is not None:
            return True  # the loop wrote it; it stays, unanswered
        try:
            with closing(StateStore(self._db_path)) as store:
                sid = store.route(run.session_key)
                run.user_mid = store.append_message(
                    sid,
                    "user",
                    {
                        "role": "user",
                        "content": self._scrub_text(run.prompt),
                        "returned": RETURNED_BEFORE_START,
                    },
                )
        except Exception as exc:  # noqa: BLE001 — the error still reaches the app
            logger.info("give back of a prompt failed: %s", type(exc).__name__)
            return False
        self._record_user_mid(run)
        return True

    def _skill_proposal_sink(self, request_id: str, run: "_Run", session_key: str):
        """The ``propose_skill`` sink of one run, or ``None`` for a run that
        must not offer one (the restricted run of an unknown mail)."""
        if run.profile is not None:
            return None
        return _SkillProposalSink(self, request_id, run, session_key)

    def _handle_skill_proposal_decision(self, request_id: str, payload: dict) -> None:
        try:
            with closing(SkillProposalStore(self._db_path)) as store:
                result = decide_skill_proposal(
                    store,
                    proposal_id=payload.get("proposal_id"),
                    accept=payload.get("accept"),
                    name=payload.get("name"),
                    description=payload.get("description"),
                    body=payload.get("body"),
                    vault=(
                        self._secret_scrubber.scrub_obj
                        if self._secret_scrubber is not None
                        else None
                    ),
                )
                # A decided card replays decided: the outcome is patched into the
                # persisted ``skill_proposal`` row, like an approval's.
                row = store.get(result["proposal_id"]) if result["proposal_id"] else None
            if row is not None and row.get("event_mid") and row["status"] != "pending":
                with closing(StateStore(self._db_path)) as state:
                    state.update_event(
                        int(row["event_mid"]),
                        {
                            "status": row["status"],
                            "decided_at": row.get("decided_at"),
                            "saved_name": row["name"] if row["status"] == "saved" else None,
                        },
                    )
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive a bad store
            self._terminal(
                request_id, error_payload(f"skill proposal failed: {type(exc).__name__}")
            )
            return
        self._terminal(request_id, skill_proposal_result_payload(result))

    def _handle_run_ack(self, payload: dict) -> None:
        # docs/WIRE_CONTRACT.md, ``run_ack``: ``visible`` says the user sees
        # it on that device (only such an ack stops the host's push), and an
        # ack may name an approval card or a key request instead of a run.
        ack: dict = {}
        for key in ("device_id", "approval_id", "secret_request_id"):
            value = payload.get(key)
            if isinstance(value, str) and value:
                ack[key] = value
        if isinstance(payload.get("visible"), bool):
            ack["visible"] = payload["visible"]
        run_id = payload.get("run_id")
        if isinstance(run_id, str) and run_id:
            ack["run_id"] = run_id
        if isinstance(run_id, str) and run_id and ack.get("visible") is not False:
            # Rendered where nobody looks is not "seen": the next replay
            # still says ``while_away``.
            try:
                with closing(StateStore(self._db_path)) as store:
                    store.mark_run_seen(run_id)
            except Exception:  # noqa: BLE001 — an ack is best-effort
                pass
        if "run_id" not in ack and "approval_id" not in ack and "secret_request_id" not in ack:
            return
        self._call_hook(self._on_run_ack, ack)

    def _call_hook(self, hook: Callable[[dict], None] | None, payload: dict) -> None:
        """Call an optional host hook. A raising hook is swallowed: a notifier
        or a token refresh must never take the serve loop or a run down.

        The payload passes the secret scrubber first (docs/WIRE_CONTRACT.md,
        "Secrets"): a run summary carries the prompt and the answer, and a
        host-side consumer (a notifier, an automation log) must not be the one
        place a value slips through."""
        if hook is None:
            return
        scrubber = self._secret_scrubber
        if scrubber is not None and isinstance(payload, dict):
            payload = scrubber.scrub_obj(payload)
        try:
            hook(payload)
        except Exception:  # noqa: BLE001 — hooks are observers, not owners
            pass

    # -- transcript replay (server is the truth) -------------------------
    def _handle_replay(self, request_id: str, payload: dict) -> None:
        """Re-stream one thread's whole stored transcript to a reconnecting client.

        The server holds the authoritative transcript (see
        ``docs/PRODUCT_PHILOSOPHY``). A fresh or reinstalled client has no local
        copy, so it sends one ``replay`` frame and gets the thread back as the SAME
        ``user`` / ``delta`` / ``tool`` events a live run streams, each marked
        ``replay``. The stream closes with a ``done`` so the client leaves its
        loading state; the ``done`` is marked ``replay`` and its ``reason`` is
        ``replay``, so nothing reads it as a finished or a stopped run.

        Read only, so it runs on the serve thread and never touches the task
        worker or the shared session that a live run uses. A separate
        :class:`StateStore` opens on this thread (SQLite connections are not shared
        across threads); WAL lets it read while a task writes. Any failure ends the
        stream with an ``error`` instead of killing the serve loop.
        """
        session_key = str(payload.get("session_key", "default"))
        # The client that showed a question card may be gone; the countdown
        # runs again until the reconnected app reports the card visible.
        self._reset_question_visibility(session_key)
        # The replay cursor (docs/WIRE_CONTRACT.md): a client that already holds
        # the thread up to a message id asks only for what came after it.
        try:
            after_id = max(0, int(payload.get("after_id") or 0))
        except (TypeError, ValueError):
            after_id = 0
        # Replay paging (docs/WIRE_CONTRACT.md, Bead cowork-axx): ``limit`` asks
        # for the newest N turn rows of the window only; ``before_id`` caps the
        # window for the next, older page. Absent = the whole window, as before.
        try:
            before_id = max(0, int(payload.get("before_id") or 0))
        except (TypeError, ValueError):
            before_id = 0
        try:
            limit = max(0, int(payload.get("limit") or 0))
        except (TypeError, ValueError):
            limit = 0
        has_more = False
        page_after_id = after_id
        try:
            store = StateStore(self._db_path)
        except Exception as exc:  # noqa: BLE001 — a bad db must not wedge serving
            self._terminal(
                request_id, error_payload(f"replay failed: {type(exc).__name__}")
            )
            return
        # Replay and a live run's stream never interleave: the emit lock is held
        # across the whole emission, so a turn persisted while this replay runs
        # is not sent twice (once here, once live). A large thread costs the
        # worker a few hundred milliseconds of back-pressure, which is bounded.
        with self._emit_lock:
            try:
                session_id = store.route(session_key)
                # First the state header: is a run for this thread in flight?
                self._event(request_id, self._run_state_for(store, session_key))
                if before_id == 0:
                    # A reconnecting app also gets every rotated MCP credential it
                    # has not acknowledged yet (docs/WIRE_CONTRACT.md, mcp_credentials).
                    self._flush_pending_mcp_credentials(session_key, request_id)
                    # ...and every ``secret_request`` a run in this thread is still
                    # waiting on: the frame was never a row, so this is how a
                    # reconnect mid-request shows the dialog again. An OLDER page
                    # (``before_id``) is not a reconnect: nothing pending to flush.
                    self._flush_pending_secret_requests(session_key, request_id)
                page_after_id, has_more = store.replay_page_bounds(
                    session_id, after_id=after_id, before_id=before_id, limit=limit
                )
                events = store.replay_events(
                    session_id, after_id=page_after_id, before_id=before_id
                )
                terminals = store.run_terminals(
                    session_key, after_id=page_after_id, before_id=before_id
                )
                # Merge by message id so a run's terminal comes right after its
                # last turn. Same id: the turn first, then the terminal.
                merged = sorted(
                    [(int(e.get("mid", 0)), 0, i, e) for i, e in enumerate(events)]
                    + [(int(t.get("mid", 0)), 1, i, t) for i, t in enumerate(terminals)],
                    key=lambda item: (item[0], item[1], item[2]),
                )
                for _, _, _, event in merged:
                    self._event(request_id, event)
            except Exception as exc:  # noqa: BLE001 — report, do not crash the thread
                self._terminal(
                    request_id, error_payload(f"replay failed: {type(exc).__name__}")
                )
                return
            finally:
                try:
                    store.close()
                except Exception:  # noqa: BLE001 — cleanup must not mask the result
                    pass
            # Close the stream the way a live run does. ``reason: replay`` is the
            # history-end marker: the client renders nothing for it and never
            # mistakes it for a finished or a stopped run.
            marker: dict[str, Any] = {
                **done_payload(final_answer=None, reason="replay", iterations=0),
                "replay": True,
            }
            if limit > 0 or before_id > 0:
                # Replay paging: where this page starts and whether an older one
                # exists. ``oldest_mid`` is the row to ask ``before_id`` for.
                marker["has_more"] = has_more
                marker["oldest_mid"] = page_after_id + 1
                if before_id > 0:
                    marker["before_id"] = before_id
            self._terminal(request_id, marker)

    def _run_state_for(self, store: StateStore, session_key: str) -> dict:
        """``run_state`` with the agent-mode fields (docs/WIRE_CONTRACT.md,
        "Goal mode", "Plan mode", "Todo list") and the live run's ``source``."""
        payload = self._run_state_core(store, session_key)
        payload.update(self._modes_state(store, session_key))
        with self._runs_lock:
            live = next(
                (r for r in self._runs.values() if r.session_key == session_key), None
            )
        source = source_for_origin(live.origin) if live is not None else None
        if source:
            payload["source"] = source
        return payload

    def _run_state_core(self, store: StateStore, session_key: str) -> dict:
        """The ``run_state`` header of a replay: ``running`` when a run for the
        session is queued or in flight here, else ``idle``. The registry is the
        live truth; the store covers a run this process recorded but has since
        forgotten (it never does today, but the order of checks is safe)."""
        live: _Run | None = None
        with self._runs_lock:
            for run in self._runs.values():
                if run.session_key == session_key:
                    live = run
                    break
        if live is not None:
            return run_state_payload(
                session_key,
                "running",
                run_id=live.run_id,
                started_at=live.started_at,
                prompt=live.prompt,
                browser_open=self._browser_open,
                vnc_available=self._vnc_available(session_key),
                browser_target=self._browser_target_name(session_key),
            )
        latest = store.latest_run(session_key)
        if latest is not None and latest.get("state") == "running":
            return run_state_payload(
                session_key,
                "running",
                run_id=latest.get("run_id"),
                started_at=latest.get("started_at"),
                prompt=latest.get("prompt"),
                browser_open=self._browser_open,
                vnc_available=self._vnc_available(session_key),
                browser_target=self._browser_target_name(session_key),
            )
        payload = run_state_payload(
            session_key, "idle", browser_open=self._browser_open,
            vnc_available=self._vnc_available(session_key),
            browser_target=self._browser_target_name(session_key),
        )
        # Research #116: how the session's latest run ended, so an app whose
        # live terminal was lost (a host restart) says why instead of "lost".
        if latest is not None and latest.get("state") in ("finished", "failed", "incomplete"):
            reason, error = run_end_reason(latest)
            last_run: dict[str, Any] = {
                "run_id": latest.get("run_id"),
                "state": latest.get("state"),
                "reason": reason,
            }
            if error:
                last_run["error"] = error
            if latest.get("finished_at") is not None:
                last_run["finished_at"] = latest.get("finished_at")
            payload["last_run"] = last_run
        return payload

    def _browser_target_name(self, session_key: str | None) -> str:
        """``user_browser`` or ``sandbox``: which browser this agent drives."""
        try:
            return USER_BROWSER if self._uses_user_browser(session_key) else SANDBOX_BROWSER
        except Exception:  # noqa: BLE001 — a header must never fail on this
            return SANDBOX_BROWSER

    def _vnc_available(self, session_key: str | None = None) -> bool:
        """A current sandbox browser can be viewed; VNC is started on demand.

        Never advertise the user's extension browser or a local/headless host.
        This does not start a container, browser, or VNC process.

        The last question is asked of the display itself: is a browser window
        ON it right now? The MCP server owns the Chromium and takes it down
        with its own session, so ``_browser_open`` — which is derived from the
        agent's tool calls — outlives the window it describes. Advertising a
        screen that is not there is what made "take over" open a black page
        (bead cowork-tf1u).
        """
        if not self._browser_open or not self._browser_mcp or self._uses_user_browser(session_key):
            return False
        env = self._environment_for(session_key)
        binary = getattr(getattr(env, "_cli", None), "binary", None)
        container = getattr(env, "container_id", None)
        if binary and container and self._browser_window_present(
            str(binary), str(container)
        ):
            return True
        # The asking session's own box has nothing on it under that name. Its
        # own browser server may still run in a box the session's manager
        # drives. A peer agent's box never counts: its screen is not this
        # agent's screen (bead chuk_chat-26ge).
        for prefix, box, _manager in self._browser_server_targets(
            session_key, str(container or "")
        ):
            if box == container:
                continue  # already asked, and it said no
            if self._browser_window_present(prefix[0], box):
                return True
        return False

    #: How long a window probe is trusted. A run asks for the header on every
    #: replay and every state change; the display does not move that fast.
    BROWSER_WINDOW_TTL_S = 3.0

    #: Count the PAGES on the sandbox display, not the windows. Chromium maps
    #: two helpers next to every page — a 1x1 window and a 10x10 one called
    #: "Chromium clipboard" — and neither carries a WM_CLASS. Matching the
    #: class field (the quoted pair at the end of an ``xwininfo -children``
    #: line) counts the real page and skips the helpers, which is why a display
    #: with nothing on it no longer claims a browser (measured in a live
    #: container: 2 windows by name, 1 by class, for one open page).
    BROWSER_WINDOW_COUNT_SH = (
        'DISPLAY=${AGENTS_BROWSER_DISPLAY:-:99} xwininfo -root -children '
        "2>/dev/null | grep -Eci '\\(\"[^\"]*[Cc]hrom'; exit 0"
    )

    def _browser_windows(self, binary: str, container: str) -> int | None:
        """How many browser pages are on that box's display, or ``None``.

        ``None`` is "could not tell" (no xwininfo in the image, docker refusing,
        container gone) and must never be read as "no browser": it is the
        answer an older image gives, and it may not take a working screen away.
        """
        argv = [
            binary, "exec", container, "sh", "-lc", self.BROWSER_WINDOW_COUNT_SH,
        ]
        try:
            proc = subprocess.run(argv, capture_output=True, text=True, timeout=8)
        except Exception:  # noqa: BLE001 — a probe that cannot run proves nothing
            return None
        out = (proc.stdout or "").strip()
        if proc.returncode != 0 or not out.isdigit():
            return None
        count = int(out)
        self._browser_window_probe[container] = (time.time(), count > 0)
        return count

    def _browser_window_present(self, binary: str, container: str) -> bool:
        """Is a browser window mapped on that box's display right now?

        One ``xwininfo`` per box per :data:`BROWSER_WINDOW_TTL_S`, so a burst of
        headers costs one probe. A probe that cannot run at all answers with
        what the tool calls said, so an older image is no worse off than before.
        """
        now = time.time()
        cached = self._browser_window_probe.get(container)
        if cached is not None and now - cached[0] < self.BROWSER_WINDOW_TTL_S:
            return cached[1]
        count = self._browser_windows(binary, container)
        return True if count is None else count > 0

    def _set_browser_open(
        self, open_: bool, request_id: str, session_key: str | None = None
    ) -> None:
        """Record the browser state; on a change, tell the app once
        (``browser_view`` ``opened`` / ``closed`` on the stream that learned it)."""
        with self._vnc_lock:
            # A second agent opening its browser is a new screen offer, even
            # when the previous agent left its own window open.
            if self._browser_open == open_ and self._browser_last_session == session_key:
                return
            self._browser_open = open_
            self._browser_last_session = session_key
            # The window came or went; the cached probes are about the old world.
            self._browser_window_probe.clear()
        if request_id:
            self._event(request_id, browser_view_payload(
                "opened" if open_ else "closed",
                vnc_available=self._vnc_available(session_key),
            ))

    # -- live browser view (§9.1) ----------------------------------------
    def _handle_browser_kind(self, kind: str, request_id: str, payload: dict) -> bool:
        """Dispatch the live-view frames. Returns False for other kinds.

        `browser_start` is handed to its own thread: bringing x11vnc up can take
        seconds and must not stall `stop` and every other frame behind it. The
        generation counter lets a later stop/start win over a start still in
        flight (see `_vnc_start`).
        """
        if kind == "browser_start":
            with self._vnc_lock:
                self._vnc_generation += 1
                generation = self._vnc_generation
            threading.Thread(
                target=self._vnc_start,
                args=(request_id, payload, generation),
                name="vnc-start",
                daemon=True,
            ).start()
            return True
        if kind == "browser_stop":
            with self._vnc_lock:
                self._vnc_generation += 1
            self._vnc_teardown(reason="stopped")
            return True
        if kind == "browser_data":
            self._vnc_feed(payload)
            return True
        if kind == "browser_inspect":
            self._inspect_browser(request_id, payload)
            return True
        return False

    def _inspect_browser(self, request_id: str, payload: dict) -> None:
        """One paired user's click. Never start a browser or use another thread's."""
        key = payload.get("session_key")
        stream = payload.get("inspection_stream")
        pick = payload.get("selection_id")
        function = pick_function(payload.get("x"), payload.get("y"))
        if not isinstance(pick, str) or not 1 <= len(pick) <= 64:
            return

        def finish(selector: str | None = None) -> None:
            self._terminal(request_id, {
                "type": "browser_inspected", "selection_id": pick, "selector": selector,
            })

        with self._vnc_lock:
            route, bridge = self._vnc_route, self._vnc
            generation = self._vnc_generation
        if (not self._browser_mcp or not function or not isinstance(key, str) or not key
                or not bridge or not route or route[2:] != (stream, key)
                or not self._inspection_lock.acquire(blocking=False)):
            finish()
            return

        def inspect() -> None:
            selector = None
            try:
                if self._uses_user_browser(key):
                    return
                for _, box, manager in self._browser_server_targets(key, route[1], inspect=True):
                    if box != route[1]:
                        continue
                    # The normal MCP call path applies the login vault's guard.
                    result = manager.call("playwright", "browser_evaluate", {"function": function})
                    with self._vnc_lock:
                        if self._vnc is bridge and self._vnc_generation == generation:
                            selector = picked_selector(result)
                    break
            except Exception:  # noqa: BLE001 — no page or tool errors in the draft
                pass
            finally:
                self._inspection_lock.release()
                finish(selector)

        threading.Thread(target=inspect, name="browser-inspect", daemon=True).start()

    def _vnc_exec_prefix(
        self, session_key: str | None = None
    ) -> tuple[list[str], str] | None:
        """`docker exec` prefix + container id for that agent's box, or None.

        None means the sandbox is not the docker backend (nothing to watch) or
        the container could not be realized. Forces the container live first,
        because `container_id` is None until the first command runs.

        ``session_key`` names the agent whose box is meant: every agent has its
        own container, so a live view must never open a peer's.
        """
        env = self._environment_for(session_key)
        cli = getattr(env, "_cli", None)
        binary = getattr(cli, "binary", None)
        if binary is None or not hasattr(env, "container_id"):
            return None
        try:
            result = env.run_bash("true", internal=True)  # realize the container
            if result is not None and not result.ok:
                return None
        except Exception:  # noqa: BLE001 — no container, no view; caller reports
            return None
        cid = getattr(env, "container_id", None)
        if not cid:
            return None
        prefix = [binary, "exec", "-i"]
        user = getattr(env, "_user", None)
        if user:
            prefix += ["-u", str(user)]
        return prefix, str(cid)

    def _browser_mcp_entry(self, session_key: str | None = None) -> dict | None:
        """The browser MCP server entry for that agent, or None.

        Two targets, one entry, because the tool names are the same either way
        (``mcp__playwright__browser_*``) and everything downstream — presence,
        replay, the app's button — reads that one transcript:

        ``sandbox`` (the default)
            The Playwright MCP server INSIDE the container over ``docker exec``
            stdio, so the Chromium it launches renders to the container's Xvfb,
            the display x11vnc serves. The agent's browser and the watched
            browser are one process. None on the browser-free base image or when
            the sandbox is not docker.

        ``user_browser``
            ``agents-extension-mcp`` on this machine, talking to the add-on in
            the browser the user already has open. No container is involved, so
            this one also works on the base image and with the local sandbox.
        """
        if self._uses_user_browser(session_key):
            # The host owns the add-on's socket for its whole life and lets one
            # agent hold the browser at a time (user_browser.py).
            broker = _user_browser.shared_broker()
            # Remember WHICH broker heard us: a broker that went away is
            # rebuilt by ``shared_broker``, and the new one needs the listener
            # too, or the user's Stop would no longer stop the run.
            if broker is not None and getattr(self, "_user_browser_listening", None) is not broker:
                broker.add_stop_listener(self._on_user_browser_stop)
                self._user_browser_listening = broker
            return extension_mcp_entry(session_key)
        if not self._browser_mcp:
            return self._local_browser_entry(session_key)
        # No docker here: this runs before the first model call of every task,
        # and a "hi" needs no box (bead chuk_chat-5o8j). The entry names the
        # box by its fixed name; the box browser brings the container up and
        # execs into the real one on the first browser call
        # (:meth:`_prepare_box_launch`).
        named = self._browser_box(session_key)
        if named is None:
            return None
        prefix, box = named  # [binary, "exec", "-i", ("-u", user)?]
        with self._mcp_lock:
            self._box_envs[box] = self._environment_for(session_key)
        return {
            "name": "playwright",
            "command": prefix[0],
            "args": [*prefix[1:], box, self.BROWSER_MCP_LAUNCHER],
        }

    def _local_browser_entry(self, session_key: str | None = None) -> dict | None:
        """The host-side Playwright MCP entry (CHAT-278), or ``None``.

        Its files (screenshots, snapshots) go to the agent's own workspace,
        so the agent can send them on like any other file.
        """
        base = self._local_browser_mcp
        if not base:
            return None
        entry = {**base, "args": list(base.get("args") or [])}
        try:
            workspace = self._workspace_for(session_key)
        except Exception:  # noqa: BLE001 — no workspace: the server's own temp dir
            workspace = None
        if workspace and "--output-dir" not in entry["args"]:
            entry["args"] += ["--output-dir", os.path.join(str(workspace), "browser-output")]
        return entry

    def _seed_local_browser_tools(self, manager: MCPManager | None) -> None:
        """Put the local browser's known tool list into the tool cache, when
        the cache has nothing for it yet (CHAT-265).

        ``MCPManager.start`` waits for a never-seen stdio server in full, and
        ``playwright-mcp`` needs ~4 s to answer: that was the "mcp 4379" of
        the first run on every box. With a cached list the tools are offered
        at once, the process starts in the background (warm for the first
        ``browser_*`` call, which waits for the handshake if it still runs),
        and the server's real list replaces the seed when it answers. A server
        the cache marks as failed is left alone: it keeps dialing in the
        background and joins when it answers. Never raises."""
        base = self._local_browser_mcp
        cache = self._mcp_tool_cache
        if manager is None or not base or not self._local_browser_seed or cache is None:
            return
        try:
            for config in manager.configs:
                if config.name != base.get("name", "playwright"):
                    continue
                if config.command != base.get("command"):
                    continue  # the docker browser or a user's own server
                if config.name in manager.connections:
                    continue  # already started: the cache was read then
                if cache.get(config) or cache.failed(config):
                    continue
                cache.put(
                    config,
                    [
                        MCPToolInfo(
                            name=t["name"],
                            description=str(t.get("description") or ""),
                            schema=t["schema"]
                            if isinstance(t.get("schema"), dict)
                            else {"type": "object", "properties": {}},
                            annotations=t["annotations"]
                            if isinstance(t.get("annotations"), dict)
                            else {},
                        )
                        for t in self._local_browser_seed
                    ],
                )
        except Exception:  # noqa: BLE001 — a cold cache costs one wait, nothing else
            pass

    def _browser_box(
        self, session_key: str | None = None
    ) -> tuple[list[str], str] | None:
        """`docker exec` prefix + box name for that agent's box, or None.

        Like :meth:`_vnc_exec_prefix`, but nothing runs and nothing is created:
        the box is named by its fixed container name (``container_name``), and
        the exec user is the one the box already resolved, or the image's
        ``agents`` user it will resolve to (the browser image has it). The
        entry built from this stays the same before and after the container
        exists, so the session's MCP manager is not rebuilt when it appears.
        """
        env = self._environment_for(session_key)
        binary = getattr(getattr(env, "_cli", None), "binary", None)
        if binary is None or not hasattr(env, "container_id"):
            return None
        box = getattr(env, "container_name", None) or getattr(env, "container_id", None)
        if not box:
            return None
        user = getattr(env, "_user", None)
        if not user and not getattr(env, "_user_resolved", True):
            user = DEFAULT_USER
        prefix = [str(binary), "exec", "-i"]
        if user:
            prefix += ["-u", str(user)]
        return prefix, str(box)

    def _prepare_box_launch(self, box: str, config):
        """The box browser's ``prepare`` hook: bring the box up and return the
        entry as the server is really started, or ``None``.

        Runs on the first browser call (or when the live view opens), never at
        task start. The container is created or started here, its real id and
        exec user replace the name in the entry, and the retired-owner hint is
        added. That hint costs a ``docker ps`` + ``docker inspect`` when the
        profile has a lock; it is asked once per box life (same container, same
        start, same lock) and reused after that.
        """
        from .browser_profile import cached_retired_browser_hostname

        with self._mcp_lock:
            env = self._box_envs.get(box)
        if env is None:
            return config  # not a box this executor named (a test double)
        binary = getattr(getattr(env, "_cli", None), "binary", None) or config.command
        try:
            # Realize the container; the answer is when its PID 1 started,
            # which tells a restarted box from the one we asked about before.
            result = env.run_bash("cat /proc/1/stat", internal=True)
        except Exception:  # noqa: BLE001 — no container, no browser; caller reports
            return None
        if result is not None and not result.ok:
            return None
        cid = getattr(env, "container_id", None)
        if not cid:
            return None
        box_start = _pid1_start(getattr(result, "stdout", "") if result is not None else "")
        prefix = [str(binary), "exec", "-i"]
        user = getattr(env, "_user", None)
        if user:
            prefix += ["-u", str(user)]
        retired = cached_retired_browser_hostname(
            prefix[0], str(cid), getattr(env, "workspace", None), box_start
        )
        if retired:
            prefix += ["-e", f"AGENTS_BROWSER_RETIRED_HOSTNAME={retired}"]
        return dataclass_replace(
            config,
            command=prefix[0],
            args=[*prefix[1:], str(cid), self.BROWSER_MCP_LAUNCHER],
        )

    #: What the app is told while the nudge below brings the browser up. The
    #: wording keeps the "no page open" phrase the app matches on today; the
    #: machine-readable half is ``browser_view.reason`` (``opening``).
    BROWSER_OPENING_MESSAGE = "no page open yet — opening the browser now"
    #: ...and when nothing in this process can open one (``reason`` ``no_browser``).
    BROWSER_CLOSED_MESSAGE = (
        "no page open yet — no browser server is connected to open one"
    )
    #: The launcher every sandbox browser server is exec'd as. Its argv ends
    #: ``<container> agents-browser-mcp``, so a connected server states WHICH
    #: box its Chromium draws in — the one fact that ties a live browser to a
    #: display the view can serve.
    BROWSER_MCP_LAUNCHER = "agents-browser-mcp"

    def _browser_server_targets(
        self, session_key: str | None, container: str, *, inspect: bool = False
    ) -> list[tuple[list[str], str, MCPManager]]:
        """The connected sandbox browser servers of THIS session, as
        ``(prefix, box, manager)``.

        A server that is connected has already brought its box's Xvfb up: the
        launcher starts the display before it execs the MCP server. So this list
        is also the list of boxes that HAVE a display worth serving.

        Only the asking session's own box counts: the box ``container`` names,
        or a box that the session's own MCP manager drives. Every agent has its
        own browser session in its own container, and the live view of one
        agent must never show the browser of another agent (bead
        chuk_chat-26ge: the Mail agent's view showed the only browser that was
        running, which belonged to a different agent). When the session has no
        browser of its own, the list is empty and the view says so.

        Never raises, and never builds anything: two MCP servers on one profile
        is not a thing (``browser-mcp-owner.py`` refuses the second with
        "profile still has a live owner"), so a manager invented here would
        break the next real task instead of helping it.
        """
        with self._mcp_lock:
            exact = self._mcp_managers.get(str(session_key or ""))
            managers = list(self._mcp_managers.values())
            boxes = dict(self._box_browsers)
            envs = dict(self._box_envs)
        found: list[tuple[list[str], str, MCPManager]] = []
        for manager in managers:
            if inspect and manager is not exact:
                continue
            try:
                names = set(browser_servers(manager))
                if not names:
                    continue
                for config in manager.configs:
                    if config.name not in names or not config.command:
                        continue
                    if inspect:
                        connection = manager.connections[config.name]
                        if (config.name != "playwright" or not getattr(connection, "launched", True)
                                or not any(tool.name == "browser_evaluate" for tool in connection.tools)):
                            continue
                    args = list(config.args or [])
                    # `docker exec -i [-u <user>] <box> agents-browser-mcp`.
                    # Anything else is the user's own browser over the
                    # extension bridge: no container, nothing to serve.
                    if len(args) < 2 or args[-1] != self.BROWSER_MCP_LAUNCHER:
                        continue
                    command = config.command
                    # The entry names the box; what is served is the real
                    # container: the one the running server execs into, or
                    # the one the box's sandbox already has. A box with
                    # neither may not exist yet, so nothing runs against it.
                    shared = boxes.get(args[-2])
                    if shared is not None:
                        launched = shared.launched_config
                        if launched is not None:
                            command, args = launched.command, list(launched.args or [])
                        else:
                            env = envs.get(args[-2])
                            cid = getattr(env, "container_id", None) if env is not None else None
                            if not cid:
                                continue
                            args = [*args[:-2], str(cid), args[-1]]
                    found.append(([command, *args[:-2]], args[-2], manager))
            except Exception:  # noqa: BLE001 — an odd manager is simply no target
                continue

        def rank(target: tuple[list[str], str, MCPManager]) -> int:
            _prefix, box, _manager = target
            return 0 if box == container else 1

        # A peer's box is never a target, however live its browser is.
        found = [
            target for target in found
            if (container and target[1] == container) or target[2] is exact
        ]
        found.sort(key=rank)
        seen: set[str] = set()
        unique: list[tuple[list[str], str, MCPManager]] = []
        for prefix, box, manager in found:
            if box in seen:
                continue
            seen.add(box)
            unique.append((prefix, box, manager))
        return unique

    def _nudge_browser_open(
        self, manager: MCPManager, request_id: str, session_key: str | None
    ) -> None:
        """Open the browser GUI on its own thread; never blocks, never raises.

        Off the critical path on purpose: launching Chromium costs a second or
        two and the view must come up now — the window grows into the stream
        that is already running. When the server answers ``ok`` the browser
        state flips, so the app stops saying the browser is closed.
        """

        def work() -> None:
            try:
                opened = open_browser_gui(manager)
            except Exception:  # noqa: BLE001 — a browser that refuses is not an error
                return
            if opened:
                self._set_browser_open(True, request_id, session_key)

        threading.Thread(target=work, name="vnc-browser-open", daemon=True).start()

    def _may_open_browser(self) -> bool:
        """``AGENTS_BROWSER_AUTO_OPEN=0`` is the documented way to keep the
        browser lazy; then the view reports an empty display instead of
        filling it."""
        try:
            return auto_open_enabled()
        except Exception:  # noqa: BLE001 — a view must never die on a switch
            return False

    def _vnc_start(
        self, request_id: str, payload: dict, generation: int | None = None
    ) -> None:
        # ``generation``: the value the dispatcher assigned this start. If a
        # newer start or a stop bumps it while we are still bringing x11vnc up,
        # this start is stale and must not register its bridge.
        if generation is None:
            with self._vnc_lock:
                self._vnc_generation += 1
                generation = self._vnc_generation
        # Only ever one live view; replace any prior one silently.
        self._vnc_teardown(reason="stopped", notify=False)

        # Where the wait before the first picture goes. The user's complaint was
        # "it loads forever" and the only way to answer it is a number per step
        # (bead cowork-c0zd). Measured on a live box the whole block below costs
        # ~300 ms — the seconds were inside x11vnc, not here — so this log is
        # what proves it is still true after a change.
        watch = _Stopwatch()

        session_key = payload.get("session_key")
        prep = self._vnc_exec_prefix(session_key)
        watch.mark("container")
        if prep is None:
            self._event(
                request_id,
                browser_view_payload(
                    "error",
                    message="live view needs the docker sandbox",
                    reason="no_sandbox",
                ),
            )
            return
        prefix, cid = prep

        # WHICH box to watch: only this session's own. A box of the session
        # whose browser server is connected has a display, so it goes first;
        # the asked-for box is the fallback. A peer agent's box is never
        # tried, even when it is the only one with a browser on it (bead
        # chuk_chat-26ge). No own browser means an error with a reason, and
        # the app shows an empty state.
        attempts: list[tuple[list[str], str, MCPManager | None]] = [
            (p, box, manager)
            for p, box, manager in self._browser_server_targets(session_key, cid)
        ]
        if all(box != cid for _p, box, _m in attempts):
            attempts.append((prefix, cid, None))
        watch.mark("targets")

        # Bring x11vnc up on the browser display (idempotent). Exit 3 = that box
        # has no browser display at all, so there is nothing to serve there.
        # Use the FULL prefix: it is [binary, "exec", "-i", ("-u", user)?] and the
        # `-u <user>` pair must stay intact. Slicing it (`prefix[:-1]`) to drop the
        # harmless `-i` also dropped the username when a user was set, producing
        # `docker exec -i -u <cid> agents-vnc-up` — a malformed command that failed
        # with "could not start the VNC server". `-i` on a captured run is a no-op.
        # Per-view VNC secret (§9.1 hardening). The sandbox runs untrusted code
        # as the `agents` user; x11vnc must not be reachable from inside it
        # without a secret. `agents-vnc-up` therefore runs as ROOT and writes
        # the secret to a root-only file that x11vnc re-reads on every client
        # connect (`-passwdfile read:`), so each view gets a fresh secret with
        # no x11vnc restart. The secret reaches the app inside the sealed
        # `started` frame and nowhere else. VNC auth keys are 8 bytes; 8
        # url-safe chars is what x11vnc/DES actually use.
        secret = secrets.token_urlsafe(6)[:8]
        chosen: tuple[list[str], str, MCPManager | None, Any] | None = None
        # What to say if no box answers. The last failure wins, and every one of
        # them names a cause instead of handing the user a chore.
        failure = (
            "no browser open: no sandbox browser is running to watch",
            "no_display",
        )
        for candidate, box, manager in attempts:
            # The box's browser starts on first use: bring it (and the
            # display its launcher starts) up before the view looks.
            self._launch_box_browser(box)
            up = self._vnc_up(candidate, box, secret)
            if up is None:
                failure = (
                    "no browser open: the sandbox could not be reached",
                    "exec_failed",
                )
                continue
            watch.mark("vnc-up")
            if up.returncode == 3:
                failure = (
                    "no browser open: no sandbox browser is running to watch",
                    "no_display",
                )
                continue
            if up.returncode != 0:
                failure = ("could not start the VNC server", "vnc_start_failed")
                continue
            chosen = (candidate, box, manager, up)
            break
        if chosen is None:
            self._event(
                request_id,
                browser_view_payload("error", message=failure[0], reason=failure[1]),
            )
            return
        prefix, cid, nudge, up = chosen

        if self._vnc_open_bridge(
            prefix, cid, request_id, session_key, generation
        ) is None:
            return
        watch.mark("bridge")
        # How many PAGES are on that display? Ask the box directly rather than
        # trust the script's count: `agents-vnc-up` counts every mapped window,
        # so Chromium's 1x1 helper and its 10x10 clipboard window read as a
        # browser — and a script inside an image cannot be fixed for a container
        # that is already running. The script's WINDOWS= line stays as the
        # fallback for a box whose image has no xwininfo.
        windows = self._browser_windows(prefix[0], cid)
        if windows is None:
            windows = _script_window_count(up.stdout)
        watch.mark("windows")
        message = ""
        reason = ""
        if windows == 0:
            # Empty display. Opening the browser is the answer, not a chore for
            # the user: one `browser_tabs list` on the box's own server puts a
            # page on the display, and it grows into the stream that is already
            # running. Only when there is nothing to poke does the view say so
            # — and then it says why.
            if nudge is not None and self._may_open_browser():
                message, reason = self.BROWSER_OPENING_MESSAGE, "opening"
            else:
                message, reason = self.BROWSER_CLOSED_MESSAGE, "no_browser"
                nudge = None
        else:
            nudge = None
        # The display is the ground truth when we have it (-1 = the script could
        # not tell): flip the browser state before `started`, so the app has
        # the verdict by the time it decides whether to show the view.
        if windows is not None and windows >= 0:
            self._set_browser_open(windows > 0, request_id, session_key)
        self._event(
            request_id,
            browser_view_payload(
                "started", message=message, password=secret, reason=reason,
                vnc_available=self._vnc_available(session_key),
                inspection_stream=request_id if session_key else None,
            ),
        )
        logger.info("live browser view start path: %s", watch.report())
        # After `started`, so the view is live before Chromium is asked for, and
        # so an "opened" from the nudge can never overtake the frame that opens
        # the view.
        if nudge is not None:
            self._nudge_browser_open(nudge, request_id, session_key)

    #: The RFB port x11vnc binds inside every sandbox box.
    VNC_PORT = "5900"
    #: How often a dropped pipe is dialled back in before the view is given up,
    #: and how long to wait between tries. A phone under a bridge is offline for
    #: seconds, not milliseconds, so the first retry is immediate (the common
    #: case is a pipe that died for a local reason) and the rest are spaced out.
    VNC_RECONNECT_TRIES = 4
    VNC_RECONNECT_BACKOFF_S = (0.0, 0.3, 1.0, 2.0)

    def _vnc_open_bridge(
        self,
        prefix: list[str],
        cid: str,
        request_id: str,
        session_key: str | None,
        generation: int,
    ) -> _VncBridge | None:
        """Open the socat pipe to x11vnc and register it as THE live view.

        Returns the bridge, or None when it could not be opened (an ``error``
        frame is sent then) or when a newer start/stop won the race while we
        were opening (nothing is sent then — whoever bumped the generation owns
        the view now).
        """
        argv = prefix + [
            cid, "socat", "STDIO", f"TCP:127.0.0.1:{self.VNC_PORT}",
        ]

        def emit(chunk: bytes) -> None:
            self._event(request_id, browser_data_payload(chunk))

        holder: list[_VncBridge] = []

        def on_closed() -> None:
            # The pipe died on its own. That is the user closing the view, the
            # container going away — or the mobile link hiccuping, which is the
            # case that must NOT end the view. Only act if THIS bridge is still
            # the registered one: a late close from a bridge that was already
            # replaced must not kill its successor.
            if not holder:
                return
            self._vnc_recover(holder[0], generation)

        try:
            bridge = _VncBridge(argv, emit=emit, on_closed=on_closed, autostart=False)
        except (OSError, subprocess.SubprocessError) as exc:
            self._event(
                request_id,
                browser_view_payload(
                    "error",
                    message=f"vnc bridge failed: {type(exc).__name__}",
                    reason="bridge_failed",
                ),
            )
            return None
        holder.append(bridge)
        # Register first, THEN start the pump, so an instantly-dying socat is
        # torn down (and reported) instead of lingering as a dead "live" view.
        # Stale start (a stop or a newer start won while x11vnc came up): drop
        # this bridge quietly; whoever bumped the generation owns the view now.
        with self._vnc_lock:
            if generation != self._vnc_generation:
                stale = True
            else:
                stale = False
                self._vnc = bridge
                self._vnc_stream_id = request_id
                self._vnc_framer = _RfbClientFramer()
                self._vnc_route = (list(prefix), cid, request_id, session_key)
        if stale:
            bridge.close()
            return None
        bridge.start()
        return bridge

    def _vnc_recover(self, dead: _VncBridge, generation: int) -> None:
        """A live view's pipe dropped: dial back in instead of going dark.

        "The connection is bad" was, measured, a pipe that died once and stayed
        dead: the executor said ``stopped`` and the app latched its bridge shut,
        so a five-second tunnel cost the whole view (bead cowork-c0zd). x11vnc
        itself survives — it is ``-forever``, it keeps the screen, and the box
        is still there — so the honest answer to a dropped pipe is another pipe.

        The RFB SESSION cannot be resumed: the new x11vnc client starts at the
        version string with fresh zlib streams, so the app has to hand the bytes
        to a NEW RFB client. That is what ``started`` + ``reconnected`` says.
        Until it arrives the app gets ``reconnecting``, whose whole point is
        that nothing was torn down and the last picture still stands.

        Runs on its own thread: it is called from the dying pump's close hook
        and it does seconds of subprocess work.
        """
        with self._vnc_lock:
            mine = self._vnc is dead and generation == self._vnc_generation
            route = self._vnc_route
        if not mine or route is None:
            return
        if not dead.saw_bytes:
            # socat never reached x11vnc, so there was never a view to lose.
            # Retrying would only make the same failure take five seconds
            # longer to report.
            self._vnc_teardown(reason="stopped", expected=dead)
            return
        threading.Thread(
            target=self._vnc_recover_work,
            args=(dead, generation, route),
            name="vnc-recover",
            daemon=True,
        ).start()

    def _vnc_recover_work(
        self,
        dead: _VncBridge,
        generation: int,
        route: tuple[list[str], str, str, str | None],
    ) -> None:
        prefix, cid, request_id, session_key = route
        self._event(
            request_id,
            browser_view_payload(
                "reconnecting",
                message="the live view lost its connection — reconnecting",
                reason="reconnecting",
                vnc_available=self._vnc_available(session_key),
            ),
        )
        for attempt in range(self.VNC_RECONNECT_TRIES):
            delay = self.VNC_RECONNECT_BACKOFF_S[
                min(attempt, len(self.VNC_RECONNECT_BACKOFF_S) - 1)
            ]
            if delay and not self._vnc_sleep(delay, generation):
                return
            with self._vnc_lock:
                if self._vnc is not dead or generation != self._vnc_generation:
                    return  # a stop or a newer start owns the view now
            # Re-arm x11vnc with a FRESH secret. `agents-vnc-up` is idempotent
            # and rewrites the password file that x11vnc re-reads on every
            # connect, so this costs one docker exec (~80 ms measured) and never
            # restarts a healthy server. Exit 3 means the display itself is gone
            # — the browser was closed — and no number of retries brings it back.
            secret = secrets.token_urlsafe(6)[:8]
            up = self._vnc_up(prefix, cid, secret)
            if up is None or up.returncode == 3:
                break
            if up.returncode != 0:
                continue
            with self._vnc_lock:
                if self._vnc is not dead or generation != self._vnc_generation:
                    return
                self._vnc = None  # release the slot for the replacement
                self._vnc_framer = None
            bridge = self._vnc_open_bridge(
                prefix, cid, request_id, session_key, generation
            )
            if bridge is None:
                # Either the slot was taken (nothing to do) or socat refused;
                # put the dead bridge back so the next close hook still matches.
                with self._vnc_lock:
                    if self._vnc is None and generation == self._vnc_generation:
                        self._vnc = dead
                continue
            logger.info("live browser view reconnected after %d attempt(s)", attempt + 1)
            self._event(
                request_id,
                browser_view_payload(
                    "started",
                    message="",
                    password=secret,
                    reason="reconnected",
                    vnc_available=self._vnc_available(session_key),
                    inspection_stream=request_id if session_key else None,
                ),
            )
            return
        self._vnc_teardown(reason="stopped", expected=dead)

    def _vnc_sleep(self, seconds: float, generation: int) -> bool:
        """Wait, but give up the moment a stop or a newer start takes the view."""
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            with self._vnc_lock:
                if generation != self._vnc_generation:
                    return False
            time.sleep(min(0.1, max(0.0, deadline - time.monotonic())))
        return True

    def _vnc_up(
        self, prefix: list[str], box: str, secret: str
    ) -> subprocess.CompletedProcess | None:
        """Run ``agents-vnc-up`` on one box, or None when it could not run.

        Always as ROOT and with the per-view secret: the script writes it to a
        root-only file that x11vnc re-reads on every client connect, so a new
        view (and a reconnect) rotates the secret without restarting x11vnc.
        """
        argv = [
            prefix[0], "exec", "-i", "-u", "root",
            "-e", f"AGENTS_VNC_PASSWD={secret}",
            box, "agents-vnc-up",
        ]
        try:
            return subprocess.run(argv, capture_output=True, timeout=15)  # noqa: S603
        except (OSError, subprocess.SubprocessError):
            return None

    def _vnc_feed(self, payload: dict) -> None:
        # One lock acquisition for both: a teardown between two separate reads
        # could otherwise hand us a bridge without its framer (or vice versa).
        with self._vnc_lock:
            bridge = self._vnc
            framer = self._vnc_framer
        if bridge is None or framer is None:
            return
        raw = payload.get("data")
        if not isinstance(raw, str):
            return
        try:
            data = base64.b64decode(raw, validate=True)
        except (ValueError, TypeError):
            return
        # Mirror the outbound MAX_BROWSER_CHUNK ceiling on the way in: a single
        # RFB client message is tiny (pointer 6 B, key 8 B, a big SetEncodings
        # still well under this), so anything larger is malformed. Tear the
        # view down (fail closed): silently dropping it would leave a hole in
        # the stream that the framer later misreports as "not RFB".
        if len(data) > MAX_BROWSER_CHUNK:
            self._vnc_teardown(reason="error", expected=bridge)
            return
        # Enforce "only RFB protocol" on the way in (see _RfbClientFramer): pass
        # framed protocol messages, drop ClientCutText, and on anything that is
        # not RFB tear the view down instead of piping it into x11vnc.
        safe = framer.feed(data)
        if safe is None:
            self._vnc_teardown(reason="error")
            return
        if safe:
            bridge.feed(safe)

    def _vnc_teardown(
        self,
        *,
        reason: str = "stopped",
        notify: bool = True,
        expected: _VncBridge | None = None,
    ) -> None:
        # ``expected``: only tear down if THIS bridge is still the registered
        # one — checked and cleared under a single lock acquisition, so a late
        # close from an already-replaced bridge can never kill its successor.
        with self._vnc_lock:
            bridge = self._vnc
            if expected is not None and bridge is not expected:
                return
            stream_id = self._vnc_stream_id
            self._vnc = None
            self._vnc_stream_id = ""
            self._vnc_framer = None
            # No view is meant to be running any more, so a pipe that closes
            # after this must not try to dial back in.
            self._vnc_route = None
        if bridge is None:
            return
        bridge.close()
        if notify and stream_id:
            self._event(stream_id, browser_view_payload(reason))

    # -- stop (§7.1) -----------------------------------------------------
    def _handle_stop(self, request_id: str, payload: dict) -> None:
        """Fire the kill switch of the run the stop names, and acknowledge it.

        Runs on the serve thread — never on the worker — so it lands while the
        task it aborts is still working.
        """
        targets = self._resolve_stop(payload)
        # Acknowledge BEFORE firing, so the ack cannot lose a race with the very
        # terminal it causes: the run's ``done`` is produced on the worker thread,
        # and a stop that lands mid-turn can end the run before this thread gets
        # back to sending. Both go through one FIFO transport, so ack-then-act
        # gives the app a deterministic order.
        self._terminal(
            request_id, stop_ack_payload([run.request_id for run in targets])
        )
        for run in targets:
            run.kill.interrupt()

    def _resolve_stop(self, payload: dict) -> list[_Run]:
        """The live runs a stop names: by relay request id, else by session key.

        A stop that names neither targets nothing. See :mod:`.protocol` for why
        "stop whatever is running" is not an option.
        """
        target_id = payload.get("request_id")
        if isinstance(target_id, str) and target_id:
            with self._runs_lock:
                run = self._runs.get(target_id)
            if run is None:
                return []
            # Steering: the message is part of the run it went into, so its
            # Stop stops that run (the app's stop target is its newest send).
            host = run.steered_into
            return [run, host] if host is not None else [run]
        session_key = payload.get("session_key")
        if isinstance(session_key, str) and session_key:
            return [r for r in self._live_runs() if r.session_key == session_key]
        return []

    # -- here.now publish approval (§10-style consent) -------------------
    def _make_approval_gate(
        self, request_id: str, kill: KillSwitch, session_key: str | None = None
    ):
        """Build the here.now approval gate for one task.

        The gate runs on the worker thread inside the publish tool. It emits one
        ``approval_request`` and blocks until the app answers with a matching
        ``approval_decision`` (resolved on the serve thread), a stop fires, or
        the timeout passes. Anything but an explicit approve returns False — the
        publish does not happen.
        """

        def gate(req: PublishRequest | ActionRequest) -> bool | ActionDecision:
            action = req if isinstance(req, ActionRequest) else None
            publish = action.publish if action is not None else req
            approval_id = uuid4().hex
            pending = _PendingApproval(
                options=tuple(action.options) if action else (),
                session_key=session_key,
                tool=str(action.tool or "") if action else "",
            )
            with self._approvals_lock:
                self._approvals[approval_id] = pending
            if publish is not None:
                payload = approval_request_payload(
                    approval_id=approval_id,
                    path=publish.path,
                    name=publish.name,
                    file_count=publish.file_count,
                    total_bytes=publish.total_bytes,
                    base_url=publish.base_url,
                    public=publish.public,
                    session_key=session_key,
                )
                if action is not None:
                    # Per-action approvals: the class and its answers ride on
                    # the publish frame, additively.
                    payload.update(
                        approval_class_fields(
                            action_class=action.action_class,
                            options=action.options,
                            summary=action.summary,
                            tool=action.tool,
                        )
                    )
            else:
                payload = action_approval_request_payload(
                    approval_id=approval_id,
                    action_class=action.action_class,
                    options=action.options,
                    summary=action.summary,
                    tool=action.tool,
                    site=action.site,
                    details=action.details,
                    session_key=session_key,
                )
                # Sandbox escalation / auto review cards name their kind on
                # the top level too (docs/WIRE_CONTRACT.md, "Sandbox
                # escalation", "Auto review"), like a takeover does.
                card_kind = (action.details or {}).get("kind")
                if card_kind in ("sandbox_escalation", "auto_review"):
                    payload["kind"] = card_kind
            # The row first, the frame second (docs/WIRE_CONTRACT.md,
            # cowork-266): a replay must show the request whatever the socket
            # did, and its outcome is patched into this row below.
            pending.mid = self._persist_event(session_key, payload)
            try:
                self._event(request_id, payload)
                # The host may notify a user who is not looking at the app: the
                # run is blocked on them until they answer.
                self._call_hook(
                    self._on_approval_pending,
                    {
                        "approval_id": approval_id,
                        "request_id": request_id,
                        "action": payload["action"],
                        **(
                            {"action_class": action.action_class}
                            if action is not None
                            else {}
                        ),
                        **({"site": action.site} if action is not None and action.site else {}),
                        **({"session_key": session_key} if session_key else {}),
                    },
                )
                deadline = time.monotonic() + APPROVAL_WAIT_SECONDS

                def answer(approved: bool) -> bool | ActionDecision:
                    if action is None:
                        return approved
                    scope = pending.scope if approved else "deny"
                    return ActionDecision(approved=approved, scope=scope)

                # Poll so a Stop reaches the wait: the loop only checks the kill
                # switch between tool calls, and this call is inside one.
                with self._waiting_user(request_id):
                    while True:
                        if kill.interrupted() or kill.estop_engaged():
                            if self._expire_approval(
                                request_id, pending, payload, reason=APPROVAL_STOPPED
                            ):
                                return answer(False)
                        if self._wait_user(
                            pending.event, kill, deadline - time.monotonic()
                        ):
                            return answer(pending.approved)
                        if time.monotonic() >= deadline:
                            if self._expire_approval(
                                request_id, pending, payload, reason=APPROVAL_TIMEOUT
                            ):
                                return answer(False)
            finally:
                with self._approvals_lock:
                    self._approvals.pop(approval_id, None)

        return gate

    # -- checkpoints, rewind, fork (docs/WIRE_CONTRACT.md) ------------------
    def _handle_attachment_put(self, request_id: str, payload: dict) -> None:
        from .attachments import AttachmentError, AttachmentInbox

        session_key = str(payload.get("session_key") or "default")
        upload_id = payload.get("upload_id")
        workspace_dir = self._workspace_for(session_key)
        if not workspace_dir:
            self._terminal(request_id, {"type": "attachment_ack", "upload_id": upload_id,
                                        "ok": False, "error": "this agent has no workspace"})
            return
        try:
            reply = AttachmentInbox(workspace_dir).put(payload)
        except AttachmentError as exc:
            reply = {"type": "attachment_ack", "upload_id": upload_id,
                     "index": payload.get("index"), "ok": False, "error": str(exc)}
        except OSError as exc:
            reply = {"type": "attachment_ack", "upload_id": upload_id,
                     "index": payload.get("index"), "ok": False, "error": f"store failed: {type(exc).__name__}"}
        else:
            reply["ok"] = True
        reply["session_key"] = session_key
        self._terminal(request_id, reply)

    def _checkpoint_sink(self, run, session_key: str):
        """The run's checkpoint hook: store the checkpoint with the run and
        the user message it answers; drop the refs of the oldest beyond the
        cap. Best effort: a failure costs the checkpoint, never the call."""

        def sink(checkpoint_id: str, info) -> None:
            from chuk_agents_runtime.checkpoints import last_user_mid, record_checkpoint
            from chuk_agents_runtime.workspace_git import GitWorkspace

            try:
                with closing(StateStore(self._db_path)) as store:
                    _, dropped = record_checkpoint(
                        store,
                        session_key,
                        checkpoint_id=checkpoint_id,
                        commit=info.commit,
                        run_id=getattr(run, "run_id", None),
                        user_mid=last_user_mid(store, session_key),
                    )
                if dropped:
                    workspace = GitWorkspace.open(self._workspace_for(session_key))
                    if workspace is not None and workspace.enabled:
                        for old in dropped:
                            workspace.drop_checkpoint(old)
            except Exception:  # noqa: BLE001
                logger.debug("checkpoint not stored", exc_info=True)

        return sink

    def _handle_checkpoint_frame(self, kind: str, request_id: str, payload: dict) -> None:
        from chuk_agents_runtime import checkpoints as _cp
        from chuk_agents_runtime.workspace_git import REWIND_MODES, REWIND_SAFE, GitWorkspace

        session_key = payload.get("session_key")
        if not isinstance(session_key, str) or not session_key.strip():
            self._terminal(request_id, error_payload("session_key is required"))
            return
        reply_type = {"checkpoints_list": "checkpoints", "checkpoint_rewind": "checkpoint_rewound",
                      "thread_fork": "thread_forked"}[kind]
        base = {"type": reply_type, "session_key": session_key}
        mode = payload.get("mode") or REWIND_SAFE
        if kind != "checkpoints_list" and mode not in REWIND_MODES:
            self._terminal(request_id, {**base, "ok": False, "error": f"mode must be one of {', '.join(REWIND_MODES)}"})
            return
        workspace_dir = self._workspace_for(session_key)
        # One agent workspace is shared by the agent's threads: never move its
        # files under a running task.
        busy = kind != "checkpoints_list" and any(
            self._workspace_for(r.session_key) == workspace_dir for r in self._live_runs()
        )
        store = StateStore(self._db_path)
        try:
            if kind == "checkpoints_list":
                items = _cp.list_checkpoints(store, session_key)
                self._terminal(request_id, {**base, "ok": True, "items": items})
                return
            if kind == "checkpoint_rewind":
                if busy:
                    self._terminal(request_id, {**base, "ok": False, "error": "busy: a task of this agent is running"})
                    return
                item = _cp.find_checkpoint(store, session_key, str(payload.get("checkpoint_id") or ""))
                if item is None:
                    self._terminal(request_id, {**base, "ok": False, "error": "no such checkpoint"})
                    return
                workspace = GitWorkspace.open(workspace_dir)
                if workspace is None or not workspace.enabled:
                    self._terminal(request_id, {**base, "ok": False, "error": "workspace versioning is not enabled"})
                    return
                result = workspace.rewind(item["commit"], mode=mode)
                self._terminal(request_id, {**base, "checkpoint_id": item["id"], "mode": mode, **result})
                return
            # thread_fork
            mid = payload.get("mid")
            if not isinstance(mid, int) or isinstance(mid, bool):
                self._terminal(request_id, {**base, "ok": False, "error": "mid must be a message id"})
                return
            new_key = payload.get("new_session_key")
            if not isinstance(new_key, str) or not new_key.strip():
                new_key = f"{session_key}:fork:{uuid4().hex[:8]}"
            try:
                copied = _cp.fork_session(store, session_key, mid, new_key)
            except _cp.ForkError as exc:
                self._terminal(request_id, {**base, "ok": False, "error": str(exc)})
                return
            checkpoint = _cp.checkpoint_after(store, session_key, mid)
            out = {**base, "ok": True, "new_session_key": new_key, "mid": mid, "copied": copied}
            if checkpoint is not None:
                out["checkpoint_id"] = checkpoint["id"]
                if payload.get("restore_workspace", True) is not False:
                    if busy:
                        out["workspace"] = {"ok": False, "error": "busy: a task of this agent is running"}
                    else:
                        workspace = GitWorkspace.open(workspace_dir)
                        out["workspace"] = (
                            workspace.rewind(checkpoint["commit"], mode=mode)
                            if workspace is not None and workspace.enabled
                            else {"ok": False, "error": "workspace versioning is not enabled"}
                        )
            self._terminal(request_id, out)
        except Exception as exc:  # noqa: BLE001 — answer, never leave the request open
            logger.warning("checkpoint frame %s failed: %s", kind, type(exc).__name__)
            self._terminal(request_id, {**base, "ok": False, "error": f"{type(exc).__name__}"})
        finally:
            store.close()

    def _payment_approver(self, session_key: str):
        """The ``payment`` approver of one session's vault guard (CHAT-185).

        A card fill happens inside a tool call of the session's live run, so
        the card goes out on that run's stream and its Stop ends the wait. No
        live run, or the agent's policy says ``deny``: no fill."""
        key = session_key or ""

        def approve(request: ActionRequest) -> bool | ActionDecision:
            hook = self._action_approvals
            if hook is not None:
                try:
                    mode = hook.policy_for(key).mode(PAYMENT)
                except Exception:  # noqa: BLE001 — an unreadable policy still asks
                    mode = "ask"
                if mode == "deny":
                    raise PermissionError(
                        "this agent may not pay with a saved card: the user turned it off "
                        "in the approval settings. Do not retry; tell the user."
                    )
            request_id = self.live_request_id(key)
            runs = [r for r in self._live_runs() if r.session_key == key]
            run = next((r for r in runs if r.request_id == request_id), None)
            if run is None and len(runs) == 1:
                run = runs[0]  # a side run (CHAT-80) does not set the active id
            if run is None:
                return False
            request_id = run.request_id
            return self._make_approval_gate(request_id, run.kill, key)(request)

        return approve

    def _action_approvals_binding(
        self, request_id: str, kill: KillSwitch, session_key: str | None
    ) -> ActionApprovals | None:
        """The run's per-action approval binding, or ``None`` when the host
        keeps no approval policy (then only here.now in ``ask`` mode asks).

        The policy is read live (``policy_for``): an "always" decision applies
        to the next call of the same run. The site is the host name of the
        current tab of the session's browser server, read only when a site
        class asks."""
        hook = self._action_approvals
        # The user's own browser asks for every page-changing step unless the
        # user allowed it (docs/WIRE_CONTRACT.md, "The user's own browser"),
        # so it gets a binding even on a host that keeps no policy.
        user_browser = self._uses_user_browser(session_key)
        if hook is None and not user_browser:
            return None
        key = session_key or ""

        def policy():
            current = hook.policy_for(key) if hook is not None else ActionPolicy()
            current = user_browser_policy(current) if user_browser else current
            # CHAT-180: what the user allowed for this chat only.
            return current.with_chat(self._chat_approval_classes(key))

        def remember(action_class: str, scope: str, site: str) -> None:
            if scope == SCOPE_CHAT:
                self._grant_chat_approval(key, action_class)
                return
            if hook is not None:
                hook.remember(key, action_class, scope, site)

        def site() -> str:
            return host_of(self._takeover_page_url(session_key or ""))

        def site_for(tool: str, args) -> str | None:
            return _user_browser.site_for(
                tool, args, lambda: self._user_browser_tabs_text(session_key or "")
            )

        def prefix_allowed(command: str) -> bool:
            # Item 9: a command whose token prefix the user remembered for this
            # agent lifts a soft safety-floor stop. No host policy = nothing
            # remembered = always False.
            if hook is None or not hasattr(hook, "prefix_allowed_for"):
                return False
            try:
                return hook.prefix_allowed_for(key)(command)
            except Exception:  # noqa: BLE001 — an unreadable store denies
                return False

        return ActionApprovals(
            policy=policy,
            ask=(
                None
                if self._approvals_unattended
                else self._make_approval_gate(request_id, kill, session_key)
            ),
            remember=remember,
            site=site,
            user_browser=user_browser,
            site_for=site_for if user_browser else None,
            prefix_allowed=prefix_allowed,
            chat_scope=bool(key),
        )

    def _chat_approval_classes(self, session_key: str) -> frozenset[str]:
        """The classes the user allowed for this chat (``always_this_chat``,
        CHAT-180). Empty on any error."""
        if not session_key:
            return frozenset()
        try:
            store = StateStore(self._db_path)
        except Exception:  # noqa: BLE001 — no store, no grant
            return frozenset()
        try:
            return _chat_grants.chat_classes(store, session_key)
        finally:
            store.close()

    def _grant_chat_approval(self, session_key: str, action_class: str) -> None:
        """Keep an ``always_this_chat`` decision. Best effort: a failure costs
        the next call one more card."""
        if not session_key:
            return
        try:
            store = StateStore(self._db_path)
        except Exception:  # noqa: BLE001
            return
        try:
            _chat_grants.grant_chat(store, session_key, action_class)
        except Exception:  # noqa: BLE001
            logger.debug("chat approval grant failed", exc_info=True)
        finally:
            store.close()

    def _user_browser_tabs_text(self, session_key: str) -> str | None:
        """The user browser's tab list, as the agent's MCP server renders it
        (one read through the broker; it takes nothing)."""
        with self._mcp_lock:
            manager = self._mcp_managers.get(session_key)
        for name in browser_servers(manager):
            result = manager.call(name, BROWSER_OPEN_TOOL, {"action": "list"})
            if result.get("ok"):
                content = result.get("content")
                return content if isinstance(content, str) else None
        return None

    def _on_user_browser_stop(self, session_key: str) -> None:
        """The user pressed Stop in their own browser while ``session_key``
        held it: stop that agent's run like the app's Stop does."""
        for run in self._live_runs():
            if run.session_key == session_key:
                logger.info("user browser stop: stopping run %s", run.request_id)
                run.kill.interrupt()

    def _expire_approval(
        self, request_id: str, pending: _PendingApproval, payload: dict, *, reason: str
    ) -> bool:
        """Close a wait that nobody answered: a timeout or a stop (bead B11).

        Records the deny (so a late ``approval_decision`` is a no-op), patches
        the stored row and sends the same ``approval_request`` again with
        ``decision: "denied"`` and ``decision_reason`` (``timeout`` /
        ``stopped``) — the shape the takeover's ``auto`` path already sends —
        so the app closes the card instead of offering Allow on a dead
        request. False when the user's answer won the race: the caller then
        reads that answer on its next poll."""
        if not pending.decide(False):
            return False
        self._close_approval(pending, approved=False, reason=reason)
        pending.event.set()
        if reason == APPROVAL_TIMEOUT and payload.get("action") != ACTION_PLAN_REVIEW:
            # Nobody answered: tell the user the step was skipped
            # (docs/research/AGENT_UX_2026-12-02.md, F2).
            self._call_hook(
                self._on_approval_pending,
                {
                    "approval_id": payload.get("approval_id"),
                    "request_id": request_id,
                    "action": payload.get("action"),
                    "session_key": payload.get("session_key"),
                    "expired": True,
                },
            )
        try:
            self._event(
                request_id,
                {
                    **payload,
                    **approval_outcome_fields(approved=False, reason=reason, at=time.time()),
                },
            )
        except Exception:  # noqa: BLE001 — a dead stream must not keep the run waiting
            logger.debug("approval close frame not sent", exc_info=True)
        return True

    def _close_approval(
        self,
        pending: _PendingApproval,
        *,
        approved: bool,
        reason: str,
        scope: str | None = None,
    ) -> None:
        """Patch the outcome into the persisted ``approval_request`` row, once.
        Best effort: a store failure loses the stamp, never the decision."""
        if pending.mid is None or pending.closed:
            return
        pending.closed = True
        try:
            with closing(StateStore(self._db_path)) as store:
                store.update_event(
                    pending.mid,
                    approval_outcome_fields(
                        approved=approved, reason=reason, at=time.time(), scope=scope
                    ),
                )
        except Exception:  # noqa: BLE001 — the run must not die on a stamp
            pass

    # -- persisted stream events (docs/WIRE_CONTRACT.md, cowork-266) ------
    def _persist_event(self, session_key: str | None, payload: dict) -> int | None:
        """Store one live ``subagent`` / ``file`` / ``approval_request`` frame
        as an ``event`` row of the thread, so a replay carries it. Returns the
        row id, or None when nothing was stored (no thread, store failure): the
        live frame still goes out, exactly as before."""
        if not session_key:
            return None
        try:
            with closing(StateStore(self._db_path)) as store:
                return store.append_event(store.route(session_key), payload)
        except Exception:  # noqa: BLE001 — best effort, like _record_run
            return None

    def _emit_persisted(self, request_id: str, session_key: str | None, payload: dict) -> None:
        """Persist, then stream. The row exists even if the socket is gone."""
        self._persist_event(session_key, payload)
        self._event(request_id, payload)

    def _emit_subagent(self, request_id: str, session_key: str, event: dict) -> None:
        """A supervisor event: state changes are persisted (one row each, the
        app keeps one card per child); output chunks stream live only."""
        payload = subagent_payload(event)
        if isinstance(event, dict) and event.get("type") == "subagent_state":
            self._persist_event(session_key, payload)
        self._event(request_id, payload)

    def _resolve_approval(self, payload: dict) -> None:
        """Serve-thread half: record the user's decision and wake the worker."""
        approval_id = payload.get("approval_id")
        if not isinstance(approval_id, str) or not approval_id:
            return
        with self._approvals_lock:
            pending = self._approvals.get(approval_id)
        if pending is None:
            return  # a decision for a publish that already ended: no-op
        feedback = payload.get("feedback")
        if isinstance(feedback, str):
            pending.feedback = feedback.strip()[:4000]
        if not pending.decide(payload.get("approved") is True, payload.get("scope")):
            return  # the host already resolved it (a takeover's "auto")
        # Item 9: store an 'approve and remember' command prefix for the agent.
        # Only when the card was a shell command approval that OFFERED the
        # prefix scope and the user picked it: a decision never reaches further
        # than what the card showed (``parse_scope``). A stray prefix on a
        # ``once`` mail approval must not lift the safety floor for good.
        remember_prefix = payload.get("remember_prefix")
        if (
            pending.approved
            and pending.scope == SCOPE_PREFIX
            and pending.tool in _SHELL_APPROVAL_TOOLS
            and isinstance(remember_prefix, str)
            and remember_prefix.strip()
            and self._action_approvals is not None
            and hasattr(self._action_approvals, "remember_prefix")
            and pending.session_key
        ):
            try:
                self._action_approvals.remember_prefix(pending.session_key, remember_prefix)
            except Exception:  # noqa: BLE001 — a save failure never fails the decision
                logger.debug("remember_prefix failed", exc_info=True)
        self._close_approval(
            pending,
            approved=pending.approved,
            reason=APPROVAL_BY_USER,
            scope=pending.scope if pending.options else None,
        )
        pending.event.set()

    # -- browser takeover (docs/WIRE_CONTRACT.md, "Browser takeover") ------
    def _takeover_backend(
        self,
        request_id: str,
        kill: KillSwitch,
        session_key: str,
        browser_entry: dict | None,
    ):
        """The :class:`chuk_agents_runtime.TakeoverBackend` of one run, or
        ``None`` when the agent's own sandbox browser is not the target.

        ``browser_entry`` is the browser MCP entry this run was built with
        (:meth:`_browser_mcp_entry`). Only the sandbox launcher counts: the
        user's own browser (the extension) is never handed over, because the
        user is already at it and the live view does not show it. A
        browser-free box has nothing to take over either."""
        if browser_entry is None or self._uses_user_browser(session_key):
            return None
        args = browser_entry.get("args") or []
        if not args or args[-1] != self.BROWSER_MCP_LAUNCHER:
            return None
        executor = self

        class _Bridge:
            def available(self) -> bool:
                # The sandbox browser server of this session is connected.
                with executor._mcp_lock:
                    manager = executor._mcp_managers.get(session_key)
                return bool(browser_servers(manager))

            def request(self, kind: str, site: str, reason: str) -> dict:
                return executor._request_takeover(
                    request_id, kill, session_key, kind, site, reason
                )

        return _Bridge()

    def _takeover_page_url(self, session_key: str) -> str | None:
        """The URL of the current tab of the session's sandbox browser, or
        ``None``. One ``browser_tabs list`` on its Playwright MCP server: it
        reads, it never navigates. Never raises."""
        source = self._takeover_url_source
        try:
            if source is not None:
                return source(session_key)
            with self._mcp_lock:
                manager = self._mcp_managers.get(session_key)
            for name in browser_servers(manager):
                connection = manager.connections.get(name)
                tools = {info.name for info in getattr(connection, "tools", [])}
                if BROWSER_OPEN_TOOL not in tools:
                    continue
                result = manager.call(name, BROWSER_OPEN_TOOL, {"action": "list"})
                if result.get("ok"):
                    return current_tab_url(result.get("content"))
        except Exception:  # noqa: BLE001 — a missed read only skips one poll
            return None
        return None

    def _request_takeover(
        self,
        request_id: str,
        kill: KillSwitch,
        session_key: str,
        kind: str,
        site: str,
        reason: str,
    ) -> dict:
        """Worker-thread half of ``request_takeover``: one ``approval_request``
        with ``action: browser_takeover``, then block until the user taps Done
        (``approved: true``) or Skip, the page shows the sign-in is over (the
        host closes it as approved with ``decision_reason: "auto"`` and sends
        the decided request again), the wait times out, or a stop fires.

        The same machinery as a publish approval: the same pending table (so
        the app's ``approval_decision`` resolves it unchanged), the same
        persisted row patched with the outcome, the same pending push."""
        start_url = self._takeover_page_url(session_key) or ""
        site = site or host_of(start_url)
        approval_id = uuid4().hex
        pending = _PendingApproval()
        with self._approvals_lock:
            self._approvals[approval_id] = pending
        payload = takeover_request_payload(
            approval_id=approval_id,
            kind=kind,
            site=site,
            reason=reason,
            url=start_url,
            session_key=session_key,
        )
        pending.mid = self._persist_event(session_key, payload)
        watch = TakeoverWatch(start_url or None)
        try:
            self._event(request_id, payload)
            self._call_hook(
                self._on_approval_pending,
                {
                    "approval_id": approval_id,
                    "request_id": request_id,
                    "action": ACTION_BROWSER_TAKEOVER,
                    "kind": kind,
                    "site": site,
                    "session_key": session_key,
                },
            )
            deadline = time.monotonic() + TAKEOVER_WAIT_SECONDS
            next_poll = time.monotonic() + TAKEOVER_POLL_SECONDS
            with self._waiting_user(request_id):
                while True:
                    if kill.interrupted() or kill.estop_engaged():
                        if self._expire_approval(
                            request_id, pending, payload, reason=APPROVAL_STOPPED
                        ):
                            return {"status": TAKEOVER_STOPPED}
                    if self._wait_user(
                        pending.event, kill, min(deadline, next_poll) - time.monotonic()
                    ):
                        return {
                            "status": TAKEOVER_DONE if pending.approved else TAKEOVER_SKIPPED
                        }
                    now = time.monotonic()
                    if now >= deadline:
                        if self._expire_approval(
                            request_id, pending, payload, reason=APPROVAL_TIMEOUT
                        ):
                            return {"status": TAKEOVER_TIMEOUT}
                        continue  # the user's answer won the race; read it next
                    if now < next_poll:
                        continue
                    next_poll = now + TAKEOVER_POLL_SECONDS
                    if not watch.observe(self._takeover_page_url(session_key)):
                        continue
                    if not pending.decide(True):
                        continue  # the user's answer won the race; read it next
                    self._close_approval(pending, approved=True, reason=APPROVAL_AUTO)
                    pending.event.set()
                    # The same request again, decided, so the card can say
                    # "<Agent> continues" (docs/WIRE_CONTRACT.md).
                    self._event(
                        request_id,
                        {
                            **payload,
                            **approval_outcome_fields(
                                approved=True, reason=APPROVAL_AUTO, at=time.time()
                            ),
                        },
                    )
                    return {"status": TAKEOVER_DONE}
        finally:
            with self._approvals_lock:
                self._approvals.pop(approval_id, None)

    # -- run modes (CHAT-183, run_modes.py) ------------------------------------
    def _apply_run_mode(self, run: _Run, request_id: str, session_key: str) -> None:
        """Apply the task's mode switch and resolve the chat's mode for this
        run: ``run.run_mode``, the model it names, and plan mode for the
        ``plan`` mode. A change (or an unknown name) is sent as a
        ``run_mode`` frame. Never raises: a failure costs the mode, never the
        run. A restricted mail run gets no mode."""
        if run.profile is not None:
            return
        try:
            store = StateStore(self._db_path)
        except Exception:  # noqa: BLE001
            return
        try:
            plan_state = PlanState(store, session_key)
            before = RunModeState(store, session_key).name()
            resolved = resolve_run_mode(
                store,
                session_key,
                run.mode,
                workspace=self._workspace_for(session_key),
                plan_active=plan_state.active(),
            )
            mode = resolved.mode
            run.run_mode = mode
            if run.plan is None and resolved.changed:
                # The ``plan`` mode is plan mode; leaving it leaves plan mode.
                if mode is not None and mode.plan:
                    run.plan = True
                elif before == "plan" and plan_state.active():
                    run.plan = False
            if mode is not None and mode.model:
                run.model = mode.model
            if mode is not None and mode.reasoning_effort:
                run.reasoning_effort = mode.reasoning_effort
            payload = run_mode_payload(session_key, mode, error=resolved.error)
            if resolved.changed or resolved.error:
                self._emit_persisted(request_id, session_key, payload)
            elif mode is not None:
                # Still in that mode: the run's stream says so (live only).
                self._event(request_id, payload)
        except Exception:  # noqa: BLE001
            logger.debug("run mode failed", exc_info=True)
        finally:
            store.close()

    # -- agent modes (docs/WIRE_CONTRACT.md, "Goal mode", "Plan mode", ...) --
    def _mode_bindings(self, run: _Run, request_id: str, session_key: str):
        """The goal controller, plan mode, todo sink and question backend of
        one run, and the store they share (closed when the run ends). A
        restricted mail run gets none of them. Never raises: a failure here
        costs the modes, never the run."""
        if run.profile is not None:
            return None, None, None, None, None
        try:
            store = StateStore(self._db_path)
        except Exception:  # noqa: BLE001
            return None, None, None, None, None
        executor = self
        kill = run.kill

        def goal_changed(view: dict | None) -> None:
            self._emit_persisted(request_id, session_key, goal_payload(session_key, view))

        goal = GoalController(
            store=store,
            session_key=session_key,
            arming=self._goal_driver.arming,
            goal_round=run.goal_round if run.origin == ORIGIN_GOAL else None,
            direct_user=run.origin == ORIGIN_APP,
            default_max_rounds=self._goal_max_rounds,
            on_change=goal_changed,
        )
        state = PlanState(store, session_key)
        if run.plan is not None:
            try:
                if state.set(run.plan):
                    self._emit_persisted(
                        request_id, session_key, plan_mode_payload(session_key, run.plan)
                    )
            except Exception:  # noqa: BLE001 — the switch is best effort
                logger.debug("plan switch failed", exc_info=True)

        class _Review:
            def review(self, plan: str, title: str) -> dict:
                return executor._request_plan_review(
                    request_id, kill, session_key, plan, title
                )

        plan_mode = PlanMode(
            state=state,
            backend=_Review(),
            on_change=lambda active: self._emit_persisted(
                request_id, session_key, plan_mode_payload(session_key, active)
            ),
        )

        def todo_sink(todos: list[dict]) -> None:
            self._emit_persisted(request_id, session_key, todo_payload(session_key, todos))

        class _Questions:
            def ask(self, call_id: str, questions: list[dict], timeout: int) -> dict:
                return executor._ask_questions(
                    request_id, kill, session_key, call_id, questions, timeout
                )

        return store, goal, plan_mode, todo_sink, _Questions()

    def _after_run_goal(self, run: _Run, reason: str) -> dict | None:
        """Ask the goal driver what follows this run. Never raises."""
        if run.profile is not None:
            return None
        with self._runs_lock:
            others = any(
                r.session_key == run.session_key and r.request_id != run.request_id
                for r in self._runs.values()
            )
        try:
            return self._goal_driver.after_run(
                run.session_key, reason=reason, origin=run.origin, others_live=others
            )
        except Exception:  # noqa: BLE001 — the goal must never fail a run
            logger.info("goal driver failed", exc_info=True)
            return None

    def _handle_goal_control(self, request_id: str, payload: dict) -> None:
        session_key = str(payload.get("session_key") or "default")
        action = str(payload.get("action") or "")
        try:
            view, error = self._goal_driver.control(session_key, action)
        except Exception as exc:  # noqa: BLE001 — answer, never crash the serve thread
            view, error = None, f"goal control failed: {type(exc).__name__}"
        frame = goal_payload(session_key, view)
        if error:
            frame["error"] = error
        self._terminal(request_id, frame)

    def _modes_state(self, store: StateStore, session_key: str) -> dict:
        """The agent-mode fields of ``run_state``: the goal, plan mode and
        the latest todo list. Best effort: a store failure leaves them out."""
        out: dict[str, Any] = {}
        try:
            goal = self._goal_driver.view(session_key)
            if goal is not None:
                out["goal"] = goal
            if PlanState(store, session_key).active():
                out["plan_mode"] = True
            mode_name = RunModeState(store, session_key).name()
            if mode_name:
                mode = load_modes(self._workspace_for(session_key))[0].get(mode_name)
                if mode is not None:
                    out["run_mode"] = mode.view()
            todos = load_todos(store, session_key)
            if todos:
                out["todos"] = todos
        except Exception:  # noqa: BLE001
            pass
        return out

    def _request_plan_review(
        self, request_id: str, kill: KillSwitch, session_key: str, plan: str, title: str
    ) -> dict:
        """Worker-thread half of ``exit_plan_mode``: one ``approval_request``
        with ``action: plan_review``, then block until the user approves or
        asks to keep planning, the wait times out, or a stop fires."""
        approval_id = uuid4().hex
        pending = _PendingApproval(session_key=session_key)
        with self._approvals_lock:
            self._approvals[approval_id] = pending
        payload = plan_review_request_payload(
            approval_id=approval_id, plan=plan, title=title, session_key=session_key
        )
        pending.mid = self._persist_event(session_key, payload)
        try:
            self._event(request_id, payload)
            self._call_hook(
                self._on_approval_pending,
                {
                    "approval_id": approval_id,
                    "request_id": request_id,
                    "action": ACTION_PLAN_REVIEW,
                    "action_class": ACTION_PLAN_REVIEW,
                    "session_key": session_key,
                },
            )
            deadline = time.monotonic() + PLAN_REVIEW_WAIT_SECONDS
            with self._waiting_user(request_id):
                while True:
                    if kill.interrupted() or kill.estop_engaged():
                        if self._expire_approval(
                            request_id, pending, payload, reason=APPROVAL_STOPPED
                        ):
                            return {"decision": DECISION_STOPPED}
                    if self._wait_user(pending.event, kill, deadline - time.monotonic()):
                        if pending.approved:
                            return {"decision": DECISION_APPROVE}
                        return {"decision": DECISION_KEEP_PLANNING, "feedback": pending.feedback}
                    if time.monotonic() >= deadline:
                        if self._expire_approval(
                            request_id, pending, payload, reason=APPROVAL_TIMEOUT
                        ):
                            return {"decision": DECISION_TIMEOUT}
        finally:
            with self._approvals_lock:
                self._approvals.pop(approval_id, None)

    def _ask_questions(
        self,
        request_id: str,
        kill: KillSwitch,
        session_key: str,
        call_id: str,
        questions: list[dict],
        timeout: int,
    ) -> dict:
        """Worker-thread half of ``ask_user``: one ``question_request``, then
        wait for the answer batch. The clock runs only while the card is NOT
        on screen (``ask_visible``). Ran out: the question stays answerable
        (``pending``) and the run goes on."""
        if call_id in self._questions:
            call_id = f"{call_id}-{uuid4().hex[:6]}"
        payload = question_request_payload(
            question_id=call_id,
            questions=questions,
            timeout_seconds=timeout,
            session_key=session_key,
        )
        pending = _PendingQuestion(
            call_id=call_id,
            session_key=session_key,
            questions=questions,
            timeout=timeout,
            payload=payload,
        )
        with self._questions_lock:
            self._questions[call_id] = pending
            self._trim_questions()
        pending.mid = self._persist_event(session_key, payload)
        self._event(request_id, payload)
        self._call_hook(
            self._on_approval_pending,
            {
                "approval_id": call_id,
                "request_id": request_id,
                "action": "ask_user",
                "action_class": "ask_user",
                "session_key": session_key,
            },
        )
        remaining = float(timeout)
        last = time.monotonic()
        with self._waiting_user(request_id):
            while True:
                if kill.interrupted() or kill.estop_engaged():
                    if self._close_question(pending, QUESTION_STOPPED, request_id=request_id):
                        return {"stopped": True}
                # The countdown pauses while the card is on screen, which the
                # serve thread flips: look again at least once a second.
                if self._wait_user(pending.event, kill, USER_WAIT_SLICE_S):
                    return {"answers": list(pending.answers or [])}
                now = time.monotonic()
                if not self._question_paused(pending, now):
                    remaining -= now - last
                last = now
                if timeout != QUESTION_NO_TIMEOUT and remaining <= 0:
                    with pending.lock:
                        if pending.answers is not None:
                            continue  # the answer won the race; read it next
                        pending.late = True
                    self._patch_question(pending, QUESTION_PENDING)
                    try:
                        self._event(request_id, {**payload, "status": QUESTION_PENDING})
                    except Exception:  # noqa: BLE001
                        pass
                    return {"pending": True}

    def _trim_questions(self) -> None:
        """Bound the late-answerable set (caller holds the lock)."""
        if len(self._questions) <= MAX_LATE_QUESTIONS:
            return
        for key in [k for k, q in self._questions.items() if q.closed or q.late]:
            if len(self._questions) <= MAX_LATE_QUESTIONS:
                break
            self._questions.pop(key, None)

    def _patch_question(self, pending: _PendingQuestion, status: str, answers=None) -> None:
        if pending.mid is None:
            return
        patch: dict[str, Any] = {"status": status}
        if answers is not None:
            patch["answers"] = list(answers)
        try:
            with closing(StateStore(self._db_path)) as store:
                store.update_event(pending.mid, patch)
        except Exception:  # noqa: BLE001 — a stamp, never the answer
            pass

    def _close_question(
        self, pending: _PendingQuestion, status: str, *, request_id: str | None = None
    ) -> bool:
        with pending.lock:
            if pending.closed or pending.answers is not None:
                return False
            pending.closed = True
        self._patch_question(pending, status)
        if request_id:
            try:
                self._event(request_id, {**pending.payload, "status": status})
            except Exception:  # noqa: BLE001
                pass
        return True

    def _handle_ask_visible(self, payload: dict) -> None:
        question_id = payload.get("question_id")
        if not isinstance(question_id, str):
            return
        with self._questions_lock:
            pending = self._questions.get(question_id)
        if pending is None:
            return
        visible = payload.get("visible") is True
        with pending.lock:
            if visible and not pending.visible:
                # The pause cap counts from the switch to visible; a repeated
                # ``visible: true`` does not extend it.
                pending.visible_since = time.monotonic()
            elif not visible:
                pending.visible_since = None
            pending.visible = visible

    @staticmethod
    def _question_paused(pending: _PendingQuestion, now: float) -> bool:
        """The card is on screen and the visible pause has not hit its cap."""
        with pending.lock:
            if not pending.visible:
                return False
            since = pending.visible_since
        return since is None or now - since < MAX_VISIBLE_PAUSE_SECONDS

    def _reset_question_visibility(self, session_key: str) -> None:
        """A replay is a (re)connecting client: no card of this session is on
        screen until the app says so again with a fresh ``ask_visible``."""
        with self._questions_lock:
            pendings = [q for q in self._questions.values() if q.session_key == session_key]
        for pending in pendings:
            with pending.lock:
                pending.visible = False
                pending.visible_since = None

    def _handle_question_answer(self, payload: dict) -> None:
        """The user's answer batch. In time: the waiting ``ask_user`` call
        returns it. After the wait ran out: a new turn of the session whose
        prompt row is tagged ``answer_to_pending_question``."""
        question_id = payload.get("question_id")
        if not isinstance(question_id, str) or not question_id:
            return
        with self._questions_lock:
            pending = self._questions.get(question_id)
        if pending is None:
            pending = self._stored_pending_question(
                question_id, str(payload.get("session_key") or "")
            )
            if pending is None:
                return  # unknown or already answered: a no-op
        answers = clean_answers(payload.get("answers"), pending.questions)
        with pending.lock:
            if pending.closed or pending.answers is not None:
                return
            pending.answers = answers
            late = pending.late
            if late:
                pending.closed = True
        self._patch_question(pending, QUESTION_ANSWERED, answers)
        if not late:
            pending.event.set()
            request_id = self.live_request_id(pending.session_key)
            if request_id:
                try:
                    self._event(
                        request_id,
                        {**pending.payload, "status": QUESTION_ANSWERED, "answers": answers},
                    )
                except Exception:  # noqa: BLE001
                    pass
            return
        with self._questions_lock:
            self._questions.pop(question_id, None)
        try:
            self.submit_task(
                pending.session_key,
                late_answer_prompt(question_id, pending.questions, answers),
                {"origin": ORIGIN_ANSWER, "answer_to_pending_question": question_id},
            )
        except Exception:  # noqa: BLE001 — an unprovisioned host loses the turn, not the thread
            logger.info("late answer for %s could not start a turn", question_id)

    def _stored_pending_question(
        self, question_id: str, session_key: str
    ) -> "_PendingQuestion | None":
        """A question that ran out before this process started (a restart):
        its persisted ``question_request`` row, if it is still ``pending``."""
        if not session_key:
            return None
        try:
            with closing(StateStore(self._db_path)) as store:
                sid = store.resolve_session(session_key)
                if sid is None:
                    return None
                for message in reversed(store.get_conversation(sid, include_events=True)):
                    content = message.content
                    if (
                        message.role == "event"
                        and content.get("type") == "question_request"
                        and content.get("question_id") == question_id
                    ):
                        if content.get("status") != QUESTION_PENDING:
                            return None
                        return _PendingQuestion(
                            call_id=question_id,
                            session_key=session_key,
                            questions=list(content.get("questions") or []),
                            timeout=int(content.get("timeout_seconds") or 0),
                            payload=dict(content),
                            late=True,
                            mid=message.id,
                        )
        except Exception:  # noqa: BLE001
            return None
        return None

    # -- secrets (docs/WIRE_CONTRACT.md, "Secrets") ------------------------
    def _handle_secrets(self, payload: dict) -> None:
        """Serve-thread half of the secrets round-trip: replace the vault's set
        with the frame's, then wake every waiting ``request_secrets`` this
        frame answers — by ``request_id``, or because every name it asked for
        is now set. Names and counts are logged; values never."""
        vault = self._secrets
        if vault is None:
            return
        try:
            vault.replace(payload.get("entries"), revision=payload.get("revision"))
        except Exception as exc:  # noqa: BLE001 — a bad frame must not wedge serving
            logger.warning("secrets frame rejected: %s", type(exc).__name__)
            return
        answered = payload.get("request_id")
        have = set(vault.names())
        with self._secret_requests_lock:
            pending = list(self._secret_requests.values())
        for req in pending:
            if req.request_id == answered or all(n in have for n in req.names):
                req.event.set()

    def _flush_pending_secret_requests(self, session_key: str, request_id: str) -> None:
        """Re-send the open ``secret_request``s of ``session_key`` on the
        stream ``request_id`` (a replay), so a reconnecting app sees the
        dialog the run is still blocked on."""
        with self._secret_requests_lock:
            pending = [
                r for r in self._secret_requests.values() if r.session_key == session_key
            ]
        for req in pending:
            self._event(
                request_id,
                secret_request_payload(
                    request_id=req.request_id,
                    session_key=req.session_key,
                    names=req.names,
                    purpose=req.purpose,
                ),
            )

    def _secrets_access(self, request_id: str, kill: KillSwitch, session_key: str):
        """The :class:`chuk_agents_runtime.SecretsAccess` for one task: names and env
        from the vault; ``request`` is the round-trip to the app. Returns
        ``None`` when this executor has no vault, so nothing is registered."""
        vault = self._secrets
        if vault is None:
            return None
        executor = self
        policy = self._sandbox_policy_for(session_key)
        if policy is not None and not policy.secrets_env:
            # ``secrets_env`` off: no value reaches this agent's sandbox, and
            # ``request_secrets`` says why instead of asking the user. The
            # scrubber still masks with the vault's values.
            return _SecretsOff(vault)

        class _Bridge:
            def names(self) -> list[str]:
                return vault.names()

            def env(self) -> dict[str, str]:
                return vault.env()

            def scrub_values(self) -> dict[str, str]:
                # env plus the login vault's passwords: masked, never in env.
                return vault.scrub_values()

            def login_entries(self) -> list[dict]:
                return vault.login_entries()

            def card_entries(self) -> list[dict]:
                return vault.card_entries()

            def contact_entries(self) -> list[dict]:
                return vault.contact_entries()

            def request(self, names: list[str], purpose: str) -> dict[str, str]:
                return executor._request_secrets(
                    request_id, kill, session_key, list(names), purpose
                )

        return _Bridge()

    def _request_secrets(
        self,
        stream_request_id: str,
        kill: KillSwitch,
        session_key: str,
        names: list[str],
        purpose: str,
    ) -> dict[str, str]:
        """Worker-thread half: emit one ``secret_request`` and block until the
        app answers, a stop fires, or the timeout passes. Whatever ends the
        wait, the model gets the vault's status for exactly these names."""
        vault = self._secrets
        assert vault is not None
        req = _PendingSecretRequest(
            request_id=uuid4().hex,
            session_key=session_key,
            names=list(names),
            purpose=purpose,
            stream_request_id=stream_request_id,
        )
        with self._secret_requests_lock:
            self._secret_requests[req.request_id] = req
        try:
            self._event(
                stream_request_id,
                secret_request_payload(
                    request_id=req.request_id,
                    session_key=session_key,
                    names=req.names,
                    purpose=purpose,
                ),
            )
            self._call_hook(
                self._on_secret_request_pending,
                {
                    "request_id": req.request_id,
                    "session_key": session_key,
                    "names": list(req.names),
                    "stream_request_id": stream_request_id,
                },
            )
            deadline = time.monotonic() + SECRET_REQUEST_TIMEOUT
            # Poll so a Stop reaches the wait: the loop only checks the kill
            # switch between tool calls, and this call is inside one.
            with self._waiting_user(stream_request_id):
                while True:
                    if kill.interrupted() or kill.estop_engaged():
                        break
                    if self._wait_user(req.event, kill, deadline - time.monotonic()):
                        break
                    if time.monotonic() >= deadline:
                        break
        finally:
            with self._secret_requests_lock:
                self._secret_requests.pop(req.request_id, None)
        return vault.status(req.names)

    def _live_runs(self) -> list[_Run]:
        with self._runs_lock:
            return list(self._runs.values())

    def has_live_run(self, session_key: str) -> bool:
        """True while a run of ``session_key`` is queued or in flight."""
        with self._runs_lock:
            return any(r.session_key == session_key for r in self._runs.values())

    def has_any_live_run(self) -> bool:
        """True while any run is queued or in flight. The host's update
        service waits for False before it restarts (CHAT-263)."""
        with self._runs_lock:
            return bool(self._runs)

    # -- in-process gateways (CHAT-184, docs/agents/GATEWAYS.md) ----------
    def add_event_listener(self, fn: Callable[[dict], None]) -> None:
        """Observe every event and terminal this executor sends (plaintext,
        after the secret scrub, with ``run_id`` / ``session_key`` when the
        run is known). Adding the same function twice adds it once. A
        listener runs on the emitting thread: it must return fast."""
        with self._emit_lock:
            if fn not in self._event_listeners:
                self._event_listeners = [*self._event_listeners, fn]

    def remove_event_listener(self, fn: Callable[[dict], None]) -> None:
        with self._emit_lock:
            self._event_listeners = [f for f in self._event_listeners if f != fn]

    def _notify_listeners(self, request_id: str, payload: dict) -> None:
        listeners = self._event_listeners
        if not listeners or not isinstance(payload, dict):
            return
        with self._runs_lock:
            owner = self._runs.get(request_id)
        if owner is not None and ("run_id" not in payload or "session_key" not in payload):
            payload = {
                **payload,
                "run_id": payload.get("run_id") or owner.run_id,
                "session_key": payload.get("session_key") or owner.session_key,
            }
        scrubber = self._secret_scrubber
        if scrubber is not None:
            payload = scrubber.scrub_obj(payload)
        for fn in listeners:
            try:
                fn(payload)
            except Exception:  # noqa: BLE001 — an observer never breaks a run
                logger.debug("event listener failed", exc_info=True)

    def stop_session(self, session_key: str) -> int:
        """Stop the live runs of ``session_key`` (a gateway's ``/stop``).
        Returns how many runs were told to stop."""
        targets = self._resolve_stop({"session_key": session_key})
        for run in targets:
            run.kill.interrupt()
        return len(targets)

    def resolve_approval(self, approval_id: str, approved: bool, scope: str | None = None) -> None:
        """Answer one ``approval_request`` from inside the host (a gateway
        button). The same path as the app's ``approval_decision``: the first
        answer wins, a second one is a no-op."""
        self._resolve_approval(
            {"approval_id": approval_id, "approved": approved is True,
             **({"scope": scope} if scope else {})}
        )

    def workspace_for(self, session_key: str | None) -> str | None:
        """The host directory of that session's agent workspace."""
        return self._workspace_for(session_key)

    def live_request_id(self, session_key: str) -> str | None:
        """The relay request id of the run of ``session_key`` that is in
        flight right now (its stream), or None."""
        with self._mcp_lock:
            return self._mcp_active_request.get(session_key)

    # -- background jobs (docs/WIRE_CONTRACT.md, "Interactive shell ...") --
    def job_finished(self, record: dict) -> str:
        """A ``kind: job`` trigger line from the host's tail (or a swept job).
        Wakes the model; see :class:`chuk_agents_executor.shell.JobWakeRouter`."""
        return self._jobs.finished(record)

    @property
    def jobs(self) -> JobWakeRouter:
        return self._jobs

    def _forget(self, request_id: str) -> None:
        with self._runs_lock:
            self._runs.pop(request_id, None)
        self._stop_beat(request_id)

    # -- one task --------------------------------------------------------
    def _run_task(self, run: _Run) -> None:
        # The weekly budget (docs/WIRE_CONTRACT.md, "Cost per run and weekly
        # budget"): checked before anything is built or spent.
        over = self._budget_refusal(run)
        # The profile first: a restricted mail run streams nothing, not even
        # its refusal (docs/AGENT_MAIL.md §7).
        if run.profile == PROFILE_MAIL_UNTRUSTED:
            if over is not None:
                self._refuse_restricted_for_budget(run, over)
            else:
                self._run_restricted_mail(run)
            return
        if over is not None:
            self._refuse_for_budget(run, over)
            return
        # One trace scope for the whole run, preparation included (bead
        # chuk_chat-4xc5): the model clients, the MCP connectors and the
        # runtime build are phases of the run's waterfall, not a gap before
        # ``task_received``. Every line the loop and the model client write
        # inside carries this run id and session key, so `agents-host trace
        # <run id>` rebuilds the whole run. A fresh thread starts with a fresh
        # context, so two concurrent runs never see each other's scope. Costs
        # nothing when tracing is off — it sets one ContextVar.
        self._bind_trace_scrubber()
        with trace_run_scope(run.run_id or run.request_id, run.session_key):
            self._run_task_scoped(run)

    def _run_task_scoped(self, run: _Run) -> None:
        request_id, prompt, session_key = run.request_id, run.prompt, run.session_key
        clock = _PreRunClock(run)
        # A credential rotation that happens mid-task rides this task's stream.
        with self._mcp_lock:
            self._mcp_active_request[session_key] = request_id
        # Steering: a message that arrives on the serve thread is traced in
        # this run's trace (``_trace_steer``).
        run.trace_ctx = contextvars.copy_context()
        # The environment's shell hook is NOT the tool stream any more
        # (docs/WIRE_CONTRACT.md, "Tool events and timestamps"): a ``write_file``
        # is one tool card, not the printf/base64 helper commands it runs. The
        # loop's dispatch is the one source — ``tool_event_observer`` below.
        env_shim = self._shim_for(session_key)
        env_shim.on_run = None
        # The agent's permissions (docs/WIRE_CONTRACT.md, "Agent permissions"):
        # the snapshot ``_work`` leased for this run. It holds from the first
        # command to the last; a changed box is rebuilt on its first command.
        run_policy = self._sandbox_policy_for(session_key)
        # CHAT-183: the chat's run mode (it can name the model, so first).
        self._apply_run_mode(run, request_id, session_key)
        # A task may name the model to run on and how hard it thinks. If it named
        # either and a per-task selector is wired (production), build that model;
        # otherwise fall back to the default factory — which is both the
        # offline/mock path (no select wired, so no backend client is ever built
        # and no credits are spent) and a task that named nothing at all.
        # Everything downstream — the hero ``cheap_clone``, ``set_tools``, the
        # streaming wrapper, the cancel hooks — works off this one base client
        # exactly as before; only where it comes from changed.
        # ``model``, ``provider`` and ``reasoning_effort`` are three independent
        # optional fields (docs/WIRE_CONTRACT.md); any one of them routes the
        # task through the selector.
        if (
            run.model or run.provider or run.reasoning_effort
        ) and self._model_select is not None:
            inner_model = self._model_select(
                run.model, run.provider, run.reasoning_effort
            )
            # The selector may have clamped the level to the model's catalogue
            # (an unsupported level yields no thinking at all). The run's row
            # then proves the effective level, not the request.
            effective = getattr(inner_model, "reasoning_effort", None)
            if (
                run.reasoning_effort
                and isinstance(effective, str)
                and effective != run.reasoning_effort
            ):
                logger.info(
                    "task %s: reasoning_effort %s not supported by the model; "
                    "running with %s",
                    request_id,
                    run.reasoning_effort,
                    effective,
                )
                self._record_run_effort(run, effective)
                run.reasoning_effort = effective
        else:
            inner_model = self._model_factory()
        # What this session runs on, for the app's control panel
        # (docs/WIRE_CONTRACT.md, "Agent status"). Read off the client that was
        # just built — the effective answer even when the task named nothing.
        self._note_model_identity(session_key, inner_model)
        # What the run's cost is priced on: the client that was really built.
        run.priced_model = getattr(inner_model, "model_id", None) or run.model
        run.priced_provider = getattr(inner_model, "provider_slug", None) or run.provider
        # The browser fallback (§8) gets its own client: the loop's client is
        # wrapped to stream deltas into the chat, and a browser step's per-step
        # JSON has no business there. Built here, not inline, so the ``finally``
        # below can close it — a per-task backend client owns a socket and a
        # reader thread, and one leaked per task adds up on a long-running host.
        # The model per kind of work (CHAT-181): an agent's own ``browser``
        # route replaces the default client, its ``aux`` route the aux model.
        routes = self._model_routes(session_key)
        browser_route = routes.route("browser")
        routed_clone = getattr(inner_model, "routed_clone", None)
        if browser_route is not None and callable(routed_clone):
            browser_client = routed_clone(browser_route)
        else:
            browser_client = self._model_factory()
        model = StreamingModelClient(
            inner_model,
            on_delta=lambda text: self._stream_text(request_id, "delta", text),
            on_reasoning=lambda text: self._stream_text(
                request_id, "reasoning", text
            ),
        )

        # The "hero"/aux model (§7.3): the SAME model on the SAME session, reasoning
        # off, small output cap. It runs tier-2/3 context compaction AND the mem0
        # fact-extraction, so both housekeeping jobs default to the cheap same-model
        # instead of the frontier client. A backend client can clone itself; the
        # mock (tests) cannot, so this is best-effort — no clone, no aux, tier-1
        # only. It owns its own socket, closed in the ``finally`` below so it never
        # leaks past the task.
        cheap_clone = getattr(inner_model, "cheap_clone", None)
        aux_route = routes.route("aux")
        if not callable(cheap_clone):
            hero_model = None
        elif aux_route is not None and callable(routed_clone):
            hero_model = cheap_clone(route=aux_route)
        else:
            hero_model = cheap_clone()
        # Their calls are cost lines of their own (docs/WIRE_CONTRACT.md,
        # "Cost per run and weekly budget"): the user sees what compaction,
        # memory extraction and the browser fallback cost. A background
        # summary's clone is metered too and still names this run.
        usage_sink = self._usage_sink(run)
        hero_model = metered(hero_model, usage_sink, kind=LINE_AUX)
        browser_client = metered(browser_client, usage_sink, kind=LINE_BROWSER)
        clock.lap("model_ready", model=run.priced_model)

        # "Cancels in-flight" (§7.1): a Stop kills the command the sandbox is
        # blocked on and the model turn in flight, instead of ending the run only
        # after they return on their own. Registered on this task's switch, so the
        # listeners die with the task.
        run.kill.on_interrupt(env_shim.cancel)
        cancel_model = getattr(inner_model, "cancel", None)
        if callable(cancel_model):
            run.kill.on_interrupt(cancel_model)
        # A Stop mid-compaction/extraction must abort the hero's socket too, or it
        # would wait out the aux call instead of stopping at once.
        if hero_model is not None:
            cancel_hero = getattr(hero_model, "cancel", None)
            if callable(cancel_hero):
                run.kill.on_interrupt(cancel_hero)

        # The forwarded MCP servers (§9, §10), built into a per-session manager
        # with the right bearer attached. Best-effort: any failure here leaves
        # ``mcp_manager`` None and the task runs without those tools, never
        # crashing. ``None`` keeps ``build_runtime``'s own workspace ``mcp.json``
        # path (``enable_mcp``) exactly as it was.
        # Merge the always-on Playwright MCP (§9.1, browser image only) with the
        # UI-forwarded connectors. Appended, so a user's own server of another
        # name is untouched; on the base image `_browser_mcp_entry` is None.
        # With the network switched off only the sandbox's own browser server
        # stays: the forwarded connectors run on the internet or on the host.
        online = run_policy is None or run_policy.network
        servers = self._forwarded_mcp_servers(run, session_key) if online else []
        browser_entry = self._browser_mcp_entry(session_key)
        if browser_entry is not None:
            servers.append(browser_entry)
            if self._uses_user_browser(session_key):
                broker = _user_browser.shared_broker(start=False)
                if broker is not None:
                    # A task the user sent clears an earlier Stop in the browser.
                    broker.begin_run(
                        str(session_key), by_user=run.origin not in UNATTENDED_ORIGINS
                    )
        mcp_manager = self._session_mcp_manager(session_key, servers or None)
        self._seed_local_browser_tools(mcp_manager)
        if mcp_manager is None and run.origin in CONNECTORLESS_ORIGINS and online:
            # A fired automation carries no forwarded connectors (no frame,
            # no app), and neither does a message from the browser panel. It
            # runs with the connectors the session already has, exactly as the
            # last task of that session did.
            with self._mcp_lock:
                mcp_manager = self._mcp_managers.get(session_key)
        # Dial now, inside the ``mcp_ready`` phase: in parallel, and without
        # waiting for a server whose tool list is known from an earlier
        # connection (bead chuk_chat-4xc5). ``build_runtime`` starts it again,
        # which is a no-op for what is up or still dialing.
        if mcp_manager is not None:
            try:
                mcp_manager.start()
            except Exception:  # noqa: BLE001 — build_runtime records what failed
                pass
        # The host may hold newer tokens than the device forwarded (the grant
        # keeper renewed it, another session rotated it): hand them back.
        self._queue_newer_mcp_credentials(session_key, mcp_manager, servers)
        # Anything the device has not acknowledged yet (a rotated refresh token
        # from an earlier task) goes out again on this task's stream.
        self._flush_pending_mcp_credentials(session_key, request_id)
        # What those connectors answered with, so the app's list can stop saying
        # "0 tools" about servers that are up (docs/WIRE_CONTRACT.md mcp_tools).
        self._send_mcp_tools(session_key, request_id, mcp_manager)
        clock.lap("mcp_ready", **_mcp_trace_fields(mcp_manager))

        # here.now publish connector (§10-style consent): off unless the app
        # forwarded an enabled setting. ``ask`` mode binds the approval gate so a
        # public publish blocks on the user; ``auto`` publishes straight through.
        herenow_config = HereNowConfig.from_entry(run.herenow) if run.herenow else None
        herenow_gate = (
            self._make_approval_gate(request_id, run.kill, session_key)
            if herenow_config is not None and herenow_config.enabled and herenow_config.asks
            else None
        )

        # The debug "copy raw context" tap: only wired when the task asked for it,
        # so a normal run builds and streams nothing. Each round's exact outbound
        # payload and the ladder's stats go out as one sealed ``debug_context``
        # event on the same channel as the deltas.
        debug_observer = None
        if run.debug:
            def debug_observer(dbg: dict) -> None:
                self._event(
                    request_id,
                    debug_context_payload(
                        session_key=str(dbg.get("session_key", "")),
                        round=int(dbg.get("round", 0)),
                        messages=list(dbg.get("messages", [])),
                        stats=dict(dbg.get("stats", {})),
                    ),
                )

        # The user's secrets for this task (docs/WIRE_CONTRACT.md, "Secrets"):
        # env for the child processes, the two tools, the dispatch scrubber.
        # Children get the same access through the subagent config below.
        secrets_access = self._secrets_access(request_id, run.kill, session_key)
        # Per-action approvals (docs/WIRE_CONTRACT.md, "Per-action approvals"):
        # the agent's policy, the same gate as a publish, and the store for
        # a lasting decision. Children get the same binding: a subagent never
        # sends a mail the parent would have had to ask for.
        action_approvals = self._action_approvals_binding(request_id, run.kill, session_key)
        # The agent modes (docs/WIRE_CONTRACT.md, "Goal mode", "Plan mode",
        # "Todo list", "Questions to the user"), bound to this run.
        modes_store, goal, plan_mode, todo_sink, questions = self._mode_bindings(
            run, request_id, session_key
        )
        subagents = self._subagent_config(
            request_id, session_key, secrets_access, action_approvals=action_approvals
        )
        # CHAT-257: the run's own bindings (secrets, approvals, modes,
        # subagents) apart from ``build_runtime``, so a slow "build" says
        # which half it was.
        clock.lap("bindings_ready")
        loop = build_runtime(
            model,
            session=(self._account_session_provider()
                     if self._account_session_provider is not None else None),
            db_path=self._db_path,
            environment=env_shim,
            max_iterations=self._max_iterations,
            system_prompt=self._system_prompt,
            workspace=self._workspace_for(session_key),
            # One memory bank per agent (§12, Hindsight backend): keyed on the
            # agent's own workspace, so the primary executor and a room member
            # of the same agent share it. Mem0 ignores it.
            memory_bank_id=bank_id_for_workspace(self._workspace_for(session_key)),
            subagents=subagents,
            herenow_config=herenow_config,
            herenow_gate=herenow_gate,
            action_approvals=action_approvals,
            # This session's automation tools (docs/WIRE_CONTRACT.md,
            # "Automations"): bound to ``session_key`` here, so the model can
            # only ever name its own schedules and watchers.
            automations=self._automation_backend(run, session_key),
            # ``rename_self`` (docs/WIRE_CONTRACT.md, "Agent names"): bound to
            # this agent's id, so a model can only ever rename itself.
            agent_naming=self._agent_naming_backend(session_key),
            room_handoff=self._room_handoff_backend(session_key),
            # ``share_file`` / ``fetch_file`` / ``send_file_to_agent`` /
            # ``ask_agent`` (CHAT-177): only while the host has linked peers.
            peer_tools=self._peer_tools_backend(session_key),
            # ``send_message`` (CHAT-79): a chat message while the work goes
            # on. Only an agent's own thread with a reader; never a restricted
            # mail run.
            # ``create_sidekicks`` (CHAT-303): new agents on the user's word,
            # one card for the whole batch.
            sidekicks=self._sidekick_backend(run, request_id, session_key),
            # ``set_appearance`` (CHAT-303): round/square figure and picture,
            # bound to this agent's id like ``rename_self``.
            agent_appearance=self._appearance_backend(session_key),
            agent_message=(
                _AgentMessage(self, request_id, session_key, run.run_id)
                if is_agent_session_key(session_key)
                and run.profile != PROFILE_MAIL_UNTRUSTED
                else None
            ),
            # ``call_user`` / ``call_status`` (docs/WIRE_CONTRACT.md, "The
            # agent calls the user"), bound to ``session_key`` the same way:
            # a fired automation run gets them too, which is what makes a
            # reminder by call work.
            calls=(
                self._calls.bound(session_key)
                if self._calls is not None
                else None
            ),
            # ``request_takeover`` (docs/WIRE_CONTRACT.md, "Browser takeover"):
            # only while this agent's own sandbox browser is the target.
            takeover=self._takeover_backend(
                request_id, run.kill, session_key, browser_entry
            ),
            # What the loop does right now (``heartbeat.phase``).
            phase_observer=lambda phase, tool: self._set_phase(request_id, phase, tool),
            # A failed model call that retries by itself (CHAT-31): the beat
            # says when, so the app shows "retrying in 60 s", not a Resend.
            retry_observer=lambda info: self._on_model_retry(run, request_id, info),
            # Incident 2026-12-25: the run parked on a paused AI service, and
            # its first answer after it (``_on_upstream``).
            upstream_observer=lambda state, info: self._on_upstream(run, state, info),
            # The mail tools (docs/AGENT_MAIL.md §7). ``user_requested`` is
            # decided here from the run's origin, never by the model.
            agent_mail=self._mail_binding(run),
            # The hero/aux client (§7.3): same model, reasoning off, cheap. Enables
            # tier-2/3 compaction and mem0 extraction by default in production.
            # ``None`` (mock model) keeps tier-1-only behaviour.
            aux_model=hero_model,
            # docs/WIRE_CONTRACT.md, "Checkpoints, rewind and fork": the run's
            # first workspace-changing call pins a checkpoint of this thread.
            checkpoint_sink=self._checkpoint_sink(run, session_key),
            # Off unless the task set ``debug``; ``None`` means zero overhead.
            debug_observer=debug_observer,
            # A scheduled run on a lighter context (no recall, no extraction),
            # only when the operator opted in (AGENTS_AUTOMATION_LIGHT_CONTEXT).
            light_context=run.origin in LIGHT_CONTEXT_ORIGINS and light_context_enabled(),
            # Only what the user typed or said teaches the topic memory. The
            # browser panel is out: its prompt carries the text of a web page.
            user_turn=(
                ("voice" if run.voice else "turn")
                if run.origin in (ORIGIN_APP, ORIGIN_ANSWER) and run.profile is None
                else None
            ),
            # One ``tool`` frame per native tool call, after its result, with the
            # same fields a replay rebuilds (name, arguments, result, status,
            # started_at / completed_at).
            tool_event_observer=lambda fields: self._on_tool_event(
                request_id, session_key, fields
            ),
            # Only a live app turn in the agent's own thread can present
            # pages. Room tasks, mail, automations and children stay quiet.
            enable_preview_tabs=(
                run.origin == "app"
                and run.profile != PROFILE_MAIL_UNTRUSTED
                and is_agent_session_key(session_key)
            ),
            secrets=secrets_access,
            # The run's permissions (docs/WIRE_CONTRACT.md, "Agent
            # permissions"): with the network off the host-side web tools
            # are withheld too.
            policy=run_policy,
            # Background jobs (docs/WIRE_CONTRACT.md, "Interactive shell and
            # background commands"): the session a job's end is routed to, and
            # the provider that hands a finished job's output to this turn.
            shell_session_key=session_key,
            context_providers=[
                self._jobs.provider(session_key),
                # Steering: what the user wrote while this run works.
                self._steer_provider(run),
            ],
            # The Home dashboard (docs/DASHBOARD.md): every agent of the host
            # gets the same store; ``by`` is this session's agent name.
            dashboard=self._dashboard,
            dashboard_by=self._dashboard_agent_name(session_key),
            # A prepared manager the executor owns and closes on stop. When None,
            # build_runtime falls back to reading the workspace mcp.json itself.
            mcp=mcp_manager,
            # One switch per task, owned by the executor: the run registry fires
            # it when a stop names this task, and ``build_runtime`` hands the same
            # switch to the subagent supervisor, so one Stop reaches the tree.
            kill_switch=run.kill,
            # `send_file_to_user` (§9): the agent hands over the bytes, this
            # turns them into one sealed `file` event on the same stream as the
            # deltas. A file too large to send raises here, the agent tool
            # catches it, and the model is told — the channel is never flooded.
            file_sink=lambda sent: self._emit_persisted(
                request_id,
                session_key,
                file_payload(
                    name=sent.name, mime_type=sent.mime_type, data=sent.data,
                    document=sent.document,
                ),
            ),
            media_mount=self._media_mount,
            # The browser fallback (§8) spends its rounds on a SEPARATE client:
            # `model` above is wrapped to stream deltas into the chat, and a
            # browser session's per-step JSON has no place in the thread. A fresh
            # factory client is lazy — it opens no socket unless `browser_task`
            # actually runs, which itself needs a Chromium in the sandbox
            # (`check_fn`), so this stays out of the prompt on the browser-free
            # base image and costs nothing there.
            browser_model=browser_client,
            # ``propose_skill`` (docs/WIRE_CONTRACT.md, "Skill proposals"):
            # the draft is stored here and shown to the user as a card; only
            # the app's ``skill_proposal_decision`` writes it to disk.
            skill_proposals=self._skill_proposal_sink(request_id, run, session_key),
            goal=goal,
            plan_mode=plan_mode,
            run_mode=run.run_mode,
            # CHAT-288 (docs/REACTIONS.md): the user's reactions as one context
            # row, and ``react`` on the user's message in an agent's own thread.
            reaction_feedback=run.reactions or None,
            agent_reaction=(
                _AgentReaction(self, request_id, session_key, run.run_id)
                if is_agent_session_key(session_key)
                and run.profile != PROFILE_MAIL_UNTRUSTED
                and run.origin == "app"
                else None
            ),
            todo_sink=todo_sink,
            questions=questions,
            # Typed context rows as live ``context`` frames (docs/WIRE_CONTRACT.md,
            # "Typed source on synthetic rows"). The row is the store's;
            # the frame is live only.
            context_observer=lambda event: self._event(
                request_id, {**event, "session_key": session_key}
            ),
            # The prompt row's id, live (docs/WIRE_CONTRACT.md, "Checkpoints,
            # rewind and fork", ``user_saved``): the app names the message
            # it just sent, so "Fork from here" works before any replay.
            user_row_observer=self._user_saved_sink(request_id, run, session_key),
        )

        clock.lap("runtime_built")
        build_laps = getattr(loop, "build_laps", None)
        clock.build_laps = dict(build_laps) if isinstance(build_laps, dict) else {}
        # The wall-clock guard (Bead cowork-qxa): armed for the loop's lifetime
        # only; cancelled in the ``finally`` below whatever way the run ends.
        guard = self._arm_run_guard(run)
        # The heartbeat was armed when the task was accepted (``_enqueue_run``)
        # and has said ``queued`` / ``preparing`` since; the loop's phases
        # reach it through ``phase_observer`` above.
        if run.attachments:
            # docs/WIRE_CONTRACT.md, "Attachments to Agents": the paths go in
            # the task text; a vision model also gets the pictures.
            from .attachments import prompt_with_attachments

            prompt = prompt_with_attachments(
                prompt, run.attachments, vision=getattr(loop, "image_loader", None) is not None
            )
        try:
            # Inside the run's trace scope (``_run_task``).
            result = loop.run(
                session_key,
                prompt,
                regenerate=run.regenerate,
                # A prompt nobody typed names its origin (docs/WIRE_CONTRACT.md,
                # "Typed source on synthetic rows").
                source=source_for_origin(run.origin),
                row_extra=run.row_extra,
            )
        except Exception as exc:  # a crashing loop must not kill the serve thread
            # A model failure the user can act on (no credits, rate limited, a
            # stalled model) carries its own message (loop.ModelServiceError).
            message = getattr(exc, "user_message", None) or _human_failure(exc)
            run.timing = clock.summary(reason=f"failed: {type(exc).__name__}")
            logger.info("%s", run.timing)
            # The durable record closes BEFORE the stream: it must exist even if
            # nobody is listening (docs/WIRE_CONTRACT.md).
            self._record_run(run, failed=message)
            # A failed automation run still ends on the host: its result
            # event goes out and its reported result is dropped.
            automation_result = self._finish_automation(
                run, ok=False, error=message, exc=exc, model_answered=self._run_was_billed(run, loop)
            )
            self._after_run_goal(run, "failed")
            run.end_reason, run.end_error = "failed", message
            # Research #107: a failure before the first model step leaves the
            # prompt unanswered in the thread, and the app is told so.
            returned = (
                run.user_mid is None or not getattr(loop, "last_step_started", True)
            ) and self._give_back_input(run)
            self._terminal(request_id, _run_error(run, message, input_returned=returned))
            # The run is over once its terminal went out: drop it from the
            # registry now, so a replay that races the hook below reports idle.
            self._forget(request_id)
            self._call_hook(
                self._on_run_finished,
                self._run_summary(
                    run,
                    reason="failed",
                    final_answer=None,
                    error=message,
                    automation_result=automation_result,
                ),
            )
            return
        finally:
            # Steering: the newest row a model request of this run read.
            run.request_mid = int(getattr(loop, "last_request_mid", 0) or 0)
            self._close_run_guard(run, guard)
            # Before the terminal below: the last beat must not outlive the run.
            self._stop_beat(request_id)
            env_shim.on_run = None
            if modes_store is not None:
                try:
                    modes_store.close()
                except Exception:  # noqa: BLE001 — cleanup must not mask a result
                    pass
            # Children outlive the parent's turn otherwise: a leaked child keeps a
            # container and a model stream alive with nobody reading either.
            if subagents is not None and subagents.supervisor is not None:
                # Guarded like the client closes below: a raising teardown here
                # would discard the `return` of the except above and reach _work's
                # handler — a SECOND terminal, a second failed record and a second
                # notification for the same task.
                try:
                    subagents.supervisor.shutdown()
                except Exception:  # noqa: BLE001 — cleanup must not mask a result
                    pass
            # This task's stream is closing; a rotation after this point waits
            # as pending for the next task start or replay.
            with self._mcp_lock:
                if self._mcp_active_request.get(session_key) == request_id:
                    self._mcp_active_request.pop(session_key, None)
            # Release every per-task client. Backend clients return only fully
            # drained sockets to the bounded idle pool; interrupted/error
            # streams close immediately. Other clients close as before.
            for client in (hero_model, inner_model, browser_client):
                close = getattr(client, "close", None) if client is not None else None
                if callable(close):
                    try:
                        close()
                    except Exception:  # noqa: BLE001 — cleanup must not mask a result
                        pass

        # The guard fired and the loop stopped for it: that is a timeout, not the
        # user's stop. Anything else the loop reports stands as it is.
        reason = (
            RUN_TIMEOUT_REASON
            if run.timed_out and result.reason is StopReason.INTERRUPTED
            else result.reason.value
        )
        # Research #116: say why. A Stop the executor fired because the host is
        # shutting down is not the user's stop.
        if (
            result.reason is StopReason.INTERRUPTED
            and not run.timed_out
            and self._stop.is_set()
        ):
            reason = HOST_SHUTDOWN_REASON
        # Research #107: the run ended before its first model step (a Stop
        # while it prepared or compacted). The prompt stays in the thread,
        # unanswered; the next run reads it.
        input_returned = (
            not getattr(result, "step_started", True) and self._give_back_input(run)
        )
        # One line per run: where the time between the task frame and the
        # answer went (bead chuk_chat-4xc5).
        run.timing = clock.summary(getattr(result, "timings", None), reason=reason)
        logger.info("%s", run.timing)
        # The durable record closes BEFORE the stream, so the run's end exists on
        # the host even when the app is gone and the frame is dropped. The
        # closed row also stamps the done (clock + message rows).
        run_stamps = self._record_run(run, result=result, reason=reason)
        # "Notify only on change" (docs/WIRE_CONTRACT.md, "Event triggers"):
        # the host compares what the run reported with the last result. The
        # outcome rides the ``done`` (the app collapses a "no change" run) and
        # the run summary (the host skips the toast and the push).
        automation_result = self._finish_automation(run, ok=reason == StopReason.FINISHED.value)
        # 80 % / 100 % of the agent's weekly budget: one warning per level
        # and week, on this stream and as a push (the host words it).
        self._check_budget(run, request_id)
        # The finished turn lands in <workspace>/transcript/ (read-only, the
        # agent's long-term search) before the app hears ``done``.
        self._export_transcript(session_key)
        # The control panel's figures, on the stream that is still open (a
        # terminal closes it). The run row is already closed above, so this
        # status counts the turn the user just watched.
        self._push_agent_status(request_id, session_key)
        # docs/WIRE_CONTRACT.md, "Goal mode": the next round is queued (or
        # not) before the ``done``, so the ``done`` can say so.
        goal_state = self._after_run_goal(run, reason)
        run.final_answer = result.final_answer
        run.end_reason = reason
        self._terminal(
            request_id,
            done_payload(
                final_answer=result.final_answer,
                reason=reason,
                iterations=result.iterations,
                tokens_spent=result.tokens_spent,
                run_id=run.run_id,
                run_stamps=run_stamps,
                # A fired automation / job / mail run is notified on by the
                # host itself.
                host_notified=run.origin in UNATTENDED_ORIGINS,
                session_key=session_key,
                cost=run.cost,
                automation_result=automation_result,
                goal=goal_state,
                input_returned=input_returned,
            ),
        )
        # The run is over once its terminal went out: drop it from the registry
        # before the hook, so a replay arriving while a notifier runs reports
        # idle. ``_work``'s own ``_forget`` is idempotent.
        self._forget(request_id)
        self._call_hook(
            self._on_run_finished,
            self._run_summary(
                run,
                reason=reason,
                final_answer=result.final_answer,
                iterations=result.iterations,
                tokens_spent=result.tokens_spent,
                automation_result=automation_result,
                goal=goal_state,
            ),
        )
        # After the ``done``: the background review (CHAT-279, Hermes nudges,
        # on by default) and the opt-in skill curator. They run on a daemon
        # thread, so the user never waits for them.
        self._start_learning(run, request_id, session_key, reason, result.iterations)

    # -- background review + curator (Hermes H1, H5) ------------------------
    def _start_learning(
        self, run: _Run, request_id: str, session_key: str, reason: str, iterations: int
    ) -> None:
        review = (
            background_review_enabled()
            and reason == StopReason.FINISHED.value
            and run.profile is None
            and run.origin not in UNATTENDED_ORIGINS
        )
        curator_days = skill_curator_days()
        curate = curator_days is not None and (
            time.time() - getattr(self, "_curated_at", 0.0) >= CURATOR_INTERVAL_SECONDS
        )
        # CHAT-183: a run that used a skill and failed, or a user correction
        # after one, may propose a fix of that skill (user approval needed).
        selffix = (
            selffix_enabled()
            and run.profile is None
            and run.origin not in UNATTENDED_ORIGINS
            and (reason == StopReason.FINISHED.value or reason in SELFFIX_FAILURE_REASONS)
        )
        if not (review or curate or selffix):
            return
        if curate:
            self._curated_at = time.time()
        workspace = self._workspace_for(session_key)
        if not workspace:
            return
        root = str(Path(workspace) / SKILLS_DIRNAME)

        def work() -> None:
            if curate:
                self._run_curator(root, curator_days)
            fixed = False
            if selffix:
                fixed = self._run_skill_selffix(run, request_id, session_key, root, reason)
            if review:
                self._run_background_review(
                    run, request_id, session_key, root, iterations, skip_skills=fixed
                )

        threading.Thread(target=work, name="skill-learning", daemon=True).start()

    def _run_curator(self, root: str, days: float) -> None:
        try:
            with closing(SkillSettingsStore(self._db_path)) as settings:
                report = curate_skills(
                    root,
                    settings,
                    seed_root=self._skills_seed_root,
                    unused_days=days,
                )
            if report["archived"] or report["errors"]:
                logger.info(
                    "skill curator: %d archived, %d errors",
                    len(report["archived"]),
                    len(report["errors"]),
                )
        except Exception as exc:  # noqa: BLE001 — housekeeping must not crash a thread
            logger.info("skill curator failed: %s", type(exc).__name__)

    def _run_skill_selffix(
        self, run: _Run, request_id: str, session_key: str, root: str, reason: str
    ) -> bool:
        """CHAT-183: propose a fix of a skill after a failed run that used it,
        or after the user corrected such a run. The rows are checked first: no
        trigger, no model client. True when a proposal was stored."""
        client = None
        try:
            from chuk_agents_runtime.skill_selffix import find_trigger

            with closing(StateStore(self._db_path)) as store:
                sid = store.resolve_session(session_key)
                rows = (
                    [{"role_tag": m.role, "content": m.content} for m in store.get_conversation(sid)]
                    if sid is not None
                    else []
                )
            if find_trigger(rows, reason) is None:
                return False
            client = self._model_factory()
            clone = getattr(client, "cheap_clone", None)
            model = clone() if callable(clone) else client
            if model is not client:
                close = getattr(client, "close", None)
                if callable(close):
                    close()
                client = model
            try:
                model = metered(model, self._usage_sink(run), kind=LINE_AUX)
            except Exception:  # noqa: BLE001 — unmetered is better than no fix
                pass
            report = run_skill_selffix(
                model,
                rows,
                reason,
                skills_root=root,
                sink=(
                    _SkillProposalSink(
                        self, request_id, run, session_key, live=False, origin="review"
                    )
                    if _skill_sink_is_card()
                    else DirectSkillSink()
                ),
                vault=(
                    self._secret_scrubber.scrub_obj
                    if self._secret_scrubber is not None
                    else None
                ),
            )
            logger.info(
                "skill self-fix: ran=%s proposal=%s errors=%d",
                report.ran,
                bool(report.proposal),
                len(report.errors),
            )
            return bool(report.proposal)
        except Exception as exc:  # noqa: BLE001 — the fix is optional
            logger.info("skill self-fix failed: %s", type(exc).__name__)
            return False
        finally:
            close = getattr(client, "close", None) if client is not None else None
            if callable(close):
                try:
                    close()
                except Exception:  # noqa: BLE001
                    pass

    def _run_background_review(
        self,
        run: _Run,
        request_id: str,
        session_key: str,
        root: str,
        iterations: int = 0,
        *,
        skip_skills: bool = False,
    ) -> None:
        """CHAT-279: count the turn (Hermes nudges) and, when a review is
        due, let a cheap clone of the model save memory entries and a skill.
        The rows are read first: no review due, no model client."""
        client = None
        try:
            with closing(StateStore(self._db_path)) as store:
                sid = store.resolve_session(session_key)
                rows = (
                    [{"role_tag": m.role, "content": m.content} for m in store.get_conversation(sid)]
                    if sid is not None
                    else []
                )
            from chuk_agents_runtime.background_review import last_task

            memory_every, skills_every = nudge_intervals()
            workspace = Path(root).parent
            due = learning_due(
                workspace.joinpath(*LEARNING_STATE),
                session_key,
                iterations=iterations,
                tools_used=tools_in(last_task(rows)),
                memory_every=memory_every,
                skills_every=skills_every,
            )
            if skip_skills:
                due = type(due)(memory=due.memory, skills=False)
            if not due.any:
                return
            client = self._model_factory()
            clone = getattr(client, "cheap_clone", None)
            model = clone() if callable(clone) else client
            if model is not client:
                close = getattr(client, "close", None)
                if callable(close):
                    close()
                client = model
            try:
                model = metered(model, self._usage_sink(run), kind=LINE_AUX)
            except Exception:  # noqa: BLE001 — unmetered is better than no review
                pass
            from chuk_agents_runtime.runtime import MEMORY_DIRNAME

            with closing(SkillSettingsStore(self._db_path)) as settings:
                catalog = load_skills(root, settings=settings).catalog()
            report = run_background_review(
                model,
                rows,
                skills_root=root,
                sink=(
                    _SkillProposalSink(
                        self, request_id, run, session_key, live=False, origin="review"
                    )
                    if _skill_sink_is_card()
                    else DirectSkillSink()
                ),
                catalog=catalog,
                vault=(
                    self._secret_scrubber.scrub_obj
                    if self._secret_scrubber is not None
                    else None
                ),
                memory_root=workspace / MEMORY_DIRNAME,
                review_memory=due.memory,
                review_skills=due.skills,
                window_turns=max(1, memory_every if due.memory else 1),
            )
            logger.info(
                "background review: ran=%s memory=%s skills=%s saved=%d proposal=%s errors=%d",
                report.ran,
                due.memory,
                due.skills,
                len(report.memory_saved),
                bool(report.proposal),
                len(report.errors),
            )
        except Exception as exc:  # noqa: BLE001 — the review is optional
            logger.info("background review failed: %s", type(exc).__name__)
        finally:
            close = getattr(client, "close", None) if client is not None else None
            if callable(close):
                try:
                    close()
                except Exception:  # noqa: BLE001
                    pass

    def _automation_backend(self, run: _Run, session_key: str):
        """The automation tools' backend for this run, bound to its session.
        A fired automation run is also bound to its run and automation id
        (``for_run``), so ``automation_result`` reports for exactly that run."""
        if self._automations is None:
            return None
        backend = self._automations.bound(session_key)
        # The run's origin decides whether its model may set up automations
        # (docs/WIRE_CONTRACT.md, "Automation guards"): a run an automation
        # started may not, unless the user allowed it.
        with_origin = getattr(backend, "with_origin", None)
        if callable(with_origin):
            backend = with_origin(run.origin)
        attach = getattr(backend, "for_run", None)
        if run.automation_id and callable(attach):
            backend = attach(run.run_id, run.automation_id)
        return backend

    def _run_was_billed(self, run: _Run, loop: Any) -> bool:
        """Whether a failed run already got a model answer (and so cost the
        user money): the loop saw a response or spent tokens, or an aux or
        browser call of the run wrote a usage line. ``run.cost`` is only set
        on the success path, so it cannot tell."""
        try:
            if bool(getattr(loop, "model_answered", False)):
                return True
            if int(getattr(loop, "tokens_spent", 0) or 0) > 0:
                return True
        except Exception:  # noqa: BLE001 — unknown counts as billed below
            return True
        if run.cost:
            return True
        if not run.run_id:
            return False
        try:
            with closing(StateStore(self._db_path)) as store:
                return bool(store.usage_lines(run.run_id))
        except Exception:  # noqa: BLE001 — unreadable: do not risk a second bill
            return True

    def _finish_automation(
        self,
        run: _Run,
        *,
        ok: bool,
        error: str | None = None,
        exc: BaseException | None = None,
        model_answered: bool | None = None,
    ) -> dict | None:
        """Ask the host whether a fired ``on_change`` run counts as a change.
        ``None`` for every other run (and for a host without the hook)."""
        if not run.automation_id or run.origin != "automation":
            return None
        if run.automation_finished:
            return None
        run.automation_finished = True
        finish = getattr(self._automations, "finish_run", None)
        if not callable(finish):
            return None
        try:
            if ok:
                unreachable = self._unreachable_connectors(run.session_key)
                if unreachable:
                    try:
                        outcome = finish(
                            run.run_id, run.automation_id, ok=ok, unreachable=unreachable
                        )
                    except TypeError:  # an older host hook
                        outcome = finish(run.run_id, run.automation_id, ok=ok)
                else:
                    outcome = finish(run.run_id, run.automation_id, ok=ok)
            else:
                # The guards (retry ladder, one alert per incident) need the
                # error and whether it was the network before the model
                # answered. An older host hook takes ``ok`` only.
                answered = bool(run.cost) if model_answered is None else bool(model_answered or run.cost)
                transient = is_transient_failure(exc, model_answered=answered)
                try:
                    outcome = finish(
                        run.run_id, run.automation_id, ok=ok, error=error, transient=transient
                    )
                except TypeError:
                    outcome = finish(run.run_id, run.automation_id, ok=ok)
        except Exception:  # noqa: BLE001 — bookkeeping must not mask a result
            logger.warning("automation result failed run=%s", run.run_id, exc_info=True)
            return None
        if not isinstance(outcome, dict):
            return None
        out: dict = {"changed": bool(outcome.get("changed", True))}
        if outcome.get("summary"):
            out["summary"] = str(outcome["summary"])
        # Additive (docs/WIRE_CONTRACT.md, "Automation guards").
        if outcome.get("retry_at") is not None:
            out["retry_at"] = outcome["retry_at"]
        if outcome.get("repeated_error"):
            out["repeated_error"] = True
        return out

    # -- the agent's own model (CHAT-36) ----------------------------------
    def _agent_model(self, session_key: str) -> dict | None:
        """The model this thread's agent is set to, or ``None`` (it follows
        the task / the last run). ``{"id", "provider"?, "reasoning_effort"?}``."""
        if not session_key:
            return None
        try:
            with closing(StateStore(self._db_path)) as store:
                data = store.load_feature(session_key, AGENT_MODEL_FEATURE)
        except Exception:  # noqa: BLE001 — no stored model, the old rule
            return None
        if not data or not isinstance(data.get("id"), str) or not data["id"].strip():
            return None
        out = {"id": data["id"].strip()}
        for key in ("provider", "reasoning_effort"):
            value = data.get(key)
            if isinstance(value, str) and value.strip():
                out[key] = value.strip()
        routes = clean_routes(data.get("routes"))
        if routes:
            out["routes"] = routes
        return out

    def _model_routes(self, session_key: str) -> ModelRoutes:
        """The agent's model per kind of work (CHAT-181,
        ``chuk_agents_runtime.model_routes``): the host's environment, then
        the ``routes`` of the stored ``agent_model`` row. Also read when the
        row has no own model id."""
        data = None
        if session_key:
            try:
                with closing(StateStore(self._db_path)) as store:
                    data = store.load_feature(session_key, AGENT_MODEL_FEATURE)
            except Exception:  # noqa: BLE001 — no row, the defaults
                data = None
        try:
            return resolve_routes(data if isinstance(data, dict) else None)
        except Exception:  # noqa: BLE001 — a bad row is the defaults
            return ModelRoutes()

    def set_agent_model(
        self,
        session_key: str,
        model: str | None,
        *,
        provider: str | None = None,
        reasoning_effort: str | None = None,
        routes: Any = ...,
    ) -> dict | None:
        """Store (or with ``model=None`` drop) the agent's own model. Returns
        what is stored now (docs/agents/AGENT_MODEL.md).

        ``routes`` is the model per kind of work (CHAT-181,
        ``chuk_agents_runtime.model_routes``). Left out, the stored routes
        stay, also when the own model is dropped; ``None`` or ``{}`` clears
        them."""
        data = None
        if isinstance(model, str) and model.strip():
            data = {"id": model.strip()}
            if isinstance(provider, str) and provider.strip():
                data["provider"] = provider.strip()
            if isinstance(reasoning_effort, str) and reasoning_effort.strip():
                data["reasoning_effort"] = reasoning_effort.strip()
        with closing(StateStore(self._db_path)) as store:
            if routes is ...:
                old = store.load_feature(session_key, AGENT_MODEL_FEATURE)
                kept = clean_routes(old.get("routes")) if isinstance(old, dict) else None
            else:
                kept = clean_routes(routes)
            if kept:
                data = {**(data or {}), "routes": kept}
            store.save_feature(session_key, AGENT_MODEL_FEATURE, data)
        logger.info(
            "agent model %s session=%s model=%s",
            "set" if data else "cleared", session_key, (data or {}).get("id") or "-",
        )
        return self._agent_model(session_key)

    def _handle_agent_model_set(self, request_id: str, payload: dict) -> None:
        session_key = payload.get("session_key")
        reply: dict = {"type": AGENT_MODEL_REPLY, "session_key": session_key if isinstance(session_key, str) else ""}
        if not isinstance(session_key, str) or not session_key:
            self._terminal(request_id, {**reply, "error": "agent_model_set needs a session_key"})
            return
        model = payload.get("model")
        try:
            stored = self.set_agent_model(
                session_key,
                model if isinstance(model, str) else None,
                provider=payload.get("provider") if isinstance(payload.get("provider"), str) else None,
                reasoning_effort=(
                    payload.get("reasoning_effort")
                    if isinstance(payload.get("reasoning_effort"), str)
                    else None
                ),
                # CHAT-181: absent = keep the stored routes.
                routes=payload["routes"] if "routes" in payload else ...,
            )
        except Exception as exc:  # noqa: BLE001 — the serve loop must survive
            self._terminal(request_id, {**reply, "error": f"agent model failed: {type(exc).__name__}"})
            return
        self._terminal(request_id, {**reply, "model": stored})

    def _unreachable_connectors(self, session_key: str) -> list[str]:
        """The session's forwarded connectors that are not connected now
        (CHAT-38). The browser entry is the host's own and is left out; a
        connector the user turned off is not "unreachable". Never raises."""
        try:
            with self._mcp_lock:
                manager = self._mcp_managers.get(session_key)
            if manager is None:
                return []
            names: list[str] = []
            for row in manager.status():
                server = str(row.get("server") or "")
                if not server or server == "playwright" or row.get("connected"):
                    continue
                if row.get("error") in (None, "", "disabled"):
                    continue
                names.append(server)
            return names
        except Exception:  # noqa: BLE001 — bookkeeping must not mask a result
            return []

    # -- agent mail (docs/AGENT_MAIL.md §7) --------------------------------
    def _handle_mail_key(self, request_id: str, payload: dict) -> None:
        """Hand a sealed ``agent_mail_key`` frame to the host's mail service.
        The log line names the outcome, never a key."""
        accept = getattr(self._agent_mail, "accept_key_frame", None)
        if accept is None:
            logger.warning("agent_mail_key dropped request=%s: agent mail is not enabled", request_id)
            return
        try:
            outcome = accept(payload)
        except Exception as exc:  # noqa: BLE001 — a bad key frame must not kill the reader
            logger.warning("agent_mail_key failed request=%s: %s", request_id, type(exc).__name__)
            return
        logger.info("agent_mail_key request=%s: %s", request_id, outcome)

    def _mail_binding(self, run: _Run) -> MailBinding | None:
        """The mail access of this run, or ``None`` for no mail tools.

        A restricted run gets its one mail. A full run gets the whole set,
        with ``user_requested`` True only when the user started it in the
        chat (``origin == "app"``): a fired automation, a job wake or a mail
        run never sends past the server's draft rule.
        """
        service = self._agent_mail
        if service is None:
            return None
        try:
            client = service.client()
        except Exception:  # noqa: BLE001 — no mailbox is no mail tools, never a failed run
            client = None
        if client is None:
            return None
        if run.profile == PROFILE_MAIL_UNTRUSTED:
            if run.mail_message_id is None:
                return None
            return MailBinding(client=client, message_id=run.mail_message_id)
        return MailBinding(client=client, user_requested=run.origin == ORIGIN_APP)

    def _run_restricted_mail(self, run: _Run) -> None:
        """The restricted run of ONE mail from an unknown sender
        (docs/AGENT_MAIL.md §2, §7).

        No shell, no files, no browser, no memory, no MCP, no skills, no chat
        search and no workspace: the four tools of the mail, a short prompt of
        its own, and nothing else. It streams nothing to the app, adds nothing
        to any chat thread and exports no transcript. Its output is the note
        on the mail.

        Its messages go to a store of their own (:data:`MAIL_UNTRUSTED_DB`):
        they hold the untrusted text, and ``search_chats`` of a full run reads
        every session of the executor's store. The run row stays in the
        executor's store, like every run, without the model's last message.
        """
        binding = self._mail_binding(run)
        if binding is None:
            message = "mail unavailable"
            self._record_run(run, failed=message)
            self._forget(run.request_id)
            self._call_hook(
                self._on_run_finished,
                self._run_summary(run, reason="failed", final_answer=None, error=message),
            )
            return
        model = None
        guard = None
        try:
            # Inside the try: a failure here is this run's failure, recorded
            # on its row, and never an error frame to the app.
            model = self._model_factory()
            cancel_model = getattr(model, "cancel", None)
            if callable(cancel_model):
                run.kill.on_interrupt(cancel_model)
            loop = build_runtime(
                model,
                db_path=str(Path(self._db_path).with_name(MAIL_UNTRUSTED_DB)),
                environment=NoSandbox(),
                workspace=None,
                max_iterations=MAIL_RESTRICTED_MAX_ITERATIONS,
                system_prompt=None,
                base_instructions=RESTRICTED_INSTRUCTIONS,
                enable_memory=False,
                enable_skills=False,
                enable_chat_search=False,
                enable_terminal=False,
                enable_browser=False,
                enable_mcp=False,
                enable_tool_search=False,
                version_workspace=False,
                agent_mail=binding,
                tool_allowlist=RESTRICTED_TOOL_NAMES,
                kill_switch=run.kill,
            )
            guard = self._arm_run_guard(
                run,
                limit=min(self._run_max_seconds or MAIL_RESTRICTED_MAX_SECONDS, MAIL_RESTRICTED_MAX_SECONDS),
            )
            self._bind_trace_scrubber()
            with trace_run_scope(run.run_id or run.request_id, run.session_key):
                result = loop.run(run.session_key, run.prompt)
        except Exception as exc:  # noqa: BLE001 — one bad mail must not kill the worker
            message = getattr(exc, "user_message", None) or _human_failure(exc)
            self._record_run(run, failed=message)
            self._forget(run.request_id)
            self._call_hook(
                self._on_run_finished,
                self._run_summary(run, reason="failed", final_answer=None, error=message),
            )
            return
        finally:
            self._close_run_guard(run, guard)
            close = getattr(model, "close", None)
            if callable(close):
                try:
                    close()
                except Exception:  # noqa: BLE001 — cleanup must not mask a result
                    pass
        reason = (
            RUN_TIMEOUT_REASON
            if run.timed_out and result.reason is StopReason.INTERRUPTED
            else result.reason.value
        )
        # The last message came from a model that read untrusted text: it is
        # not kept in the run row, and the host is not handed it.
        self._record_run(run, result=dataclass_replace(result, final_answer=None), reason=reason)
        self._forget(run.request_id)
        self._call_hook(
            self._on_run_finished,
            self._run_summary(
                run,
                reason=reason,
                final_answer=None,
                iterations=result.iterations,
                tokens_spent=result.tokens_spent,
            ),
        )

    # -- run heartbeat (protocol.heartbeat_payload) ------------------------
    def _arm_heartbeat(
        self, run: _Run, phase: str = PHASE_PREPARING
    ) -> "_Heartbeat | None":
        """Start this run's ``heartbeat`` emitter, or ``None`` when it is off.

        Armed when the task is accepted: the first beat goes out at once, with
        the phase the run is in (``queued`` behind another task, else
        ``preparing``; docs/WIRE_CONTRACT.md, ``heartbeat.phase``), so the app
        knows within one round trip what the host does with its message. Then
        one beat per phase change (:meth:`_set_phase`) and one every
        :attr:`_heartbeat_seconds` on the run's own relay request, until the
        run's terminal stops it (:meth:`_stop_beat`). Never persisted — a
        replay carries transcript, not liveness.
        """
        interval = self._heartbeat_seconds
        if not interval or interval <= 0:
            return None
        beat = _Heartbeat(
            lambda payload: self._event(run.request_id, payload),
            interval=interval,
            run_id=run.run_id,
            session_key=run.session_key,
            phase=phase,
        )
        with self._beats_lock:
            old = self._beats.pop(run.request_id, None)
            self._beats[run.request_id] = beat
        if old is not None:
            old.cancel()
        beat.start(f"heartbeat-{run.request_id}")
        return beat

    def _beat_for(self, request_id: str) -> "_Heartbeat | None":
        with self._beats_lock:
            return self._beats.get(request_id)

    def _stop_beat(self, request_id: str) -> None:
        """Stop the run's heartbeat. Idempotent; called before every terminal
        of the request, so no beat can follow the frame that closes it."""
        with self._beats_lock:
            beat = self._beats.pop(request_id, None)
        if beat is not None:
            beat.cancel()

    def _set_phase(self, request_id: str, phase: str, tool: str | None = None) -> None:
        """What the run does now (docs/WIRE_CONTRACT.md, ``heartbeat.phase``);
        a change goes out as a heartbeat at once. A run without a beat (the
        heartbeat is off) ignores it."""
        beat = self._beat_for(request_id)
        if beat is not None:
            beat.set_phase(phase, tool)

    def _set_retry(self, request_id: str, info: dict | None) -> None:
        """A model call retry waits (``info``) or starts (``None``);
        docs/WIRE_CONTRACT.md, ``heartbeat.retry``."""
        beat = self._beat_for(request_id)
        if beat is not None:
            beat.set_retry(info)

    def _wait_user(self, event: threading.Event, kill: Any, timeout: float | None) -> bool:
        """Wait for a user answer (``event``) for at most ``timeout`` seconds
        (CHAT-249, audit item 31). Event-driven: the answer and the run's Stop
        both wake the wait at once, so it does not poll. The ESTOP sentinel is
        a file nobody signals, so with one configured the wait still looks
        once per :data:`USER_WAIT_SLICE_S`. True when ``event`` is set."""
        if event.is_set():
            return True
        wait = None if timeout is None else max(0.0, timeout)
        on_interrupt = getattr(kill, "on_interrupt", None)
        off_interrupt = getattr(kill, "off_interrupt", None)
        linked = isinstance(event, _WakeEvent) and callable(on_interrupt) and callable(off_interrupt)
        if not linked:
            # Something this helper cannot wake: poll as before.
            wait = self._poll if wait is None else min(wait, self._poll)
            return event.wait(wait)
        if getattr(kill, "estop_path", None) is not None:
            wait = USER_WAIT_SLICE_S if wait is None else min(wait, USER_WAIT_SLICE_S)
        wake = threading.Event()
        event.link(wake)
        on_interrupt(wake.set)
        try:
            wake.wait(wait)
        finally:
            event.unlink(wake)
            off_interrupt(wake.set)
        return event.is_set()

    @contextmanager
    def _waiting_user(self, request_id: str):
        """Phase ``waiting_user`` while the block runs (an approval, a secret,
        a takeover), then back to what the run did before."""
        beat = self._beat_for(request_id)
        if beat is not None:
            beat.enter_wait()
        try:
            yield
        finally:
            if beat is not None:
                beat.leave_wait()

    # -- wall-clock guard (Bead cowork-qxa) --------------------------------
    def _arm_run_guard(self, run: _Run, *, limit: float | None = None) -> threading.Timer | None:
        """Start the run's wall-clock timer, or ``None`` when the guard is off.
        ``limit`` overrides the executor's budget (the restricted mail run)."""
        if limit is None:
            limit = self._run_max_seconds
        if not limit or limit <= 0:
            return None
        timer = threading.Timer(limit, self._on_run_guard, args=(run,))
        timer.daemon = True
        run.guard_timer = timer
        timer.start()
        return timer

    def _close_run_guard(self, run: _Run, guard: threading.Timer | None) -> None:
        """The run ended: cancel its guard, also one re-armed while parked."""
        run.guard_closed = True
        for timer in (guard, run.guard_timer):
            if timer is not None:
                timer.cancel()

    def _parked_seconds(self, run: _Run) -> float:
        current = 0.0 if run.parked_since is None else time.monotonic() - run.parked_since
        return run.parked_total + max(0.0, current)

    def _on_run_guard(self, run: _Run) -> None:
        """The run outlived its wall-clock budget: stop it the way a user's stop
        does (kill switch -> the model call is cancelled, the loop ends at its
        next poll). ``timed_out`` turns the resulting ``interrupted`` into
        ``timeout`` when the run closes.

        Time the run spent parked on a paused AI service (incident 2026-12-25)
        does not count: the guard adds it and looks again later. A parked run
        has its own 24 h limit (``model_retry.PausePolicy``)."""
        if run.guard_closed:
            return
        extra = self._parked_seconds(run) - run.parked_credited
        if run.parked_since is not None or extra > 1.0:
            run.parked_credited += max(0.0, extra)
            timer = threading.Timer(
                max(extra, PARKED_GUARD_RECHECK_S), self._on_run_guard, args=(run,)
            )
            timer.daemon = True
            run.guard_timer = timer
            if not run.guard_closed:
                timer.start()
            return
        run.timed_out = True
        logger.warning(
            "task %s: run exceeded %.0fs wall clock; stopping it",
            run.request_id,
            self._run_max_seconds,
        )
        try:
            run.kill.interrupt()
        except Exception:  # noqa: BLE001 — the guard must never take the worker down
            pass

    # -- transcript export (the agent's long-term search) ----------------
    def _on_tool_event(self, request_id: str, session_key: str, fields: dict) -> None:
        """One finished native tool call: the wire frame to the app, then the
        transcript file catches up with the store (best-effort). A Playwright
        browser tool first updates the browser state, so a `browser_view`
        opened/closed lands before the tool frame it came from."""
        state = browser_state_from_tool(
            fields.get("name"), fields.get("arguments"), fields.get("status")
        )
        if state is not None:
            self._set_browser_open(state, request_id, session_key)
        self._event(request_id, tool_payload(**fields))
        self._export_transcript(session_key)

    def _export_transcript(self, session_key: str) -> None:
        """Append what the store holds since the last export to
        ``<workspace>/transcript/<thread>.md`` (:mod:`chuk_agents_runtime.transcript_export`).
        No workspace, no export. Never raises: the transcript is a convenience
        for the agent, the run's result must not depend on it."""
        if not self._workspace:
            return
        try:
            exporter = self._transcript_exporter
        except AttributeError:
            exporter = None
        if exporter is None:
            try:
                # The exporter's own credential-shape redaction, plus the
                # vault's exact-value masks (docs/WIRE_CONTRACT.md, "Secrets"):
                # the transcript is a file the agent can read back.
                exporter = TranscriptExporter(
                    self._workspace,
                    scrub=lambda text: self._scrub_text(redact_secrets(text)),
                )
            except Exception:  # noqa: BLE001 — an unwritable workspace: no export
                return
            self._transcript_exporter = exporter
        try:
            with closing(StateStore(self._db_path)) as store:
                exporter.export(store, session_key)
        except Exception:  # noqa: BLE001 — bookkeeping must not mask a result
            logger.debug("transcript export failed for %s", session_key, exc_info=True)

    # -- run records (docs/WIRE_CONTRACT.md) -----------------------------
    def _record_run_effort(self, run: _Run, effort: str) -> None:
        """Best-effort: write the clamped ``reasoning_effort`` onto the run's
        row. A store failure loses the note, never the run."""
        if not run.run_id:
            return
        try:
            with closing(StateStore(self._db_path)) as store:
                store.update_run_reasoning_effort(run.run_id, effort)
        except Exception:  # noqa: BLE001 — bookkeeping must not mask a result
            pass

    def _record_run(
        self,
        run: _Run,
        *,
        result=None,
        failed: str | None = None,
        reason: str | None = None,
    ) -> dict[str, Any]:
        """Close the run's ``runs`` row. Best-effort: a store failure loses the
        record, never the result the app is about to receive. Returns the closed
        row's stamps (``started_at`` / ``finished_at`` / ``first_mid`` /
        ``last_mid``) for the ``done`` frame — empty when nothing was recorded."""
        if not run.run_id:
            return {}
        try:
            with closing(StateStore(self._db_path)) as store:
                if failed is not None:
                    store.fail_run(run.run_id, reason=failed)
                elif result is not None:
                    timings = getattr(result, "timings", None)
                    run_cost = self._price_run(run, timings)
                    store.finish_run(
                        run.run_id,
                        reason=reason or result.reason.value,
                        # Masked before it is a row; the ``done`` frame is masked
                        # again by the sealer.
                        final_answer=self._scrub_text(result.final_answer),
                        iterations=result.iterations,
                        tokens_spent=result.tokens_spent,
                        # Where the wall clock went, so a slow run is diagnosable
                        # from its row instead of from message timestamps.
                        timings=timings and timings.as_row(),
                        cost_eur=run_cost,
                    )
                    # The run's own calls are its ``run`` line; the aux and
                    # browser lines were written as their calls ended.
                    if timings is not None and (
                        timings.prompt_tokens or timings.completion_tokens
                    ):
                        store.add_usage_line(
                            run_id=run.run_id,
                            session_key=run.session_key,
                            kind=LINE_RUN,
                            model=run.priced_model,
                            provider=run.priced_provider,
                            prompt_tokens=timings.prompt_tokens,
                            completion_tokens=timings.completion_tokens,
                            cached_tokens=timings.cached_tokens,
                            cost_eur=run_cost,
                        )
                    run.cost = with_context(
                        cost_block(store.usage_lines(run.run_id)),
                        timings and timings.as_row(),
                    )
                stamps = run_stamp_fields(store.get_run(run.run_id))
        except Exception:  # noqa: BLE001 — bookkeeping must not mask a result
            return {}
        # Research #117: the thread's latest finished turn changed.
        self._emit_thread_read_state(run)
        return stamps

    @staticmethod
    def _run_summary(
        run: _Run,
        *,
        reason: str,
        final_answer: str | None,
        iterations: int = 0,
        tokens_spent: int = 0,
        error: str | None = None,
        automation_result: dict | None = None,
        goal: dict | None = None,
    ) -> dict:
        """What the host's ``on_run_finished`` hook receives. No transcript: the
        host decides whether and how to notify; content stays in the store."""
        return {
            "run_id": run.run_id,
            "session_key": run.session_key,
            "request_id": run.request_id,
            "prompt": run.prompt,
            "reason": reason,
            "has_answer": bool(final_answer),
            "final_answer": final_answer,
            "iterations": iterations,
            "tokens_spent": tokens_spent,
            "error": error,
            "started_at": run.started_at,
            "finished_at": time.time(),
            # docs/WIRE_CONTRACT.md, "Automations": who started the run.
            "origin": run.origin,
            "automation_id": run.automation_id,
            # docs/WIRE_CONTRACT.md, "Event triggers": ``{"changed": false}``
            # = an on_change run with nothing new; the host stays quiet.
            "automation_result": automation_result,
            # Where the run's time went, one line (bead chuk_chat-4xc5).
            "timing": run.timing,
            # docs/WIRE_CONTRACT.md, "Goal mode": the goal after this run.
            # ``continues`` = the next round is queued (the host stays
            # quiet); ``needs_user`` = blocked, the user must act.
            "goal": goal,
        }

    # -- MCP credential forwarding (§9, §10) -----------------------------
    def _forwarded_mcp_servers(self, run: _Run, session_key: str) -> list[dict]:
        """The connectors this run speaks to, without the browser entry.

        A frame that carried ``mcp_servers`` (also an empty list) is the app's
        current choice: it is kept for the session and used. A run of a
        connectorless origin carries none, so it gets the list the session's
        last task brought. Then the cached manager is reused (same signature),
        and a browser entry added for the panel does not drop the other
        connectors.
        """
        with self._mcp_lock:
            if run.mcp_servers is not None:
                self._mcp_forwarded[session_key] = list(run.mcp_servers)
                forwarded = list(run.mcp_servers)
            elif run.origin in CONNECTORLESS_ORIGINS:
                cached = self._mcp_forwarded.get(session_key)
                if cached is not None:
                    return list(cached)
                forwarded = None
            else:
                return []
        if forwarded is not None:
            # On disk too, so a scheduled run after a host restart still has
            # the session's connectors (CHAT-37). Sealed, no access tokens.
            _mcp_grants.FORWARDED.put(session_key, forwarded)
            return forwarded
        stored = _mcp_grants.FORWARDED.get(session_key)
        if stored is None:
            return []
        with self._mcp_lock:
            self._mcp_forwarded.setdefault(session_key, list(stored))
        return list(stored)

    def _forget_session_mcp(self, *, close: bool, session_key: str) -> None:
        """Drop everything cached for this session's MCP connectors.

        ``close`` also shuts the cached manager down (it joins transport threads
        and stops any stdio subprocess), which is what an empty ``mcp_servers``
        list needs: the connectors it spoke for are gone. A caller that already
        closed the manager itself passes ``close=False``.

        Never raises — shutdown must not take a task down with it.
        """
        with self._mcp_lock:
            manager = self._mcp_managers.pop(session_key, None)
            self._mcp_signatures.pop(session_key, None)
            self._mcp_refresh_baseline.pop(session_key, None)
            self._mcp_refresh_seen.pop(session_key, None)
            self._mcp_entry_meta.pop(session_key, None)
            self._mcp_pending_credentials.pop(session_key, None)
        if close and manager is not None:
            try:
                manager.close()
            except Exception:  # noqa: BLE001 — shutdown must not raise
                pass

    def _session_mcp_manager(
        self, session_key: str, mcp_servers: list[dict] | None
    ) -> MCPManager | None:
        """Get or build this session's MCPManager from the forwarded servers.

        The manager is cached per session and reused across the session's tasks,
        so the transport threads and any subprocesses live once, not per task.
        A new task whose ``mcp_servers`` differ from what built the cached manager
        rebuilds it (the UI changed the connections); an identical list reuses it.

        Best-effort by contract: a bad entry is skipped inside
        :func:`configs_from_entries`, an unreachable server is skipped inside
        ``MCPManager.start`` (via ``register_mcp_tools`` in ``build_runtime``),
        and any unexpected error here is swallowed so the task still runs — just
        without those tools. Returns ``None`` when nothing was forwarded.
        """
        if not mcp_servers:
            # The user disconnected the last connector (or a chuk_chat row went
            # away). A manager cached from an earlier task of this session holds
            # live transport threads and, for a stdio server, a subprocess: drop
            # it here rather than let it outlive the connectors it speaks for.
            self._forget_session_mcp(close=True, session_key=session_key)
            return None
        # Redacted projection: a rotated access/refresh token or a new expiry is
        # NOT a changed connector and must reuse the cached manager.
        signature = _mcp_signature(mcp_servers)
        with self._mcp_lock:
            existing = self._mcp_managers.get(session_key)
            hit = (
                existing is not None
                and self._mcp_signatures.get(session_key) == signature
            )
            stale = existing if (existing is not None and not hit) else None
        if hit:
            # Same connectors, possibly fresher credentials: the signature
            # ignores the rotating fields on purpose, so carry them into the
            # cached configs or the device's newer bearer would be ignored and
            # every connector would pay a refresh round-trip it did not need.
            self._adopt_rotating_credentials(session_key, existing, mcp_servers)
            return existing
        # Close a superseded manager outside the lock — close() joins threads.
        if stale is not None:
            try:
                stale.close()
            except Exception:  # noqa: BLE001 — shutdown must not raise
                pass
        try:
            account_token = (
                self._account_token_provider()
                if self._account_token_provider is not None
                else None
            )
            configs, errors = configs_from_entries(
                mcp_servers, account_token=account_token
            )
            if not configs:
                # Nothing usable was forwarded: record why (bad entries) and run
                # without MCP rather than caching an empty manager per signature.
                # The stale manager, if there was one, was already closed above.
                self._forget_session_mcp(close=False, session_key=session_key)
                return None
            manager = MCPManager(
                configs,
                errors=errors,
                # Fires from refresh_token() after its lock is released, only
                # when the provider issued a DIFFERENT refresh token: the
                # back-channel that brings a rotated token home (mcp_credentials).
                on_credentials_rotated=self._mcp_rotation_listener(session_key),
                # The sandbox browser is the box's, not the session's: every
                # session of the box gets the same shared connection.
                connection_factory=self._mcp_connection_factory(session_key),
                tool_cache=self._mcp_tool_cache,
            )
            # Login vault placeholders are resolved (or refused) here, on the
            # one path every browser call takes (Hermes H32).
            # Cards and contacts (CHAT-185) too: a card fill asks the user
            # (action class ``payment``) through the session's live run.
            manager.call_guard = vault_guard(
                self._secrets, session_key, approver=self._payment_approver(session_key)
            )
            with self._mcp_lock:
                self._mcp_entry_meta[session_key] = _entry_meta(mcp_servers)
        except Exception:  # noqa: BLE001 — building MCP must never crash a task
            return None
        with self._mcp_lock:
            self._mcp_managers[session_key] = manager
            self._mcp_signatures[session_key] = signature
            baseline: dict[str, str | None] = {}
            seen: dict[str, set[str]] = {}
            for c in configs:
                rt = (c.oauth or {}).get("refresh_token")
                baseline[c.name] = rt
                seen[c.name] = {rt} if rt else set()
            self._mcp_refresh_baseline[session_key] = baseline
            self._mcp_refresh_seen[session_key] = seen
        return manager

    def _mcp_connection_factory(self, session_key: str):
        """The ``connection_factory`` of a session's MCPManager: the box's
        shared :class:`BoxBrowser` for the sandbox browser entry, a connection
        of its own for every other server."""
        from chuk_agents_runtime import MCPConnection

        rotated = self._mcp_rotation_listener(session_key)

        def factory(config):
            shared = self._box_browser_for(config)
            if shared is not None:
                return shared
            return MCPConnection(config, on_credentials_rotated=rotated)

        return factory

    def _box_browser_for(self, config) -> BoxBrowser | None:
        """The one :class:`BoxBrowser` of the box this entry execs into, made
        on first sight; ``None`` for any server that is not a sandbox browser.

        Two servers on one profile is not a thing (``browser-mcp-owner.py``
        refuses the second), so all sessions of a box share this one."""
        box = box_of(config)
        if box is None:
            return None
        tools_path = None
        if self._db_path and self._db_path != ":memory:":
            tools_path = os.path.join(os.path.dirname(os.path.abspath(self._db_path)), TOOLS_FILE)

        def prepare(launch_config, _box=box):
            return self._prepare_box_launch(_box, launch_config)

        with self._mcp_lock:
            shared = self._box_browsers.get(box)
            if shared is None:
                # Shared by the process: another executor that serves the
                # same box gets the same server.
                shared = _box_browser.acquire(
                    box, config, tools_path=tools_path, prepare=prepare
                )
                self._box_browsers[box] = shared
            else:
                shared.adopt(config, prepare)
        return shared

    def _launch_box_browser(self, box: str) -> None:
        """Start the box's shared browser server if it is not running, so the
        live view has a display to serve. It starts on first use; opening the
        view is a use. Off with ``AGENTS_BROWSER_AUTO_OPEN=0``. Never raises."""
        with self._mcp_lock:
            shared = self._box_browsers.get(box)
            if shared is None:
                # The view names a box by its container id; the entry by its
                # name. A box is the one whose server runs there, or the one
                # whose environment has that container.
                for name, candidate in self._box_browsers.items():
                    env = self._box_envs.get(name)
                    if candidate.target == box or (
                        env is not None and getattr(env, "container_id", None) == box
                    ):
                        shared = candidate
                        break
        if shared is None or shared.launched or not self._may_open_browser():
            return
        try:
            shared.ensure()
        except Exception:  # noqa: BLE001 — the view reports what it finds
            pass

    def _adopt_rotating_credentials(
        self, session_key: str, manager: MCPManager, mcp_servers: list[dict]
    ) -> None:
        """On a cache hit, MERGE the incoming credentials into the cached configs
        (bead cowork-lwc, tightened after 47's review).

        ``_mcp_signature`` drops ``access_token``, ``oauth.refresh_token`` and
        ``oauth.expires_at``, so a hit means "same connectors", not "same tokens".
        The device forwards what IT holds. That is usually fresh — but not the
        truth once the host has refreshed a connector itself: providers that
        rotate refresh tokens (Google, Okta, Auth0) issue a NEW one and kill the
        old, and the device still holds the old. Replacing the block wholesale
        would put the dead token back, and every later refresh would fail with
        ``invalid_grant`` — the connector dies for good. Hence a merge:

        - identity fields (token_endpoint, client_id, client_secret, resource,
          scope, issuer) are always taken from the device;
        - ``refresh_token`` / ``expires_at`` are taken ONLY when the device sends
          a refresh token it has NEVER sent before (``_mcp_refresh_seen``) — the
          user signed in again on the device, or the device is handing the host's
          own rotated token back. That token becomes the device's current grant
          (``_mcp_refresh_baseline``). A token seen before is a replay of an old
          payload and changes nothing;
        - ``access_token`` follows the same rule, plus: while the host has not
          rotated anything AND the payload belongs to the current grant, a
          fresher device bearer (and expiry) is welcome.

        The write happens under the connection's refresh lock, so it cannot
        interleave with a ``refresh_token()`` in flight. The config is read when
        the transport is (re)built and inside ``refresh_token()``; the headers of
        an already-open transport were frozen at connect, so an adopted bearer
        takes effect at the next (re)connect or refresh, not mid-flight. Only
        present values are adopted; best-effort — never fails the task.
        """
        try:
            account_token = (
                self._account_token_provider()
                if self._account_token_provider is not None
                else None
            )
            fresh, _errors = configs_from_entries(mcp_servers, account_token=account_token)
        except Exception:  # noqa: BLE001 — a bad list must not fail a task that has a manager
            return
        by_name = {config.name: config for config in fresh}
        with self._mcp_lock:
            baseline = self._mcp_refresh_baseline.setdefault(session_key, {})
            seen_by_name = self._mcp_refresh_seen.setdefault(session_key, {})
            # The device may have renamed/re-identified; keep the echo current.
            self._mcp_entry_meta[session_key] = _entry_meta(mcp_servers)
            pending = self._mcp_pending_credentials.setdefault(session_key, {})
        for config in manager.configs:
            incoming = by_name.get(config.name)
            if incoming is None:
                continue
            incoming_oauth = incoming.oauth or {}
            connection = manager.connections.get(config.name)
            lock = getattr(connection, "_refresh_lock", None)
            with lock if lock is not None else nullcontext():
                current_oauth = config.oauth or {}
                seen = seen_by_name.setdefault(config.name, set())
                device_grant = baseline.get(config.name)  # the device's current grant
                host_current = current_oauth.get("refresh_token")
                incoming_rt = incoming_oauth.get("refresh_token")
                # Never seen from this device -> a re-sign-in (or the host's own
                # rotated token handed back). Seen before -> a stale replay.
                device_reauth = bool(incoming_rt) and incoming_rt not in seen
                host_rotated = host_current is not None and host_current != device_grant
                same_grant = not incoming_rt or incoming_rt == device_grant

                merged = dict(current_oauth)
                for key, value in incoming_oauth.items():
                    if key not in _ROTATING_OAUTH:
                        merged[key] = value  # identity fields: device is authoritative
                if device_reauth:
                    for key in _ROTATING_OAUTH:
                        if key in incoming_oauth:
                            merged[key] = incoming_oauth[key]
                    with self._mcp_lock:
                        baseline[config.name] = incoming_rt
                        seen.add(incoming_rt)
                        # Either the device hands the host's rotated token back
                        # (the ack) or it re-signed-in and the pending frame is
                        # obsolete. Both stop the re-send.
                        pending.pop(config.name, None)
                    if incoming.auth_token:
                        config.auth_token = incoming.auth_token
                elif not host_rotated and same_grant:
                    if "expires_at" in incoming_oauth:
                        merged["expires_at"] = incoming_oauth["expires_at"]
                    if incoming.auth_token:
                        config.auth_token = incoming.auth_token
                # else: the host rotated (device stale) or the payload belongs to
                # an older grant — keep the host's refresh_token / expires_at /
                # access_token untouched.
                if merged != current_oauth:
                    config.oauth = merged

    def _mcp_rotation_listener(self, session_key: str):
        """The ``on_credentials_rotated`` hook for this session's MCPManager.

        ``refresh_token()`` calls it AFTER releasing its lock, only when the
        provider issued a different refresh token (a rotation), with the config
        already updated. The listener builds the ``mcp_credentials`` frame
        (docs/WIRE_CONTRACT.md) from the config plus the device's own identity
        echo, sends it at once on the running task's stream, and parks it as
        pending so it is re-sent at every task start and replay until the device
        forwards the rotated token back. Never raises into the tool call.
        """

        def listener(name: str, config) -> None:
            try:
                with self._mcp_lock:
                    meta = self._mcp_entry_meta.get(session_key, {}).get(name, {})
                payload = mcp_credentials_payload(
                    session_key=session_key,
                    connector_id=meta.get("id"),
                    name=str(meta.get("name") or name),
                    url=str(meta.get("url") or getattr(config, "url", "") or ""),
                    access_token=getattr(config, "auth_token", None),
                    oauth=dict(getattr(config, "oauth", None) or {}),
                )
                with self._mcp_lock:
                    self._mcp_pending_credentials.setdefault(session_key, {})[name] = payload
                    request_id = self._mcp_active_request.get(session_key)
                if request_id:
                    self._event(request_id, payload)
            except Exception:  # noqa: BLE001 — a relay problem must not kill a tool call
                pass

        return listener

    def _send_mcp_tools(
        self, session_key: str, request_id: str, manager: object | None
    ) -> None:
        """Tell the app what each connector answered with.

        The device cannot know: it forwards the connectors and the host dials
        them. Without this the connector list shows "0 tools" next to a server
        that is connected and working (and the user has no way to tell that
        apart from one that is broken). Sent once per task, after the manager is
        up — that is the moment the answer exists.

        Best-effort in every direction: no manager, no frame; a server that
        failed is reported with its error instead of being left out, because
        "tried and refused" is the thing worth showing.
        """
        servers = self._mcp_tools_servers(session_key, manager)
        if not servers:
            return
        try:
            self._event(
                request_id,
                mcp_tools_payload(session_key=session_key, servers=servers),
            )
        except Exception:  # noqa: BLE001 — a relay problem must not kill the task
            pass

    def _mcp_tools_servers(self, session_key: str, manager: object | None) -> list[dict]:
        """One entry per connector of [manager]: what it answered with.

        Shared by the task path (an event on the running stream) and the probe
        path (a terminal on its own request), so the two can never describe the
        same connector differently.
        """
        if manager is None:
            return []
        try:
            connections = dict(getattr(manager, "connections", {}) or {})
        except Exception:  # noqa: BLE001
            return []
        if not connections:
            return []
        with self._mcp_lock:
            meta = dict(self._mcp_entry_meta.get(session_key, {}))
        servers: list[dict] = []
        for name, connection in connections.items():
            entry = meta.get(name, {})
            try:
                tools = list(getattr(connection, "tools", []) or [])
            except Exception:  # noqa: BLE001
                tools = []
            error = getattr(connection, "error", None)
            # ``auth`` / ``network`` / ``other``: what the app should offer
            # (a new sign-in, or nothing but waiting). A connection object
            # that does not classify (an older runtime, a test fake) says
            # ``other``, never a guess from the error text.
            kind = getattr(connection, "error_kind", None) if error else None
            if error and kind not in ("auth", "network", "other"):
                kind = "other"
            config = getattr(connection, "config", None)
            client_id = str(((getattr(config, "oauth", None) or {}).get("client_id")) or "")
            # The stdio package check (mcp_package_check): an unpinned version
            # or a non-registry source. A refused launch is an ``error``.
            try:
                warnings = [str(w) for w in (getattr(connection, "warnings", None) or [])]
            except Exception:  # noqa: BLE001
                warnings = []
            servers.append(
                {
                    "id": entry.get("id"),
                    "name": str(entry.get("name") or name),
                    "url": str(entry.get("url") or ""),
                    "connected": not error and bool(tools),
                    "tools": [
                        {
                            "name": str(getattr(tool, "name", "") or ""),
                            "description": str(getattr(tool, "description", "") or ""),
                        }
                        for tool in tools
                    ],
                    **({"error": str(error), "error_kind": kind} if error else {}),
                    # The registered OAuth client the answer was got with (a
                    # public id, not a secret). The app drops an answer about
                    # a sign-in it has since replaced (a frame that was in
                    # flight across a Reconnect).
                    **({"client_id": client_id} if client_id else {}),
                    **({"warnings": warnings} if warnings else {}),
                }
            )
        return servers

    def _handle_chat_tool(self, request_id: str, payload: dict) -> None:
        """Hand one ``chat_tool`` frame to the host (``on_agent_frame``) off
        the frame loop: a command may run for minutes. No host hook: one
        ``ok: false`` answer, so the app's tool call ends at once."""
        hook = self._on_agent_frame
        call_id = payload.get("call_id") if isinstance(payload.get("call_id"), str) else ""
        if hook is None:
            self._terminal(request_id, {"type": "chat_tool_result", "call_id": call_id,
                                        "ok": False, "error": "chat tools are not enabled on this computer"})
            return

        def work() -> None:
            try:
                answer = hook(payload)
            except Exception as exc:  # noqa: BLE001 — never kill the serve loop
                answer = {"type": "chat_tool_result", "call_id": call_id, "ok": False,
                          "error": f"the computer failed: {type(exc).__name__}"}
            if not isinstance(answer, dict) or answer.get("type") != "chat_tool_result":
                answer = {"type": "chat_tool_result", "call_id": call_id, "ok": False,
                          "error": "chat tools are not enabled on this computer"}
            try:
                self._terminal(request_id, answer)
            except Exception as exc:  # noqa: BLE001
                logger.info("chat tool answer failed: %s", type(exc).__name__)

        threading.Thread(target=work, name=f"chat-tool-{request_id[:8]}", daemon=True).start()

    def _handle_mcp_probe(self, request_id: str, payload: dict) -> None:
        """Dial the forwarded connectors now and answer with what they hold.

        The app signs in to an MCP server itself (an OAuth consent screen needs
        a person), but it never speaks MCP: this host does. Without this frame
        the app could only learn a connector's tools as a side effect of running
        a task, so a freshly connected server sat in the list saying "0 tools"
        until the user happened to ask the agent something.

        Answered with one terminal ``mcp_tools`` frame, the way a skills list is.
        The dial runs on its own thread: a server that is down costs a full
        connect timeout, and the frame loop must not wait for it.
        """
        servers = payload.get("mcp_servers")
        # CHAT-385: one line per probe, counts and names only (never a token),
        # so "the app connected a sign-in but the host never got it" is visible.
        if isinstance(servers, list):
            names = sorted(
                str(s.get("name") or "?") for s in servers if isinstance(s, dict)
            )
            with_oauth = sum(
                1 for s in servers if isinstance(s, dict) and isinstance(s.get("oauth"), dict)
            )
            logger.info(
                "mcp probe: servers=%d oauth=%d names=%s", len(names), with_oauth, ",".join(names)
            )
        # The user signed out of these connectors on the device (bead
        # chuk_chat-meoz): forget exactly those sign-ins here too. Only an
        # explicit list prunes; a missing or malformed one keeps everything,
        # and a connector another device still holds is never named here.
        # Off the serve thread: closing a session joins its transport.
        # The answer acknowledges the sign-outs it handled
        # (``signed_out_ack``), so the device can drop them from its outbox; a
        # repeat is harmless (forgetting a forgotten grant is a no-op).
        raw_signed_out = payload.get("mcp_signed_out")
        signed_out = list(raw_signed_out) if isinstance(raw_signed_out, list) else []
        if not isinstance(servers, list) or not servers:
            if not signed_out:
                self._terminal(
                    request_id, mcp_tools_payload(session_key="", servers=[])
                )
                return

            def forget_only() -> None:
                acked = self._forget_signed_out(signed_out)
                try:
                    self._terminal(
                        request_id,
                        mcp_tools_payload(
                            session_key="", servers=[], signed_out_ack=acked
                        ),
                    )
                except Exception as exc:  # noqa: BLE001 — never kill the serve loop
                    logger.info("mcp sign-out answer failed: %s", type(exc).__name__)

            threading.Thread(
                target=forget_only, name=f"mcp-signout-{request_id[:8]}", daemon=True
            ).start()
            return
        session_key = str(payload.get("session_key") or "") or "mcp-probe"

        def work() -> None:
            try:
                acked = self._forget_signed_out(signed_out) if signed_out else []
                manager = self._session_mcp_manager(session_key, servers)
                if manager is None:
                    self._terminal(
                        request_id,
                        mcp_tools_payload(
                            session_key=session_key, servers=[], signed_out_ack=acked
                        ),
                    )
                    return
                try:
                    # The probe reports what the servers answer NOW, so it
                    # waits for every handshake (no cached tool lists).
                    manager.start(lazy=False)
                except Exception:  # noqa: BLE001 — report what did answer
                    pass
                # A probe can refresh a token. The probe has no running task,
                # so the rotation listener could not send it: send it now, on
                # the probe's own request, or the app keeps a dead token. A
                # fresh access token goes too, rotated or not: the app never
                # refreshes a connector itself while a host is paired, so this
                # is how a chuk_chat chat on the device gets a live bearer.
                self._queue_newer_mcp_credentials(session_key, manager, servers)
                self._flush_pending_mcp_credentials(session_key, request_id)
                self._terminal(
                    request_id,
                    mcp_tools_payload(
                        session_key=session_key,
                        servers=self._mcp_tools_servers(session_key, manager),
                        signed_out_ack=acked,
                    ),
                )
            except Exception as exc:  # noqa: BLE001 — never kill the serve loop
                try:
                    self._terminal(
                        request_id,
                        error_payload(f"mcp probe failed: {type(exc).__name__}"),
                    )
                except Exception:  # noqa: BLE001
                    pass

        threading.Thread(
            target=work, name=f"mcp-probe-{request_id[:8]}", daemon=True
        ).start()

    def _forget_signed_out(self, entries: list) -> list[dict]:
        """Forget the OAuth grants of ``entries`` (``{token_endpoint,
        client_id}`` each, the sign-ins the device removed) and close every
        session manager that still holds one (it is rebuilt from the next
        forwarded set). Idempotent. Returns the entries it handled (the
        ``signed_out_ack`` of the answer); ``[]`` when it failed, so the device
        sends them again. Never raises."""
        handled: list[dict] = []
        try:
            keys = set()
            # CHAT-180: the connectors whose data is purged. The entry may
            # name its server (``server``); else it is read off the sessions
            # that still hold the grant.
            servers: set[str] = set()
            for entry in entries:
                if not isinstance(entry, dict):
                    continue
                endpoint = str(entry.get("token_endpoint") or "")
                client_id = str(entry.get("client_id") or "")
                key = _mcp_grants.OAuthGrantStore.client_key(endpoint, client_id)
                if key and client_id:
                    keys.add(key)
                    handled.append({"token_endpoint": endpoint, "client_id": client_id})
                    named = entry.get("server")
                    if isinstance(named, str) and named.strip():
                        servers.add(named.strip()[:200])
            if not keys:
                return handled
            with self._mcp_lock:
                managers = dict(self._mcp_managers)
            # Close first: a closing session still speaks to its server (the
            # DELETE of the MCP session), and that request would adopt the
            # grant into the store again.
            for session_key, manager in managers.items():
                configs = list(getattr(manager, "configs", []) or [])
                held = {
                    _mcp_grants.OAuthGrantStore.key(getattr(c, "oauth", None))
                    for c in configs
                }
                for config in configs:
                    if _mcp_grants.OAuthGrantStore.key(getattr(config, "oauth", None)) in keys:
                        name = getattr(config, "name", None)
                        if isinstance(name, str) and name:
                            servers.add(name)
                if held & keys:
                    self._forget_session_mcp(close=True, session_key=session_key)
            _mcp_grants.GRANTS.forget(sorted(keys))
            if servers:
                self._purge_connector_data(sorted(servers))
            return handled
        except Exception as exc:  # noqa: BLE001 — a cleanup must not fail a probe
            logger.warning("mcp sign-out cleanup failed: %s", type(exc).__name__)
            return []

    def _purge_connector_data(self, servers: list[str]) -> dict:
        """Delete what was kept from disconnected connectors (CHAT-180,
        ``connector_purge.py``): their memories in Hindsight and their tool
        results in the stored chats and the search index. Never raises."""
        from chuk_agents_runtime.connector_purge import purge_connectors

        store = None
        memory_api = None
        try:
            store = StateStore(self._db_path)
        except Exception:  # noqa: BLE001 — purge what can be reached
            store = None
        try:
            from chuk_agents_runtime.hindsight_service import shared_memory_service
            from chuk_agents_runtime.topic_service import shared_topic_memory

            service = shared_memory_service()
            memory_api = service.api() if service is not None else None
            topics = shared_topic_memory()
            if topics is not None:
                # It purges its own facts and, with the sidecar it starts for
                # that, the old store.
                topics.purge_connectors(servers)
                memory_api = None
        except Exception:  # noqa: BLE001
            memory_api = None
        try:
            report = purge_connectors(servers, store=store, memory_api=memory_api)
        finally:
            if store is not None:
                store.close()
        logger.info(
            "connector purge: %d server(s), %d chat row(s), %d memory document(s), errors=%s",
            len(report["servers"]), report["transcript_rows"], report["memories"], report["errors"],
        )
        return report

    def _queue_newer_mcp_credentials(
        self, session_key: str, manager: object | None, forwarded: list | None
    ) -> None:
        """Park an ``mcp_credentials`` frame for every connector whose tokens
        on the host differ from the ones the device forwarded.

        The host is the one side that renews a forwarded sign-in (bead
        chuk_chat-meoz): with rotating refresh tokens two refreshers kill the
        grant. So the device only learns a new token from here. Parked like a
        rotation (``_mcp_rotation_listener``), so it is re-sent until the device
        forwards the same token back. Never raises.
        """
        if manager is None or not forwarded:
            return
        try:
            sent: dict[str, tuple[str, str]] = {}
            for entry in forwarded:
                if not isinstance(entry, dict) or not entry.get("name"):
                    continue
                oauth = entry.get("oauth") if isinstance(entry.get("oauth"), dict) else {}
                sent[str(entry["name"])] = (
                    str(entry.get("access_token") or ""),
                    str(oauth.get("refresh_token") or ""),
                )
            listener = self._mcp_rotation_listener(session_key)
            for config in list(getattr(manager, "configs", []) or []):
                previous = sent.get(config.name)
                oauth = getattr(config, "oauth", None) or {}
                if previous is None or not oauth.get("refresh_token"):
                    continue
                # A cached session holds the grant as of its last request; the
                # keeper or another session may have renewed it since.
                connection = (getattr(manager, "connections", {}) or {}).get(config.name)
                lock = getattr(connection, "_refresh_lock", None)
                with lock if lock is not None else nullcontext():
                    _mcp_grants.GRANTS.sync(config)
                oauth = getattr(config, "oauth", None) or {}
                if _mcp_grants.GRANTS.is_dead(config):
                    continue
                now = (str(config.auth_token or ""), str(oauth.get("refresh_token") or ""))
                if now == previous:
                    # The device already holds what the host holds: nothing
                    # left to hand back for this connector.
                    with self._mcp_lock:
                        self._mcp_pending_credentials.get(session_key, {}).pop(config.name, None)
                elif now[0]:
                    listener(config.name, config)
        except Exception:  # noqa: BLE001 — a credentials echo must not fail a task
            pass

    def _flush_pending_mcp_credentials(self, session_key: str, request_id: str) -> None:
        """Re-send every unacknowledged ``mcp_credentials`` frame of this session
        on ``request_id`` (a task start or a replay). Idempotent for the app —
        last one wins — and it stops on its own once the device forwards the
        rotated token back (see ``_adopt_rotating_credentials``)."""
        with self._mcp_lock:
            pending = self._mcp_pending_credentials.get(session_key, {})
            # A frame of an older rotation (another session or probe moved the
            # grant on since) would put a dead token back on the device.
            for name, payload in list(pending.items()):
                if not _mcp_grants.GRANTS.is_current(payload.get("oauth")):
                    pending.pop(name, None)
            payloads = list(pending.values())
        for payload in payloads:
            try:
                self._event(request_id, payload)
            except Exception:  # noqa: BLE001 — best-effort
                pass

    def _close_mcp_managers(self) -> None:
        with self._mcp_lock:
            managers = list(self._mcp_managers.values())
            self._mcp_managers.clear()
            self._mcp_signatures.clear()
            self._mcp_forwarded.clear()
            self._mcp_refresh_baseline.clear()
            self._mcp_refresh_seen.clear()
            self._mcp_entry_meta.clear()
            self._mcp_pending_credentials.clear()
            self._mcp_active_request.clear()
            boxes = list(self._box_browsers.items())
            self._box_browsers.clear()
        for manager in managers:
            try:
                manager.close()
            except Exception:  # noqa: BLE001 — shutdown must not raise
                pass
        # A session's manager only lets go of its box's browser; the server
        # itself stops when the last executor of the box lets go.
        for box, shared in boxes:
            try:
                _box_browser.release(box, shared)
            except Exception:  # noqa: BLE001 — shutdown must not raise
                pass

    # -- agent permissions (docs/WIRE_CONTRACT.md, "Agent permissions") ---
    def _sandbox_policy_for(self, session_key: str | None):
        """The permissions the session's sandbox applies now, or ``None`` when
        its environment carries no policy (then every old default holds)."""
        try:
            return getattr(self._environment_for(session_key), "policy", None)
        except Exception:  # noqa: BLE001 — no box, no policy; the defaults hold
            return None

    def _lease_sandbox(self, session_key: str | None):
        """Run start: lease the session's environment and snapshot its policy.

        Returns the leased environment (``None`` when it takes no leases). The
        first run to hold the box applies a changed policy; a run that starts
        while another holds the same box (a room turn) keeps what is in force.
        When the snapshot switches secrets off, the tmux sessions and jobs of
        the agent are ended here, before the run can touch them.
        """
        try:
            env = self._environment_for(session_key)
            begin = getattr(env, "begin_run", None)
            if not callable(begin):
                return None
            before = getattr(env, "effective_policy", None)
            after = begin()
        except Exception:  # noqa: BLE001 — a store hiccup must not refuse a task
            logger.info("policy lease failed for session=%s", session_key)
            return None
        if (
            before is not None
            and after is not None
            and before.secrets_env
            and not after.secrets_env
        ):
            self._revoke_sandbox_secrets(session_key)
        return env

    @staticmethod
    def _release_sandbox(env) -> None:
        end = getattr(env, "end_run", None) if env is not None else None
        if callable(end):
            try:
                end()
            except Exception:  # noqa: BLE001 — cleanup must not mask a result
                pass

    def _revoke_sandbox_secrets(self, session_key: str | None) -> None:
        """``secrets_env`` went off: end what may still hold a value.

        With docker the box is rebuilt (``secrets_env`` is in its key), which
        ends its tmux server and its jobs; these commands then find nothing.
        With the local backend they are host processes: the agent's own tmux
        sessions (``cw-task-*``, never the user's) and its running jobs are
        killed. Best effort: a failure here must not refuse the task."""
        from chuk_agents_runtime.shell_tools import JOB_RUNNING, JobManager
        from chuk_agents_runtime.terminal import TerminalManager

        try:
            shim = self._shim_for(session_key)
            jobs = JobManager(shim, workspace=self._workspace_for(session_key))
            for job in jobs.status().get("jobs", []) or []:
                if job.get("state") == JOB_RUNNING:
                    jobs.cancel(str(job.get("job_id")))
            terminals = TerminalManager(shim)
            for name in terminals.live_names():
                terminals.close(name)
        except Exception as exc:  # noqa: BLE001
            logger.info("secret revoke failed for session=%s: %s", session_key, type(exc).__name__)

    def _uses_user_browser(self, session_key: str | None) -> bool:
        """True when this agent drives the user's own browser (the add-on).

        Per agent: its ``user_browser`` permission, and never with the network
        switched off (the add-on browses the internet). An environment with no
        policy keeps the old host-wide switch (``AGENTS_BROWSER_TARGET``)."""
        policy = self._sandbox_policy_for(session_key)
        if policy is None:
            return browser_target() == USER_BROWSER
        return bool(policy.user_browser and policy.network)

    # -- subagents (§7.6) ------------------------------------------------
    def _subagent_config(
        self,
        request_id: str,
        session_key: str,
        secrets_access=None,
        *,
        action_approvals: ActionApprovals | None = None,
    ) -> SubagentConfig | None:
        """Build the child wiring for one task, or ``None`` when subagents are off.

        The environment factory is the isolation guarantee: it is keyed by the
        child's task id and goes through the same sandbox factory the parent's
        container came from, so "one child = one sandbox" holds locally and in
        the container backend without a second code path.
        """
        if self._subagent_sandbox is None:
            return None
        kind = self._subagent_sandbox
        options = self._subagent_sandbox_options
        # A child never has more permissions than its parent
        # (docs/WIRE_CONTRACT.md, "Agent permissions"): it runs under the
        # policy the parent's task started with.
        parent_policy = self._sandbox_policy_for(session_key)

        def env_factory(task_id: str) -> BaseEnvironment:
            opts = dict(options)
            if kind == "docker":
                opts.setdefault("session_id", task_id)
            if parent_policy is not None:
                opts.setdefault("policy", parent_policy)
            return make_environment(kind, **opts)

        config = SubagentConfig(
            model_factory=self._model_factory,
            env_factory=env_factory,
            task_id=session_key,
            system_prompt=self._system_prompt,
            on_event=lambda event: self._emit_subagent(request_id, session_key, event),
            # A child gets the same secrets seam as its parent: env for its
            # commands, the tools, and the dispatch scrubber — so a child's
            # output cannot carry a value up to the parent's context.
            runtime_kwargs=(
                {
                    **({"secrets": secrets_access} if secrets_access is not None else {}),
                    # The parent's permissions gate the child's tools too.
                    **({"policy": parent_policy} if parent_policy is not None else {}),
                    # So do the parent's per-action approvals.
                    **(
                        {"action_approvals": action_approvals}
                        if action_approvals is not None
                        else {}
                    ),
                    "session": (self._account_session_provider()
                                if self._account_session_provider is not None else None),
                }
            ),
        )
        if self._subagent_limits is not None:
            config.limits = self._subagent_limits
        # External coding CLIs as a subagent backend (docs/WIRE_CONTRACT.md,
        # "Subagents"): only with the agent's ``external_agents`` permission
        # on, and only the CLIs that are installed where the children run.
        if parent_policy is not None and getattr(parent_policy, "external_agents", False):
            config.acp_backends = self._acp_backends(session_key)
        return config

    def _acp_backends(self, session_key: str) -> tuple[str, ...]:
        """The ``claude`` / ``codex`` CLIs found in the session's sandbox. The
        children are built from the same image, so the parent's box answers
        for them. A failed probe offers nothing."""
        try:
            env = self._environment_for(session_key)
            return detect_backends(env)
        except Exception:  # noqa: BLE001 — no box, no external backends
            logger.info("external agent probe failed for session=%s", session_key)
            return ()

    def _bind_trace_scrubber(self) -> None:
        """Hand the run tracer this executor's secret scrubber.

        Content tracing is inert until a scrubber is wired — that is the safe
        default, and it is why the tracer is built by the CLI long before any
        vault exists. Structure-only tracing needs nothing from here.
        """
        tracer = get_tracer()
        setter = getattr(tracer, "set_scrubber", None)
        if setter is not None:
            setter(self._scrub_text)

    def _scrub_text(self, text):
        """Mask secret values in one text bound for a store row or a host
        hook. Non-strings pass through; no vault, no change."""
        scrubber = self._secret_scrubber
        if scrubber is None or not isinstance(text, str):
            return text
        return scrubber.scrub_text(text)

    # -- outbound (all sealed) -------------------------------------------
    def _seal_b64_parts(self, payload: dict) -> list[str]:
        """Seal one outbound payload: one sealed frame, or one per
        ``fragment`` when the encoded payload is too large for one relay frame
        (docs/WIRE_CONTRACT.md, "Fragments", bead chuk_chat-zhhd). The cloud
        relay refuses a frame over 1 MiB, so a ``file`` of more than about
        600 KB, sent whole, never reached the app, live or in a replay.

        The second of the two scrubber chokepoints (docs/WIRE_CONTRACT.md,
        "Secrets"): EVERYTHING that goes to the app — events, terminals,
        replays — passes here. Raw RFB bytes (browser_data) are not text and
        are left alone; every other frame has its strings masked. The scrub
        runs on the whole payload, before any split."""
        scrubber = self._secret_scrubber
        if scrubber is not None and payload.get("type") != "browser_data":
            payload = scrubber.scrub_obj(payload)
        with self._codec_lock:
            sealer = self._sealer
        return [
            frame_to_b64(sealer.seal(part).to_bytes())
            for part in fragment_plaintexts(encode_payload(payload))
        ]

    def emit_host_payload(self, payload: dict, sealer: AgentsFrameSealer) -> bool:
        """Send a frame the HOST originates (token rotation, call ring, job
        notice, ...) on this executor's ordered outbound path.

        The host and this executor seal with the same session sealer. Before
        this path the host sent its frames directly while the executor's
        frames went through the loopback and the result pump, so a host frame
        sealed later could reach the app first; the app then dropped the
        executor frame as a replayed sequence (bead chuk_chat-9i41). Sealing
        and enqueueing under ``_emit_lock`` puts both kinds in one order.

        The envelope carries no request id, so the pump sends it to every
        controller, as the host's direct send did. The host's payload is sent
        as given (no secret scrub: it never held a run's text). Returns False
        when ``sealer`` is not the codec this executor seals with now; the
        caller then sends directly, as before."""
        with self._emit_lock:
            with self._codec_lock:
                current = self._sealer
            if current is not sealer:
                return False
            for part in fragment_plaintexts(encode_payload(payload)):
                frame = frame_to_b64(sealer.seal(part).to_bytes())
                self._endpoint.send(
                    encode_frame(make_request(METHOD_EVENT, {"frame": frame}))
                )
        return True

    def _event(self, request_id: str, payload: dict) -> None:
        """Stream a progress event as a relay notification carrying a sealed frame."""
        # CHAT-80: several runs stream at once now (one lane per agent). Every event of a run names it, so the app can tell them
        # apart; an event that already names them is left as it is.
        with self._runs_lock:
            owner = self._runs.get(request_id)
        if owner is not None and isinstance(payload, dict):
            if "run_id" not in payload or "session_key" not in payload:
                payload = {
                    **payload,
                    "run_id": payload.get("run_id") or owner.run_id,
                    "session_key": payload.get("session_key") or owner.session_key,
                }
        flushed: list[dict] = []
        with self._emit_lock:
            # Text the run streamed before this frame goes out first.
            self._flush_stream_locked(request_id, flushed)
            # A large payload goes out as several ``fragment`` frames. They are
            # sent here, under the lock, so nothing comes between them.
            self._send_event_locked(request_id, payload)
        for text_payload in flushed:
            self._notify_listeners(request_id, text_payload)
        self._notify_listeners(request_id, payload)

    def _send_event_locked(self, request_id: str, payload: dict) -> None:
        """Seal and send one event (caller holds ``_emit_lock``)."""
        for frame in self._seal_b64_parts(payload):
            envelope = make_request(
                METHOD_EVENT, {"requestId": request_id, "frame": frame}
            )
            self._endpoint.send(encode_frame(envelope))

    # -- live text coalescing (STREAM_COALESCE_MS) -------------------------
    def _stream_text(self, request_id: str, kind: str, text: str) -> None:
        """One live text (``delta``) or thinking (``reasoning``) chunk of a
        run. Sent at once when the run sent no text frame in the last
        :data:`STREAM_COALESCE_MS` (so the first token is never late),
        otherwise joined with the next chunks into one frame."""
        payload = delta_payload(text) if kind == "delta" else reasoning_payload(text)
        interval = self._stream_coalesce
        if interval <= 0 or not text:
            self._event(request_id, payload)
            return
        with self._runs_lock:
            owner_run = self._runs.get(request_id)
        owner = (
            {"run_id": owner_run.run_id, "session_key": owner_run.session_key}
            if owner_run is not None
            else {}
        )
        sent: list[dict] = []
        with self._emit_lock:
            buf = self._stream_buffers.get(request_id)
            if buf is None:
                buf = self._stream_buffers[request_id] = _StreamBuffer()
            buf.owner = owner
            if buf.kind is not None and buf.kind != kind:
                # Thinking and answer never share a frame; the order stays.
                self._send_stream_locked(request_id, buf, sent)
            now = time.monotonic()
            buf.kind = kind
            buf.parts.append(text)
            buf.chars += len(text)
            if (
                len(buf.parts) == 1 and now - buf.last_sent >= interval
            ) or buf.chars >= STREAM_COALESCE_MAX_CHARS:
                self._send_stream_locked(request_id, buf, sent)
            elif buf.deadline is None:
                buf.deadline = max(now, buf.last_sent + interval)
                self._start_stream_flusher_locked()
                self._stream_cond.notify()
        for text_payload in sent:
            self._notify_listeners(request_id, text_payload)

    def _send_stream_locked(
        self, request_id: str, buf: _StreamBuffer, sent: list[dict]
    ) -> None:
        """Send the buffer as one frame (caller holds ``_emit_lock``)."""
        if buf.kind is None or not buf.parts:
            return
        text = "".join(buf.parts)
        payload = delta_payload(text) if buf.kind == "delta" else reasoning_payload(text)
        buf.kind, buf.parts, buf.chars, buf.deadline = None, [], 0, None
        buf.last_sent = time.monotonic()
        framed = {**payload, **buf.owner} if buf.owner else payload
        self._send_event_locked(request_id, framed)
        sent.append(framed)

    def _flush_stream_locked(
        self, request_id: str, sent: list[dict], *, drop: bool = False
    ) -> None:
        buf = self._stream_buffers.get(request_id)
        if buf is None:
            return
        self._send_stream_locked(request_id, buf, sent)
        if drop:
            self._stream_buffers.pop(request_id, None)

    def _start_stream_flusher_locked(self) -> None:
        thread = self._stream_flusher
        if thread is not None and thread.is_alive():
            return
        self._stream_flusher_stop = False
        self._stream_flusher = threading.Thread(
            target=self._stream_flush_loop,
            name=f"executor-{self._name}-stream",
            daemon=True,
        )
        self._stream_flusher.start()

    def _stream_flush_loop(self) -> None:
        """Send each buffer at its deadline. Sleeps until the next deadline,
        or until a new chunk sets one; never wakes while nothing waits."""
        while True:
            batch: list[tuple[str, dict]] = []
            with self._stream_cond:
                while True:
                    if self._stream_flusher_stop:
                        return
                    now = time.monotonic()
                    for request_id, buf in list(self._stream_buffers.items()):
                        if buf.deadline is not None and buf.deadline <= now:
                            sent: list[dict] = []
                            try:
                                self._send_stream_locked(request_id, buf, sent)
                            except Exception:  # noqa: BLE001 — a dead socket never kills the flusher
                                logger.debug("stream flush failed", exc_info=True)
                            batch.extend((request_id, p) for p in sent)
                    if batch:
                        break
                    deadlines = [
                        b.deadline for b in self._stream_buffers.values() if b.deadline is not None
                    ]
                    self._stream_cond.wait(
                        None if not deadlines else max(0.0, min(deadlines) - now)
                    )
            for request_id, payload in batch:
                self._notify_listeners(request_id, payload)

    def _stop_stream_flusher(self) -> None:
        with self._stream_cond:
            self._stream_flusher_stop = True
            self._stream_cond.notify_all()
        thread = self._stream_flusher
        if thread is not None and thread is not threading.current_thread():
            thread.join(2.0)

    def _terminal(self, request_id: str, payload: dict) -> None:
        """Close the stream with a relay response correlated to the task."""
        # The run's heartbeat ends first: no beat may follow the terminal.
        self._stop_beat(request_id)
        flushed: list[dict] = []
        with self._emit_lock:
            # The run's last streamed text goes out before its terminal.
            self._flush_stream_locked(request_id, flushed, drop=True)
            frames = self._seal_b64_parts(payload)
            # A fragmented terminal: all parts but the last are events of the
            # same request; the last part is the response that closes it.
            for frame in frames[:-1]:
                self._endpoint.send(
                    encode_frame(
                        make_request(
                            METHOD_EVENT, {"requestId": request_id, "frame": frame}
                        )
                    )
                )
            envelope = make_response(request_id, {"frame": frames[-1]})
            self._endpoint.send(encode_frame(envelope))
        for text_payload in flushed:
            self._notify_listeners(request_id, text_payload)
        self._notify_listeners(request_id, payload)

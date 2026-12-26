"""End-to-end wiring: model + registry + environment + state -> a runnable loop.

``build_runtime`` assembles the core into one :class:`AgentLoop`. With a mock
model it runs fully offline; swap in ``OpenAICompatModelClient`` and the real
sandbox ``Environment`` for production.

Memory (§12) and skills (§11) are workspace-relative: ``<workspace>/memory``
holds the Mem0 vector store plus the static ``soul.md`` + ``agents.md`` persona
files, ``<workspace>/skills`` holds ``<name>/SKILL.md``. The persona snapshot and
the skill catalog are read when a session is seeded, not when this function runs
— see ``_prompt_factory`` — so a long-lived process still gives each new session
the current state, while a running session keeps the prompt it started with.
"""

from __future__ import annotations

import logging
import os
import sqlite3
import threading
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import httpx

from .browser import BrowserRunner, register_browser_task
from .clock import clock_messages
from .context import AuxSummarizer, ContextLadder, LadderConfig
from .environment import Environment, LocalEnvironment
from .chat_documents import DocumentStore, register_document_tool
from .dashboard import DashboardStore, register_dashboard_tool
from .file_edit import EditGuard, observations_for
from .files_out import FileSink
from .safety_floor import SafetyFloor
from .action_policy import ActionApprovals
from .untrusted import UntrustedWrapper
from .herenow import ApprovalGate, HereNowConfig, register_herenow_tools
from .loop import AgentLoop, IterationBudget, KillSwitch, LoopResult
from .mcp_client import MCPManager, open_browser_gui_async, register_mcp_tools
from .media import WorkspaceMount
from .memory import (
    MemoryStore,
    automatic_recall_wait,
    make_memory_store,
    register_memory_tool,
)
from .model import ModelClient, ModelResponse
from .personal_memory import owner_words_from_loop, owner_words_from_rows
from .oauth_bridge import (
    BackendOAuthClient,
    CredentialStash,
    LinkNotifier,
    OAuthBridge,
    config_token_exchange,
    register_oauth_tool,
)
from .pai.wiring import herenow_tool_gate, loop_setup
from .preview_tab import register_preview_tab
from .prompt import build_system_prompt, upgrade_research_instructions
from .registry import ToolRegistry
from .search import register_search_tool
from .secrets import SecretsAccess
from .agent_mail import MailBinding, register_agent_mail_tools
from .agent_message import PROMPT_SECTION as PROGRESS_PROMPT_SECTION
from .agent_message import AgentMessageBackend, make_interim_writer, register_message_tools
from .reactions import AgentReactionBackend, reaction_context_rows, register_reaction_tools
from .sidekick_create import PROMPT_SECTION as SIDEKICK_PROMPT_SECTION
from .sidekick_create import SidekickBackend, register_sidekick_tools
from .agent_appearance import PROMPT_SECTION as APPEARANCE_PROMPT_SECTION
from .agent_appearance import AppearanceBackend, register_appearance_tools
from .agent_naming import AgentNamingBackend, naming_prompt_section, register_naming_tools
from .room_handoff import HandoffBackend, register_handoff_tools
from .peer_tools import PeerToolsBackend, register_peer_tools
from .automations import AutomationBackend, register_automation_tools
from .proactive import register_proactive_tools
from .calls import CallBackend, register_call_tools
from .takeover import TakeoverBackend, register_takeover_tool
from .ask_user import QuestionBackend, register_ask_user_tool
from .goal import GoalController, register_goal_tools
from .goal_judge import make_judge
from .run_modes import apply_mode_to_approvals, apply_mode_to_registry, mode_context_rows
from .plan_mode import PlanMode, register_plan_tool
from .todo import register_todo_tool
from .tool_spill import ToolSpill, default_spill_root, register_read_tool_result
from .skill_manage import register_skill_manage_tool
from .skill_proposals import SkillProposalSink, register_propose_skill_tool
from .project_rules import ProjectRules
from .skills import SkillLibrary, SkillSettingsStore, load_skills, register_skill_tool
from .state import StateStore
from .acp_runner import make_acp_runner
from .subagents import (
    NATIVE_BACKEND,
    ActivityMonitor,
    ChildContext,
    ChildRunner,
    SubagentLimits,
    SubagentSupervisor,
    loop_history,
    register_subagent_tools,
)
from .shell_tools import JobManager, register_job_tools, register_shell_tools
from .terminal import TerminalManager
from .tool_search import DEFAULT_THRESHOLD, ToolSearchDecision, apply_tool_search
from .tools import register_builtin_tools
from .codemode import register_codemode_tool
from .tools import _secret_env
from .web_search import DEFAULT_BASE_URL, TokenSession
from .workspace_git import JOURNAL_PATH, GitWorkspace, summarize_result, workspace_state_dir
from .workspace_tools import JournalingRegistry, register_workspace_tools

logger = logging.getLogger(__name__)

MEMORY_DIRNAME = "memory"

#: ``AGENTS_SKILL_PROPOSALS=1`` also offers the old ``propose_skill`` card
#: (the user accepts each skill). Off by default since CHAT-279.
SKILL_PROPOSALS_ENV = "AGENTS_SKILL_PROPOSALS"


def skill_proposals_enabled(environ: dict | None = None) -> bool:
    raw = (os.environ if environ is None else environ).get(SKILL_PROPOSALS_ENV, "")
    return raw.strip().lower() in ("1", "true", "yes", "on")
SKILLS_DIRNAME = "skills"
SUBAGENT_DIRNAME = "subagents"


@dataclass
class SubagentConfig:
    """How this runtime spawns children (§7.6).

    Passed to :func:`build_runtime` to add ``delegate_task`` /
    ``subagent_control``. Everything a child needs that this process cannot
    invent is a field here: a **fresh model client** per child (a scripted or
    streaming client is single-use), and an **environment factory keyed by the
    child's task id** — that factory is the whole isolation story. Hand it
    ``chuk_agents_sandbox.make_environment`` and each child gets its own container;
    leave it out and children get their own local stand-in, so the same code path
    is exercised in tests and in production.
    """

    model_factory: Callable[[], ModelClient]
    env_factory: Callable[[str], Environment] | None = None
    limits: SubagentLimits = field(default_factory=SubagentLimits)
    #: Depth of the agent this config belongs to. The root is 0; a child's own
    #: config is derived with ``depth = ctx.depth``.
    depth: int = 0
    task_id: str = "task"
    #: Where child state (db, per-child scratch) lives. Defaults to a
    #: ``subagents/`` directory next to the parent's database.
    root: str | None = None
    #: Shared across the whole tree so the concurrency ceiling is per level, not
    #: per node. Left unset at the root and threaded down from there.
    gates: dict[int, threading.BoundedSemaphore] | None = None
    on_event: Callable[[dict], None] | None = None
    activity: ActivityMonitor | None = None
    #: Override the default child runner (tests use a fake).
    runner: ChildRunner | None = None
    system_prompt: str | None = None
    max_iterations: int = 30
    version_workspace: bool = True
    #: Extra keyword arguments forwarded verbatim to the child's
    #: ``build_runtime`` (``session``, ``aux_model``, ``media_mount``, ...).
    runtime_kwargs: dict[str, Any] = field(default_factory=dict)
    #: Set by :func:`build_runtime` so the caller can shut the tree down.
    supervisor: SubagentSupervisor | None = None
    #: External CLI backends a task may pick (``claude``, ``codex``;
    #: :mod:`chuk_agents_runtime.acp_runner`). The executor fills it only when
    #: the agent's ``external_agents`` permission is on AND the CLI was found.
    acp_backends: tuple[str, ...] = ()


class _ChildStreamingModel:
    """Reports each child turn's assistant text upward as it happens (§7.6 live
    streaming). Mirrors the executor's wrapper, one level down."""

    def __init__(self, inner: ModelClient, emit: Callable[[dict], None]) -> None:
        self._inner = inner
        self._emit = emit

    def set_tools(self, tools: list[dict] | None) -> None:
        """Forward native tools to the child's inner client, so a subagent gets
        the same native tool calling as its parent (§ native tool calls)."""
        if hasattr(self._inner, "set_tools"):
            self._inner.set_tools(tools)  # type: ignore[attr-defined]

    def complete(self, messages: list[dict]) -> ModelResponse:
        response = self._inner.complete(messages)
        if response.text:
            self._emit({"type": "delta", "text": response.text})
        return response


def _with_catalog_delta(
    clock: Callable[[], list[dict]],
    library: SkillLibrary,
    store: StateStore,
    session_key: str | None,
) -> Callable[[], list[dict]]:
    """The clock provider plus the skill catalogue delta of this session.

    The provider runs right after the task's prompt row is written, so the
    session is the one named by ``session_key`` or, without one, the session
    of the newest row. A failure here costs the delta, never the run."""

    def provider() -> list[dict]:
        messages = list(clock() or [])
        try:
            sid = store.resolve_session(session_key) if session_key else None
            if sid is None:
                row = store._conn().execute(
                    "SELECT session_id FROM messages ORDER BY id DESC LIMIT 1"
                ).fetchone()
                sid = int(row[0]) if row is not None else None
            if sid is not None:
                rows = [
                    {"role_tag": m.role, "content": m.content}
                    for m in store.get_conversation(sid)
                ]
                messages.extend(library.catalog_delta(rows))
        except Exception:  # noqa: BLE001 — the delta is best effort
            pass
        return messages

    return provider


def make_child_runner(config: SubagentConfig) -> ChildRunner:
    """The default :class:`~chuk_agents_runtime.subagents.ChildRunner`: a full runtime.

    One child = one environment built from its own task id, one database, one
    loop. The environment is released in a ``finally`` — a leaked child container
    outlives the run that made it.

    A task with ``backend`` set to an enabled external CLI (``claude`` /
    ``codex``) goes to :func:`chuk_agents_runtime.acp_runner.make_acp_runner`
    instead; ``fork_history`` is written into the child's empty session first.
    """
    acp = make_acp_runner(config.env_factory) if config.acp_backends else None

    def run(ctx: ChildContext) -> LoopResult:
        if ctx.backend != NATIVE_BACKEND:
            if acp is None or ctx.backend not in config.acp_backends:
                raise RuntimeError(f"subagent backend {ctx.backend!r} is not enabled")
            return acp(ctx)
        factory = config.env_factory or (lambda task_id: LocalEnvironment())
        env = factory(ctx.task_id)
        try:
            child_config = SubagentConfig(
                model_factory=config.model_factory,
                env_factory=config.env_factory,
                limits=config.limits,
                depth=ctx.depth,
                task_id=ctx.task_id,
                root=ctx.root,
                gates=ctx.gates,
                on_event=ctx.emit,
                runner=config.runner,
                system_prompt=config.system_prompt,
                max_iterations=config.max_iterations,
                version_workspace=config.version_workspace,
                runtime_kwargs=config.runtime_kwargs,
                acp_backends=config.acp_backends,
            )
            # Per-child step cap (CHAT-249): the parent's max_iterations, or
            # the limit's lower ``max_child_steps``.
            child_steps = config.max_iterations
            if config.limits.max_child_steps is not None:
                child_steps = min(child_steps, config.limits.max_child_steps)
            loop = build_runtime(
                _ChildStreamingModel(config.model_factory(), ctx.emit),
                db_path=ctx.db_path,
                environment=env,
                workspace=ctx.workspace,
                max_iterations=child_steps,
                # Per-child spend cap (§7.6): a child stops at its token budget
                # so a wedged or looping subagent cannot burn credits unwatched.
                token_budget=config.limits.max_child_tokens,
                system_prompt=config.system_prompt,
                kill_switch=ctx.kill_switch,
                version_workspace=config.version_workspace and ctx.branch is not None,
                # One journal file per agent, or two children merging back would
                # collide on every line of it.
                git_journal_path=f".agents/journal-{ctx.subagent_id}.jsonl",
                terminal_task_id=ctx.task_id,
                # Summarised, not verbatim: the child's raw tool output can be
                # megabytes, and this event exists to show the parent (and the
                # phone) that something happened, not to move the payload.
                tool_observer=lambda name, args, result: ctx.emit(
                    {
                        "type": "tool",
                        "name": name,
                        "summary": summarize_result(result),
                    }
                ),
                subagents=child_config,
                **config.runtime_kwargs,
            )
            ctx.on_loop(loop)
            if ctx.fork_history:
                seed_fork_history(loop.store, ctx.session_key, ctx.fork_history)
            try:
                return loop.run(ctx.session_key, ctx.prompt)
            finally:
                nested = child_config.supervisor
                if nested is not None:
                    nested.shutdown()
                # A child reads the same workspace, so it started its own MCP
                # servers (§9). Close them with the child, or a run with four
                # subagents leaves four sets of subprocesses behind. An executor
                # that wants one shared manager passes ``mcp=`` in
                # ``runtime_kwargs`` and then owns the lifetime itself.
                child_mcp = getattr(loop, "mcp", None)
                if child_mcp is not None and "mcp" not in config.runtime_kwargs:
                    try:
                        child_mcp.close()
                    except Exception:  # noqa: BLE001 — cleanup never fails a result
                        pass
        finally:
            cleanup = getattr(env, "cleanup", None)
            if callable(cleanup):
                try:
                    cleanup()
                except Exception:  # noqa: BLE001 — cleanup must not mask a result
                    pass

    return run


def seed_fork_history(store: StateStore, session_key: str, rows: list[dict]) -> bool:
    """Write the parent's rows into a child's session, once (``fork=true``).

    Only an empty session is seeded: a follow-up turn (the schema correction)
    reuses the same session and must not get the history twice. The parent's
    system row comes first, so the child loop adds no system prompt of its
    own and the prefix the provider cached for the parent stays the same."""
    session_id = store.route(session_key)
    if store.get_conversation(session_id):
        return False
    for row in rows:
        store.append_message(session_id, str(row.get("role") or "user"), dict(row))
    return True


#: Tools that reach the internet from the HOST process, not from the sandbox
#: (docs/WIRE_CONTRACT.md, "Agent permissions"). A policy with ``network:
#: false`` withholds every one of them, and every MCP server that runs on the
#: host or on the internet, so switching the internet off also covers what the
#: host would fetch on the agent's behalf.
HOST_NETWORK_TOOLS: tuple[str, ...] = (
    "web_fetch",
    "web_search",
    "herenow_publish",
    "browser_task",
    "mcp_oauth_connect",
)


def network_allowed(policy: Any) -> bool:
    """True unless ``policy`` (a ``SandboxPolicy`` or ``None``) switches the
    network off. No policy is the old behaviour: everything on."""
    return policy is None or bool(getattr(policy, "network", True))


def _withhold_tools(registry: ToolRegistry, names: Sequence[str]) -> None:
    """Take tools out of the registry again, as if never registered: they are
    not in the prompt, and a call answers "unknown tool"."""
    for name in names:
        registry._tools.pop(name, None)
        registry._deferred.discard(name)


def model_limits(model: Any) -> tuple[int | None, int | None]:
    """``(context_length, max_output_tokens)`` of a model client, looking
    through wrappers (``inner``) to the client that knows them. ``None`` for
    a figure no layer reports (a mock, an old client)."""
    seen = 0
    current = model
    while current is not None and seen < 6:
        ctx = getattr(current, "context_length", None)
        if isinstance(ctx, int) and not isinstance(ctx, bool) and ctx > 0:
            out = getattr(current, "max_output_tokens", None)
            return ctx, out if isinstance(out, int) and not isinstance(out, bool) else None
        current = getattr(current, "inner", None) or getattr(current, "_inner", None)
        seen += 1
    return None, None


def _prompt_workspace(env: Any, workspace: str | None) -> str | None:
    """The workspace path for the system prompt: the environment's own view
    when it has one (a container's mount point), else the host path."""
    if not workspace:
        return workspace
    seen = getattr(env, "prompt_workspace", None)
    return seen if isinstance(seen, str) and seen else workspace


def _workspace_path_upgrade(
    host: str | None, seen: str | None
) -> Callable[[str], str] | None:
    """A stored (frozen) system prompt from before the fix names the host
    path as the working directory. Rewrite that one sentence to the path the
    tools see. Deterministic, so the cached prefix is stable after it."""
    if not host or not seen or host == seen:
        return None
    old = f"Your working directory is `{host}`."
    new = f"Your working directory is `{seen}`."
    return lambda prompt: prompt.replace(old, new)


def _compose_upgrades(
    *steps: Callable[[str], str] | None,
) -> Callable[[str], str] | None:
    """Chain the system prompt upgrades that apply; None when none does."""
    live = [s for s in steps if s is not None]
    if not live:
        return None

    def run(prompt: str) -> str:
        for step in live:
            prompt = step(prompt)
        return prompt

    return run


def _self_dirs(workspace: str | None) -> tuple[str, ...]:
    """Directories the agent must never delete (research H25): its own install
    (the package tree) and its per-workspace state (the state folders under
    ``.agents``, and the host-side folder with the private git dir and the
    rewind ledger)."""
    dirs: list[str] = []
    try:
        dirs.append(str(Path(__file__).resolve().parent))
    except Exception:  # noqa: BLE001 — a frozen build may hide the path
        pass
    if workspace:
        # Only the agent's own state under ``.agents``; ``.agents/skills`` is
        # the user's project skills folder and stays editable.
        for name in ("jobs", "automations", "mcp", "chrome-profile"):
            dirs.append(str(Path(workspace) / ".agents" / name))
        # The private git dir and the ledger are host state, outside the
        # workspace (security review H3).
        try:
            dirs.append(str(workspace_state_dir(workspace)))
        except Exception:  # noqa: BLE001 — never fatal for a run
            pass
    return tuple(dirs)


def ladder_config_for(model: Any) -> LadderConfig:
    """The context ladder for ``model``: its real window when the catalogue
    gave one, else the 128k default (bead B18)."""
    return LadderConfig.for_model(*model_limits(model))


class _BuildClock:
    """Milliseconds per step of :func:`build_runtime` (CHAT-257). Cheap: one
    ``monotonic()`` per step, always on, no tracer needed."""

    def __init__(self) -> None:
        self.laps: dict[str, float] = {}
        self._mark = time.monotonic()

    def lap(self, step: str) -> None:
        now = time.monotonic()
        self.laps[step] = round((now - self._mark) * 1000, 1)
        self._mark = now


def build_runtime(
    model: ModelClient,
    *,
    db_path: str,
    environment: Environment | None = None,
    max_iterations: int = 50,
    budget: int | None = None,
    token_budget: int | None = None,
    estop_path: str | None = None,
    system_prompt: str | None = None,
    workspace: str | None = None,
    include_tool_docs: bool = True,
    session: TokenSession | None = None,
    base_url: str = DEFAULT_BASE_URL,
    memory_root: str | None = None,
    skills_root: str | None = None,
    enable_memory: bool = True,
    memory_bank_id: str | None = None,
    memory_service: Any = None,
    enable_skills: bool = True,
    enable_chat_search: bool = True,
    context_ladder: bool = True,
    context_config: LadderConfig | None = None,
    aux_model: ModelClient | None = None,
    aux_model_factory: Callable[[], ModelClient] | None = None,
    enable_terminal: bool = True,
    enable_codemode: bool = True,
    terminal_task_id: str = "task",
    enable_browser: bool = True,
    browser_model: ModelClient | None = None,
    browser_runner: BrowserRunner | None = None,
    version_workspace: bool = True,
    git_journal_path: str = JOURNAL_PATH,
    file_sink: FileSink | None = None,
    media_mount: WorkspaceMount | None = None,
    kill_switch: KillSwitch | None = None,
    tool_observer: Callable[[str, dict | None, Any], None] | None = None,
    subagents: SubagentConfig | None = None,
    enable_mcp: bool = True,
    mcp: MCPManager | None = None,
    herenow_config: HereNowConfig | None = None,
    herenow_gate: ApprovalGate | None = None,
    enable_tool_search: bool = True,
    tool_search_threshold: float = DEFAULT_THRESHOLD,
    oauth_link_notifier: LinkNotifier | None = None,
    oauth_http_client: httpx.Client | None = None,
    debug_observer: Callable[[dict], None] | None = None,
    tool_event_observer: Callable[[dict], None] | None = None,
    enable_preview_tabs: bool = False,
    secrets: SecretsAccess | None = None,
    automations: AutomationBackend | None = None,
    agent_naming: AgentNamingBackend | None = None,
    agent_message: AgentMessageBackend | None = None,
    room_handoff: HandoffBackend | None = None,
    peer_tools: PeerToolsBackend | None = None,
    calls: CallBackend | None = None,
    takeover: TakeoverBackend | None = None,
    phase_observer: Callable[[str, str | None], None] | None = None,
    retry_observer: Callable[[dict | None], None] | None = None,
    upstream_observer: Callable[[str, dict], None] | None = None,
    agent_mail: MailBinding | None = None,
    tool_allowlist: Sequence[str] | None = None,
    base_instructions: str | None = None,
    shell_session_key: str | None = None,
    context_providers: Sequence[Callable[[], list[dict]]] | None = None,
    policy: Any = None,
    action_approvals: ActionApprovals | None = None,
    light_context: bool = False,
    user_turn: str | None = None,
    skill_proposals: SkillProposalSink | None = None,
    dashboard: DashboardStore | None = None,
    dashboard_by: str | Callable[[], str] | None = None,
    goal: GoalController | None = None,
    plan_mode: PlanMode | None = None,
    todo_sink: Callable[[list[dict]], None] | None = None,
    questions: QuestionBackend | None = None,
    context_observer: Callable[[dict], None] | None = None,
    user_row_observer: Callable[[int], None] | None = None,
    checkpoint_sink: Callable[[str, Any], None] | None = None,
    run_mode: Any = None,
    reaction_feedback: Sequence[dict] | None = None,
    agent_reaction: AgentReactionBackend | None = None,
    sidekicks: SidekickBackend | None = None,
    agent_appearance: AppearanceBackend | None = None,
) -> AgentLoop:
    """Assemble the loop. ``system_prompt`` is the operator *persona*: the
    behaviour contract is prepended from :mod:`chuk_agents_runtime.prompt` and the live
    tool schemas are handed to the model natively (``set_tools`` below), so a
    tool can never be registered without being offered to the model. Pass
    ``include_tool_docs=False`` to use ``system_prompt`` verbatim and declare no
    tools (tests).

    ``session`` is the account session. Pass it and ``web_search`` joins the
    tool set (it bills the account through our backend); leave it out and only
    the local tools — including ``web_fetch`` — are registered.

    The context ladder (§7.3) is **on by default**. Without ``aux_model`` it runs
    tier 1 only — deterministic dedup/truncation, no LLM call, no spend — which
    is the tier that reclaims most of the waste anyway. Pass a cheap
    ``aux_model`` to enable the tier-2/3 summary of the middle, or
    ``context_ladder=False`` to send the raw history. ``aux_model_factory``
    builds a private aux client for a background summary (cowork-z9mo): the
    summary is then made after the run and off the turn path, so a turn does
    not wait for it. Unset, ``aux_model.cheap_clone`` is used when the aux
    client has one (the production backend client); a client without it (a
    test mock) keeps the blocking summary.

    ``version_workspace`` (§7.7) makes the workspace a git repo, journals every
    tool call into it and registers the undo/history tools. It needs a
    ``workspace``; without one, or without git, it silently does nothing.

    ``file_sink`` and ``media_mount`` are the two channels the runtime cannot
    invent for itself: where a file sent to the user goes (the executor's sealed
    event stream) and which host directory the sandbox workspace really is (for
    the host-side ffmpeg, §9). Each unset tool stays out of the prompt.

    ``browser_model`` is the client the browser fallback (§8) may spend rounds
    on. It is a separate parameter because the loop's own client is wrapped to
    stream deltas to the user, and a browser session's per-step JSON has no
    business in the chat thread. Unset, the cheap ``aux_model`` is used; with
    neither, ``browser_task`` is not registered at all.

    ``subagents`` (§7.6) adds ``delegate_task`` / ``subagent_control``. It needs
    the state store (children are recorded in it) and, for branch-per-child, a
    versioned workspace; without git the children share this workspace.
    ``kill_switch`` lets a caller own the Stop switch — that is how a parent
    interrupts one child, since a child's loop is built by this same function.

    ``enable_mcp`` (§9) reads ``mcp.json`` from the workspace and connects the
    servers listed there — the fallback protocol, off the critical path: no file
    means no servers, and a server that does not answer only costs its own tools.
    Pass ``mcp=`` to supply a prepared :class:`~chuk_agents_runtime.mcp_client.MCPManager`
    (tests, or an executor that owns the lifetime). The returned loop carries it
    as ``loop.mcp``; **close it when the run ends** or the transport threads and
    their subprocesses outlive the task.

    ``herenow_config`` turns on the here.now publish connector (off by default).
    The tool is registered only when the config is enabled; ``herenow_gate`` is
    the approval round-trip the executor binds, so a public publish waits on the
    user in ``ask`` mode and refuses when no one can approve.

    ``enable_tool_search`` (§7.2, bead chuk_chat-b3g4) hides every deferrable,
    non-core tool (the MCP tools and the rarely used built-ins) behind Pydantic
    AI's ``search_tools`` from the first round: ``tool_search_threshold`` is
    ``0`` by default; a positive share of the effective input budget restores
    the old size rule. Core tools are never hidden. A deferred tool the model
    calls without searching still runs (the loop dispatches it and records the
    discovery). The measured decision is on the loop as ``loop.tool_search``.

    ``debug_observer`` is the backend half of a debug "copy raw context" feature:
    a callback fired once per model round with the EXACT message list sent to the
    model that round and the context ladder's stats. Off by default — pass no
    observer and nothing is built or called, so a normal run pays nothing for it.

    ``secrets`` (docs/WIRE_CONTRACT.md, "Secrets") is the user's secret set:
    the values go into the child environment of ``run_command`` / ``python``,
    ``request_secrets`` / ``list_secrets`` are registered, and the registry's
    result filter masks every value in every dispatch result. Unset, nothing
    of it exists.

    ``calls`` (docs/WIRE_CONTRACT.md, "The agent calls the user") adds
    ``call_user`` / ``call_status``, bound to one session by the executor.
    Unset, neither tool exists.

    ``takeover`` (docs/WIRE_CONTRACT.md, "Browser takeover") adds
    ``request_takeover``, bound to one run by the executor; its ``available``
    keeps the tool out of the prompt unless the agent's sandbox browser is the
    target. Unset, the tool does not exist.

    ``phase_observer`` (docs/WIRE_CONTRACT.md, ``heartbeat.phase``) is told
    what the loop is doing: ``("preparing", None)`` while it builds the
    context of a round, ``("model", None)`` when the request goes to the
    model, ``("tool", <name>)`` when a tool starts. Unset, nothing is called.

    ``retry_observer`` (docs/WIRE_CONTRACT.md, ``heartbeat.retry``) is told
    when a failed model call waits for its next attempt (a dict) and ``None``
    when the attempt starts (:mod:`chuk_agents_runtime.model_retry`).
    ``upstream_observer`` is told ``("paused", info)`` when the run parks
    because the AI service is paused (``upstream_paused``) and
    ``("resumed", info)`` when a model call of the parked run answered.

    ``agent_mail`` (docs/AGENT_MAIL.md §7) adds the mail tools: the full set,
    or the restricted set of one mail. Unset, no mail tool exists.
    ``tool_allowlist`` keeps only the named tools, after every tool is in; the
    restricted mail run uses it. ``base_instructions`` replaces the behaviour
    contract (:data:`chuk_agents_runtime.prompt.BASE_INSTRUCTIONS`) for a run
    that has a job of its own and none of the file or shell tools.

    ``action_approvals`` (docs/WIRE_CONTRACT.md, "Per-action approvals") is
    the executor's binding for one run: the agent's approval policy, the
    ask, where a lasting decision goes and the browser's site. With it the
    class tools (``herenow_publish``, ``mail_send`` / ``mail_reply``, a
    connector tool marked destructive, a page-changing browser tool) follow
    that policy. Unset, only here.now in ``ask`` mode asks, as before.

    ``user_turn`` is ``"turn"`` or ``"voice"`` when the user typed or spoke the
    prompt of this run. Only such a run teaches the topic memory something, and
    only it may correct or forget a fact. A subagent never gets it.

    ``light_context`` (docs/WIRE_CONTRACT.md, "Cost per run and weekly
    budget") is for a scheduled run: no memory recall at the task start and
    no fact extraction after the turn (one aux call each time). The memory
    tools stay. Off by default.

    ``shell_session_key`` (docs/WIRE_CONTRACT.md, "Interactive shell and
    background commands") is the conversation a background job's end is
    routed to; the executor passes the task's session key. ``None`` still runs
    jobs, but nobody is woken. ``context_providers`` are extra message
    providers drained after every tool round, next to the skill bodies — the
    seam the executor uses to hand a finished job's output to a running turn.
    """
    # CHAT-257: where the build's time goes, in ms per step. The executor
    # prints it in the run's timing line (``loop.build_laps``): a 3.6 s
    # "build" on a cloud computer had nothing to say which step it was.
    build_clock = _BuildClock()
    env = environment or LocalEnvironment()
    # CHAT-183: a run mode (run_modes.py) with ``approvals: strict`` makes
    # every per-action class that would run without a card ask first.
    action_approvals = apply_mode_to_approvals(action_approvals, run_mode)
    # The ladder fits the model's real window (bead B18): a 1M model is not
    # compacted at 128k, a 32k model is compacted before it overflows.
    ladder_config = context_config or ladder_config_for(model)
    # The one place a third-party MCP token may live in this process (§10). Empty
    # until an OAuth flow completes; memory only, redacted repr, never journaled.
    stash = CredentialStash()
    # The workspace is a git repo and every dispatch is journaled into it (§7.7).
    # No workspace, no git binary, or an unwritable directory -> the registry is
    # a plain one and the run continues unversioned.
    git_workspace = (
        GitWorkspace.open(workspace, journal_path=git_journal_path)
        if version_workspace
        else None
    )
    build_clock.lap("git")
    registry = JournalingRegistry(git_workspace, observer=tool_observer)
    # CHAT-180: results with outside content reach the model as an untrusted
    # data block with a random id per runtime (untrusted.py).
    registry.result_wrapper = UntrustedWrapper()
    # Checkpoints (docs/WIRE_CONTRACT.md, "Checkpoints, rewind and fork"):
    # the run's first workspace-changing call pins the workspace as it was.
    registry.checkpoint_sink = checkpoint_sink
    # Project rules (Hermes H33): the AGENTS.md / CLAUDE.md of a directory the
    # agent first works in, appended once to that tool's RESULT (never to the
    # frozen system prompt, so the prefix cache stays valid).
    if workspace and include_tool_docs:
        registry.add_result_augmenter(
            ProjectRules(
                workspace,
                sandbox_root=getattr(env, "root", None)
                if isinstance(getattr(env, "root", None), str)
                else None,
                # The registry's secret filter, read at call time.
                result_filter=lambda text: (
                    registry.result_filter(text) if registry.result_filter else text
                ),
            ).augment
        )
    # Background jobs (docs/WIRE_CONTRACT.md, "Interactive shell and background
    # commands"): ``run_command(background=true)`` + ``job_*``. Needs no tmux,
    # only the environment; the wake-up is the host's job.
    jobs = JobManager(
        env,
        session_key=shell_session_key,
        workspace=workspace,
        secrets_env=secrets.env if secrets is not None else None,
    )
    # Read-before-edit guard, per session (research items 32-35): it keeps the
    # observed version (mtime+size+sha256) of every file the agent read or
    # wrote, so edit_file / apply_patch and an overwrite of an existing file
    # need a prior read, and a stale version is refused.
    edit_guard = EditGuard(env, observations_for(shell_session_key))
    # The safety floor (research H23-H25, docs/WIRE_CONTRACT.md "Safety floor"):
    # the agent runs on the user's real machine, so a catastrophic command or a
    # write to ~/.ssh / a .env is stopped before it runs, whatever the approval
    # mode. The agent's own install/state dirs are protected from deletion; an
    # allowed command prefix (research C2) lifts a soft stop, never a hard one.
    safety_floor = SafetyFloor(
        self_dirs=_self_dirs(workspace),
        prefix_allowed=(action_approvals.prefix_allowed if action_approvals is not None else None),
    )
    register_builtin_tools(
        registry,
        env,
        session=session,
        base_url=base_url,
        file_sink=file_sink,
        media_mount=media_mount,
        secrets=secrets,
        jobs=jobs,
        guard=edit_guard,
        floor=safety_floor,
        # Sandbox escalation (docs/WIRE_CONTRACT.md, "Sandbox escalation"):
        # the card goes through the run's approval gate. No binding (a room
        # member, a test) = no one can approve = escalation is refused.
        escalation_ask=(action_approvals.ask if action_approvals is not None else None),
    )
    register_job_tools(registry, jobs)
    register_workspace_tools(registry, git_workspace)

    # here.now publishing (a first-class connector, off unless the user enabled
    # it in settings). Registered only when ``herenow_config.enabled``; the gate
    # is the executor's approval round-trip, so a public publish waits on the
    # user in ``ask`` mode. Not deferrable — a publish is a real, user-visible
    # action, kept in the prompt like the other core tools.
    # The ask itself is the loop's approval policy (a Pydantic AI deferred
    # tool, docs/PYDANTIC_AI_LOOP.md section 7), so the tool gets a gate that
    # only runs after the user said yes.
    register_herenow_tools(
        registry, env, herenow_config, herenow_tool_gate(herenow_config, herenow_gate)
    )

    # Automations (docs/WIRE_CONTRACT.md, "Automations"): schedule_task /
    # start_watcher / list / pause / resume / cancel, bound to ONE session by
    # the executor. ``None`` (no host, no clock) registers nothing.
    register_automation_tools(registry, automations)
    # The proactive agent (CHAT-182, docs/agents/PROACTIVE.md):
    # ``proactive_settings`` and ``heartbeat_checklist``, through the same
    # session-bound backend. A host without it registers nothing.
    register_proactive_tools(registry, automations)

    # Self-naming (docs/WIRE_CONTRACT.md, "Agent names"): ``rename_self``,
    # bound to THIS agent's id by the executor. ``None`` (no host, a room or
    # a child run) registers nothing, and the prompt then says nothing either.
    register_naming_tools(registry, agent_naming)

    # A message to the user while the work goes on (CHAT-79,
    # docs/WIRE_CONTRACT.md, "send_message"). ``None`` (no thread to send
    # to: a room, a child run, a mail run) registers nothing.
    register_message_tools(registry, agent_message)

    # Reactions (CHAT-288, docs/REACTIONS.md): ``react`` puts one emoji on
    # the user's message of this run. Same binding rule as ``send_message``.
    register_reaction_tools(registry, agent_reaction)

    # New sidekicks on the user's word (CHAT-303, docs/WIRE_CONTRACT.md,
    # "Create sidekicks"): ``create_sidekicks``, one confirmation for the
    # whole batch. ``None`` (no host roster, not an agent's own thread)
    # registers nothing.
    register_sidekick_tools(registry, sidekicks)

    # The agent's own look (CHAT-303, docs/WIRE_CONTRACT.md, "Agent
    # appearance"): ``set_appearance``, bound to THIS agent's id like
    # ``rename_self``. ``None`` registers nothing.
    register_appearance_tools(registry, agent_appearance)

    # A group lead's hand-off (§16.1, lead mode): ``hand_off_tasks``, bound by
    # the executor to the running group exchange. ``None`` (every other run)
    # registers nothing.
    register_handoff_tools(registry, room_handoff)

    # Agents on the user's other computers (CHAT-177): ``share_file``,
    # ``fetch_file``, ``send_file_to_agent``, ``ask_agent``. Bound by the
    # executor to one run while the host has linked peers; ``None`` (no
    # peers, a child run) registers nothing.
    register_peer_tools(registry, peer_tools)

    # The agent calls the user (docs/WIRE_CONTRACT.md, "The agent calls the
    # user"): ``call_user`` rings the app and returns at once, ``call_status``
    # reads the outcome. Bound to ONE session by the executor, like the
    # automations above, so a fired reminder can ring too. ``None`` (no host,
    # no app to ring) registers nothing.
    register_call_tools(registry, calls)

    # The browser takeover (docs/WIRE_CONTRACT.md, "Browser takeover"):
    # ``request_takeover`` waits while the user does a login, a 2FA code or a
    # CAPTCHA in the live view. Bound to ONE run by the executor; ``None``
    # registers nothing. Deferred: it is rare, and the prompt names it.
    register_takeover_tool(registry, takeover)

    # The agent modes (docs/WIRE_CONTRACT.md, "Goal mode", "Plan mode", "Todo
    # list", "Questions to the user"). All deferred, so the declared tool
    # list and its bytes do not change: ``exit_plan_mode`` is registered
    # whether plan mode is on or not (prefix cache). ``None`` registers
    # nothing; the todo list needs only a session.
    register_goal_tools(registry, goal)
    register_plan_tool(registry, plan_mode)
    register_ask_user_tool(registry, questions)

    if enable_terminal:
        # The interactive shell (docs/WIRE_CONTRACT.md, "Interactive shell and
        # background commands"): ``shell_start`` / ``shell_read`` /
        # ``shell_send`` / ``shell_list`` / ``shell_kill`` over the tmux driver
        # (§7.8). The task id is part of every tmux session name; a live
        # session of an earlier task in the same sandbox is attached, not
        # killed. Registered even without tmux — `check_fn` keeps it out of the
        # prompt. The secrets ride into the tmux server's environment when it
        # starts, the same values ``run_command`` gets.
        register_shell_tools(
            registry,
            TerminalManager(
                env,
                task_id=terminal_task_id,
                env_provider=secrets.env if secrets is not None else None,
            ),
        )

    if enable_browser:
        # The browser fallback (§8/§9). It needs a model client of its own: the
        # loop's client is wrapped for streaming, and every browser step's JSON
        # would land in the user's chat. `browser_model` first, else the cheap
        # `aux_model`; with neither, the tool is simply not registered. Chromium
        # or a CDP endpoint gates the rest, through `check_fn`.
        register_browser_task(
            registry,
            browser_model or aux_model,
            runner=browser_runner,
            file_sink=file_sink,
        )

    ladder: ContextLadder | None = None
    if context_ladder:
        make_aux = aux_model_factory or (
            getattr(aux_model, "cheap_clone", None) if aux_model is not None else None
        )
        ladder = ContextLadder(
            config=ladder_config,
            summarizer=AuxSummarizer(aux_model) if aux_model is not None else None,
            summarizer_factory=(
                (lambda: AuxSummarizer(make_aux())) if callable(make_aux) else None
            ),
        )

    # CHAT-89: the one sentence a run says before its first tools when the
    # model wrote none (loop ``_send_interim``). A fresh cheap client per
    # call: it runs on a side thread next to the run's own model.
    interim_factory = aux_model_factory or (
        getattr(aux_model, "cheap_clone", None) if aux_model is not None else None
    )
    interim_writer = (
        make_interim_writer(interim_factory) if callable(interim_factory) else None
    )

    store = StateStore(db_path)
    if ladder is not None:
        # The summary outlives this run (bead chuk_chat-p5xm): the executor
        # builds a fresh runtime per task, and without the store every task
        # blocked on the aux model to fold the same middle again.
        ladder.summary_store = store
    # ``todo_write`` (docs/WIRE_CONTRACT.md, "Todo list"): per session.
    register_todo_tool(registry, store, shell_session_key, todo_sink)
    # Research item 9: an oversized tool result goes to a file in the host
    # state folder; the row keeps head + tail, ``read_tool_result`` reads on.
    spill_root = default_spill_root(db_path)
    tool_spill = ToolSpill(spill_root) if spill_root is not None else None
    if tool_spill is not None:
        register_read_tool_result(registry, tool_spill)
    if file_sink is not None and shell_session_key:
        register_document_tool(registry, DocumentStore(db_path, shell_session_key), file_sink)
    if enable_chat_search:
        register_search_tool(registry, store)
    # The user's Home dashboard (docs/DASHBOARD.md): ONE store for the host,
    # handed in by the executor, so every agent writes the same document.
    # ``dashboard_by`` is the agent's name, stamped on what it changes.
    if dashboard is not None:
        register_dashboard_tool(registry, dashboard, by=dashboard_by or "Agent")

    kill = kill_switch or KillSwitch(estop_path)

    # Codemode (CHAT-186, docs/agents/CODEMODE.md): ``run_tool_script`` runs
    # ONE script in the sandbox that calls many whitelisted tools through this
    # registry. The approval policy is bound below, once the loop exists.
    codemode = (
        register_codemode_tool(
            registry,
            env,
            workspace=workspace,
            secret_env=lambda: _secret_env(secrets),
        )
        if enable_codemode
        else None
    )
    if codemode is not None:
        codemode.cancel = lambda: kill.interrupted() or kill.estop_engaged()

    # Agent mail (docs/AGENT_MAIL.md §7): the full set for a normal run, or the
    # four tools of ONE mail for a restricted run, bound by the executor.
    # ``None`` (no account session, no mailbox) registers nothing. Stop reaches
    # into ``mail_wait``, which can park for minutes.
    register_agent_mail_tools(
        registry,
        agent_mail,
        # Attachments are read from this directory only (the host side of the
        # sandbox workspace), never from anywhere a path might point.
        workspace=workspace,
        cancel=lambda: kill.interrupted() or kill.estop_engaged(),
    )

    if subagents is not None:
        supervisor = SubagentSupervisor(
            parent_key=f"agent:{subagents.task_id}",
            store=store,
            runner=subagents.runner or make_child_runner(subagents),
            root=subagents.root or str(Path(db_path).parent / SUBAGENT_DIRNAME),
            depth=subagents.depth,
            task_id=subagents.task_id,
            limits=subagents.limits,
            workspace=workspace,
            git=git_workspace,
            gates=subagents.gates,
            on_event=subagents.on_event,
            activity=subagents.activity,
            # The parent's own Stop reaches the children: stopping a run must
            # stop the sandboxes it opened, not orphan them.
            parent_kill=kill,
            backends=subagents.acp_backends,
        )
        subagents.supervisor = supervisor
        register_subagent_tools(registry, supervisor)

    build_clock.lap("tools")
    memory: MemoryStore | None = None
    if enable_memory:
        root = memory_root or (
            str(Path(workspace) / MEMORY_DIRNAME) if workspace else None
        )
        if root:
            # `memory.backend` picks the store (§12). Mem0: the fact-extraction
            # writer runs on our own backend via the `chukbackend` provider; the
            # cheap aux client is preferred, falling back to the loop's own
            # model. Hindsight: the host's shared sidecar, one bank per agent
            # (`memory_bank_id`). `snapshot()` (soul.md/agents.md) needs no
            # backend either way, so the persona is injected regardless.
            memory = make_memory_store(
                root,
                llm_client=aux_model or model,
                bank_id=memory_bank_id,
                service=memory_service,
            )
            if memory.backend == "topics":
                memory.seen_as = _prompt_workspace(env, workspace)
                memory.session_key = shell_session_key or ""
            register_memory_tool(registry, memory)
            # Subagents write into their parent's bank, not a bank of their own
            # worktree: what a child learns belongs to the agent.
            bank = getattr(memory, "bank_id", None)
            if subagents is not None and bank:
                subagents.runtime_kwargs.setdefault("memory_bank_id", bank)
            # Nothing a compaction summarized away is lost: every new tier-2/3
            # summary is handed to memory as facts (§12).
            # ``observe_summary`` hands the facts over without holding up the
            # caller (the Mem0 extraction is itself an aux call).
            if ladder is not None and memory.automatic:
                ladder.on_summary = getattr(memory, "observe_summary", None) or memory.remember_summary

    build_clock.lap("memory")
    library = SkillLibrary()
    if enable_skills:
        root = skills_root or (
            str(Path(workspace) / SKILLS_DIRNAME) if workspace else None
        )
        # The user's switches (docs/WIRE_CONTRACT.md, "Skills") live in the
        # same state database; a skill switched off in the app never reaches
        # the catalogue. An unreadable store means "all on" (see load_skills).
        try:
            settings: SkillSettingsStore | None = SkillSettingsStore(db_path)
        except sqlite3.Error:
            settings = None
        library = load_skills(root, settings=settings)
        # Registered even when empty: `check_fn` keeps it out of the prompt
        # until a skill exists, and a skill dropped into the workspace between
        # sessions then needs no re-wiring.
        register_skill_tool(registry, library)
        # A compaction that folds a skill body away leaves a reload note; the
        # library must then send the body again on the next `skill` call.
        if ladder is not None:
            ladder.on_skill_dropped = library.forget
        # CHAT-279 (Hermes model): the agent writes and fixes its own
        # skills with ``skill_manage``, scanned and scrubbed. The old
        # ``propose_skill`` card (docs/WIRE_CONTRACT.md, "Skill proposals")
        # is only offered with ``AGENTS_SKILL_PROPOSALS=1``.
        register_skill_manage_tool(
            registry,
            root,
            library=library,
            vault=registry.result_filter if secrets is not None else None,
        )
        if skill_proposals_enabled():
            register_propose_skill_tool(
                registry, skill_proposals, skills_root=root, library=library
            )

    # The agent's permissions (docs/WIRE_CONTRACT.md, "Agent permissions"):
    # with the network switched off, the host fetches nothing for the agent
    # either. The web tools, the here.now publish and the browser fallback are
    # withheld, and the workspace ``mcp.json`` is not read at all: its servers
    # run on the host (stdio) or on the internet (http). What the executor
    # passes as ``mcp=`` it has already cut down to the sandbox's own browser.
    build_clock.lap("skills")
    online = network_allowed(policy)
    if not online:
        _withhold_tools(registry, HOST_NETWORK_TOOLS)
    if enable_preview_tabs and tool_event_observer is not None:
        register_preview_tab(registry, online=online)

    # MCP last, after every core tool is in (§9): the tool-search threshold is
    # measured on the deferrable surface, and a core tool registered afterwards
    # would not be counted in the baseline.
    manager = mcp
    if manager is None and enable_mcp and online:
        manager = MCPManager.from_workspace(workspace, token_provider=stash.get)
    if manager is not None:
        register_mcp_tools(registry, manager)
        # Open the browser's GUI now, not on the first tool call (bead
        # cowork-bxvh). The Playwright MCP server in the sandbox launches
        # Chromium lazily, so until the agent browses, the display the app's
        # live view streams is empty — a black rectangle with nothing to
        # explain it. One ``browser_navigate about:blank`` on a daemon thread
        # puts a real window there for the rest of the session and costs the
        # first model round nothing. No browser server, no thread.
        open_browser_gui_async(manager)
        # One tool, for the servers that carry a §10 token EXCHANGE
        # (``oauth.token_url`` + ``client_id``: the bridge form
        # ``config_token_exchange`` reads). A device-forwarded oauth block
        # (``token_endpoint`` + ``refresh_token``, docs/WIRE_CONTRACT.md) is a
        # different thing — the host refreshes those itself in mcp_client — and
        # offering ``mcp_oauth_connect`` for it only led the model into "no token
        # exchange configured". No exchange-form server -> no tool. Needs the
        # account session: the backend holds the pending flow and pays for it.
        exchange_configs = {
            c.name: c.oauth
            for c in manager.configs
            if c.oauth and c.oauth.get("token_url")
        }
        # The sign-in reaches the backend and the provider: with the network
        # switched off by the agent's permissions it is withheld too.
        if session is not None and exchange_configs and online:
            register_oauth_tool(
                registry,
                OAuthBridge(),
                BackendOAuthClient(
                    session, base_url=base_url, http_client=oauth_http_client
                ),
                stash=stash,
                exchange=config_token_exchange(
                    exchange_configs,
                    base_url=base_url,
                    http_client=oauth_http_client,
                ),
                notify=oauth_link_notifier,
                # A fresh handshake is what picks the new token out of the stash.
                on_authorized=manager.reconnect,
                # Stop reaches into the wait: the tool can park for minutes, and
                # the loop only polls the kill switch between tool calls.
                cancel=lambda: kill.interrupted() or kill.estop_engaged(),
            )

    # An allowlist (the restricted mail run, docs/AGENT_MAIL.md §7) keeps
    # only the named tools. Applied last, so no tool registered above can slip
    # past it: not a shell, not a file tool, not memory, not an MCP tool.
    if tool_allowlist is not None:
        allowed = set(tool_allowlist)
        _withhold_tools(registry, [name for name in registry.names() if name not in allowed])
    # CHAT-183: the run mode refuses its denied tools at dispatch. The tool
    # list stays the same bytes (prefix cache), like plan mode.
    apply_mode_to_registry(registry, run_mode)
    build_clock.lap("mcp")

    decision = ToolSearchDecision(
        active=False,
        effective_budget=0,
        threshold_tokens=0,
        deferrable_tokens=0,
    )
    if enable_tool_search:
        decision = apply_tool_search(
            registry,
            context_window=ladder_config.context_length,
            reserved_output=ladder_config.reserved_output,
            threshold=tool_search_threshold,
        )

    build_clock.lap("search")

    def _prompt_factory() -> str:
        """Resolved once, when a session is seeded (see ``AgentLoop.run``).
        Reading memory here and not at build time is what makes the snapshot
        per-session instead of per-process."""
        library.reload()
        return build_system_prompt(
            registry,
            instructions=base_instructions,
            persona=system_prompt,
            # The path the tools see: inside a container that is its mount
            # point, not the host directory (see prompt_workspace).
            workspace=_prompt_workspace(env, workspace),
            skills=library.catalog(),
            memory=memory.snapshot() if memory else None,
            naming=(
                naming_prompt_section(_current_agent_name(agent_naming))
                if agent_naming is not None and registry.has("rename_self")
                else None
            ),
            progress=(
                PROGRESS_PROMPT_SECTION if registry.has("send_message") else None
            ),
            sidekicks=(
                SIDEKICK_PROMPT_SECTION if registry.has("create_sidekicks") else None
            ),
            appearance=(
                APPEARANCE_PROMPT_SECTION if registry.has("set_appearance") else None
            ),
            # Names only (§9): lets the model answer "what integrations do you
            # have" truthfully now that tool schemas no longer live in the prompt.
            # Only servers that actually connected: a configured-but-dead server
            # presented as "wired up" is exactly the invented integration the
            # inventory exists to prevent. The manager was started by
            # register_mcp_tools above, so liveness is known by the time a
            # session is seeded.
            mcp_servers=(
                [c.name for c in manager.configs if manager.is_alive(c.name)]
                if manager is not None
                else None
            ),
        )

    prompt = _prompt_factory if include_tool_docs else system_prompt

    # The Pydantic AI parts (docs/PYDANTIC_AI_LOOP.md, section 18): the approval
    # policy, tool search for deferred tools, OTel when configured, and the
    # model — the streamed OpenAI-compatible route for the account client, the
    # legacy adapter for a scripted one. A bare run that uses its persona
    # verbatim (``include_tool_docs=False``) offers no tools.
    # Auto review (docs/WIRE_CONTRACT.md, "Auto review"): the cheap aux model
    # rates a local action when the agent's ``local_actions`` class is in a
    # review mode. Built only with an approval binding and an aux model; the
    # session's rows are attached once the loop exists (below).
    reviewer = None
    if action_approvals is not None and aux_model is not None:
        from .auto_review import AutoReviewer

        reviewer = AutoReviewer(
            aux_model,
            workspace=workspace,
            schema_of=lambda name: registry.spec(name).schema if registry.has(name) else None,
        )
    loop_model, loop_extra = loop_setup(
        model,
        env=env,
        herenow_config=herenow_config,
        herenow_gate=herenow_gate,
        expose_tools=include_tool_docs,
        registry=registry,
        mcp=manager,
        action_approvals=action_approvals,
        reviewer=reviewer,
    )
    # CHAT-180: the intent check. A class action that would run silently is
    # first compared with the user's own words by the aux model.
    intent_guard = None
    if action_approvals is not None and aux_model is not None and loop_extra.get("approval_policy") is not None:
        from .intent_check import IntentGuard

        intent_guard = IntentGuard(aux_model)
        loop_extra["approval_policy"].intent = intent_guard
    if codemode is not None and loop_extra.get("approval_policy") is not None:
        codemode.requires_approval = loop_extra["approval_policy"].requires_approval
    loop = AgentLoop(
        loop_model,
        registry,
        store,
        **loop_extra,
        tool_spill=tool_spill,
        max_iterations=max_iterations,
        budget=IterationBudget(budget if budget is not None else max_iterations),
        token_budget=token_budget,
        kill_switch=kill,
        system_prompt=prompt,
        # The skill catalogue is NOT rewritten in a stored system prompt any
        # more (DS #47): a changed catalogue arrives as one hashed
        # ``skill_catalog`` message after the task's prompt (see the clock
        # provider below), so the cached prefix of a long session survives.
        system_prompt_upgrade=_compose_upgrades(
            upgrade_research_instructions if include_tool_docs else None,
            _workspace_path_upgrade(workspace, _prompt_workspace(env, workspace)),
        ),
        row_upgrade=library.refresh_row,
        context_providers=[
            library.pending_context,
            # "[subagent settled]" rows for children nobody waited on (DS #44).
            *(
                [subagents.supervisor.pending_context]
                if subagents is not None and subagents.supervisor is not None
                else []
            ),
            # The goal's wrap-up after a goal round marked it complete /
            # blocked: one row, then a last step without tools.
            *([goal.pending_context] if goal is not None else []),
            *(context_providers or []),
        ],
        # The plan-mode rules, once per task while plan mode is on: an
        # appended row, never a system prompt change (prefix cache).
        task_context_providers=(
            ([plan_mode.state.task_context] if plan_mode is not None else [])
            # CHAT-183: the run mode's prompt block, once per task.
            + ([lambda: mode_context_rows(run_mode)] if run_mode is not None else [])
            # CHAT-288: the user's reactions since the last reply, once.
            + (
                [lambda: reaction_context_rows(list(reaction_feedback or []))]
                if reaction_feedback
                else []
            )
        ) or None,
        # Typed context rows (``source``) as live ``context`` frames.
        context_observer=context_observer,
        # The prompt row's id as a live ``user_saved`` frame (fork from here).
        user_row_observer=user_row_observer,
        interim_writer=interim_writer,
        context_ladder=ladder,
        # The debug "copy raw context" tap (off by default): fired each round with
        # the exact outbound payload and the ladder's stats. Unset -> not wired.
        debug_observer=debug_observer,
        # The one source of live ``tool`` frames (one per native tool call, with
        # its result and clocks; docs/WIRE_CONTRACT.md). Unset -> not wired.
        # Distinct from ``tool_observer`` above, the journaling registry's
        # per-dispatch summary hook a parent uses to watch its subagents.
        tool_event_observer=tool_event_observer,
        # What the loop is doing right now, for the ``heartbeat.phase`` the
        # executor sends (docs/WIRE_CONTRACT.md). Unset -> not wired.
        phase_observer=phase_observer,
        # A failed model call that waits for its next attempt (CHAT-31).
        retry_observer=retry_observer,
        # The AI service is paused / back (incident 2026-12-25).
        upstream_observer=upstream_observer,
        # The ``[clock]`` row (bead chuk_chat-gaep): the local date, weekday
        # and time zone, made fresh for each task and appended after its
        # prompt, so "today" and "tomorrow" are right in a session that
        # started days ago. Only with the built-in contract, which explains it.
        # The skill catalogue delta rides along (``SkillLibrary.catalog_delta``):
        # appended after the prompt, only when the list changed.
        clock_provider=(
            _with_catalog_delta(clock_messages, library, store, shell_session_key)
            if include_tool_docs
            else None
        ),
        # Store writes pass the secret scrubber too (docs/WIRE_CONTRACT.md,
        # "Secrets"): a key the USER typed into the prompt, or one a model
        # echoes, is masked before it becomes a row. The same filter the
        # registry installed on its dispatch result.
        persist_filter=registry.result_filter if secrets is not None else None,
        # Memory both ways (§12): the top-k memories relevant to the prompt are
        # injected once per task; the finished turn's facts are extracted in
        # the background. The model still has memory_search / memory_add for
        # anything explicit.
        # ``light_context`` (a scheduled run, bead chuk_chat-qcbv): no recall
        # and no per-turn extraction. A fixed automation prompt recalls the
        # same memories every time and its answer is rarely a new fact; the
        # memory tools stay, so the run can still read or write on purpose.
        # The recall runs beside the run, not in front of it (bead
        # chuk_chat-4xc5): the first model call waits at most
        # ``AGENTS_RECALL_WAIT_MS`` (default 0) for it, and a later round of
        # the same run takes a late answer.
        recall_provider=(
            memory.recall_messages_background
            if memory is not None and memory.automatic and not light_context
            else None
        ),
        recall_wait=automatic_recall_wait(default=getattr(memory, "recall_wait", 0.0)),
        turn_observer=(
            (lambda record: _observe_memory_turn(
                memory, loop, record, user_turn=user_turn,
                clean=registry.result_filter if secrets is not None else None,
            ))
            if memory is not None and memory.automatic and not light_context
            else None
        ),
    )
    if memory is not None:
        # CHAT-179: the `memory` tool checks quotes and approvals against
        # what the user typed in the running session.
        memory.files.owner_words = lambda: owner_words_from_loop(loop).texts
        if memory.backend == "topics":
            registry.watch = memory.watch
            memory.owner_turn = lambda: user_turn is not None and owner_words_from_loop(loop).current_is_owner
    # Two handles the caller needs and the loop itself does not: the MCP manager,
    # whose transport threads and subprocesses must be closed when the run ends,
    # and the tool-search decision, which is what the executor logs.
    loop.mcp = manager
    loop.tool_search = decision
    # Attachments (docs/WIRE_CONTRACT.md, "Attachments to Agents"): the
    # current task's pictures go to a vision-capable model as image parts.
    from .attachment_images import make_image_loader, model_supports_vision

    if model_supports_vision(model):
        loop.image_loader = make_image_loader(workspace)
    if reviewer is not None:
        reviewer.history_provider = lambda: loop_history(loop)
    if intent_guard is not None:
        intent_guard.history_provider = lambda: loop_history(loop)
    if subagents is not None and subagents.supervisor is not None:
        # ``fork=true`` copies the history of the run that calls it.
        subagents.supervisor.history_provider = lambda: loop_history(loop)
    # CHAT-302: the answer check and the task brief. They need to think (the
    # no-reasoning aux model read "goser mercie" as a potato brand and passed
    # filler), so they run on the task's own model with reasoning high when the
    # client can clone itself; else on the aux model.
    from .answer_check import make_answer_check, review_client_factory

    loop.answer_check = make_answer_check(
        review_client_factory(model)
        or (interim_factory if callable(interim_factory) else aux_model)
    )
    if goal is not None:
        # CHAT-183: the goal judge checks a ``complete`` on the cheap aux
        # model (a fresh client per check when the aux client can clone).
        if goal.judge is None:
            goal.judge = make_judge(
                interim_factory if callable(interim_factory) else aux_model
            )
        if goal.steps_left is None:
            goal.steps_left = lambda: loop.budget.remaining
    build_clock.lap("loop")
    loop.build_laps = build_clock.laps
    return loop


#: CHAT-249 (audit item 21): a turn whose prompt is shorter than this many
#: tokens (``context.estimate_tokens``) and that ran no tool brought nothing
#: new to remember ("ok", "thanks", "go on"): its answer comes from what the
#: agent already had. Both background memory calls are skipped for it.
MEMORY_TURN_MIN_TOKENS = 3
#: The model stored this turn's facts itself with this tool: the automatic
#: turn extraction of the same turn would only find them again.
MEMORY_WRITE_TOOL = "memory_add"
#: A resend (the user's prompt is the same as their previous one: a retry
#: after an error, a regenerate) is about a fifth of the interactive turns
#: (587 runs of the owner's host, 2026-12-10). The quoted-note extraction
#: reads only that text, so it would find the same notes again; the turn
#: extraction is skipped too when no tool ran (no new content at all).


@dataclass(frozen=True)
class TurnMemoryPlan:
    """Which background memory calls a finished turn gets. Decided by the
    turn's structure only (size of the new prompt, which tools ran), never
    by what the text says."""

    #: The backend's turn extraction (Hindsight retain / Mem0 add).
    retain: bool
    #: The quoted user-note extraction (it has its own gates on top).
    notes: bool
    reason: str


def turn_memory_plan(
    user_message: str | None, tool_names: Sequence[str] = (), *, resend: bool = False
) -> TurnMemoryPlan:
    from .context import estimate_tokens

    tools = set(tool_names or ())
    if estimate_tokens((user_message or "").strip()) < MEMORY_TURN_MIN_TOKENS and not tools:
        return TurnMemoryPlan(retain=False, notes=False, reason="no_new_content")
    if resend:
        return TurnMemoryPlan(retain=bool(tools) and MEMORY_WRITE_TOOL not in tools, notes=False, reason="resend")
    if MEMORY_WRITE_TOOL in tools:
        return TurnMemoryPlan(retain=False, notes=True, reason="model_saved")
    return TurnMemoryPlan(retain=True, notes=True, reason="turn")


def _is_resend(rows: Sequence[Any], user_message: str | None) -> bool:
    """The turn's prompt is the user's own and the same as their previous
    one (whitespace and case aside)."""
    words = owner_words_from_rows(rows)
    if not words.current_is_owner or len(words.texts) < 2:
        return False
    norm = lambda t: " ".join(str(t).split()).casefold()  # noqa: E731
    return norm(words.texts[-1]) == norm(words.texts[-2]) == norm(user_message or "")


def _observe_memory_turn(
    memory: MemoryStore, loop: AgentLoop, record, *, user_turn: str | None = None, clean=None
) -> None:
    """The turn hook: the semantic backend's own extraction (Hindsight retain
    / Mem0 add), like a Hermes external memory provider's ``sync_turn``. A
    turn with nothing new skips it (:func:`turn_memory_plan`).

    CHAT-279: the second call, the quoted user-note extraction of CHAT-179,
    is gone. MEMORY.md and USER.md learn the Hermes way: the agent's own
    ``memory`` calls and the background review every few turns
    (:mod:`.background_review`). ``TurnMemoryPlan.notes`` is no longer read.

    The topic memory takes each turn that the user typed or said
    (``user_turn``), also a short one: "yes" can be the fact. The plan below is
    for a store that pays for every turn; the topic memory sees repeats itself."""
    if getattr(memory, "backend", "") == "topics":
        if user_turn is None:
            return
        rows = list(loop.store.get_conversation(record.session_id))
        memory.observe_user_turn(
            rows, record.user_message, record.final_answer, kind=user_turn,
            session_key=record.session_key, clean=clean,
        )
        return
    plan = turn_memory_plan(record.user_message, record.tool_names)
    if not plan.retain:
        logger.debug("turn memory skipped: %s", plan.reason)
        return
    try:
        rows = list(loop.store.get_conversation(record.session_id))
    except Exception:  # noqa: BLE001 — no rows: no resend proof
        rows = []
    if _is_resend(rows, record.user_message):
        plan = turn_memory_plan(record.user_message, record.tool_names, resend=True)
        if not plan.retain:
            logger.debug("turn memory skipped: %s", plan.reason)
            return
    memory.observe_turn(
        record.user_message,
        record.final_answer,
        tool_names=record.tool_names,
        session_key=record.session_key,
    )


def _current_agent_name(backend: AgentNamingBackend) -> str | None:
    """The agent's name for its prompt; a failing lookup is no name."""
    try:
        return backend.current_name()
    except Exception:  # noqa: BLE001 — a name never breaks a prompt
        return None

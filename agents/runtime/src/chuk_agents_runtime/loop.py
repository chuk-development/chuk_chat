"""The agent loop (§7.1), on Pydantic AI (docs/PYDANTIC_AI_LOOP.md).

The shared types come first — the kill switch, the budget, the stop reasons,
the result — then :class:`AgentLoop`, a Pydantic AI ``Agent.iter()`` driven
node by node:

- **Continue-vs-finish is structural**: a model turn with tool calls executes
  the tools and continues; a bare-text turn is the final answer and stops; a
  ``finish`` call ends the run with its summary. No text-pattern heuristics.
- **Dual-counter termination**: a hard ``max_iterations`` ceiling plus a
  refundable :class:`IterationBudget`. Housekeeping rounds ``.refund()`` so they
  don't burn the model's real thinking budget while termination stays
  guaranteed. A token budget caps a subagent's spend.
- **Two-tier kill switch**: a file-sentinel ESTOP that pauses new work (a stat
  error counts as engaged) plus a thread-flag interrupt. The interrupt fires
  the run's Pydantic AI ``CancellationToken``, so a model stream closes and a
  running tool is abandoned at once; its registered cancellers
  (:meth:`KillSwitch.on_interrupt`) kill the command in flight and a whole
  subagent tree.
- **The store is the source of truth.** Every row is written through one path
  (``persist_filter``, the secret scrubber, first) in the OpenAI-style shape
  the replay, the search and the export read. Before every model request the
  history is rebuilt from the store (a ``ProcessHistory`` capability): stored
  rows -> ``system_prompt_upgrade`` -> the context ladder (§7.3) -> Pydantic AI
  messages. A steer row, a job wake row or a skill body reaches a running turn
  this way.
- **The system prompt freezes once per session** (§12). It may be passed as a
  callable, which is resolved when a session is seeded and never again.
- **Context providers** append messages after a tool round — the seam a skill
  body uses to enter the conversation without touching the system prompt (§11).
- **Tools run one at a time, in order**, through the registry (argument
  coercion, error envelope, scrubber, workspace journal). Approvals are
  Pydantic AI deferred tools resolved in the same run (``pai.approvals``).
"""

from __future__ import annotations

import asyncio
import contextvars
import json
import logging
import os
import threading
import time
from collections.abc import Callable, Coroutine, Sequence
from dataclasses import dataclass, field, replace
from enum import Enum
from typing import Any

from .context import (
    ContextLadder,
    estimate_message_tokens,
    estimate_tokens,
    idle_cut,
    prompt_tokens_from_usage,
    total_tokens_from_usage,
)
from .cost import cache_hit_tokens
from .model_retry import (
    UPSTREAM_PAUSED,
    EmptyModelResponse,
    PausePolicy,
    RetryPolicy,
    RetryTracker,
    attended_policy,
    is_context_overflow,
)
from .upstream_status import PROBE_INTERVAL_S
from .registry import ToolRegistry
from .tool_search import relevance_search
from .answer_check import EXTRA_STEPS, is_web_task, nudge_text
from .sources import REPLAYED_CONTEXT_SOURCES, SOURCE_REVIEW, is_steered, tag_row, valid_source
from .state import UNKNOWN_OUTCOME_RESULT, StateStore
from .tool_events import tool_event_fields, tool_status
from .tools import FINISH_TOOL
from .telemetry import get_tracer, set_round, trace_clip, trace_data

logger = logging.getLogger(__name__)

#: How many messages the stored summary of a session covered when a run of
#: this process last reported it. A summary written in the background between
#: two runs is found by the later run through this.
_SUMMARY_SEEN: dict[int, int] = {}


#: Stands in for a tool result the run was stopped before reaching. The row has
#: to exist — an assistant turn whose tool call has no result is a malformed
#: conversation for the next session that reads it.
INTERRUPTED_TOOL_RESULT = "not run: the run was stopped before this tool started"

#: What the loop reports to ``phase_observer`` (docs/WIRE_CONTRACT.md,
#: ``heartbeat.phase``). ``preparing``: the round's context is being built and
#: nothing went to the model yet. ``model``: the request is with the model.
#: ``tool``: a tool runs (the observer also gets its name). The executor adds
#: ``queued`` and ``waiting_user``, which the loop cannot see.
PHASE_PREPARING = "preparing"
PHASE_MODEL = "model"
PHASE_TOOL = "tool"
#: Between two attempts of a failed model call (``model_retry``).
PHASE_RETRYING = "retrying"


class IterationBudget:
    """A refundable counter. ``consume`` on each real round, ``refund`` on a
    housekeeping round. Independent of the hard ``max_iterations`` ceiling, so
    termination stays guaranteed even with unlimited refunds capped at the
    initial budget."""

    def __init__(self, budget: int) -> None:
        if budget < 0:
            raise ValueError("budget must be >= 0")
        self._initial = budget
        self._remaining = budget

    def consume(self) -> None:
        self._remaining -= 1

    def extend(self, steps: int) -> None:
        """More steps for this run (CHAT-302: the answer check sent the run
        back to work). Raises the ceiling too, so a refund stays bounded."""
        if steps > 0:
            self._initial += steps
            self._remaining += steps

    def refund(self) -> None:
        # Never refund above the starting budget — a refund gives a round back,
        # it does not mint new budget.
        self._remaining = min(self._remaining + 1, self._initial)

    @property
    def remaining(self) -> int:
        return self._remaining

    @property
    def initial(self) -> int:
        return self._initial

    def exhausted(self) -> bool:
        return self._remaining <= 0


class KillSwitch:
    """Two-tier stop. The file-sentinel ESTOP pauses *new* work; the thread flag
    cancels the loop at the next top-of-loop poll.

    The thread flag is also **observable**: :meth:`on_interrupt` registers a
    cancel action that runs the moment :meth:`interrupt` fires. Polling alone
    only ends the loop *between* rounds, so a run sitting in a ten-minute
    ``run_command`` would keep the user waiting; a listener is what lets the
    executor kill the process in flight and what makes one Stop reach a whole
    subagent tree at once (§7.6) instead of one level per unwind.

    The file-sentinel ESTOP has no listener by nature — nobody signals a file —
    so it is only seen by the polls. That is the documented difference between
    the two tiers: ESTOP pauses new work, the interrupt cancels work in flight.

    **ESTOP without the app** (the second way to stop a run, §7.1): create the
    sentinel file the executor was started with, e.g.
    ``touch ~/.agents/ESTOP``. Every loop in this process — the parent run and
    every subagent — stops at its next top-of-loop poll and reports
    ``StopReason.ESTOP``. Delete the file to allow new work again. It needs no
    phone, no relay and no network: a shell on the machine is enough.
    """

    def __init__(self, estop_path: str | os.PathLike | None = None) -> None:
        self._estop_path = os.fspath(estop_path) if estop_path is not None else None
        self._interrupt = threading.Event()
        self._lock = threading.Lock()
        self._listeners: list[Callable[[], None]] = []

    @property
    def estop_path(self) -> str | None:
        return self._estop_path

    # thread-flag interrupt
    def interrupt(self) -> None:
        """Set the flag and run every registered cancel action, once.

        Listeners run on the calling thread — the one that pressed Stop — so the
        cancel has already happened by the time this returns. A listener that
        raises is swallowed: one broken canceller must not stop the others from
        running, and the flag is set either way.
        """
        with self._lock:
            if self._interrupt.is_set():
                return  # already stopping; never fire the listeners twice
            self._interrupt.set()
            listeners = list(self._listeners)
        for listener in listeners:
            _fire(listener)

    def on_interrupt(self, listener: Callable[[], None]) -> None:
        """Register a cancel action for :meth:`interrupt`.

        Registering after the interrupt already fired runs the listener
        immediately — otherwise a child whose runtime was built one instant too
        late would quietly keep running.
        """
        with self._lock:
            already = self._interrupt.is_set()
            if not already:
                self._listeners.append(listener)
        if already:
            _fire(listener)

    def off_interrupt(self, listener: Callable[[], None]) -> None:
        """Remove a listener added with :meth:`on_interrupt` (a wait that
        ended on its own). Unknown listeners are ignored."""
        with self._lock:
            try:
                self._listeners.remove(listener)
            except ValueError:
                pass

    def clear_interrupt(self) -> None:
        with self._lock:
            self._interrupt.clear()

    def interrupted(self) -> bool:
        return self._interrupt.is_set()

    def wait_interrupted(self, timeout: float | None = None) -> bool:
        """Block until the interrupt fires. Returns False on timeout."""
        return self._interrupt.wait(timeout)

    # file-sentinel ESTOP — fail-safe: a stat error is treated as engaged.
    def estop_engaged(self) -> bool:
        if self._estop_path is None:
            return False
        try:
            os.stat(self._estop_path)
            return True  # the sentinel exists -> engaged
        except FileNotFoundError:
            return False
        except OSError:
            return True  # any other stat failure -> fail safe, engaged


def _fire(listener: Callable[[], None]) -> None:
    try:
        listener()
    except Exception:  # noqa: BLE001 — a broken canceller cannot block the stop
        return


class StopReason(str, Enum):
    FINISHED = "finished"
    MAX_ITERATIONS = "max_iterations"
    BUDGET_EXHAUSTED = "budget_exhausted"
    #: A cumulative *token* spend cap was reached — used to bound a subagent's
    #: cost (§7.6). Distinct from BUDGET_EXHAUSTED, which counts iterations.
    TOKEN_BUDGET_EXHAUSTED = "token_budget_exhausted"
    ESTOP = "estop"
    INTERRUPTED = "interrupted"


@dataclass(frozen=True)
class TurnRecord:
    """What the turn observer gets once per finished task (§12 memory): the
    prompt, the outcome and which tools ran. No transcript — the observer reads
    the store if it needs more."""

    session_key: str
    session_id: int
    user_message: str
    final_answer: str | None
    reason: StopReason
    tool_names: tuple[str, ...] = ()


@dataclass
class RunTimings:
    """Where a run's wall clock went, in milliseconds.

    This is the answer to "the turn took four minutes, which part?" and it is
    recorded on the ``runs`` row, so a slow run can be diagnosed afterwards
    without reconstructing timestamps from ``messages.created_at`` by hand.

    The buckets do not have to add up to the run's wall time — a run also waits
    on things nobody times — but every bucket that IS timed is here.
    """

    #: Number of model calls (``ModelClient.complete``) the run made.
    model_calls: int = 0
    #: Total time inside those calls, retries included.
    model_wait_ms: float = 0.0
    #: Total time building the outbound payload: history read + context ladder,
    #: including a tier-2/3 aux-model summarisation, which is itself a model
    #: call and is one of the two things that can hide inside a long turn.
    prepare_ms: float = 0.0
    #: Total time inside tool dispatch.
    tool_ms: float = 0.0
    #: Total time the memory recall spent before the first round.
    recall_ms: float = 0.0
    #: Model attempts that were thrown away and asked again. Each one was paid
    #: for at the provider, so this is a cost figure, not only a latency one.
    retries: int = 0
    #: Time burned by those dead attempts.
    retry_ms: float = 0.0
    #: Prompt tokens the provider served from its cache, over all calls
    #: (``prompt_tokens_details.cached_tokens``). 0 = none or not reported.
    cached_tokens: int = 0
    #: The provider's time to the first streamed token (text, reasoning or a
    #: tool call) of the run's FIRST model call, ``prepare_ms`` of that call left out. With
    #: ``recall_ms`` and ``prepare_ms`` this is the turn's time to first token.
    #: ``None`` = not measured (a blocking client streams nothing).
    first_token_ms: float | None = None
    #: The split of the run's spend over its own model calls (bead
    #: chuk_chat-qcbv): prompt tokens (cached ones included) and completion
    #: tokens (reasoning included), as the usage frames reported them. What
    #: the run cost is priced from these and ``cached_tokens``.
    prompt_tokens: int = 0
    #: What the context held when the run ended: the prompt tokens of the
    #: last model request, the model's context length, and 1 when a new
    #: summary replaced old messages since the session's last run. Shown under
    #: the answer (``cost.context`` of the ``done`` frame). 0 = not known.
    context_tokens: int = 0
    context_window: int = 0
    compacted: int = 0
    completion_tokens: int = 0

    def as_row(self) -> dict[str, int]:
        """Integer milliseconds for the ``runs`` row."""
        return {
            "model_calls": int(self.model_calls),
            "model_wait_ms": int(self.model_wait_ms),
            "prepare_ms": int(self.prepare_ms),
            "tool_ms": int(self.tool_ms),
            "recall_ms": int(self.recall_ms),
            "retries": int(self.retries),
            "retry_ms": int(self.retry_ms),
            "cached_tokens": int(self.cached_tokens),
            "first_token_ms": int(self.first_token_ms or 0),
            "prompt_tokens": int(self.prompt_tokens),
            "completion_tokens": int(self.completion_tokens),
            "context_tokens": int(self.context_tokens),
            "context_window": int(self.context_window),
            "compacted": int(self.compacted),
        }


@dataclass
class LoopResult:
    reason: StopReason
    final_answer: str | None
    iterations: int
    session_id: int
    #: Total tokens (prompt + completion) the run spent, as reported by the
    #: backend usage frames. Zero when the backend sent no usage. Lets a parent
    #: and the app see what a child cost (§7.6).
    tokens_spent: int = 0
    #: Where the wall clock went (§ run record). Always present; all zeros for a
    #: run that made no model call.
    timings: RunTimings = field(default_factory=RunTimings)
    #: Why a finished run has no answer, when the provider said so:
    #: ``length`` (output limit) or ``content_filter``. ``None`` otherwise.
    note: str | None = None
    #: False when the run ended before its first model step started (a Stop
    #: while it prepared or compacted, research #107). The prompt row stays in
    #: the thread, unanswered, so the next run reads it: it is given back, not
    #: lost. ``True`` by default, so a hand-built result means "it ran".
    step_started: bool = True


def _tool_schema_tokens(tools: object) -> int:
    """Roughly what the ``tools`` array costs on every single request. It rides
    on each call, so a bloated tool set is a per-round tax and belongs in the
    trace next to the prompt estimate."""
    if not tools:
        return 0
    try:
        return estimate_tokens(json.dumps(tools, default=str))
    except (TypeError, ValueError):
        return 0


# -- the loop ------------------------------------------------------------------
# Imported here, after the shared types, because the ``pai`` parts import the
# kill switch and INTERRUPTED_TOOL_RESULT from this module.

from pydantic_ai import Agent, CancellationToken  # noqa: E402
from pydantic_ai.capabilities import HandleDeferredToolCalls, ProcessHistory, ToolSearch  # noqa: E402
from pydantic_ai.exceptions import (  # noqa: E402
    ContentFilterError,
    RunCancelled,
    UnexpectedModelBehavior,
)
from pydantic_ai.messages import (  # noqa: E402
    ModelMessage,
    ModelResponse,
    RetryPromptPart,
    TextPart,
    ThinkingPart,
    ToolCallPart,
    ToolReturnPart,
)
from pydantic_ai.models import Model  # noqa: E402
from pydantic_ai.settings import ModelSettings  # noqa: E402
from pydantic_ai.tool_manager import ToolManager  # noqa: E402
from pydantic_ai.tools import DeferredToolRequests  # noqa: E402
from pydantic_ai.usage import UsageLimits  # noqa: E402

from .pai import disable_banner  # noqa: E402
from .pai.approvals import ApprovalPolicy  # noqa: E402
from .pai.convert import found_tools, response_to_row, rows_to_messages, tool_call_args  # noqa: E402
from .pai.events import PASS_BREAK, PassJoiner, StreamMapper  # noqa: E402
from .pai.model import LEGACY_DETAILS_KEY, LegacyClientModel, is_legacy  # noqa: E402
from .pai.tools import TOOL_RETRIES, UNSET, CallRecord, RegistryToolset, split_ui  # noqa: E402

disable_banner()

Sink = Callable[[str], None]

#: A streamed request that produced nothing at all in this time is aborted.
#: The route answers a status within 30 s and then sends keep-alives while an
#: upstream stalls, so only the first real event proves the model started.
FIRST_EVENT_TIMEOUT_S = 45.0


def _iso_utc(when: float) -> str:
    """``when`` (unix seconds) as an ISO 8601 UTC time, seconds precision."""
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(when))


class ModelServiceError(RuntimeError):
    """A model call failed in a way the user can act on. ``user_message`` is
    what the app shows (the executor puts it in the error terminal)."""

    def __init__(self, user_message: str, *, status: int | None = None) -> None:
        super().__init__(user_message)
        self.user_message = user_message
        self.status = status


class FirstEventTimeout(ModelServiceError):
    def __init__(self, seconds: float) -> None:
        super().__init__(
            f"the model sent nothing for {seconds:.0f} s; try again", status=None
        )


#: HTTP statuses of the route with a message the user can act on.
_STATUS_MESSAGES = {
    401: "The model service refused this agent's sign-in. Open the app once so it can renew it.",
    402: "Your credits are used up. Top up your balance, then send the message again.",
    403: "The model service refused this request.",
    404: "This model is not available any more. Pick another model for this agent.",
    424: "This model is not available right now. Pick another model for this agent.",
    429: "rate limited, try again shortly",
}


def _route_message(exc: BaseException) -> str | None:
    """The route's own error text (``{"error": {"message": ...}}``), when the
    exception carries the body. CHAT-82: the API names the real reason
    ("the service that runs it refused our account"), better than a status."""
    for item in (exc, getattr(exc, "__cause__", None)):
        if item is None:
            continue
        body = getattr(item, "body", None)
        if isinstance(body, dict):
            inner = body.get("error") if isinstance(body.get("error"), dict) else body
            message = inner.get("message") if isinstance(inner, dict) else None
            if isinstance(message, str) and message.strip():
                return message.strip()[:300]
    return None


def model_service_error(exc: BaseException) -> ModelServiceError | None:
    """The user-facing error for a model failure, or ``None`` to re-raise it
    as it is."""
    if isinstance(exc, ModelServiceError):
        return exc
    status = getattr(exc, "status_code", None)
    message = _STATUS_MESSAGES.get(status) if isinstance(status, int) else None
    if message is None:
        return None
    if status in (403, 424):
        message = _route_message(exc) or message
    return ModelServiceError(message, status=status)


#: What the model is told, once per run, after a reply with no text and no
#: tool call (a thinking-only turn): without it the run ends with no answer.
EMPTY_REPLY_NUDGE = (
    "Your last reply was empty. Answer the user now, or call a tool if you "
    "still need one."
)

#: The share of the step limit after which the run is told to wrap up (live
#: test 2026-10-09: an image job used all 50 steps in browser loops and ended
#: with no file and no answer).
WRAP_UP_SHARE = 0.8
WRAP_UP_NOTE = (
    "[runtime] Only {left} steps are left for this task. Stop searching now. "
    "Finish with what you have: pack and send any files you collected, then "
    "write the final answer. Say clearly what you found and what is missing."
)
#: The wrap-up note when the user asked for an automation in this run (the
#: run loaded the ``automations`` skill) and none was created yet (CHAT-147:
#: the "Wahlradar" agent built and tested its daily script, got "stop now",
#: and ended without the ``schedule_task`` call, so the daily job never ran).
#: Creating it is one call; the answer comes after it.
WRAP_UP_AUTOMATION_NOTE = (
    "[runtime] Only {left} steps are left for this task. The user asked for "
    "a recurring job and it does not exist yet. Your next call must create it "
    "(schedule_task, or start_watcher for a watcher script). Do not polish "
    "scripts or documents first. Then write the final answer: say what runs "
    "when, what you found and what is missing."
)
#: Tools that create an automation. A successful call of one of them
#: settles the request (``_ActiveRun.automation_made``).
AUTOMATION_CREATE_TOOLS = frozenset({"schedule_task", "start_watcher", "watch_url", "watch_mail"})
#: The last step has no tools: the model must write the answer.
LAST_STEP_NOTE = (
    "[runtime] This is the last step of this task. You cannot call tools any "
    "more. Write the final answer now: what you found, what you sent, what is "
    "missing and why."
)
#: Appended when a limit stopped the run before the model answered, so the
#: user never gets an empty result or an "I will now ..." line only.
LIMIT_STOP_NOTE = (
    "The task stopped at its limit ({reason}, {iterations} steps) before it "
    "was done. The text above is what it found until then."
)
#: Reasons that mean "a limit ended the run", not "the work is done".
LIMIT_REASONS = frozenset({"max_iterations", "budget_exhausted", "token_budget_exhausted"})

#: Consecutive identical calls at which the run gets an advisory context row
#: (research item 23, from deepseek-harness ``repeat-tool-reminder``). Advice
#: only: the call still runs. A new task (a new user message) starts at zero.
REPEAT_THRESHOLDS = (3, 5, 8)
REPEAT_ARGS_PREVIEW = 500
REPEAT_GENTLE = (
    "You are repeating the exact same tool call with identical arguments. "
    "Carefully analyze the previous result before calling again: if the task is "
    "not complete, try a different approach or different arguments instead of "
    "repeating the call."
)
REPEAT_DETAILED = (
    "Repeated tool call detected:\n"
    "- tool: {tool}\n"
    "- consecutive_calls: {count}\n"
    "- arguments: {arguments}\n"
    "The repeated calls are not making progress. Do not call this tool with "
    "these exact arguments again. Inspect the latest result and choose a "
    "different action, different arguments, or finish the task if enough "
    "evidence has been gathered."
)

#: Tools whose failure the user must hear about (research H29): they write,
#: send or delete. Class tools of the approval policy (mail, publish, a
#: destructive connector tool) count too; a shell command does not (a
#: non-zero exit is a normal result).
MUTATING_TOOLS = frozenset(
    {
        "write_file",
        "edit_file",
        "apply_patch",
        "send_file_to_user",
        "send_file_to_agent",
        "mail_send",
        "mail_reply",
        "herenow_publish",
    }
)
#: Argument keys that name what a mutating call acts on, in order.
_TARGET_KEYS = ("path", "to", "id", "name")
FAILED_FOOTER_HEAD = "Not done: {n} action(s) in this task failed and did not take effect:"
FAILED_FOOTER_ERROR_CHARS = 160

#: How long a Stop waits for a call that had started to finish on its thread,
#: so its row holds the real result. The executor kills the sandbox process on
#: the same Stop, so a command returns at once; a web call, a publish or an MCP
#: call may still complete, and its side effect must be recorded, not denied.
STOP_SETTLE_S = 10.0

#: The row of a call that started and did not finish inside the settle time.
#: It may have had its effect: the model must check, not repeat it blindly.
STOPPED_TOOL_RESULT = UNKNOWN_OUTCOME_RESULT


#: The retry reason the app sees while a request that was over the context
#: window is compacted and sent again.
CONTEXT_OVERFLOW_REASON = "context too long, compacted"

#: How the calls of one model turn run (research item 25). Only
#: ``concurrency_safe`` tools run side by side (``ToolRegistry.
#: is_concurrency_safe``, at most ``pai.tools.MAX_PARALLEL_TOOLS``); every
#: other call is a barrier (``sequential`` on its tool definition) and runs
#: alone. Results are stored in the order of the calls.
TOOL_PARALLEL_MODE = "parallel_ordered_events"


@dataclass
class _DriveState:
    #: This round's request was over the context window once already and
    #: was compacted and sent again; a second overflow ends the run.
    overflow_retried: bool = False
    iterations: int = 0
    reason: StopReason = StopReason.FINISHED
    final_answer: str | None = None
    last_response: ModelResponse | None = None
    in_request: bool = False
    request_mark: int | None = None
    nudged: bool = False
    #: The wrap-up note went out (``WRAP_UP_NOTE``) / the last step had no tools.
    wrap_noted: bool = False
    last_step: bool = False
    #: A context provider asked for one last step without tools (a goal's
    #: wrap-up after ``update_goal`` complete / blocked).
    final_step: bool = False
    #: Why a turn ended with no answer (``length`` / ``content_filter``).
    stop_note: str | None = None
    #: The model this run talks to (built per run for the HTTP route).
    model: Any = None
    #: The answer text of each model turn of this run, stripped, in order. A
    #: turn with tool calls can write text too (a report before a
    #: ``schedule_task`` call); the final answer keeps all of it, not only the
    #: text of the last turn (bead chuk_chat-6ze4).
    passes: list[str] = field(default_factory=list)


class _AnswerCheckContinue(Exception):
    """Leaves the Pydantic AI run after the answer check refused the draft
    (CHAT-302): the run goes on from the store, with the check's row."""


class _RetryModelCall(Exception):
    """Leaves the Pydantic AI run so the failed model call is asked again
    from the store (:mod:`chuk_agents_runtime.model_retry`). ``paused``: the
    AI service is paused and the run is parked (``upstream_paused``)."""

    def __init__(self, delay: float, reason: str, attempt: int, *, paused: bool = False) -> None:
        super().__init__(reason)
        self.delay = delay
        self.reason = reason
        self.attempt = attempt
        self.paused = paused


@dataclass
class _ActiveRun:
    """Per-run state the history processor and the drivers share."""

    session_key: str
    session_id: int
    round: int = 0
    #: True once the first model request of the run really started: its
    #: history was built (compaction included) and no Stop had landed by
    #: then. Until then the user's prompt is only claimed, not consumed
    #: (research #107): a run that ends before has not answered it.
    step_started: bool = False
    outbound: list[dict] = field(default_factory=list)
    prepare_ms: float = 0.0
    written_calls: set[str] = field(default_factory=set)
    #: Deferred tools this conversation already found, in the order found:
    #: declared outright on every request (bead cowork-g85d, see
    #: :attr:`~chuk_agents_runtime.pai.tools.RegistryToolset.found`).
    found_tools: list[str] = field(default_factory=list)
    #: The memory recall of this run while it runs in the background
    #: (``recall_wait`` set): injected at the first payload build it is ready
    #: for, never after the run.
    recall: "_PendingRecall | None" = None
    #: Milliseconds the run waited for that recall (``recall_wait``).
    recall_waited_ms: float = 0.0
    #: The repeat-call guard (research item 23): the key of the last call
    #: (name + key-sorted JSON arguments) and how many times in a row it came.
    repeat_key: str | None = None
    repeat_count: int = 0
    #: Write / send / delete calls that failed in this run, by (tool, target):
    #: ``(tool, target, error)``. A later success of the same pair clears it.
    failed_actions: dict[tuple[str, str], str] = field(default_factory=dict)
    #: Repeat-guard notes of the current turn. Written only after every tool
    #: row of the turn is stored: a user row between two tool results breaks
    #: the call/result pairing a strict provider requires.
    pending_notes: list[str] = field(default_factory=list)
    #: The user's prompt and whether a person typed it (no ``source``): only
    #: such a run gets the automatic interim message (CHAT-89).
    user_message: str = ""
    interactive: bool = False
    #: When the run started (``time.monotonic``), for the answer check.
    started_mono: float = field(default_factory=time.monotonic)

    #: A person started this run (typed it or pressed Retry) and is waiting.
    attended: bool = False
    #: Set once the run told the user what it is doing (the model's own
    #: ``send_message``, its text before the tools, or the written fallback).
    interim_sent: bool = False
    #: The run loaded the ``automations`` skill (the user asked for a
    #: schedule or a watcher) / an automation was created in this run. Asked
    #: and not made = the wrap-up note says to create it first (CHAT-147).
    automation_asked: bool = False
    automation_made: bool = False


class _PendingRecall:
    """One memory recall on its own thread (bead chuk_chat-4xc5).

    The recall used to block the run before its first model call: the
    Hindsight lookup (one embedding round trip plus the search) hit its 1.5 s
    budget on a plain "hi". Now it starts with the run and the first model call
    goes out without it when it is not back yet; a later round of the same run
    takes it (appended at the tail, so the cached prompt prefix is untouched).
    The thread runs in a copy of the run's context, so its
    ``memory_recall_done`` trace line names the run and says what the lookup
    really cost.
    """

    def __init__(self, provider: Callable[[str], list[dict]], query: str) -> None:
        self.started = time.monotonic()
        self.rows: list[dict] = []
        self.failed: str | None = None
        self.ms: float | None = None
        #: Set once the loop injected or discarded the rows.
        self.consumed = False
        #: Set at the first payload build that looked for the rows.
        self.checked = False
        self._done = threading.Event()
        context = contextvars.copy_context()
        self._thread = threading.Thread(
            target=context.run,
            args=(self._work, provider, query),
            name="memory-recall",
            daemon=True,
        )
        self._thread.start()

    def _work(self, provider: Callable[[str], list[dict]], query: str) -> None:
        try:
            self.rows = list(provider(query) or [])
        except Exception as exc:  # noqa: BLE001 — recall must never break a run
            self.failed = type(exc).__name__
        finally:
            self.ms = (time.monotonic() - self.started) * 1000
            self._done.set()
        tracer = get_tracer()
        if tracer.enabled:
            tracer.emit(
                "memory_recall_done",
                ms=round(self.ms, 3),
                messages=len(self.rows),
                failed=self.failed,
            )

    def done(self) -> bool:
        return self._done.is_set()

    def wait(self, timeout: float) -> bool:
        return self._done.wait(max(0.0, timeout))


def _run_blocking(coro: Coroutine[Any, Any, Any]) -> Any:
    """Run a coroutine to completion from sync code. The executor calls
    ``run()`` on a worker thread with no event loop; a caller that already
    has a running loop in this thread gets a private thread for the run."""
    try:
        asyncio.get_running_loop()
    except RuntimeError:
        return asyncio.run(coro)
    box: dict[str, Any] = {}

    def target() -> None:
        try:
            box["value"] = asyncio.run(coro)
        except BaseException as exc:  # noqa: BLE001 — re-raised on the caller
            box["error"] = exc

    thread = threading.Thread(target=target, name="pai-loop", daemon=True)
    thread.start()
    thread.join()
    if "error" in box:
        raise box["error"]
    return box.get("value")


class AgentLoop:
    """The agent loop: one task per :meth:`run`, driven on Pydantic AI."""

    #: CHAT-302: reads the draft of a web task before it goes out
    #: (:mod:`chuk_agents_runtime.answer_check`). Set by ``build_runtime``.
    answer_check: Any = None

    def __init__(
        self,
        model: Any,
        registry: ToolRegistry,
        store: StateStore,
        *,
        max_iterations: int = 50,
        budget: IterationBudget | None = None,
        token_budget: int | None = None,
        kill_switch: KillSwitch | None = None,
        system_prompt: str | Callable[[], str] | None = None,
        system_prompt_upgrade: Callable[[str], str] | None = None,
        #: Applied to every stored row on the way to the model (the stored
        #: row stays as written): a loaded skill body is brought up to the
        #: SKILL.md on disk (:meth:`SkillLibrary.refresh_row`).
        row_upgrade: Callable[[dict], dict] | None = None,
        context_providers: Sequence[Callable[[], list[dict]]] | None = None,
        context_ladder: ContextLadder | None = None,
        debug_observer: Callable[[dict], None] | None = None,
        tool_event_observer: Callable[[dict], None] | None = None,
        persist_filter: Callable[[dict], dict] | None = None,
        recall_provider: Callable[[str], list[dict]] | None = None,
        recall_wait: float | None = None,
        turn_observer: Callable[[TurnRecord], None] | None = None,
        phase_observer: Callable[[str, str | None], None] | None = None,
        retry_observer: Callable[[dict | None], None] | None = None,
        retry_policy: RetryPolicy | None = None,
        pause_policy: PausePolicy | None = None,
        upstream_probe: Callable[[], bool | None] | None = None,
        upstream_observer: Callable[[str, dict], None] | None = None,
        clock_provider: Callable[[], list[dict]] | None = None,
        task_context_providers: Sequence[Callable[[], list[dict]]] | None = None,
        context_observer: Callable[[dict], None] | None = None,
        user_row_observer: Callable[[int], None] | None = None,
        interim_writer: Callable[[str, Sequence[str]], str | None] | None = None,
        # -- Pydantic AI only -------------------------------------------
        model_settings: ModelSettings | None = None,
        on_delta: Sink | None = None,
        on_reasoning: Sink | None = None,
        approval_policy: ApprovalPolicy | None = None,
        capabilities: Sequence[Any] = (),
        usage_limits: UsageLimits | None = None,
        deferred_mode: str = "hide",
        expose_tools: bool = True,
        model_factory: Callable[[], Model] | None = None,
        model_fallback: Callable[[], Any] | None = None,
        tool_spill: Any = None,
    ) -> None:
        if token_budget is not None and token_budget < 0:
            raise ValueError("token_budget must be >= 0")
        self._model = model
        #: Builds the model for each run (the HTTP model: its client belongs to
        #: one event loop, and each run has its own). ``None``: ``model`` is used.
        self._model_factory = model_factory
        #: Keep the stored reasoning in the history (set per run from the
        #: model, ``reasoning_passback``; CHAT-181).
        self._reasoning_passback = False
        #: Builds the run's :class:`~chuk_agents_runtime.model_fallback.FallbackChain`
        #: (retry, then another model; CHAT-181). ``None``: same model only.
        self._model_fallback = model_fallback
        self._pai_model: Model = (
            model if isinstance(model, Model) else LegacyClientModel(model)
        )
        self._registry = registry
        #: Reads a picture of the current task for a vision-capable model
        #: (docs/WIRE_CONTRACT.md, "Attachments to Agents"); ``None`` = the
        #: pictures stay paths in the prompt.
        self.image_loader = None
        self._store = store
        self._max_iterations = max_iterations
        self._budget = budget or IterationBudget(max_iterations)
        self._token_budget = token_budget
        self._tokens_spent = 0
        #: Prompt tokens of the newest model request: what the context holds.
        self._context_tokens = 0
        #: Messages the stored summary covered when this run started.
        self._summary_at_start = 0
        #: True once any model request of this loop got an answer back (a
        #: first stream event or a finished response). A failure after that
        #: was billed: the automation guard must not re-run it as transient.
        self._model_answered = False
        self._kill = kill_switch or KillSwitch()
        self._system_prompt = system_prompt
        self._system_prompt_upgrade = system_prompt_upgrade
        self._row_upgrade = row_upgrade
        self._context_providers = list(context_providers or [])
        self._ladder = context_ladder
        self._debug_observer = debug_observer
        self._tool_event_observer = tool_event_observer
        self._persist_filter = persist_filter
        #: Oversized tool results go to a file, the row keeps head + tail
        #: (research item 9, ``tool_spill.ToolSpill``). ``None`` = stored whole.
        self._tool_spill = tool_spill
        self._recall_provider = recall_provider
        #: ``None``: the recall runs before the first round and the run waits
        #: for it (the provider bounds itself). A number: the recall runs in
        #: the background and the first payload build waits at most this many
        #: seconds (from the run's start) for it; a later round takes it when
        #: it is late (bead chuk_chat-4xc5).
        self._recall_wait = None if recall_wait is None else max(0.0, float(recall_wait))
        #: The ``[clock]`` row of each task (bead chuk_chat-gaep,
        #: :mod:`chuk_agents_runtime.clock`): made when the task starts and
        #: appended after its prompt. ``None``: no clock row.
        self._clock_provider = clock_provider
        #: Rows appended once per task, right after its prompt and clock (the
        #: plan-mode rules, docs/WIRE_CONTRACT.md "Plan mode"). Rows, not the
        #: system prompt: the cached prefix stays the same bytes.
        self._task_context_providers = list(task_context_providers or [])
        #: Told about every typed context row as it is stored, so the app can
        #: draw its chip live (docs/WIRE_CONTRACT.md, "Typed source on
        #: synthetic rows"). ``None``: not wired.
        self._context_observer = context_observer
        #: Told the row id (``mid``) of each task's prompt row right after it
        #: is stored, so the app can name a live-sent message for "Fork from
        #: here" (docs/WIRE_CONTRACT.md, "Checkpoints, rewind and fork",
        #: ``user_saved``). ``None``: not wired.
        self._user_row_observer = user_row_observer
        self._interim_writer = interim_writer
        self._turn_observer = turn_observer
        #: Told what the run does right now (docs/WIRE_CONTRACT.md,
        #: ``heartbeat.phase``): ``preparing``, ``model`` or ``tool`` + name.
        self._phase_observer = phase_observer
        #: Told when a failed model call waits for its next attempt (a dict:
        #: ``attempt``, ``delay``, ``reason``, ``gives_up_in``) and ``None``
        #: when the attempt starts (docs/WIRE_CONTRACT.md, ``heartbeat.retry``).
        self._retry_observer = retry_observer
        self._retry_policy = retry_policy or RetryPolicy.from_env()
        #: How a run waits while the AI service is paused (``upstream_paused``,
        #: :class:`~chuk_agents_runtime.model_retry.PausePolicy`).
        self._pause_policy = pause_policy or PausePolicy.from_env()
        #: Asks the API whether the paused service is back, so a parked run
        #: goes on before its ladder wait ends (``upstream_status``). ``None``:
        #: the ladder alone.
        self._upstream_probe = upstream_probe
        #: Told ``("paused", info)`` when a run parks on a paused upstream and
        #: ``("resumed", info)`` when a model call of a parked run answered.
        self._upstream_observer = upstream_observer
        self._model_settings = model_settings
        self._on_delta = on_delta
        self._on_reasoning = on_reasoning
        self._usage_limits = usage_limits
        self._policy = approval_policy or ApprovalPolicy()
        self._policy.kill = self._kill
        self._toolset = RegistryToolset(
            registry,
            kill=self._kill,
            requires_approval=self._policy.requires_approval,
            hold_policy=self._policy.hold,
            deferred_mode=deferred_mode,
            enabled=expose_tools,
            on_tool_start=(
                (lambda name: self._phase(PHASE_TOOL, name))
                if phase_observer is not None
                else None
            ),
            found=self._found_now,
        )
        self._policy.toolset = self._toolset
        #: The toolset's own ``enabled``, kept while the last step of a run
        #: offers no tools (:meth:`_wrap_up`).
        self._tools_enabled = self._toolset.enabled
        self._extra_capabilities = list(capabilities)
        self._active: _ActiveRun | None = None
        self._agent = self._build_agent()

    # -- the facade build_runtime, the executor and the subagents use ------

    @property
    def budget(self) -> IterationBudget:
        return self._budget

    @property
    def last_step_started(self) -> bool:
        """Whether the last :meth:`run` reached its first model step. Read by
        the executor when the run raised: a failure before the step leaves the
        prompt unanswered in the thread (research #107)."""
        return bool(getattr(self, "_last_step_started", True))

    @property
    def last_request_mid(self) -> int:
        """The id of the newest stored row the last model request of the
        last :meth:`run` held (0: no request). The executor reads it when a
        run ends: a message steered into the run with a higher row id came
        too late for any request, so it gets a run of its own."""
        return int(getattr(self, "_last_request_mid", 0) or 0)

    @property
    def tokens_spent(self) -> int:
        return self._tokens_spent

    @property
    def model_answered(self) -> bool:
        """Whether a model request already answered (and so was billed)."""
        return self._model_answered or self._tokens_spent > 0

    @property
    def token_budget(self) -> int | None:
        return self._token_budget

    @property
    def kill_switch(self) -> KillSwitch:
        return self._kill

    @property
    def registry(self) -> ToolRegistry:
        return self._registry

    @property
    def store(self) -> StateStore:
        return self._store

    @property
    def context_ladder(self) -> ContextLadder | None:
        return self._ladder

    @property
    def agent(self) -> Agent:
        """The Pydantic AI agent (for tests and instrumentation)."""
        return self._agent

    @property
    def pai_model(self) -> Model:
        return self._pai_model

    # -- construction ----------------------------------------------------

    def _build_agent(self) -> Agent:
        capabilities: list[Any] = [ProcessHistory(self._process_history)]
        capabilities.append(HandleDeferredToolCalls(handler=self._policy.handler))
        # Relevance-only ranking: the default one hides a found tool behind
        # weaker unfound matches (tool_search.relevance_search, CHAT-40).
        capabilities.append(ToolSearch(strategy=relevance_search))
        capabilities.extend(self._extra_capabilities)
        return Agent(
            self._pai_model,
            output_type=[str, DeferredToolRequests],
            toolsets=[self._toolset],
            capabilities=capabilities,
            retries={"tools": TOOL_RETRIES, "output": 1},
            model_settings=self._model_settings,
        )

    # -- the one write path ----------------------------------------------

    def _append(self, session_id: int, role: str, content: dict) -> int:
        """Every row goes through ``persist_filter`` (the secret scrubber)
        first. A filter that raises keeps the shape and drops the text."""
        if self._persist_filter is not None:
            try:
                content = self._persist_filter(content)
            except Exception:  # noqa: BLE001
                content = {
                    k: (v if k in ("role", "tool_call_id", "name", "source") else None)
                    for k, v in content.items()
                }
        if role == "tool" and self._tool_spill is not None:
            try:
                content = self._spill_row(session_id, content)
            except Exception:  # noqa: BLE001 — a failed spill stores the row whole
                logger.warning("tool spill failed", exc_info=True)
        if role not in ("user", "assistant", "tool", "system"):
            content = tag_row(role, content)
        mid = self._store.append_message(session_id, role, content)
        if (
            self._context_observer is not None
            and role not in ("user", "assistant", "tool", "system")
            and content.get("source") in REPLAYED_CONTEXT_SOURCES
        ):
            try:
                self._context_observer(
                    {
                        "type": "context",
                        "source": content["source"],
                        "text": content.get("content") if isinstance(content.get("content"), str) else "",
                        "mid": mid,
                    }
                )
            except Exception:  # noqa: BLE001 — a UI sink never fails a run
                pass
        return mid

    # -- what the model sees ---------------------------------------------

    def _spill_row(self, session_id: int, row: dict) -> dict:
        """A ``tool`` row with an oversized result cut to head + tail and the
        full text in the session's spill file (after the secret scrubber)."""
        result = row.get("content")
        spilled = self._tool_spill.spill(str(row.get("name") or ""), result, session_id)
        if spilled is result:
            return row
        return {**row, "content": spilled}

    def _stored_rows(self, session_id: int) -> list[dict]:
        return [m.content for m in self._store.get_conversation(session_id)]

    def _outbound_messages(self, session_id: int) -> list[dict]:
        """Stored history -> system prompt upgrade -> context ladder. The same
        pipeline as the native loop, so the model sees the same payload."""
        tracer = get_tracer()
        read_started = time.monotonic()
        messages, timestamps, turn_start = self._ladder_input(session_id)
        if tracer.enabled:
            tracer.emit(
                "history_loaded",
                messages=len(messages),
                ms=round((time.monotonic() - read_started) * 1000, 3),
            )
        active = self._active
        if active is not None and active.session_id == session_id:
            active.found_tools = self._found_tools(messages, timestamps)
        if self._ladder is None:
            return messages
        return self._ladder.prepare(
            messages, session_id=session_id, timestamps=timestamps, turn_start=turn_start
        )

    def _found_now(self) -> Sequence[str]:
        active = self._active
        return active.found_tools if active is not None else ()

    def _found_tools(self, messages: list[dict], timestamps: list[float]) -> list[str]:
        """The deferred tools the stored conversation found (bead cowork-g85d),
        counted from the idle cut on: the context ladder drops the tool traffic
        before a long pause (the provider cache is cold by then anyway), so the
        declared set starts afresh at the same row the ladder does. Read from
        the stored rows, not from the ladder's output, so a summary that folds
        the search away does not take the tool off the request again."""
        deferred = self._registry.deferred_names()
        if not deferred:
            return []
        # Without a ladder nothing is dropped: the whole history is sent.
        config = getattr(self._ladder, "config", None)
        gap = float(getattr(config, "idle_drop_seconds", 0) or 0)
        cut = idle_cut(messages, timestamps, gap) if gap > 0 else 0
        return found_tools(messages[cut:], deferred=deferred, order=self._registry.names())

    def _ladder_input(self, session_id: int) -> tuple[list[dict], list[float], int]:
        """The stored rows with the system prompt upgrade applied, their
        ``created_at`` (the idle rule reads the pauses between them) and the
        index of the current task's prompt (the newest ``user`` row; recall
        and nudge rows have their own roles), before which the ladder drops
        the injected rows of earlier tasks."""
        rows = self._store.get_conversation(session_id)
        # The newest row this history holds: a steered row (see
        # ``sources.STEERED_KEY``) at or below it reaches this request.
        self._ladder_read_mid = rows[-1].id if rows else 0
        # A steered row is no new task: it was written into a running one.
        turn_start = next(
            (
                i
                for i in range(len(rows) - 1, -1, -1)
                if rows[i].role == "user" and not is_steered(rows[i].content)
            ),
            0,
        )
        messages = [m.content for m in rows]
        if self._system_prompt_upgrade is not None:
            messages = [
                {**message, "content": self._system_prompt_upgrade(message["content"])}
                if message.get("role") == "system"
                and isinstance(message.get("content"), str)
                else message
                for message in messages
            ]
        if self._row_upgrade is not None:
            messages = [self._row_upgrade(message) for message in messages]
        return messages, [m.created_at for m in rows], turn_start

    def _summarized_upto(self, session_id: int) -> int:
        """How many messages the stored summary of the session covers."""
        store = getattr(self._ladder, "summary_store", None)
        if store is None:
            return 0
        try:
            row = store.load_context_summary(session_id)
        except Exception:  # noqa: BLE001 — a display value, never a failed run
            return 0
        if not isinstance(row, dict):
            return 0
        try:
            return max(0, int(row.get("summarized_upto") or 0))
        except (TypeError, ValueError):
            return 0

    def _context_report(self, session_id: int) -> dict | None:
        """Tokens, window and ``compacted`` for :class:`RunTimings`. ``None``
        when no model request reported usage."""
        ladder = self._ladder
        tokens = self._context_tokens
        if tokens <= 0 and ladder is not None:
            tokens = int(getattr(ladder.last_stats, "tokens_after", 0) or 0)
        covered = self._summarized_upto(session_id)
        before = min(self._summary_at_start, _SUMMARY_SEEN.get(session_id, covered))
        _SUMMARY_SEEN[session_id] = covered
        if tokens <= 0:
            return None
        report: dict = {"tokens": tokens, "compacted": covered > before}
        window = getattr(getattr(ladder, "config", None), "context_length", None)
        if isinstance(window, int) and window > 0:
            report["window"] = window
        return report

    def _plan_compaction(self, session_id: int) -> None:
        """After the run (cowork-z9mo): let the ladder start the next turn's
        summary in the background now, so that turn does not wait for it.
        Costs a history read and a tier-1 pass; never blocks on a model."""
        ladder = self._ladder
        plan = getattr(ladder, "plan_ahead", None)
        if not callable(plan):
            return
        started = time.monotonic()
        try:
            messages, _, _ = self._ladder_input(session_id)
            started_job = bool(plan(messages, session_id=session_id))
        except Exception:  # noqa: BLE001 — planning must never fail a finished run
            logger.warning("compaction planning failed", exc_info=True)
            return
        tracer = get_tracer()
        if tracer.enabled:
            tracer.emit(
                "compaction_planned",
                started=started_job,
                ms=round((time.monotonic() - started) * 1000, 3),
            )

    def _process_history(self, messages: list[ModelMessage]) -> list[ModelMessage]:
        """The ``ProcessHistory`` hook: ignore Pydantic AI's in-run list and
        send what the store holds. Runs on a worker thread (it is sync)."""
        active = self._active
        if active is None:  # pragma: no cover — only called inside a run
            return messages
        round_started = getattr(self, "_round_started", None)
        tracer = get_tracer()
        if tracer.enabled and round_started is not None:
            # Round start -> this hook: Pydantic AI's request setup (tool list)
            # and the wait for a worker thread. Live hosts lost 0.7-2 s per
            # round here (2026-12-07) while the history read took 3 ms.
            tracer.emit("history_hook", wait_ms=round((time.monotonic() - round_started) * 1000, 3))
        self._phase(PHASE_PREPARING)
        if active.recall is not None and not active.recall.consumed:
            self._take_recall(active)
        started = time.monotonic()
        outbound = self._outbound_messages(active.session_id)
        elapsed = time.monotonic() - started
        # The history is built; what follows in this node is the request. A
        # Stop that landed while it was built (a long compaction) means the
        # step never starts: the request is cancelled before it is sent.
        if self._kill.interrupted():
            # Research #107: do not send it. The run ends as interrupted and
            # the prompt stays, unanswered, for the next run.
            raise RunCancelled("stopped before the first model step")
        active.step_started = True
        # Steering (executor): every row up to here is in a model request.
        self._last_request_mid = int(getattr(self, "_ladder_read_mid", 0) or 0)
        self._phase(PHASE_MODEL)
        active.outbound = outbound
        active.prepare_ms = elapsed * 1000
        tracer = get_tracer()
        if tracer.enabled:
            self._trace_prepare(tracer, outbound, elapsed)
        converted = rows_to_messages(
            outbound,
            deferred=self._registry.deferred_names(),
            image_loader=self.image_loader,
            # DeepSeek in a tool loop needs the reasoning of its earlier
            # turns back (CHAT-181, ``pai.model.needs_reasoning_passback``).
            include_reasoning=self._reasoning_passback,
        )
        if not converted or not hasattr(converted[-1], "parts") or converted[-1].kind != "request":
            # Pydantic AI needs the history to end in a request. The store
            # always ends in the user row or tool results by the time a model
            # request is made; this only guards a malformed old session.
            return messages
        return converted

    # -- running ---------------------------------------------------------

    def run(
        self,
        session_key: str,
        user_message: str,
        *,
        regenerate: bool = False,
        source: str | None = None,
        row_extra: dict | None = None,
    ) -> LoopResult:
        """Run one task to completion. See the module docstring for the rules."""
        store = self._store
        tracer = get_tracer()
        run_started = time.monotonic()
        timings = RunTimings()
        if tracer.enabled:
            set_round(0)
            tracer.emit(
                "task_received",
                prompt_chars=len(user_message or ""),
                regenerate=bool(regenerate),
                max_iterations=self._max_iterations,
                text=tracer.text(user_message),
                loop="pydantic_ai",
            )
        session_id = store.route(session_key)
        self._context_tokens = 0
        self._last_request_mid = 0
        self._summary_at_start = self._summarized_upto(session_id)
        if regenerate:
            store.drop_last_user_turn(session_id)
        conversation = store.get_conversation(session_id)
        if self._system_prompt and not any(
            m.content.get("role") == "system" for m in conversation
        ):
            prompt = self._system_prompt
            resolved = prompt() if callable(prompt) else prompt
            if resolved:
                self._append(session_id, "system", {"role": "system", "content": resolved})
        # A prompt nobody typed carries its ``source`` (a goal round, a fired
        # schedule, a job wake, a mail); ``row_extra`` adds other typed fields
        # (``answer_to_pending_question``). Neither reaches the model.
        user_row: dict = {"role": "user", "content": user_message}
        if valid_source(source):
            user_row["source"] = source
        for key, value in (row_extra or {}).items():
            if key not in ("role", "content") and value is not None:
                user_row[key] = value
        user_mid = self._append(session_id, "user", user_row)
        if self._user_row_observer is not None:
            try:
                self._user_row_observer(user_mid)
            except Exception:  # noqa: BLE001 — a UI sink never fails a run
                pass
        self._append_clock(session_id)
        self._append_task_context(session_id)
        pending_recall: _PendingRecall | None = None
        if self._recall_provider is not None and self._recall_wait is not None:
            pending_recall = self._start_recall(user_message)
        else:
            timings.recall_ms = self._inject_recall(session_id, user_message)

        active = _ActiveRun(session_key=session_key, session_id=session_id)
        if self._tool_spill is not None:
            # ``read_tool_result`` reads this session's spill files only.
            self._tool_spill.bind(session_id)
        active.recall = pending_recall
        active.user_message = user_message or ""
        active.interactive = not valid_source(source) and not regenerate
        active.attended = not valid_source(source)
        if getattr(self, "answer_check", None) is not None:
            self.answer_check.reset()
            # Extra steps a refused draft got are for that run only.
            base = getattr(self, "_base_max_iterations", None)
            if base is None:
                self._base_max_iterations = self._max_iterations
            else:
                self._max_iterations = base
        # The first request's tools are built before its history (Pydantic AI
        # prepares the tools first), so the found set is read once here.
        if self._registry.deferred_names():
            rows = store.get_conversation(session_id)
            active.found_tools = self._found_tools(
                [m.content for m in rows], [m.created_at for m in rows]
            )
        self._active = active
        tools_used: list[str] = []
        try:
            reason, final_answer, iterations, note = _run_blocking(
                self._drive(active, timings, tools_used)
            )
            footer = self._failed_footer(active, final_answer)
            if footer:
                final_answer = f"{final_answer.rstrip()}\n\n{footer}"
                if self._on_delta is not None:
                    try:
                        self._on_delta(f"\n\n{footer}")
                    except Exception:  # noqa: BLE001 — a UI sink never fails a run
                        pass
        finally:
            self._active = None
            self._last_step_started = active.step_started
            if pending_recall is not None:
                # Late: the rows belong to this prompt and this run is over.
                # The lookup still warmed the store for the next one.
                pending_recall.consumed = True
                timings.recall_ms = active.recall_waited_ms

        context = self._context_report(session_id)
        if context is not None:
            timings.context_tokens = int(context["tokens"])
            timings.context_window = int(context.get("window") or 0)
            timings.compacted = 1 if context["compacted"] else 0
        outcome = LoopResult(
            reason=reason,
            final_answer=final_answer,
            iterations=iterations,
            session_id=session_id,
            tokens_spent=self._tokens_spent,
            timings=timings,
            note=note,
            step_started=active.step_started,
        )
        if tracer.enabled:
            tracer.emit(
                "run_finished",
                note=note,
                reason=reason.value,
                iterations=iterations,
                tokens_spent=self._tokens_spent,
                total_ms=round((time.monotonic() - run_started) * 1000, 3),
                tools=len(tools_used),
                **timings.as_row(),
            )
        self._store_approval_audit(session_id)
        self._observe_turn(session_key, user_message, outcome, tools_used)
        self._plan_compaction(session_id)
        return outcome

    def _store_approval_audit(self, session_id: int) -> None:
        """CHAT-180: the run's approval decisions as one ``approval_audit``
        event row after the answer (a collapsed line each, e.g. "allowed
        once by the user"). Also resets the run's intent check. Never raises."""
        try:
            entries = self._policy.end_run()
            if entries:
                self._store.append_event(
                    session_id, {"type": "approval_audit", "entries": entries}
                )
        except Exception:  # noqa: BLE001 — the audit never fails a run
            pass

    def _pre_round_stop(self, iterations: int) -> StopReason | None:
        if self._kill.interrupted():
            return StopReason.INTERRUPTED
        if self._kill.estop_engaged():
            return StopReason.ESTOP
        if iterations >= self._max_iterations:
            return StopReason.MAX_ITERATIONS
        if self._budget.exhausted():
            return StopReason.BUDGET_EXHAUSTED
        if self._token_budget is not None and self._tokens_spent >= self._token_budget:
            return StopReason.TOKEN_BUDGET_EXHAUSTED
        return None

    async def _drive(
        self, active: _ActiveRun, timings: RunTimings, tools_used: list[str]
    ) -> tuple[StopReason, str | None, int, str | None]:
        """Drive ``Agent.iter()`` one node at a time and apply the loop's
        rules between the nodes."""
        # A stop before the first round: no model call at all.
        early = self._pre_round_stop(0)
        if early is not None:
            return early, None, 0, None

        token = CancellationToken()
        self._kill.on_interrupt(token.cancel)
        history = rows_to_messages(
            self._stored_rows(active.session_id),
            deferred=self._registry.deferred_names(),
            image_loader=self.image_loader,
        )
        state = _DriveState()
        # One sink for the whole run: it puts a paragraph break between the
        # text of two turns (bead chuk_chat-qcdt).
        joiner = PassJoiner(self._on_delta) if self._on_delta is not None else None
        tracer = get_tracer()
        # A model built for this run (the HTTP model: its client is bound to
        # this run's event loop) is closed when the run ends.
        run_model = self._model_factory() if self._model_factory is not None else self._pai_model
        state.model = run_model
        self._reasoning_passback = bool(getattr(run_model, "reasoning_passback", False))
        fallback = self._model_fallback() if self._model_fallback is not None else None
        #: Run-level settings of a fallback model (no provider pin of the
        #: first model); ``None`` while the run is on its own model.
        run_settings: Any = None
        streaming = not is_legacy(run_model)
        request_log = getattr(run_model, "request_log", None)

        tracker = RetryTracker(
            attended_policy(self._retry_policy, active.attended),
            pause_policy=self._pause_policy,
        )
        try:
            while True:
                try:
                    if state.iterations:
                        # A retry: the store holds every finished turn and
                        # tool result; the request is rebuilt from it.
                        history = rows_to_messages(
                            self._stored_rows(active.session_id),
                            deferred=self._registry.deferred_names(),
                            image_loader=self.image_loader,
                        )
                    with ToolManager.parallel_execution_mode(TOOL_PARALLEL_MODE):
                        async with self._agent.iter(
                            None,
                            model=run_model,
                            message_history=history,
                            model_settings=run_settings,
                            cancellation_token=token,
                            usage_limits=self._usage_limits or UsageLimits(request_limit=None),
                        ) as run:
                            node: Any = run.next_node
                            while not Agent.is_end_node(node):
                                if Agent.is_model_request_node(node):
                                    stop = self._pre_round_stop(state.iterations)
                                    if stop is not None:
                                        state.reason = stop
                                        break
                                    self._wrap_up(active, state)
                                    state.iterations += 1
                                    active.round = state.iterations
                                    self._budget.consume()
                                    if tracer.enabled:
                                        set_round(state.iterations)
                                        tracer.emit("round_start", iteration=state.iterations)
                                    self._round_started = time.monotonic()
                                    model_started = time.monotonic()
                                    if joiner is not None:
                                        joiner.new_pass()
                                    mapper = StreamMapper(joiner, self._on_reasoning)
                                    state.request_mark = self._legacy_mark(run_model)
                                    state.in_request = True
                                    if request_log is not None:
                                        request_log.reset()
                                    try:
                                        if streaming:
                                            await self._stream_request(node, run, mapper)
                                        node = await run.next(node)
                                        if _empty_stream(_last_response(run)):
                                            raise EmptyModelResponse()
                                        self._model_answered = True
                                    except (RunCancelled, asyncio.CancelledError):
                                        raise
                                    except Exception as exc:
                                        state.in_request = False
                                        timings.model_calls += 1
                                        timings.model_wait_ms += (time.monotonic() - model_started) * 1000
                                        _count_retries(request_log, timings)
                                        if self._kill.interrupted():
                                            state.reason = StopReason.INTERRUPTED
                                            break
                                        if (
                                            not state.overflow_retried
                                            and self._ladder is not None
                                            and is_context_overflow(exc)
                                        ):
                                            # Over the context window (research
                                            # item 18): compact now and ask once
                                            # more, instead of ending the run.
                                            state.overflow_retried = True
                                            self._ladder.force_compact()
                                            state.iterations -= 1
                                            active.round = state.iterations
                                            self._budget.refund()
                                            logger.warning(
                                                "model call over the context window; "
                                                "compacting and asking once more"
                                            )
                                            raise _RetryModelCall(
                                                0.0, CONTEXT_OVERFLOW_REASON, 1
                                            ) from exc
                                        switched = (
                                            fallback.next_model()
                                            if fallback is not None
                                            and fallback.wants_fallback(exc, tracker.attempts)
                                            else None
                                        )
                                        if switched is not None:
                                            # Retry, then another model (CHAT-181,
                                            # ``model_fallback``): the request is
                                            # rebuilt from the store on the new model.
                                            old_model, run_model = run_model, switched[1]
                                            state.model = run_model
                                            run_settings = getattr(run_model, "fallback_settings", None)
                                            request_log = getattr(run_model, "request_log", None)
                                            self._reasoning_passback = bool(
                                                getattr(run_model, "reasoning_passback", False)
                                            )
                                            if old_model is not self._pai_model:
                                                await _close_model(old_model)
                                            tracker.reset()
                                            state.iterations -= 1
                                            active.round = state.iterations
                                            self._budget.refund()
                                            raise _RetryModelCall(
                                                0.0, f"fallback to {switched[0]}", 1
                                            ) from exc
                                        delay = tracker.next_delay(exc)
                                        if delay is not None:
                                            # Only this model call is asked
                                            # again; the step is not counted.
                                            state.iterations -= 1
                                            active.round = state.iterations
                                            self._budget.refund()
                                            attempt = (
                                                tracker.pause_attempts
                                                if tracker.paused
                                                else tracker.attempts
                                            )
                                            logger.warning(
                                                "model call failed (%s); retry %d in %.0f s",
                                                tracker.last_reason,
                                                attempt,
                                                delay,
                                            )
                                            raise _RetryModelCall(
                                                delay,
                                                tracker.last_reason,
                                                attempt,
                                                paused=tracker.paused,
                                            ) from exc
                                        if tracker.gave_up:
                                            raise ModelServiceError(
                                                tracker.give_up_message(),
                                                status=getattr(exc, "status_code", None),
                                            ) from exc
                                        mapped = model_service_error(exc)
                                        if mapped is not None:
                                            raise mapped from exc
                                        raise
                                    state.in_request = False
                                    if tracker.pause_first is not None:
                                        # A parked run got its answer: the
                                        # AI service is back.
                                        self._notify_upstream(
                                            "resumed",
                                            {
                                                "attempts": tracker.pause_attempts,
                                                "paused_for": round(
                                                    tracker.clock() - tracker.pause_first, 1
                                                ),
                                            },
                                        )
                                    tracker.reset()
                                    state.overflow_retried = False
                                    _count_retries(request_log, timings)
                                    elapsed_ms = (time.monotonic() - model_started) * 1000
                                    timings.model_calls += 1
                                    # ``prepare_ms`` (the history rebuild) happened
                                    # inside the request node; keep the buckets apart.
                                    timings.prepare_ms += active.prepare_ms
                                    timings.model_wait_ms += max(0.0, elapsed_ms - active.prepare_ms)
                                    response = _last_response(run)
                                    self._take_turn(active, state, response)
                                    self._account(response, timings, active, elapsed_ms, mapper)
                                    if self._kill.interrupted():
                                        state.reason = StopReason.INTERRUPTED
                                        break
                                    continue

                                if Agent.is_call_tools_node(node):
                                    response = node.model_response
                                    calls = _calls(response)
                                    if not calls:
                                        if _no_output(response):
                                            if response.finish_reason in ("length", "content_filter"):
                                                # The provider cut the turn off (output
                                                # limit, or its filter). No retry: the
                                                # same request would end the same way.
                                                _log_cut_off(response.finish_reason)
                                                state.stop_note = response.finish_reason
                                                state.reason = StopReason.FINISHED
                                                break
                                            if not state.nudged and not self._kill.interrupted():
                                                # A turn with neither text nor a call (a
                                                # thinking-only reply) would end the run
                                                # with no answer. Ask once more. The nudge
                                                # row is written only when the retry
                                                # really follows; it is a context row,
                                                # never replayed.
                                                state.nudged = True
                                                after = await run.next(node)
                                                if Agent.is_model_request_node(after):
                                                    self._append(
                                                        active.session_id,
                                                        "context",
                                                        {"role": "user", "content": EMPTY_REPLY_NUDGE},
                                                    )
                                                    node = after
                                                    continue
                                            state.reason = StopReason.FINISHED
                                            break
                                        # This turn's text is the last pass (taken
                                        # above); the text of the earlier passes stays.
                                        draft = _join_passes(state.passes)
                                        if await self._answer_check_refuses(active, draft, tools_used, state):
                                            # The user did not get the draft: the
                                            # next answer is written from the start.
                                            state.passes = []
                                            raise _AnswerCheckContinue()
                                        state.final_answer = draft
                                        state.reason = StopReason.FINISHED
                                        break
                                    finish_summary = _finish_summary(calls, response)
                                    if finish_summary is None:
                                        self._send_interim(active, state, response, calls)
                                    tool_started = time.monotonic()
                                    try:
                                        async with node.stream(run.ctx) as stream:
                                            async for event in stream:
                                                await self._ask_unsearched(active, calls, event)
                                                self._on_tool_event_part(active, calls, event, tools_used)
                                    finally:
                                        timings.tool_ms += (time.monotonic() - tool_started) * 1000
                                    self._close_calls(active, calls, tools_used)
                                    if self._kill.interrupted():
                                        state.reason = StopReason.INTERRUPTED
                                        break
                                    if finish_summary is not None:
                                        draft = _finish_answer(
                                            state.passes, response, finish_summary
                                        )
                                        if await self._answer_check_refuses(active, draft, tools_used, state):
                                            state.passes = []
                                            raise _AnswerCheckContinue()
                                        state.final_answer = draft
                                        state.reason = StopReason.FINISHED
                                        break
                                    if self._drain_context(active.session_id):
                                        state.final_step = True
                                    node = await run.next(node)
                                    continue

                                # UserPromptNode (and any node we do not inspect).
                                node = await run.next(node)
                except _AnswerCheckContinue:
                    continue
                except _RetryModelCall as retry:
                    if await self._wait_retry(retry, tracker):
                        continue
                    state.reason = StopReason.INTERRUPTED
                break
        except RunCancelled as exc:
            state.reason = StopReason.INTERRUPTED
            self._keep_stopped_turn(active, state, exc.all_messages())
        except asyncio.CancelledError:
            if not self._kill.interrupted():
                raise
            state.reason = StopReason.INTERRUPTED
            self._keep_stopped_turn(active, state, ())
        except (UnexpectedModelBehavior, ContentFilterError) as exc:
            # Pydantic AI gave up on a turn it could not use (an output limit
            # hit inside the thinking, a filtered reply). The old loop ended
            # such a run as finished with no answer; so does this one.
            _log_cut_off(type(exc).__name__)
            state.stop_note = type(exc).__name__
            state.reason = StopReason.FINISHED
            state.final_answer = None
        finally:
            if state.last_step:
                self._toolset.enabled = self._tools_enabled
            if state.last_response is not None:
                await self._settle_inflight()
                self._close_calls(active, _calls(state.last_response), tools_used)
            if self._model_factory is not None or run_model is not self._pai_model:
                await _close_model(run_model)
        if state.reason.value in LIMIT_REASONS and not state.final_answer:
            state.final_answer = _limit_answer(state.passes, state.reason, state.iterations)
        return state.reason, state.final_answer, state.iterations, state.stop_note

    async def _wait_retry(self, retry: _RetryModelCall, tracker: RetryTracker) -> bool:
        """Wait before the next attempt of a failed model call and tell the
        app. False when a Stop (or the e-stop) came during the wait.

        A parked run (``retry.paused``, the AI service is paused) says so in
        the info (``paused``, ``retry_at``) and asks the upstream status now
        and then, so it goes on soon after the service is back."""
        if retry.paused:
            gives_up_in = tracker.pause_left()
        else:
            window = tracker.policy.window
            spent = 0.0 if tracker.first_failure is None else tracker.clock() - tracker.first_failure
            gives_up_in = max(0.0, window - spent)
        info: dict[str, Any] = {
            "attempt": retry.attempt,
            "delay": round(retry.delay, 1),
            "reason": retry.reason,
            "gives_up_in": round(gives_up_in, 1),
        }
        if retry.paused:
            info["paused"] = True
            info["retry_at"] = _iso_utc(time.time() + retry.delay)
            if retry.attempt == 1:
                self._notify_upstream("paused", dict(info))
        if self._retry_observer is None:
            self._phase(PHASE_RETRYING)
        self._notify_retry(info)
        tracer = get_tracer()
        if tracer.enabled:
            tracer.emit("retry", reason=retry.reason, attempt=retry.attempt + 1, delay=retry.delay)
        try:
            interrupted = await self._sleep_retry(retry.delay, probe=retry.paused)
        finally:
            self._notify_retry(None)
        if interrupted or self._kill.interrupted() or self._kill.estop_engaged():
            return False
        return True

    async def _sleep_retry(self, delay: float, *, probe: bool) -> bool:
        """Wait ``delay`` seconds; True when a Stop came. With ``probe`` (a
        parked run) the upstream status is asked every
        :data:`~chuk_agents_runtime.upstream_status.PROBE_INTERVAL_S`; when it
        says the service is back, the wait ends early."""
        if not probe or self._upstream_probe is None:
            return await asyncio.to_thread(self._kill.wait_interrupted, delay)
        deadline = time.monotonic() + max(0.0, delay)
        while True:
            left = deadline - time.monotonic()
            if left <= 0:
                return False
            if await asyncio.to_thread(self._kill.wait_interrupted, min(left, PROBE_INTERVAL_S)):
                return True
            if deadline - time.monotonic() <= 0:
                return False
            if await asyncio.to_thread(self._probe_upstream) is True:
                logger.info("the AI service is back; the parked run goes on")
                return False

    def _probe_upstream(self) -> bool | None:
        probe = self._upstream_probe
        if probe is None:
            return None
        try:
            return probe()
        except Exception:  # noqa: BLE001 — a probe never breaks a wait
            return None

    def _notify_upstream(self, state: str, info: dict) -> None:
        observer = self._upstream_observer
        if observer is None:
            return
        try:
            observer(state, {"reason": UPSTREAM_PAUSED, **info})
        except Exception:  # noqa: BLE001 — a notice must not abort a run
            pass

    def _notify_retry(self, info: dict | None) -> None:
        observer = self._retry_observer
        if observer is None:
            return
        try:
            observer(info)
        except Exception:  # noqa: BLE001 — a UI sink error must not abort a run
            pass

    def _steps_left(self, state: _DriveState) -> int:
        """Model steps this run may still take, this one included."""
        return max(0, min(self._max_iterations - state.iterations, self._budget.remaining))

    def _wrap_up(self, active: _ActiveRun, state: _DriveState) -> None:
        """Before a model step: near the limit, tell the model to finish; on
        the last step, take the tools away, so the run ends with an answer and
        not with a half-done search (live test 2026-10-09)."""
        left = self._steps_left(state)
        limit = min(self._max_iterations, self._budget.initial)
        token_near = (
            self._token_budget is not None
            and self._token_budget > 0
            and self._tokens_spent >= WRAP_UP_SHARE * self._token_budget
        )
        steps_near = limit >= 5 and state.iterations >= int(WRAP_UP_SHARE * limit)
        if not state.wrap_noted and (steps_near or token_near) and left > 1:
            state.wrap_noted = True
            note = (
                WRAP_UP_AUTOMATION_NOTE
                if active.automation_asked and not active.automation_made
                else WRAP_UP_NOTE
            )
            self._append(
                active.session_id,
                "context",
                {"role": "user", "content": note.format(left=left)},
            )
        if state.final_step and not state.last_step:
            # A provider asked for the closing message now (a goal marked
            # complete or blocked): its row is stored, the tools go away.
            state.last_step = True
            self._tools_enabled = self._toolset.enabled
            self._toolset.enabled = False
            return
        if left == 1 and limit >= 3 and not state.last_step:
            state.last_step = True
            self._tools_enabled = self._toolset.enabled
            self._toolset.enabled = False
            self._append(active.session_id, "context", {"role": "user", "content": LAST_STEP_NOTE})

    async def _stream_request(self, node: Any, run: Any, mapper: StreamMapper) -> None:
        """Stream one model request into the sinks. Nothing at all within
        :data:`FIRST_EVENT_TIMEOUT_S` (the route sends keep-alives while an
        upstream stalls, so the socket alone never times out) aborts it."""
        deadline = asyncio.timeout(FIRST_EVENT_TIMEOUT_S)
        try:
            async with deadline:
                async with node.stream(run.ctx) as stream:
                    async for event in stream:
                        if mapper.first_event_ms is None:
                            deadline.reschedule(None)
                        self._model_answered = True
                        mapper.feed(event)
        except TimeoutError as exc:
            raise FirstEventTimeout(FIRST_EVENT_TIMEOUT_S) from exc

    @staticmethod
    def _legacy_mark(model: Any) -> int | None:
        return model.requests if isinstance(model, LegacyClientModel) else None

    def _take_turn(self, active: _ActiveRun, state: _DriveState, response: ModelResponse) -> None:
        """A finished model turn: persist it and reset the per-turn call state
        (call ids are only unique within one turn)."""
        state.last_response = response
        text = _response_text(response)
        if text:
            state.passes.append(text)
        active.written_calls.clear()
        self._toolset.calls.clear()
        self._persist_assistant(active.session_id, response)

    def _keep_stopped_turn(
        self, active: _ActiveRun, state: _DriveState, messages: Sequence[ModelMessage]
    ) -> None:
        """A Stop that landed while the model was answering. The native loop
        kept a turn the model had finished; a streamed turn keeps what was
        streamed (the user saw it). A turn with nothing in it is not stored."""
        if not state.in_request:
            return
        state.in_request = False
        response: ModelResponse | None = None
        model = state.model
        if isinstance(model, LegacyClientModel) and model.last_reply is not None:
            number, reply = model.last_reply
            if state.request_mark is not None and number > state.request_mark:
                response = reply
        if response is None and messages:
            last = messages[-1]
            if isinstance(last, ModelResponse) and last is not state.last_response:
                response = last
        if response is None or not response.parts:
            return
        # A call the Stop cut off mid-stream has half its JSON: stored, it
        # would break the session with a strict provider. It never ran.
        response = _drop_broken_calls(response)
        self._tokens_spent += _response_tokens(response)
        if not _calls(response) and not _response_text(response):
            return
        self._take_turn(active, state, response)

    async def _settle_inflight(self, grace: float = STOP_SETTLE_S) -> None:
        """Wait, up to ``grace`` in total, for the calls a Stop abandoned while
        they ran, so their rows hold the real results. A call that had not
        started is closed at once: it will never run."""
        deadline = time.monotonic() + grace
        for record in list(self._toolset.calls.values()):
            if record.result is not UNSET or record.done.is_set():
                continue
            if record.close_unstarted():
                continue
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            await asyncio.to_thread(record.done.wait, remaining)

    # -- per round -------------------------------------------------------

    def _account(
        self,
        response: ModelResponse,
        timings: RunTimings,
        active: _ActiveRun,
        elapsed_ms: float,
        mapper: StreamMapper,
    ) -> None:
        """Usage, budget refund, retry timings and the debug tap for one
        finished model request."""
        details = (response.provider_details or {}).get(LEGACY_DETAILS_KEY) or {}
        raw_usage = details.get("usage") if details else None
        if raw_usage is None and details == {}:
            usage = response.usage
            raw_usage = (
                {
                    "prompt_tokens": usage.input_tokens,
                    "completion_tokens": usage.output_tokens,
                    "total_tokens": usage.input_tokens + usage.output_tokens,
                }
                if (usage.input_tokens or usage.output_tokens)
                else None
            )
            cached = cache_hit_tokens(usage)
            if raw_usage is not None and cached:
                raw_usage["cached_tokens"] = cached
        timings.cached_tokens += cached_tokens_from_usage(raw_usage)
        prompt, completion = _split_tokens(raw_usage)
        if prompt > 0:
            self._context_tokens = prompt
        timings.prompt_tokens += prompt
        timings.completion_tokens += completion
        if timings.first_token_ms is None and timings.model_calls == 1:
            # Text, thinking or a tool call: whatever the provider sent first.
            first = [
                v
                for v in (mapper.first_content_ms, mapper.first_reasoning_ms, mapper.first_event_ms)
                if v is not None
            ]
            if first:
                # The mapper's clock starts before the history processor
                # runs inside the request node; the provider's part is after.
                timings.first_token_ms = max(0.0, min(first) - active.prepare_ms)
        timing = details.get("timing") if details else None
        if isinstance(timing, dict):
            attempts = int(timing.get("attempts") or 1)
            if attempts > 1:
                timings.retries += attempts - 1
                timings.retry_ms += float(timing.get("wasted_ms") or 0.0)
        if self._ladder is not None:
            self._ladder.record_usage(raw_usage)
        self._tokens_spent += total_tokens_from_usage(raw_usage)
        if not details:
            self._trace_model_call(response, elapsed_ms - active.prepare_ms, mapper, raw_usage)
        if details.get("housekeeping"):
            self._budget.refund()
        if self._debug_observer is not None:
            model_timing = timing if isinstance(timing, dict) else mapper.timing()
            self._emit_debug(
                active,
                {
                    "context_prepare_ms": active.prepare_ms,
                    "model_complete_ms": max(0.0, elapsed_ms - active.prepare_ms),
                    "model": model_timing,
                    "usage": raw_usage,
                    "tps": details.get("tps") if details else None,
                },
            )

    def _trace_model_call(
        self,
        response: ModelResponse,
        total_ms: float,
        mapper: StreamMapper,
        usage: dict | None,
    ) -> None:
        """The ``model_call`` and ``usage`` trace lines for a streamed request,
        in the fields ``trace_report`` attributes the turn with (first byte =
        provider wait, the rest = generation)."""
        tracer = get_tracer()
        if not tracer.enabled:
            return
        first = mapper.first_event_ms
        tokens = [v for v in (mapper.first_content_ms, mapper.first_reasoning_ms) if v is not None]
        usage = usage or {}
        tracer.emit(
            "model_call",
            model=response.model_name,
            ok=True,
            first_frame_ms=None if first is None else round(first, 3),
            first_reasoning_ms=None if mapper.first_reasoning_ms is None else round(mapper.first_reasoning_ms, 3),
            first_content_ms=None if mapper.first_content_ms is None else round(mapper.first_content_ms, 3),
            first_token_ms=round(min(tokens), 3) if tokens else None,
            stream_ms=None if first is None else round(max(0.0, total_ms - first), 3),
            total_ms=round(max(0.0, total_ms), 3),
            attempts=1,
            prompt_tokens=usage.get("prompt_tokens"),
            completion_tokens=usage.get("completion_tokens"),
            total_tokens=usage.get("total_tokens"),
            finish_reason=response.finish_reason,
            tool_calls=[c.tool_name for c in _calls(response)] or None,
            # Content: what the model said and thought in this call, clipped.
            text=trace_clip(tracer, _response_text(response)),
            reasoning=trace_clip(
                tracer,
                "".join(p.content for p in response.parts if isinstance(p, ThinkingPart) and p.content)
                or None,
            ),
        )
        if usage:
            tracer.emit(
                "usage",
                prompt_tokens=usage.get("prompt_tokens"),
                completion_tokens=usage.get("completion_tokens"),
                total_tokens=usage.get("total_tokens"),
            )

    def _send_interim(
        self,
        active: _ActiveRun,
        state: "_DriveState",
        response: ModelResponse,
        calls: list[ToolCallPart],
    ) -> None:
        """Tell the user what the run is doing before its first tools run
        (CHAT-89, like Hermes Agent's interim messages).

        The prompt asks the model to call ``send_message`` first, but models
        (DeepSeek) often skip it and the user waits minutes in silence. So the
        loop makes sure of it on the first tool turn of a run a person started:
        the model's own text next to its calls goes out as the message; with no
        text, ``interim_writer`` (the cheap aux model) writes one sentence on a
        side thread while the tools run. Never on an unattended run."""
        if active.interim_sent or not active.interactive:
            return
        registry = self._registry
        if not registry.has("send_message"):
            return
        names = [c.tool_name for c in calls]
        active.interim_sent = True
        if "send_message" in names:
            return
        handler = registry.spec("send_message").handler

        def deliver(text: str | None) -> None:
            text = (text or "").strip()
            if not text:
                return
            try:
                handler(text=text)
            except Exception:  # noqa: BLE001 - an interim message never fails a run
                logger.warning("interim message failed", exc_info=True)

        own = (_response_text(response) or "").strip()
        if own:
            deliver(own)
            # Said once, as its own message: not again in the final answer.
            if state.passes and state.passes[-1].strip() == own:
                state.passes.pop()
            return
        writer = self._interim_writer
        if writer is None:
            return
        prompt = active.user_message

        def write() -> None:
            try:
                deliver(writer(prompt, names))
            except Exception:  # noqa: BLE001
                logger.warning("interim writer failed", exc_info=True)

        threading.Thread(target=write, name="interim-message", daemon=True).start()

    def _persist_assistant(self, session_id: int, response: ModelResponse) -> None:
        self._append(session_id, "assistant", response_to_row(response))

    # -- tools -----------------------------------------------------------

    def _on_tool_event_part(
        self,
        active: _ActiveRun,
        calls: list[ToolCallPart],
        event: Any,
        tools_used: list[str],
    ) -> None:
        part = getattr(event, "part", None)
        if not isinstance(part, (ToolReturnPart, RetryPromptPart)):
            if isinstance(part, ToolCallPart):
                self._trace_tool_start(part)
            return
        if getattr(event, "event_kind", "") not in ("function_tool_result",):
            return
        call = next((c for c in calls if c.tool_call_id == part.tool_call_id), None)
        if call is None:
            return
        self._write_tool_row(active, call, part, tools_used)

    async def _ask_unsearched(
        self, active: _ActiveRun, calls: list[ToolCallPart], event: Any
    ) -> None:
        """Ask for, and run, a call Pydantic AI refused only because the model
        had not searched for its deferred tool, when that tool is behind an
        approval (chuk_chat-3oh6).

        Pydantic AI checks availability before it defers a call for approval,
        so such a call never reached the card. The loop runs an unsearched
        call itself (``_write_tool_row``), but never one behind an approval
        unasked: so it asks here, through the same policy and gate, and on a
        yes runs the call once. The result lands in the toolset's record, which
        ``_write_tool_row`` stores; a no records the declined result the same
        way. One call, one card."""
        part = getattr(event, "part", None)
        if not isinstance(part, RetryPromptPart):
            return
        if getattr(event, "event_kind", "") != "function_tool_result":
            return
        call = next((c for c in calls if c.tool_call_id == part.tool_call_id), None)
        if call is None or call.tool_call_id in active.written_calls:
            return
        name = call.tool_name
        if self._toolset.calls.get(call.tool_call_id) is not None:
            return  # it ran (or was decided) already
        registry = self._registry
        if not (
            registry.has(name)
            and registry.is_deferred(name)
            and registry.available(name)
            and self._policy.requires_approval(name)
        ):
            return
        args = tool_call_args(call)
        approved = await self._policy.ask_for(call.tool_call_id, name, args)
        if not approved:
            return  # no rule: refused as before; a no: its result is recorded
        record = CallRecord(started_at=time.time())
        self._toolset.calls[call.tool_call_id] = record
        if self._kill.interrupted() or not record.begin():
            record.raised = True
            record.result = INTERRUPTED_TOOL_RESULT
            record.completed_at = time.time()
            return
        self._phase(PHASE_TOOL, name)

        def work() -> Any:
            try:
                result = registry.dispatch(
                    name, args if isinstance(args, dict) else {}, call_id=call.tool_call_id
                )
                record.result = result
                return result
            finally:
                record.completed_at = time.time()
                record.done.set()

        await asyncio.to_thread(work)

    def _write_tool_row(
        self,
        active: _ActiveRun,
        call: ToolCallPart,
        part: ToolReturnPart | RetryPromptPart | None,
        tools_used: list[str],
    ) -> None:
        """One ``tool`` row and one ``tool`` event per call, exactly once."""
        call_id = call.tool_call_id
        if call_id in active.written_calls:
            return
        active.written_calls.add(call_id)
        record = self._toolset.calls.get(call_id)
        raised = False
        started_at = record.started_at if record and record.started_at else time.time()
        if record is not None and record.result is not UNSET:
            result = record.result
            raised = record.raised
        elif isinstance(part, RetryPromptPart):
            args = tool_call_args(call)
            if (
                self._registry.has(call.tool_name)
                and self._registry.is_deferred(call.tool_name)
                and not self._policy.requires_approval(call.tool_name)
                and self._registry.available(call.tool_name)
            ):
                # Pydantic AI refuses a deferred tool the model has not
                # searched for. The model named it right, so it runs: the
                # stored row is its real result, and the discovery record
                # ``rows_to_messages`` adds keeps the next call from being
                # refused again. A tool behind an approval is never run here.
                self._phase(PHASE_TOOL, call.tool_name)
                # This fast path can lack a dispatch record. Keep the same
                # live-only metadata (diff, tab request) as a searched call.
                if record is None:
                    record = CallRecord(started_at=started_at)
                result = split_ui(
                    self._registry.dispatch(
                        call.tool_name,
                        args if isinstance(args, dict) else {},
                        call_id=call.tool_call_id,
                    ),
                    record,
                )
            elif self._registry.has(call.tool_name):
                # A real tool Pydantic AI refused this turn (a deferred tool
                # the model has not searched for yet): its reason, as an error.
                result = {"error": part.model_response(), "tool": call.tool_name}
            else:
                # A name no tool answers to: the registry's own envelope (with
                # the browser hint), the same row the native loop stored.
                result = self._registry.dispatch(
                    call.tool_name, args if isinstance(args, dict) else {}
                )
        elif isinstance(part, ToolReturnPart):
            result = part.content
        else:
            result = INTERRUPTED_TOOL_RESULT
            raised = True
        self._append(
            active.session_id,
            "tool",
            {
                "role": "tool",
                "tool_call_id": call_id,
                "name": call.tool_name,
                "content": result,
            },
        )
        completed_at = record.completed_at if record and record.completed_at else time.time()
        tracer = get_tracer()
        if tracer.enabled:
            exit_code = result.get("exit_code") if isinstance(result, dict) else None
            tracer.emit(
                "tool_end",
                tool=call.tool_name,
                call_id=call_id,
                ms=round(max(0.0, completed_at - started_at) * 1000, 3),
                ok=not raised,
                status=tool_status(result, raised=raised),
                exit_code=exit_code if isinstance(exit_code, int) else None,
                timed_out=(result.get("timed_out") or None) if isinstance(result, dict) else None,
                result_chars=len(str(result)),
                # Content (AGENTS_TRACE_CONTENT, scrubbed): the result with its
                # head and tail, every string field clipped on its own.
                result=(
                    trace_data(tracer, result)
                    if isinstance(result, (dict, list))
                    else trace_clip(tracer, None if result is None else str(result))
                ),
            )
        self._emit_tool(
            call,
            result,
            started_at=started_at,
            completed_at=completed_at,
            raised=raised,
            ui=record.ui if record is not None else None,
        )
        self._track_call(active, call, result, raised=raised)
        tools_used.append(call.tool_name)

    def _track_call(
        self, active: _ActiveRun, call: ToolCallPart, result: Any, *, raised: bool
    ) -> None:
        """After one call: the repeat guard and the failed-action ledger.
        Never raises into the run."""
        try:
            args = tool_call_args(call)
            canonical = json.dumps(args, sort_keys=True, ensure_ascii=False, default=str)
            key = f"{call.tool_name}\x00{canonical}"
            if key == active.repeat_key:
                active.repeat_count += 1
            else:
                active.repeat_key = key
                active.repeat_count = 1
            count = active.repeat_count
            if count in REPEAT_THRESHOLDS:
                if count == REPEAT_THRESHOLDS[0]:
                    text = REPEAT_GENTLE
                else:
                    preview = canonical
                    if len(preview) > REPEAT_ARGS_PREVIEW:
                        preview = preview[:REPEAT_ARGS_PREVIEW] + "..."
                    text = REPEAT_DETAILED.format(
                        tool=call.tool_name, count=count, arguments=preview
                    )
                active.pending_notes.append(f"[runtime] {text}")
            if call.tool_name == "skill" and str(args.get("name") or "").strip() == "automations":
                active.automation_asked = True
            elif (
                call.tool_name in AUTOMATION_CREATE_TOOLS
                and not raised
                and isinstance(result, dict)
                and result.get("ok") is True
            ):
                active.automation_made = True
            if self._is_mutating(call.tool_name):
                target = _call_target(args)
                pair = (call.tool_name, target)
                declined = isinstance(result, dict) and result.get("declined") is True
                if not declined and (raised or tool_status(result) == "error"):
                    # A real failure the user must hear about (research H29). A
                    # user decline or a policy deny is a choice, not a silent
                    # failure, so it never lands in the footer.
                    active.failed_actions[pair] = _error_text(result)
                else:
                    active.failed_actions.pop(pair, None)
        except Exception:  # noqa: BLE001 — a guard never breaks a run
            logger.debug("call tracking failed", exc_info=True)

    def _is_mutating(self, name: str) -> bool:
        if name in MUTATING_TOOLS:
            return True
        rule = self._policy.rules.get(name)
        return rule is not None and rule.action_class is not None

    def _failed_footer(self, active: _ActiveRun, answer: str | None) -> str | None:
        """The footer for failed actions the answer does not name, or None."""
        if not answer or not active.failed_actions:
            return None
        missing = [
            (tool, target, error)
            for (tool, target), error in active.failed_actions.items()
            if not ((target and target in answer) or tool in answer)
        ]
        if not missing:
            return None
        lines = [FAILED_FOOTER_HEAD.format(n=len(missing))]
        for tool, target, error in missing:
            where = f" {target}" if target else ""
            lines.append(f"- {tool}{where}: {error}" if error else f"- {tool}{where}")
        return "\n".join(lines)

    def _close_calls(
        self, active: _ActiveRun, calls: list[ToolCallPart], tools_used: list[str]
    ) -> None:
        """Every call of a turn gets a row: the stored conversation must never
        hold an assistant call without its result."""
        for call in calls:
            if call.tool_call_id not in active.written_calls:
                record = self._toolset.calls.get(call.tool_call_id)
                if record is not None and record.result is UNSET:
                    record.raised = True
                    record.result = (
                        INTERRUPTED_TOOL_RESULT
                        if record.close_unstarted()
                        else STOPPED_TOOL_RESULT
                    )
                self._write_tool_row(active, call, None, tools_used)
        self._flush_notes(active)

    def _flush_notes(self, active: _ActiveRun) -> None:
        """Store the turn's queued repeat-guard notes, after its tool rows."""
        notes, active.pending_notes = active.pending_notes, []
        for note in notes:
            self._append(active.session_id, "context", {"role": "user", "content": note})

    def _trace_tool_start(self, call: ToolCallPart) -> None:
        tracer = get_tracer()
        if tracer.enabled:
            args = tool_call_args(call)
            tracer.emit(
                "tool_start",
                tool=call.tool_name,
                call_id=call.tool_call_id,
                args_chars=len(str(args)),
                # Content: the arguments as the model sent them (the command,
                # the code), scrubbed; a long string keeps head and tail.
                args=trace_data(tracer, args, 12_000, 4_000) if args else None,
            )

    def _emit_tool(
        self,
        call: ToolCallPart,
        result: Any,
        *,
        started_at: float,
        completed_at: float,
        raised: bool,
        ui: Any = None,
    ) -> None:
        if self._tool_event_observer is None:
            return
        try:
            self._tool_event_observer(
                tool_event_fields(
                    name=call.tool_name,
                    arguments=tool_call_args(call),
                    result=result,
                    call_id=call.tool_call_id,
                    started_at=started_at,
                    completed_at=completed_at,
                    raised=raised,
                    ui=ui,
                )
            )
        except Exception:  # noqa: BLE001 — a UI sink error must not abort a run
            pass

    def _phase(self, phase: str, tool: str | None = None) -> None:
        """Tell the phase observer what the run does now. Never raises: a
        status line must not end a run."""
        observer = self._phase_observer
        if observer is None:
            return
        try:
            observer(phase, tool)
        except Exception:  # noqa: BLE001 — a UI sink error must not abort a run
            pass

    async def _answer_check_refuses(
        self, active: _ActiveRun, draft: str, tools_used: list[str], state: "_DriveState"
    ) -> bool:
        """CHAT-302: the answer check reads the draft of a web task before it
        goes out. True when it refused: its row is stored and the run goes
        on. Fails open, never raises."""
        check = getattr(self, "answer_check", None)
        if check is None or not draft.strip() or self._kill.interrupted():
            logger.info("answer check skipped: %s", "off" if check is None else "no draft/stop")
            return False
        if not active.interactive or not is_web_task(tools_used):
            logger.info(
                "answer check skipped: interactive=%s web=%s", active.interactive, is_web_task(tools_used)
            )
            return False
        elapsed = time.monotonic() - active.started_mono
        steps_left = self._steps_left(state)
        if not check.may_refuse(steps_left=EXTRA_STEPS, elapsed_s=elapsed):
            logger.info(
                "answer check skipped: rounds=%d steps_left=%d elapsed=%.0f s",
                check.rounds, steps_left, elapsed,
            )
            return False
        try:
            rows = self._stored_rows(active.session_id)
            verdict = await asyncio.to_thread(check.check, rows, draft, elapsed_s=elapsed)
        except Exception:  # noqa: BLE001 — the check never fails a run
            logger.warning("answer check crashed", exc_info=True)
            return False
        tracer = get_tracer()
        if tracer.enabled:
            tracer.emit(
                "answer_check",
                verdict=verdict.verdict,
                round=verdict.round,
                reason=tracer.text(verdict.reason),
                intent=tracer.text(verdict.intent),
                elapsed_ms=round(elapsed * 1000, 3),
            )
        if not verdict.refuses:
            return False
        check.rounds += 1
        # The check comes when the run is nearly out of steps: give it room to
        # do the missing work, and the tools back if the last step took them.
        if steps_left < EXTRA_STEPS:
            extra = EXTRA_STEPS - steps_left
            self._budget.extend(extra)
            self._max_iterations += extra
        if state.last_step:
            state.last_step = False
            if getattr(self, "_tools_enabled", None) is not None:
                self._toolset.enabled = self._tools_enabled
        self._append(
            active.session_id,
            "context",
            {
                "role": "user",
                "source": SOURCE_REVIEW,
                "content": nudge_text(verdict, check.rounds, check.max_rounds),
            },
        )
        return True

    def _drain_context(self, session_id: int) -> bool:
        """Append what the context providers hand over. True when one of the
        rows asked for a last step without tools (``final_step``)."""
        final = False
        for provider in self._context_providers:
            for message in provider():
                if message.get("final_step"):
                    final = True
                self._append(
                    session_id,
                    message.get("role_tag", "context"),
                    {k: v for k, v in message.items() if k not in ("role_tag", "final_step")},
                )
        return final

    def _append_task_context(self, session_id: int) -> None:
        """Append the once-per-task rows (plan mode). Never raises."""
        for provider in self._task_context_providers:
            try:
                messages = list(provider() or [])
            except Exception:  # noqa: BLE001 — the run goes on without them
                continue
            for message in messages:
                if not isinstance(message, dict) or not message.get("content"):
                    continue
                self._append(
                    session_id,
                    str(message.get("role_tag") or "context"),
                    {k: v for k, v in message.items() if k != "role_tag"},
                )

    def _append_clock(self, session_id: int) -> None:
        """Append this task's ``[clock]`` row after its prompt (bead
        chuk_chat-gaep). Never raises: a missing clock must not fail a run."""
        provider = self._clock_provider
        if provider is None:
            return
        try:
            messages = list(provider() or [])
        except Exception:  # noqa: BLE001 — the run goes on without the note
            return
        for message in messages:
            if not isinstance(message, dict) or not message.get("content"):
                continue
            self._append(
                session_id,
                str(message.get("role_tag") or "clock"),
                {k: v for k, v in message.items() if k != "role_tag"},
            )

    # -- memory ----------------------------------------------------------

    def _start_recall(self, user_message: str) -> _PendingRecall | None:
        provider = self._recall_provider
        if provider is None or not (user_message or "").strip():
            return None
        tracer = get_tracer()
        if tracer.enabled:
            tracer.emit(
                "memory_recall_start",
                prompt_chars=len(user_message or ""),
                background=True,
            )
        try:
            return _PendingRecall(provider, user_message)
        except Exception:  # noqa: BLE001 — no thread, no recall; never a failed run
            return None

    def _take_recall(self, active: _ActiveRun) -> None:
        """Before a payload build: inject the background recall when it is
        back. The first build waits up to ``recall_wait`` (from the recall's
        start); a later one never waits."""
        pending = active.recall
        if pending is None or pending.consumed:
            return
        first = not pending.checked
        pending.checked = True
        waited = 0.0
        if first and not pending.done() and self._recall_wait:
            remaining = self._recall_wait - (time.monotonic() - pending.started)
            if remaining > 0:
                began = time.monotonic()
                pending.wait(remaining)
                waited = (time.monotonic() - began) * 1000
        active.recall_waited_ms += waited
        tracer = get_tracer()
        if not pending.done():
            if first and tracer.enabled:
                tracer.emit(
                    "memory_recall_end",
                    ms=round(waited, 3),
                    messages=0,
                    chars=0,
                    late=True,
                )
            return
        pending.consumed = True
        written, chars = self._append_recall(active.session_id, pending.rows)
        if tracer.enabled:
            tracer.emit(
                "memory_recall_end",
                ms=round(waited, 3),
                messages=written,
                chars=chars,
                failed=pending.failed,
                recall_ms=round(pending.ms or 0.0, 3),
            )

    def _append_recall(self, session_id: int, messages: list[dict]) -> tuple[int, int]:
        written = 0
        chars = 0
        for message in messages:
            if not isinstance(message, dict) or not message.get("content"):
                continue
            written += 1
            chars += len(str(message.get("content")))
            self._append(
                session_id,
                str(message.get("role_tag") or "memory"),
                {k: v for k, v in message.items() if k != "role_tag"},
            )
        return written, chars

    def _inject_recall(self, session_id: int, user_message: str) -> float:
        if self._recall_provider is None:
            return 0.0
        tracer = get_tracer()
        started = time.monotonic()
        if tracer.enabled:
            tracer.emit("memory_recall_start", prompt_chars=len(user_message or ""))
        failed: str | None = None
        messages: list[dict] = []
        try:
            messages = self._recall_provider(user_message) or []
        except Exception as exc:  # noqa: BLE001 — recall must never break a run
            failed = type(exc).__name__
        written, chars = self._append_recall(session_id, messages)
        elapsed_ms = (time.monotonic() - started) * 1000
        if tracer.enabled:
            tracer.emit(
                "memory_recall_end",
                ms=round(elapsed_ms, 3),
                messages=written,
                chars=chars,
                failed=failed,
            )
        return elapsed_ms

    def _observe_turn(
        self,
        session_key: str,
        user_message: str,
        outcome: LoopResult,
        tools_used: list[str],
    ) -> None:
        if self._turn_observer is None:
            return
        try:
            self._turn_observer(
                TurnRecord(
                    session_key=session_key,
                    session_id=outcome.session_id,
                    user_message=user_message,
                    final_answer=outcome.final_answer,
                    reason=outcome.reason,
                    tool_names=tuple(tools_used),
                )
            )
        except Exception:  # noqa: BLE001
            pass

    # -- debug and trace -------------------------------------------------

    def _emit_debug(self, active: _ActiveRun, timing: dict) -> None:
        ladder = self._ladder
        if ladder is not None:
            ls = ladder.last_stats
            stats: dict[str, Any] = {
                "tier": ls.tier,
                "pressure": ls.pressure,
                "tokens_before": ls.tokens_before,
                "tokens_after": ls.tokens_after,
            }
        else:
            stats = {"tier": 0, "pressure": 0.0, "tokens_before": 0, "tokens_after": 0}
        stats["timing"] = timing
        try:
            self._debug_observer(  # type: ignore[misc]
                {
                    "type": "debug_context",
                    "session_key": active.session_key,
                    "round": active.round,
                    "messages": active.outbound,
                    "stats": stats,
                }
            )
        except Exception:  # noqa: BLE001
            pass

    def _trace_prepare(self, tracer: Any, outbound: list[dict], elapsed: float) -> None:
        ladder = self._ladder
        if ladder is not None:
            stats = ladder.last_stats
            tracer.emit(
                "ladder_pass",
                ms=round(elapsed * 1000, 3),
                tier=stats.tier,
                pressure=round(float(stats.pressure), 4),
                tokens_before=stats.tokens_before,
                tokens_after=stats.tokens_after,
                dropped=max(0, int(stats.tokens_before) - int(stats.tokens_after)),
                summary_deferred=bool(getattr(stats, "deferred", False)),
                blocking_aux=bool(getattr(stats, "blocking_aux", False)),
                idle_dropped=int(getattr(stats, "idle_dropped", 0)),
            )
        else:
            tracer.emit("ladder_pass", ms=round(elapsed * 1000, 3), tier=0)
        estimated = sum(estimate_message_tokens(m) for m in outbound)
        tools = self._registry.openai_tools()
        tracer.emit(
            "payload_prepared",
            messages=len(outbound),
            prompt_tokens_est=estimated,
            tool_schema_tokens=_tool_schema_tokens(tools),
            tools=len(tools),
        )


# -- helpers -------------------------------------------------------------------


def _call_target(args: Any) -> str:
    """What a mutating call acts on (its path, recipient, id), as text."""
    if not isinstance(args, dict):
        return ""
    for key in _TARGET_KEYS:
        value = args.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()[:200]
        if isinstance(value, list) and value and all(isinstance(v, str) for v in value):
            return ", ".join(value)[:200]
    return ""


def _error_text(result: Any) -> str:
    text = ""
    if isinstance(result, dict):
        value = result.get("error")
        text = value if isinstance(value, str) else ""
    elif isinstance(result, str):
        text = result
    text = " ".join(text.split())
    if len(text) > FAILED_FOOTER_ERROR_CHARS:
        text = text[: FAILED_FOOTER_ERROR_CHARS - 1] + "…"
    return text


def _calls(response: ModelResponse) -> list[ToolCallPart]:
    return [p for p in response.parts if isinstance(p, ToolCallPart)]


def _last_response(run: Any) -> ModelResponse:
    for message in reversed(run.ctx.state.message_history):
        if isinstance(message, ModelResponse):
            return message
    return ModelResponse(parts=[])  # pragma: no cover — a request node always adds one


def _response_text(response: ModelResponse) -> str | None:
    """The turn's answer, stripped (the old client's rule): ``None`` for no
    text at all."""
    text = "".join(p.content for p in response.parts if isinstance(p, TextPart)).strip()
    return text or None


def _limit_answer(passes: Sequence[str], reason: StopReason, iterations: int) -> str:
    """The answer of a run that a limit stopped before the model answered:
    the text the model wrote on the way, then one line that says so."""
    note = LIMIT_STOP_NOTE.format(reason=reason.value, iterations=iterations)
    return _join_passes([*passes, note]) or note


def _join_passes(passes: Sequence[str]) -> str | None:
    """The run's answer: the text of all its turns, in order, with a paragraph
    break between two turns. ``None`` when no turn wrote text."""
    text = PASS_BREAK.join(p for p in passes if p)
    return text or None


def _finish_answer(passes: Sequence[str], response: ModelResponse, summary: str) -> str:
    """The answer of a run that a ``finish`` call ended. The text the model
    wrote is the answer: the user saw it stream.

    - The finish turn wrote text (often the full report, with a short
      summary in the call): the answer is the text of all turns. The summary
      is not added; it would repeat the report, and the answer must never be
      less than what streamed.
    - The finish turn wrote no text: the summary is that turn's answer, after
      the text of the earlier turns. It did not stream, so nothing repeats.
    """
    if _response_text(response):
        return _join_passes(passes) or ""
    return _join_passes([*passes, summary]) or ""


def _count_retries(request_log: Any, timings: RunTimings) -> None:
    """Requests beyond the first (SDK retries, a resend after a 401) are paid
    for at the provider: they go on the run row."""
    if request_log is None:
        return
    extra, wasted = request_log.retries()
    if extra:
        timings.retries += extra
        timings.retry_ms += wasted


async def _close_model(model: Any) -> None:
    client = getattr(model, "client", None)
    close = getattr(client, "close", None)
    if callable(close):
        try:
            await close()
        except Exception:  # noqa: BLE001 — closing must not fail a run
            pass


def _drop_broken_calls(response: ModelResponse) -> ModelResponse:
    """The response without tool calls whose arguments are not valid JSON."""
    parts = [p for p in response.parts if not (isinstance(p, ToolCallPart) and not _args_ok(p))]
    if len(parts) == len(response.parts):
        return response
    return replace(response, parts=parts)


def _args_ok(part: ToolCallPart) -> bool:
    args = part.args
    if args is None or isinstance(args, dict):
        return True
    try:
        return isinstance(json.loads(args), dict) if args.strip() else True
    except (ValueError, AttributeError):
        return False


def _response_tokens(response: ModelResponse) -> int:
    details = (response.provider_details or {}).get(LEGACY_DETAILS_KEY) or {}
    if details:
        return total_tokens_from_usage(details.get("usage"))
    usage = response.usage
    return int(usage.input_tokens or 0) + int(usage.output_tokens or 0)


def _empty_stream(response: ModelResponse) -> bool:
    """A reply with no part at all and no finish reason: the stream closed
    before the model said anything (a dropped upstream). A thinking-only
    reply has parts and goes to the empty-reply nudge instead."""
    return not response.parts and response.finish_reason is None


def _no_output(response: ModelResponse) -> bool:
    """Pydantic AI's own test for a reply with nothing to act on: no parts,
    only empty text parts, or only thinking (plus empty text). Whitespace is
    text to Pydantic AI, so it is text here too (and strips to no answer)."""
    parts = response.parts
    if not parts:
        return True
    return all(
        isinstance(p, ThinkingPart) or (isinstance(p, TextPart) and not p.content)
        for p in parts
    )


def _split_tokens(usage: dict | None) -> tuple[int, int]:
    """``(prompt, completion)`` of one usage dict, for the run's cost. When
    only a total is reported it counts as prompt: input is the cheaper half on
    every listed model, so the figure errs low, never invents output."""
    if not isinstance(usage, dict):
        return 0, 0
    prompt = prompt_tokens_from_usage(usage)
    completion = 0
    for key in ("completion_tokens", "output_tokens"):
        value = usage.get(key)
        if isinstance(value, (int, float)) and not isinstance(value, bool) and value > 0:
            completion = int(value)
            break
    if prompt is None:
        prompt = max(0, total_tokens_from_usage(usage) - completion)
    return int(prompt), completion


def cached_tokens_from_usage(usage: dict | None) -> int:
    """Prompt tokens served from the provider's cache, from a usage dict in
    any of the shapes the route and the clients produce: OpenAI's
    ``prompt_tokens_details.cached_tokens``, a flat ``cached_tokens`` /
    ``cache_read_tokens``, or Anthropic's ``cache_read_input_tokens``."""
    if not isinstance(usage, dict):
        return 0
    candidates: list[Any] = []
    details = usage.get("prompt_tokens_details")
    if isinstance(details, dict):
        candidates.append(details.get("cached_tokens"))
    candidates += [
        usage.get("cached_tokens"),
        usage.get("cache_read_tokens"),
        usage.get("cache_read_input_tokens"),
        # DeepSeek's own field (CHAT-181).
        usage.get("prompt_cache_hit_tokens"),
    ]
    for value in candidates:
        if isinstance(value, (int, float)) and not isinstance(value, bool) and value > 0:
            return int(value)
    return 0


def _log_cut_off(reason: str | None) -> None:
    import logging

    logging.getLogger(__name__).warning(
        "model turn ended with no answer: finish_reason=%s "
        "(output limit or provider filter); the run finishes without a reply",
        reason,
    )


def _finish_summary(calls: list[ToolCallPart], response: ModelResponse) -> str | None:
    """The first ``finish`` call's summary, or the turn's text when the
    summary is empty — the native rule."""
    for call in calls:
        if call.tool_name == FINISH_TOOL:
            args = tool_call_args(call)
            summary = str(args.get("summary", "")) if isinstance(args, dict) else ""
            return summary or (_response_text(response) or "")
    return None

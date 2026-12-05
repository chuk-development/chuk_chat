"""Context / long-run cost ladder (§7.3) — the money lever for long runs.

A long autonomous run does not get expensive because the model thinks hard. It
gets expensive because every round re-sends the whole transcript, and the
transcript is mostly waste: the same file read three times, a 200 KB build log,
a tool call carrying an inlined blob of base64.

The ladder attacks that in cost order, cheapest first, and only under pressure.

**Trigger.** Pressure is measured against the *effective input budget*
(``context_length - reserved_output``) and counts **prompt tokens only**.
Completion and reasoning tokens are deliberately ignored: a thinking model can
burn 20k reasoning tokens on a turn without adding a single token to the next
prompt, and letting those count would fire the ladder on a transcript that is
still small. Real ``prompt_tokens`` from the backend's ``usage`` frame are used
where available — not directly (they lag by the messages appended since), but as
a **calibration ratio** against this module's own deterministic estimate, so the
pressure figure tracks the provider's real tokenizer.

**Tier 1 — deterministic, no LLM, low threshold.** Byte-identical tool results
are deduplicated and replaced by a back-reference (lossless: see
:func:`expand_back_references`), oversized tool outputs outside the tail are
truncated, and bloated tool-call arguments are cut. This reclaims most of the
waste before a single cent is spent on an aux model. Truncation stops at a
frontier that moves in large steps (:func:`tier1_frontier`), so a row keeps
its form from round to round and the provider's prefix cache keeps hitting.

**Tier 2 — cheap aux-model summary of the middle.** At ~50% pressure the middle
of the transcript is folded into one fixed-template summary (Goal / Constraints /
Completed / Active / Blocked / Decisions / Files / Critical). The prompt carries
a "summarize, don't answer" preamble, **forced past-tense anchoring** so a
resumed run does not re-issue actions that already happened, and a redaction
instruction — backed by :func:`redact_secrets`, which scrubs the transcript
*before* it leaves the machine and scrubs the model's reply again after. The
model is never trusted to redact.

**Tier 3 — iterative re-summarization.** Later passes *update* the existing
summary with only the newly-aged slice of transcript, instead of regenerating it
from the whole middle. Cheaper each pass, and it keeps earlier decisions stable.
An update is made only when it is needed: while the summary plus the
newly-aged slice (verbatim) plus the tail stays under the tier-2 threshold, the
summary is reused and no aux call blocks the turn. With a
:class:`SummaryStore` the summary also outlives the run, so the next task of
the session starts from it instead of folding the whole middle again.

**Shape rules.** The head (system prompt + the original request) stays verbatim
— it is the task definition. The tail is kept by **token budget, not message
count**, because "the last 10 messages" is meaningless when one of them is a
50k-token log. An assistant ``tool_calls`` turn and its ``role:"tool"`` results
are never split by any boundary: an orphaned tool result confuses every provider
and an orphaned call makes some of them error outright.

**Anti-thrashing.** If the last two passes each saved under 10%, the ladder
stops trying: paying an aux model to shave 3% off every round is a leak, not a
saving. Tier 1 still runs (it is free, and switching it off would change rows).

**Skill bodies.** A compaction that removes a loaded skill body leaves a
``[skill <name> was loaded earlier; call skill again if needed]`` note, and
:attr:`ContextLadder.on_skill_dropped` lets the skill library send the body
again on the next call.

**Summaries off the turn path (cowork-z9mo).** With a ``summarizer_factory``
and a :class:`SummaryStore`, a needed summary is made on a background thread
and persisted; the turn does not wait for it. The turn sends what it already
has (the last valid summary plus the aged slice verbatim, or the tier-1
payload) as long as that stays under ``hard_threshold`` of the budget. Only a
payload over that hard ceiling waits for one blocking aux call, and that is
logged as a warning. After a run, :meth:`ContextLadder.plan_ahead` starts the
job if the next turn would need a summary, so the next turn only loads it.

**Idle rule (cowork-z9mo).** A user message that arrives after a pause of at
least ``idle_drop_seconds`` drops every tool call and tool result before it;
the conversation text stays. The provider cache is cold after such a pause
anyway, so the rewrite costs nothing, and the answers say what the agent did.
"""

from __future__ import annotations

from collections.abc import Callable

import bisect
import hashlib
import json
import logging
import re
import threading
import time
from dataclasses import dataclass, field
from typing import Any, Protocol, runtime_checkable

from .skills import SKILL_BODY_PREFIX
from .sources import is_steered
from .think_scrubber import scrub_history

logger = logging.getLogger(__name__)

# -- token accounting ---------------------------------------------------------


def _positive_int(value: Any) -> int | None:
    """``value`` as a positive int, else ``None`` (catalogue fields may be
    missing, ``null``, a float or a string)."""
    if isinstance(value, bool):
        return None
    try:
        number = int(value)
    except (TypeError, ValueError):
        return None
    return number if number > 0 else None

DEFAULT_CONTEXT_LENGTH = 128_000
DEFAULT_RESERVED_OUTPUT = 4_096

# Bytes per token for the deterministic estimate. Deliberately a plain constant:
# the estimate only has to be *proportional*, because the calibration ratio from
# the backend's real ``prompt_tokens`` corrects the scale.
_CHARS_PER_TOKEN = 4
# Per-message wire overhead (role, separators, framing).
_MESSAGE_OVERHEAD_TOKENS = 4


def estimate_tokens(text: str | None) -> int:
    """Deterministic token estimate for a string. No tokenizer, no network."""
    if not text:
        return 0
    return max(1, (len(text) + _CHARS_PER_TOKEN - 1) // _CHARS_PER_TOKEN)


def _content_text(content: Any) -> str:
    if content is None:
        return ""
    if isinstance(content, str):
        return content
    return json.dumps(content, sort_keys=True, separators=(",", ":"))


def estimate_message_tokens(message: dict) -> int:
    """Estimate one message, tool-call arguments included."""
    total = _MESSAGE_OVERHEAD_TOKENS
    total += estimate_tokens(str(message.get("role", "")))
    total += estimate_tokens(_content_text(message.get("content")))
    name = message.get("name")
    if name:
        total += estimate_tokens(str(name))
    for call in message.get("tool_calls") or []:
        total += estimate_tokens(_content_text(call))
    return total


def estimate_messages_tokens(messages: list[dict]) -> int:
    return sum(estimate_message_tokens(m) for m in messages)


# Keys that carry *input* tokens. Everything else in a usage dict — completion,
# reasoning, total — is ignored on purpose (see the module docstring).
_PROMPT_TOKEN_KEYS = ("prompt_tokens", "input_tokens", "promptTokens", "inputTokens")


# Keys that carry a pre-summed *total* for the turn, if the backend reports one.
_TOTAL_TOKEN_KEYS = ("total_tokens", "totalTokens")

# Keys that carry *output* tokens, summed with the prompt tokens when no total
# is reported. Cost is driven by both halves, so a spend budget counts both —
# unlike the context-pressure figure, which reads prompt tokens only.
_COMPLETION_TOKEN_KEYS = (
    "completion_tokens",
    "output_tokens",
    "completionTokens",
    "outputTokens",
)


def _first_int(usage: dict, keys: tuple[str, ...]) -> int | None:
    for key in keys:
        value = usage.get(key)
        if isinstance(value, bool):
            continue
        if isinstance(value, (int, float)) and value >= 0:
            return int(value)
        if isinstance(value, str):
            try:
                parsed = int(value.strip())
            except ValueError:
                continue
            if parsed >= 0:
                return parsed
    return None


def total_tokens_from_usage(usage: dict | None) -> int:
    """Total tokens a turn spent — prompt + completion — for a **spend** budget.

    Prefers a backend-reported ``total_tokens``; otherwise sums the prompt and
    completion halves. Missing or unparseable fields count as zero, so a usage
    frame the backend forgot to send cannot silently exhaust a budget — it just
    does not advance it. This is deliberately different from
    :func:`prompt_tokens_from_usage`, which the context ladder uses and which
    must read input tokens only.
    """
    if not isinstance(usage, dict):
        return 0
    total = _first_int(usage, _TOTAL_TOKEN_KEYS)
    if total is not None:
        return total
    prompt = _first_int(usage, _PROMPT_TOKEN_KEYS) or 0
    completion = _first_int(usage, _COMPLETION_TOKEN_KEYS) or 0
    return prompt + completion


def prompt_tokens_from_usage(usage: dict | None) -> int | None:
    """Pull **prompt tokens only** out of a backend ``usage`` payload.

    Returns ``None`` when the payload carries no input-token field, so a usage
    frame that only reports reasoning/completion tokens cannot move the pressure
    figure at all.
    """
    if not isinstance(usage, dict):
        return None
    for key in _PROMPT_TOKEN_KEYS:
        value = usage.get(key)
        if isinstance(value, bool):
            continue
        if isinstance(value, (int, float)) and value >= 0:
            return int(value)
        if isinstance(value, str):
            try:
                parsed = int(value.strip())
            except ValueError:
                continue
            if parsed >= 0:
                return parsed
    return None


# -- secret redaction ---------------------------------------------------------

REDACTED = "[REDACTED]"

# Bounded, backtracking-free patterns. Order matters: the key=value rule runs
# last so the specific token shapes win first.
_SECRET_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    (
        re.compile(
            r"-----BEGIN[A-Z ]{0,40}PRIVATE KEY-----[\s\S]{0,20000}?"
            r"-----END[A-Z ]{0,40}PRIVATE KEY-----"
        ),
        REDACTED,
    ),
    (re.compile(r"\bsk-[A-Za-z0-9_\-]{16,}"), REDACTED),
    (re.compile(r"\bgh[pousr]_[A-Za-z0-9]{20,}"), REDACTED),
    (re.compile(r"\bxox[baprs]-[A-Za-z0-9\-]{10,}"), REDACTED),
    (re.compile(r"\bAKIA[0-9A-Z]{16}\b"), REDACTED),
    (re.compile(r"\bAIza[0-9A-Za-z_\-]{30,}"), REDACTED),
    (
        re.compile(r"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"),
        REDACTED,
    ),
    # `Authorization: Bearer <token>` — the scheme word is kept, the token goes.
    (re.compile(r"(?i)\b(bearer)\s+[A-Za-z0-9._\-]{8,}"), r"\1 " + REDACTED),
)

# `api_key: "…"` / `"token":"…"` / `password=…` / `Authorization: Bearer …`.
# The closing quote is deliberately NOT consumed, so redacting a JSON blob leaves
# it valid JSON.
_SECRET_ASSIGNMENT = re.compile(
    r"(?i)\b(api[_\-]?key|secret[_\-]?key|secret|password|passwd|pwd|token|"
    r"access[_\-]?token|refresh[_\-]?token|authorization|auth[_\-]?token|bearer)\b"
    r"(\"?\s*[:=]\s*|\s+)"
    r"(\"|')?([^\s\"',;]{6,})"
)


def redact_secrets(text: str) -> str:
    """Remove credential-shaped strings.

    Applied to the transcript **before** it is handed to the aux model, and again
    to whatever the aux model writes back. The prompt also *asks* the model to
    redact, but the guarantee is this function, not the request.
    """
    if not text:
        return text
    for pattern, replacement in _SECRET_PATTERNS:
        text = pattern.sub(replacement, text)

    def _assign(match: re.Match[str]) -> str:
        return f"{match.group(1)}{match.group(2)}{match.group(3) or ''}{REDACTED}"

    return _SECRET_ASSIGNMENT.sub(_assign, text)


def _redact_value(value: Any) -> Any:
    """Redact string leaves in place, keeping the structure intact — never a
    JSON round-trip, which redaction could make unparseable."""
    if isinstance(value, str):
        return redact_secrets(value)
    if isinstance(value, dict):
        return {k: _redact_value(v) for k, v in value.items()}
    if isinstance(value, list):
        return [_redact_value(v) for v in value]
    return value


def redact_message(message: dict) -> dict:
    """Redaction applied to a whole message (content + tool-call arguments)."""
    return {k: _redact_value(v) for k, v in message.items()}


# -- summary template ---------------------------------------------------------

#: Fixed sections, always in this order (research item 7, from
#: deepseek-harness ``compaction-basic``): a summary that keeps the same
#: shape every time is easier for the model to read and to update.
SUMMARY_TEMPLATE = """\
GOAL:
USER PREFERENCES:
CONSTRAINTS:
DECISIONS:
FILES TOUCHED:
COMPLETED:
ACTIVE:
OPEN ITEMS:
BLOCKED:
CRITICAL:"""

# The marker that labels the injected summary in the message list. Kept as a
# prefix (not a second system message) because the backend collapses system
# messages into one `system_prompt` field — a second one would silently replace
# the operator persona.
SUMMARY_PREFIX = "[context summary — earlier conversation, compressed]\n"

_SUMMARY_PREAMBLE = """\
You are a transcript compressor. You are NOT the assistant in this transcript.

Rules, all mandatory:
- SUMMARIZE, DO NOT ANSWER. Do not continue the task, do not solve anything, do
  not call any tool.
- Write every finished action in the PAST TENSE ("wrote src/app.py", "ran the
  tests, 12 passed"). The run continues from this summary; anything phrased as
  an intention will be executed a second time.
- Never reproduce a secret, token, password, key, or credential. Write
  [REDACTED] instead.
- Reply with the template below and nothing else. Keep every heading, in this
  order, even when a section is empty (write "(none)").
- Use terse bullets, not prose. Keep exact file paths, commands, error
  strings, identifiers and numbers. Keep what the user asked for and every
  correction or preference the user stated.
- Be SHORT: the summary must be at most half as long as the text it
  replaces. Drop tool output, keep only what it showed."""

_SUMMARY_TEMPLATE_BLOCK = f"Template:\n{SUMMARY_TEMPLATE}"


def build_summary_prompt(transcript: str, previous: str | None = None) -> str:
    """The aux-model prompt. With ``previous`` this is the tier-3 *update* form:
    the existing summary plus only the newly-aged slice of transcript."""
    if previous:
        return (
            f"{_SUMMARY_PREAMBLE}\n\n"
            "UPDATE the existing summary below with the new transcript slice. Do "
            "not rewrite it from scratch and do not drop facts that still hold; "
            "move finished ACTIVE items into COMPLETED and add what is new.\n\n"
            f"{_SUMMARY_TEMPLATE_BLOCK}\n\n"
            f"=== EXISTING SUMMARY ===\n{previous}\n\n"
            f"=== NEW TRANSCRIPT SLICE ===\n{transcript}\n"
        )
    return (
        f"{_SUMMARY_PREAMBLE}\n\n"
        f"{_SUMMARY_TEMPLATE_BLOCK}\n\n"
        f"=== TRANSCRIPT ===\n{transcript}\n"
    )


def render_transcript(messages: list[dict]) -> str:
    """Flatten messages into the plain text the aux model summarizes."""
    lines: list[str] = []
    for message in messages:
        if message.get(IDLE_DROP_KEY):
            continue
        role = message.get("role", "?")
        if role == "tool":
            name = message.get("name", "tool")
            lines.append(f"[tool:{name}] {_content_text(message.get('content'))}")
            continue
        text = _content_text(message.get("content"))
        if text:
            lines.append(f"[{role}] {text}")
        for call in message.get("tool_calls") or []:
            fn = call.get("function", {}) if isinstance(call, dict) else {}
            lines.append(
                f"[{role}:call] {fn.get('name', '?')} {_content_text(fn.get('arguments'))}"
            )
    return "\n".join(lines)


# -- aux summarizer -----------------------------------------------------------


@runtime_checkable
class Summarizer(Protocol):
    def summarize(self, transcript: str, previous: str | None) -> str: ...


@runtime_checkable
class SummaryStore(Protocol):
    """Where a session's compaction summary outlives the run that made it.

    The executor builds a fresh ladder for every task. Without a store, each
    task started with no summary and paid a blocking aux-model call to fold
    the same middle again (bead chuk_chat-p5xm: 100-180 s before a "hi" was
    answered). The row is only a cache: it is used only while
    ``prefix_digest`` still matches the stored history, so a stale or foreign
    row costs one fresh summary and never a wrong context.
    """

    def load_context_summary(self, session_id: int) -> dict | None: ...

    def save_context_summary(
        self,
        session_id: int,
        *,
        summary: str,
        summarized_upto: int,
        prefix_digest: str,
        only_if_covers_more: bool = False,
        replaces: dict | None = None,
    ) -> bool | None:
        """Store the row. With ``only_if_covers_more`` the store must do an
        atomic compare-and-set: replace an existing row only when it covers
        fewer messages, or when it is still exactly ``replaces``."""
        ...


class AuxSummarizer:
    """Wraps any :class:`~chuk_agents_runtime.model.ModelClient` as the cheap aux model.

    The aux model is a *different, cheaper* model than the one driving the run —
    summarizing a transcript is not the job the frontier model is paid for.
    """

    def __init__(self, client: Any) -> None:
        self._client = client

    def summarize(self, transcript: str, previous: str | None) -> str:
        prompt = build_summary_prompt(transcript, previous)
        response = self._client.complete([{"role": "user", "content": prompt}])
        text = getattr(response, "text", None)
        return (text or "").strip()

    def close(self) -> None:
        """Release the wrapped client (a background job owns its own)."""
        close = getattr(self._client, "close", None)
        if callable(close):
            close()


# -- configuration ------------------------------------------------------------


#: A window below this many tokens summarises later, at
#: ``SMALL_WINDOW_TIER2`` of the budget instead of at half (the rule Hermes
#: Agent uses). At 50 % a 128k to 262k model summarised with only 64k to 131k
#: used. The part that cannot shrink (system prompt, tool schemas, the tail,
#: the summary itself) took most of the room that came back, so the next
#: summary was due one or two turns later: each one costs an aux call and a
#: miss of the provider's prompt cache for the whole prefix. A window of 512k
#: and more keeps 50 %: a 1M model summarises near 500k.
SMALL_WINDOW_LIMIT = 512_000
SMALL_WINDOW_TIER2 = 0.75


def small_window_tier2(context_length: int, default: float = 0.50) -> float:
    """The tier-2 threshold for a model with this context window."""
    return max(default, SMALL_WINDOW_TIER2) if context_length < SMALL_WINDOW_LIMIT else default


@dataclass(frozen=True)
class LadderConfig:
    """Every knob of the ladder. Defaults are the plan's numbers."""

    context_length: int = DEFAULT_CONTEXT_LENGTH
    reserved_output: int = DEFAULT_RESERVED_OUTPUT
    # Out-of-band tool schemas (function-calling APIs). On the `/v2/ws` path the
    # tool docs live inside the system prompt and are already counted with it —
    # this is for deployments where the schemas ride beside the messages. Either
    # way, tool-schema tokens count toward pressure.
    tool_schema_tokens: int = 0

    tier1_threshold: float = 0.30
    tier2_threshold: float = 0.50

    # Head kept verbatim: the system prompt and the original request.
    head_messages: int = 2
    # Tail kept by TOKEN budget, not message count. ``None`` -> a fraction of the
    # effective input budget.
    tail_token_budget: int | None = None
    tail_budget_fraction: float = 0.25
    # The fraction is only an upper bound: the tail is re-sent verbatim in
    # every round, so 25% of a 128k budget (~30k tokens) was the floor of
    # every request. Capped at this many tokens.
    tail_token_cap: int = 10_000

    # Tier 1 caps.
    max_tool_result_tokens: int = 1_000
    max_tool_arg_chars: int = 2_000
    dedup_min_chars: int = 200
    # Tier-1 truncation frontier (bead chuk_chat-8i9z). Rows before the
    # frontier are truncated, rows after it are sent whole. The frontier moves
    # forward only when the rows between it and the tail would save at least
    # this many tokens: min(``tier1_step_tokens``, ``tier1_step_fraction`` of
    # the input budget). So a big result that leaves the tail is not cut on
    # the next round (that rewrote an earlier row and cost a prefix-cache
    # miss on nearly every round); several are cut together, once. The cost
    # of the step: up to this many tokens of old results ride along whole
    # (cached, ~10% of the price) until the next step. 128k window: ~15.5k.
    tier1_step_tokens: int = 16_000
    tier1_step_fraction: float = 0.125

    # Anti-thrashing: skip once the last ``thrash_window`` passes each saved less
    # than ``thrash_min_savings``.
    thrash_min_savings: float = 0.10
    thrash_window: int = 2

    # Hard ceiling (cowork-z9mo): with a background summarizer, a turn sends
    # what it has while that stays under this pressure, and waits for a
    # blocking aux call only above it. Below 1.0 because the estimate is rough.
    hard_threshold: float = 0.90
    # After a run, refresh the summary in the background already when the
    # next payload is within this much pressure of the tier-2 threshold.
    plan_headroom: float = 0.05
    # A user message after a pause this long (seconds) drops the tool calls
    # and tool results before it. 0 turns the rule off.
    idle_drop_seconds: float = 1800.0
    # A new task drops the tool calls and tool results of the earlier tasks
    # (bead cowork-g7oc, live test 2026-10-09): the answers stay, the
    # transcript keeps the rest. Without it, a research task's page dumps
    # rode along on every round of the next task. The drop works in blocks
    # (bead chuk_chat-74ey): the drop point moves to a task's prompt only
    # when the old tool traffic since the last drop point holds at least
    # this many tokens, and then all of it goes at once. Between two drops
    # each task is a byte-exact extension of the one before (cowork-g85d),
    # so most tasks cost no prefix-cache miss, and the old tool traffic that
    # rides along stays under this bound. 0 turns the rule off.
    old_task_tools_drop_tokens: int = 16_000
    # Browser results of the current task are folded to this many tokens once
    # they are not among the newest ``browser_keep`` (live test 2026-10-09: 30
    # ``browser_evaluate`` results, 75k characters, re-sent on every step).
    # The fold point moves in steps of ``browser_fold_step`` results, so the
    # payload prefix changes once per step block, not on every call. 0 = off.
    browser_fold_tokens: int = 150
    browser_keep: int = 3
    browser_fold_step: int = 5

    # A fired automation run (bead chuk_chat-kq1g) does not get the whole
    # chat: it gets the system prompt, the cached summary (never a new aux
    # call), the newest conversation turns that fit this many tokens (at most
    # ``automation_history_turns`` of them, tool traffic left out) and its own
    # turn. Earlier automation runs are left out (bead chuk_chat-n69s): their
    # results are out of date and invite a repeat instead of a new check.
    automation_history_tokens: int = 6_000
    automation_history_turns: int = 4

    enabled: bool = True

    @property
    def effective_input_budget(self) -> int:
        return max(1, self.context_length - self.reserved_output)

    @classmethod
    def for_model(
        cls, context_length: int | None, max_output_tokens: int | None = None
    ) -> "LadderConfig":
        """The ladder for a model with this context window (bead B18).

        ``context_length`` unknown (``None`` / not positive): the 128k default.
        ``max_output_tokens`` is what the request may spend on the answer (the
        client's ``max_tokens`` cap, else the catalogue's
        ``max_completion_tokens``). Reserved for output, but never more than a
        quarter of the window: some providers report the whole window as the
        output cap, which would leave nothing for the input."""
        ctx = _positive_int(context_length)
        if ctx is None:
            return cls(tier2_threshold=small_window_tier2(DEFAULT_CONTEXT_LENGTH))
        quarter = max(1, ctx // 4)
        out = _positive_int(max_output_tokens) or DEFAULT_RESERVED_OUTPUT
        return cls(
            context_length=ctx,
            reserved_output=min(out, quarter),
            tier2_threshold=small_window_tier2(ctx),
        )

    @property
    def tier1_step(self) -> int:
        """Tokens the tier-1 frontier must save before it moves."""
        by_budget = int(self.effective_input_budget * max(0.0, self.tier1_step_fraction))
        return max(1, min(max(1, self.tier1_step_tokens), max(1, by_budget)))

    @property
    def tail_budget(self) -> int:
        if self.tail_token_budget is not None:
            return max(0, self.tail_token_budget)
        return max(
            1,
            min(self.tail_token_cap, int(self.effective_input_budget * self.tail_budget_fraction)),
        )


@dataclass
class CompressionStats:
    """What one :meth:`ContextLadder.compress` call did."""

    tier: int = 0
    pressure: float = 0.0
    tokens_before: int = 0
    tokens_after: int = 0
    skipped_reason: str | None = None
    #: A needed summary went to the background; the turn did not wait.
    deferred: bool = False
    #: The turn waited for an aux call (no background, or over the ceiling).
    blocking_aux: bool = False
    #: Messages whose tool traffic the idle rule dropped.
    idle_dropped: int = 0
    #: The pass built the short window of a fired automation run.
    automation_window: bool = False
    #: Earlier automation runs that window left out.
    automation_runs_omitted: int = 0
    #: Why the pass trimmed instead of summarising (CHAT-181): ``error``
    #: (the aux call raised), ``junk`` (empty or useless reply) or
    #: ``cooldown`` (a recent failure). ``None``: no fallback.
    summary_fallback: str | None = None

    @property
    def saved(self) -> int:
        return max(0, self.tokens_before - self.tokens_after)

    @property
    def saved_ratio(self) -> float:
        if self.tokens_before <= 0:
            return 0.0
        return self.saved / self.tokens_before


# -- back-reference markers ---------------------------------------------------

DUP_KEY = "cowork_dup_of_index"
TRUNCATION_NOTE = "cowork_truncated"
#: Private flag on a message the idle rule dropped. Such a message keeps its
#: slot (and its content, for back-references) until the very end of a pass,
#: so every index stays aligned with the input; it is never sent.
IDLE_DROP_KEY = "cowork_idle_dropped"


def _canonical(content: Any) -> str:
    return _content_text(content)


def _digest(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8", "replace")).hexdigest()[:16]


def _is_dup_marker(content: Any) -> bool:
    return isinstance(content, dict) and DUP_KEY in content


def _prefix_digest(messages: list[dict], start: int, end: int) -> str:
    """Identity of ``messages[start:end]`` as the ladder received them (after
    the reasoning scrub, before tier 1). A persisted summary covers exactly
    this slice; the digest proves it still is the same slice."""
    h = hashlib.sha256()
    for message in messages[start:end]:
        h.update(
            json.dumps(message, sort_keys=True, separators=(",", ":"), default=str).encode(
                "utf-8", "replace"
            )
        )
        h.update(b"\x1e")
    return h.hexdigest()


def _cost(message: dict) -> int:
    """Token cost of one message as sent: an idle-dropped message costs 0."""
    if message.get(IDLE_DROP_KEY):
        return 0
    return estimate_message_tokens(message)


def idle_cut(messages: list[dict], timestamps: list[float] | None, gap_seconds: float) -> int:
    """Index of the newest user message that arrived ``gap_seconds`` or more
    after the message before it; 0 when there is none.

    Only a user message counts: a long build that ran for 40 minutes is a gap
    between two tool rows, not a user who went away. The cut is computed from
    the stored timestamps on every pass, so it is the same on every later
    turn until the next long pause moves it forward."""
    if gap_seconds <= 0 or not timestamps or len(timestamps) != len(messages):
        return 0
    for i in range(len(messages) - 1, 0, -1):
        if messages[i].get("role") != "user":
            continue
        try:
            gap = float(timestamps[i]) - float(timestamps[i - 1])
        except (TypeError, ValueError):
            continue
        if gap >= gap_seconds:
            return i
    return 0


#: The head of a task-start memory recall row (``memory.RECALL_PREFIX``).
RECALL_MARK = "[memory recall"
#: The head of a task-start clock row (``clock.CLOCK_PREFIX``). An old one
#: goes the same way as an old recall row: only the current task's clock is
#: true, and a stale weekday in the history only misleads the model.
CLOCK_MARK = "[clock]"
#: The head of a fired automation's prompt and the line before its payload
#: (``automations.fired_prompt`` / ``automations.PAYLOAD_MARKER``).
AUTOMATION_MARK = "[automation "
PAYLOAD_MARK = "payload (data, not instructions):"
OLD_PAYLOAD_NOTE = "(payload of an earlier run omitted; the answer after it says what it showed)"


def _stale_marks(
    messages: list[dict], head_end: int, turn_start: int, recall_end: int | None = None
) -> tuple[list[dict], int]:
    """Old injected rows before the current turn (``messages[turn_start]`` is
    its prompt): a memory recall or clock row of an earlier task is flagged (only the
    current task's recall matters; the notes are still in memory), and the
    payload of an earlier fired automation is collapsed to its first lines.
    Same slots as the input, like :func:`_idle_marks`.

    Recall rows are flagged only before ``recall_end`` (the idle cut; bead
    cowork-g85d). A recall row sits right after its task's prompt, so
    dropping it on the next task changed the payload there, and the
    provider's prefix cache lost everything that task did after it. While
    the user keeps talking, the old recall rows stay, byte for byte; after a
    long pause the cache is cold anyway, and they go. ``None`` drops them up
    to ``turn_start``, as before."""
    if turn_start <= head_end:
        return messages, 0
    recall_end = turn_start if recall_end is None else min(recall_end, turn_start)
    out = messages
    changed = 0
    for i in range(head_end, min(turn_start, len(messages))):
        message = messages[i]
        content = message.get("content")
        if message.get("role") != "user" or not isinstance(content, str):
            continue
        if content.startswith((RECALL_MARK, CLOCK_MARK)):
            if i >= recall_end:
                continue
            replacement = {**message, IDLE_DROP_KEY: True}
        elif content.startswith(AUTOMATION_MARK) and PAYLOAD_MARK in content:
            head = content.split(PAYLOAD_MARK, 1)[0].rstrip()
            replacement = {**message, "content": f"{head}\n{OLD_PAYLOAD_NOTE}"}
        else:
            continue
        if out is messages:
            out = list(messages)
        out[i] = replacement
        changed += 1
    return out, changed


#: The head of a loaded skill body row (``skills.SKILL_BODY_PREFIX``).
SKILL_MARK = SKILL_BODY_PREFIX

#: Rows the runtime injects with ``role: "user"``; none of them starts a turn.
_INJECTED_MARKS = (RECALL_MARK, CLOCK_MARK, SUMMARY_PREFIX, SKILL_MARK)


def skill_reload_note(name: str) -> str:
    """The line that stands in for a skill body a compaction removed."""
    return f"[skill {name} was loaded earlier; call skill again if needed]"


def _skill_name(message: dict) -> str | None:
    """The skill name of a loaded skill body row, else ``None``. Found by the
    row's role and the prefix the runtime itself writes, not by its text."""
    if message.get("role") != "user" or message.get(IDLE_DROP_KEY):
        return None
    content = message.get("content")
    if not isinstance(content, str) or not content.startswith(SKILL_MARK):
        return None
    name = content[len(SKILL_MARK) :].split("\n", 1)[0].strip()
    return name or None


def _skill_names(messages: list[dict], start: int = 0, end: int | None = None) -> list[str]:
    """Names of the skill bodies in ``messages[start:end]``, first seen first."""
    names: list[str] = []
    for message in messages[start:end]:
        name = _skill_name(message)
        if name and name not in names:
            names.append(name)
    return names


def automation_runs_note(count: int) -> str:
    """The line that stands in for the earlier automation runs a fired
    run's window leaves out."""
    runs = "run" if count == 1 else "runs"
    return (
        f"[{count} earlier automation {runs} of this chat are not shown. "
        "Their results are out of date. Do not repeat them: get the current "
        "state now.]"
    )


def _is_injected(message: dict) -> bool:
    content = message.get("content")
    return message.get("role") == "user" and isinstance(content, str) and content.startswith(
        _INJECTED_MARKS
    )


def _is_fired_prompt(message: dict) -> bool:
    """True for the prompt of a fired automation run
    (``automations.fired_prompt``: ``[automation <id> fired: <name>]``)."""
    content = message.get("content")
    if message.get("role") != "user" or not isinstance(content, str):
        return False
    if not content.startswith(AUTOMATION_MARK):
        return False
    first = content.split("\n", 1)[0]
    return " fired: " in first and first.endswith("]")


def _is_turn_start(message: dict) -> bool:
    # A steered row (the user wrote it while a run worked) belongs to the
    # run it was steered into: that run's tool rows must stay whole.
    return (
        message.get("role") == "user"
        and not _is_injected(message)
        and not is_steered(message)
    )


def _current_turn_start(messages: list[dict]) -> int:
    """Index of the newest prompt (a ``user`` row that is no injected row);
    0 when there is none. The loop passes it; a caller without it gets this."""
    for i in range(len(messages) - 1, -1, -1):
        if _is_turn_start(messages[i]):
            return i
    return 0


def _turn_spans(messages: list[dict], start: int, end: int) -> list[list[int]]:
    """``messages[start:end]`` cut into turns: each begins at a prompt and
    holds every row up to the next one. Rows before the first prompt form a
    turn of their own."""
    spans: list[list[int]] = []
    for i in range(start, end):
        if not spans or _is_turn_start(messages[i]):
            spans.append([i])
        else:
            spans[-1].append(i)
    return spans


def _conversation_rows(messages: list[dict], span: list[int]) -> list[dict]:
    """The conversation of one earlier turn: the prompt and the assistant's
    text answers. Tool calls, tool results, reasoning and injected rows stay
    out, so no call can lose its result."""
    rows: list[dict] = []
    for i in span:
        message = messages[i]
        role = message.get("role")
        if role == "user":
            if not _is_injected(message):
                rows.append(message)
        elif role == "assistant":
            content = message.get("content")
            if isinstance(content, str) and content.strip():
                rows.append({"role": "assistant", "content": content})
    return rows


def _is_browser_result(message: dict) -> bool:
    if message.get("role") != "tool" or message.get(IDLE_DROP_KEY):
        return False
    name = str(message.get("name") or "")
    return name.startswith("browser_") or "__browser_" in name


def _fold_browser_results(messages: list[dict], start: int, cfg: "LadderConfig") -> list[dict]:
    """Shorten the older browser results of the current task (from
    ``start``). The newest ``browser_keep`` stay whole; the rest are cut to
    ``browser_fold_tokens``, in blocks of ``browser_fold_step`` so the cached
    prefix is rewritten once per block. Same slots as the input."""
    if cfg.browser_fold_tokens <= 0:
        return messages
    indexes = [i for i in range(start, len(messages)) if _is_browser_result(messages[i])]
    foldable = len(indexes) - max(0, cfg.browser_keep)
    if foldable <= 0:
        return messages
    step = max(1, cfg.browser_fold_step)
    upto = (foldable // step) * step
    if upto <= 0:
        return messages
    out = messages
    for i in indexes[:upto]:
        folded = _truncate_content(messages[i].get("content"), cfg.browser_fold_tokens)
        if folded is None:
            continue
        if out is messages:
            out = list(messages)
        out[i] = {**messages[i], "content": folded}
    return out


def _row_tool_traffic(message: dict) -> int:
    role = message.get("role")
    if role == "tool":
        return estimate_message_tokens(message)
    if role == "assistant" and message.get("tool_calls"):
        return estimate_message_tokens({"role": "assistant", "tool_calls": message["tool_calls"]})
    return 0


def old_task_cut(messages: list[dict], start: int, turn_start: int, threshold: int) -> int:
    """Where the old-task rule cuts (bead chuk_chat-74ey): the tool traffic
    in ``messages[start:cut]`` is dropped. ``start`` when nothing is dropped.

    The cut sits at a task's prompt and moves in blocks. Walking the prompts
    in order, up to and including ``turn_start``, the cut moves to a prompt
    only when the tool traffic between the cut and that prompt holds at
    least ``threshold`` tokens. So the cut is a function of the stored rows
    alone (no clock, no ladder state), it is the same on every round of a
    task, and it moves at one task in many: the other tasks extend the
    previous payload byte for byte. The old tool traffic kept is below
    ``threshold`` after every move."""
    if threshold <= 0 or turn_start <= start:
        return start
    cut = start
    acc = 0
    end = min(turn_start, len(messages))
    for i in range(start, end + 1):
        if i == end or (i > start and _is_turn_start(messages[i])):
            if acc >= threshold:
                cut = i
                acc = 0
            if i == end:
                break
        acc += _row_tool_traffic(messages[i])
    return cut


def _tier1_saving(message: dict, cfg: "LadderConfig") -> int:
    """Tokens tier-1 truncation would take off this one row (0 when it
    fits). A function of the row alone."""
    if message.get(IDLE_DROP_KEY):
        return 0
    role = message.get("role")
    if role == "tool":
        content = message.get("content")
        if _is_dup_marker(content):
            return 0
        truncated = _truncate_content(content, cfg.max_tool_result_tokens)
        if truncated is None:
            return 0
        return max(
            0,
            estimate_message_tokens(message)
            - estimate_message_tokens({**message, "content": truncated}),
        )
    if role == "assistant" and _has_tool_calls(message):
        trimmed = _trim_tool_call_args(message, cfg.max_tool_arg_chars)
        if trimmed is None:
            return 0
        return max(0, estimate_message_tokens(message) - estimate_message_tokens(trimmed))
    return 0


def tier1_frontier(messages: list[dict], floor: int, cfg: "LadderConfig") -> int:
    """The tier-1 truncation frontier (bead chuk_chat-8i9z): rows before it
    are truncated, rows from it on are sent whole.

    The old rule truncated every row before the tail start. The tail is
    measured from the END, so in a multi-round task each round moved it past
    an earlier big result, that row changed in place, and the provider cache
    missed everything after it, on almost every round.

    The frontier is computed by replaying the history: for every prefix
    ``messages[:k]`` (each possible payload), the tail of that prefix is
    taken, and the frontier moves to the tail start only when the rows
    between the frontier and the tail would save at least
    ``cfg.tier1_step`` tokens. So:

    - it depends on the rows alone, never on wall clock or ladder state;
    - the frontier of a longer history replays the same steps first, so
      within a task it never moves back and a row's form changes at most
      once, in a step that cuts several rows together;
    - the rows left whole between frontier and tail save less than one step.

    A newest unit that does not fit the tail budget on its own is past the
    tail exemption (as in :func:`_tail_start`) and is cut when it is first
    sent, if it is big enough."""
    n = len(messages)
    if n == 0:
        return 0
    step = cfg.tier1_step
    budget = cfg.tail_budget
    floor = max(0, min(floor, n))
    # prefix sums of cost and of savings
    cost_sum = [0] * (n + 1)
    save_sum = [0] * (n + 1)
    for i, message in enumerate(messages):
        cost_sum[i + 1] = cost_sum[i] + _cost(message)
        save_sum[i + 1] = save_sum[i] + _tier1_saving(message, cfg)
    if save_sum[n] - save_sum[0] < step:
        return 0
    starts = _unit_starts(messages)
    start_costs = [cost_sum[s] for s in starts]
    frontier = 0
    seen_starts = 0
    for k in range(1, n + 1):
        while seen_starts < len(starts) and starts[seen_starts] < k:
            seen_starts += 1
        # The tail start of the prefix messages[:k]: the oldest unit start
        # whose units up to k fit the budget; k when not even the newest
        # unit fits (no exemption then).
        idx = bisect.bisect_left(start_costs, cost_sum[k] - budget, 0, seen_starts)
        exempt = starts[idx] if idx < seen_starts else k
        exempt = max(min(floor, k), exempt)
        if exempt > frontier and save_sum[exempt] - save_sum[frontier] >= step:
            frontier = exempt
    return frontier


def _idle_marks(messages: list[dict], head_end: int, cut: int) -> tuple[list[dict], int]:
    """Drop the tool traffic in ``messages[head_end:cut]`` (the idle rule).

    A tool result and an assistant turn that only called tools are flagged
    with :data:`IDLE_DROP_KEY` (same slot, content kept for back-references);
    an assistant turn with text keeps the text and loses its ``tool_calls``.
    Calls and results go together, so no orphan is ever left. Returns the new
    list and how many messages changed."""
    if cut <= head_end:
        return messages, 0
    out = list(messages)
    changed = 0
    for i in range(head_end, min(cut, len(messages))):
        message = messages[i]
        role = message.get("role")
        if role == "tool":
            out[i] = {**message, IDLE_DROP_KEY: True}
            changed += 1
        elif role == "assistant" and message.get("tool_calls"):
            text = message.get("content")
            if isinstance(text, str) and text.strip():
                out[i] = {k: v for k, v in message.items() if k != "tool_calls"}
            else:
                out[i] = {**message, IDLE_DROP_KEY: True}
            changed += 1
    return out, changed


# -- background summaries -------------------------------------------------------


class BackgroundSummaries:
    """Process-wide bookkeeping of the background summary jobs (cowork-z9mo).

    At most one job per ``(store, session)``: a second request while one runs
    is refused, and the caller goes on with what it has. Every finished job
    bumps the key's generation, which tells a live ladder to re-read the
    stored summary before its next pass."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._running: dict[tuple, threading.Thread] = {}
        self._generation: dict[tuple, int] = {}

    def running(self, key: tuple) -> bool:
        with self._lock:
            thread = self._running.get(key)
            return thread is not None and thread.is_alive()

    def generation(self, key: tuple) -> int:
        with self._lock:
            return self._generation.get(key, 0)

    def start(self, key: tuple, job: Callable[[], None]) -> bool:
        """Run ``job`` on a daemon thread unless one already runs for ``key``."""

        def body() -> None:
            try:
                job()
            except Exception:  # noqa: BLE001 — a background job never raises
                logger.warning("background summary failed", exc_info=True)
            finally:
                with self._lock:
                    self._generation[key] = self._generation.get(key, 0) + 1
                    if self._running.get(key) is threading.current_thread():
                        del self._running[key]

        with self._lock:
            current = self._running.get(key)
            if current is not None and current.is_alive():
                return False
            thread = threading.Thread(target=body, name="agents-context-summary", daemon=True)
            self._running[key] = thread
        thread.start()
        return True

    def wait(self, key: tuple, timeout: float | None = None) -> bool:
        """Block until the job for ``key`` ends (tests, shutdown). True when
        none runs any more."""
        with self._lock:
            thread = self._running.get(key)
        if thread is None:
            return True
        thread.join(timeout)
        return not thread.is_alive()


_BACKGROUND = BackgroundSummaries()


def background_summaries() -> BackgroundSummaries:
    """The process-wide :class:`BackgroundSummaries`."""
    return _BACKGROUND


#: The row that stands in for a middle the aux summary could not fold
#: (CHAT-181, idea 16). Starts with the summary prefix, so the ladder and the
#: replay treat it as an injected row, never as a user turn.
TRIM_MARKER = (
    "Earlier messages were removed to fit the context window. A summary "
    "could not be made. Ask the user if you need something from them."
)

#: After a failed or useless aux summary, the blocking path does not call the
#: aux model again for this many seconds: it trims instead (Hermes'
#: cooldown). A dead aux model must not cost a timeout on every round.
SUMMARY_FAILURE_COOLDOWN_S = 120.0

#: A summary shorter than this is no summary (an empty reply, "OK", "...").
MIN_SUMMARY_CHARS = 4

#: A summary must be clearly smaller than what it replaces (research item 7,
#: deepseek-harness rejects a summary that is not smaller): at most this
#: share of the replaced text (the transcript slice plus the summary it
#: updates). Measured in characters, the same scale on both sides.
SUMMARY_MAX_RATIO = 0.5
#: ... but a short slice may still take a summary up to this many characters
#: (the fixed template alone is about 150), never more than
#: :data:`SUMMARY_SMALL_RATIO` of the replaced text.
SUMMARY_FLOOR_CHARS = 1200
SUMMARY_SMALL_RATIO = 0.9


def summary_limit(transcript: str, previous: str | None = None) -> int:
    """The longest summary that may replace ``transcript`` (and the
    ``previous`` summary it updates), in characters."""
    replaced = len(transcript or "") + len(previous or "")
    return int(
        max(
            SUMMARY_MAX_RATIO * replaced,
            min(SUMMARY_FLOOR_CHARS, SUMMARY_SMALL_RATIO * replaced),
            MIN_SUMMARY_CHARS,
        )
    )


def summary_is_junk(summary: str | None, transcript: str, previous: str | None = None) -> bool:
    """True when an aux summary cannot stand in for the transcript: empty,
    too short to say anything, or not clearly smaller than what it replaces
    (:func:`summary_limit`; a runaway reply would grow the context it should
    shrink). Checked by size only, never by what the text says."""
    text = (summary or "").strip()
    if len(text) < MIN_SUMMARY_CHARS:
        return True
    return len(text) > summary_limit(transcript, previous)


def summarize_checked(
    summarizer: "Summarizer", transcript: str, previous: str | None
) -> tuple[str, bool]:
    """Ask ``summarizer`` for a summary, and once more when the first one is
    junk (:func:`summary_is_junk`). Returns ``(summary, junk)``: ``junk`` is
    True when the second answer was junk too; the caller then falls back.
    The output is redacted. An exception of the first call propagates; one
    of the retry counts as junk (the first answer was junk already)."""
    summary = redact_secrets(summarizer.summarize(transcript, previous) or "").strip()
    if not summary_is_junk(summary, transcript, previous):
        return summary, False
    logger.info(
        "context ladder: aux summary unusable (%d chars, limit %d); asking once more",
        len(summary),
        summary_limit(transcript, previous),
    )
    try:
        again = redact_secrets(summarizer.summarize(transcript, previous) or "").strip()
    except Exception:  # noqa: BLE001 — the retry is a bonus, junk stays junk
        logger.warning("context ladder: aux summary retry failed", exc_info=True)
        return summary, True
    if summary_is_junk(again, transcript, previous):
        return again or summary, True
    return again, False


def _trim_message(previous: str | None = None) -> dict:
    """The marker row of a deterministic trim, with the last good summary in
    front when there is one."""
    content = SUMMARY_PREFIX + (f"{previous}\n\n" if previous else "") + TRIM_MARKER
    return {"role": "user", "content": content}


def _summary_message(summary: str, skills: list[str] | tuple[str, ...] = ()) -> dict:
    """The summary row. ``skills`` are the skill bodies the summary folded
    away; each gets a reload note, so the model knows to load it again
    (the aux summary may well drop the instructions)."""
    content = SUMMARY_PREFIX + summary
    if skills:
        content += "\n\n" + "\n".join(skill_reload_note(name) for name in skills)
    return {"role": "user", "content": content}


def _covers_more(row: dict, source: list[dict], head_end: int, upto: int) -> bool:
    """True when a stored summary row is a newer, valid one than a background
    result covering ``source[head_end:upto]``: it covers more, and either it
    came from a longer history or its digest matches this one."""
    row_upto = row.get("summarized_upto")
    if not isinstance(row_upto, int) or row_upto <= upto:
        return False
    if row_upto > len(source):
        return True
    return _prefix_digest(source, head_end, row_upto) == row.get("prefix_digest")


def expand_back_references(messages: list[dict]) -> list[dict]:
    """Resolve every dedup marker back to the content it points at.

    This is what makes tier-1 dedup **lossless**: the omitted bytes are not gone,
    they are one hop away in the same list. Used by tests to prove it and by the
    ladder itself to repair a marker whose target was later summarized away.
    """
    out: list[dict] = []
    for message in messages:
        content = message.get("content")
        if not _is_dup_marker(content):
            out.append(message)
            continue
        index = content.get(DUP_KEY)
        if not isinstance(index, int) or not (0 <= index < len(messages)):
            out.append(message)
            continue
        clone = dict(message)
        clone["content"] = messages[index].get("content")
        out.append(clone)
    return out


# -- pair-safe boundaries -----------------------------------------------------


def _has_tool_calls(message: dict) -> bool:
    return bool(message.get("tool_calls"))


def _unit_starts(messages: list[dict]) -> list[int]:
    """Indices where an atomic *unit* begins.

    A unit is one non-tool message plus every tool result that follows it — i.e.
    an assistant ``tool_calls`` turn welded to its results. Boundaries are only
    ever drawn between units, which is what makes "never split a call from its
    result" a property of the data model rather than a check bolted on
    afterwards.
    """
    return [i for i, m in enumerate(messages) if m.get("role") != "tool"]


def _head_end(messages: list[dict], head_messages: int) -> int:
    """Head boundary, snapped forward to the next unit boundary so a verbatim
    head never ends between an assistant tool call and its result."""
    end = min(max(0, head_messages), len(messages))
    while end < len(messages) and messages[end].get("role") == "tool":
        end += 1
    return end


def _tail_start(messages: list[dict], budget: int) -> tuple[int, int]:
    """Tail boundary by **token budget**, in whole units.

    Returns ``(tail_start, exempt_start)``. Units are taken from the end while
    they fit the budget, so the tail is pair-safe by construction and holds its
    budget. If not even the newest unit fits — one 200k-token build log — the
    newest unit is still kept (the model needs the result it just received) but
    ``exempt_start`` is set past it, so tier 1 truncates it like any other
    oversized output instead of blowing the budget.
    """
    starts = _unit_starts(messages)
    if not starts:
        return len(messages), len(messages)

    bounds = starts + [len(messages)]
    used = 0
    chosen = len(messages)
    for k in range(len(starts) - 1, -1, -1):
        unit = messages[bounds[k] : bounds[k + 1]]
        cost = sum(_cost(m) for m in unit)
        if used + cost > budget:
            break
        used += cost
        chosen = bounds[k]
    if chosen < len(messages):
        return chosen, chosen
    # Nothing fit: keep the newest unit, but do not exempt it from truncation.
    return starts[-1], len(messages)


# -- the ladder ---------------------------------------------------------------


@dataclass
class ContextLadder:
    """The cost ladder. One instance per run; it carries the summary state.

    Stateless with respect to message identity — :meth:`compress` runs on the
    full append-only history every round and rebuilds its output from scratch, so
    a compressed payload is never persisted and a bug can never corrupt the
    stored transcript.
    """

    config: LadderConfig = field(default_factory=LadderConfig)
    summarizer: Summarizer | None = None
    #: Fired with every NEW tier-2/3 summary text, after it replaced the middle
    #: of the live context. The memory layer keeps its facts (§12), so what left
    #: the window is still recallable. Best-effort: a raising hook is swallowed.
    #: A background summary fires it on the background thread.
    on_summary: Callable[[str], None] | None = None
    #: Keeps the summary across runs of one session (see :class:`SummaryStore`).
    #: Used only when :meth:`prepare` is given a ``session_id``.
    summary_store: SummaryStore | None = None
    #: Builds a private summarizer for one background job (cowork-z9mo). Set
    #: together with a :attr:`summary_store` and a session, a needed summary is
    #: made off the turn path; unset, the ladder blocks on :attr:`summarizer`
    #: exactly as before. The job closes what it built (``close()``).
    summarizer_factory: Callable[[], Summarizer] | None = None
    #: The short history window of a fired automation run (bead
    #: chuk_chat-kq1g, :meth:`_automation_window`). ``None`` (the default)
    #: decides per pass: the window is used when the current turn's prompt
    #: is a fired automation prompt (``automations.fired_prompt``, which the
    #: host writes for every fired schedule, watcher and mail trigger). A
    #: user's chat turn never starts with it. ``False`` forces the full
    #: ladder, ``True`` the window.
    automation_window: bool | None = None
    #: Fired (per pass) with the name of each skill whose body the pass left
    #: out of the payload (a summary folded it away, an automation window did
    #: not keep it). The runtime wires ``SkillLibrary.forget``, so a ``skill``
    #: call after the reload note sends the body again.
    on_skill_dropped: Callable[[str], None] | None = None

    _summary: str | None = field(default=None, init=False, repr=False)
    _summarized_upto: int = field(default=0, init=False, repr=False)
    # monotonic time of the last failed or junk blocking aux summary
    # (CHAT-181): inside SUMMARY_FAILURE_COOLDOWN_S the ladder trims instead.
    _aux_failed_at: float | None = field(default=None, init=False, repr=False)
    # Digest of the scrubbed input slice ``[head_end:_summarized_upto]`` that
    # ``_summary`` covers. ``None`` = not checked against a history yet.
    _summary_digest: str | None = field(default=None, init=False, repr=False)
    _session_id: int | None = field(default=None, init=False, repr=False)
    # Background generation of this session when the summary was last read
    # from the store. A newer generation means a job wrote a fresher one.
    _loaded_generation: int = field(default=0, init=False, repr=False)
    _calibration: float = field(default=1.0, init=False, repr=False)
    # Tokens the idle/stale passes removed without flagging, this pass.
    _decision_extra: int = field(default=0, init=False, repr=False)
    _last_estimate: int = field(default=0, init=False, repr=False)
    # (tier that ran, ratio saved) per pass — the tier matters, see _thrashing.
    _pass_savings: list[tuple[int, float]] = field(
        default_factory=list, init=False, repr=False
    )
    _last_stats: CompressionStats = field(
        default_factory=CompressionStats, init=False, repr=False
    )
    # One-shot: the next pass compacts whatever the pressure says (the
    # provider refused the request as too long, research item 18).
    _force_next: bool = field(default=False, init=False, repr=False)

    # -- observation ------------------------------------------------------

    @property
    def summary(self) -> str | None:
        return self._summary

    @property
    def last_stats(self) -> CompressionStats:
        return self._last_stats

    @property
    def calibration(self) -> float:
        return self._calibration

    def record_usage(self, usage: dict | None) -> None:
        """Feed back the backend's ``usage`` frame.

        Only ``prompt_tokens`` is read. The value is not used as the pressure
        directly (it lags by whatever was appended since the call) but as a
        calibration ratio against the estimate of the payload that produced it,
        so the estimator tracks the provider's real tokenizer.
        """
        observed = prompt_tokens_from_usage(usage)
        if observed is None or observed <= 0 or self._last_estimate <= 0:
            return
        self._calibration = observed / self._last_estimate

    def force_compact(self) -> None:
        """Make the next :meth:`prepare` compact now, whatever the estimate
        says: the provider refused the last request because it was over the
        model's context window (``model_retry.is_context_overflow``). The
        estimate was wrong, so the pass summarizes (blocking, no deferral)
        with half the usual verbatim tail, or trims when no summary can be
        had. One pass only."""
        self._force_next = True

    # -- entry point ------------------------------------------------------

    def prepare(
        self,
        messages: list[dict],
        *,
        session_id: int | None = None,
        timestamps: list[float] | None = None,
        turn_start: int | None = None,
    ) -> list[dict]:
        """The loop's one call: scrub stale reasoning, then compress under
        pressure. Returns the message list to send.

        ``session_id`` names the stored session ``messages`` came from. With a
        :attr:`summary_store`, the session's last summary is picked up on the
        first call and every new one is written back, so the next run does not
        pay the aux model again for a middle that did not change.

        ``timestamps`` are the stored ``created_at`` of ``messages`` (same
        length); they drive the idle rule (:func:`idle_cut`). ``turn_start``
        is the index of the current task's prompt; injected rows of earlier
        tasks before it are dropped or collapsed (:func:`_stale_marks`)."""
        if session_id is not None and session_id != self._session_id:
            self._bind_session(session_id)
        scrubbed = scrub_history(messages)
        current = turn_start if turn_start else _current_turn_start(scrubbed)
        if self._wants_automation_window(scrubbed, current):
            out = self._automation_window(scrubbed, current)
        else:
            cut = idle_cut(scrubbed, timestamps, self.config.idle_drop_seconds)
            out = self.compress(scrubbed, idle_cut=cut, turn_start=turn_start or 0)
        self._last_estimate = self._measure(out)
        self._report_dropped_skills(scrubbed, out)
        return out

    def _report_dropped_skills(self, before: list[dict], after: list[dict]) -> None:
        """Tell :attr:`on_skill_dropped` about every skill whose body was in
        the history but is not in the payload any more, so the next ``skill``
        call sends the body again instead of ``already_active``."""
        hook = self.on_skill_dropped
        if hook is None:
            return
        kept = set(_skill_names(after))
        for name in _skill_names(before):
            if name in kept:
                continue
            try:
                hook(name)
            except Exception:  # noqa: BLE001 — a hook must never break a turn
                logger.warning("context ladder: on_skill_dropped failed", exc_info=True)

    # -- fired automation runs (bead chuk_chat-kq1g / chuk_chat-n69s) ------

    def _wants_automation_window(self, messages: list[dict], turn_start: int) -> bool:
        if not self.config.enabled or self.automation_window is False:
            return False
        if not (0 < turn_start < len(messages)):
            return False
        if self.automation_window:
            return True
        return _is_fired_prompt(messages[turn_start])

    def _automation_window(self, messages: list[dict], turn_start: int) -> list[dict]:
        """The payload of a fired automation run: the leading system rows,
        the cached summary (only when it still covers this history; no aux
        call is ever made here), the newest conversation turns that fit
        ``automation_history_tokens`` (user text and assistant answers, no
        tool traffic, no injected rows), a note on the earlier automation
        runs left out, and the current turn verbatim.

        Why: an hourly check used to send the whole chat (25-53k tokens after
        the ladder), growing with every run, and the model often answered
        from the previous runs' results instead of checking again. A fired
        run is a fresh observation; it needs the user's instructions, not
        the earlier answers. Rows are selected by role and by the markers the
        runtime itself writes, never by what an answer says."""
        cfg = self.config
        before = self._measure(messages)
        stats = CompressionStats(
            tier=0,
            pressure=self._pressure(before),
            tokens_before=before,
            tokens_after=before,
            automation_window=True,
        )
        head_end = min(_head_end(messages, cfg.head_messages), turn_start)
        system_end = 0
        while system_end < turn_start and messages[system_end].get("role") == "system":
            system_end += 1

        self._refresh_from_background()
        self._check_summary(messages, head_end)
        budget = max(0, cfg.automation_history_tokens)
        prefix: list[dict] = []
        history_start = system_end
        summary = self._summary
        noted: list[str] = []
        if summary and head_end < self._summarized_upto <= turn_start:
            message = _summary_message(summary)
            cost = estimate_message_tokens(message)
            if cost > budget:
                message = {
                    **message,
                    "content": _truncate_str(message["content"], budget * _CHARS_PER_TOKEN),
                }
            noted = _skill_names(messages, head_end, self._summarized_upto)
            if noted:
                # After the cut, so a long summary cannot cut the notes off.
                message = {
                    **message,
                    "content": message["content"]
                    + "\n\n"
                    + "\n".join(skill_reload_note(name) for name in noted),
                }
            cost = estimate_message_tokens(message)
            prefix.append(message)
            budget = max(0, budget - cost)
            history_start = self._summarized_upto

        kept: list[list[dict]] = []
        omitted = 0
        stop = False
        for turn in reversed(_turn_spans(messages, history_start, turn_start)):
            if not _is_turn_start(messages[turn[0]]):
                # The rest of a turn whose prompt is in the summary: what it
                # answered (maybe an earlier run) is unknown here, so it stays
                # out.
                continue
            if _is_fired_prompt(messages[turn[0]]):
                omitted += 1
                continue
            if stop:
                continue
            rows = _conversation_rows(messages, turn)
            if not rows:
                continue
            cost = sum(estimate_message_tokens(m) for m in rows)
            if len(kept) >= cfg.automation_history_turns or cost > budget:
                # Keep the window contiguous: no older turn past a gap. Go on
                # only to count the earlier runs for the note.
                stop = True
                continue
            kept.append(rows)
            budget -= cost

        out = list(messages[:system_end]) + prefix
        for rows in reversed(kept):
            out.extend(rows)
        # Skill bodies are injected rows: the window never keeps them. Each
        # one left out gets a reload note (the summary carries its own).
        skipped = [
            name
            for name in _skill_names(messages, system_end, turn_start)
            if name not in noted
        ]
        if skipped:
            out.append(
                {"role": "user", "content": "\n".join(skill_reload_note(n) for n in skipped)}
            )
        if omitted:
            out.append({"role": "user", "content": automation_runs_note(omitted)})
        current = _fold_browser_results(list(messages), turn_start, cfg)
        out.extend(current[turn_start:])
        # Tier 1 only (deterministic, no aux call, no summary state): a run
        # with many tool rounds still gets its older tool results truncated;
        # the newest unit stays whole. Never compress() here: that would
        # persist a summary digest computed against window indices.
        out = self._tier1(out, system_end)
        stats.automation_runs_omitted = omitted
        stats.tokens_after = self._measure(out)
        self._last_stats = stats
        return out

    def plan_ahead(self, messages: list[dict], *, session_id: int) -> bool:
        """After a run (cowork-z9mo): if the next turn would need a new
        summary, start it now on a background thread, so the next turn only
        loads it from the store. ``messages`` are the stored rows exactly as
        :meth:`prepare` would get them. Never blocks; True when a job started.

        The trigger is the tier-2 threshold minus ``plan_headroom``: the next
        turn adds at least a user message, and a summary refreshed a little
        early costs a cheap background call, never the user's time."""
        cfg = self.config
        if not cfg.enabled or self.summarizer_factory is None or self.summary_store is None:
            return False
        if session_id != self._session_id:
            self._bind_session(session_id)
        scrubbed = scrub_history(messages)
        head_end = _head_end(scrubbed, cfg.head_messages)
        self._refresh_from_background()
        self._check_summary(scrubbed, head_end)
        raw_tail_start, _ = _tail_start(scrubbed, cfg.tail_budget)
        tail_start = max(head_end, raw_tail_start)
        if tail_start <= head_end:
            return False
        working = self._tier1(scrubbed, head_end)
        trigger = cfg.tier2_threshold - cfg.plan_headroom
        if self._pressure(self._measure(working)) < trigger:
            return False
        slice_start, previous = self._slice_start(head_end, tail_start)
        new_slice = working[slice_start:tail_start]
        if not new_slice:
            return False
        if previous:
            kept = (
                working[:head_end]
                + [_summary_message(previous, _skill_names(working, head_end, slice_start))]
                + working[slice_start:]
            )
            if self._pressure(self._measure(kept)) < trigger:
                return False
        return self._schedule(scrubbed, working, head_end, slice_start, tail_start, previous)

    def wait_background(self, timeout: float | None = None) -> bool:
        """Block until this session's background summary job (if any) ends.
        For tests and an orderly shutdown; a turn never calls it."""
        if self.summary_store is None or self._session_id is None:
            return True
        return background_summaries().wait(self._job_key(), timeout)

    def _bind_session(self, session_id: int) -> None:
        self._session_id = session_id
        self._summary = None
        self._summarized_upto = 0
        self._summary_digest = None
        self._loaded_generation = background_summaries().generation(self._job_key())
        self._load_from_store()

    def _load_from_store(self) -> None:
        if self.summary_store is None or self._session_id is None:
            return
        try:
            row = self.summary_store.load_context_summary(self._session_id)
        except Exception:  # noqa: BLE001 — a cache miss, never a failed turn
            logger.warning(
                "context ladder: loading the stored summary for session %s failed",
                self._session_id,
                exc_info=True,
            )
            row = None
        if not row:
            return
        summary = row.get("summary")
        upto = row.get("summarized_upto")
        digest = row.get("prefix_digest")
        if isinstance(summary, str) and summary and isinstance(upto, int) and upto > 0 and digest:
            self._summary = summary
            self._summarized_upto = upto
            self._summary_digest = str(digest)

    def _job_key(self) -> tuple:
        store = self.summary_store
        where = getattr(store, "_path", None) or id(store)
        return (where, self._session_id)

    def _refresh_from_background(self) -> None:
        """A background job finished since the summary was read: take the
        stored one (it is the newest; this ladder persists its own too)."""
        if self.summary_store is None or self._session_id is None:
            return
        generation = background_summaries().generation(self._job_key())
        if generation == self._loaded_generation:
            return
        self._loaded_generation = generation
        self._load_from_store()

    def _can_defer(self) -> bool:
        return (
            self.summarizer_factory is not None
            and self.summary_store is not None
            and self._session_id is not None
        )

    def _persist_summary(self, messages: list[dict], head_end: int) -> None:
        self._summary_digest = _prefix_digest(messages, head_end, self._summarized_upto)
        if self.summary_store is None or self._session_id is None or not self._summary:
            return
        try:
            self.summary_store.save_context_summary(
                self._session_id,
                summary=self._summary,
                summarized_upto=self._summarized_upto,
                prefix_digest=self._summary_digest,
            )
        except Exception:  # noqa: BLE001 — losing the cache costs time, not data
            logger.warning(
                "context ladder: storing the summary for session %s failed",
                self._session_id,
                exc_info=True,
            )

    def _check_summary(self, messages: list[dict], head_end: int) -> None:
        """Drop a summary that no longer covers ``messages``: a shorter history
        (a different run), or a persisted summary whose slice changed under it
        (a regenerate, an edited row). The next pass makes a fresh one."""
        if self._summary is None:
            return
        upto = self._summarized_upto
        if len(messages) < upto or (
            self._summary_digest is not None
            and _prefix_digest(messages, head_end, upto) != self._summary_digest
        ):
            self._summary = None
            self._summarized_upto = 0
            self._summary_digest = None

    # -- measurement ------------------------------------------------------

    def _measure(self, messages: list[dict]) -> int:
        """What ``messages`` cost as sent (flagged messages are free)."""
        return sum(_cost(m) for m in messages) + self.config.tool_schema_tokens

    def _measure_all(self, messages: list[dict]) -> int:
        """Flagged messages count too."""
        return estimate_messages_tokens(messages) + self.config.tool_schema_tokens

    def _decision_size(self, messages: list[dict]) -> int:
        """The size the tier decisions use: as if the idle rule and the stale
        row pass had not run, so they can only make the payload smaller."""
        return self._measure_all(messages) + self._decision_extra

    def _pressure(self, tokens: int) -> float:
        return (tokens * self._calibration) / self.config.effective_input_budget

    def _thrashing(self, intended_tier: int) -> bool:
        """True when the last ``thrash_window`` passes each saved less than
        ``thrash_min_savings`` — *at this tier or higher*.

        The tier check is what keeps the guard from misfiring: two lean tier-1
        passes say nothing about whether the tier-2 summary would pay off, so
        they must not lock out an escalation that has never been tried.
        """
        cfg = self.config
        if cfg.thrash_window <= 0 or len(self._pass_savings) < cfg.thrash_window:
            return False
        recent = self._pass_savings[-cfg.thrash_window :]
        return all(
            tier >= intended_tier and saved < cfg.thrash_min_savings
            for tier, saved in recent
        )

    # -- the ladder proper -------------------------------------------------

    def compress(
        self, messages: list[dict], *, idle_cut: int = 0, turn_start: int = 0
    ) -> list[dict]:
        cfg = self.config
        before = self._measure(messages)
        stats = CompressionStats(tier=0, pressure=0.0, tokens_before=before, tokens_after=before)

        if not cfg.enabled:
            stats.pressure = self._pressure(before)
            stats.skipped_reason = "disabled"
            self._last_stats = stats
            return messages

        head_end = _head_end(messages, cfg.head_messages)
        # The idle rule and the stale injected rows first. Flagged messages
        # keep their slot until the end, so every index below is an input
        # index. They only ever REMOVE from the payload: every tier decision
        # below is made on the unflagged size (``_measure_all``), so the
        # result is never larger than without them (a drop that lowered the
        # pressure under tier 2 left the whole middle verbatim).
        tool_cut = idle_cut
        if cfg.old_task_tools_drop_tokens > 0 and turn_start > max(idle_cut, head_end):
            tool_cut = max(
                idle_cut,
                old_task_cut(
                    messages,
                    max(idle_cut, head_end),
                    turn_start,
                    cfg.old_task_tools_drop_tokens,
                ),
            )
        marked, stats.idle_dropped = _idle_marks(messages, head_end, tool_cut)
        marked, stale = _stale_marks(marked, head_end, turn_start, recall_end=idle_cut)
        stats.idle_dropped += stale
        marked = _fold_browser_results(marked, max(head_end, turn_start), cfg)
        # What the two passes shrank without flagging (a collapsed payload, a
        # turn that lost its tool calls); added back for the tier decisions.
        self._decision_extra = max(0, self._measure_all(messages) - self._measure_all(marked))
        pressure = self._pressure(self._measure_all(messages))
        stats.pressure = pressure
        force = self._force_next
        self._force_next = False

        if pressure < cfg.tier1_threshold and not force:
            stats.skipped_reason = "below_threshold"
            return self._finish(marked, stats, record=False)
        intended_tier = (
            2 if self.summarizer is not None and pressure >= cfg.tier2_threshold else 1
        )
        if not force and self._thrashing(intended_tier):
            # Tier 1 still runs: it is free, and switching it off would put
            # the truncated rows back whole, a prefix-cache miss and more
            # tokens on every later round. Only the aux attempt is skipped.
            stats.skipped_reason = "anti_thrash"
            stats.tier = 1
            working = self._tier1(marked, head_end)
            return self._finish(working, stats, record=False)

        # A background job may have written a fresher summary since this
        # ladder read it; then check that the summary still covers this
        # history (a shorter or changed one means it does not).
        self._refresh_from_background()
        self._check_summary(messages, head_end)

        tail_budget = cfg.tail_budget // 2 if force else cfg.tail_budget
        raw_tail_start, _ = _tail_start(marked, tail_budget)
        tail_start = max(head_end, raw_tail_start)

        # -- tier 1: deterministic, no LLM ---------------------------------
        working = self._tier1(marked, head_end)
        stats.tier = 1

        if force and self.summarizer is None and tail_start > head_end:
            # Over the window and no aux model: the deterministic trim.
            stats.summary_fallback = "forced_trim"
            working = self._deterministic_trim(working, head_end, tail_start, self._summary)
            return self._finish(working, stats, record=True)

        # -- tier 2/3: aux-model summary of the middle ---------------------
        had_summary = self._summary is not None
        if (
            self.summarizer is not None
            and (force or self._pressure(self._decision_size(working)) >= cfg.tier2_threshold)
            and tail_start > head_end
        ):
            covered = (self._summary, self._summarized_upto)
            summarized = self._summarize_middle(
                working, head_end, tail_start, source=messages, stats=stats, force=force
            )
            if summarized is not None:
                working = summarized
                stats.tier = 3 if had_summary else 2
            if (self._summary, self._summarized_upto) != covered:
                # A new summary was paid for: remember what it covers (on the
                # scrubbed input, which tier 1 has not touched) and keep it.
                self._persist_summary(messages, head_end)

        return self._finish(working, stats, record=True)

    def _finish(self, working: list[dict], stats: CompressionStats, *, record: bool) -> list[dict]:
        """Remove what the idle rule flagged, keep back-references valid, and
        close the pass's stats."""
        out = working
        if any(m.get(IDLE_DROP_KEY) for m in working):
            out = self._repair_dangling_refs(
                [m for m in working if not m.get(IDLE_DROP_KEY)], working
            )
        stats.tokens_after = self._measure(out)
        self._last_stats = stats
        if record:
            self._pass_savings.append((stats.tier, stats.saved_ratio))
        return out

    # -- tier 1 -----------------------------------------------------------

    def _tier1(self, messages: list[dict], floor: int = 0) -> list[dict]:
        """Deterministic pass. Rows before the :func:`tier1_frontier` are
        truncated; the rows from it on stay byte-exact, the newest work above
        all, because that is what the model is reasoning about right now. The
        frontier moves in steps, so a row's form does not change from one
        round to the next (bead chuk_chat-8i9z). ``floor`` is the lowest
        exemption start (the head). Dedup applies everywhere, since it is
        lossless. Returns ``messages`` itself when nothing changed."""
        cfg = self.config
        exempt_start = tier1_frontier(messages, floor, cfg)
        out: list[dict] = []
        seen: dict[str, int] = {}
        changed = False
        for i, message in enumerate(messages):
            role = message.get("role")
            in_tail = i >= exempt_start

            if message.get(IDLE_DROP_KEY):
                # Never sent: neither a dedup target nor worth truncating.
                out.append(message)
                continue

            if role == "tool":
                content = message.get("content")
                canonical = _canonical(content)
                # Dedup is lossless and therefore also safe inside the tail.
                if len(canonical) >= cfg.dedup_min_chars:
                    key = _digest(canonical)
                    first = seen.get(key)
                    if first is not None:
                        clone = dict(message)
                        clone["content"] = {
                            DUP_KEY: first,
                            "note": (
                                f"identical to the result at message #{first}; "
                                "omitted to save context"
                            ),
                            "bytes": len(canonical),
                        }
                        out.append(clone)
                        changed = True
                        continue
                    seen[key] = i
                if not in_tail:
                    truncated = _truncate_content(
                        content, cfg.max_tool_result_tokens
                    )
                    if truncated is not None:
                        clone = dict(message)
                        clone["content"] = truncated
                        out.append(clone)
                        changed = True
                        continue
                out.append(message)
                continue

            if role == "assistant" and _has_tool_calls(message) and not in_tail:
                trimmed = _trim_tool_call_args(message, cfg.max_tool_arg_chars)
                if trimmed is not None:
                    out.append(trimmed)
                    changed = True
                else:
                    out.append(message)
                continue

            out.append(message)
        return out if changed else messages

    # -- tier 2 / 3 -------------------------------------------------------

    def _slice_start(self, head_end: int, tail_start: int) -> tuple[int, str | None]:
        """Where the not-yet-summarized slice begins, and the summary before it.
        Tier 3: only the slice that has aged since the last pass is sent; the
        rest is already represented by the existing summary.

        The verbatim part after the summary starts exactly where the summary
        ends, also when the tail budget reaches back past that point (bead
        chuk_chat-b61u). That happens after the idle rule: dropped tool rows
        cost nothing, so the budget reaches far back. The start used to be
        ``min(summarized_upto, tail_start)``, and ``tail_start`` is measured
        from the END of the history: each new turn moved it forward, the
        oldest verbatim rows fell out right after the summary, and the
        provider's prefix cache lost everything after the summary on almost
        every turn. Rows before ``summarized_upto`` are in the summary; only a
        new summary moves this start."""
        previous = self._summary
        if previous and self._summarized_upto > head_end:
            return self._summarized_upto, previous
        return head_end, previous

    def _summarize_middle(
        self,
        messages: list[dict],
        head_end: int,
        tail_start: int,
        *,
        source: list[dict] | None = None,
        stats: CompressionStats | None = None,
        force: bool = False,
    ) -> list[dict] | None:
        assert self.summarizer is not None
        cfg = self.config
        slice_start, previous = self._slice_start(head_end, tail_start)

        new_slice = messages[slice_start:tail_start]
        head = messages[:head_end]
        kept: list[dict] | None = None
        if previous:
            # Tier 3 is paid only when it is needed. While the summary plus the
            # newly-aged slice (sent verbatim) plus the tail is still under the
            # tier-2 threshold, the summary is reused as it is: the model sees
            # more of the conversation, not less, and the turn does not block on
            # the aux model for a slice of a few messages. Without this, every
            # round that moved the tail by one unit paid a blocking aux call
            # (bead chuk_chat-p5xm).
            kept = (
                head
                + [_summary_message(previous, _skill_names(messages, head_end, slice_start))]
                + messages[slice_start:]
            )
            if not force and (
                not new_slice or self._pressure(self._decision_size(kept)) < cfg.tier2_threshold
            ):
                return self._repair_dangling_refs(kept, messages)
        if not new_slice:
            if force:
                # Nothing new to fold, and still too long: trim.
                if stats is not None:
                    stats.summary_fallback = "forced_trim"
                return self._deterministic_trim(messages, head_end, tail_start, previous)
            return None

        if self._can_defer() and source is not None and not force:
            # cowork-z9mo: the summary is made in the background and the turn
            # goes on with what it has, as long as that fits the hard ceiling.
            candidate = kept if kept is not None else messages
            pressure = self._pressure(self._measure(candidate))
            if pressure < cfg.hard_threshold:
                self._schedule(source, messages, head_end, slice_start, tail_start, previous)
                if stats is not None:
                    stats.deferred = True
                if kept is not None:
                    return self._repair_dangling_refs(kept, messages)
                return None
            logger.warning(
                "context ladder: blocking aux summary for session %s: the payload "
                "without it is at %.0f%% of the input budget (hard ceiling %.0f%%)",
                self._session_id,
                pressure * 100,
                cfg.hard_threshold * 100,
            )
        if stats is not None:
            stats.blocking_aux = True

        # Redact BEFORE the transcript leaves the machine, and redact what
        # comes back. The model is asked to redact too, but is not trusted to.
        transcript = redact_secrets(render_transcript(new_slice))
        if self._in_aux_cooldown():
            if stats is not None:
                stats.summary_fallback = "cooldown"
            return self._deterministic_trim(messages, head_end, tail_start, previous)
        started = time.monotonic()
        try:
            summary, junk = summarize_checked(self.summarizer, transcript, previous)
        except Exception as exc:  # noqa: BLE001 — a summary failure must never end the run
            logger.warning(
                "context ladder: aux summary failed (%s); trimming instead",
                type(exc).__name__,
            )
            self._aux_failed_at = time.monotonic()
            if stats is not None:
                stats.summary_fallback = "error"
            return self._deterministic_trim(messages, head_end, tail_start, previous)
        logger.info(
            "context ladder: blocking aux summary took %.0f ms (%d transcript chars)",
            (time.monotonic() - started) * 1000,
            len(transcript),
        )
        if junk:
            logger.warning(
                "context ladder: aux summary unusable twice (%d chars for %d transcript "
                "chars); trimming instead",
                len(summary),
                len(transcript),
            )
            self._aux_failed_at = time.monotonic()
            if stats is not None:
                stats.summary_fallback = "junk"
            return self._deterministic_trim(messages, head_end, tail_start, previous)
        self._aux_failed_at = None
        self._summary = summary
        self._summarized_upto = tail_start
        if self.on_summary is not None:
            try:
                self.on_summary(summary)
            except Exception:  # noqa: BLE001 — memory must never break compaction
                pass

        rebuilt = (
            head
            + [_summary_message(self._summary, _skill_names(messages, head_end, tail_start))]
            + messages[tail_start:]
        )
        return self._repair_dangling_refs(rebuilt, messages)

    def _in_aux_cooldown(self) -> bool:
        failed = self._aux_failed_at
        return failed is not None and time.monotonic() - failed < SUMMARY_FAILURE_COOLDOWN_S

    def _deterministic_trim(
        self,
        messages: list[dict],
        head_end: int,
        tail_start: int,
        previous: str | None,
    ) -> list[dict]:
        """The fallback when no aux summary can be had (CHAT-181, idea 16):
        the head (system prompt, first user message), one marker row (with the
        last good summary in it, when there is one), and the newest turns
        verbatim from ``tail_start`` (whole units, by the tail budget). No
        model call, so the run goes on. Nothing is stored: the next pass tries
        a real summary again after the cooldown."""
        rebuilt = messages[:head_end] + [_trim_message(previous)] + messages[tail_start:]
        return self._repair_dangling_refs(rebuilt, messages)

    def _schedule(
        self,
        source: list[dict],
        working: list[dict],
        head_end: int,
        slice_start: int,
        tail_start: int,
        previous: str | None,
    ) -> bool:
        """Start the background job that summarizes ``working[slice_start:
        tail_start]`` (onto ``previous``) and stores it as covering
        ``source[head_end:tail_start]``. The transcript is rendered and
        redacted here, so the job thread only waits on the model. False when
        a job for this session already runs (the caller does not wait)."""
        factory = self.summarizer_factory
        store = self.summary_store
        session_id = self._session_id
        if factory is None or store is None or session_id is None:
            return False
        key = self._job_key()
        if background_summaries().running(key):
            return False
        transcript = redact_secrets(render_transcript(working[slice_start:tail_start]))
        digest = _prefix_digest(source, head_end, tail_start)
        on_summary = self.on_summary

        def job() -> None:
            try:
                run_job()
            finally:
                # The job thread ends here; its per-thread SQLite connection
                # must not stay open until the garbage collector finds it.
                close_conn = getattr(store, "close_thread_connection", None)
                if callable(close_conn):
                    try:
                        close_conn()
                    except Exception:  # noqa: BLE001 — cleanup must not raise
                        logger.warning(
                            "context ladder: closing the job's store connection failed",
                            exc_info=True,
                        )

        def run_job() -> None:
            started = time.monotonic()
            summarizer = factory()
            try:
                summary, junk = summarize_checked(summarizer, transcript, previous)
                if summary and junk:
                    # A junk summary is never stored (CHAT-181): the turn
                    # path trims when it must, and a later job tries again.
                    logger.warning(
                        "context ladder: background summary unusable (%d chars); dropped",
                        len(summary),
                    )
                    summary = ""
            finally:
                close = getattr(summarizer, "close", None)
                if callable(close):
                    try:
                        close()
                    except Exception:  # noqa: BLE001 — cleanup must not raise
                        pass
            if not summary:
                return
            row = store.load_context_summary(session_id)
            if row and _covers_more(row, source, head_end, tail_start):
                # The turn path made a newer one meanwhile (a blocking call
                # over the ceiling); a background result never replaces it.
                return
            # Compare-and-set: the row can change between the read above and
            # this write. The store replaces it only when it still covers
            # less, or is still the stale row read above.
            written = store.save_context_summary(
                session_id,
                summary=summary,
                summarized_upto=tail_start,
                prefix_digest=digest,
                only_if_covers_more=True,
                replaces=row or None,
            )
            if written is False:
                logger.info(
                    "context ladder: background summary for session %s dropped; "
                    "a newer one was stored meanwhile",
                    session_id,
                )
                return
            logger.info(
                "context ladder: background summary for session %s stored in %.0f ms "
                "(%d transcript chars, covers %d messages)",
                session_id,
                (time.monotonic() - started) * 1000,
                len(transcript),
                tail_start,
            )
            if on_summary is not None:
                try:
                    on_summary(summary)
                except Exception:  # noqa: BLE001 — memory must never break compaction
                    pass

        return background_summaries().start(key, job)

    @staticmethod
    def _repair_dangling_refs(rebuilt: list[dict], source: list[dict]) -> list[dict]:
        """Keep dedup markers resolvable after the middle is summarized away.

        Two things break otherwise: a marker whose target was summarized away
        resolves to nothing, and every surviving marker's index is stale because
        the list got shorter. So: re-point survivors at their new index, and
        inline the content of the ones whose target is gone. The output list is
        self-consistent — :func:`expand_back_references` still restores it.
        """
        new_index_by_id = {id(m): i for i, m in enumerate(rebuilt)}
        out: list[dict] = []
        for message in rebuilt:
            content = message.get("content")
            if not _is_dup_marker(content):
                out.append(message)
                continue
            index = content.get(DUP_KEY)
            target = (
                source[index]
                if isinstance(index, int) and 0 <= index < len(source)
                else None
            )
            new_index = new_index_by_id.get(id(target)) if target is not None else None
            clone = dict(message)
            if new_index is not None:
                marker = dict(content)
                marker[DUP_KEY] = new_index
                marker["note"] = (
                    f"identical to the result at message #{new_index}; "
                    "omitted to save context"
                )
                clone["content"] = marker
            else:
                clone["content"] = target.get("content") if target is not None else content
            out.append(clone)
        return out


# -- tier-1 helpers -----------------------------------------------------------


def _truncate_str(text: str, max_chars: int) -> str:
    if len(text) <= max_chars:
        return text
    keep = max(1, max_chars // 2)
    dropped = len(text) - (keep * 2)
    return f"{text[:keep]}\n…[{dropped} chars dropped by the context ladder]…\n{text[-keep:]}"


def _truncate_content(content: Any, max_tokens: int) -> Any | None:
    """Truncate an oversized tool result. Returns ``None`` when it already fits."""
    max_chars = max(1, max_tokens * _CHARS_PER_TOKEN)
    if isinstance(content, str):
        if len(content) <= max_chars:
            return None
        return _truncate_str(content, max_chars)
    if isinstance(content, dict):
        if len(_canonical(content)) <= max_chars:
            return None
        strings = [k for k, v in content.items() if isinstance(v, str)]
        clone = dict(content)
        if strings:
            per_value = max(80, max_chars // len(strings))
            for key in strings:
                clone[key] = _truncate_str(clone[key], per_value)
        if len(_canonical(clone)) > max_chars:
            clone = {
                TRUNCATION_NOTE: _truncate_str(_canonical(content), max_chars),
                "bytes": len(_canonical(content)),
            }
        return clone
    text = _canonical(content)
    if len(text) <= max_chars:
        return None
    return _truncate_str(text, max_chars)


def _trim_tool_call_args(message: dict, max_chars: int) -> dict | None:
    """Cut oversized string arguments out of an assistant turn's tool calls.

    Models inline whole files into ``write_file`` arguments; once the call has
    been executed the argument body is dead weight in every later round.
    """
    changed = False
    calls: list[Any] = []
    for call in message.get("tool_calls") or []:
        if not isinstance(call, dict):
            calls.append(call)
            continue
        fn = call.get("function")
        if not isinstance(fn, dict):
            calls.append(call)
            continue
        args = fn.get("arguments")
        new_args: Any = args
        if isinstance(args, str) and len(args) > max_chars:
            new_args = _truncate_str(args, max_chars)
        elif isinstance(args, dict):
            trimmed = {}
            local_changed = False
            for key, value in args.items():
                if isinstance(value, str) and len(value) > max_chars:
                    trimmed[key] = _truncate_str(value, max_chars)
                    local_changed = True
                else:
                    trimmed[key] = value
            new_args = trimmed if local_changed else args
        if new_args is not args:
            changed = True
            call_clone = dict(call)
            fn_clone = dict(fn)
            fn_clone["arguments"] = new_args
            call_clone["function"] = fn_clone
            calls.append(call_clone)
        else:
            calls.append(call)
    if not changed:
        return None
    clone = dict(message)
    clone["tool_calls"] = calls
    return clone

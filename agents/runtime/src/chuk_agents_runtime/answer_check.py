"""The answer check (CHAT-302): a reviewer reads the final answer before it goes out.

A cheap model (the aux model of the run) gets the user's request (with the
messages steered into the run), the draft answer and a short log of the tool
calls of this run. It answers ``done`` or ``continue`` with the concrete
parts that are missing. On ``continue`` the draft is dropped, one user-side
``<answer_check>`` row tells the agent what to do, and the run goes on.

Why: on research tasks a fast model answers after a few search snippets. It
reads a typo literally, swaps the asked thing for a similar one ("big pack"
becomes the 250 g pack), fills the answer with items the user did not ask
for, gives prices and addresses no tool read, or ends with a status because
the user asked a side question while it worked (owner, 2026-12-15, "große
Merci Packungen in Kiel").

Limits keep it cheap and finite:

- only runs that used a web or browser tool are checked;
- at most :data:`MAX_CHECK_ROUNDS` refusals per run; a refusal gives the run
  room for :data:`EXTRA_STEPS` more model steps (the check comes when the run
  is nearly out of steps);
- no refusal after :data:`SOFT_TIME_LIMIT_S` seconds of work;
- at most :data:`MAX_INPUT_CHARS` characters per check.

The check runs on the task's own model with reasoning high (the aux model
without reasoning passed filler). It fails open: a model error or an answer
that is not the expected JSON accepts the draft. ``AGENTS_ANSWER_CHECK=0``
turns it off.

A planner brief at the start (meaning, conditions, sources) was tried and
dropped: both the aux model and the thinking model read "goser mercie" as a
beer or potato brand and sent the agent the wrong way.
"""

from __future__ import annotations

import json
import logging
import os
import time
from dataclasses import dataclass, field
from typing import Any, Iterable

from .goal_judge import parse_verdict

logger = logging.getLogger(__name__)

ENV_CHECK = "AGENTS_ANSWER_CHECK"
MAX_CHECK_ROUNDS = 2
MIN_STEPS_LEFT = 4
#: Steps a refused run gets at least, to do the missing work.
EXTRA_STEPS = 12
SOFT_TIME_LIMIT_S = 720.0
MAX_INPUT_CHARS = 32_000
MAX_REASON_CHARS = 900

VERDICT_DONE = "done"
VERDICT_CONTINUE = "continue"
VERDICT_ERROR = "error"

#: Tool names (or prefixes) that make a run a web task.
WEB_TOOL_PREFIXES = (
    "web_search",
    "web_fetch",
    "browser_",
    "mcp__playwright__",
    "browser_task",
)


def check_enabled(environ: Any = None) -> bool:
    env = os.environ if environ is None else environ
    raw = str(env.get(ENV_CHECK, "")).strip().lower()
    return raw not in ("0", "false", "no", "off")


def is_web_task(tools_used: Iterable[str]) -> bool:
    return any(str(name).startswith(WEB_TOOL_PREFIXES) for name in tools_used or ())


CHECK_PROMPT = (
    "You review the draft answer of an AI agent before the user sees it. The agent "
    "had web search, page reading and a real browser. The user wants the best "
    "result for the request, not a fast answer.\n"
    "Do these steps:\n"
    "1. Read the request as a person would. The user types fast and uses speech "
    "input: fix typos and misheard words, and take the most sensible meaning. Use "
    "the later user messages: they correct or add to the request.\n"
    "2. List the hard conditions of the request: the exact thing (product, size, "
    "model), words like only, big, cheapest, new, today, the place and the time.\n"
    "3. Check the draft against them, in this order of weight:\n"
    "   a. Intent. The draft must answer the request itself, and its main result "
    "must meet every condition. A status report, a plan or 'I was just checking' "
    "is not an answer. Items that do not meet the conditions are filler: a "
    "smaller pack when the user asked for the big one, another model, another "
    "city. Filler is the worst fault, even with a note, even in an extra section. "
    "When nothing matches, the right answer says so per place or source.\n"
    "   b. Coverage. The obvious primary sources for this request must be checked, "
    "or the draft must say why not. Example for a local shopping question: which "
    "shops exist in that place, and their own flyers, websites or store pages. "
    "Also the conditions that block a normal person (a trade card, an app coupon, "
    "a membership).\n"
    "   c. Proof. Each current fact (price, offer, opening hours, address, date) "
    "must come from a page or file in the log. Look through the WHOLE log before "
    "you call a fact unproven. A fact that only a search snippet or a price "
    "portal shows is fine when the draft marks it as such.\n"
    "4. Say done when the draft meets all of this, or when the log shows that the "
    "missing part cannot be found with the tools. Say continue only when you can "
    "name concrete work that is still possible. Do not ask for polish or extra "
    "topics.\n"
    "Answer with ONE JSON object and nothing else:\n"
    '{"verdict": "done" | "continue", "intent": "<the request in clear words, '
    'with its hard conditions>", "reason": "<for continue: the concrete missing '
    'work as short instructions to the agent, at most 5; for done: empty>"}'
)


@dataclass
class CheckVerdict:
    verdict: str
    reason: str = ""
    intent: str = ""
    round: int = 0
    chars: int = 0

    @property
    def refuses(self) -> bool:
        return self.verdict == VERDICT_CONTINUE


def _short(value: Any, limit: int) -> str:
    if value is None:
        return ""
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False, default=str)
    text = " ".join(text.split())
    return text if len(text) <= limit else text[:limit] + " ..."


_WRAPPER_KEYS = frozenset(
    {"untrusted_data", "untrusted_data_end", "notice", "ok", "url", "query", "status",
     "error", "path", "title"}
)


def _tool_result_line(row: dict) -> str:
    name = row.get("name") or "tool"
    content = row.get("content")
    if isinstance(content, str):
        try:
            content = json.loads(content)
        except ValueError:
            return f"  result {name}: {_short(content, 220)}"
    if not isinstance(content, dict):
        return f"  result {name}: {_short(content, 220)}"
    bits = []
    if "ok" in content:
        bits.append("ok" if content.get("ok") else "FAILED")
    for key in ("url", "query", "status", "error", "path", "title"):
        if content.get(key):
            bits.append(f"{key}={_short(content.get(key), 160)}")
    body = None
    for key in ("content", "text", "stdout", "output", "results", "matches", "result", "data"):
        if content.get(key):
            body = content.get(key)
            break
    if body is None:
        # An unknown shape (an MCP tool): show the row without its wrapper.
        rest = {k: v for k, v in content.items() if k not in _WRAPPER_KEYS}
        body = rest or None
    if body:
        bits.append("text: " + _short(body, 220))
    if content.get("stderr"):
        bits.append("stderr: " + _short(content.get("stderr"), 120))
    return f"  result {name}: " + " | ".join(bits)


def _is_runtime_note(content: Any) -> bool:
    """A user-side row the runtime wrote (a step-budget warning, a tagged
    note), not a message of the user."""
    text = content if isinstance(content, str) else ""
    return text.lstrip().startswith(("[runtime]", "<answer_check>", "<goal_judge>"))


def run_log(rows: list[dict]) -> tuple[str, list[str], str]:
    """``(request, later_user_messages, tool_log)`` of the newest task in
    ``rows`` (stored rows, oldest first)."""
    start = None
    for i in range(len(rows) - 1, -1, -1):
        row = rows[i]
        if (
            isinstance(row, dict)
            and row.get("role") == "user"
            and not row.get("steered")
            and not row.get("source")
            and not _is_runtime_note(row.get("content"))
        ):
            start = i
            break
    if start is None:
        return "", [], ""
    request = _short(rows[start].get("content"), 2000)
    later: list[str] = []
    log: list[str] = []
    for row in rows[start + 1:]:
        if not isinstance(row, dict):
            continue
        role = row.get("role")
        if role == "user" and row.get("steered"):
            later.append(_short(row.get("content"), 800))
        elif role == "assistant":
            for call in row.get("tool_calls") or ():
                fn = (call or {}).get("function") or {}
                log.append(f"- call {fn.get('name')}: {_short(fn.get('arguments'), 200)}")
        elif role == "tool":
            log.append(_tool_result_line(row))
    return request, later, "\n".join(log)


def build_messages(
    request: str, later: list[str], tool_log: str, draft: str, *, elapsed_s: float,
    clock: str = "", limit: int = MAX_INPUT_CHARS,
) -> list[dict]:
    head = f"Request: {request}\n"
    if later:
        head += "Later messages of the user while the agent worked:\n" + "\n".join(
            f"- {m}" for m in later
        ) + "\n"
    if clock:
        head += f"Clock: {clock}\n"
    head += f"The agent worked {int(elapsed_s)} s so far.\n"
    draft = (draft or "").strip()
    room = max(1000, limit - len(head) - min(len(draft), 6000) - 200)
    if len(tool_log) > room:
        # Keep the start (the first findings) and the end (the newest work).
        half = room // 2
        tool_log = tool_log[:half] + "\n[... middle of the log cut ...]\n" + tool_log[-half:]
    body = (
        head
        + "\nTool log of this task (calls and short results):\n"
        + (tool_log or "(no tool calls)")
        + "\n\nDraft answer:\n"
        + (draft[:6000] or "(empty)")
    )
    return [
        {"role": "system", "content": CHECK_PROMPT},
        {"role": "user", "content": body},
    ]


def nudge_text(verdict: CheckVerdict, round_no: int, max_rounds: int) -> str:
    intent = f"What the user wants: {verdict.intent}\n" if verdict.intent else ""
    return (
        "<answer_check>\n"
        f"A reviewer read your draft answer (check {round_no} of {max_rounds}). It is not "
        "the best result yet. The user did not see the draft.\n"
        f"{intent}"
        f"Missing: {verdict.reason}\n"
        "Do this work now with your tools. Then write the complete final answer again "
        "from the start: only items that meet the request, each fact with its source, "
        "and 'nicht gefunden' / 'not found' where you checked and found nothing.\n"
        "</answer_check>"
    )


@dataclass
class AnswerCheck:
    """The per-loop answer check. ``client`` is a model client with
    ``complete(messages)`` or a factory that makes one per call."""

    client: Any
    max_rounds: int = MAX_CHECK_ROUNDS
    min_steps: int = MIN_STEPS_LEFT
    soft_time_limit_s: float = SOFT_TIME_LIMIT_S
    rounds: int = 0
    last: CheckVerdict | None = None
    history: list = field(default_factory=list)

    def reset(self) -> None:
        self.rounds = 0
        self.last = None

    def may_refuse(self, *, steps_left: int, elapsed_s: float) -> bool:
        return (
            self.rounds < self.max_rounds
            and steps_left >= self.min_steps
            and elapsed_s < self.soft_time_limit_s
        )

    def _client_for_call(self) -> tuple[Any, bool]:
        client = self.client
        if hasattr(client, "complete"):
            return client, False
        if callable(client):
            return client(), True
        raise TypeError("answer check client has no complete()")

    def check(self, rows: list[dict], draft: str, *, elapsed_s: float, clock: str = "") -> CheckVerdict:
        """One check. Never raises: an error is an ``error`` verdict, which
        the loop treats as accept."""
        request, later, tool_log = run_log(rows)
        round_no = self.rounds + 1
        if not request:
            return CheckVerdict(VERDICT_ERROR, "no request found", round=round_no)
        messages = build_messages(request, later, tool_log, draft, elapsed_s=elapsed_s, clock=clock)
        chars = sum(len(m["content"]) for m in messages)
        client = None
        owned = False
        started = time.monotonic()
        try:
            client, owned = self._client_for_call()
            reply = client.complete(messages)
            text = getattr(reply, "text", reply)
            parsed = _parse(text)
        except Exception as exc:  # noqa: BLE001 — the check fails open
            logger.info("answer check failed: %s", type(exc).__name__)
            return CheckVerdict(VERDICT_ERROR, "the check did not answer", round=round_no, chars=chars)
        finally:
            if owned and client is not None:
                close = getattr(client, "close", None)
                if callable(close):
                    try:
                        close()
                    except Exception:  # noqa: BLE001
                        pass
        if parsed is None:
            logger.info("answer check answer was not the expected JSON; accepting")
            return CheckVerdict(VERDICT_ERROR, "unreadable", round=round_no, chars=chars)
        verdict = CheckVerdict(parsed[0], parsed[1], parsed[2], round_no, chars)
        logger.info(
            "answer check %s in %.1f s (round %d, %d chars): %s | intent: %s",
            verdict.verdict, time.monotonic() - started, round_no, chars, verdict.reason, verdict.intent,
        )
        self.last = verdict
        self.history.append(
            {"verdict": verdict.verdict, "reason": verdict.reason, "intent": verdict.intent,
             "round": round_no, "at": time.time()}
        )
        return verdict


def _parse(text: Any) -> tuple[str, str, str] | None:
    """``(verdict, reason, intent)`` or ``None``."""
    if not isinstance(text, str):
        return None
    base = parse_verdict(text)
    if base is None:
        return None
    intent = ""
    raw = text.strip()
    s, e = raw.find("{"), raw.rfind("}")
    if s != -1 and e > s:
        try:
            obj = json.loads(raw[s : e + 1])
            if isinstance(obj, dict):
                intent = _short(obj.get("intent"), 400)
                reason = obj.get("reason")
                if isinstance(reason, list):
                    reason = "; ".join(str(x) for x in reason)
                if isinstance(reason, str) and reason.strip():
                    base = (base[0], _short(reason, MAX_REASON_CHARS))
        except ValueError:
            pass
    return base[0], base[1], intent


#: The reviewer thinks: reasoning high on the task's own model, room for the
#: reasoning plus the JSON.
REVIEW_EFFORT = "high"
REVIEW_MAX_TOKENS = 8000


def review_client_factory(model: Any):
    """A factory of a thinking client on ``model``'s own model and session,
    or ``None`` when ``model`` cannot clone itself (tests, mocks)."""
    for _ in range(4):  # unwrap StreamingModelClient / MeteredClient
        if callable(getattr(model, "routed_clone", None)):
            break
        inner = getattr(model, "inner", None)
        inner = inner() if callable(inner) else inner
        if inner is None or inner is model:
            break
        model = inner
    routed = getattr(model, "routed_clone", None)
    model_id = getattr(model, "model_id", None)
    if not callable(routed) or not isinstance(model_id, str) or not model_id:
        return None
    from .model_routes import ModelRoute

    route = ModelRoute(model_id=model_id, reasoning_effort=REVIEW_EFFORT)
    return lambda: routed(route, max_tokens=REVIEW_MAX_TOKENS)


def make_answer_check(source: Any) -> AnswerCheck | None:
    if source is None or not check_enabled():
        return None
    if not (hasattr(source, "complete") or callable(source)):
        return None
    return AnswerCheck(source)


__all__ = [
    "AnswerCheck",
    "CheckVerdict",
    "build_messages",
    "check_enabled",
    "is_web_task",
    "make_answer_check",
    "nudge_text",
    "review_client_factory",
    "run_log",
]

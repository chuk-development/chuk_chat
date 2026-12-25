"""The wire protocol that runs *inside* the encrypted frames, plus the relay
envelope that carries them (tasks 2 and 3).

Two layers, from outside in:

1. **Relay envelope** (``chuk_agents_manager.relay``): newline-delimited JSON-RPC
   frames correlated by ``requestId``. The relay is blind — it never sees past
   this layer. A controller opens a task with a ``run_task`` *request*; the
   executor streams progress back as ``event`` *requests* (notifications) and
   closes with a *response* correlated to the original ``requestId``.

2. **Sealed Agents frame** (``chuk_agents_crypto``): the ``frame`` field of every
   envelope is base64 of a sealed frame. Opening it yields the JSON payload
   below. This is the only layer that is authenticated and encrypted.

In-frame payload protocol
--------------------------
Controller -> executor (one, opens the task)::

    {"type": "task", "prompt": "...", "session_key": "...",
     "model": "anthropic/claude-x",                      # optional: this task's
     "provider": "anthropic",                            #   model, its provider,
     "reasoning_effort": "low",                          #   and its think level
     "mcp_servers": [                                    # optional (§9, §10)
       {"name": "github", "url": "https://api.example/v1/mcp/github",
        "transport": "http", "auth": "appSession"},
       {"name": "tickets", "url": "https://mcp.acme.com/mcp",
        "transport": "http", "auth": "oauth", "access_token": "..."}]}

``mcp_servers`` is additive and optional. The Flutter host resolves each
UI-configured connection's live bearer at task launch and forwards the list
*inside* this sealed frame; the executor builds a per-session ``MCPManager``
from it, attaching ``Authorization: Bearer <token>`` to the HTTP targets. An
``appSession`` connector uses the executor's own account token (server-side,
never in the frame); an ``oauth`` connector forwards its device token here. A
frame with no ``mcp_servers`` is byte-for-byte the old one.

Controller -> executor (any time after it, aborts a run — §7.1, §16)::

    {"type": "stop", "request_id": "task-3"}        # exact: one relay request
    {"type": "stop", "session_key": "default"}      # thread-level: that thread's run
    {"type": "approval_decision",                   # answer a here.now publish ask
     "approval_id": "ap-1", "approved": true}
    {"type": "replay", "session_key": "default"}    # re-stream a thread's transcript

A ``replay`` asks the executor to re-send a thread's whole stored transcript. The
server is the source of truth, so a reconnecting or reinstalled client sends this
and rebuilds the thread from the answer. The executor streams the stored turns as
the SAME ``user`` / ``delta`` / ``tool`` events a live run uses, each carrying
``"replay": true``, and closes with a ``done`` (``reason`` ``"replay"``, also
marked ``replay``). An unknown ``session_key`` replays an empty thread: just the
``done``.

A stop is a frame like every other one: sealed, signed, replay-checked. That is
deliberate — the kill switch is reachable only by an **approved device**, so a
stranger who can talk to the relay cannot end other people's runs, and the
executor's default-deny opener is the whole enforcement (no extra check).

A stop **names its target**, and a stop that names nothing stops nothing. The
alternative ("abort whatever is running") loses a race it cannot see: the run the
user meant can finish while the frame is in flight, and the stop would then kill
the *next* task in that thread. ``request_id`` is the exact handle for a
controller that speaks the relay layer itself; ``session_key`` is the handle the
app has, because the app chose it when it sent the task, and it knows it before
the first event of the run comes back. The executor answers every stop with::

    {"type": "stop_ack", "stopping": ["task-3"]}   # [] = nothing matched

so a lost stop and a stop that matched nothing are distinguishable instead of
both looking like silence.

Executor -> controller (a stream, closed by ``done`` or ``error``)::

    {"type": "delta", "text": "..."}                     # an assistant text turn
    {"type": "tool",  "name": "run_command",             # a tool that just ran
     "command": "...", "exit_code": 0,
     "stdout": "...", "stderr": "...", "timed_out": false}
    {"type": "file",  "name": "report.csv",               # a file for the user
     "mime_type": "text/csv", "size": 1234,
     "data": "<base64>"}
    {"type": "subagent",                                  # a child agent (§7.6)
     "event": {"type": "subagent_state", ...}}            #   state or streamed output
    {"type": "room_create",                               # app -> host: create a room
     "room_id": "...", "name": "...",
     "members": [{"agent_id": "...", "handle": "amber"}]}
    {"type": "room_task",                                 # app -> host: start a room
     "room_id": "...", "message": "..."}
    {"type": "room_add_member",                           # app -> host: add member
     "room_id": "...", "agent_id": "...", "handle": "..."}
    {"type": "room_remove_member",                        # app -> host: remove member
     "room_id": "...", "agent_id": "..."}
    {"type": "room_rename", "room_id": "...", "name": "..."}  # app -> host: rename
    {"type": "room_delete", "room_id": "..."}             # app -> host: forget a room
    {"type": "room_history_request", "room_id": "..."}    # app -> host: replay it
    {"type": "room_settings", "room_id": "...",           # app -> host: who answers,
     "responder": "auto", "bulletin": "..."}              #   instructions, folder
    {"type": "room_list_request"}                         # app -> host: list groups
    {"type": "room_list", "rooms": [{...}]}               # host -> app: every group
    {"type": "room_stop", "room_id": "..."}               # app -> host: stop a run
    {"type": "room_working", "room_id": "...",            # host -> app: a member
     "agent_id": "...", "handle": "amber"}                #   started its turn
    {"type": "room_history",                              # host -> app: stored turns
     "room_id": "...", "turns": [{"round": 1, ...}]}
    {"type": "room_turn",                                 # one member's turn (§16.1)
     "room_id": "...", "round": 1, "agent_id": "...",
     "handle": "amber", "text": "..."}
    {"type": "room_done",                                 # the room exchange ended
     "room_id": "...", "reason": "no_more_mentions",
     "messages_sent": 3, "rounds": 2}
    {"type": "approval_request",                          # ask before a public publish
     "approval_id": "ap-1", "action": "herenow_publish",
     "path": "site", "name": "My Page", "file_count": 2,
     "total_bytes": 1024, "base_url": "https://here.now", "public": true}
    {"type": "agent_status",                              # what this agent
     "session_key": "...",                                #   runs on and spent
     "model": {"id": "...", "provider": "...", "reasoning_effort": "..."},
     "tokens": {"total": 1234, "runs": 3, "last_run": 456},
     "runtime": {"started_at": 1.0, "active_seconds": 12.5, "running": false},
     "sandbox": {"kind": "docker", "container": "agents-...", "workspace": "..."}}
    {"type": "heartbeat",                                 # this run is alive
     "run_id": "...", "session_key": "...", "seq": 3,
     "elapsed": 31.4, "phase": "tool",                    #   and what it does
     "tool": "mcp__playwright__browser_click"}
    {"type": "done",  "final_answer": "...",              # loop finished cleanly
     "reason": "finished", "iterations": 3, "tokens_spent": 1234}
    {"type": "error", "message": "..."}                   # rejected / crashed

The ``approval_request`` event is the one place the executor **waits** on the
app: the run blocks on its worker thread until an ``approval_decision`` with the
matching ``approval_id`` comes back (a stop or a timeout ends the wait as a
denial). It is what makes here.now publishing user-gated (§10-style consent) —
the only executor->app frame that expects a reply.

The ``heartbeat`` event says one thing: *this run is still running*. Nothing
else on the stream says it. A model reading a 290k-token prompt sends no token
until the prefill is done, and a shell command or a browser step sends no token
while it works, so a healthy run can be silent for minutes. Without a frame of
its own, a client cannot tell that silence from a host that is gone, and it has
to guess — which is how a working run got reported to the user as a dead server.

It rides the run's own relay request, so it is routed exactly like the deltas of
that run, and it repeats every :data:`HEARTBEAT_SECONDS` from the moment the loop
starts until the run closes. It carries ``run_id`` and ``session_key`` (the same
identifiers ``done`` carries), a ``seq`` that counts up from 1 per run, and
``elapsed`` seconds since the run started. It is **not persisted**: it is proof
of life, not transcript, so a replay never contains one. A run that is not
running emits none, and the emitter stops with the run whatever way the run ends.
An older client that does not know the type ignores it, and an older host that
never sends it is not broken by it — a client must treat the heartbeat as an
addition, never as a requirement.

``phase`` (docs/WIRE_CONTRACT.md, ``heartbeat.phase``) says what the run does
right now: ``queued`` (behind another task), ``preparing`` (building its
context, nothing sent to the model yet), ``model`` (the request is with the
model), ``tool`` (a tool runs; ``tool`` names it) or ``waiting_user`` (an
approval, a secret or a browser takeover is open). The first heartbeat goes
out the moment the task is accepted, then one on every phase change, then the
fixed interval as before. Both fields are optional and additive.

The ``file`` event (§9, ``send_file_to_user``) is how a produced file reaches the
chat thread. It rides the same sealed frame as every other event, so a file the
agent made is encrypted end to end exactly like the text around it, and the relay
sees nothing. It is the one event with an unbounded-by-nature body, so it is the
one event with a **hard size gate**: :func:`file_payload` refuses anything over
:data:`MAX_FILE_BYTES` rather than pushing a hundred megabytes through a phone
connection. The agent-side tool checks the same ceiling before it moves a byte;
this second gate is what makes that a guarantee instead of a convention.
"""

from __future__ import annotations

import base64
import json
import os
import secrets
import sys
from pathlib import Path
from typing import Any

# Hard ceiling for one ``file`` event, in raw bytes. Base64 inside the sealed
# frame and base64 again in the relay envelope put an 8 MiB file at roughly
# 15 MiB on the wire — the most that is reasonable to move in one frame.
# Mirrors ``chuk_agents_runtime.files_out.MAX_FILE_BYTES``.
MAX_FILE_BYTES = 8 * 1024 * 1024


class PayloadTooLarge(ValueError):
    """A file event exceeded :data:`MAX_FILE_BYTES` and was not built."""

# -- in-frame payload builders ------------------------------------------------


def task_payload(
    prompt: str,
    session_key: str = "default",
    *,
    mcp_servers: list[dict] | None = None,
    herenow: dict | None = None,
    debug: bool = False,
    model: str | None = None,
    provider: str | None = None,
    reasoning_effort: str | None = None,
    regenerate: bool = False,
    plan: bool | None = None,
) -> dict[str, Any]:
    """Build the ``task`` frame that opens a run.

    ``mcp_servers`` is optional and additive: when the Flutter host has
    UI-configured MCP connections for this session, it puts them here so the
    executor can build an authenticated ``MCPManager`` before the loop starts.
    Each entry is ``{name, url, transport, auth, access_token?}`` (``headers``
    and ``env`` are honored too, as in ``mcp.json``); ``auth`` is one of
    ``appSession`` (use the executor's account bearer, resolved server-side),
    ``oauth`` (forward this entry's ``access_token``), or ``none``. Absent or
    empty -> the frame is byte-for-byte the old one, and behavior is unchanged.

    ``herenow`` is the here.now publish connector's setting, forwarded the same
    additive way: ``{"enabled": bool, "approval": "ask"|"auto"}``. Absent or
    disabled, the executor registers no publish tool at all. When enabled with
    ``approval == "ask"`` (the default), a public publish blocks on an
    ``approval_request`` the app must answer with ``approval_decision``.

    ``debug`` (optional, off by default) turns on the "copy raw context" tap: the
    executor wires a debug observer that streams one ``debug_context`` event per
    model round. Absent or false -> no observer, and the frame is unchanged.

    ``regenerate`` (optional, off by default) says this task REPLACES the last
    answer instead of asking a new question — the app's Retry button. The
    executor then drops the turn being retried before it appends this prompt, so
    the conversation holds the question once and the newest answer, not one copy
    per attempt. Absent or false -> the frame and the behavior are unchanged.

    ``model`` / ``provider`` / ``reasoning_effort`` name the model this one task
    runs on, and how hard it thinks. They are what the app's mode selector sends:
    ``model`` is the model id, ``provider`` its provider slug (empty -> the host
    routes), ``reasoning_effort`` the Fast/Thinking level. All three are optional
    and additive; absent, the host uses its default model and default effort, so
    an older client that sends none keeps working unchanged. The keys ride
    *inside* the sealed frame, so this does not touch the frame crypto.
    """
    payload: dict[str, Any] = {
        "type": "task",
        "prompt": prompt,
        "session_key": session_key,
    }
    if mcp_servers:
        payload["mcp_servers"] = list(mcp_servers)
    if herenow:
        payload["herenow"] = dict(herenow)
    if debug:
        payload["debug"] = True
    if regenerate:
        payload["regenerate"] = True
    if model:
        payload["model"] = model
    if provider:
        payload["provider"] = provider
    if reasoning_effort:
        payload["reasoning_effort"] = reasoning_effort
    # docs/WIRE_CONTRACT.md, "Plan mode": ``true`` turns plan mode on for
    # this session from this task on, ``false`` turns it off. Absent: no change.
    if plan is not None:
        payload["plan"] = bool(plan)
    return payload


def run_state_payload(
    session_key: str,
    state: str,
    *,
    run_id: str | None = None,
    started_at: float | None = None,
    prompt: str | None = None,
    browser_open: bool | None = None,
    vnc_available: bool = False,
    browser_target: str | None = None,
) -> dict[str, Any]:
    """Build the ``run_state`` event that opens every replay response (see
    ``docs/WIRE_CONTRACT.md``). ``state`` is ``running`` when a run for the
    session is in flight on the host, else ``idle``. ``browser_open`` is the
    host's word on whether the agent has a browser open (Bead cowork-vzm);
    left out when the caller does not know."""
    payload: dict[str, Any] = {
        "type": "run_state",
        "session_key": session_key,
        "state": state,
        "vnc_available": vnc_available,
    }
    if browser_open is not None:
        payload["browser_open"] = bool(browser_open)
    if browser_target in BROWSER_TARGETS:
        # Which browser this agent drives: its sandbox's, or the user's own
        # (docs/WIRE_CONTRACT.md, "The user's own browser"). Additive.
        payload["browser_target"] = browser_target
    if run_id:
        payload["run_id"] = run_id
    if started_at is not None:
        payload["started_at"] = started_at
    if prompt is not None:
        payload["prompt"] = prompt
    return payload


def run_ack_payload(run_id: str) -> dict[str, Any]:
    """Build a ``run_ack`` frame: the app confirms it rendered a live ``done``
    for ``run_id``, so the host can skip a completion notification."""
    return {"type": "run_ack", "run_id": run_id}


def replay_payload(session_key: str = "default", *, after_id: int = 0) -> dict[str, Any]:
    """Build a ``replay`` frame: ask the executor to re-stream a thread's whole
    stored transcript (the server is the truth — see ``docs/PRODUCT_PHILOSOPHY``).

    A reconnecting or reinstalled client has no local transcript for the thread.
    It sends this one frame, and the executor answers with the same ``user`` /
    ``delta`` / ``tool`` events a live run streams, each marked ``replay``, then
    closes the stream with a ``done`` (also marked ``replay``). The client rebuilds
    the thread as history, not as a running task.

    A frame with an unknown ``session_key`` replays an empty thread: no events, a
    ``done`` at once. So a client can always ask, and never has to know first
    whether the thread has any stored turns.
    """
    payload: dict[str, Any] = {"type": "replay", "session_key": session_key}
    if after_id > 0:
        # The replay cursor: only the rows after this message id come back.
        payload["after_id"] = int(after_id)
    return payload


def approval_request_payload(
    *,
    approval_id: str,
    path: str,
    name: str,
    file_count: int,
    total_bytes: int,
    base_url: str,
    public: bool = True,
    session_key: str | None = None,
) -> dict[str, Any]:
    """Executor -> app: ask the user to approve one public here.now publish.

    Sent when the here.now connector is in ``ask`` mode and the model calls
    ``herenow_publish``. The run **blocks** on the worker thread until the app
    answers with an :func:`approval_decision_payload`; a stop or a timeout
    counts as a denial. The fields are what a human needs to decide — what is
    going out (``path``/``name``), how much (``file_count``/``total_bytes``),
    and where (``base_url``) — and ``public`` records that an anonymous site is
    an open, link-shareable URL.
    """
    return {
        "type": "approval_request",
        "approval_id": approval_id,
        "action": ACTION_HERENOW_PUBLISH,
        "path": path,
        "name": name,
        "file_count": file_count,
        "total_bytes": total_bytes,
        "base_url": base_url,
        "public": public,
        # The thread the run belongs to, so the app shows the prompt over the
        # right conversation and never over another one (P8 review F9).
        **({"session_key": session_key} if session_key else {}),
    }


#: The ``action`` of an ``approval_request`` that asks the user to do one step
#: in the agent's browser (docs/WIRE_CONTRACT.md, "Browser takeover").
ACTION_BROWSER_TAKEOVER = "browser_takeover"
ACTION_HERENOW_PUBLISH = "herenow_publish"


def takeover_request_payload(
    *,
    approval_id: str,
    kind: str,
    site: str = "",
    reason: str = "",
    url: str = "",
    session_key: str | None = None,
) -> dict[str, Any]:
    """Executor -> app: the agent's browser needs the user for one step (a
    login, a 2FA code, a CAPTCHA). The same ``approval_request`` frame as a
    publish, with ``action: browser_takeover``; the run blocks on it the same
    way. ``approved: true`` in the answer means "done", ``false`` "skip".

    The publish fields stay present with empty values, so an older app still
    parses the frame (it then shows its publish bar).
    """
    return {
        "type": "approval_request",
        "approval_id": approval_id,
        "action": ACTION_BROWSER_TAKEOVER,
        "kind": kind,
        **({"site": site} if site else {}),
        **({"reason": reason} if reason else {}),
        **({"url": url} if url else {}),
        "path": "",
        "name": "",
        "file_count": 0,
        "total_bytes": 0,
        "base_url": "",
        "public": False,
        **({"session_key": session_key} if session_key else {}),
    }


#: The ``action`` of an ``approval_request`` for a per-action approval class
#: that has no older action name (docs/WIRE_CONTRACT.md, "Per-action
#: approvals"). ``publish`` keeps ``herenow_publish``.
ACTION_ACTION_APPROVAL = "action_approval"


def approval_class_fields(
    *,
    action_class: str,
    options: list[str] | tuple[str, ...],
    summary: str = "",
    tool: str = "",
    site: str = "",
    details: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """The additive fields of a per-action approval (docs/WIRE_CONTRACT.md,
    "Per-action approvals"): the class, the answers the card offers, one line
    for the card, the tool, the site (browser classes) and the class details.
    An older app ignores them and answers approve / deny, which is ``once`` /
    ``deny``."""
    return {
        "action_class": action_class,
        "options": list(options),
        **({"summary": summary} if summary else {}),
        **({"tool": tool} if tool else {}),
        **({"site": site} if site else {}),
        **({"details": dict(details)} if details else {}),
    }


def action_approval_request_payload(
    *,
    approval_id: str,
    action_class: str,
    options: list[str] | tuple[str, ...],
    summary: str,
    tool: str = "",
    site: str = "",
    details: dict[str, Any] | None = None,
    session_key: str | None = None,
) -> dict[str, Any]:
    """Executor -> app: ask before one class action that is not a publish
    (``send_external``, ``mcp_destructive``, ``browser_act``). The same
    ``approval_request`` frame and the same blocking wait as a publish, with
    ``action: action_approval``. The publish fields stay present with empty
    values, so an older app still parses the frame."""
    return {
        "type": "approval_request",
        "approval_id": approval_id,
        "action": ACTION_ACTION_APPROVAL,
        **approval_class_fields(
            action_class=action_class,
            options=options,
            summary=summary,
            tool=tool,
            site=site,
            details=details,
        ),
        "path": "",
        "name": "",
        "file_count": 0,
        "total_bytes": 0,
        "base_url": "",
        "public": False,
        **({"session_key": session_key} if session_key else {}),
    }


#: The ``action`` of an ``approval_request`` that shows a plan for review
#: (docs/WIRE_CONTRACT.md, "Plan mode"). ``approved: true`` = Approve,
#: ``false`` = Keep planning (with optional ``feedback``).
ACTION_PLAN_REVIEW = "plan_review"
PLAN_REVIEW_OPTIONS = ("approve", "keep_planning")


def plan_review_request_payload(
    *,
    approval_id: str,
    plan: str,
    title: str = "",
    session_key: str | None = None,
) -> dict[str, Any]:
    """Executor -> app: the agent finished a plan in plan mode
    (``exit_plan_mode``). The run blocks until the user approves it or asks
    to keep planning. The publish fields stay present with empty values, so
    an older app still parses the frame; ``options`` makes it draw a card
    with two answers."""
    return {
        "type": "approval_request",
        "approval_id": approval_id,
        "action": ACTION_PLAN_REVIEW,
        "kind": ACTION_PLAN_REVIEW,
        "action_class": ACTION_PLAN_REVIEW,
        "options": list(PLAN_REVIEW_OPTIONS),
        "summary": title or "Review the plan",
        "plan": plan,
        "path": "",
        "name": "",
        "file_count": 0,
        "total_bytes": 0,
        "base_url": "",
        "public": False,
        **({"session_key": session_key} if session_key else {}),
    }


def goal_payload(session_key: str, goal: dict[str, Any] | None) -> dict[str, Any]:
    """Executor -> app: the goal of a session changed (docs/WIRE_CONTRACT.md,
    "Goal mode"). ``goal`` is ``None`` after a clear. Persisted as an event
    row, so a replay carries the latest one; the app keeps only the last."""
    return {"type": "goal", "session_key": session_key, "goal": goal}


def goal_control_payload(*, session_key: str, action: str) -> dict[str, Any]:
    """App -> executor: the user pauses, resumes or clears the goal."""
    return {"type": "goal_control", "session_key": session_key, "action": action}


def plan_mode_payload(session_key: str, active: bool) -> dict[str, Any]:
    """Executor -> app: plan mode of a session went on or off."""
    return {"type": "plan_mode", "session_key": session_key, "active": bool(active)}


def todo_payload(session_key: str, todos: list[dict[str, Any]]) -> dict[str, Any]:
    """Executor -> app: the agent's latest task list (``todo_write``), for
    the sticky card. Persisted as an event row; the last one wins."""
    counts = {
        status: sum(1 for t in todos if t.get("status") == status)
        for status in ("pending", "in_progress", "completed")
    }
    return {"type": "todo", "session_key": session_key, "todos": list(todos), "counts": counts}


#: ``question_request.status`` values (docs/WIRE_CONTRACT.md, "Questions to
#: the user").
QUESTION_OPEN = "open"
QUESTION_ANSWERED = "answered"
QUESTION_PENDING = "pending"
QUESTION_STOPPED = "stopped"


def question_request_payload(
    *,
    question_id: str,
    questions: list[dict[str, Any]],
    timeout_seconds: int,
    session_key: str | None = None,
    status: str = QUESTION_OPEN,
    answers: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Executor -> app: the agent asks (``ask_user``). ``question_id`` is the
    tool call id. Sent again with a new ``status`` when it is answered, ran
    out (``pending``: still answerable, a late answer starts a new turn) or
    the run stopped."""
    payload: dict[str, Any] = {
        "type": "question_request",
        "question_id": question_id,
        "questions": list(questions),
        "timeout_seconds": int(timeout_seconds),
        "status": status,
    }
    if answers is not None:
        payload["answers"] = list(answers)
    if session_key:
        payload["session_key"] = session_key
    return payload


def question_answer_payload(
    *, question_id: str, answers: list[dict[str, Any]], session_key: str | None = None
) -> dict[str, Any]:
    """App -> executor: the user's answer batch to one ``question_request``."""
    payload: dict[str, Any] = {
        "type": "question_answer",
        "question_id": question_id,
        "answers": list(answers),
    }
    if session_key:
        payload["session_key"] = session_key
    return payload


def ask_visible_payload(*, question_id: str, visible: bool) -> dict[str, Any]:
    """App -> executor: the question card is on screen (``visible: true``)
    or not. The wait does not count down while it is."""
    return {"type": "ask_visible", "question_id": question_id, "visible": bool(visible)}


def approval_decision_payload(
    *,
    approval_id: str,
    approved: bool,
    scope: str | None = None,
    remember_prefix: str | None = None,
    feedback: str | None = None,
) -> dict[str, Any]:
    """App -> executor: the user's answer to one ``approval_request``.

    Correlated by ``approval_id`` (an ``approval_request`` the app never saw, or
    a decision that arrives after the run already ended, matches nothing and is
    a no-op). ``approved`` True publishes; False (or no answer) does not.
    ``scope`` (per-action approvals, additive) is one of the request's
    ``options``: ``once``, ``always_this_agent``, ``always_this_site``,
    ``always_this_prefix`` or ``deny``. Absent means ``once`` for a yes.
    ``remember_prefix`` (item 9, additive) is the command token prefix the user
    chose to remember (e.g. ``git push``); the host stores it for the agent.
    """
    return {
        "type": "approval_decision",
        "approval_id": approval_id,
        "approved": bool(approved),
        **({"scope": scope} if scope else {}),
        **({"remember_prefix": remember_prefix} if remember_prefix else {}),
        # A plan review's "Keep planning" text (docs/WIRE_CONTRACT.md, "Plan mode").
        **({"feedback": feedback} if feedback else {}),
    }


def stop_payload(
    *, request_id: str | None = None, session_key: str | None = None
) -> dict[str, Any]:
    """Build a ``stop``: abort the run named by ``request_id`` or ``session_key``.

    Raises :class:`ValueError` when neither is given — a stop with no target is a
    stop that would have to guess, and guessing kills the wrong run.
    """
    if not request_id and not session_key:
        raise ValueError("a stop must name a request_id or a session_key")
    payload: dict[str, Any] = {"type": "stop"}
    if request_id:
        payload["request_id"] = request_id
    if session_key:
        payload["session_key"] = session_key
    return payload


def stop_ack_payload(stopping: list[str]) -> dict[str, Any]:
    """Answer a ``stop``: the request ids that were told to stop (possibly none)."""
    return {"type": "stop_ack", "stopping": list(stopping)}


def delta_payload(text: str) -> dict[str, Any]:
    return {"type": "delta", "text": text}


def reasoning_payload(text: str) -> dict[str, Any]:
    """One chunk of the model's thinking (docs/WIRE_CONTRACT.md, ``reasoning``).

    A separate channel from ``delta``: the app renders it as the collapsible
    thinking block above the answer and never folds it into the reply text.
    Streamed live per chunk as the backend relays ``kind: "reasoning"`` frames;
    replayed as one event per stored assistant turn (see
    ``StateStore.replay_events``)."""
    return {"type": "reasoning", "text": text}


def tool_payload(**fields: Any) -> dict[str, Any]:
    """One native tool call, after its result is known (docs/WIRE_CONTRACT.md,
    "Tool events and timestamps"). ``fields`` is what
    :func:`chuk_agents_runtime.tool_events.tool_event_fields` built: ``name``,
    ``arguments``, ``call_id``?, ``command``?, ``result``, the projected
    ``exit_code`` / ``stdout`` / ``stderr`` / ``timed_out`` when the result had
    them, ``status``, ``started_at``, ``completed_at``, ``duration_ms``. Live
    and replay share that shape, so the app draws the same card for both."""
    return {"type": "tool", **fields}


def file_payload(
    *,
    name: str,
    mime_type: str,
    data: bytes,
    max_bytes: int = MAX_FILE_BYTES,
    document: dict | None = None,
) -> dict[str, Any]:
    """Build a ``file`` event: one produced file on its way to the user.

    ``size`` is the raw byte count and ``data`` is that same content base64'd,
    so a receiver can check the decode against the declared length instead of
    trusting it. Raises :class:`PayloadTooLarge` past ``max_bytes``; the caller
    reports that to the model as a normal tool failure.
    """
    if not isinstance(data, (bytes, bytearray)):
        raise TypeError("file data must be bytes")
    size = len(data)
    if size == 0:
        raise ValueError("file is empty")
    if size > max_bytes:
        raise PayloadTooLarge(
            f"file is {size} bytes, over the {max_bytes} byte event limit"
        )
    return {
        "type": "file",
        "name": name,
        "mime_type": mime_type,
        "size": size,
        "data": base64.b64encode(bytes(data)).decode("ascii"),
        **({"document": document} if document is not None else {}),
    }


def subagent_payload(event: dict[str, Any]) -> dict[str, Any]:
    """Wrap one supervisor event (§7.6) as an in-frame ``subagent`` event.

    Nested rather than flattened: the supervisor's own events already carry a
    ``type`` (``subagent_state`` / ``subagent_output``), and merging two type
    fields into one dict is how a wire format starts lying about itself. The app
    renders the subagent list from ``event``.
    """
    return {"type": "subagent", "event": event}


def room_create_payload(
    *, room_id: str, name: str, members: list[dict]
) -> dict[str, Any]:
    """App -> host: create a room on the host so ``room_task`` can drive it
    (§16.1). ``members`` is ``[{"agent_id": ..., "handle": ...}]`` in room order;
    the app owns the ``room_id`` and the host stores the room under it."""
    return {
        "type": "room_create",
        "room_id": room_id,
        "name": name,
        "members": members,
    }


def room_add_member_payload(
    *, room_id: str, agent_id: str, handle: str
) -> dict[str, Any]:
    """App -> host: add an agent to an existing room (§16.1)."""
    return {
        "type": "room_add_member",
        "room_id": room_id,
        "agent_id": agent_id,
        "handle": handle,
    }


def room_remove_member_payload(*, room_id: str, agent_id: str) -> dict[str, Any]:
    """App -> host: remove an agent from a room (§16.1)."""
    return {"type": "room_remove_member", "room_id": room_id, "agent_id": agent_id}


def room_rename_payload(*, room_id: str, name: str) -> dict[str, Any]:
    """App -> host: rename a room (§16.1)."""
    return {"type": "room_rename", "room_id": room_id, "name": name}


def room_delete_payload(*, room_id: str) -> dict[str, Any]:
    """App -> host: forget a room (§16.1) — drop it from the store and its stored
    transcript, so nothing about it is left behind."""
    return {"type": "room_delete", "room_id": room_id}


def room_history_request_payload(*, room_id: str) -> dict[str, Any]:
    """App -> host: replay a reopened room's stored transcript (§16.1). The host
    answers with one ``room_history`` frame."""
    return {"type": "room_history_request", "room_id": room_id}


def room_history_payload(*, room_id: str, turns: list[dict]) -> dict[str, Any]:
    """Host -> app: a room's stored turns, in spoken order. Each turn is the same
    shape a live ``room_turn`` carries, minus its own ``type`` wrapper."""
    return {"type": "room_history", "room_id": room_id, "turns": turns}


def room_task_payload(*, room_id: str, message: str) -> dict[str, Any]:
    """The app -> host frame that starts a group-room exchange (§16.1). Names the
    room and carries the user's message; the host looks the room's members up in
    its RoomStore and drives them, streaming ``room_turn`` / ``room_done`` back."""
    return {"type": "room_task", "room_id": room_id, "message": message}


def room_turn_payload(
    *,
    room_id: str,
    round: int,
    agent_id: str,
    handle: str,
    text: str,
    kind: str = "agent",
    routed_by: dict | None = None,
    to_agent_id: str | None = None,
    to_handle: str | None = None,
) -> dict[str, Any]:
    """One member's turn in a group room (§16.1). Streamed as it happens, so the
    app renders the back-and-forth live rather than after the whole exchange.

    ``room_id`` names which room the turn belongs to, so the app routes it to the
    right open room — several rooms can run at once. ``kind`` is ``agent`` (a
    reply) or ``handoff`` (a task the lead gave ``to_agent_id``/``to_handle``);
    ``routed_by`` says why a router chose this speaker (``{"mode": "auto",
    "confidence": 0.94, "fallback": false}`` or ``{"mode": "lead"}``). The
    optional keys are left out when unset, so an old app sees the old frame."""
    payload: dict[str, Any] = {
        "type": "room_turn",
        "room_id": room_id,
        "round": round,
        "agent_id": agent_id,
        "handle": handle,
        "text": text,
    }
    if kind != "agent":
        payload["kind"] = kind
    if routed_by:
        payload["routed_by"] = routed_by
    if to_agent_id is not None:
        payload["to_agent_id"] = to_agent_id
    if to_handle is not None:
        payload["to_handle"] = to_handle
    return payload


def room_working_payload(*, room_id: str, agent_id: str, handle: str) -> dict[str, Any]:
    """Host -> app: a member of the group just started its turn (§16.1), so the
    app can show who is working before the reply arrives."""
    return {
        "type": "room_working",
        "room_id": room_id,
        "agent_id": agent_id,
        "handle": handle,
    }


def room_list_payload(*, rooms: list[dict]) -> dict[str, Any]:
    """Host -> app: every group the host keeps, with members and settings, in
    answer to ``room_list_request``. The app restores its group list from it."""
    return {"type": "room_list", "rooms": rooms}


def room_done_payload(
    *, room_id: str, reason: str, messages_sent: int, rounds: int
) -> dict[str, Any]:
    """The room exchange ended. ``reason`` is a RoomSession/RoomRunner stop
    string (``no_more_mentions`` / ``rounds_exhausted`` / ``messages_exhausted``
    / ``stopped`` / ``turn_failed``) so the app can name why without guessing."""
    return {
        "type": "room_done",
        "room_id": room_id,
        "reason": reason,
        "messages_sent": messages_sent,
        "rounds": rounds,
    }


#: The ``heartbeat.phase`` words (docs/WIRE_CONTRACT.md). A client ignores an
#: unknown word, so the list may grow.
PHASE_QUEUED = "queued"
PHASE_PREPARING = "preparing"
PHASE_MODEL = "model"
PHASE_TOOL = "tool"
PHASE_WAITING_USER = "waiting_user"
#: A failed model call waits for its next attempt; the beat carries ``retry``.
PHASE_RETRYING = "retrying"
HEARTBEAT_PHASES = (
    PHASE_QUEUED,
    PHASE_PREPARING,
    PHASE_MODEL,
    PHASE_TOOL,
    PHASE_WAITING_USER,
    PHASE_RETRYING,
)


def heartbeat_payload(
    *,
    run_id: str = "",
    session_key: str = "",
    seq: int = 0,
    elapsed: float | None = None,
    phase: str | None = None,
    tool: str | None = None,
    retry: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Build a ``heartbeat``: the run named by ``run_id`` is still running.

    Emitted on a fixed interval for the life of the run and never persisted (see
    the wire-format note above). ``seq`` counts up from 1 per run, so a client
    can see a gap; ``elapsed`` is seconds since the run started, left out when
    the caller does not measure it. ``phase`` is what the run does now, and
    ``tool`` the tool that runs (sent with phase ``tool`` only); both are left
    out when unset. ``retry`` (phase ``retrying`` only) says when the failed
    model call is asked again: ``attempt``, ``in`` (seconds), ``reason`` and
    ``gives_up_in`` (seconds until the turn fails). A run parked on a paused
    AI service adds ``paused: true`` and ``retry_at`` (ISO 8601 UTC), with
    ``reason: "upstream_paused"`` (docs/WIRE_CONTRACT.md, ``heartbeat.retry``).
    """
    payload: dict[str, Any] = {"type": "heartbeat", "seq": int(seq)}
    if run_id:
        payload["run_id"] = run_id
    if session_key:
        payload["session_key"] = session_key
    if elapsed is not None:
        payload["elapsed"] = round(float(elapsed), 3)
    if phase:
        payload["phase"] = phase
        if phase == PHASE_TOOL and tool:
            payload["tool"] = tool
        if phase == PHASE_RETRYING and retry:
            payload["retry"] = dict(retry)
    return payload


def done_payload(
    *,
    final_answer: str | None,
    reason: str,
    iterations: int,
    tokens_spent: int = 0,
    run_id: str | None = None,
    while_away: bool = False,
    run_stamps: dict[str, Any] | None = None,
    host_notified: bool = False,
    session_key: str | None = None,
    cost: dict[str, Any] | None = None,
    automation_result: dict[str, Any] | None = None,
    goal: dict[str, Any] | None = None,
    input_returned: bool = False,
) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "type": "done",
        "final_answer": final_answer,
        "reason": reason,
        "iterations": iterations,
        # Prompt + completion tokens the run spent, so the app can show a cost
        # (§7.6). Zero when the backend reported no usage.
        "tokens_spent": tokens_spent,
    }
    # docs/WIRE_CONTRACT.md: which run ended, and whether it ended with no app
    # attached (so the app shows "answer ready" instead of a live end).
    if run_id:
        payload["run_id"] = run_id
    if while_away:
        payload["while_away"] = True
    # "Run timestamps on done": the run's clock and message rows from its
    # ``runs`` row (``started_at`` / ``finished_at`` / ``first_mid`` /
    # ``last_mid``). ``last_mid`` is what moves the app's replay cursor past a
    # live run, so the next replay does not send that run again.
    if run_stamps:
        payload.update(run_stamps)
    # docs/WIRE_CONTRACT.md, "Automations": the host itself notifies on this
    # run (a fired automation), so the app skips its own local toast.
    if session_key is not None:
        payload["session_key"] = session_key
    if host_notified:
        payload["host_notified"] = True
    # docs/WIRE_CONTRACT.md, "Cost per run and weekly budget": what the run
    # cost (``chuk_agents_runtime.cost.cost_block``). Absent when nothing was
    # spent or measured.
    if cost:
        payload["cost"] = dict(cost)
    # docs/WIRE_CONTRACT.md, "Event triggers": the outcome of a fired
    # ``on_change`` automation run. ``changed: false`` = nothing new: the host
    # did not notify, and the app collapses the run to "no change".
    if automation_result is not None:
        payload["automation_result"] = dict(automation_result)
    # docs/WIRE_CONTRACT.md, "Goal mode": the session's goal after this run,
    # with ``continues: true`` when the host already queued the next round.
    if goal is not None:
        payload["goal"] = dict(goal)
    # Research #107: the run ended before its first model step; the user's
    # prompt waits, unanswered, in the thread and goes with the next run.
    if input_returned:
        payload["input_returned"] = True
    return payload


#: ``done.reason`` of a run the weekly budget refused before it started
#: (docs/WIRE_CONTRACT.md, "Cost per run and weekly budget").
REASON_BUDGET_EXCEEDED = "budget_exceeded"


def budget_warning_payload(
    *,
    agent_id: str,
    session_key: str,
    level: str,
    spent_eur: float,
    budget_eur: float,
    week_starts_at: float,
) -> dict[str, Any]:
    """Host -> app: an agent's spend this week reached 80 % (``warning``)
    or 100 % (``exceeded``) of its ``budget_weekly``. Sent once per level and
    week, as an event on the run's stream that crossed it."""
    return {
        "type": "budget_warning",
        "agent_id": agent_id,
        "session_key": session_key,
        "level": level,
        "currency": "EUR",
        "spent_eur": round(float(spent_eur), 6),
        "budget_eur": round(float(budget_eur), 2),
        "week_starts_at": float(week_starts_at),
    }


# -- automations (docs/WIRE_CONTRACT.md, "Automations") ----------------------


def automation_list_payload(automations: list[dict[str, Any]]) -> dict[str, Any]:
    """Host -> app: the answer to an ``automation_list`` request. One entry per
    automation, in the ``automation`` event's field shape minus ``event``."""
    return {"type": "automation_list", "automations": list(automations)}


def automation_control_payload(*, automation_id: str, action: str) -> dict[str, Any]:
    """App -> host: pause / resume / cancel one automation."""
    return {"type": "automation_control", "id": automation_id, "action": action}


def automation_create_payload(
    *,
    session_key: str,
    kind: str,
    spec: dict[str, Any] | str,
    prompt: str,
    name: str | None = None,
    notify: str | None = None,
) -> dict[str, Any]:
    """App -> host: create a ``schedule`` / ``watch_url`` / ``mail`` automation
    in ``session_key`` (docs/WIRE_CONTRACT.md, "Event triggers")."""
    payload: dict[str, Any] = {
        "type": "automation_create",
        "session_key": session_key,
        "kind": kind,
        "spec": spec,
        "prompt": prompt,
    }
    if name:
        payload["name"] = name
    if notify:
        payload["notify"] = notify
    return payload


#: The fields an ``automation_update`` may change (docs/WIRE_CONTRACT.md,
#: "Automation guards" adds the last three).
AUTOMATION_UPDATE_KEYS: tuple[str, ...] = (
    "name", "prompt", "spec", "notify", "allow_chaining", "catch_up", "target",
)


def automation_update_payload(*, automation_id: str, **changes: Any) -> dict[str, Any]:
    """App -> host: change ``name`` / ``prompt`` / ``spec`` / ``notify`` /
    ``allow_chaining`` / ``catch_up`` / ``target`` of one automation. Only the
    given keys change."""
    payload: dict[str, Any] = {"type": "automation_update", "id": automation_id}
    for key in AUTOMATION_UPDATE_KEYS:
        if key in changes:
            payload[key] = changes[key]
    return payload


def automation_saved_payload(result: dict[str, Any]) -> dict[str, Any]:
    """Host -> app: the terminal answer to ``automation_create`` /
    ``automation_update``: ``{"ok": true, "automation": {...}}`` or
    ``{"ok": false, "error": "<text>"}``. A ``request_id`` the host copied
    from the app's request is sent back at the top level (both outcomes), so
    the app matches the answer to its request."""
    request_id = result.get("request_id")
    echo = {"request_id": request_id} if isinstance(request_id, str) and request_id else {}
    if result.get("ok"):
        row = {k: v for k, v in result.items() if k not in ("ok", "request_id")}
        return {"type": "automation_saved", "ok": True, "automation": row, **echo}
    return {
        "type": "automation_saved",
        "ok": False,
        "error": str(result.get("error") or "failed"),
        **echo,
    }


def automation_list_request_payload(session_key: str | None = None) -> dict[str, Any]:
    """App -> host: list the automations (of one session, or all)."""
    payload: dict[str, Any] = {"type": "automation_list"}
    if session_key:
        payload["session_key"] = session_key
    return payload


def agent_create_payload(
    *, agent_id: str, name: str, template: dict[str, Any] | None = None
) -> dict[str, Any]:
    """App -> host: the user created an agent in the app (docs/WIRE_CONTRACT.md,
    "Agent names"). The app owns the id; the host keeps the name.
    ``template`` (``{"id", "persona"}``, "Agent templates") is additive: the
    host writes the persona into the new agent's soul.md."""
    payload: dict[str, Any] = {"type": "agent_create", "agent_id": agent_id, "name": name}
    if template:
        payload["template"] = dict(template)
    return payload


def agent_rename_payload(*, agent_id: str, name: str) -> dict[str, Any]:
    """App -> host: the user renamed an agent (the host agent included)."""
    return {"type": "agent_rename", "agent_id": agent_id, "name": name}


def agent_list_request_payload() -> dict[str, Any]:
    """App -> host: list every agent name this host keeps."""
    return {"type": "agent_list"}


def agent_list_payload(
    agents: list[dict[str, Any]], deleted: list[str] | None = None
) -> dict[str, Any]:
    """Host -> app: the agent names. One entry per id:
    ``{"agent_id", "name", "host"}`` — ``host`` marks the agent that runs
    on this host. Answers ``agent_list`` and follows every applied
    ``agent_create`` / ``agent_rename`` / ``agent_delete``, and every name an
    agent gave itself (``rename_self``). ``deleted`` (additive) lists the ids
    the app must drop from its roster."""
    payload: dict[str, Any] = {"type": "agent_list", "agents": list(agents)}
    if deleted is not None:
        payload["deleted"] = [str(x) for x in deleted if isinstance(x, str) and x]
    return payload


def agent_delete_payload(*, agent_id: str) -> dict[str, Any]:
    """App -> host: the user deleted an agent. The host forgets its name and
    lists the id under ``agent_list.deleted`` for every other device."""
    return {"type": "agent_delete", "agent_id": agent_id}


def skills_list_payload(
    skills: list[dict[str, Any]], errors: list[str] | tuple[str, ...] = ()
) -> dict[str, Any]:
    """Host -> app: the answer to a ``skills_list`` request AND to a
    ``skill_control`` (docs/WIRE_CONTRACT.md, "Skills"). Every skill on the
    host, enabled or not; ``errors`` names what could not be loaded or what a
    control refused."""
    return {"type": "skills_list", "skills": list(skills), "errors": list(errors)}


def skill_control_payload(*, name: str, action: str) -> dict[str, Any]:
    """App -> host: switch one skill ``enable`` / ``disable``."""
    return {"type": "skill_control", "name": name, "action": action}


def skills_list_request_payload() -> dict[str, Any]:
    """App -> host: list every skill of the host."""
    return {"type": "skills_list"}


def skill_proposal_payload(
    *,
    proposal_id: str,
    agent_id: str,
    name: str,
    description: str,
    body: str,
    kind: str = "create",
    origin: str | None = None,
) -> dict[str, Any]:
    """Host -> app, on the run's stream and persisted for replay: the agent
    offers to save a skill (docs/WIRE_CONTRACT.md, "Skill proposals").
    ``kind`` is ``create`` (a new skill) or ``patch`` (a new version of the
    skill ``name``); ``origin`` is ``review`` for a background review's
    proposal and absent for the agent's own ``propose_skill``."""
    payload: dict[str, Any] = {
        "type": "skill_proposal",
        "proposal_id": proposal_id,
        "agent_id": agent_id,
        "name": name,
        "description": description,
        "body": body,
        "kind": kind,
    }
    if origin:
        payload["origin"] = origin
        if origin == "review":
            # The typed source chip (docs/WIRE_CONTRACT.md, "Typed source on
            # synthetic rows").
            payload["source"] = "review"
    return payload


def skill_proposal_decision_payload(
    *,
    proposal_id: str,
    accept: bool,
    name: str | None = None,
    description: str | None = None,
    body: str | None = None,
) -> dict[str, Any]:
    """App -> host: save (with the user's edits) or dismiss a proposal."""
    payload: dict[str, Any] = {
        "type": "skill_proposal_decision",
        "proposal_id": proposal_id,
        "accept": accept,
    }
    for key, value in (("name", name), ("description", description), ("body", body)):
        if value is not None:
            payload[key] = value
    return payload


def skill_proposal_result_payload(result: dict[str, Any]) -> dict[str, Any]:
    """Host -> app: the terminal answer to a ``skill_proposal_decision``.
    ``result`` comes from ``chuk_agents_runtime.skill_proposals.decide_skill_proposal``."""
    return {"type": "skill_proposal_result", **result}


def agent_status_request_payload(session_key: str = "default") -> dict[str, Any]:
    """App -> host: what is this agent running on, what has it spent, how
    long has it been at it (docs/WIRE_CONTRACT.md, "Agent status")."""
    return {"type": "agent_status", "session_key": session_key}


def agent_status_payload(
    *,
    session_key: str,
    model: dict[str, Any] | None = None,
    tokens: dict[str, Any] | None = None,
    runtime: dict[str, Any] | None = None,
    sandbox: dict[str, Any] | None = None,
    cost: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Host -> app: the answer to an ``agent_status`` request, and the same
    frame the host pushes after every run of that session.

    Every block is measured, never guessed. A block the host cannot measure is
    **absent**, so the app can tell "nothing to report" from "zero": the panel
    shows a figure only for a block that is here.
    """
    body: dict[str, Any] = {"type": "agent_status", "session_key": session_key}
    if model:
        body["model"] = dict(model)
    if tokens:
        body["tokens"] = dict(tokens)
    if runtime:
        body["runtime"] = dict(runtime)
    if sandbox:
        body["sandbox"] = dict(sandbox)
    if cost:
        body["cost"] = dict(cost)
    return body


def mcp_tools_payload(
    *,
    session_key: str,
    servers: list[dict[str, Any]],
    signed_out_ack: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Build an ``mcp_tools`` frame (docs/WIRE_CONTRACT.md, inbound to the app):
    what each forwarded connector actually answered with when the host dialled
    it.

    The app never connects to an MCP server itself — the host does, at task time
    — so without this frame the connector list can only say "0 tools" about a
    server that is working perfectly. One frame carries every server of the
    session, because they are discovered together.

    Each entry is ``{id?, name, connected, tools: [{name, description}], error?,
    error_kind?}``; ``error_kind`` is ``auth``, ``network`` or ``other``.
    ``id`` is the device's own connector id, echoed when the device sent one, so
    the app can match without guessing on the name.
    """
    payload: dict[str, Any] = {
        "type": "mcp_tools",
        "session_key": session_key,
        "servers": list(servers),
    }
    if signed_out_ack:
        # The sign-outs (``mcp_signed_out``) this host has forgotten: the
        # device drops them from its outbox.
        payload["signed_out_ack"] = list(signed_out_ack)
    return payload


def mcp_credentials_payload(
    *,
    session_key: str,
    name: str,
    url: str,
    oauth: dict[str, Any],
    access_token: str | None = None,
    connector_id: str | None = None,
    rotated_at: str | None = None,
) -> dict[str, Any]:
    """Build a ``mcp_credentials`` frame (docs/WIRE_CONTRACT.md, inbound to the
    app): the host refreshed a connector and the provider ROTATED its refresh
    token, so the device's copy is dead. The app overwrites its record's
    refresh_token / expires_at / access_token (only when ``oauth.client_id``
    matches its record) and forwards the new token next time.

    Field names are exactly those of the outgoing ``mcp_servers`` entry, so both
    sides share one projection. ``client_secret`` is never sent back — the device
    is where it came from. ``id`` is echoed verbatim when the device sent one.
    """
    from datetime import UTC, datetime

    clean_oauth = {k: v for k, v in (oauth or {}).items() if k != "client_secret"}
    payload: dict[str, Any] = {
        "type": "mcp_credentials",
        "session_key": session_key,
        "name": name,
        "url": url,
        "oauth": clean_oauth,
        "rotated_at": rotated_at or datetime.now(UTC).isoformat(),
    }
    if connector_id:
        payload["id"] = connector_id
    if access_token:
        payload["access_token"] = access_token
    return payload


def error_payload(message: str) -> dict[str, Any]:
    return {"type": "error", "message": message}


#: ``error.code`` of a frame whose ``type`` this host does not know. Not a run
#: failure: the app drops it (debug log only) and never ends a thread's stream
#: with it (CHAT-261).
UNSUPPORTED_TYPE_CODE = "unsupported_type"

#: Named in ``host_route.capabilities``: this host takes ``thread_reads_get``,
#: ``thread_read`` and ``thread_unread`` (#117). The app sends them only to a
#: host that names it (CHAT-261).
THREAD_READS_CAPABILITY = "thread_reads"


def unsupported_type_payload(kind: object) -> dict[str, Any]:
    """The answer to a frame of an unknown ``type``. ``request_type`` names the
    refused type, so the app can tell it from a run error without reading the
    message text."""
    request_type = kind if isinstance(kind, str) else repr(kind)
    return {
        "type": "error",
        "code": UNSUPPORTED_TYPE_CODE,
        "request_type": request_type,
        "message": f"unknown payload type: {kind!r}",
    }


# -- secrets (docs/WIRE_CONTRACT.md, "Secrets") -------------------------------


def secrets_payload(
    entries: dict[str, str] | list[dict[str, str]],
    *,
    revision: int = 0,
    request_id: str | None = None,
) -> dict[str, Any]:
    """App -> host: the user's WHOLE secret set. The host replaces what it
    holds; a name missing here is gone on the host too. ``request_id`` ties
    the frame to the ``secret_request`` it answers (also on cancel, with the
    set unchanged). Built here so a test and a controller send the exact
    shape the app sends."""
    if isinstance(entries, dict):
        listed = [{"name": k, "value": v} for k, v in entries.items()]
    else:
        listed = [dict(e) for e in entries]
    payload: dict[str, Any] = {
        "type": "secrets",
        "entries": listed,
        "revision": int(revision),
    }
    if request_id:
        payload["request_id"] = request_id
    return payload


def secret_request_payload(
    *, request_id: str, session_key: str, names: list[str], purpose: str
) -> dict[str, Any]:
    """Host -> app: the model asked for these secrets by name. The run BLOCKS
    until a ``secrets`` frame with this ``request_id`` arrives, a stop fires,
    or the timeout passes. The app shows one field per name over the thread
    ``session_key`` names."""
    return {
        "type": "secret_request",
        "request_id": request_id,
        "session_key": session_key,
        "names": list(names),
        "purpose": purpose,
    }


def debug_context_payload(
    *,
    session_key: str,
    round: int,
    messages: list[dict],
    stats: dict[str, Any],
) -> dict[str, Any]:
    """The debug "copy raw context" event (opt-in per task via ``debug``).

    Carries the EXACT message list the loop sent to the model for this round and
    the context ladder's stats (``tier`` / ``pressure`` / ``tokens_before`` /
    ``tokens_after``), so the app can show and copy what really went on the wire.
    Streamed once per model round; never sent unless the task asked for it.
    """
    return {
        "type": "debug_context",
        "session_key": session_key,
        "round": round,
        "messages": messages,
        "stats": stats,
    }


# -- live browser view (§9.1) -------------------------------------------------
#
# The user watches and controls the agent's sandbox Chromium over a raw RFB
# (VNC) byte stream tunneled inside the sealed channel — no new ports, no RFB
# parsing on either the host or the executor. The executor runs x11vnc in the
# container and a `docker exec socat` pipe to its localhost RFB port; the bytes
# in both directions are these payloads. The Flutter side speaks RFB (via
# flutter_rfb over a loopback socket), so nothing here interprets the stream —
# `browser_data` is an opaque chunk each way.
#
# `browser_start` / `browser_stop` are app -> executor control frames (parsed,
# not built here). `browser_data` flows BOTH ways: executor -> app carries the
# RFB server's bytes, app -> executor carries the RFB client's bytes (its
# handshake and every pointer/key event). `browser_view` is executor -> app
# status (started / stopped / error), so the app can show or dismiss the view.

#: A single RFB chunk is small (a framebuffer tile or a burst of client input),
#: so the whole-file 8 MiB ceiling would be absurd here. Bound each chunk so a
#: runaway read cannot seal a giant frame; the pump simply sends more payloads.
MAX_BROWSER_CHUNK = 512 * 1024


def browser_data_payload(data: bytes, *, max_bytes: int = MAX_BROWSER_CHUNK) -> dict[str, Any]:
    """One raw RFB byte chunk, base64'd (JSON cannot hold bytes). Bidirectional."""
    if not isinstance(data, (bytes, bytearray)):
        raise TypeError("browser data must be bytes")
    size = len(data)
    if size == 0:
        raise ValueError("browser chunk is empty")
    if size > max_bytes:
        raise PayloadTooLarge(
            f"browser chunk is {size} bytes, over the {max_bytes} byte limit"
        )
    return {
        "type": "browser_data",
        "size": size,
        "data": base64.b64encode(bytes(data)).decode("ascii"),
    }


#: Machine-readable ``browser_view.reason`` codes (bead cowork-qp5i). The app
#: used to read the English ``message`` ("no page open", "no browser open") to
#: decide whether a browser is there; these codes say the same thing without a
#: substring match, and they say WHY when there is nothing to show.
#:
#: On ``started``:
#:   ``""``          the view is live and a page is on the display
#:   ``opening``     live, but empty: the browser is being opened right now and
#:                   the picture grows into this same stream
#:   ``no_browser``  live and empty, and nothing here can open a page
#:   ``reconnected`` the pipe had dropped and is live again. The RFB SESSION is
#:                   new — x11vnc starts its protocol from the version string
#:                   again — so the app must dial a fresh RFB client at the
#:                   loopback socket instead of feeding the old one. The picture
#:                   on screen may stay until the new one paints over it.
#: On ``reconnecting``:
#:   ``reconnecting`` the pipe dropped and the executor is dialling back in.
#:                   Nothing is wrong yet and nothing was torn down; the last
#:                   picture is still the truth about the remote screen, so the
#:                   app should keep showing it rather than go black.
#: On ``error``:
#:   ``no_sandbox``        this executor has no docker sandbox to watch
#:   ``no_display``        no box has a browser display (nothing is running)
#:   ``vnc_start_failed``  x11vnc did not come up
#:   ``exec_failed``       the sandbox could not be reached at all
#:   ``bridge_failed``     the byte pipe to x11vnc could not be opened
BROWSER_VIEW_REASONS = (
    "opening", "no_browser", "no_sandbox", "no_display",
    "vnc_start_failed", "exec_failed", "bridge_failed",
    "reconnecting", "reconnected",
)


def browser_view_payload(
    status: str, *, message: str = "", password: str | None = None,
    vnc_available: bool = False, reason: str = "", inspection_stream: str | None = None,
) -> dict[str, Any]:
    """Executor -> app status for the live browser view.

    ``status`` is ``"started"`` (the stream is live, the app may show the view),
    ``"reconnecting"`` (the pipe dropped and the executor is dialling back in —
    nothing is torn down and the last picture still stands), ``"stopped"``
    (torn down — user asked, or the pipe/container went away for good), or
    ``"error"`` (could not bring the view up; ``message`` says why). Two more
    are unsolicited and about the BROWSER, not the stream (Bead cowork-vzm):
    ``"opened"`` — the agent has a browser window now — and ``"closed"``. They
    are sent once per change, so the app can show its button only while there
    is something to look at; see :func:`browser_state_from_tool`.

    ``reason`` is the machine-readable half of ``message``
    (:data:`BROWSER_VIEW_REASONS`): empty when there is nothing to explain, and
    otherwise a stable code, so the app never has to match English text.

    ``password`` rides only on ``"started"``: the per-view VNC secret x11vnc was
    (re)armed with. It travels inside the sealed frame, so only the paired app
    ever sees it; inside the sandbox the secret sits in a root-only file, so the
    agent's own code cannot read the screen or inject input (§9.1 hardening).
    """
    payload: dict[str, Any] = {
        "type": "browser_view", "status": status, "message": message,
        "vnc_available": vnc_available, "reason": reason,
    }
    if password is not None:
        payload["password"] = password
    # A click belongs to one particular display, even within the same thread.
    if inspection_stream and status == "started":
        payload["inspection_stream"] = inspection_stream
    return payload


# The Playwright MCP server is the agent's browser: Chromium comes up on the
# first ``browser_*`` tool and goes away on ``browser_close``. Its tools reach
# the loop as ``mcp__playwright__browser_<x>`` (``chuk_agents_runtime.mcp_client
# .tool_name``), or wrapped in ``tool_call`` when deferred.
BROWSER_TOOL_PREFIX = "mcp__playwright__"
BROWSER_CLOSE_TOOL = "browser_close"
_TOOL_CALL_WRAPPER = "tool_call"


def _tool_part(name: str) -> str:
    idx = name.rfind("__")
    return name if idx < 0 else name[idx + 2 :]


def browser_state_from_tool(name: Any, arguments: Any, status: Any) -> bool | None:
    """What one finished tool call says about the agent's browser.

    ``True`` = a page is open (any completed Playwright ``browser_*`` tool other
    than ``browser_close``), ``False`` = it is gone (a completed
    ``browser_close``), ``None`` = nothing: not a browser tool, or a call that
    failed and so proves nothing. A ``tool_call`` wrapper is looked through to
    ``arguments["name"]``. Mirrors the app's ``BrowserPresence`` so both sides
    read the same transcript the same way.
    """
    if not isinstance(name, str) or not name:
        return None
    if name == _TOOL_CALL_WRAPPER and isinstance(arguments, dict):
        inner = arguments.get("name")
        if not isinstance(inner, str) or not inner:
            return None
        name = inner
    part = _tool_part(name)
    if not (name.startswith(BROWSER_TOOL_PREFIX) or part.startswith("browser_")):
        return None
    if status != "completed":
        return None
    return part != BROWSER_CLOSE_TOOL


def encode_payload(payload: dict[str, Any]) -> bytes:
    """Serialize an in-frame payload to the bytes a sealer seals."""
    return json.dumps(payload, separators=(",", ":")).encode("utf-8")


def decode_payload(plaintext: bytes) -> dict[str, Any]:
    """Parse the plaintext an opener returns back into a payload dict."""
    return json.loads(plaintext.decode("utf-8"))


# -- relay envelope <-> sealed frame ------------------------------------------

# Relay method names. ``run_task`` opens a task; ``stop`` aborts one; ``event`` is
# a server-initiated progress notification. The terminal is a plain relay
# *response* (no method).
#
# The method is only a routing hint. What the executor acts on is the **payload
# type inside the sealed frame**, because the host that forwards app frames is
# blind by design: it cannot read a frame, so it cannot label it, and it wraps
# everything as ``run_task``. Trusting the cleartext method would mean trusting
# the one layer that is neither encrypted nor signed.
METHOD_RUN_TASK = "run_task"
METHOD_STOP = "stop"
METHOD_EVENT = "event"

#: Envelope methods the executor accepts a sealed controller frame on.
INBOUND_METHODS = (METHOD_RUN_TASK, METHOD_STOP)


def frame_to_b64(sealed_bytes: bytes) -> str:
    """Wire-encode a sealed Agents frame for the ``frame`` envelope field."""
    return base64.b64encode(sealed_bytes).decode("ascii")


def b64_to_frame(value: str) -> bytes:
    """Recover the sealed Agents frame bytes from an envelope ``frame`` field."""
    return base64.b64decode(value)


# -- fragments (docs/WIRE_CONTRACT.md, "Fragments", bead chuk_chat-zhhd) -------

#: The in-frame type of one part of a payload that is too large for one frame.
TYPE_FRAGMENT = "fragment"

#: The largest encoded payload that goes out as one frame, and the size of the
#: payload slice in each fragment. The cloud relay refuses a frame over 1 MiB
#: (``MAX_RELAY_FRAME_SIZE`` in the API server). On the way out, a payload grows
#: by 4/3 twice: the sealed frame is JSON with base64 ciphertext, and the relay
#: envelope carries that frame in base64 again. A fragment adds a third 4/3 (its
#: slice in base64). So 256 KiB of payload is about 455 KiB on the relay, and
#: one fragment about 610 KiB. A ``file`` frame of 415 KB was about 1 000 000
#: bytes on the relay, just under the cap; 1.4 MB was refused.
FRAGMENT_CHUNK_BYTES = 256 * 1024

#: Limits for the receiver. A sender never makes more parts or more bytes than
#: this: ``MAX_FILE_BYTES`` (8 MiB) in base64 is about 11 MiB of payload, which
#: is 43 fragments.
MAX_FRAGMENT_COUNT = 128
MAX_FRAGMENT_TOTAL_BYTES = MAX_FRAGMENT_COUNT * FRAGMENT_CHUNK_BYTES
#: Incomplete payloads a receiver keeps at one time. The oldest goes first.
MAX_PENDING_FRAGMENTS = 4


def fragment_plaintexts(
    encoded: bytes,
    *,
    chunk_bytes: int = FRAGMENT_CHUNK_BYTES,
    fragment_id: str | None = None,
) -> list[bytes]:
    """Split one encoded payload into the plaintexts to seal, in send order.

    A payload of ``chunk_bytes`` or less is returned as it is (one frame,
    byte-identical to before). A larger one becomes ``fragment`` payloads::

        {"type": "fragment", "fragment_id": "<hex>", "index": 0, "count": 3,
         "total_bytes": 1048576, "data": "<base64 of the slice>"}

    The receiver joins the slices in ``index`` order and decodes the result as
    the original payload. The sender seals each fragment as its own frame and
    sends all of them in order, with nothing else between them.
    """
    if chunk_bytes <= 0:
        raise ValueError("chunk_bytes must be positive")
    if len(encoded) <= chunk_bytes:
        return [encoded]
    fid = fragment_id or secrets.token_hex(8)
    count = -(-len(encoded) // chunk_bytes)
    return [
        encode_payload(
            {
                "type": TYPE_FRAGMENT,
                "fragment_id": fid,
                "index": index,
                "count": count,
                "total_bytes": len(encoded),
                "data": base64.b64encode(
                    encoded[index * chunk_bytes : (index + 1) * chunk_bytes]
                ).decode("ascii"),
            }
        )
        for index in range(count)
    ]


class FragmentAssembler:
    """Joins ``fragment`` payloads back into the payload they came from.

    The Python mirror of the app's assembler (``agents_frame_fragments.dart``).
    :meth:`add` returns a payload that is not a fragment unchanged, ``None``
    while a fragmented payload is incomplete, and the whole payload when its
    last part arrives. Bad parts are dropped; they never raise.
    """

    def __init__(self, *, max_pending: int = MAX_PENDING_FRAGMENTS) -> None:
        self._max_pending = max_pending
        # fragment_id -> (count, total_bytes, {index: bytes}), oldest first.
        self._pending: dict[str, tuple[int, int, dict[int, bytes]]] = {}

    def add(self, payload: dict[str, Any]) -> dict[str, Any] | None:
        if payload.get("type") != TYPE_FRAGMENT:
            return payload
        fid = payload.get("fragment_id")
        index = payload.get("index")
        count = payload.get("count")
        total = payload.get("total_bytes")
        data = payload.get("data")
        if (
            not isinstance(fid, str)
            or not fid
            or not isinstance(index, int)
            or not isinstance(count, int)
            or not isinstance(total, int)
            or not isinstance(data, str)
            or not 1 <= count <= MAX_FRAGMENT_COUNT
            or not 0 <= index < count
            or not 0 < total <= MAX_FRAGMENT_TOTAL_BYTES
        ):
            return None
        try:
            part = base64.b64decode(data, validate=True)
        except (ValueError, TypeError):
            return None
        entry = self._pending.get(fid)
        if entry is None:
            while len(self._pending) >= self._max_pending:
                self._pending.pop(next(iter(self._pending)))
            entry = (count, total, {})
            self._pending[fid] = entry
        if entry[0] != count or entry[1] != total:
            self._pending.pop(fid, None)
            return None
        parts = entry[2]
        parts[index] = part
        if sum(len(p) for p in parts.values()) > total:
            self._pending.pop(fid, None)
            return None
        if len(parts) < count:
            return None
        self._pending.pop(fid, None)
        joined = b"".join(parts[i] for i in range(count))
        if len(joined) != total:
            return None
        try:
            whole = decode_payload(joined)
        except (ValueError, UnicodeDecodeError):
            return None
        if not isinstance(whole, dict) or whole.get("type") == TYPE_FRAGMENT:
            return None
        return whole


# -- persisted approval outcome (docs/WIRE_CONTRACT.md, bead cowork-266) ------

APPROVAL_APPROVED = "approved"
APPROVAL_DENIED = "denied"
APPROVAL_BY_USER = "user"
APPROVAL_TIMEOUT = "timeout"
APPROVAL_STOPPED = "stopped"
#: The host closed the wait itself: a browser takeover whose sign-in page is
#: gone (docs/WIRE_CONTRACT.md, "The host may resolve it by itself").
APPROVAL_AUTO = "auto"
APPROVAL_REASONS = (APPROVAL_BY_USER, APPROVAL_TIMEOUT, APPROVAL_STOPPED, APPROVAL_AUTO)


def approval_outcome_fields(
    *, approved: bool, reason: str, at: float, scope: str | None = None
) -> dict[str, Any]:
    """The fields the host patches into a stored ``approval_request`` row once
    the outcome is known: ``decision`` (``approved`` / ``denied``),
    ``decision_reason`` (``user`` / ``timeout`` / ``stopped`` / ``auto``) and
    ``decided_at`` (epoch seconds). A replayed request that carries them is an
    informational card, never a prompt (docs/WIRE_CONTRACT.md, "Persisted
    subagent / file / approval events"). ``scope`` (per-action approvals)
    adds ``decision_scope``: what the user's answer covered."""
    if reason not in APPROVAL_REASONS:
        raise ValueError(f"unknown approval reason: {reason!r}")
    return {
        "decision": APPROVAL_APPROVED if approved else APPROVAL_DENIED,
        "decision_reason": reason,
        "decided_at": float(at),
        **({"decision_scope": scope} if scope else {}),
    }


# -- browser target: the sandbox, or the browser the user already has open ----

#: Which browser a task drives. ``sandbox`` is the default and the old behaviour.
SANDBOX_BROWSER = "sandbox"
USER_BROWSER = "user_browser"
BROWSER_TARGETS = (SANDBOX_BROWSER, USER_BROWSER)

#: Env var a host sets to point every task at the add-on instead of the sandbox.
BROWSER_TARGET_ENV = "AGENTS_BROWSER_TARGET"

#: Where ``agents-extension-mcp`` lives, overridable for a packaged install.
EXTENSION_MCP_ENV = "AGENTS_EXTENSION_MCP"


def browser_target(value: str | None = None) -> str:
    """``user_browser`` only when asked for it; anything else means the sandbox.

    An unknown value is not an error: a task from a newer app naming a target
    this executor does not have must still run, on the target it does have.
    """
    raw = value if value is not None else os.environ.get(BROWSER_TARGET_ENV)
    return USER_BROWSER if (raw or "").strip() == USER_BROWSER else SANDBOX_BROWSER


def extension_mcp_script() -> Path | None:
    """The add-on's MCP server on this machine, or None when it is not there."""
    override = os.environ.get(EXTENSION_MCP_ENV)
    if override:
        path = Path(override).expanduser()
        return path if path.exists() else None
    # agents/executor/src/chuk_agents_executor/protocol.py -> repository root
    root = Path(__file__).resolve().parents[4]
    path = root / "tools" / "agents-extension-mcp" / "agents_extension_mcp.py"
    return path if path.exists() else None


def extension_mcp_entry(session_key: str | None = None) -> dict | None:
    """The MCP server entry for the user's own browser.

    Named ``playwright`` on purpose: the agent builds its tool names as
    ``mcp__<server>__<tool>``, and every other part of Agents matches on
    ``mcp__playwright__browser_*``. The name is the compatibility seam, not a
    claim about what drives the page — behind it is the add-on, over a unix
    socket, with no Playwright anywhere.

    ``session_key`` names the agent to the host's browser broker
    (``user_browser.py``), which lets one agent hold the browser at a time.
    """
    script = extension_mcp_script()
    if script is None:
        return None
    entry: dict = {"name": "playwright", "command": sys.executable, "args": [str(script)]}
    if session_key:
        entry["env"] = {"AGENTS_BROWSER_SESSION": str(session_key)}
    return entry

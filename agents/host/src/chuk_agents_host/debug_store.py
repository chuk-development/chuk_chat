"""The chat view of ``agents-host debug``: agents, their chats, and a chat as
a transcript, read from the executor's state store.

The store (``executor-state.db``) holds every chat's full history, so this
works for runs from before content tracing too. It is opened READ-ONLY
(``mode=ro``) for each request and closed at once: no write, no lock held
between requests. The trace, when there is one, adds the timings (a tool row's
``tool_call_id`` is the trace's ``call_id``); without a trace entry a step
shows no trace time.

Shapes this module knows (written by the runtime's loop, the executor and the
roster):

- ``session_routes``: session key -> session id. A side run (a second task the
  user sent while the first one ran) works in its own session
  ``<key>~side~<first 12 of its run id>``, which starts as a copy of the main
  chat; the copied part is skipped here.
- ``messages``: one row per conversation entry, ``content`` is JSON with a
  ``role``. ``assistant`` rows carry ``content`` (the text), ``reasoning``
  and ``tool_calls``; ``tool`` rows carry ``tool_call_id``, ``name`` and the
  result; ``user`` rows may carry ``steered: true``; ``event`` rows are what
  the agent sent to the user mid-run; ``clock``/``memory``/``skill``/
  ``context`` rows are notes the runtime added.
- ``runs``: one row per run with its message range ``(first_mid, last_mid]``.
- ``roster.db`` ``coworker_names``: the agent's display name per session key.
"""

from __future__ import annotations

import json
import sqlite3
import time
from contextlib import closing
from pathlib import Path
from typing import Any

#: A tool call slower than this gets the "slow" marker.
SLOW_TOOL_MS = 10_000.0
#: How many rows a transcript page holds by default.
DEFAULT_ROWS = 600
#: A string longer than this is cut (head and tail kept) before it is sent.
MAX_STRING = 200_000
#: A run counts as running when it has no finish and this little silence.
RUNNING_STATES = ("running", "queued", "started")
SIDE_SEP = "~side~"
NOTE_ROLES = ("clock", "memory", "skill", "skill_catalog", "context")


def _connect(path: Path) -> sqlite3.Connection | None:
    if not path.is_file():
        return None
    try:
        conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=2.0, check_same_thread=False)
    except sqlite3.Error:
        return None
    conn.row_factory = sqlite3.Row
    return conn


def _loads(raw: Any) -> Any:
    if not isinstance(raw, str):
        return raw
    try:
        return json.loads(raw)
    except (TypeError, ValueError):
        return raw


def _cap(value: Any) -> Any:
    if isinstance(value, str) and len(value) > MAX_STRING:
        half = MAX_STRING // 2
        return f"{value[:half]}\n…[{len(value) - MAX_STRING} chars cut]…\n{value[-half:]}"
    return value


def _text(value: Any) -> str:
    """A message ``content`` as text (a list of parts is joined)."""
    if value is None:
        return ""
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        out = []
        for part in value:
            if isinstance(part, dict):
                out.append(str(part.get("text") or part.get("content") or ""))
            else:
                out.append(str(part))
        return "\n".join(item for item in out if item)
    if isinstance(value, dict):
        return json.dumps(value, ensure_ascii=False)
    return str(value)


def base_key(session_key: str) -> str:
    return session_key.split(SIDE_SEP, 1)[0]


class ChatStore:
    """Reads the executor state store and the roster for the debug page."""

    def __init__(self, workspace: str | Path, *, trace_index: Any = None, clock=time.time) -> None:
        self.workspace = Path(workspace).expanduser()
        self.state_path = self.workspace / "executor-state.db"
        self.roster_path = self.workspace / "roster.db"
        self.trace = trace_index
        self._clock = clock

    @property
    def available(self) -> bool:
        return self.state_path.is_file()

    # -- names -----------------------------------------------------------

    def _names(self) -> dict[str, str]:
        names: dict[str, str] = {}
        conn = _connect(self.roster_path)
        if conn is None:
            return names
        with closing(conn):
            try:
                for row in conn.execute("SELECT agent_id, name FROM coworker_names"):
                    names[str(row["agent_id"])] = str(row["name"])
                host = conn.execute("SELECT name FROM agents ORDER BY created_at LIMIT 1").fetchone()
                if host is not None:
                    names.setdefault("__host__", str(host["name"]))
            except sqlite3.Error:
                pass
        return names

    @staticmethod
    def _agent_name(key: str, names: dict[str, str]) -> str:
        if key in names:
            return names[key]
        if key.startswith("host:"):
            return f"Host ({names.get('__host__', key[5:])})"
        parts = key.split(":")
        if len(parts) >= 2 and parts[0] == "local":
            return parts[1]
        return key

    # -- agents and chats -------------------------------------------------

    def _runs(self, conn: sqlite3.Connection, where: str = "", args: tuple = ()) -> list[dict]:
        try:
            rows = conn.execute(
                "SELECT run_id, session_id, session_key, prompt, state, reason, first_mid, last_mid, "
                "user_mid, started_at, finished_at, model_calls, tool_ms, model_wait_ms, "
                "prompt_tokens, completion_tokens, origin, model FROM runs " + where + " ORDER BY started_at",
                args,
            ).fetchall()
        except sqlite3.Error:
            return []
        return [dict(row) for row in rows]

    def _running(self, run: dict) -> bool:
        return run.get("finished_at") is None and str(run.get("state") or "") not in ("finished", "failed", "cancelled", "stopped")

    def agents(self) -> list[dict]:
        """Agents, newest activity first, each with its chats (newest first)."""
        conn = _connect(self.state_path)
        if conn is None:
            return []
        names = self._names()
        with closing(conn):
            routes = conn.execute("SELECT session_key, session_id FROM session_routes").fetchall()
            stats = {
                row[0]: (row[1], row[2])
                for row in conn.execute("SELECT session_id, COUNT(*), MAX(created_at) FROM messages GROUP BY session_id")
            }
            runs = self._runs(conn)
            last_user: dict[int, str] = {}
            for row in conn.execute(
                "SELECT m.session_id, m.content FROM messages m JOIN "
                "(SELECT session_id, MAX(id) AS id FROM messages WHERE role = 'user' GROUP BY session_id) last "
                "ON last.id = m.id"
            ):
                last_user[int(row[0])] = _text((_loads(row[1]) or {}).get("content") if isinstance(_loads(row[1]), dict) else row[1])
        by_run12 = {run["run_id"][:12]: run for run in runs}
        runs_by_key: dict[str, list[dict]] = {}
        for run in runs:
            runs_by_key.setdefault(run["session_key"], []).append(run)
        side_ids = {key.split(SIDE_SEP, 1)[1] for key, _ in routes if SIDE_SEP in key}
        agents: dict[str, dict] = {}
        for key, session_id in routes:
            base = base_key(key)
            agent = agents.setdefault(
                base,
                {"agent_key": base, "name": self._agent_name(base, names), "chats": [], "last_activity": 0.0, "running": False},
            )
            count, last = stats.get(session_id, (0, None))
            if SIDE_SEP in key:
                run = by_run12.get(key.split(SIDE_SEP, 1)[1])
                own_runs = [run] if run else []
                title = "Side run: " + _text(run["prompt"])[:120] if run else "Side run"
                kind = "side"
            else:
                own_runs = [r for r in runs_by_key.get(key, []) if r["run_id"][:12] not in side_ids]
                title = agent["name"]
                kind = "main"
            running = any(self._running(r) for r in own_runs)
            last_run = own_runs[-1] if own_runs else None
            chat = {
                "session_key": key,
                "kind": kind,
                "title": title,
                "subtitle": last_user.get(int(session_id), "")[:160],
                "messages": count,
                "last_activity": last or 0.0,
                "runs": len(own_runs),
                "running": running,
                "last_run": _run_summary(last_run) if last_run else None,
            }
            agent["chats"].append(chat)
            agent["last_activity"] = max(agent["last_activity"], chat["last_activity"])
            agent["running"] = agent["running"] or running
        out = list(agents.values())
        for agent in out:
            agent["chats"].sort(key=lambda chat: chat["last_activity"], reverse=True)
        out.sort(key=lambda agent: agent["last_activity"], reverse=True)
        return out

    def chat(self, session_key: str) -> dict | None:
        for agent in self.agents():
            for chat in agent["chats"]:
                if chat["session_key"] == session_key:
                    return {**chat, "agent": agent["name"], "agent_key": agent["agent_key"]}
        return None

    # -- the transcript ---------------------------------------------------

    def transcript(self, session_key: str, *, limit: int = DEFAULT_ROWS, before: int | None = None) -> dict | None:
        conn = _connect(self.state_path)
        if conn is None:
            return None
        with closing(conn):
            route = conn.execute("SELECT session_id FROM session_routes WHERE session_key = ?", (session_key,)).fetchone()
            if route is None:
                return None
            session_id = int(route[0])
            query = "SELECT id, role, content, created_at FROM messages WHERE session_id = ?"
            args: list[Any] = [session_id]
            if before:
                query += " AND id < ?"
                args.append(int(before))
            query += " ORDER BY id DESC LIMIT ?"
            args.append(max(1, int(limit)) + 1)
            rows = [dict(row) for row in conn.execute(query, args).fetchall()]
            has_more = len(rows) > limit
            rows = list(reversed(rows[:limit]))
            base = base_key(session_key)
            all_runs = self._runs(conn, "WHERE session_key = ?", (base,))
            side_routes = {
                key.split(SIDE_SEP, 1)[1]: key
                for (key,) in conn.execute("SELECT session_key FROM session_routes WHERE session_key LIKE ?", (base + SIDE_SEP + "%",))
            }
        copied = 0
        if SIDE_SEP in session_key:
            side_id = session_key.split(SIDE_SEP, 1)[1]
            runs = [run for run in all_runs if run["run_id"].startswith(side_id)]
            side_runs: list[dict] = []
            if runs and not before:
                rows, copied = _skip_copied(rows, runs[0])
        else:
            runs = [run for run in all_runs if run["run_id"][:12] not in side_routes]
            side_runs = [dict(run, session_key=side_routes[run["run_id"][:12]]) for run in all_runs if run["run_id"][:12] in side_routes]
        entries = self._entries(rows, runs, side_runs, side=SIDE_SEP in session_key)
        running = any(self._running(run) for run in runs)
        last_id = rows[-1]["id"] if rows else 0
        return {
            "session_key": session_key,
            "running": running,
            "has_more": has_more,
            "first_id": rows[0]["id"] if rows else None,
            "last_id": last_id,
            "copied_rows_skipped": copied,
            "version": f"{last_id}:{sum(1 for run in runs if self._running(run))}:{len(runs)}",
            "slow_tool_ms": SLOW_TOOL_MS,
            "runs": [_run_summary(run) for run in runs],
            "entries": entries,
        }

    def _run_of(self, row_id: int, runs: list[dict], side: bool) -> dict | None:
        if side:
            return runs[0] if runs else None
        for run in runs:
            first = run.get("first_mid") or 0
            last = run.get("last_mid")
            if row_id > first and (last is None or row_id <= last):
                return run
        return None

    def _entries(self, rows: list[dict], runs: list[dict], side_runs: list[dict], *, side: bool) -> list[dict]:
        entries: list[dict] = []
        calls: dict[str, dict] = {}
        current_run: dict | None = None
        model_lines: dict[str, list[dict]] = {}
        used_models: set[int] = set()
        pending_side = sorted(side_runs, key=lambda run: run["started_at"])

        def close_run(run: dict | None) -> None:
            if run is not None and not self._running(run):
                entries.append({"kind": "run_end", **_run_summary(run)})

        for row in rows:
            created = float(row["created_at"] or 0.0)
            while pending_side and pending_side[0]["started_at"] <= created:
                run = pending_side.pop(0)
                entries.append({"kind": "side_run", **_run_summary(run), "session_key": run["session_key"]})
            run = self._run_of(int(row["id"]), runs, side)
            if (run or {}).get("run_id") != (current_run or {}).get("run_id"):
                close_run(current_run)
                if run is not None:
                    entries.append({"kind": "run_start", **_run_summary(run)})
                current_run = run
            content = _loads(row["content"])
            if not isinstance(content, dict):
                content = {"content": content}
            role = str(row["role"])
            base = {"id": int(row["id"]), "at": created, "run_id": run["run_id"] if run else None}
            if role == "user":
                entries.append({**base, "kind": "user", "text": _cap(_text(content.get("content"))), "steered": bool(content.get("steered")), "source": content.get("source")})
            elif role == "assistant":
                entry = {
                    **base,
                    "kind": "assistant",
                    "reasoning": _cap(_text(content.get("reasoning") or content.get("reasoning_content"))) or None,
                    "text": _cap(_text(content.get("content"))) or None,
                    "tool_calls": [],
                    "model": self._model_timing(run, created, model_lines, used_models),
                }
                for call in content.get("tool_calls") or ():
                    item = _tool_call(call)
                    timing = self.trace.tool_timing(item["id"]) if self.trace is not None and item["id"] else None
                    if timing and timing.get("ms") is not None:
                        item["ms"] = float(timing["ms"])
                        item["time_source"] = "trace"
                    elif timing and timing.get("start"):
                        item["running"] = True
                    calls[item["id"]] = item
                    entry["tool_calls"].append(item)
                entries.append(entry)
            elif role == "tool":
                call_id = str(content.get("tool_call_id") or "")
                result = _result(content.get("content"))
                call = calls.get(call_id)
                if call is None:
                    call = {"id": call_id, "name": content.get("name") or "tool", "args": None}
                    entries.append({**base, "kind": "tool_result", "call": call})
                call["result"] = result
                call["result_at"] = created
                call.pop("running", None)
                exit_code = result.get("exit_code") if isinstance(result, dict) else None
                call["exit_code"] = exit_code if isinstance(exit_code, int) and not isinstance(exit_code, bool) else None
                call["status"] = _status(result)
                if "ms" not in call and isinstance(result, dict) and isinstance(result.get("duration_s"), (int, float)):
                    call["ms"] = round(float(result["duration_s"]) * 1000, 1)
                    call["time_source"] = "tool"
                if call.get("ms") is not None:
                    call["slow"] = call["ms"] >= SLOW_TOOL_MS
            elif role == "event":
                entries.append({**base, "kind": "event", "type": content.get("type"), "text": _cap(_text(content.get("text") or content.get("content")))})
            elif role == "system":
                entries.append({**base, "kind": "system", "text": _cap(_text(content.get("content")))})
            else:
                entries.append({**base, "kind": "note", "role": role, "text": _cap(_text(content.get("content"))), "source": content.get("source")})
        close_run(current_run)
        for run in pending_side:
            entries.append({"kind": "side_run", **_run_summary(run), "session_key": run["session_key"]})
        return entries

    def _model_timing(self, run: dict | None, created: float, cache: dict, used: set[int]) -> dict | None:
        """The trace's ``model_call`` that produced the assistant row written
        at ``created``: same run, ended within a few seconds before it."""
        if self.trace is None or run is None:
            return None
        run_id = run["run_id"]
        if run_id not in cache:
            cache[run_id] = [line for line in self.trace.run_lines(run_id) if line.get("phase") == "model_call"]
        best = None
        for line in cache[run_id]:
            key = id(line)
            if key in used:
                continue
            gap = created - float(line.get("wall") or 0.0)
            if -1.0 <= gap <= 10.0 and (best is None or abs(gap) < abs(created - float(best.get("wall") or 0.0))):
                best = line
        if best is None:
            return None
        used.add(id(best))
        return {
            "ms": best.get("total_ms"),
            "first_token_ms": best.get("first_token_ms") or best.get("first_frame_ms"),
            "stream_ms": best.get("stream_ms"),
            "prompt_tokens": best.get("prompt_tokens"),
            "completion_tokens": best.get("completion_tokens"),
            "model": best.get("model"),
        }


def _skip_copied(rows: list[dict], run: dict) -> tuple[list[dict], int]:
    """A side session starts as a copy of the main chat; its own work starts
    at the LAST user row that holds the run's prompt."""
    prompt = _text(run.get("prompt")).strip()
    if not prompt:
        return rows, 0
    for index in range(len(rows) - 1, -1, -1):
        row = rows[index]
        if row["role"] != "user":
            continue
        content = _loads(row["content"])
        text = _text(content.get("content") if isinstance(content, dict) else content).strip()
        if text == prompt:
            return rows[index:], index
    return rows, 0


def _tool_call(call: Any) -> dict:
    if not isinstance(call, dict):
        return {"id": "", "name": "tool", "args": _cap(str(call))}
    function = call.get("function") if isinstance(call.get("function"), dict) else call
    args = _loads(function.get("arguments") if "arguments" in function else function.get("args"))
    if isinstance(args, dict):
        args = {key: _cap(value) for key, value in args.items()}
    item = {"id": str(call.get("id") or call.get("tool_call_id") or ""), "name": str(function.get("name") or "tool"), "args": args}
    if isinstance(args, dict):
        if isinstance(args.get("command"), str):
            item["command"] = args["command"]
        if isinstance(args.get("code"), str):
            item["code"] = args["code"]
    return item


def _result(value: Any) -> Any:
    value = _loads(value)
    if isinstance(value, dict):
        return {key: _cap(item) for key, item in value.items()}
    return _cap(value if isinstance(value, str) else json.dumps(value, ensure_ascii=False, default=str))


def _status(result: Any) -> str:
    if isinstance(result, dict):
        if result.get("timed_out"):
            return "timeout"
        code = result.get("exit_code")
        if isinstance(code, int) and not isinstance(code, bool) and code != 0:
            return "error"
        if result.get("error") or result.get("ok") is False:
            return "error"
    return "ok"


def _run_summary(run: dict) -> dict:
    started = run.get("started_at") or 0.0
    finished = run.get("finished_at")
    return {
        "run_id": run.get("run_id"),
        "state": run.get("state"),
        "reason": run.get("reason"),
        "origin": run.get("origin"),
        "prompt": _text(run.get("prompt"))[:300],
        "started_at": started,
        "finished_at": finished,
        "total_ms": round((finished - started) * 1000, 1) if finished and started else None,
        "model_calls": run.get("model_calls"),
        "tool_ms": run.get("tool_ms"),
        "model_wait_ms": run.get("model_wait_ms"),
        "tokens": (run.get("prompt_tokens") or 0) + (run.get("completion_tokens") or 0),
        "model": run.get("model"),
    }


# --------------------------------------------------------------------------
# secrets
# --------------------------------------------------------------------------


def load_vault_scrubber(workspace: str | Path):
    """The host's own secret scrubber, read-only: the vault file is opened
    with the key derived from the host identity, exactly as the host does.
    Returns a ``str -> str`` callable, or ``None`` (no identity, no vault).
    Never creates a file."""
    workspace = Path(workspace).expanduser()
    seed = workspace / "host_device.key"
    vault_file = workspace / "secrets.enc"
    if not seed.is_file() or not vault_file.is_file():
        return None
    try:
        from chuk_agents_crypto import DeviceIdentity
        from chuk_agents_executor.secrets import SecretsVault

        from .secrets_key import secrets_at_rest_key

        identity = DeviceIdentity.from_seed_base64(seed.read_text(encoding="ascii").strip())
        vault = SecretsVault(path=vault_file, key=secrets_at_rest_key(identity))
        vault.load()
        scrubber = vault.scrubber()
    except Exception:  # noqa: BLE001 — no scrubber is reported, never fatal
        return None
    return scrubber.scrub_text


class Scrub:
    """Every string of a response through the vault scrubber (reloaded when
    ``secrets.enc`` changes) and the secret-shape patterns."""

    def __init__(self, workspace: str | Path | None, vault_loader=load_vault_scrubber) -> None:
        self._workspace = Path(workspace).expanduser() if workspace else None
        self._loader = vault_loader
        self._mtime: float | None = None
        self._vault = None
        self.vault_loaded = False

    def _refresh(self) -> None:
        if self._workspace is None:
            return
        try:
            mtime = (self._workspace / "secrets.enc").stat().st_mtime
        except OSError:
            mtime = -1.0
        if mtime != self._mtime:
            self._mtime = mtime
            self._vault = self._loader(self._workspace)
            self.vault_loaded = self._vault is not None

    def text(self, value: str) -> str:
        from chuk_agents_runtime.telemetry import redact_secret_shapes

        if self._vault is not None:
            try:
                value = self._vault(value)
            except Exception:  # noqa: BLE001
                pass
        return redact_secret_shapes(value)

    def __call__(self, obj: Any) -> Any:
        self._refresh()
        return self._walk(obj)

    def _walk(self, obj: Any) -> Any:
        if isinstance(obj, str):
            return self.text(obj)
        if isinstance(obj, dict):
            return {key: self._walk(value) for key, value in obj.items()}
        if isinstance(obj, (list, tuple)):
            return [self._walk(value) for value in obj]
        return obj

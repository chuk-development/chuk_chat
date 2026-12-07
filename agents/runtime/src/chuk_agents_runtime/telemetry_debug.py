"""A live index over the run trace, for the debug UI and for coding agents.

:mod:`telemetry_report` answers "where did the time go" for one finished run
in a terminal. This module answers the same question for a page that stays
open while runs happen, and for a coding agent that wants JSON:

- :class:`TraceIndex` reads the rolling trace file once and then only the bytes
  appended since the last read (a tail). A rotation (the live file replaced,
  or shorter than the read offset) makes it read everything again, rotated
  files included, so a run that straddles a rotation stays whole.
- :meth:`TraceIndex.runs` is one row per run, newest first, with a status:
  ``finished`` (a ``run_finished`` phase or the closed ``agent_run`` span),
  ``running`` (no end yet, activity within ``running_window_s``) or
  ``unfinished`` (no end and silent for longer: the host died or restarted).
- :meth:`TraceIndex.run` is one run as a timeline with millisecond offsets:
  each tool call is ONE item (``tool_start`` and ``tool_end`` joined by call
  id), each model call is one item that spans its request, every other phase
  is an item, and an unknown phase name (a new ``steer`` event, say) is shown
  as it is. Pydantic AI's own spans are items of kind ``lib``.

Nothing here writes, opens a socket or imports the host.
"""

from __future__ import annotations

import json
import os
import threading
import time
from collections import defaultdict
from pathlib import Path
from typing import Any, Callable

from .telemetry import JSON_KEYS_ATTR, RUN_SPAN
from .telemetry_report import BUCKET_HELP, BUCKETS, _resolve_path, attribution, trace_files

#: Fields that hold content (only present when content tracing was on).
CONTENT_FIELDS = ("args", "result", "text", "reasoning", "prompt")
#: Fields every phase line carries; not shown as the item's own fields.
FRAME_FIELDS = ("t", "wall", "run_id", "session_key", "round", "phase", "dt_ms", "_span", "_parent", "_trace", "_start")
#: Instant phases the page hides unless "all phases" is ticked: their numbers
#: are already on the model call / round they belong to.
MINOR_PHASES = ("usage", "first_reasoning", "first_content", "round_start", "tools_listed", "history_hook", "history_loaded")
#: A run with no end and no line for this long is not running any more.
DEFAULT_RUNNING_WINDOW_S = 30 * 60
#: Attributes of a library span worth keeping (the rest is large or noise).
_LIB_KEEP = ("gen_ai.tool.name", "gen_ai.tool.call.id", "gen_ai.operation.name", "model_name", "gen_ai.request.model")


def _num(value: Any) -> float:
    if isinstance(value, bool):
        return 0.0
    if isinstance(value, (int, float)):
        return float(value)
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0


def _decode_phase(span: dict) -> dict | None:
    """A raw span line as a phase line with its span ids kept, or ``None``."""
    if "phase" in span:  # the old flat format
        line = dict(span)
        line.setdefault("_start", _num(line.get("wall")) - _num(line.get("ms")) / 1000)
        return line
    attributes = span.get("attributes")
    if not isinstance(attributes, dict) or "dt_ms" not in attributes:
        return None
    line = {key: value for key, value in attributes.items() if key != JSON_KEYS_ATTR}
    for key in attributes.get(JSON_KEYS_ATTR) or ():
        try:
            line[key] = json.loads(line[key])
        except (KeyError, TypeError, ValueError):
            pass
    line["phase"] = span.get("name")
    line["wall"] = _num(span.get("end"))
    line["_start"] = _num(span.get("start")) or line["wall"]
    line["_span"] = span.get("span_id")
    line["_parent"] = span.get("parent_id")
    line["_trace"] = span.get("trace_id")
    return line


class TraceIndex:
    """The trace, indexed by run, refreshed by tailing the live file."""

    def __init__(
        self,
        source: str | os.PathLike,
        *,
        running_window_s: float = DEFAULT_RUNNING_WINDOW_S,
        clock: Callable[[], float] = time.time,
        min_refresh_s: float = 0.0,
    ) -> None:
        self.path = _resolve_path(source)
        self._source = source
        self._window = float(running_window_s)
        self._clock = clock
        self._min_refresh = float(min_refresh_s)
        self._lock = threading.RLock()
        self._last_refresh = 0.0
        self._reset()

    # -- reading ---------------------------------------------------------

    def _reset(self) -> None:
        self._phases: dict[str, list[dict]] = defaultdict(list)
        self._run_spans: dict[str, str] = {}  # agent_run span id -> run id
        self._run_closed: dict[str, tuple[float, float]] = {}  # run id -> (start, end)
        self._trace_runs: dict[str, set[str]] = defaultdict(set)
        self._lib: dict[str, list[dict]] = defaultdict(list)  # trace id -> spans
        self._parent: dict[str, str | None] = {}
        self._calls: dict[str, dict] = {}  # tool call id -> timing
        self._ino: int | None = None
        self._offset = 0
        self._partial = b""
        self.lines_read = 0

    def refresh(self) -> None:
        """Read what was appended since the last call (everything, the first
        time or after a rotation). Cheap when nothing changed."""
        with self._lock:
            now = time.monotonic()
            if self._min_refresh and now - self._last_refresh < self._min_refresh and self._ino is not None:
                return
            self._last_refresh = now
            try:
                stat = self.path.stat()
            except OSError:
                stat = None
            rotated = stat is not None and self._ino is not None and (
                stat.st_ino != self._ino or stat.st_size < self._offset
            )
            if self._ino is None or rotated:
                self._reset()
                for candidate in trace_files(self._source)[:-1]:
                    self._read_whole(candidate)
            if stat is None:
                return
            self._ino = stat.st_ino
            self._tail(stat.st_size)

    def _read_whole(self, path: Path) -> None:
        try:
            with path.open("rb") as handle:
                for raw in handle:
                    self._ingest(raw)
        except OSError:
            return

    def _tail(self, size: int) -> None:
        if size <= self._offset:
            return
        try:
            with self.path.open("rb") as handle:
                handle.seek(self._offset)
                chunk = handle.read(size - self._offset)
        except OSError:
            return
        self._offset += len(chunk)
        data = self._partial + chunk
        lines = data.split(b"\n")
        # The last piece has no newline yet: a line the writer is still on.
        self._partial = lines.pop()
        for raw in lines:
            self._ingest(raw)

    def _ingest(self, raw: bytes) -> None:
        raw = raw.strip()
        if not raw:
            return
        try:
            span = json.loads(raw)
        except (ValueError, UnicodeDecodeError):
            return
        if not isinstance(span, dict):
            return
        self.lines_read += 1
        line = _decode_phase(span)
        if line is not None:
            run_id = str(line.get("run_id") or "")
            if not run_id:
                return  # relay frames outside any run
            self._phases[run_id].append(line)
            phase = line.get("phase")
            if phase in ("tool_start", "tool_end") and line.get("call_id"):
                call = self._calls.setdefault(str(line["call_id"]), {"run_id": run_id, "tool": line.get("tool")})
                if phase == "tool_start":
                    call["start"] = line.get("wall")
                else:
                    call["end"] = line.get("wall")
                    call["ms"] = line.get("ms")
                    call["status"] = line.get("status")
            if line.get("_parent"):
                self._run_spans.setdefault(str(line["_parent"]), run_id)
            if line.get("_trace"):
                self._trace_runs[str(line["_trace"])].add(run_id)
            return
        name = str(span.get("name") or "")
        span_id = span.get("span_id")
        attributes = span.get("attributes") if isinstance(span.get("attributes"), dict) else {}
        if span_id:
            self._parent[str(span_id)] = span.get("parent_id")
        if name == RUN_SPAN:
            run_id = str(attributes.get("run_id") or "")
            if run_id:
                if span_id:
                    self._run_spans[str(span_id)] = run_id
                self._run_closed[run_id] = (_num(span.get("start")), _num(span.get("end")))
                if span.get("trace_id"):
                    self._trace_runs[str(span["trace_id"])].add(run_id)
            return
        trace_id = str(span.get("trace_id") or "")
        if not trace_id:
            return
        self._lib[trace_id].append(
            {
                "name": name,
                "start": _num(span.get("start")),
                "end": _num(span.get("end")),
                "span_id": span_id,
                "parent_id": span.get("parent_id"),
                "attributes": {k: attributes[k] for k in _LIB_KEEP if k in attributes},
            }
        )

    # -- queries ---------------------------------------------------------

    def _owner(self, span: dict, trace_id: str) -> str | None:
        """The run a library span belongs to: its nearest ``agent_run``
        ancestor, else the only run in its trace."""
        current = span.get("parent_id")
        for _ in range(64):
            if not current:
                break
            run_id = self._run_spans.get(str(current))
            if run_id:
                return run_id
            current = self._parent.get(str(current))
        runs = self._trace_runs.get(trace_id) or set()
        return next(iter(runs)) if len(runs) == 1 else None

    def _status(self, run_id: str, lines: list[dict]) -> tuple[str, float, float, float]:
        started = min((_num(line.get("_start")) or _num(line.get("wall")) for line in lines), default=0.0)
        last = max((_num(line.get("wall")) for line in lines), default=0.0)
        closed = self._run_closed.get(run_id)
        finished = closed is not None or any(line.get("phase") == "run_finished" for line in lines)
        if closed is not None:
            started = min(started, closed[0]) if started else closed[0]
            last = max(last, closed[1])
        if finished:
            return "finished", started, last, max(0.0, last - started) * 1000
        now = self._clock()
        if now - last <= self._window:
            return "running", started, last, max(0.0, now - started) * 1000
        return "unfinished", started, last, max(0.0, last - started) * 1000

    def runs(self, *, limit: int | None = None) -> list[dict]:
        """One row per run, newest first."""
        self.refresh()
        with self._lock:
            rows = [self._row(run_id, lines) for run_id, lines in self._phases.items() if lines]
        rows.sort(key=lambda row: row["started"], reverse=True)
        return rows[:limit] if limit else rows

    def _row(self, run_id: str, lines: list[dict]) -> dict:
        status, started, last, duration = self._status(run_id, lines)
        reason = ""
        finished_fields: dict = {}
        origin = ""
        prompt = None
        model_calls = tool_calls = tool_errors = retries = steers = 0
        tokens = 0
        tool_ms = 0.0
        rounds = 0
        last_phase = ""
        for line in sorted(lines, key=lambda item: _num(item.get("wall"))):
            phase = line.get("phase")
            last_phase = str(phase or "")
            rounds = max(rounds, int(_num(line.get("round"))))
            if phase == "run_finished":
                reason = str(line.get("reason") or line.get("status") or "")
                finished_fields = line
            elif phase == "task_accepted":
                origin = str(line.get("origin") or "")
            elif phase == "task_received" and line.get("text"):
                prompt = line.get("text")
            elif phase == "model_call":
                model_calls += 1
                tokens += int(_num(line.get("total_tokens")))
            elif phase == "tool_end":
                tool_calls += 1
                tool_ms += _num(line.get("ms"))
                if line.get("status") == "error" or line.get("ok") is False:
                    tool_errors += 1
            elif phase == "retry":
                retries += 1
            elif phase == "steer":
                steers += 1
        session_key = next((str(line.get("session_key")) for line in lines if line.get("session_key")), "")
        return {
            "run_id": run_id,
            "session_key": session_key,
            "origin": origin,
            "status": status,
            "reason": reason,
            "started": started,
            "last_activity": last,
            "duration_ms": round(duration, 3),
            "rounds": rounds,
            "model_calls": model_calls or int(_num(finished_fields.get("model_calls"))),
            "tool_calls": tool_calls,
            "tool_errors": tool_errors,
            "tool_ms": round(tool_ms, 3),
            "retries": retries,
            "steers": steers,
            "tokens": tokens or int(_num(finished_fields.get("prompt_tokens")) + _num(finished_fields.get("completion_tokens"))),
            "last_phase": last_phase,
            "prompt": prompt,
            "lines": len(lines),
        }

    def tool_timing(self, call_id: str) -> dict | None:
        """The traced timing of one tool call (``ms``, ``start``, ``end``,
        ``status``), or ``None`` when the trace never saw it."""
        self.refresh()
        with self._lock:
            call = self._calls.get(str(call_id))
            return dict(call) if call else None

    def run_lines(self, run_id: str) -> list[dict]:
        """Every phase line of one run (exact id), in file order."""
        self.refresh()
        with self._lock:
            return list(self._phases.get(run_id) or [])

    def resolve(self, prefix: str) -> list[str]:
        """Run ids that start with ``prefix`` (an exact id wins)."""
        self.refresh()
        with self._lock:
            if prefix in self._phases:
                return [prefix]
            return sorted(run_id for run_id in self._phases if run_id.startswith(prefix))

    def run(self, prefix: str) -> dict | None:
        """One run as a timeline, or ``None`` when no run (or more than one)
        starts with ``prefix``."""
        matches = self.resolve(prefix)
        if len(matches) != 1:
            return None
        run_id = matches[0]
        with self._lock:
            lines = list(self._phases.get(run_id) or [])
            traces = {str(line.get("_trace")) for line in lines if line.get("_trace")}
            lib = [
                span
                for trace_id in traces
                for span in self._lib.get(trace_id, ())
                if self._owner(span, trace_id) == run_id
            ]
            row = self._row(run_id, lines)
        return run_detail(lines, lib, row=row, now=self._clock())


# --------------------------------------------------------------------------
# one run as a timeline
# --------------------------------------------------------------------------


def _split(line: dict) -> tuple[dict, dict]:
    fields: dict = {}
    content: dict = {}
    for key, value in line.items():
        if key in FRAME_FIELDS or value is None:
            continue
        if key in CONTENT_FIELDS:
            content[key] = value
        else:
            fields[key] = value
    return fields, content


def run_detail(lines: list[dict], lib: list[dict] | None = None, *, row: dict | None = None, now: float | None = None) -> dict:
    """The whole run for the page and for JSON readers.

    Times: ``started`` is wall-clock seconds; every item has ``start_ms`` (from
    the run's first item) and ``dur_ms``. ``dur_ms`` is ``None`` for an item
    still in progress (a tool call with no ``tool_end`` yet).
    """
    now = time.time() if now is None else now
    lines = sorted(lines, key=lambda line: (_num(line.get("_start")) or _num(line.get("wall")), _num(line.get("wall"))))
    status = (row or {}).get("status", "finished")
    items: list[dict] = []
    open_tools: dict[str, dict] = {}

    for index, line in enumerate(lines):
        phase = str(line.get("phase") or "?")
        wall = _num(line.get("wall"))
        fields, content = _split(line)
        key = str(line.get("_span") or f"{phase}-{index}")
        if phase == "tool_start":
            call_id = str(line.get("call_id") or f"anon-{index}")
            item = {
                "id": key,
                "kind": "tool",
                "name": str(line.get("tool") or "tool"),
                "round": int(_num(line.get("round"))),
                "start": wall,
                "end": None,
                "status": "running" if status == "running" else "lost",
                "fields": {"call_id": call_id, **{k: v for k, v in fields.items() if k not in ("tool", "call_id")}},
                "content": {},
            }
            if "args" in content:
                item["content"]["args"] = content["args"]
            elif "text" in content:  # traces written before ``args`` existed
                item["content"]["args"] = content["text"]
            open_tools[call_id] = item
            items.append(item)
            continue
        if phase == "tool_end":
            call_id = str(line.get("call_id") or "")
            item = open_tools.pop(call_id, None)
            ms = _num(line.get("ms"))
            if item is None:
                item = {
                    "id": key,
                    "kind": "tool",
                    "name": str(line.get("tool") or "tool"),
                    "round": int(_num(line.get("round"))),
                    "start": wall - ms / 1000,
                    "fields": {"call_id": call_id},
                    "content": {},
                }
                items.append(item)
            item["end"] = wall
            if ms:
                item["start"] = min(item["start"], wall - ms / 1000)
            item["status"] = str(line.get("status") or ("ok" if line.get("ok", True) else "error"))
            if item["status"] == "completed":
                item["status"] = "ok"
            item["fields"].update({k: v for k, v in fields.items() if k not in ("tool", "call_id")})
            if "result" in content:
                item["content"]["result"] = content["result"]
            elif "text" in content:
                item["content"]["result"] = content["text"]
            continue
        if phase == "model_call":
            total = _num(line.get("total_ms"))
            item = {
                "id": key,
                "kind": "model",
                "name": str(line.get("model") or "model"),
                "round": int(_num(line.get("round"))),
                "start": wall - total / 1000,
                "end": wall,
                "status": "ok" if line.get("ok", True) else "error",
                "fields": fields,
                "content": content,
            }
            items.append(item)
            continue
        ms = _num(line.get("ms"))
        start = _num(line.get("_start")) or (wall - ms / 1000)
        items.append(
            {
                "id": key,
                "kind": "phase",
                "name": phase,
                "minor": phase in MINOR_PHASES,
                "round": int(_num(line.get("round"))),
                "start": min(start, wall),
                "end": wall,
                "status": "retry" if phase == "retry" else ("error" if line.get("ok") is False else ""),
                "fields": fields,
                "content": content,
            }
        )

    for span in lib or ():
        items.append(
            {
                "id": str(span.get("span_id") or span.get("name")),
                "kind": "lib",
                "name": str(span.get("name") or "span"),
                "round": None,
                "start": _num(span.get("start")),
                "end": _num(span.get("end")),
                "status": "",
                "fields": dict(span.get("attributes") or {}),
                "content": {},
            }
        )

    origin = min((item["start"] for item in items if item["start"]), default=0.0)
    for item in items:
        item["start_ms"] = round(max(0.0, (item["start"] - origin) * 1000), 3)
        end = item.get("end")
        if end is None:
            item["dur_ms"] = None
            item["running_ms"] = round(max(0.0, (now - item["start"]) * 1000), 3) if status == "running" else None
        else:
            item["dur_ms"] = round(max(0.0, (end - item["start"]) * 1000), 3)
    items.sort(key=lambda item: (item["start_ms"], 0 if item["kind"] != "lib" else 1))

    shares = attribution([{k: v for k, v in line.items() if not k.startswith("_")} for line in lines])
    if row and row.get("duration_ms"):
        shares["total_ms"] = max(shares["total_ms"], float(row["duration_ms"]))
        accounted = sum(float(shares[name]) for name in BUCKETS if name != "unattributed")
        shares["unattributed"] = round(max(0.0, shares["total_ms"] - accounted), 3)

    by_tool: dict[str, dict] = {}
    for item in items:
        if item["kind"] != "tool":
            continue
        entry = by_tool.setdefault(item["name"], {"tool": item["name"], "calls": 0, "ms": 0.0, "errors": 0, "max_ms": 0.0})
        entry["calls"] += 1
        dur = item["dur_ms"] or 0.0
        entry["ms"] = round(entry["ms"] + dur, 3)
        entry["max_ms"] = max(entry["max_ms"], dur)
        if item.get("status") == "error":
            entry["errors"] += 1
    slowest = sorted(
        (item for item in items if item["kind"] in ("tool", "model") and item.get("dur_ms")),
        key=lambda item: item["dur_ms"],
        reverse=True,
    )[:5]
    finished = next((line for line in reversed(lines) if line.get("phase") == "run_finished"), None)
    return {
        **(row or {}),
        "origin_wall": origin,
        "content_traced": any(item["content"] for item in items),
        "attribution": shares,
        "bucket_help": BUCKET_HELP,
        "by_tool": sorted(by_tool.values(), key=lambda entry: entry["ms"], reverse=True),
        "slowest": [
            {"id": item["id"], "kind": item["kind"], "name": item["name"], "dur_ms": item["dur_ms"], "start_ms": item["start_ms"]}
            for item in slowest
        ],
        "run_finished": _split(finished)[0] if finished else None,
        "items": [{k: v for k, v in item.items() if k not in ("start", "end")} for item in items],
    }

"""``agents-host debug``: a local web page that shows the run trace live.

A separate tool. It reads the trace file (the same one ``agents-host trace``
reads), opens exactly one port, starts no host, no relay and no run, and
changes nothing about how runs execute. Run it beside the host; stop it with
Ctrl-C.

Routes (all GET):

- ``/``, ``/chat/<session key>``, ``/run/<id>``  the page (plain HTML + JS,
  no CDN, no build step). The main view is Chats: agents, their chats, and a
  chat as a transcript (thinking, text, each tool call with its exact command
  or code, its result and its time). Runs is the secondary tab.
- ``/api/agents``            agents with their chats, newest first (JSON)
- ``/api/chats/<key>``       one chat's summary (JSON)
- ``/api/chats/<key>/transcript[?limit=N&before=<message id>]``  the chat
- ``/api/runs[?limit=N]``    one row per run, newest first (JSON)
- ``/api/runs/<id prefix>``  one run as a millisecond timeline (JSON)
- ``/api/runs/<id>/report``  the ``agents-host trace`` text report
- ``/api/health``            the trace path and how many lines were read

The page polls the JSON routes; the server tails the trace file on each
request (at most every 0.3 s), so a running run updates live.

Bound to 127.0.0.1 by default. On a loopback bind the ``Host`` header must be
a loopback name too, so a web page elsewhere cannot read the trace through DNS
rebinding. The trace can hold tool arguments and results when content tracing
is on (scrubbed, but still private): do not bind it to a public address.
"""

from __future__ import annotations

import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, unquote, urlsplit

from chuk_agents_runtime.telemetry_debug import TraceIndex
from chuk_agents_runtime.telemetry_report import waterfall

from .debug_page import PAGE
from .debug_store import DEFAULT_ROWS, ChatStore, Scrub

DEFAULT_DEBUG_PORT = 8791
DEFAULT_DEBUG_HOST = "127.0.0.1"
_LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1", "[::1]"}


def _is_loopback(host: str) -> bool:
    return host in _LOOPBACK_HOSTS or host.startswith("127.")


class DebugServer:
    """The HTTP server over one :class:`TraceIndex`."""

    def __init__(
        self,
        index: TraceIndex,
        *,
        host: str = DEFAULT_DEBUG_HOST,
        port: int = DEFAULT_DEBUG_PORT,
        store: ChatStore | None = None,
        scrub: Any = None,
    ) -> None:
        self.index = index
        self.store = store
        #: Every JSON body passes through this before it is sent: the host's
        #: vault scrubber plus the secret-shape patterns.
        self.scrub = scrub if scrub is not None else Scrub(None)
        self._cache: dict[tuple, tuple[float, Any]] = {}
        self._cache_lock = threading.Lock()
        self.bind_host = host
        handler = _make_handler(self)
        self.httpd = ThreadingHTTPServer((host, port), handler)
        self.httpd.daemon_threads = True
        self._thread: threading.Thread | None = None

    @property
    def port(self) -> int:
        return int(self.httpd.server_address[1])

    @property
    def url(self) -> str:
        host = self.bind_host
        if host in ("0.0.0.0", "::", ""):
            host = "127.0.0.1"
        if ":" in host and not host.startswith("["):
            host = f"[{host}]"
        return f"http://{host}:{self.port}/"

    def serve_forever(self) -> None:
        self.httpd.serve_forever(poll_interval=0.5)

    def start(self) -> None:
        """Serve on a background thread (tests)."""
        self._thread = threading.Thread(target=self.serve_forever, name="agents-debug-ui", daemon=True)
        self._thread.start()

    def close(self) -> None:
        self.httpd.shutdown()
        self.httpd.server_close()

    # -- routes ----------------------------------------------------------

    def handle(self, path: str, query: dict[str, list[str]]) -> tuple[int, str, bytes]:
        if path in ("/", "/index.html") or path.startswith("/chat/") or path.startswith("/run/"):
            return 200, "text/html; charset=utf-8", PAGE.encode("utf-8")
        if path == "/api/agents":
            if self.store is None or not self.store.available:
                return self._json(200, {"agents": [], "store": None})
            return self._json(200, {"store": str(self.store.state_path), "agents": self.store.agents()})
        if path.startswith("/api/chats/"):
            return self._chats(path[len("/api/chats/"):], query)
        if path == "/api/health":
            self.index.refresh()
            return self._json(
                200,
                {
                    "ok": True,
                    "trace": str(self.index.path),
                    "exists": self.index.path.exists(),
                    "lines_read": self.index.lines_read,
                    "store": str(self.store.state_path) if self.store else None,
                    "vault_scrubber": bool(getattr(self.scrub, "vault_loaded", False)),
                },
            )
        if path == "/api/runs":
            limit = _int(query.get("limit", [""])[0], 0) or None
            runs = self.index.runs(limit=limit)
            return self._json(200, {"trace": str(self.index.path), "count": len(runs), "runs": runs})
        if path.startswith("/api/runs/"):
            rest = path[len("/api/runs/"):].strip("/")
            report = rest.endswith("/report")
            prefix = rest[: -len("/report")] if report else rest
            if not prefix:
                return _json(400, {"error": "run id missing"})
            matches = self.index.resolve(prefix)
            if not matches:
                return _json(404, {"error": f"no run starts with {prefix!r}"})
            if len(matches) > 1:
                return _json(409, {"error": "ambiguous run id prefix", "matches": matches[:50]})
            if report:
                from chuk_agents_runtime.telemetry_report import read_lines

                text = waterfall(read_lines(self.index.path, run_id=matches[0]))
                return 200, "text/plain; charset=utf-8", (text + "\n").encode("utf-8")
            detail = self.index.run(matches[0])
            if detail is None:
                return _json(404, {"error": f"no run starts with {prefix!r}"})
            return self._json(200, detail)
        return _json(404, {"error": "not found"})

    def _json(self, status: int, body: Any) -> tuple[int, str, bytes]:
        return _json(status, self.scrub(body))

    def _chats(self, rest: str, query: dict[str, list[str]]) -> tuple[int, str, bytes]:
        if self.store is None or not self.store.available:
            return _json(404, {"error": "no executor state store"})
        transcript = rest.endswith("/transcript")
        key = unquote(rest[: -len("/transcript")] if transcript else rest).strip("/")
        if not key:
            return _json(400, {"error": "session key missing"})
        if not transcript:
            chat = self.store.chat(key)
            if chat is None:
                return _json(404, {"error": f"no chat {key!r}"})
            return self._json(200, chat)
        limit = _int(query.get("limit", [""])[0], DEFAULT_ROWS) or DEFAULT_ROWS
        before = _int(query.get("before", [""])[0], 0) or None
        body = self.store.transcript(key, limit=min(limit, 5000), before=before)
        if body is None:
            return _json(404, {"error": f"no chat {key!r}"})
        # The scrub is the slow part of a long chat; an unchanged chat (same
        # last row, same running runs) is served from the last scrub.
        cache_key = (key, limit, before, body["version"], body["running"])
        with self._cache_lock:
            hit = self._cache.get(cache_key)
            if hit is not None and (not body["running"] or time.monotonic() - hit[0] < 1.0):
                return 200, "application/json; charset=utf-8", hit[1]
        encoded = _json(200, self.scrub(body))[2]
        with self._cache_lock:
            if len(self._cache) > 64:
                self._cache.clear()
            self._cache[cache_key] = (time.monotonic(), encoded)
        return 200, "application/json; charset=utf-8", encoded


def _int(raw: str, default: int) -> int:
    try:
        return int(raw)
    except (TypeError, ValueError):
        return default


def _json(status: int, body: Any) -> tuple[int, str, bytes]:
    return status, "application/json; charset=utf-8", json.dumps(body, ensure_ascii=False, default=str).encode("utf-8")


def _make_handler(server: DebugServer) -> type[BaseHTTPRequestHandler]:
    class Handler(BaseHTTPRequestHandler):
        server_version = "agents-debug"

        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002 — quiet by default
            return None

        def do_GET(self) -> None:  # noqa: N802
            if _is_loopback(server.bind_host):
                host = (self.headers.get("Host") or "").strip()
                name = host.rsplit(":", 1)[0] if not host.startswith("[") else host.split("]")[0] + "]"
                if name and not _is_loopback(name):
                    self._send(403, "text/plain; charset=utf-8", b"forbidden host\n")
                    return
            parts = urlsplit(self.path)
            try:
                status, kind, body = server.handle(parts.path, parse_qs(parts.query))
            except Exception as exc:  # noqa: BLE001 — a bad trace line must not kill the page
                status, kind, body = _json(500, {"error": f"{type(exc).__name__}: {exc}"})
            self._send(status, kind, body)

        def _send(self, status: int, kind: str, body: bytes) -> None:
            self.send_response(status)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                return

    return Handler


def run_debug_ui(
    source: str | Path,
    *,
    host: str = DEFAULT_DEBUG_HOST,
    port: int = DEFAULT_DEBUG_PORT,
    running_window_s: float | None = None,
    workspace: str | Path | None = None,
    log=lambda text: print(text, flush=True),
) -> int:
    kwargs = {"min_refresh_s": 0.3}
    if running_window_s:
        kwargs["running_window_s"] = float(running_window_s)
    index = TraceIndex(source, **kwargs)
    store = ChatStore(workspace, trace_index=index) if workspace else None
    scrub = Scrub(workspace)
    scrub({})  # loads the vault once, so the line below can say so
    server = DebugServer(index, host=host, port=port, store=store, scrub=scrub)
    if not _is_loopback(host):
        log(f"  WARNING: bound to {host}: anyone who reaches this port can read the trace.")
    log(f"  agents debug UI: {server.url}   (trace {index.path})")
    log(f"  JSON: {server.url}api/agents   {server.url}api/chats/<session key>/transcript   {server.url}api/runs")
    if store is not None:
        log(f"  chats from {store.state_path} (read-only); vault scrubber {'on' if scrub.vault_loaded else 'off (shape patterns only)'}")
    if not index.path.exists():
        log("  No trace file yet: start the host with AGENTS_TRACE=1 (and AGENTS_TRACE_CONTENT=1 for args/results).")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.httpd.server_close()
    return 0

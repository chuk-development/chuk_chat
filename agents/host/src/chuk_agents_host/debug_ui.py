"""``agents-host debug``: a local web page that shows the run trace live.

A separate tool. It reads the trace file (the same one ``agents-host trace``
reads), opens exactly one port, starts no host, no relay and no run, and
changes nothing about how runs execute. Run it beside the host; stop it with
Ctrl-C.

Routes (all GET):

- ``/``                      the page (plain HTML + JS, no CDN, no build step)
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
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlsplit

from chuk_agents_runtime.telemetry_debug import TraceIndex
from chuk_agents_runtime.telemetry_report import waterfall

from .debug_page import PAGE

DEFAULT_DEBUG_PORT = 8791
DEFAULT_DEBUG_HOST = "127.0.0.1"
_LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1", "[::1]"}


def _is_loopback(host: str) -> bool:
    return host in _LOOPBACK_HOSTS or host.startswith("127.")


class DebugServer:
    """The HTTP server over one :class:`TraceIndex`."""

    def __init__(self, index: TraceIndex, *, host: str = DEFAULT_DEBUG_HOST, port: int = DEFAULT_DEBUG_PORT) -> None:
        self.index = index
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
        if path in ("/", "/index.html"):
            return 200, "text/html; charset=utf-8", PAGE.encode("utf-8")
        if path == "/api/health":
            self.index.refresh()
            return _json(200, {"ok": True, "trace": str(self.index.path), "exists": self.index.path.exists(), "lines_read": self.index.lines_read})
        if path == "/api/runs":
            limit = _int(query.get("limit", [""])[0], 0) or None
            runs = self.index.runs(limit=limit)
            return _json(200, {"trace": str(self.index.path), "count": len(runs), "runs": runs})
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
            return _json(200, detail)
        return _json(404, {"error": "not found"})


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
    log=lambda text: print(text, flush=True),
) -> int:
    kwargs = {"min_refresh_s": 0.3}
    if running_window_s:
        kwargs["running_window_s"] = float(running_window_s)
    index = TraceIndex(source, **kwargs)
    server = DebugServer(index, host=host, port=port)
    if not _is_loopback(host):
        log(f"  WARNING: bound to {host}: anyone who reaches this port can read the trace.")
    log(f"  agents debug UI: {server.url}   (trace {index.path})")
    log(f"  JSON: {server.url}api/runs   {server.url}api/runs/<run id prefix>")
    if not index.path.exists():
        log("  No trace file yet: start the host with AGENTS_TRACE=1 (and AGENTS_TRACE_CONTENT=1 for args/results).")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.httpd.server_close()
    return 0

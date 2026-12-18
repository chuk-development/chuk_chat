#!/usr/bin/env python3
"""Show the debug UI of an Agents host on a cloud box, on this PC.

The debug UI (``agents-host debug``) reads only the trace and the state DB of
the host it runs on. Agents that live on the cloud box (peer host "Cloud")
are therefore empty in the PC's UI on port 8791. This script makes the box's
own debug UI reachable here:

    scripts/agents_box_debug.py            # http://127.0.0.1:8793/
    scripts/agents_box_debug.py --port 8794 --box <box id> --ip <ipv4>

How it works: port 22 of a box is open for dps only, and the ops admin key
forbids port forwarding. So every GET is one ``curl`` on the box, reached as
PC -> dps -> box over SSH (both hops multiplexed, so a request costs about
0.2 s after the first). If the box's debug UI is not running (a box reboots
every night at 04:00), the script starts it as user ``agent`` on the box's
loopback. Read only: it changes nothing on the box but that one process.

Box id and IPv4: ``api_server/ops/cloud_box/README.md`` ("Manual SSH to a
box"). Defaults are the owner's box.
"""

from __future__ import annotations

import argparse
import shlex
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DEFAULT_BOX = "00db6899-de9a-4507-93e9-713d6a254340"
DEFAULT_IP = "207.180.226.80"
BOX_PORT = 8791
KEY = "/opt/cloud-box-ops/secrets/cloud_box_ops_admin_key"
KNOWN_HOSTS = "/var/lib/docker/volumes/cloud-box-ops_state/_data/known_hosts/{box}"
AGENTS_HOST = "/home/agent/.local/bin/agents-host"


def box_argv(box: str, ip: str, command: str) -> list[str]:
    """ssh argv that runs `command` on the box via dps, both hops multiplexed."""
    inner = [
        "ssh", "-i", KEY,
        "-o", f"UserKnownHostsFile={KNOWN_HOSTS.format(box=box)}",
        "-o", "BatchMode=yes",
        "-o", "ControlMaster=auto",
        "-o", f"ControlPath=/tmp/agents-box-debug-{box[:8]}.sock",
        "-o", "ControlPersist=10m",
        f"ops@{ip}", command,
    ]
    return [
        "ssh",
        "-o", "ControlMaster=auto",
        "-o", "ControlPath=~/.ssh/cm-agents-box-debug-%r@%h:%p",
        "-o", "ControlPersist=10m",
        "dps", shlex.join(inner),
    ]


def run_on_box(box: str, ip: str, command: str, timeout: float = 30) -> subprocess.CompletedProcess:
    return subprocess.run(
        box_argv(box, ip, command), capture_output=True, timeout=timeout
    )


def ensure_box_ui(box: str, ip: str) -> None:
    """Start `agents-host debug` on the box if its health route does not answer."""
    health = f"curl -sf 127.0.0.1:{BOX_PORT}/api/health"
    if run_on_box(box, ip, health).returncode == 0:
        return
    start = (
        "cd /tmp && sudo -n -u agent bash -c "
        + shlex.quote(
            f"nohup {AGENTS_HOST} debug --port {BOX_PORT} "
            ">/tmp/agent-debug.log 2>&1 &"
        )
        + f" && sleep 3 && {health}"
    )
    res = run_on_box(box, ip, start, timeout=60)
    if res.returncode != 0:
        sys.exit(
            "could not start the debug UI on the box:\n"
            + res.stderr.decode(errors="replace")
        )


def make_handler(box: str, ip: str):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802 (http.server API)
            # Only the path goes to the box; it is quoted, so no shell injection.
            url = f"http://127.0.0.1:{BOX_PORT}{self.path}"
            cmd = (
                "curl -s -o /dev/stdout -w '\\n%{http_code} %{content_type}' "
                + shlex.quote(url)
            )
            try:
                res = run_on_box(box, ip, cmd)
            except subprocess.TimeoutExpired:
                self.send_error(504, "box did not answer in 30 s")
                return
            if res.returncode != 0:
                self.send_error(502, res.stderr.decode(errors="replace")[:300])
                return
            body, _, tail = res.stdout.rpartition(b"\n")
            code, _, ctype = tail.decode().partition(" ")
            self.send_response(int(code) if code.isdigit() else 502)
            self.send_header("Content-Type", ctype or "application/octet-stream")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, fmt: str, *args) -> None:
            pass

    return Handler


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--port", type=int, default=8793, help="local port (default 8793)")
    ap.add_argument("--box", default=DEFAULT_BOX, help="cloud box id")
    ap.add_argument("--ip", default=DEFAULT_IP, help="cloud box IPv4")
    args = ap.parse_args()

    ensure_box_ui(args.box, args.ip)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(args.box, args.ip))
    server.daemon_threads = True
    print(f"cloud box debug UI: http://127.0.0.1:{args.port}/  (box {args.box[:8]}, Ctrl-C stops)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

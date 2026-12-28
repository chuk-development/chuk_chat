"""Time every step of a controller reconnect over the real relay (CHAT-444).

Dials the relay the way the app does and prints the milliseconds of each step:
DNS, TCP, TLS, WebSocket upgrade, sign-in, presence, controller handshake and
one sealed round trip to the host's executor.

Run it ON the host it measures, so no key leaves that machine:

  ssh agents-host '~/.local/share/chuk-agents/src/agents/host/.venv/bin/python - --rounds 5' \\
      < scripts/agents_relay_timing_probe.py

``--mode serial`` waits for the sign-in answer and the presence snapshot before
the ``controller_resume`` (the app before CHAT-444). ``--mode flight`` sends the
sign-in and the resume in one flight. ``--mode both`` alternates.

What it reads: the access token (never the refresh token, never a refresh) and
the pairing record. What it does on the host: opens one controller session per
round under one random device id, and closes it again. The sealed round trip is a
frame type the host refuses, so no thread and no run is touched. It prints only
step names and times.
"""

from __future__ import annotations

import argparse
import base64
import json
import secrets
import socket
import ssl
import statistics
import sys
import time
import uuid
from pathlib import Path

from chuk_agents_crypto import AgentsFrameSealer, DeviceIdentity
from chuk_agents_host.controller_sessions import mac, transcript, unb64
from chuk_agents_host.pairing_store import HostPairingStore
from websockets.sync.client import connect as ws_connect

HOST = "api.chuk.chat"
PATH = "/v2/relay/ws"
# A plain browser header: the library default would name the tool.
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
)


def b64(value: bytes) -> str:
    return base64.b64encode(value).decode("ascii")


def load(root: Path) -> tuple[str, str, object]:
    """(access token, relay device id, trust). Nothing here is ever printed."""
    account = json.loads((root / "account.json").read_text(encoding="utf-8"))
    token = account.get("token") or account
    if float(token.get("expires_at") or 0) < time.time() + 60:
        sys.exit("the stored access token is about to expire; run it again later")
    trust = HostPairingStore(root / "paired.json").load()
    if trust is None:
        sys.exit("this host is not paired")
    return token["access_token"], account["device_id"], trust


class Round:
    # One device for the whole run: the host keeps at most 16 controllers.
    device = str(uuid.uuid4())
    identity = DeviceIdentity.generate()

    def __init__(self, token: str, target: str, trust, mode: str) -> None:
        self.token, self.target, self.trust, self.mode = token, target, trust, mode
        self.public = self.identity.export_public_key_base64()
        self.nonce = b64(secrets.token_bytes(32))
        self.steps: list[tuple[str, float]] = []
        self.started = time.perf_counter()

    def mark(self, name: str) -> None:
        self.steps.append((name, (time.perf_counter() - self.started) * 1000))

    def relay(self, payload: dict) -> str:
        return json.dumps(
            {
                "req_id": uuid.uuid4().hex,
                "type": "cowork_relay",
                "target_device_id": self.target,
                "payload": json.dumps(payload, separators=(",", ":")),
            }
        )

    def wait(self, ws, want) -> dict:
        """The next frame ``want`` accepts: a relay frame or a host payload."""
        while True:
            frame = json.loads(ws.recv(timeout=20))
            kind = frame.get("type")
            if kind == "auth_error":
                sys.exit("the relay refused the sign-in")
            if kind == "cowork_error":
                sys.exit(f"the relay refused a frame: {frame.get('code')}")
            if kind == "cowork_relay":
                payload = frame.get("payload")
                frame = json.loads(payload) if isinstance(payload, str) else payload
            if want(frame):
                return frame

    def run(self) -> list[tuple[str, float]]:
        info = socket.getaddrinfo(HOST, 443, socket.AF_INET, socket.SOCK_STREAM)[0]
        self.mark("dns")
        raw = socket.create_connection(info[4], timeout=10)
        raw.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.mark("tcp")
        tls = ssl.create_default_context().wrap_socket(raw, server_hostname=HOST)
        self.mark("tls")
        # The TLS is done above so that it has a step of its own; the library
        # then speaks plain WebSocket over the wrapped socket.
        with ws_connect(
            f"ws://{HOST}{PATH}", sock=tls, user_agent_header=USER_AGENT, open_timeout=15
        ) as ws:
            self.mark("upgrade")
            auth = json.dumps(
                {
                    "type": "auth",
                    "token": self.token,
                    "role": "controller",
                    "device_id": self.device,
                }
            )
            resume = self.relay(
                {
                    "type": "controller_resume",
                    "channel": self.trust.channel_id,
                    "device_id": self.device,
                    "public_key": self.public,
                    "client_nonce": self.nonce,
                }
            )
            ws.send(auth)
            if self.mode == "flight":
                ws.send(resume)
            self.wait(ws, lambda f: f.get("type") == "auth_ok")
            self.mark("auth_ok")
            self.wait(ws, lambda f: f.get("type") == "cowork_presence")
            self.mark("presence")
            if self.mode == "serial":
                ws.send(resume)
            challenge = self.wait(
                ws,
                lambda f: f.get("type") == "controller_challenge"
                and f.get("device_id") == self.device,
            )
            self.mark("challenge")
            signed = transcript(
                self.trust.channel_id,
                self.device,
                self.public,
                self.nonce,
                challenge["host_nonce"],
            )
            connection = challenge["connection"]
            key = mac(self.trust.channel_key, "cowork/controller/traffic/", signed)
            ws.send(
                self.relay(
                    {
                        "type": "controller_proof",
                        "connection": connection,
                        "proof": b64(
                            mac(self.trust.channel_key, "cowork/controller/approve/", signed)
                        ),
                        "signature": b64(
                            self.identity.sign(b"cowork/controller/device/" + signed)
                        ),
                    }
                )
            )
            ready = self.wait(
                ws,
                lambda f: f.get("type") == "controller_ready"
                and f.get("connection") == connection,
            )
            if unb64(ready["proof"], 32) != mac(key, "cowork/controller/ready/", signed):
                sys.exit("the host's confirmation is wrong")
            self.mark("paired")
            sealer = AgentsFrameSealer(
                channel_key=key,
                key_version=1,
                device_id=self.device,
                signing_identity=self.identity,
            )

            def sealed(payload: dict) -> str:
                frame = sealer.seal(json.dumps(payload).encode())
                return self.relay(
                    {"type": "controller_frame", "frame": b64(frame.to_bytes())}
                )

            try:
                ws.send(sealed({"type": "latency_probe"}))
                self.wait(
                    ws,
                    lambda f: f.get("type") == "controller_frame"
                    and f.get("connection") == connection,
                )
                self.mark("sealed round trip")
            finally:
                ws.send(sealed({"type": "controller_close"}))
        return self.steps


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=str(Path.home() / ".local/share/chuk-agents"))
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--mode", choices=("serial", "flight", "both"), default="both")
    args = parser.parse_args()
    token, target, trust = load(Path(args.root))
    modes = ["serial", "flight"] if args.mode == "both" else [args.mode]
    results: dict[str, list[list[tuple[str, float]]]] = {m: [] for m in modes}
    for _ in range(args.rounds):
        for mode in modes:
            results[mode].append(Round(token, target, trust, mode).run())
            time.sleep(0.3)
    for mode, rounds in results.items():
        print(f"\n{mode}: ms since the dial, median (min..max) of {len(rounds)}")
        previous = 0.0
        for index, (name, _) in enumerate(rounds[0]):
            at = [r[index][1] for r in rounds]
            median = statistics.median(at)
            print(
                f"  {name:18} {median:7.0f}  ({min(at):.0f}..{max(at):.0f})"
                f"   step {median - previous:+.0f}"
            )
            previous = median
        opened = next(i for i, (name, _) in enumerate(rounds[0]) if name == "upgrade")
        ready = next(i for i, (name, _) in enumerate(rounds[0]) if name == "paired")
        rest = [r[ready][1] - r[opened][1] for r in rounds]
        print(f"  open transport to paired: {statistics.median(rest):.0f} ms")


if __name__ == "__main__":
    main()

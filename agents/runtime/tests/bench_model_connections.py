"""CHAT-249 (audit item 7): TCP + TLS connections per model call.

Runs model calls through the REAL production client code against a local TLS
stub (self-signed cert, HTTP/1.1 keep-alive, counts every accepted TCP
connection = every TLS handshake) and reports, per scenario:

* ``aux``   - N blocking ``BackendModelClient.complete()`` calls (compaction,
  memory extraction, intent check, goal judge, browser step), one after the
  other, each with ``--gap`` seconds of "tool time" before it.
* ``runs``  - N agent runs: each builds its model with the run factory
  (``pai.wiring.openai_model_from_client``), streams one answer, closes it.

Output: connections opened, handshakes per call, ms per call (mean, p50),
and the TLS handshake cost itself (``--real`` also times TCP + TLS to
api.chuk.chat, read-only: no HTTP request is sent).

  agents/runtime/.venv/bin/python agents/runtime/tests/bench_model_connections.py --n 20
  ... --gap 6      (tool time between calls, beyond the old 5 s keep-alive)
  ... --real       (adds the api.chuk.chat handshake time)

Writes only under ``_scratch/chat249`` (the stub's certificate).
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import socket
import ssl
import statistics
import subprocess
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
SCRATCH = REPO / "_scratch" / "chat249" / "tls"


def make_cert() -> tuple[Path, Path]:
    SCRATCH.mkdir(parents=True, exist_ok=True)
    cert, key = SCRATCH / "stub.crt", SCRATCH / "stub.key"
    if not cert.exists():
        subprocess.run(
            [
                "openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt",
                "ec_paramgen_curve:prime256v1", "-nodes", "-days", "30",
                "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
                "-keyout", str(key), "-out", str(cert),
            ],
            check=True,
            capture_output=True,
        )
    return cert, key


COMPLETION = {
    "id": "c1",
    "object": "chat.completion",
    "created": 0,
    "model": "bench/model",
    "choices": [
        {"index": 0, "message": {"role": "assistant", "content": "ok"}, "finish_reason": "stop"}
    ],
    "usage": {"prompt_tokens": 3, "completion_tokens": 1, "total_tokens": 4},
}


def sse_body() -> bytes:
    chunks = []
    for i, word in enumerate(["Hello", " there", "!"]):
        chunks.append(
            {
                "id": "c1",
                "object": "chat.completion.chunk",
                "created": 0,
                "model": "bench/model",
                "choices": [
                    {"index": 0, "delta": {"content": word}, "finish_reason": None}
                ],
            }
        )
    chunks.append(
        {
            "id": "c1",
            "object": "chat.completion.chunk",
            "created": 0,
            "model": "bench/model",
            "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 3, "completion_tokens": 3, "total_tokens": 6},
        }
    )
    text = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n"
    return text.encode()


class Stub:
    """HTTP/1.1 keep-alive over TLS. ``connections`` = accepted TCP
    connections = TLS handshakes the clients paid for."""

    def __init__(self, cert: Path, key: Path) -> None:
        self.connections = 0
        self.requests = 0
        self.ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
        self.ctx.load_cert_chain(str(cert), str(key))
        self.ctx.set_alpn_protocols(["http/1.1"])
        self.loop = asyncio.new_event_loop()
        self.port = 0
        ready = threading.Event()
        threading.Thread(target=self._run, args=(ready,), daemon=True).start()
        ready.wait(10)

    def _run(self, ready: threading.Event) -> None:
        asyncio.set_event_loop(self.loop)
        server = self.loop.run_until_complete(
            asyncio.start_server(self._handle, "127.0.0.1", 0, ssl=self.ctx)
        )
        self.port = server.sockets[0].getsockname()[1]
        ready.set()
        self.loop.run_forever()

    async def _handle(self, reader, writer) -> None:
        self.connections += 1
        try:
            while True:
                head = await reader.readuntil(b"\r\n\r\n")
                length = 0
                for line in head.split(b"\r\n")[1:]:
                    if line.lower().startswith(b"content-length:"):
                        length = int(line.split(b":", 1)[1])
                body = await reader.readexactly(length) if length else b""
                self.requests += 1
                stream = b'"stream":true' in body.replace(b" ", b"")
                payload = sse_body() if stream else json.dumps(COMPLETION).encode()
                ctype = b"text/event-stream" if stream else b"application/json"
                writer.write(
                    b"HTTP/1.1 200 OK\r\ncontent-type: " + ctype
                    + b"\r\ncontent-length: " + str(len(payload)).encode()
                    + b"\r\nconnection: keep-alive\r\n\r\n" + payload
                )
                await writer.drain()
        except (asyncio.IncompleteReadError, ConnectionError, ssl.SSLError):
            pass
        finally:
            writer.close()


class Session:
    access_token = "bench-token"

    def is_expired(self) -> bool:
        return False

    def refresh(self, **_kw) -> None:
        return None


def _client(base_url: str):
    from chuk_agents_runtime.backend import BackendModelClient

    return BackendModelClient(Session(), model_id="bench/model", base_url=base_url)


def run_aux(base_url: str, n: int, gap: float) -> list[float]:
    times = []
    for _ in range(n):
        if gap:
            time.sleep(gap)
        client = _client(base_url)
        started = time.perf_counter()
        client.complete([{"role": "user", "content": "hi"}])
        times.append((time.perf_counter() - started) * 1000)
        client.close()
    return times


def run_runs(base_url: str, n: int, gap: float) -> list[float]:
    """One streamed answer per run, the model built by the run factory and
    its client closed when the run ends (``loop._drive``)."""
    from pydantic_ai.direct import model_request_stream
    from pydantic_ai.messages import ModelRequest, UserPromptPart

    from chuk_agents_runtime.pai.wiring import openai_model_from_client

    factory, settings, _d, _r = openai_model_from_client(_client(base_url))
    times = []
    for _ in range(n):
        if gap:
            time.sleep(gap)

        async def one() -> None:
            model = factory()
            try:
                async with model_request_stream(
                    model, [ModelRequest(parts=[UserPromptPart("hi")])], model_settings=settings
                ) as stream:
                    async for _event in stream:
                        pass
            finally:
                await model.client.close()

        started = time.perf_counter()
        asyncio.run(one())
        times.append((time.perf_counter() - started) * 1000)
    return times


def handshake_ms(host: str, port: int, cafile: str | None, n: int) -> tuple[list[float], list[float], str | None]:
    """TCP connect and TLS handshake, timed apart. Sends no HTTP request."""
    ctx = ssl.create_default_context(cafile=cafile) if cafile else ssl.create_default_context()
    ctx.set_alpn_protocols(["h2", "http/1.1"])
    tcp, tls, alpn = [], [], None
    for _ in range(n):
        t0 = time.perf_counter()
        sock = socket.create_connection((host, port), timeout=10)
        t1 = time.perf_counter()
        wrapped = ctx.wrap_socket(sock, server_hostname=host)
        t2 = time.perf_counter()
        alpn = wrapped.selected_alpn_protocol()
        wrapped.close()
        tcp.append((t1 - t0) * 1000)
        tls.append((t2 - t1) * 1000)
    return tcp, tls, alpn


def report(name: str, stub: Stub, before: int, times: list[float]) -> dict:
    conns = stub.connections - before
    row = {
        "scenario": name,
        "calls": len(times),
        "connections": conns,
        "handshakes_per_call": round(conns / max(1, len(times)), 3),
        "ms_mean": round(statistics.mean(times), 2),
        "ms_p50": round(statistics.median(times), 2),
        "ms_first": round(times[0], 2),
        "ms_rest_mean": round(statistics.mean(times[1:]), 2) if len(times) > 1 else None,
    }
    print(json.dumps(row))
    return row


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--n", type=int, default=20)
    parser.add_argument("--gap", type=float, default=0.0)
    parser.add_argument("--real", action="store_true")
    args = parser.parse_args()

    cert, key = make_cert()
    os.environ["SSL_CERT_FILE"] = str(cert)
    stub = Stub(cert, key)
    base_url = f"https://127.0.0.1:{stub.port}"

    tcp, tls, _ = handshake_ms("127.0.0.1", stub.port, str(cert), 10)
    print(json.dumps({"stub_tcp_ms_p50": round(statistics.median(tcp), 3),
                      "stub_tls_ms_p50": round(statistics.median(tls), 3)}))
    time.sleep(0.2)  # let the stub count the probe connections first

    for name, fn in (("aux", run_aux), ("runs", run_runs)):
        before = stub.connections
        report(name, stub, before, fn(base_url, args.n, args.gap))

    if args.real:
        tcp, tls, alpn = handshake_ms("api.chuk.chat", 443, None, 5)
        print(json.dumps({
            "real_host": "api.chuk.chat",
            "alpn": alpn,
            "tcp_ms": [round(x, 1) for x in tcp],
            "tls_ms": [round(x, 1) for x in tls],
            "tcp_plus_tls_ms_p50": round(statistics.median([a + b for a, b in zip(tcp, tls)]), 1),
        }))


if __name__ == "__main__":
    main()

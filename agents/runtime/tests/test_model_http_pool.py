"""CHAT-249 (audit item 7): every production model call shares one
keep-alive connection pool instead of a new TCP (+ TLS) connection per call.

A real local HTTP server counts accepted connections; the clients run the
production path (no test transport), so the shared pool is what is tested.
"""

from __future__ import annotations

import asyncio
import json
import threading
import time

import pytest

from chuk_agents_runtime.backend import BackendModelClient, BackendModelError
from chuk_agents_runtime.pai import http_pool

COMPLETION = {
    "id": "c1",
    "object": "chat.completion",
    "created": 0,
    "model": "m",
    "choices": [{"index": 0, "message": {"role": "assistant", "content": "ok"}, "finish_reason": "stop"}],
    "usage": {"prompt_tokens": 3, "completion_tokens": 1, "total_tokens": 4},
}


def _sse() -> bytes:
    chunks = [
        {"id": "c", "object": "chat.completion.chunk", "created": 0, "model": "m",
         "choices": [{"index": 0, "delta": {"content": w}, "finish_reason": None}]}
        for w in ("Hel", "lo")
    ]
    chunks.append({"id": "c", "object": "chat.completion.chunk", "created": 0, "model": "m",
                   "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]})
    return ("".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n").encode()


class Server:
    def __init__(self) -> None:
        self.connections = 0
        self.requests = 0
        self.delay = 0.0
        self.tokens: list[str] = []
        self.loop = asyncio.new_event_loop()
        ready = threading.Event()
        threading.Thread(target=self._run, args=(ready,), daemon=True).start()
        ready.wait(5)

    def _run(self, ready: threading.Event) -> None:
        asyncio.set_event_loop(self.loop)
        self.server = self.loop.run_until_complete(asyncio.start_server(self._handle, "127.0.0.1", 0))
        self.port = self.server.sockets[0].getsockname()[1]
        ready.set()
        self.loop.run_forever()

    async def _handle(self, reader, writer) -> None:
        self.connections += 1
        try:
            while True:
                head = await reader.readuntil(b"\r\n\r\n")
                length = 0
                for line in head.split(b"\r\n")[1:]:
                    name, _, value = line.partition(b":")
                    if name.lower() == b"content-length":
                        length = int(value)
                    if name.lower() == b"authorization":
                        self.tokens.append(value.strip().decode())
                body = await reader.readexactly(length) if length else b""
                self.requests += 1
                if self.delay:
                    await asyncio.sleep(self.delay)
                stream = b'"stream":true' in body.replace(b" ", b"")
                payload = _sse() if stream else json.dumps(COMPLETION).encode()
                writer.write(
                    b"HTTP/1.1 200 OK\r\ncontent-type: "
                    + (b"text/event-stream" if stream else b"application/json")
                    + b"\r\ncontent-length: " + str(len(payload)).encode() + b"\r\n\r\n" + payload
                )
                await writer.drain()
        except (asyncio.IncompleteReadError, ConnectionError, asyncio.CancelledError):
            pass
        finally:
            writer.close()

    @property
    def url(self) -> str:
        return f"http://127.0.0.1:{self.port}"

    def stop(self) -> None:
        async def shutdown() -> None:
            self.server.close()
            tasks = [t for t in asyncio.all_tasks() if t is not asyncio.current_task()]
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)

        asyncio.run_coroutine_threadsafe(shutdown(), self.loop).result(5)
        self.loop.call_soon_threadsafe(self.loop.stop)


class Session:
    def __init__(self, token: str = "t1") -> None:
        self.access_token = token

    def is_expired(self) -> bool:
        return False

    def refresh(self, **_kw) -> None:
        return None


@pytest.fixture
def server(monkeypatch):
    monkeypatch.delenv(http_pool.POOL_ENV, raising=False)
    http_pool.close_shared_pool()
    srv = Server()
    yield srv
    srv.stop()
    http_pool.close_shared_pool()


def _client(server: Server, token: str = "t1") -> BackendModelClient:
    return BackendModelClient(Session(token), model_id="m", base_url=server.url)


def test_many_aux_calls_share_one_connection(server):
    for _ in range(8):
        reply = _client(server).complete([{"role": "user", "content": "hi"}])
        assert reply.text == "ok"
    assert server.requests == 8
    assert server.connections == 1
    assert http_pool.pool_info()["running"]


def test_each_client_keeps_its_own_bearer_on_the_shared_socket(server):
    _client(server, "alice").complete([{"role": "user", "content": "a"}])
    _client(server, "bob").complete([{"role": "user", "content": "b"}])
    assert server.tokens == ["Bearer alice", "Bearer bob"]
    assert server.connections == 1


def test_streamed_runs_reuse_the_connection(server):
    from pydantic_ai.direct import model_request_stream
    from pydantic_ai.messages import ModelRequest, UserPromptPart

    from chuk_agents_runtime.pai.wiring import openai_model_from_client

    factory, settings, _d, _r = openai_model_from_client(_client(server))

    async def one_run() -> str:
        model = factory()
        try:
            async with model_request_stream(
                model, [ModelRequest(parts=[UserPromptPart("hi")])], model_settings=settings
            ) as stream:
                async for _ in stream:
                    pass
                return "".join(getattr(p, "content", "") for p in stream.get().parts)
        finally:
            await model.client.close()

    texts = [asyncio.run(one_run()) for _ in range(5)]
    assert texts == ["Hello"] * 5
    assert server.connections == 1


def test_cancel_reaches_the_pool_and_the_pool_survives(server):
    server.delay = 5.0
    client = _client(server)
    threading.Timer(0.2, client.cancel).start()
    started = time.monotonic()
    with pytest.raises(BackendModelError) as caught:
        client.complete([{"role": "user", "content": "slow"}])
    assert caught.value.code == "cancelled"
    assert time.monotonic() - started < 2.0
    server.delay = 0.0
    assert _client(server).complete([{"role": "user", "content": "next"}]).text == "ok"


def test_closing_a_client_never_closes_the_pool(server):
    async def close_one() -> None:
        from chuk_agents_runtime.pai.model import ChukModelSpec, chuk_chat_model

        model, _settings = chuk_chat_model(Session(), ChukModelSpec(model_id="m"), base_url=server.url)
        await model.client.close()

    _client(server).complete([{"role": "user", "content": "a"}])
    asyncio.run(close_one())
    _client(server).complete([{"role": "user", "content": "b"}])
    assert server.connections == 1


def test_close_shared_pool_drops_sockets_and_a_new_pool_starts(server):
    _client(server).complete([{"role": "user", "content": "a"}])
    http_pool.close_shared_pool()
    assert not http_pool.pool_info()["running"]
    _client(server).complete([{"role": "user", "content": "b"}])
    assert server.connections == 2


def test_kill_switch_gives_a_private_connection_per_call(server, monkeypatch):
    monkeypatch.setenv(http_pool.POOL_ENV, "0")
    for _ in range(3):
        _client(server).complete([{"role": "user", "content": "hi"}])
    assert server.connections == 3


def test_a_test_transport_is_used_as_given(server):
    import httpx2

    seen = []

    def handler(request):
        seen.append(request.url.path)
        return httpx2.Response(200, json=COMPLETION)

    client = BackendModelClient(
        Session(), model_id="m", base_url=server.url, transport=httpx2.MockTransport(handler)
    )
    assert client.complete([{"role": "user", "content": "hi"}]).text == "ok"
    assert seen and server.connections == 0

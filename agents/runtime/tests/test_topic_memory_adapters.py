"""The real adapters, against a mock transport. No live call."""

from __future__ import annotations

import asyncio
import json
from types import SimpleNamespace

import httpx
import pytest

from chuk_agents_runtime.memory_gateway import DEFAULT_MEMORY_MODEL, MemoryGateway
from chuk_agents_runtime.topic_memory import BadAnswer, build_topic_memory
from chuk_agents_runtime.topic_memory import adapters
from chuk_agents_runtime.topic_memory.adapters import ClientLlm, GatewayEmbedder, GatewayLlm, ModelCallError

from test_topic_memory_kit import ScriptLlm, WordEmbedder, said

run = asyncio.run
QUERY = "Q: "


class Route:
    """The two account routes, answered by the test fakes."""

    def __init__(self) -> None:
        self.llm, self.words = ScriptLlm(), WordEmbedder()
        self.requests: list[tuple[str, dict, str]] = []
        self.answers: list[httpx.Response] = []

    def __call__(self, request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        self.requests.append((request.url.path, body, request.headers["authorization"]))
        if self.answers:
            return self.answers.pop(0)
        if request.url.path.endswith("/embeddings"):
            texts = [t.removeprefix(QUERY) for t in body["input"]]
            data = [{"index": i, "embedding": v} for i, v in enumerate(run_in_thread(self.words.embed(texts)))]
            return httpx.Response(200, json={"data": data[::-1]})
        user = json.loads(body["messages"][1]["content"])
        answer = self.llm.extract(user) if "text" in user else self.llm.decide(user)
        return chat("```json\n" + json.dumps(answer) + "\n```")


def run_in_thread(coroutine):
    # The handler runs on a worker thread, where no loop is active.
    return asyncio.run(coroutine)


def chat(text: str, reason: str = "stop") -> httpx.Response:
    return httpx.Response(200, json={"choices": [{"message": {"content": text}, "finish_reason": reason}]})


@pytest.fixture
def route(monkeypatch):
    route = Route()

    async def no_wait(seconds):
        return None

    monkeypatch.setattr(adapters, "asyncio", SimpleNamespace(to_thread=asyncio.to_thread, sleep=no_wait))
    return route


def gateway(route, **options):
    session = SimpleNamespace(access_token="tok1", refreshed=0)

    def refresh(seen_token=None):
        session.access_token = "tok2"

    session.refresh = refresh
    return MemoryGateway(
        lambda: session, embed_dims=256, query_prefix=QUERY, rate_per_minute=10_000,
        http_client=httpx.Client(transport=httpx.MockTransport(route)), **options,
    )


def test_end_to_end_over_the_gateway(tmp_path, route):
    memory = build_topic_memory(
        tmp_path / "w", tmp_path / "s" / "topic_memory.db", gateway=gateway(route),
        environ={"AGENTS_MEM_EMBED_QUERY_PREFIX": QUERY, "AGENTS_MEM_EMBED_PROVIDER": "proxy"},
    )
    assert run(memory.ingest(said("1", "The car is a Golf."))).status == "done"
    assert [f.text for f in run(memory.recall("car Golf"))] == ["The car is a Golf."]
    chats = [b for p, b, _ in route.requests if p.endswith("/chat/completions")]
    embeds = [b for p, b, _ in route.requests if p.endswith("/embeddings")]
    assert chats and all(b["model"] == DEFAULT_MEMORY_MODEL and b["reasoning_effort"] == "none" for b in chats)
    assert embeds[-1]["input"] == [QUERY + "car Golf"]  # the ticket is off again
    assert not embeds[0]["input"][0].startswith(QUERY)


def test_retry_refresh_and_failure(route):
    llm = GatewayLlm(gateway(route))
    route.answers = [httpx.Response(503), httpx.Response(401), chat('{"a": 1}')]
    assert run(llm.complete_json("s", "u", {})) == {"a": 1}
    assert route.requests[-1][2] == "Bearer tok2"
    route.answers = [httpx.Response(402)] * 9
    before = len(route.requests)
    with pytest.raises(ModelCallError):
        run(llm.complete_json("s", "u", {}))
    assert len(route.requests) == before + 1


def test_unusable_answers_are_bad_answers(route):
    llm = GatewayLlm(gateway(route))
    for answer in (chat("sorry"), chat('{"a": 1}', "length"), chat("[1]"), httpx.Response(200, json={})):
        route.answers = [answer]
        with pytest.raises(BadAnswer):
            run(llm.complete_json("s", "u", {}))


def test_large_embedding_batches_are_split(route):
    vectors = run(GatewayEmbedder(gateway(route)).embed(["a" * 40_000, "b" * 40_000, "c"]))
    assert len(vectors) == 3 and len(route.requests) == 2


def test_client_llm_uses_a_clone_and_closes_it():
    events = []

    class Client:
        def cheap_clone(self, *, max_tokens):
            events.append(max_tokens)
            return Client()

        def complete(self, messages):
            assert [m["role"] for m in messages] == ["system", "user"]
            return SimpleNamespace(text='ok {"a": 2}')

        def close(self):
            events.append("closed")

    assert run(ClientLlm(Client()).complete_json("s", "u", {})) == {"a": 2}
    assert events == [8_192, "closed"]


def test_the_factory_needs_a_model(tmp_path):
    with pytest.raises(ValueError):
        build_topic_memory(tmp_path, tmp_path / "x.db")

"""The two services as fakes behind the real clients: no network, no model."""

from __future__ import annotations

import hashlib
import json
import re
import threading

import httpx
import numpy as np

from topic_memory.big.build import plain


class FakePlan:
    """Answers like the plan service. The extraction gives each sentence as a
    claim. The AI searches once with the question and repeats what it finds.
    ``broken`` changes a reply before it is sent: ``f(number, body) ->
    Response | None``."""

    def __init__(self, *, energy: float = 1.0, paid: str = "energy", broken=None) -> None:
        self.energy, self.paid, self.broken = energy, paid, broken
        self.bodies: list[dict] = []
        self.headers: list[httpx.Headers] = []
        self._lock = threading.Lock()
        self.now = self.most = 0

    def __call__(self, request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        with self._lock:
            self.bodies.append(body)
            self.headers.append(request.headers)
            number = len(self.bodies)
            self.now += 1
            self.most = max(self.most, self.now)
        try:
            other = self.broken(number, body) if self.broken else None
            return other if other is not None else self.reply(body)
        finally:
            with self._lock:
                self.now -= 1

    def reply(self, body: dict) -> httpx.Response:
        message = self.message(body)
        return httpx.Response(200, json={
            "model": body["model"], "choices": [{"message": message, "finish_reason": "stop"}],
            "usage": {"prompt_tokens": len(json.dumps(body)) // 4, "completion_tokens": 20},
            "billing_cost": {"paid_with": self.paid, "energy": str(self.energy), "credits": str(self.energy / 10_000)},
        })

    def message(self, body: dict) -> dict:
        messages = body["messages"]
        if len(messages) < 2:
            return {"content": "OK"}
        if "tools" in body:
            return self.step(body)
        system, user = messages[0]["content"], messages[-1]["content"]
        if system.startswith("You read a text and list the facts"):
            return {"content": json.dumps({"claims": self.claims(json.loads(user))}, ensure_ascii=False)}
        if system.startswith("You grade one answer"):
            data = json.loads(user)
            words = [w for w in plain(data["reference"].partition(" (this was")[0]).split() if len(w) > 2 or w.isdigit()]
            unknown = "does not hold what the question" in system
            return {"content": json.dumps({"reason": "", "correct": not unknown and all(w in plain(data["answer"]) for w in words)})}
        if system.startswith("You get a question, the right answer"):
            data = json.loads(user)
            words = plain(data["right_answer"]).split()
            return {"content": json.dumps({"holds": any(all(w in plain(x) for w in words) for x in data["lines"])})}
        return {"content": "{}"}

    @staticmethod
    def claims(data: dict) -> list[dict]:
        out = []
        for source in data.get("sources") or [data]:
            for sentence in re.split(r"(?<=[.!?])\s+|\n+", source["text"]):
                if len(sentence.split()) >= 4 and not sentence.startswith(("#", "Assistant")):
                    out.append({"source": source.get("id", ""), "text": sentence.strip("- "), "entity": "", "attribute": "", "event_date": "",
                                "quote": sentence.strip("- "), "topic_hint": "told/things"})
        return out

    @staticmethod
    def step(body: dict) -> dict:
        messages, names = body["messages"], [t["function"]["name"] for t in body["tools"]]
        question = next(m["content"] for m in reversed(messages) if m["role"] == "user")
        if messages[-1]["role"] == "tool" or body["tool_choice"] == "none":
            return {"content": " ".join(m["content"] for m in messages[1:] if m["role"] in ("tool", "user"))}
        if "memory_search" in names:
            name, args = "memory_search", {"query": question, "limit": 10}
        else:
            word = max((w for w in re.findall(r"\w+", question) if w[:1].isupper() or w.isdigit()), key=len, default="der")
            name, args = "search_text", {"pattern": word}
        return {"content": None, "tool_calls": [{"id": "c1", "type": "function", "function": {"name": name, "arguments": json.dumps(args)}}]}


class FakeAccount:
    """Vectors out of the words of a text."""

    def __init__(self, status: int = 200, dims: int = 1024) -> None:
        self.status, self.dims, self.calls, self.texts = status, dims, 0, 0

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.calls += 1
        if self.status != 200:
            return httpx.Response(self.status, json={})
        texts = json.loads(request.content)["input"]
        self.texts += len(texts)
        return httpx.Response(200, json={"data": [{"index": i, "embedding": self.vector(t)} for i, t in enumerate(texts)]})

    def vector(self, text: str) -> list[float]:
        out = np.full(self.dims, 1e-4)
        for word in plain(text.rpartition("Query: ")[2]).split():
            out[int(hashlib.md5(word.encode()).hexdigest(), 16) % 250] += 1.0 if len(word) > 3 else 0.1
        return [round(float(x), 5) for x in out]


class Session:
    access_token = "token"

    def is_expired(self) -> bool:
        return False

    def refresh(self, **_) -> None:
        raise RuntimeError

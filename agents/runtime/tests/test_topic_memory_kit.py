"""Fakes for the topic memory tests: a word embedder and a scripted model."""

from __future__ import annotations

import json
import re
import zlib

from chuk_agents_runtime.topic_memory import Source, TopicMemory
from chuk_agents_runtime.topic_memory.decide import DECIDE_SCHEMA
from chuk_agents_runtime.topic_memory.extract import EXTRACT_SCHEMA, PACK_SCHEMA


class WordEmbedder:
    """Texts that share words are near each other."""

    name = "words"

    def __init__(self) -> None:
        self.down = False
        self.count = 0

    async def embed(self, texts: list[str]) -> list[list[float]]:
        if self.down:
            raise ConnectionError("no embedder")
        self.count += len(texts)
        out = []
        for text in texts:
            vector = [0.0] * 256
            for word in re.findall(r"\w+", text.casefold()):
                vector[zlib.crc32(word.encode()) % 256] += 1.0
            out.append(vector if any(vector) else [1.0] * 256)
        return out


class ScriptLlm:
    """Extracts each sentence as one claim. ``rules`` maps a word of the claim
    to ``(decision, word of the stored fact)``."""

    def __init__(self, rules: dict[str, tuple[str, str]] | None = None) -> None:
        self.rules = rules or {}
        self.calls: list[tuple[str, dict]] = []
        self.bad = 0  # answers that are not JSON
        self.down = False
        self.extract = self.each_sentence
        self.decide = self.by_rule
        self.other = lambda data: {}
        self.topic = "life/notes"
        self.hook = None

    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        data = json.loads(user)
        kind = "extract" if schema in (EXTRACT_SCHEMA, PACK_SCHEMA) else "decide" if schema is DECIDE_SCHEMA else "other"
        self.calls.append((kind, data))
        if self.hook:
            await self.hook(kind, data)
        if self.down:
            raise ConnectionError("no model")
        if self.bad:
            self.bad -= 1
            raise json.JSONDecodeError("bad", "", 0)
        return {"extract": self.extract, "decide": self.decide, "other": self.other}[kind](data)

    def seen(self, kind: str) -> list[dict]:
        return [d for k, d in self.calls if k == kind]

    @staticmethod
    def claim(text: str, **more: str) -> dict:
        return {
            "text": text, "entity": "", "attribute": "", "event_date": "", "quote": text, "topic_hint": "", **more,
        }

    def each_sentence(self, data: dict) -> dict:
        if "sources" in data:
            return {"claims": [
                {**claim, "source": one["id"]} for one in data["sources"] for claim in self.each_sentence(one)["claims"]
            ]}
        plain = re.sub(r"\[(?:Assistant|Earlier): .*?\]\n", "", data["text"], flags=re.S)
        return {"claims": [self.claim(s.strip()) for s in re.split(r"(?<=\.)\s+", plain) if s.strip()]}

    def by_rule(self, data: dict) -> dict:
        texts = {f["id"]: f["text"] for f in data["facts"]} | {c["id"]: c["text"] for c in data["claims"]}
        out = []
        for claim in data["claims"]:
            answer = {
                "claim_id": claim["id"], "decision": "new", "fact_id": "", "outdated": [],
                "topic": self.topic, "topic_title": "", "topic_summary": "",
            }
            for word, (decision, target) in self.rules.items():
                found = [i for i in claim["candidates"] if target in texts[i] and i != claim["id"]]
                if word in claim["text"] and found:
                    answer |= {"decision": decision, "fact_id": found[0]}
                    break
            out.append(answer)
        return {"decisions": out}


def make(tmp_path, llm: ScriptLlm | None = None, embedder: WordEmbedder | None = None, **options) -> TopicMemory:
    return TopicMemory(
        tmp_path / "work", tmp_path / "state" / "topic_memory.db",
        llm=llm or ScriptLlm(), embedder=embedder or WordEmbedder(), **options,
    )


def said(source_id: str, text: str, at: str = "2026-12-01", kind: str = "turn", title: str = "") -> Source:
    return Source(kind, source_id, text, at, title)

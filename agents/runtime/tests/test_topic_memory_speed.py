"""Lookup time with 50,000 facts. Run: ``TOPIC_MEMORY_BENCH=1 pytest -s <file>``."""

from __future__ import annotations

import asyncio
import os
import random
import resource
import statistics
import time

import numpy as np
import pytest

from chuk_agents_runtime.topic_memory.index import Index, pack
from chuk_agents_runtime.topic_memory.types import Row

from test_topic_memory_kit import make

FACTS, DIMS = 50_000, 1024


@pytest.mark.skipif(not os.environ.get("TOPIC_MEMORY_BENCH"), reason="a benchmark")
def test_lookup_with_50000_facts(tmp_path):
    rng = np.random.default_rng(1)
    pick = random.Random(1)
    words = [f"{a}{b}" for a in "ba ke lo mi nu ra se ti vo zu".split() for b in "ck ld mm nt rs st xa yo pe".split()] * 20
    words = [f"{w}{i // 90}" for i, w in enumerate(words)]
    index = Index(tmp_path / "state" / "topic_memory.db")
    vectors = rng.normal(size=(FACTS, DIMS)).astype(np.float32)
    started = time.perf_counter()
    with index.write():
        for i in range(FACTS):
            text = "The user " + " ".join(pick.choices(words, k=10))
            index.put(Row(f"F{i:06}", f"t/{i // 50}.md", text, "2026-01-01", "turn-1", history=i % 5 == 0,
                          entity=words[i % 1800], attribute="x"), pack(vectors[i]))
    print(f"\ninsert {time.perf_counter() - started:.1f}s")
    index.close()

    memory = make(tmp_path)
    started = time.perf_counter()
    memory._index.nearest(pack(vectors[0]), 8, history=False)
    print(f"first load {(time.perf_counter() - started) * 1000:.0f} ms")
    times: dict[str, list[float]] = {"vector": [], "words": [], "candidates": []}
    for i in range(60):
        noisy = pack(vectors[i * 7] + rng.normal(size=DIMS) * 0.5)
        text = "The user " + " ".join(pick.choices(words, k=12))
        for name, work in {
            "vector": lambda: memory._index.nearest(noisy, 18, history=True),
            "words": lambda: memory._index.words(text, 18, history=True),
            "candidates": lambda: memory._filing.candidates(text, words[i], "x", noisy),
        }.items():
            started = time.perf_counter()
            found = work()
            times[name].append((time.perf_counter() - started) * 1000)
        assert memory._index.nearest(noisy, 3, history=True)[0][0] == f"F{i * 7:06}"
        assert found
    for name, values in times.items():
        print(f"{name}: median {statistics.median(values):.1f} ms, max {max(values):.1f} ms")
    started = time.perf_counter()
    ids = {f"F{i:06}" for i in range(FACTS)}
    memory._index.pairs(ids, 0.8)
    print(f"all pairs {time.perf_counter() - started:.1f}s")
    print(f"peak memory {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024} MB")
    assert statistics.median(times["candidates"]) < 150
    asyncio.run(memory.recall("x"))

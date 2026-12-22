import asyncio

from topic_memory import guard
from topic_memory.llm import EMBED_DIMS


def test_pairs_are_clean():
    seen = {}
    for split in guard.SPLITS:
        pairs = guard.pairs(split)
        for rule in ("same", "known"):
            assert {p.hit for p in pairs if p.rule == rule} == {True, False}
        assert len({(p.rule, p.first, p.second) for p in pairs}) == len(pairs)
        seen[split] = {t for p in pairs for t in (p.first, p.second)}
    assert not seen["dev"] & seen["held_out"]


def test_the_sweep_counts_misses_and_wrong_hits():
    class Labels:
        """Texts that belong together get one direction."""

        async def embed(self, texts):
            group = {}
            for n, p in enumerate(guard.pairs("dev")):
                group.setdefault(p.first, len(group))
                group[p.second] = group[p.first] if p.hit else 500 + n
            return [[1.0 if i == group[t] else 0.0 for i in range(EMBED_DIMS)] for t in texts]

    text = asyncio.run(guard.measure("dev", Labels()))
    assert text.count("(now) | 0 | 0 |") == 2 and "## KNOWN_SCORE" in text

    class Same:
        async def embed(self, texts):
            return [[1.0] * EMBED_DIMS for _ in texts]

    text = asyncio.run(guard.measure("dev", Same()))
    assert "(now) | 0 | 19 |" in text and "wrong (1.00): The user has a dog. / The user has a cat." in text


def test_offline_makes_no_call(capsys):
    assert guard.main(["--offline"]) == 0
    assert "KNOWN_SCORE" not in capsys.readouterr().out

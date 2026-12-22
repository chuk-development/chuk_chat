"""Build ``data/*.jsonl``: ``python -m topic_memory.authoring.build``."""

from __future__ import annotations

from collections import Counter

from ..cases import CATEGORIES, DATA, SPLITS, Case, dump, problems
from . import part1, part2, part3, part4, part5  # noqa: F401  (they fill dsl.RAW)
from .dsl import HELD_OUT, RAW, make


def build() -> dict[str, list[Case]]:
    seen: Counter[str] = Counter()
    out: dict[str, list[Case]] = {s: [] for s in SPLITS}
    for raw in RAW:
        seen[raw["cat"]] += 1
        n = seen[raw["cat"]]
        split = "held_out" if n in HELD_OUT else "dev"
        out[split].append(make(raw, f"{raw['cat']}-{n:02d}", split))
    missing = set(CATEGORIES) - set(seen)
    if missing:
        raise SystemExit(f"no case for {sorted(missing)}")
    bad = [f"{c.id}: {p}" for cases in out.values() for c in cases for p in problems(c)]
    if bad:
        raise SystemExit("\n".join(bad))
    return out


if __name__ == "__main__":
    for split, cases in build().items():
        (DATA / f"{split}.jsonl").write_text(dump(cases), encoding="utf-8")
        print(split, len(cases))

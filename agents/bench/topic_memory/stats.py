"""Numbers with their uncertainty."""

from __future__ import annotations

import math
from collections import defaultdict
from collections.abc import Iterable, Mapping


def wilson(share: float, n: int, z: float = 1.96) -> tuple[float, float]:
    """The 95 % Wilson interval of a share that was seen on ``n`` units."""
    if n == 0:
        return 0.0, 1.0
    middle = (share + z * z / (2 * n)) / (1 + z * z / n)
    half = z / (1 + z * z / n) * math.sqrt(share * (1 - share) / n + z * z / (4 * n * n))
    return max(0.0, middle - half), min(1.0, middle + half)


def summarize(items: Iterable[tuple[str, bool]]) -> dict:
    """``(key, ok)`` to a share and its interval. Items of one case depend on
    each other, so the interval counts cases. A run with one case (the long
    scenario) counts items."""
    rows = list(items)
    cases = {key.split(":")[0] for key, _ in rows}
    good = sum(ok for _, ok in rows)
    share = good / len(rows) if rows else 0.0
    low, high = wilson(share, len(cases) if len(cases) > 1 else len(rows))
    return {"value": share, "low": low, "high": high, "ok": good, "n": len(rows), "cases": len(cases)}


def sign_test(old: Mapping[str, bool], new: Mapping[str, bool]) -> dict:
    """Compare two runs on the items that both have, case by case. ``p`` is
    the chance to see such a difference when nothing changed."""
    shared = old.keys() & new.keys()
    per_case: dict[str, int] = defaultdict(int)
    one_case = len({k.split(":")[0] for k in shared}) <= 1
    for key in shared:
        per_case[key if one_case else key.split(":")[0]] += int(new[key]) - int(old[key])
    better = sum(v > 0 for v in per_case.values())
    worse = sum(v < 0 for v in per_case.values())
    n = better + worse
    p = min(1.0, 2 * sum(math.comb(n, k) for k in range(min(better, worse) + 1)) / 2**n) if n else 1.0
    return {"better": better, "worse": worse, "p": p, "n": len(shared)}

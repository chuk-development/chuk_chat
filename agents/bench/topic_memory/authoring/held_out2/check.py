"""Check the blind set. It prints ids, scores and counts, never a case text.

    python -m topic_memory.authoring.held_out2.check          # from agents/bench
    python -m topic_memory.authoring.held_out2.check --show    # for the author only: with texts
"""

from __future__ import annotations

import asyncio
import json
import re
import shutil
import sys
from collections import Counter
from functools import lru_cache

from ... import match
from ...cases import DATA, LABELS, Case, dump, load, problems
from ...grade import grade_store, observe
from ...llm import Budget
from ...match import matches, speaks_of_past
from ...memories import Line
from ...runner import report, run
from ...tests.fakes import Forgets, HonestReader, NoLlm, OnlyAppends, Perfect, right_answer
from .build import HERE, OUT, SPLIT, TAGS, build, raws

# The same text is matched many times. This changes the speed, not the result.
match.normalize = normalize = lru_cache(maxsize=None)(match.normalize)

SHOW = "--show" in sys.argv
CHANGE_LIKE = {"change", "trap"}
#: Longest shared run of words and share of shared 4-word runs that are normal.
#: One shared run of 4 is a normal phrase, also in a short note.
MAX_RUN, MAX_SHARE = 5, 0.10

failed: list[str] = []


def check(ok: bool, what: str) -> None:
    print(("ok    " if ok else "FAIL  ") + what)
    if not ok:
        failed.append(what)


def grams(text: str, n: int) -> set[tuple[str, ...]]:
    words = re.sub(r"[^\w ]", " ", normalize(text)).split()
    return {tuple(words[i:i + n]) for i in range(len(words) - n + 1)}


def overlap(cases: list[Case], old: list[Case]) -> None:
    """Shared runs of words with the used sets, per source."""
    known: dict[int, dict[tuple[str, ...], str]] = {n: {} for n in range(4, 16)}
    for c in old:
        for s in c.sources:
            for n, index in known.items():
                for g in grams(s.text, n):
                    index.setdefault(g, c.id)
    rows = []
    for c in cases:
        for i, s in enumerate(c.sources, 1):
            four = grams(s.text, 4)
            run_len, other = 0, ""
            for n, index in known.items():
                hit = next((index[g] for g in grams(s.text, n) if g in index), "")
                if not hit:
                    break
                run_len, other = n, hit
            share = len(four & known[4].keys()) / max(1, len(four))
            rows.append((share, run_len, f"{c.id}:{i}", other))
            if SHOW and share > 0.07:
                print("      shared:", rows[-1][2], [" ".join(g) for g in four if g in known[4]])
    rows.sort(reverse=True)
    print("      top overlaps with dev and held_out (source, share of 4-word runs, longest run, old case):")
    for share, run_len, where, other in rows[:8]:
        print(f"      {where:34}{share:6.1%} {run_len:3}  {other}")
    check(all(r[1] <= MAX_RUN and (r[0] <= MAX_SHARE or r[1] <= 4) for r in rows), "no text overlap with dev and held_out")
    seen: dict[tuple[str, ...], str] = {}
    twice = set()
    for c in cases:
        mine = {g for s in c.sources for g in grams(s.text, 7)}
        twice |= {tuple(sorted((seen[g], c.id))) for g in mine if g in seen}
        seen.update({g: c.id for g in mine})
    check(not twice, f"no 7 words in a row in two cases {sorted(twice) or ''}")


def fakes(cases: list[Case]) -> None:
    work = HERE / "_work"

    def score(kind) -> dict:
        got = asyncio.run(run(cases, lambda case, *_: kind(case), NoLlm(), NoLlm(), HonestReader(), Budget(0), work))
        right = {i.key for r in got for i in r.items if i.metric == "decision" and i.ok}
        return {**report(got, {"memory": "fake", "split": SPLIT}, show_cases=True), "right": right}

    try:
        perfect, append, empty = score(Perfect), score(OnlyAppends), score(Forgets)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    values = {k: v["value"] for k, v in perfect["metrics"].items() if k != "lookup@1"}
    bad = {k for k, v in values.items() if v != 1.0}
    check(not bad and not perfect["failures"] and not perfect["errors"], f"perfect memory: full marks {sorted(bad) or ''}")
    if bad and SHOW:
        print(json.dumps(perfect["failures"], ensure_ascii=False, indent=1)[:6000])
    m = {k: v["value"] for k, v in append["metrics"].items()}
    print("      append-only:", {k: round(m[k], 3) for k in ("decision:replace", "decision:same", "not_stale", "not_doubled", "history", "kept", "answer")})
    # "same/new" (a plan, an opinion) is right for a new line; plain "same" never is.
    wrong = {f"{c.id}:{i}" for c in cases for i, d in enumerate(c.decisions) if d.accept in (["same"], ["replace"], ["conflict"])}
    check(not wrong & append["right"] and m["history"] == 0, "append-only memory: no right update")
    check(m["not_stale"] < 0.25 and m["not_doubled"] < 0.95 and m["answer"] < 0.6, "append-only memory: stale, doubled, wrong answers")
    check(m["kept"] == 1, "append-only memory: loses nothing")
    check(empty["metrics"]["kept"]["value"] == 0, "empty memory: loses all")


def replace_all_fails_the_traps(cases: list[Case]) -> None:
    """A memory that lets every new claim overwrite the old fact must lose every trap that has a claim."""
    traps = caught = 0
    for c in cases:
        if c.notes != "trap":
            continue
        traps += 1
        for d in c.decisions:
            if d.target and d.claim and d.claim != d.target:
                old, new = c.facts[d.target], c.facts[d.claim]
                before = [Line("1", old.text)]
                after = [Line("1", old.text, current=False, until="2026-01-01"), Line("2", new.text)]
                kept = {i.key: i.ok for i in grade_store(c, after) if i.metric == "kept"}
                if observe(c, d, before, after) not in d.accept and not kept.get(f"{c.id}:{d.target}", True):
                    caught += 1
                    break
    check(caught == traps, f"a memory that always replaces fails {caught} of {traps} traps")


def fairness(cases: list[Case]) -> None:
    """Labels that a right memory could break. Every hit needs a look by the author."""
    blocks = {f"{r['cat']}": 0 for r in raws()}
    notes = []
    for raw, c in zip(raws(), cases):
        blocks[raw["cat"]] += 1
        plain = {k: v.partition(";;")[2].strip().partition("!")[0] for k, v in raw["facts"].items()}
        decided = {(d.source, k) for d in c.decisions for k in (d.target, d.claim) if k}
        # 1. The source of a claim must hold the words of its label.
        for d in c.decisions:
            key = d.claim or d.target
            if not matches(plain[key], c.sources[d.source - 1].text):
                notes.append(("claim words not in its source", c.id, f"{d.source}{key}", c.sources[d.source - 1].text))
        # 2. A later sentence that would count as the old value, or as a second line of a fact.
        for key, f in c.facts.items():
            stated = [i for i, s in enumerate(c.sources, 1) if matches(plain[key], s.text)]
            first = min([i for i, k in decided if k == key and any(d.claim == key and d.source == i for d in c.decisions)] or stated or [0])
            for i, s in enumerate(c.sources, 1):
                if i <= first or (i, key) in decided and f in c.current or s.op != "ingest":
                    continue
                for sentence in re.split(r"(?<=[.!?])\s+|\n", s.text):
                    if matches(f.match, sentence) and not speaks_of_past(sentence):
                        kind = "old value in a later sentence" if f in (*c.history, *c.retired) else "fact named again without a label"
                        notes.append((kind, c.id, f"{i}{key}", sentence))
        # 3. A question whose right answer is not in the facts.
        for q in c.questions:
            if q.grade == "match" and not any(matches(q.match.partition("!")[0], f.text) for f in (*c.current, *c.history)):
                notes.append(("answer in no fact", c.id, "", q.q))
    print("      labels to look at:", dict(Counter(n[0] for n in notes)))
    if SHOW:
        for kind, cid, key, text in notes:
            print(f"      {kind} | {cid} | {key} | {text}")


def main() -> int:
    cases = build()
    check(OUT.exists() and OUT.read_text(encoding="utf-8") == dump(cases), "data file is up to date")
    lines = OUT.read_text(encoding="utf-8").splitlines()
    cases = [Case.from_json(json.loads(x)) for x in lines]
    old_sets = [*load("dev"), *load("held_out")]
    bad = [f"{c.id}: {p}" if SHOW else c.id for c in cases for p in problems(c)]
    check(not bad, f"format and labels {bad or ''}")
    ids = [c.id for c in cases]
    check(len(set(ids)) == len(ids) and not set(ids) & {c.id for c in old_sets}, "unique ids")
    check({c.split for c in cases} == {SPLIT} and {c.notes for c in cases} <= set(TAGS), "split and tags")
    keys = set(json.loads((DATA / "held_out.jsonl").read_text(encoding="utf-8").splitlines()[0]))
    check(all(set(json.loads(x)) == keys for x in lines), "same JSON keys as held_out")
    check(all(a in LABELS for c in cases for d in c.decisions for a in d.accept), "known decision labels")
    check(all(matches(q.match, right_answer(q.match)) for c in cases for q in c.questions if q.grade == "match"), "questions can be answered")
    check(all(a.at <= b.at for c in cases if c.category not in ("import_order", "repeated_import", "forgotten")
              for a, b in zip(c.sources, c.sources[1:])), "sources in the order of time")

    stale = sum(len(c.history) + len(c.retired) for c in cases)
    false = sum(len(c.forbidden) for c in cases) - stale
    tags = Counter(c.notes for c in cases)
    share = tags["trap"] / sum(tags[t] for t in CHANGE_LIKE)
    many = sum(len(c.sources) >= 5 for c in cases)
    print("\n      category              cases change  trap other stale")
    for cat in dict.fromkeys(c.category for c in cases):
        mine = [c for c in cases if c.category == cat]
        t = Counter(c.notes for c in mine)
        print(f"      {cat:22}{len(mine):5}{t['change']:7}{t['trap']:6}{t['other']:6}{sum(len(c.history) + len(c.retired) for c in mine):6}")
    print(f"      all: {len(cases)} cases, {dict(tags)}, {dict(Counter(c.lang for c in cases))}, {sum(len(c.sources) for c in cases)} sources, "
          f"{sum(len(c.decisions) for c in cases)} decisions, {sum(len(c.questions) for c in cases)} questions")
    print(f"      old facts that must not stay current: {stale}; false statements that must not come up: {false}\n")
    check(len(cases) >= 160, "at least 160 cases")
    check(stale >= 150, "at least 150 stale items")
    check(share >= 0.40, f"traps are {share:.1%} of the change-like cases")
    check(3 * many >= len(cases), f"{many} cases have 5 or more sources")
    check(all(c.history or c.retired for c in cases if c.notes == "change"), "every change case has an old fact that stops")
    check(not any(c.history or c.retired or c.erased for c in cases if c.notes == "trap"), "no trap case has one")
    overlap(cases, old_sets)
    fakes(cases)
    replace_all_fails_the_traps(cases)
    fairness(cases)
    print(f"\n{'all checks passed' if not failed else f'{len(failed)} checks failed'}")
    return bool(failed)


if __name__ == "__main__":
    sys.exit(main())

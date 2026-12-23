"""The tables of a run, out of its answers on the disk."""

from __future__ import annotations

import json
import statistics
from collections import Counter, defaultdict
from collections.abc import Callable, Iterable
from pathlib import Path
from typing import Any

from ..stats import sign_test, wilson
from .data import read_lines

ARM = {"engine": "Memory with tools", "embed": "Add-only, vector search", "files": "Files, text search"}
REASONS = ("not stored", "not found", "read wrong", "invented")
EXAMPLES = 6


def group(corpus: str) -> str:
    return "locomo" if corpus.startswith("locomo-") else corpus


def share(good: int, n: int) -> str:
    if not n:
        return "-"
    low, high = wilson(good / n, n)
    return f"{good / n:.1%} ({low:.0%} to {high:.0%})"


def _table(head: list[str], rows: Iterable[list[Any]]) -> list[str]:
    return ["| " + " | ".join(head) + " |", "|" + "---|" * len(head), *("| " + " | ".join(str(c) for c in r) + " |" for r in rows), ""]


def _count(rows: list[dict], ok: Callable[[dict], bool]) -> str:
    return share(sum(ok(r) for r in rows), len(rows))


def _mean(rows: list[dict], key: Callable[[dict], float]) -> float:
    return statistics.fmean(key(r) for r in rows) if rows else 0.0


def main_table(rows: list[dict]) -> list[str]:
    by: dict[tuple[str, str], list[dict]] = defaultdict(list)
    for r in rows:
        by[group(r["corpus"]), r["arm"]].append(r)
    out = []
    for (corpus, arm), mine in sorted(by.items(), key=lambda x: (x[0][0], list(ARM).index(x[0][1]))):
        need = [r for r in mine if r["place"]]
        out.append([
            corpus, ARM[arm], len(mine), _count(need, lambda r: all(r["place"])), _count(need, lambda r: all(r["seen"])),
            _count(mine, lambda r: r["ok"]), f"{_mean(mine, lambda r: len(r['calls'])):.1f}",
            f"{_mean(mine, lambda r: r['in'] + r['out']):,.0f}", f"{_mean(mine, lambda r: r['model_seconds'] + r['tool_seconds']):.1f}",
        ])
    return _table(["Memory", "Way", "Questions", "Right place shown or opened", "Right line seen", "Right answer", "Tool calls", "Tokens", "Seconds"], out)


def reason_table(rows: list[dict]) -> list[str]:
    by: dict[tuple[str, str], Counter] = defaultdict(Counter)
    total: Counter = Counter()
    for r in rows:
        key = group(r["corpus"]), r["arm"]
        total[key] += 1
        if not r["ok"]:
            by[key][r["reason"]] += 1
    out = [
        [c, ARM[a], n, sum(by[c, a].values()), *(by[c, a][x] for x in REASONS)]
        for (c, a), n in sorted(total.items(), key=lambda x: (x[0][0], list(ARM).index(x[0][1])))
    ]
    return _table(["Memory", "Way", "Questions", "Wrong", "Not stored", "Stored, not found", "Seen, read wrong", "Invented"], out)


def kind_table(rows: list[dict]) -> list[str]:
    by: dict[tuple[str, str], dict[str, list[bool]]] = defaultdict(lambda: defaultdict(list))
    for r in rows:
        by[group(r["corpus"]), f"{r['kind']}, {'told' if r['via'] == 'ingest' else 'filled'}"][r["arm"]].append(r["ok"])
    out = [
        [c, k, *(f"{sum(arms[a])}/{len(arms[a])}" if arms.get(a) else "-" for a in ARM)]
        for (c, k), arms in sorted(by.items())
    ]
    return _table(["Memory", "Kind of question", *ARM.values()], out)


def compare_table(rows: list[dict]) -> list[str]:
    """Question by question: the memory against each other way."""
    by: dict[tuple[str, str], dict[str, bool]] = defaultdict(dict)
    for r in rows:
        by[group(r["corpus"]), r["arm"]][f"{r['corpus']}/{r['id']}"] = r["ok"]
    out = []
    for corpus in sorted({c for c, _ in by}):
        for other in ("embed", "files"):
            a, b = by.get((corpus, other)), by.get((corpus, "engine"))
            if a and b:
                t = sign_test(a, b)
                reading = "no clear difference" if t["p"] >= 0.05 else "memory better" if t["better"] > t["worse"] else "memory worse"
                out.append([corpus, ARM[other], t["n"], t["better"], t["worse"], f"{t['p']:.3f}", reading])
    return _table(["Memory", "Against", "Same questions", "Memory right, other wrong", "Memory wrong, other right", "p", "Reading"], out)


def repeat_table(rows: list[dict]) -> list[str]:
    runs: dict[tuple[str, str], dict[str, dict[int, bool]]] = defaultdict(lambda: defaultdict(dict))
    for r in rows:
        runs[group(r["corpus"]), r["arm"]][f"{r['corpus']}/{r['id']}"][r["repeat"]] = r["ok"]
    out = []
    for (corpus, arm), questions in sorted(runs.items()):
        full = [v for v in questions.values() if len(v) >= 3]
        if full:
            per_run = [f"{sum(v[n] for v in full) / len(full):.0%}" for n in sorted(full[0]) if all(n in v for v in full)]
            out.append([corpus, ARM[arm], len(full), ", ".join(per_run), f"{sum(len(set(v.values())) > 1 for v in full)}"])
    return _table(["Memory", "Way", "Questions", "Right in each run", "Questions with different results"], out) if out else ["Not run yet.", ""]


def side_table(rows: list[dict], memories: dict[str, dict]) -> list[str]:
    ranks: dict[str, list[int]] = defaultdict(list)
    for r in rows:
        if r["arm"] == "engine":
            ranks[group(r["corpus"])] += r.get("ranks") or []
    found = [[c, len(v), *(share(sum(0 < x <= k for x in v), len(v)) for k in (1, 3, 8))] for c, v in sorted(ranks.items())]
    out = _table(["Memory", "Needed lines", "In the first hit", "In the first 3", "In the first 8"], found)
    ingest = []
    for name, s in sorted(memories.items()):
        ingest.append([
            name, s.get("facts"), s.get("topics"), s.get("sources") or (s.get("files") or {}).get("files_read", 0), s.get("calls"), f"{s.get('tokens', 0):,}",
            f"{s.get('ingest_seconds', 0) / 60:.1f}", f"{len(s.get('lost', []))}/{s.get('told', 0)}", f"{len(s.get('stale', []))}/{s.get('changes', 0)}",
            len(s.get("twice", [])), len(s.get("failed_sources", [])),
        ])
    return out + _table(
        ["Memory", "Lines", "Topics", "Sources", "Model calls", "Tokens", "Minutes", "Lost", "Stale", "Twice", "Not filed"], ingest)


def examples(rows: list[dict], arm: str = "engine") -> list[str]:
    out = []
    for why in REASONS:
        mine = [r for r in rows if not r["ok"] and r["reason"] == why and r["arm"] == arm]
        kinds = Counter(f"{group(r['corpus'])}: {r['kind']}" for r in mine)
        out += [f"### {why.capitalize()} ({len(mine)})", "", ", ".join(f"{k} {n}" for k, n in kinds.most_common(8)) or "None.", ""]
        seen: Counter = Counter()
        for r in mine:
            if seen[r["kind"]] >= 2 or sum(seen.values()) >= EXAMPLES:
                continue
            seen[r["kind"]] += 1
            calls = "; ".join(f"{c['tool']}({', '.join(str(v)[:60] for v in c['args'].values())})" for c in r["calls"]) or "no tool call"
            out += [f"- **{r['q']}** ({group(r['corpus'])}, {r['id']})", f"  Right: {r['reference'][:200]}. Answer: {r['answer'][:240]}",
                    f"  Needed: {' / '.join(r['need'])[:300] or '-'}", f"  Calls: {calls[:400]}"]
        out.append("")
    return out


def render(folder: Path) -> str:
    rows = list({f"{r['corpus']}|{r['arm']}|{r['id']}|{r['repeat']}": r for r in read_lines(folder / "answers.jsonl")}.values())
    first = [r for r in rows if not r["repeat"]]
    memories = {p.parent.name: json.loads(p.read_text(encoding="utf-8")) for p in sorted(folder.glob("memories/*/done.json"))}
    usage = json.loads((folder / "usage.json").read_text(encoding="utf-8")) if (folder / "usage.json").exists() else {}
    meta = json.loads((folder / "meta.json").read_text(encoding="utf-8")) if (folder / "meta.json").exists() else {}
    models = sorted({r["model"] for r in rows})
    lines = [
        f"# Large memory test, run `{folder.name}`", "",
        f"Model `{', '.join(models) or '-'}`, engine `{meta.get('engine', '-')}`, {len(rows)} answers. "
        f"Energy {usage.get('energy', 0):,.0f}, embeddings at most {usage.get('embed_eur', 0):.3f} EUR. Stopped: {usage.get('stopped') or 'no'}.", "",
        "## Result", "", "In brackets the 95 % interval.", "", *main_table(first), "## Why answers are wrong", "", *reason_table(first),
        "## Question by question", "", *compare_table(first), "## Kinds of questions", "", *kind_table(first),
        "## The same question three times", "", *repeat_table(rows), "## Side view: the old measures", "", *side_table(first, memories),
        "## Wrong answers of the memory", "", *examples(first),
    ]
    return "\n".join(lines) + "\n"


def write(folder: Path) -> Path:
    file = folder / "report.md"
    file.write_text(render(folder), encoding="utf-8")
    return file.resolve()

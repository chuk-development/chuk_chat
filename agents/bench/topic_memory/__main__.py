"""``python -m topic_memory``: see README.md."""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

from . import long_scenario
from .cases import CATEGORIES, SPLITS, load
from .llm import DEFAULT_MODEL, ApiClient, Budget
from .memories import MEMORIES
from .runner import CaseResult, ModelReader, pick, report, run
from .table import markdown

RESULTS = Path(__file__).parent / "results"


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="python -m topic_memory", description="Evaluate the topic memory.")
    p.add_argument("--memory", choices=MEMORIES, default="engine")
    p.add_argument("--split", choices=(*SPLITS, "long"), default="dev")
    p.add_argument("--category", action="append", choices=CATEGORIES, default=[], help="repeat for more")
    p.add_argument("--limit", type=int, default=0, help="number of cases, spread over the categories")
    p.add_argument("--model", default=DEFAULT_MODEL, help="the model inside the memory")
    p.add_argument("--provider", help="pin one provider of --model")
    p.add_argument("--reader-model", default=DEFAULT_MODEL, help="answers the questions; keep it fixed")
    p.add_argument("--judge-model", default=DEFAULT_MODEL, help="grades free text; keep it fixed")
    p.add_argument("--max-cost", type=float, default=2.0, help="hard stop in EUR (default 2)")
    p.add_argument("--jobs", type=int, default=4, help="cases at the same time; 1 for clean timings")
    p.add_argument("--rpm", type=int, default=40, help="requests per minute and route")
    p.add_argument("--seed", type=int, default=long_scenario.DEFAULT_SEED, help="long split only")
    p.add_argument("--sources", type=int, default=long_scenario.DEFAULT_SOURCES, help="long split only")
    p.add_argument("--compare", type=Path, help="an older result file")
    p.add_argument("--show-cases", action="store_true", help="write failed cases also for held_out")
    p.add_argument("--keep-work", action="store_true", help="keep the memory folders")
    p.add_argument("--out", type=Path, default=RESULTS)
    p.add_argument("--dry-run", action="store_true", help="show the chosen cases; no calls")
    return p


async def _run(args: argparse.Namespace) -> int:
    cases = [long_scenario.generate(args.seed, args.sources)] if args.split == "long" else load(args.split)
    if args.split != "long":
        cases = pick(cases, args.category, args.limit)
    if args.dry_run:
        for category, n in Counter(c.category for c in cases).items():
            print(f"{category:22}{n}")
        print(f"{len(cases)} cases, {sum(len(c.sources) for c in cases)} sources, "
              f"{sum(len(c.decisions) for c in cases)} decisions, {sum(len(c.questions) for c in cases)} questions")
        return 0
    started = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    name = f"{started}-{args.memory}-{args.split}"
    old = json.loads(args.compare.read_text()) if args.compare else None
    budget = Budget(args.max_cost)
    client = ApiClient(budget, model=args.model, provider=args.provider, rpm=args.rpm)
    reader = ModelReader(client.with_model(args.reader_model), client.with_model(args.judge_model))
    kind = MEMORIES[args.memory]
    done = 0

    def progress(r: CaseResult) -> None:
        nonlocal done
        done += 1
        print(f"\r{done}/{len(cases)} {budget.spent:.3f} EUR ", end="", file=sys.stderr, flush=True)

    try:
        results = await run(cases, lambda case, folder, llm, embedder: kind(folder, llm, embedder), client, client,
                            reader, budget, args.out / "work" / name, jobs=args.jobs, keep=args.keep_work, progress=progress)
    finally:
        await client.close()
        print(file=sys.stderr)
    meta = {
        "memory": args.memory, "split": args.split, "model": args.model, "provider": args.provider,
        "reader_model": args.reader_model, "judge_model": args.judge_model, "started": started,
        "categories": args.category, "limit": args.limit, "seed": args.seed if args.split == "long" else None,
        "cost_eur": budget.spent, "max_cost": args.max_cost,
    }
    # Held-out failures stay hidden, so nobody tunes on them by accident.
    result = report(results, meta, show_cases=args.show_cases or args.split != "held_out")
    table = markdown(result, old)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / f"{name}.json").write_text(json.dumps(result, ensure_ascii=False, indent=1), encoding="utf-8")
    (args.out / f"{name}.md").write_text(table, encoding="utf-8")
    print(table)
    print(f"{(args.out / name).resolve()}.json")
    if budget.tripped:
        print("The cost limit stopped the run. The numbers cover only a part.", file=sys.stderr)
        return 2
    if result["status"].get("transport"):
        print("Some cases had failed calls. They are not in the numbers.", file=sys.stderr)
        return 3
    return 0


def main(argv: list[str] | None = None) -> int:
    return asyncio.run(_run(_parser().parse_args(argv)))


if __name__ == "__main__":
    sys.exit(main())

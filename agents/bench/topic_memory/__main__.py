"""``python -m topic_memory``: see README.md."""

from __future__ import annotations

import argparse
import asyncio
import hashlib
import json
import sys
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

from . import long_scenario, pages
from .cases import BLIND_SPLITS, CATEGORIES, SPLITS, load
from .llm import DEFAULT_MODEL, ApiClient, Budget, Cache
from .memories import MEMORIES
from .runner import CaseResult, ModelReader, Store, pick, report, run
from .table import markdown

RESULTS = Path(__file__).parent / "results"


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="python -m topic_memory", description="Evaluate the topic memory.")
    p.add_argument("--memory", choices=MEMORIES, default="engine")
    p.add_argument("--split", choices=(*SPLITS, *BLIND_SPLITS, "long", "pages"), default="dev")
    p.add_argument("--category", action="append", choices=CATEGORIES, default=[], help="repeat for more")
    p.add_argument("--limit", type=int, default=0, help="number of cases, spread over the categories")
    p.add_argument("--model", default=DEFAULT_MODEL, help="the model inside the memory")
    p.add_argument("--provider", help="pin one provider of --model")
    p.add_argument("--reader-model", default=DEFAULT_MODEL, help="answers the questions; keep it fixed")
    p.add_argument("--judge-model", default=DEFAULT_MODEL, help="grades free text; keep it fixed")
    p.add_argument("--max-cost", type=float, default=2.0, help="hard stop in EUR (default 2)")
    p.add_argument("--jobs", type=int, default=12, help="cases at the same time; 1 for clean timings")
    p.add_argument("--rpm", type=int, default=12, help="requests per minute, all routes together")
    p.add_argument("--seed", type=int, default=long_scenario.DEFAULT_SEED, help="long split only")
    p.add_argument("--sources", type=int, default=long_scenario.DEFAULT_SOURCES, help="long split only")
    p.add_argument("--pages", type=int, default=20, help="pages split only: size of the summary files")
    p.add_argument("--name", help="a fixed name of the run: started again, it goes on where it stopped")
    p.add_argument("--compare", type=Path, help="an older result file")
    p.add_argument("--show-cases", action="store_true", help="write failed cases also for held_out")
    p.add_argument("--bulk", action="store_true", help="engine only: file all sources with one ingest_many, as an import")
    p.add_argument("--no-cache", action="store_true", help="no answers of earlier runs; for clean timings")
    p.add_argument("--keep-work", action="store_true", help="keep the memory folders")
    p.add_argument("--out", type=Path, default=RESULTS)
    p.add_argument("--dry-run", action="store_true", help="show the chosen cases; no calls")
    return p


def _store(args: argparse.Namespace, name: str) -> Store | None:
    if not args.name:
        return None
    import chuk_agents_runtime.topic_memory as engine

    code = hashlib.sha256()
    if args.memory == "engine":
        for file in sorted(Path(engine.__file__).parent.glob("*.py")):
            code.update(file.read_bytes())
    for file in sorted((Path(__file__).parent / "prompts").glob("*.md")):
        code.update(file.read_bytes())
    stamp = [args.memory, args.model, args.provider, args.reader_model, args.judge_model, args.bulk, code.hexdigest()]
    return Store(args.out / f"{name}.cases.jsonl", hashlib.sha256(json.dumps(stamp).encode()).hexdigest()[:24])


async def _run(args: argparse.Namespace) -> int:
    cases = [long_scenario.generate(args.seed, args.sources)] if args.split not in (*SPLITS, *BLIND_SPLITS) else load(args.split)
    if args.split == "pages":
        cases = [pages.generate(args.pages)]
    if args.split in (*SPLITS, *BLIND_SPLITS):
        cases = pick(cases, args.category, args.limit)
    if args.dry_run:
        for category, n in Counter(c.category for c in cases).items():
            print(f"{category:22}{n}")
        print(f"{len(cases)} cases, {sum(len(c.sources) for c in cases)} sources, "
              f"{sum(len(c.decisions) for c in cases)} decisions, {sum(len(c.questions) for c in cases)} questions")
        return 0
    started = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    name = args.name or f"{started}-{args.memory}{'-bulk' if args.bulk else ''}-{args.split}"
    old = json.loads(args.compare.read_text()) if args.compare else None
    budget = Budget(args.max_cost)
    client = ApiClient(budget, model=args.model, provider=args.provider, rpm=args.rpm,
                       cache=None if args.no_cache else Cache(RESULTS / "cache.sqlite"))
    reader = ModelReader(client.with_model(args.reader_model), client.with_model(args.judge_model))
    kind = MEMORIES[args.memory]
    done = 0

    def progress(r: CaseResult) -> None:
        nonlocal done
        done += 1
        print(f"\r{done}/{len(cases)} {budget.spent:.3f} EUR ", end="", file=sys.stderr, flush=True)

    try:
        results = await run(cases, lambda case, folder, llm, embedder: kind(folder, llm, embedder), client, client,
                            reader, budget, args.out / "work" / name, jobs=args.jobs, keep=args.keep_work, bulk=args.bulk, store=_store(args, name), progress=progress)
    finally:
        await client.close()
        print(file=sys.stderr)
    meta = {
        "memory": args.memory + ("-bulk" if args.bulk else ""), "split": args.split, "model": args.model, "provider": args.provider,
        "reader_model": args.reader_model, "judge_model": args.judge_model, "started": started,
        "categories": args.category, "limit": args.limit, "seed": args.seed if args.split == "long" else None,
        "cost_eur": budget.spent, **client.stats, "cache": not args.no_cache, "max_cost": args.max_cost,
    }
    # Held-out failures stay hidden, so nobody tunes on them by accident.
    result = report(results, meta, show_cases=args.show_cases or not args.split.startswith("held_out"))
    table = markdown(result, old)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / f"{name}.json").write_text(json.dumps(result, ensure_ascii=False, indent=1), encoding="utf-8")
    (args.out / f"{name}.md").write_text(table, encoding="utf-8")
    print(table)
    print(f"{(args.out / name).resolve()}.json")
    if budget.refused:
        print("The service answers 403. Do not start again before the cause is known.", file=sys.stderr)
        return 4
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

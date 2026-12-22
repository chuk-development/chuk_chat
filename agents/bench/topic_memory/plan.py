"""The rest of the evaluation in one go, without a person.

    python -m topic_memory.plan --stage dev      # baselines, rounds, models, long, import cost
    python -m topic_memory.plan --stage final    # held_out, once, when the tuning is over
    python -m topic_memory.plan --stage dev --dry-run

Started again, it goes on: a finished step is skipped, a stopped step keeps its
finished cases, and paid answers come from the cache. It stops at a 403, at
the cost limit, and when a step fails three times. The log is
``results/plan/plan.log``, the state ``results/plan/state.json``.

The engine and both baselines run on the same cases: three per category on
dev (``DEV_CASES``), all on held_out."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

BENCH = Path(__file__).resolve().parents[1]
RESULTS = Path(__file__).parent / "results"
FOLDER = RESULTS / "plan"
DEV_CASES = 66
#: The other models see two cases per category. ``--compare`` pairs them.
MODEL_CASES = 44
#: Old states of the engine, one per round. A missing one is skipped.
ROUNDS = {
    "r0": "first engine run, with the corrected labels",
    "r4": "extraction and decision prompts, last facts as context, recall threshold",
    "r6": "a detail grows its line, claims of one source, ended facts in recall, user lines in upkeep",
    "r7": "language of the text named, old contradictions go to History",
    "r9": "small remarks left out, all claims of a batch as candidates, 16 per batch (a step back)",
}
#: The engine under test, as a copy that nobody edits during a run:
#: ``plan --freeze`` makes it from the working tree.
LIVE = BENCH.parent / "runtime" / "src" / "chuk_agents_runtime"
NOW = BENCH / "_scratch" / "now" / "src"
MODELS = ("deepseek/deepseek-v4.1-flash-1214", "z-ai/glm-5.3-flash")


@dataclass(frozen=True)
class Step:
    name: str
    args: tuple[str, ...]
    #: A folder with another state of the engine, for ``PYTHONPATH``.
    code: Path | None = None
    module: str = "topic_memory"
    against: str = ""


def steps(stage: str) -> list[Step]:
    if stage == "final":
        return [
            Step(f"final-{memory}", ("--memory", memory, "--split", "held_out"), NOW, against="" if memory == "engine" else "final-engine")
            for memory in ("engine", "embed", "append")
        ]
    dev = ("--split", "dev", "--limit", str(DEV_CASES))
    out = [
        Step("dev-embed", ("--memory", "embed", *dev)),
        Step("dev-append", ("--memory", "append", *dev)),
    ]
    out.append(Step("dev-now", (*dev, "--keep-work"), NOW, against="dev-embed"))
    out.append(Step("guard-dev", ("--split", "dev"), module="topic_memory.guard", code=NOW))
    out += [
        Step("dev-now-bulk", (*dev, "--bulk"), NOW, against="dev-now"),
        Step("long-bulk", ("--split", "long", "--bulk"), NOW),
        Step("pages-10-bulk", ("--split", "pages", "--pages", "10", "--bulk"), NOW),
        # Clean seconds: nothing out of the cache, one case at a time.
        Step("timing", ("--split", "dev", "--limit", "22", "--jobs", "1", "--no-cache"), NOW),
        Step("long", ("--split", "long"), NOW),
    ]
    few = ("--split", "dev", "--limit", str(MODEL_CASES))
    out += [Step(f"dev-now-{m.rpartition('/')[2]}", (*few, "--model", m), NOW, against="dev-now") for m in MODELS]
    # The way here. Most of its answers are in the cache.
    before = "dev-embed"
    for name in ROUNDS:
        code = BENCH / "_scratch" / name / "src"
        if code.is_dir():
            out.append(Step(f"dev-{name}", (*dev, "--keep-work"), code, against=before))
            before = f"dev-{name}"
    return out


class Plan:
    def __init__(self, stage: str, max_cost: float) -> None:
        self.stage, self.max_cost = stage, max_cost
        FOLDER.mkdir(parents=True, exist_ok=True)
        self._file = FOLDER / "state.json"
        self.state: dict = json.loads(self._file.read_text()) if self._file.exists() else {}

    def note(self, name: str, **values: object) -> None:
        self.state[name] = {**self.state.get(name, {}), **values}
        tmp = self._file.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.state, indent=1))
        tmp.replace(self._file)

    def log(self, text: str) -> None:
        line = f"{datetime.now(timezone.utc):%Y-%m-%d %H:%M:%S} {text}"
        print(line, flush=True)
        with (FOLDER / "plan.log").open("a", encoding="utf-8") as file:
            file.write(line + "\n")

    def spent(self) -> float:
        return sum(float(s.get("cost", 0)) for s in self.state.values())

    def command(self, step: Step, left: float) -> list[str]:
        out = [sys.executable, "-m", step.module, *step.args, "--max-cost", f"{left:.2f}"]
        if step.module == "topic_memory":
            out += ["--name", f"plan-{step.name}"]
            old = RESULTS / f"plan-{step.against}.json"
            if step.against and old.exists():
                out += ["--compare", str(old)]
        return out

    def run(self, step: Step) -> int:
        env = {**os.environ, **({"PYTHONPATH": str(step.code)} if step.code else {})}
        with (FOLDER / f"{step.name}.txt").open("a", encoding="utf-8") as out:
            return subprocess.run(
                self.command(step, self.max_cost - self.spent()), cwd=BENCH, env=env, stdout=out, stderr=subprocess.STDOUT
            ).returncode

    def _cost(self, step: Step) -> float:
        try:
            return float(json.loads((RESULTS / f"plan-{step.name}.json").read_text())["meta"]["cost_eur"])
        except (OSError, ValueError, KeyError):
            return 0.0

    def go(self) -> int:
        for step in steps(self.stage):
            if self.state.get(step.name, {}).get("state") == "done":
                continue
            for attempt in range(1, 4):
                if self.max_cost - self.spent() < 0.05:
                    self.log(f"stop: {self.spent():.2f} EUR are spent, the limit is {self.max_cost:.2f}")
                    return 2
                self.log(f"start {step.name} (try {attempt})")
                begin = time.monotonic()
                # A run that crashes must not count the cost of the last one again.
                (RESULTS / f"plan-{step.name}.json").unlink(missing_ok=True)
                code = self.run(step)
                cost = float(self.state.get(step.name, {}).get("cost", 0)) + self._cost(step)
                self.note(step.name, cost=cost, code=code, minutes=round((time.monotonic() - begin) / 60, 1),
                          state="done" if code == 0 else "open")
                self.log(f"end {step.name}: exit {code}, {cost:.3f} EUR, {self.spent():.3f} EUR in all")
                if code == 0:
                    break
                if code in (2, 4):
                    self.log("stop: " + ("the service answers 403" if code == 4 else "the cost limit"))
                    return code
            else:
                # Some calls still fail. The numbers cover the other cases.
                if code != 3:
                    self.log(f"stop: {step.name} fails, see {FOLDER / (step.name + '.txt')}")
                    return 1
                self.note(step.name, state="done", incomplete=True)
        self.log(f"all steps of {self.stage} are done, {self.spent():.3f} EUR")
        return 0


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="python -m topic_memory.plan", description=__doc__.splitlines()[0])
    p.add_argument("--stage", choices=("dev", "final"), required=True)
    p.add_argument("--max-cost", type=float, default=8.0, help="for all steps and starts together, in EUR")
    p.add_argument("--dry-run", action="store_true")
    p.add_argument("--freeze", action="store_true", help="first copy the engine of the working tree")
    args = p.parse_args(argv)
    if args.dry_run:
        for step in steps(args.stage):
            print(f"{step.name:32}{' '.join(step.args)}{f'  [{step.code}]' if step.code else ''}")
        return 0
    if args.freeze:
        shutil.rmtree(NOW, ignore_errors=True)
        shutil.copytree(LIVE, NOW / LIVE.name, ignore=shutil.ignore_patterns("__pycache__"))
    if not NOW.is_dir():
        raise SystemExit("there is no copy of the engine: use --freeze")
    plan = Plan(args.stage, args.max_cost)
    lock = FOLDER / "running.pid"
    if lock.exists() and Path(f"/proc/{lock.read_text().strip()}").exists():
        raise SystemExit("the plan is running already")
    lock.write_text(str(os.getpid()))
    try:
        return plan.go()
    finally:
        lock.unlink(missing_ok=True)


if __name__ == "__main__":
    sys.exit(main())

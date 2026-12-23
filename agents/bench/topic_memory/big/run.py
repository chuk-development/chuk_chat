"""``python -m topic_memory.big``: the whole test in one command (README.md)."""

from __future__ import annotations

import argparse
import fcntl
import hashlib
import json
import os
import random
import sys
import threading
import time
from collections import Counter
from collections.abc import Callable, Iterable
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import httpx

from ..llm import _UA, QUERY_PREFIX
from .data import Corpus, Question, read_lines
from .melious import MODEL, CallFailed, Key, Ledger, Melious, SafeCache, Stop

SCRATCH = Path(__file__).parents[2] / "_scratch" / "big"
LOCOMO_URL = "https://raw.githubusercontent.com/snap-research/locomo/main/data/locomo10.json"
LOCOMO_SHA = "79fa87e90f04081343b8c8debecb80a9a6842b76a7aa537dc9fdf651ea698ff4"
SIZES = (1_000, 5_000, 20_000)
ARMS = ("engine", "embed", "files")
#: Questions in work at once. The model gate lets fewer calls through; the
#: others wait for vectors and so share calls.
WORKERS = 16
ROUNDS = 4
REPEATS = 2  # more runs of the same questions, after the first one
REPEATED = 40  # questions per memory that are repeated
#: So many failed questions in a row mean that the line is away.
OUTAGE, OUTAGE_SECONDS, OUTAGE_TRIES = 12, 120.0, 90
ENOUGH_TOKENS = 20_000
RESTARTS = 20  # of a worker that died
EXIT = {"ok": 0, "stopped": 2, "failed calls": 3, "smoke": 5}

Log = Callable[[str], None]


@dataclass(frozen=True)
class Job:
    corpus: str
    arm: str
    question: str
    repeat: int = 0

    @property
    def key(self) -> str:
        return f"{self.corpus}|{self.arm}|{self.question}|{self.repeat}"


@dataclass(frozen=True)
class Stage:
    name: str
    jobs: tuple[Job, ...]


class Results:
    """One line per question on the disk. What is there is not asked again."""

    def __init__(self, path: Path) -> None:
        self.path = path
        self.rows = {self.key(r): r for r in read_lines(path)}
        self._lock = threading.Lock()
        path.parent.mkdir(parents=True, exist_ok=True)

    @staticmethod
    def key(r: dict) -> str:
        return f"{r['corpus']}|{r['arm']}|{r['id']}|{r['repeat']}"

    def add(self, row: dict) -> None:
        with self._lock:
            self.rows[self.key(row)] = row
            with self.path.open("a", encoding="utf-8") as file:
                file.write(json.dumps(row, ensure_ascii=False) + "\n")


def query_text(text: str) -> str:
    """A question as the embedder gets it."""
    return QUERY_PREFIX + " ".join(text.split())[:2_000]


class Runner:
    def __init__(
        self, folder: Path, client: Any, embedder: Any, corpora: dict[str, Corpus], *, meta: dict[str, Any],
        workers: int = WORKERS, log: Log = print, outage_seconds: float = OUTAGE_SECONDS,
    ) -> None:
        self.folder, self.client, self.embedder, self.corpora = folder, client, embedder, corpora
        self.meta, self.log, self._workers, self._outage = meta, log, workers, outage_seconds
        self.results = Results(folder / "answers.jsonl")
        self.arms: dict[str, Any] = {}
        self.topics: dict[str, set[str]] = {}
        self._questions = {(c.name, q.id): q for c in corpora.values() for q in c.questions}
        self._lock = threading.Lock()
        self._bad = 0

    # -- memories -----------------------------------------------------------------

    def open(self, names: Iterable[str]) -> None:
        """Build what is missing, several memories at once."""
        from .arms import Arms
        from .build import build

        def one(name: str) -> None:
            corpus = self.corpora[name]
            # The host tidies up after files; the other memories stay as filed.
            built = build(corpus, self.folder / "memories" / name, self.client, self.embedder, upkeep=bool(corpus.files), log=self.log)
            self.topics[name] = {x.path.removesuffix(".md") for x in built.lines}
            self.arms[name] = Arms(built, self.embedder)

        with ThreadPoolExecutor(6) as pool:
            for done in as_completed([pool.submit(one, n) for n in dict.fromkeys(names) if n not in self.arms]):
                done.result()

    def close(self) -> None:
        for name in list(self.arms):
            self.arms.pop(name).built.service.stop()

    # -- questions ------------------------------------------------------------------

    def ask(self, stage: Stage) -> int:
        """All jobs of a stage that have no answer yet. Returns how many are
        still open at the end."""
        todo = [j for j in stage.jobs if j.key not in self.results.rows]
        self.log(f"stage {stage.name}: {len(todo)} of {len(stage.jobs)} questions to do")
        if not todo:
            return 0
        self.open(j.corpus for j in stage.jobs)
        self.embedder.vectors([query_text(self._questions[j.corpus, j.question].q) for j in todo if j.arm != "files"])
        start, spent = time.monotonic(), self.client.spent
        for round_ in range(ROUNDS):
            if round_:
                self.log(f"stage {stage.name}: {len(todo)} questions again")
            left = []
            with ThreadPoolExecutor(self._workers) as pool:
                jobs = {pool.submit(self._one, j): j for j in todo}
                try:
                    for n, future in enumerate(as_completed(jobs), 1):
                        if not future.result():
                            left.append(jobs[future])
                        if n % 100 == 0:
                            minutes = (time.monotonic() - start) / 60
                            self.log(f"stage {stage.name}: {n} of {len(todo)}, {self.client.spent:.0f} energy, {minutes:.0f} min")
                except BaseException:
                    pool.shutdown(wait=False, cancel_futures=True)
                    raise
            todo = left
            if not todo:
                break
        self.log(f"stage {stage.name}: ready, {self.client.spent - spent:.0f} energy, {len(todo)} questions open")
        return len(todo)

    def _one(self, job: Job) -> bool:
        from .agent import answer_one

        self._check()
        try:
            row = answer_one(
                self.client, self.arms[job.corpus], job.arm, self._questions[job.corpus, job.question], self.topics[job.corpus], job.repeat)
        except Stop:
            raise
        except (CallFailed, RuntimeError, OSError, TimeoutError) as error:
            self._check()
            self.log(f"{job.key}: {type(error).__name__}: {str(error)[:160]}")
            self._pause()
            return False
        # A stop during the question can have spoiled it without an error.
        self._check()
        with self._lock:
            self._bad = 0
        self.results.add({**row, "engine": self.meta["engine"]})
        return True

    def _check(self) -> None:
        why = self.client.stopped or self.embedder.stopped
        if why:
            raise Stop(why)

    def _pause(self) -> None:
        """Many failures in a row: the line is away. Wait, do not burn tries."""
        with self._lock:
            self._bad += 1
            if self._bad % OUTAGE:
                return
            if self._bad // OUTAGE > OUTAGE_TRIES:
                raise self.client.halt("the services do not answer any more")
            self.log(f"{self._bad} failures in a row: waiting")
            time.sleep(self._outage)


# -- the plan ------------------------------------------------------------------------------


def load_corpora(sizes: Iterable[int], locomo_file: Path | None) -> tuple[dict[str, Corpus], list[tuple[str, str]]]:
    """``(all memories, the LoCoMo questions in their order)``."""
    from . import corpora, world

    out = [*(world.corpus(n) for n in sizes), corpora.notes(), corpora.files()]
    order: list[tuple[str, str]] = []
    if locomo_file is not None:
        talks, ids = corpora.locomo(locomo_file)
        home = {q.id: c.name for c in talks for q in c.questions}
        order = [(home[i], i) for i in ids]
        out += talks
    return {c.name: c for c in out}, order


def _spread(questions: list[Question], seed: int = 3) -> list[Question]:
    """Mixed, so that a stopped stage still has all kinds."""
    rows = list(questions)
    random.Random(seed).shuffle(rows)
    return rows


def _worlds(corpora: dict[str, Corpus]) -> list[str]:
    """From small to large."""
    return sorted((n for n in corpora if n.startswith("world-")), key=lambda n: int(n.partition("-")[2]))


def plan(corpora: dict[str, Corpus], order: list[tuple[str, str]], first: int = 300) -> list[Stage]:
    """The most useful parts first. The three arms of a question stand side
    by side, so a stopped stage can be compared too."""

    def stage(name: str, rows: Iterable[tuple[str, str]], repeats: Iterable[int] = (0,)) -> Stage:
        rows = list(rows)
        return Stage(name, tuple(Job(c, arm, q, r) for r in repeats for c, q in rows for arm in ARMS))

    def own(name: str) -> Stage:
        return stage(name, ((name, q.id) for q in _spread(corpora[name].questions)))

    smallest, *middle, largest = _worlds(corpora)
    again = [(n, q.id) for n in (largest, "files") for q in _spread(corpora[n].questions)[:REPEATED]] + order[:REPEATED]
    stages = [
        own(largest), stage("locomo-first", order[:first]), own("notes"), own("files"), own(smallest),
        stage("repeats", again, range(1, REPEATS + 1)), *(own(n) for n in middle), stage("locomo-rest", order[first:]),
    ]
    return [s for s in stages if s.jobs]


# -- the smoke run -----------------------------------------------------------------------------


def smoke_stage(corpora: dict[str, Corpus], order: list[tuple[str, str]]) -> Stage:
    """20 questions: 14 on the smallest memory, 6 on one LoCoMo chat."""
    small = _worlds(corpora)[0]
    by_kind: dict[str, Question] = {}
    for q in _spread(corpora[small].questions):
        by_kind.setdefault(f"{q.kind}-{q.via}", q)
    chosen = list(by_kind.values())
    jobs = [Job(small, "engine", q.id) for q in chosen[:8]]
    jobs += [Job(small, arm, q.id) for arm in ("embed", "files") for q in chosen[:3]]
    if order:
        talk = order[0][0]
        jobs += [Job(talk, arm, q) for q in [q for c, q in order if c == talk][:2] for arm in ARMS]
    return Stage("smoke", tuple(jobs))


def smoke_problems(runner: Runner, stage: Stage) -> list[str]:
    """What must be right before the large part may start."""
    from .agent import judge

    rows = [runner.results.rows[j.key] for j in stage.jobs if j.key in runner.results.rows]
    out = []
    if len(rows) < len(stage.jobs):
        out.append(f"{len(stage.jobs) - len(rows)} questions have no answer")
    other = {r["model"] for r in rows if runner.client.model not in r["model"]}
    if other:
        out.append(f"another model answered: {sorted(other)}")
    for arm in ARMS:
        mine = [r for r in rows if r["arm"] == arm]
        if mine and not any(r["calls"] for r in mine):
            out.append(f"{arm}: the AI never used a tool")
        if any(c.get("bad") for r in mine for c in r["calls"]):
            out.append(f"{arm}: tool calls with broken arguments")
    small = _worlds(runner.corpora)[0]
    world = [r for r in rows if r["corpus"] == small and r["arm"] == "engine"]
    if sum(r["ok"] for r in world) < len(world) / 2:
        out.append(f"engine: only {sum(r['ok'] for r in world)} of {len(world)} right on the smallest memory")
    if not any(any(r["place"]) for r in world):
        out.append("engine: no right place was ever shown, so the measure is broken")
    runner.open(j.corpus for j in stage.jobs)
    for name in dict.fromkeys(j.corpus for j in stage.jobs):
        stats = runner.arms[name].built.stats
        if stats["failed_sources"]:
            out.append(f"{name}: {len(stats['failed_sources'])} sources were not filed")
        if len(stats["lost"]) > stats["told"] / 2:
            out.append(f"{name}: {len(stats['lost'])} of {stats['told']} told facts are not in the files")
    tokens = runner.client.stats["tokens_in"] + runner.client.stats["tokens_out"]
    price = runner.client.used / max(1, tokens) * 1_000
    runner.log(f"{price:.2f} energy for 1,000 tokens, {tokens} tokens in {runner.client.stats['calls']} calls")
    # After a restart nearly all comes from the cache: too little to judge.
    if tokens > ENOUGH_TOKENS and not 0.02 <= price <= 10:
        out.append(f"{price:.3f} energy for 1,000 tokens can not be right: {json.dumps(runner.client.billing[:1])}")
    # The judge must refuse the answer to another question.
    asked = [q for q in runner.corpora[small].questions if q.kind == "single"][:9]
    pairs = [(q, o) for q, o in zip(asked, [*asked[1:], *asked[:1]]) if q.answer != o.answer]
    good = sum(judge(runner.client, q, f"{q.answer}.") for q, _ in pairs)
    bad = sum(judge(runner.client, q, f"{o.answer}.") for q, o in pairs)
    runner.log(f"the judge took {good} of {len(pairs)} right and {bad} of {len(pairs)} wrong answers")
    if good < len(pairs) - 1 or bad > 1:
        out.append("the judge is not reliable")
    return out


def drive(
    runner: Runner, client: Any, embedder: Any, stages: list[Stage], smoke: Stage, *, only: Iterable[str] = (), smoke_only: bool = False,
) -> int:
    """First one tiny call, then 20 questions and their checks, then all."""
    from .report import write

    folder, log, state = runner.folder, runner.log, "ok"
    try:
        client.ask({"messages": [{"role": "user", "content": "Say OK."}], "max_tokens": 10}, salt=str(time.time()))
        log(f"the first answer was paid with energy: {json.dumps(client.billing[:1])}")
        spent = client.spent
        runner.ask(smoke)
        problems = smoke_problems(runner, smoke)
        for p in problems:
            log(f"SMOKE: {p}")
        if problems:
            state = "smoke"
        else:
            log(f"the smoke run is good: {len(smoke.jobs)} questions and their memories, {client.spent - spent:.0f} energy")
            left = 0
            for stage in [] if smoke_only else [s for s in stages if not only or s.name in only]:
                left += runner.ask(stage)
                write(folder)
            state = "failed calls" if left else "ok"
    except Stop as error:
        log(f"stopped: {error}")
        state = "stopped"
    finally:
        runner.close()
        client.close()
        embedder.close()
        usage = {
            "energy": client.spent, "embed_eur": embedder.spent, "stopped": client.stopped or embedder.stopped,
            "billing": client.billing, **client.stats,
        }
        (folder / "usage.json").write_text(json.dumps(usage, indent=1), encoding="utf-8")
        log(f"{state}: {len(runner.results.rows)} answers, {client.spent:.0f} energy, {embedder.spent:.3f} EUR for embeddings")
        log(f"report: {write(folder)}")
    return EXIT[state]


# -- the command ------------------------------------------------------------------------------------


def locomo_path() -> Path:
    file = SCRATCH / "locomo" / "locomo10.json"
    if not file.exists():
        file.parent.mkdir(parents=True, exist_ok=True)
        reply = httpx.get(LOCOMO_URL, headers={"User-Agent": _UA}, timeout=120, follow_redirects=True)
        reply.raise_for_status()
        file.write_bytes(reply.content)
    if hashlib.sha256(file.read_bytes()).hexdigest() != LOCOMO_SHA:
        raise SystemExit(f"{file} is not the known LoCoMo file")
    return file


def use_engine(folder: Path | None) -> str:
    """Take the runtime from ``folder``, before its first import. Returns a
    mark of its code."""
    if "chuk_agents_runtime" in sys.modules:
        raise SystemExit("the runtime is loaded already")
    if folder is not None:
        if not (folder / "chuk_agents_runtime" / "topic_service.py").exists():
            raise SystemExit(f"{folder} holds no chuk_agents_runtime")
        sys.path.insert(0, str(folder.resolve()))
    import chuk_agents_runtime.topic_store as store

    home = Path(store.__file__).resolve().parent
    if folder is not None and not home.is_relative_to(folder.resolve()):
        raise SystemExit(f"the runtime came from {home}, not from {folder}")
    code = hashlib.sha256()
    for file in sorted([*home.glob("topic_*.py"), *(home / "topic_memory").glob("*.py")]):
        code.update(file.read_bytes())
    return code.hexdigest()[:12]


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="python -m topic_memory.big", description="The large memory test: an AI in a loop.")
    p.add_argument("--key-file", type=Path, help="a file with the Melious key and nothing else; read once at the start")
    p.add_argument("--name", default="before", help="the name of the run: started again, it goes on where it stopped")
    p.add_argument("--engine", type=Path, help="a folder with another chuk_agents_runtime, for example a frozen copy")
    p.add_argument("--model", default=MODEL)
    p.add_argument("--max-energy", type=float, default=200_000, help="hard stop for all starts of this run together")
    p.add_argument("--max-embed-eur", type=float, default=1.0, help="hard stop for the embeddings of all runs together")
    p.add_argument("--places", type=int, default=8, help="model calls at once")
    p.add_argument("--only", action="append", default=[], help="only this stage; repeat for more")
    p.add_argument("--smoke-only", action="store_true", help="stop after the smoke run and its checks")
    p.add_argument("--embed-only", action="store_true", help="only fill the cache of vectors; needs no key")
    p.add_argument("--dry-run", action="store_true", help="show the stages; no calls")
    p.add_argument("--report", action="store_true", help="write the report of what is there; no calls")
    return p


def supervise(log: Log, restarts: int = RESTARTS, pause: float = 30.0) -> int | None:
    """Work in a child process, and start it again when it dies. The key
    stays in the memory of this process, because its file can be gone by
    then. Returns ``None`` in the child."""
    for n in range(restarts + 1):
        if n:
            log(f"start again ({n} of {restarts}) in {pause:.0f} s")
            time.sleep(pause)
        pid = os.fork()
        if pid == 0:
            return None
        code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
        if code in EXIT.values():
            return code
        log(f"the worker died with {code}")
    return 1


def embed_only(corpora: dict[str, Corpus], embedder: Any, log: Log) -> int:
    texts = [f.text for c in corpora.values() for f in c.base]
    texts += [query_text(q.q) for c in corpora.values() for q in c.questions]
    texts = list(dict.fromkeys(texts))
    try:
        for start in range(0, len(texts), 1024):
            embedder.vectors(texts[start : start + 1024])
            log(f"{min(start + 1024, len(texts))} of {len(texts)} texts have a vector, {embedder.spent:.4f} EUR")
    except (Stop, CallFailed) as error:
        log(f"stopped: {error}")
        return EXIT["stopped"]
    return 0


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    folder = SCRATCH / "runs" / args.name
    folder.mkdir(parents=True, exist_ok=True)
    # First of all: the file can be gone as soon as the caller goes on.
    key = Key.load(args.key_file) if args.key_file and not args.embed_only else None
    if key:
        print("the key is read", flush=True)
    if args.report:
        from .report import write

        print(write(folder))
        return 0
    corpora, order = load_corpora(SIZES, locomo_path())
    stages = plan(corpora, order)
    if args.dry_run:
        for s in stages:
            print(f"{s.name:14}{len(s.jobs):6}  {dict(Counter(j.arm for j in s.jobs))}")
        print(f"{sum(len(s.jobs) for s in stages)} in total")
        return 0

    log_file = (folder / "log.txt").open("a", encoding="utf-8")
    log_lock = threading.Lock()

    def log(text: str) -> None:
        with log_lock:
            line = f"{time.strftime('%H:%M:%S')} {text}"
            print(line, flush=True)
            log_file.write(line + "\n")
            log_file.flush()

    lock = (folder / "lock").open("w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        raise SystemExit(f"the run {args.name} works already") from None

    if not args.embed_only:
        if key is None:
            raise SystemExit("--key-file is needed")
        code = supervise(log)
        if code is not None:
            return code

    # After the fork: an open database must not be in two processes.
    from .embeds import Embedder, VectorCache

    ledger = Ledger(SCRATCH / "ledger.sqlite")
    vectors = VectorCache(SCRATCH / "vectors.sqlite")
    if key is None:
        use_engine(args.engine)
        return embed_only(corpora, Embedder(vectors, ledger, max_eur=args.max_embed_eur), log)
    meta = {"engine": use_engine(args.engine), "model": args.model, "name": args.name}
    meta_file = folder / "meta.json"
    if meta_file.exists() and (old := json.loads(meta_file.read_text(encoding="utf-8"))) != meta:
        raise SystemExit(f"the run {args.name} was made with {old}, not with {meta}: use another --name")
    meta_file.write_text(json.dumps(meta), encoding="utf-8")
    client = Melious(
        key, ledger, SafeCache(SCRATCH / "chat.sqlite"), run=args.name, model=args.model, max_energy=args.max_energy,
        places=args.places, log=log)
    embedder = Embedder(vectors, ledger, halt=client.halt, max_eur=args.max_embed_eur)
    runner = Runner(folder, client, embedder, corpora, meta=meta, log=log)
    return drive(runner, client, embedder, stages, smoke_stage(corpora, order), only=args.only, smoke_only=args.smoke_only)

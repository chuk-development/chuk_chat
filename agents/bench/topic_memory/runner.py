"""Run cases against one memory and collect graded items."""

from __future__ import annotations

import asyncio
import hashlib
import json
import shutil
import statistics
import time
from collections import Counter, defaultdict
from collections.abc import Callable, Sequence
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any, Protocol

from .cases import Case, Question
from .grade import Item, find_target, grade_answer, grade_store, label_of, lookup_rank, observe
from .llm import (
    Budget, BudgetExceeded, Embedder, Llm, Meter, MeteredEmbedder, MeteredLlm, TransportError, prompt,
)
from .memories import Hit, Memory
from .stats import summarize

KS = (1, 3, 8)
RECALL_LIMIT = 8

#: (metric, label, show it as the share of bad items)
METRICS = (
    ("lookup@1", "candidate recall@1", False),
    ("lookup@3", "candidate recall@3", False),
    ("lookup@8", "candidate recall@8", False),
    ("shown", "old fact shown to a model at write time", False),
    ("decision", "decision accuracy", False),
    ("decision_found", "decision accuracy, old fact was found", False),
    ("decision:replace", "- update", False),
    ("decision:same", "- restated fact", False),
    ("decision:conflict", "- conflict", False),
    ("decision:new", "- new fact", False),
    ("decision:detail", "- detail", False),
    ("decision:late", "- older source", False),
    ("decision:open", "- more than one right way", False),
    ("not_doubled", "duplicate rate", True),
    ("no_new_file", "restated fact made a new file", True),
    ("not_stale", "stale rate", True),
    ("kept", "lost-fact rate", True),
    ("history", "old fact is in History", False),
    ("stays_gone", "forgotten fact stays gone", False),
    ("user_place", "fact stays where the user put it", False),
    ("answer", "answer accuracy", False),
    ("answer:match", "- known answer", False),
    ("answer:unknown", "- must say unknown", False),
    ("answer:judge", "- free text (model judge)", False),
)


class Reader(Protocol):
    async def answer(self, case: Case, q: Question, hits: Sequence[Hit], today: str) -> tuple[str, str]: ...
    async def judge(self, q: Question, answer: str) -> bool: ...


class ModelReader:
    """Turns hits into an answer with a fixed model, and grades free text."""

    _ANSWER = {
        "type": "object", "additionalProperties": False, "required": ["status", "answer"],
        "properties": {"status": {"type": "string", "enum": ["answered", "unknown", "false_premise"]}, "answer": {"type": "string"}},
    }
    _VERDICT = {
        "type": "object", "additionalProperties": False, "required": ["reason", "correct"],
        "properties": {"reason": {"type": "string"}, "correct": {"type": "boolean"}},
    }

    def __init__(self, llm: Llm, judge: Llm) -> None:
        self._llm, self._judge = llm, judge

    async def answer(self, case: Case, q: Question, hits: Sequence[Hit], today: str) -> tuple[str, str]:
        lines = [{k: v for k, v in vars(h).items() if v} for h in hits]
        user = json.dumps({"question": q.q, "lines": lines}, ensure_ascii=False)
        out = await self._llm.complete_json(prompt("reader", date=today), user, self._ANSWER)
        return str(out.get("status", "")), str(out.get("answer", ""))

    async def judge(self, q: Question, answer: str) -> bool:
        reference = q.answer
        if q.grade == "match":
            wanted, _, other = q.match.partition("!")
            reference = (f"The right value has one word of each group in: {wanted.strip()} (| = or, & = and). A value with "
                         f"{other.strip()} is not the answer. It may only be named as past, ended or of somebody else.")
        user = json.dumps({"question": q.q, "reference": reference, "answer": answer}, ensure_ascii=False)
        return (await self._judge.complete_json(prompt("judge"), user, self._VERDICT)).get("correct") is True


@dataclass
class CaseResult:
    case_id: str
    category: str
    items: list[Item] = field(default_factory=list)
    observed: list[tuple[str, str]] = field(default_factory=list)  # (right, taken)
    tokens: list[int] = field(default_factory=list)
    seconds: list[float] = field(default_factory=list)
    requests: list[int] = field(default_factory=list)  # as the host would send them
    errors: list[str] = field(default_factory=list)
    status: str = "done"  # done | partial | budget | transport


MakeMemory = Callable[[Case, Path, Llm, Embedder], Memory]


async def run_case(case: Case, make: MakeMemory, folder: Path, llm: Llm, embedder: Embedder,
                   reader: Reader, budget: Budget, bulk: bool = False) -> CaseResult:
    result = CaseResult(case.id, case.category)
    meter = Meter()
    memory = make(case, folder, MeteredLlm(llm, meter), MeteredEmbedder(embedder, meter))
    try:
        await (_write_bulk if bulk else _write)(case, memory, meter, budget, result)
        result.items += grade_store(case, memory.snapshot())
        await _ask(case, memory, reader, budget, result)
    except BudgetExceeded:
        # The long scenario keeps its decisions so far. They were all graded
        # against the right state. A short case is dropped.
        result.status = "partial" if _long(case) and result.observed else "budget"
    except TransportError as error:
        result.status = "transport"
        result.errors.append(str(error))
    # An engine may hide a failed call and go on. Such a case says nothing
    # about the memory.
    if meter.failures and result.status == "done":
        result.status = "partial" if _long(case) else "transport"
    return result


class Store:
    """The finished cases of a run on the disk, so a stopped run goes on.
    ``stamp`` holds all that can change a result; an old line with another
    stamp is not used."""

    def __init__(self, path: Path, stamp: str) -> None:
        self.path, self._stamp = path, stamp
        self._done: dict[str, tuple[str, CaseResult]] = {}  # case id -> (hash of the case, result)
        for line in path.read_text(encoding="utf-8").splitlines() if path.exists() else []:
            try:
                data = json.loads(line)
            except ValueError:
                continue  # Stopped in the middle of a line.
            case_hash = data.pop("case_hash")
            if data.pop("stamp") == stamp:
                data["items"] = [Item(**i) for i in data["items"]]
                data["observed"] = [tuple(o) for o in data["observed"]]
                self._done[data["case_id"]] = case_hash, CaseResult(**data)

    @staticmethod
    def hash(case: Case) -> str:
        return hashlib.sha256(json.dumps(case.to_json(), sort_keys=True).encode()).hexdigest()[:24]

    def get(self, case: Case) -> CaseResult | None:
        case_hash, result = self._done.get(case.id, ("", None))
        return result if case_hash == self.hash(case) else None

    def add(self, case: Case, result: CaseResult) -> None:
        if result.status not in ("done", "partial"):
            return  # A failed call: the next start tries the case again.
        self.path.parent.mkdir(parents=True, exist_ok=True)
        data = {**asdict(result), "case_hash": self.hash(case), "stamp": self._stamp}
        with self.path.open("a", encoding="utf-8") as file:
            file.write(json.dumps(data, ensure_ascii=False) + "\n")


def _long(case: Case) -> bool:
    """One failed call must not throw away a run over 300 sources."""
    return case.category in ("long_scenario", "pages")


def _check(budget: Budget) -> None:
    """The engine may swallow the exception of the budget. This does not."""
    if budget.tripped:
        raise BudgetExceeded("limit reached")


async def _write(case: Case, memory: Memory, meter: Meter, budget: Budget, result: CaseResult) -> None:
    by_source: dict[int, list[int]] = defaultdict(list)
    for index, d in enumerate(case.decisions):
        by_source[d.source].append(index)
    for number, src in enumerate(case.sources, 1):
        before = memory.snapshot()
        due = by_source[number]
        ranks: dict[int, int | None] = {}
        targets = {}
        for index in due:
            d = case.decisions[index]
            targets[index] = find_target(case, d.target, before)
            if targets[index]:
                try:
                    hits = await memory.recall(d.probe, max(KS), False)
                except TransportError:
                    if not _long(case):
                        raise
                    continue
                _check(budget)
                ranks[index] = lookup_rank(case, d, hits)
        tokens, requests, meter.prompts = meter.tokens, meter.calls + meter.embeds, []
        start = time.perf_counter()
        try:
            if src.op == "ingest":
                await memory.ingest(src)
            else:
                found = find_target(case, src.target, before)
                if src.target and not found:
                    result.errors.append(f"{src.id}: the line to {src.op} was not stored")
                await memory.user_action(src, found[0] if found else None)
        except BudgetExceeded:
            raise
        except TransportError as error:
            if not _long(case):
                raise
            result.errors.append(f"{src.id}: {error}")
        except Exception as error:  # noqa: BLE001 - a crash of the memory is a result
            result.errors.append(f"{src.id}: {type(error).__name__}: {error}")
        _check(budget)
        if src.op == "ingest":
            result.seconds.append(time.perf_counter() - start)
            result.tokens.append(meter.tokens - tokens)
            result.requests.append(meter.calls + meter.embeds - requests)
        after = memory.snapshot()
        for index in due:
            d, key = case.decisions[index], f"{case.id}:{index}"
            taken = observe(case, d, before, after)
            label = label_of(d)
            ok = taken in d.accept
            result.observed.append((label, taken))
            result.items += [Item("decision", key, ok, taken), Item(f"decision:{label}", key, ok, taken)]
            if index in ranks:
                rank = ranks[index]
                result.items += [Item(f"lookup@{k}", key, rank is not None and rank <= k) for k in KS]
                if rank is not None:
                    result.items.append(Item("decision_found", key, ok, taken))
                if meter.prompts:
                    shown = "\n".join(meter.prompts)
                    seen = any(x.text in shown or json.dumps(x.text)[1:-1] in shown for x in targets[index])
                    result.items.append(Item("shown", key, seen))
            if d.accept == ["same"] and len(due) == 1:
                grown = {x.path for x in after} - {x.path for x in before}
                result.items.append(Item("no_new_file", key, not grown, ", ".join(sorted(grown))))


async def _write_bulk(case: Case, memory: Any, meter: Meter, budget: Budget, result: CaseResult) -> None:
    """Sources go in together, up to the next user action. No decision can be
    graded one by one; the files at the end and the answers can."""
    waiting: list[Any] = []

    async def flush() -> None:
        if not waiting:
            return
        tokens, requests, start = meter.tokens, meter.calls + meter.embeds, time.perf_counter()
        await memory.ingest_many(list(waiting))
        _check(budget)
        n = len(waiting)
        result.seconds += [(time.perf_counter() - start) / n] * n
        result.tokens += [(meter.tokens - tokens) / n] * n  # type: ignore[list-item]
        result.requests += [(meter.calls + meter.embeds - requests) / n] * n  # type: ignore[list-item]
        waiting.clear()

    for src in case.sources:
        if src.op == "ingest":
            waiting.append(src)
            continue
        await flush()
        found = find_target(case, src.target, memory.snapshot())
        if src.target and not found:
            result.errors.append(f"{src.id}: the line to {src.op} was not stored")
        await memory.user_action(src, found[0] if found else None)
    await flush()


async def _ask(case: Case, memory: Memory, reader: Reader, budget: Budget, result: CaseResult) -> None:
    today = max(s.at for s in case.sources)[:10]
    for number, q in enumerate(case.questions):
        try:
            hits = await memory.recall(q.q, RECALL_LIMIT, q.past)
            _check(budget)
            status, answer = await reader.answer(case, q, hits, today)
            ok = grade_answer(q, status, answer)
            if ok is None:
                ok = await reader.judge(q, answer)
        except TransportError as error:
            if not _long(case):
                raise
            result.errors.append(f"question {number}: {error}")
            continue
        key = f"{case.id}:{number}"
        detail = f"{q.q} -> [{status}] {answer}"
        result.items += [Item("answer", key, ok, detail), Item(f"answer:{q.grade}", key, ok, detail)]


async def run(cases: Sequence[Case], make: MakeMemory, llm: Llm, embedder: Embedder, reader: Reader,
              budget: Budget, work: Path, *, jobs: int = 4, keep: bool = False, bulk: bool = False, store: Store | None = None,
              progress: Callable[[CaseResult], None] | None = None) -> list[CaseResult]:
    gate = asyncio.Semaphore(jobs)

    async def one(case: Case) -> CaseResult:
        async with gate:
            known = store.get(case) if store else None
            if known:
                if progress:
                    progress(known)
                return known
            if budget.tripped:
                return CaseResult(case.id, case.category, status="budget")
            folder = work / case.id
            try:
                result = await run_case(case, make, folder, llm, embedder, reader, budget, bulk)
            finally:
                if not keep:
                    shutil.rmtree(folder, ignore_errors=True)
            if store:
                store.add(case, result)
            if progress:
                progress(result)
            return result

    return list(await asyncio.gather(*(one(c) for c in cases)))


def pick(cases: Sequence[Case], categories: Sequence[str] = (), limit: int = 0) -> list[Case]:
    """Filter, then take ``limit`` cases evenly over the categories."""
    chosen = [c for c in cases if not categories or c.category in categories]
    if not limit or limit >= len(chosen):
        return chosen
    groups: dict[str, list[Case]] = defaultdict(list)
    for c in chosen:
        groups[c.category].append(c)
    out: list[Case] = []
    while len(out) < limit:
        for group in groups.values():
            if group and len(out) < limit:
                out.append(group.pop(0))
    return out


def report(results: Sequence[CaseResult], meta: dict[str, Any], *, show_cases: bool) -> dict[str, Any]:
    scored = [r for r in results if r.status in ("done", "partial")]
    items = [(r.category, i) for r in scored for i in r.items]
    per_metric: dict[str, dict[str, bool]] = defaultdict(dict)
    for _, i in items:
        per_metric[i.metric][i.key] = i.ok
    by_category: dict[str, dict] = {}
    for category in dict.fromkeys(r.category for r in scored):
        by_category[category] = {"cases": sum(r.category == category for r in scored)}
        for metric in ("lookup@8", "decision", "not_doubled", "not_stale", "kept", "answer"):
            rows = [(i.key, i.ok) for c, i in items if c == category and i.metric == metric]
            if rows:
                by_category[category][metric] = summarize(rows)
    tokens = [t for r in scored for t in r.tokens]
    seconds = [s for r in scored for s in r.seconds]
    out: dict[str, Any] = {
        "meta": meta,
        "status": dict(Counter(r.status for r in results)),
        "metrics": {m: summarize(rows.items()) for m, rows in per_metric.items()},
        "by_category": by_category,
        "decisions": {right: dict(Counter(t for r, t in (o for x in scored for o in x.observed) if r == right))
                      for right in dict.fromkeys(r for x in scored for r, _ in x.observed)},
        "per_source": {
            "sources": len(tokens),
            "requests_mean": statistics.fmean(n for r in scored for n in r.requests) if tokens else 0,
            "tokens_mean": statistics.fmean(tokens) if tokens else 0,
            "seconds_mean": statistics.fmean(seconds) if seconds else 0,
            "seconds_median": statistics.median(seconds) if seconds else 0,
        },
        "errors": sum(len(r.errors) for r in results),
        "items": per_metric,
    }
    if show_cases:
        out["failures"] = [
            {"case": r.case_id, "metric": i.metric, "key": i.key, "detail": i.detail}
            for r in scored for i in r.items if not i.ok and i.metric in (
                "decision", "not_doubled", "not_stale", "kept", "history", "stays_gone", "user_place", "answer")
        ]
        out["error_list"] = [e for r in results for e in r.errors]
    return out

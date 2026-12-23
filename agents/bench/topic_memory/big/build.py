"""Fill a memory: the files directly, the told facts through the real ingest.

The files are written in the format of ``TOPIC_MEMORY.md``. Then the engine
reads them itself (``sync_files``), as it does after a lost index. So nothing
here knows the tables of the index. What this path can not restore are the
entity and the attribute of a fact: the write path finds the old fact by
vector and words alone."""

from __future__ import annotations

import io
import json
import sqlite3
import time
import zipfile
from collections import defaultdict
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ..match import matches, normalize
from ..memories import Line, parse_topic
from .data import Corpus, Gold, Spoken, read_lines, write_lines
from .melious import PlanLlm, Stop

LONG = 6 * 3600.0
#: Runs over sources that stay pending, before they count as not stored.
ROUNDS = 4
OUTAGES, OUTAGE_SECONDS = 120, 60.0
POLL_SECONDS = 1.0


def plain(text: str) -> str:
    """The words of a text, for "does this stand in there?"."""
    return normalize(text).replace(".", " ").replace(":", " ").replace("/", " ").replace("-", " ")


@dataclass
class Built:
    """A filled memory on the disk."""

    corpus: Corpus
    folder: Path
    service: Any
    stats: dict[str, Any]
    lines: list[Line] = field(default_factory=list)
    #: (fact id, source, quote)
    evidence: list[tuple[str, str, str]] = field(default_factory=list)
    #: What an add-only memory holds: the same facts and the same claims.
    added: list[Line] = field(default_factory=list)
    added_quotes: list[tuple[str, str]] = field(default_factory=list)

    @property
    def workspace(self) -> Path:
        return self.folder / "agents" / self.corpus.name

    @property
    def topics(self) -> Path:
        return self.workspace / "memory" / "topics"


def topic_files(corpus: Corpus) -> dict[str, str]:
    by_path: dict[str, list] = defaultdict(list)
    for f in corpus.base:
        by_path[f.path].append(f)
    out = {}
    for path, facts in by_path.items():
        title, summary = corpus.titles[path]
        source = "note-" + path.removesuffix(".md").replace("/", "-")
        text = f"# {title}\n\n> {summary}\n\n"
        text += "".join(f"- {f.text} <!-- f:{f.id} {f.date} s:{source} -->\n" for f in facts if not f.past)
        old = [f for f in facts if f.past]
        if old:
            text += "\n## History\n\n"
            text += "".join(f"- {f.text} <!-- f:{f.id} {f.date} s:{source} until:{f.until} by:{f.by} -->\n" for f in old)
        out[path] = text
    return out


def zip_bytes(files: dict[str, str]) -> bytes:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, text in files.items():
            member = zipfile.ZipInfo(name, (2026, 11, 1, 9, 0, 0))
            member.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(member, text)
    return out.getvalue()


def open_service(folder: Path, llm: Any, embedder: Any) -> Any:
    from chuk_agents_runtime.topic_memory import TopicMemory
    from chuk_agents_runtime.topic_service import TopicMemoryService

    return TopicMemoryService(
        folder / "home", lambda: True, factory=lambda work, db: TopicMemory(work, db, llm=llm, embedder=embedder),
        old_service=lambda: None, connectors=lambda: None, logger_fn=lambda _text: None, retry_seconds=5.0,
    )


def build(
    corpus: Corpus, folder: Path, client: Any, embedder: Any, *, upkeep: bool = False, log: Callable[[str], None] = print,
) -> Built:
    """Go on where an earlier start stopped. The ready memory is read back
    from the disk, so a second start costs nothing."""
    folder.mkdir(parents=True, exist_ok=True)
    claims, done = folder / "claims.jsonl", folder / "done.json"
    llm = PlanLlm(client, claims)
    service = open_service(folder, llm, embedder)
    built = Built(corpus, folder, service, {})
    built.workspace.mkdir(parents=True, exist_ok=True)
    try:
        if done.exists():
            built.stats = json.loads(done.read_text(encoding="utf-8"))
        else:
            _fill(built, embedder, client, log)
            stats = {"failed_sources": []}
            start = time.monotonic()
            _ingest(built, client, stats, log)
            if upkeep:
                result = service.call(built.workspace, lambda m: m.upkeep(), timeout=LONG)
                _check(client, embedder)
                stats["upkeep"] = {k: getattr(result, k) for k in ("pairs_checked", "merged", "replaced", "conflicts", "topics_split", "topics_merged")}
            stats |= {"ingest_seconds": round(time.monotonic() - start, 1), "sources": len(corpus.sources), **llm.meter}
            built.stats = stats
        _read(built, claims)
        if not done.exists():
            built.stats |= {"facts": len(built.lines), "topics": len({x.path for x in built.lines}), "added": len(built.added), **_old_metrics(built)}
            done.write_text(json.dumps(built.stats, ensure_ascii=False, indent=1), encoding="utf-8")
            log(f"{corpus.name}: {built.stats['facts']} facts in {built.stats['topics']} topics")
    except BaseException:
        service.stop()
        raise
    return built


def _check(client: Any, embedder: Any) -> None:
    """The engine swallows the end of a run and waits. This does not."""
    why = getattr(client, "stopped", "") or getattr(embedder, "stopped", "")
    if why:
        raise Stop(why)


def _fill(built: Built, embedder: Any, client: Any, log: Callable[[str], None]) -> None:
    mark = built.folder / "filled"
    if mark.exists() or not built.corpus.base:
        return
    texts = [f.text for f in built.corpus.base]
    for start in range(0, len(texts), 1024):  # Into the cache, with a sign of life.
        embedder.vectors(texts[start : start + 1024])
        if start and start % 5120 == 0:
            log(f"{built.corpus.name}: {start} of {len(texts)} facts embedded")
    for path, text in topic_files(built.corpus).items():
        file = built.topics / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")
    count = built.service.call(built.workspace, lambda m: m.sync_files(), timeout=LONG)
    _check(client, embedder)
    if count < len(texts):
        raise RuntimeError(f"{built.corpus.name}: the engine read {count} of {len(texts)} facts")
    mark.write_text(str(count), encoding="utf-8")


def _source(s: Spoken) -> Any:
    from chuk_agents_runtime.topic_memory import Source

    return Source(s.kind, s.id, s.text, s.at, s.title)


def _ingest(built: Built, client: Any, stats: dict[str, Any], log: Callable[[str], None]) -> None:
    service, work, corpus = built.service, built.workspace, built.corpus

    def call(job: Callable[[Any], Any]) -> Any:
        out = service.call(work, job, timeout=LONG)
        _check(client, client)
        return out

    if corpus.bulk:
        call(lambda m: m.ingest_many([_source(s) for s in corpus.sources]))
    else:
        for n, s in enumerate(corpus.sources, 1):
            call(lambda m, s=s: m.ingest(_source(s)))
            if n % 10 == 0:
                log(f"{corpus.name}: {n} of {len(corpus.sources)} sources")
    if corpus.files:
        file = work / "import.zip"
        if not file.exists():
            file.write_bytes(zip_bytes(corpus.files))
        # The record of the service knows a run that an earlier start began.
        if service.files_status(work)["state"] == "none":
            answer = service.ingest_files(work, ["import.zip"])
            if not answer.get("ok"):
                raise RuntimeError(f"the ZIP was not taken: {answer.get('error')}")
        else:
            service.start()
        shown = -1
        while (status := service.files_status(work))["state"] != "done":
            _check(client, client)
            ready = status.get("documents", {}).get("done", 0)
            if ready != shown:
                shown = ready
                log(f"{corpus.name}: {ready} of {status['documents']['total']} files filed")
            time.sleep(POLL_SECONDS)
        stats["files"] = {k: status[k] for k in ("documents", "facts", "files_read", "files_skipped")}
    rounds = outages = 0
    while rounds < ROUNDS and call(lambda m: m.pending_sources()):
        call(lambda m: m.retry_pending())
        result = call(lambda m: m.ingest_many([]))
        if result.route_down and outages < OUTAGES:
            outages += 1  # The line is away: that is no try of the source.
            log(f"{corpus.name}: a service does not answer; again in a minute")
            time.sleep(OUTAGE_SECONDS)
        else:
            rounds += 1
    stats["failed_sources"] = [s.id for s in call(lambda m: m.sources()) if not s.filed]


def _read(built: Built, claims: Path) -> None:
    for file in sorted(built.topics.rglob("*.md")):
        if file.name != "INDEX.md":
            built.lines += parse_topic(file.relative_to(built.topics).as_posix(), file.read_text(encoding="utf-8"))
    built.evidence = _evidence(built.folder)
    built.added = [Line(f.id, f.text, "", date=f.date) for f in built.corpus.base]
    known: set[tuple[str, str]] = set()
    for n, row in enumerate(read_lines(claims)):
        key = (plain(row["text"]), row["event_date"])
        if key not in known:
            known.add(key)
            built.added.append(Line(f"A{n:06d}", row["text"], "", date=row["event_date"]))
            built.added_quotes.append((f"A{n:06d}", row["quote"]))


def _evidence(folder: Path) -> list[tuple[str, str, str]]:
    """The words of the sources that prove a fact. Only read for the grades."""
    out: list[tuple[str, str, str]] = []
    for file in (folder / "home" / "topic_memory").glob("*.db"):
        db = sqlite3.connect(f"file:{file}?mode=ro", uri=True)
        try:
            out += db.execute("SELECT fact, ref, quote FROM evidence WHERE quote != ''").fetchall()
        except sqlite3.Error:
            pass  # Another engine keeps this elsewhere: LoCoMo then has no proof.
        finally:
            db.close()
    return out


# -- where a needed fact stands ----------------------------------------------------------------


class Finder:
    """From something needed to the lines of a store that hold it."""

    def __init__(self, built: Built, *, added: bool = False) -> None:
        self.rows = built.added if added else built.lines
        self._by_id = {x.id: x for x in self.rows}
        filled = {f.id: f.text for f in built.corpus.base}
        # A line that the ingest wrote or changed; the filled ones have an id.
        self._new = [x for x in self.rows if filled.get(x.id) != x.text]
        self._quotes: list[tuple[str, str]] = (
            [(i, plain(q)) for i, q in built.added_quotes] if added else [(f, plain(q)) for f, _, q in built.evidence]
        )

    def lines(self, gold: Gold) -> list[Line]:
        if gold.id:
            row = self._by_id.get(gold.id)
            return [row] if row else []
        if gold.match:
            found = [x for x in self._new if matches(gold.match, x.text)]
            if found:
                return found
            # The engine may name the thing in another way. A value that
            # stands in one or two lines only is still a proof.
            value = gold.match.rpartition("&")[2].strip()
            rare = [x for x in self._new if matches(value, x.text)]
            return rare if len(rare) <= 2 else []
        said = plain(gold.turn)
        ids = {i for i, quote in self._quotes if quote and (quote in said or said in quote)}
        return [self._by_id[i] for i in ids if i in self._by_id]


def _old_metrics(built: Built) -> dict[str, Any]:
    """The side view: what the ingest lost, left stale or wrote twice."""
    finder = Finder(built)
    here = {x.id: x for x in built.lines}
    lost, stale, twice, total, changes = [], [], [], 0, 0
    seen: set[str] = set()
    for q in built.corpus.questions:
        if q.via != "ingest" or not q.gold or q.gold[0].turn or q.kind not in ("single", "now", "when", "collect", "two_hops", "file_en"):
            continue
        for g in q.gold:
            if not g.match or g.match in seen:
                continue
            seen.add(g.match)
            total += 1
            found = finder.lines(g)
            if not found:
                lost.append(g.text)
            elif sum(x.current for x in found) > 1:
                twice.append([x.text for x in found if x.current][:3])
        if q.kind == "now" and "!" in q.match:
            changes += 1
            thing = q.gold[0].match.rpartition("&")[0].strip()
            old = q.match.partition("!")[2].strip()
            before = [x for x in here.values() if x.current and matches(f"{thing} & {old}", x.text)]
            if before:
                stale.append(before[0].text)
    return {"told": total, "changes": changes, "lost": lost, "stale": stale, "twice": twice}


def save_corpus(corpus: Corpus, folder: Path) -> None:
    write_lines(folder / "questions.jsonl", corpus.questions)

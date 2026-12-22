"""Filing claims: look, decide, write.

The lookup and the model run without the lock. Then, under the lock, the
lookup runs again when the index changed. Only when it finds the same
candidates does the decision count. So two writers never file one fact twice,
and an edit in the app does not wait for a model."""

from __future__ import annotations

import json
from collections.abc import Sequence
from dataclasses import asdict, dataclass
from datetime import date

from .decide import Asked, TopicChoice, Verdict, decide, fallback_topic
from .index import Index, pack, unpack
from .sources import Stored
from .store import Edit, Extra, Store
from .sync import sync
from .text import content_words, new_id, norm, overlap
from .types import USER, Claim, Decision, Embedder, Llm, Row

#: Claims in one model call, and stored facts per claim.
BATCH = 16
CANDIDATES = 6
#: Below this cosine a vector hit is not even shown to the model.
MIN_CANDIDATE = 0.30
#: Two claims of one batch are shown to each other from here.
MIN_SIBLING = 0.50
NEAR_TOPICS = 10
#: Texts in one embedding request.
EMBED_BATCH = 128
#: A contradiction with a statement that is this much newer is no conflict.
LONG_BEFORE_DAYS = 30
MAX_FOLDERS = 60


def fuse(*rankings: Sequence[str], k: int = 60) -> list[str]:
    """Reciprocal rank fusion."""
    scores: dict[str, float] = {}
    for ranking in rankings:
        for place, item in enumerate(ranking):
            scores[item] = scores.get(item, 0.0) + 1.0 / (k + place + 1)
    return sorted(scores, key=lambda i: -scores[i])


class Embeddings:
    """The embedder with packed vectors, and the facts that still need one."""

    def __init__(self, embedder: Embedder, index: Index) -> None:
        self._embedder = embedder
        self._index = index

    async def texts(self, texts: list[str]) -> list[bytes]:
        out: list[bytes] = []
        for start in range(0, len(texts), EMBED_BATCH):
            part = texts[start : start + EMBED_BATCH]
            vectors = await self._embedder.embed(part)
            if len(vectors) != len(part):
                raise RuntimeError("the embedder returned the wrong number of vectors")
            out += [pack(v) for v in vectors]
        if out:
            name = getattr(self._embedder, "name", type(self._embedder).__name__)
            self._index.use_embedder(f"{name}@{len(out[0]) // 2}")
        return out

    async def query(self, text: str) -> bytes:
        special = getattr(self._embedder, "embed_query", None)
        if special is None:
            return (await self.texts([text]))[0]
        return pack(await special(text))

    async def fill(self, texts: Sequence[str] = ()) -> list[bytes]:
        """Embed what has no vector yet: user edits, new topics, a new index.
        The vectors of ``texts`` come with the same request."""
        out: list[bytes] | None = None if texts else []
        while True:
            rows = self._index.without_vector(EMBED_BATCH)
            topics = self._index.all(
                "SELECT path, title, summary FROM topics WHERE vec IS NULL LIMIT ?", (EMBED_BATCH,)
            )
            if out is not None and not rows and not topics:
                return out
            wanted = [] if out is not None else list(texts)
            vectors = await self.texts([*wanted, *(t for _, t in rows), *(f"{t}. {s} ({p})" for p, t, s in topics)])
            if out is None:
                out = vectors[: len(wanted)]
            rest = iter(vectors[len(wanted) :])
            for fact_id, text in rows:
                self._index.set_vector(fact_id, text, next(rest))
            for path, title, summary in topics:
                self._index.run(
                    "UPDATE topics SET vec=? WHERE path=? AND title=? AND summary=?",
                    (next(rest), path, title, summary),
                )


@dataclass(frozen=True)
class Waiting:
    """One extracted claim that is not filed yet."""

    stored: Stored
    n: int
    claim: Claim


class Filing:
    def __init__(self, store: Store, llm: Llm, embeddings: Embeddings) -> None:
        self.store = store
        self.index = store.index
        self.llm = llm
        self.embeddings = embeddings

    async def file(self, waiting: Sequence[Waiting]) -> list[tuple[Stored, Decision]]:
        """File claims in their order. They can come from several sources: a
        claim sees the claims before it, so one request can hold them all."""
        out: list[tuple[Stored, Decision]] = []
        for start in range(0, len(waiting), BATCH):
            out += await self._batch(waiting[start : start + BATCH])
        return out

    async def _batch(self, claims: Sequence[Waiting]) -> list[tuple[Stored, Decision]]:
        vectors = await self.embeddings.fill([w.claim.text for w in claims])
        ids = [new_id() for _ in claims]
        for attempt in range(3):
            if attempt == 2:  # Others write all the time: now they wait.
                async with self.store.lock.hold():
                    sync(self.store)
                    asked = self.look(ids, claims, vectors)
                    verdicts = await self._decide(asked, vectors)
                    return self._write(claims, asked, verdicts, vectors)
            rev = self.index.rev
            asked = self.look(ids, claims, vectors)
            verdicts = await self._decide(asked, vectors)
            async with self.store.lock.hold():
                sync(self.store)
                if self.index.rev == rev or self.look(ids, claims, vectors) == asked:
                    return self._write(claims, asked, verdicts, vectors)
        raise AssertionError("unreachable")

    # -- look ------------------------------------------------------------------

    def look(self, ids: list[str], claims: Sequence[Waiting], vectors: list[bytes]) -> list[Asked]:
        out: list[Asked] = []
        for i, claim in enumerate(w.claim for w in claims):
            rows = self.candidates(claim.text, claim.entity, claim.attribute, vectors[i])
            siblings = [
                self._new_row(claims[j].stored, ids[j], claims[j].claim, fallback_topic(claims[j].claim))
                for j in range(i)
                if norm(claims[j].claim.text) == norm(claim.text)
                or float(unpack(vectors[j]) @ unpack(vectors[i])) >= MIN_SIBLING
                or (norm(claims[j].claim.entity), norm(claims[j].claim.attribute))
                == (norm(claim.entity), norm(claim.attribute))
            ]
            out.append(Asked(ids[i], claim, (*rows, *siblings)))
        return out

    def candidates(self, text: str, entity: str, attribute: str, vec: bytes, limit: int = CANDIDATES) -> list[Row]:
        """The stored facts that could be about the same thing. History counts:
        an old chat can repeat what is no longer true."""
        near = [i for i, score in self.index.nearest(vec, limit * 3, history=True) if score >= MIN_CANDIDATE]
        words = self.index.words(f"{text} {entity}", limit * 3, history=True)
        about = self.index.about(entity, attribute, limit, history=True)
        found = fuse(near, words, about)[:limit]
        # The nearest one and a same attribute never lose their place.
        must = [*near[:2], *about[:2]]
        found = list(dict.fromkeys([*must, *found]))[: limit + 2]
        return [r for r in (self.index.get(i) for i in found) if r]

    async def _decide(self, asked: list[Asked], vectors: list[bytes]) -> dict[str, Verdict]:
        out: dict[str, Verdict] = {}
        open_: list[Asked] = []
        for item in asked:
            twin = next((r for r in item.candidates if not r.history and norm(r.text) == norm(item.claim.text)), None)
            if twin:
                out[item.id] = Verdict("same", twin.id)
            else:
                open_.append(item)
        if open_:
            out |= await decide(self.llm, open_, self._topics(open_, vectors))
        return out

    def _topics(self, asked: list[Asked], vectors: list[bytes]) -> TopicChoice:
        rows = self.index.all("SELECT path, title, summary, vec FROM topics")
        texts = {p: f"{t}. {s}".strip() for p, t, s, _ in rows}
        near: dict[str, None] = {}
        for item in asked:
            hint = fallback_topic(item.claim)
            for path in [hint, *(r.path for r in item.candidates)]:
                if path in texts:
                    near[path] = None
        size = len(vectors[0])
        known = [(p, v) for p, _, _, v in rows if v and len(v) == size]
        if known:
            import numpy as np

            matrix = np.stack([unpack(v) for _, v in known])
            for vec in vectors:
                scores = matrix @ unpack(vec)
                for i in np.argsort(-scores)[: max(2, NEAR_TOPICS // len(vectors) + 1)]:
                    near[known[int(i)][0]] = None
        folders = list(dict.fromkeys(p.rpartition("/")[0] for p in texts))[:MAX_FOLDERS]
        return TopicChoice({p: texts[p] for p in near}, folders)

    # -- write -------------------------------------------------------------------

    def _new_row(self, stored: Stored, fact_id: str, claim: Claim, path: str) -> Row:
        return Row(
            id=fact_id, path=path, text=claim.text, date=claim.event_date or stored.day, source=stored.ref,
            entity=claim.entity, attribute=claim.attribute, at=stored.at,
        )

    def _write(
        self, claims: Sequence[Waiting], asked: list[Asked], verdicts: dict[str, Verdict], vectors: list[bytes],
    ) -> list[tuple[Stored, Decision]]:
        """Locked."""
        out: list[tuple[Stored, Decision]] = []
        real: dict[str, str] = {}  # a claim that was filed as another fact
        for one, item, vec in zip(claims, asked, vectors, strict=True):
            stored, n = one.stored, one.n
            state = self.index.one(
                "SELECT done FROM claims WHERE ref=? AND hash=? AND n=?", (*stored.key, n)
            )
            if state is None or state[0]:
                continue  # Another run has filed it.
            verdict = verdicts[item.id]
            target = self.index.get(real.get(verdict.fact_id, verdict.fact_id)) if verdict.fact_id else None
            key = (*stored.key, n)
            action, fact_id = self.apply(stored, item, verdict, target, vec, key)
            real[item.id] = fact_id
            out.append((stored, Decision(
                one.claim, action, verdict.answer, fact_id, target.id if target else "",
                tuple(r.id for r in item.candidates),
            )))
        return out

    def apply(
        self, stored: Stored, item: Asked, verdict: Verdict, target: Row | None, vec: bytes,
        key: tuple[str, str, int],
    ) -> tuple[str, str]:
        """Do what the verdict says, as far as the rules allow. Returns the
        action and the id of the fact that now holds the claim."""
        claim, word = item.claim, verdict.decision
        proof = [(item.id, stored.ref, claim.quote, claim.event_date)]
        row = self._new_row(stored, item.id, claim, "")
        if target is None:
            word = "new"
        elif target.history and word != "new":
            if word == "same" and row.date <= (target.until or _day(target)):
                return self._same(target, stored, claim, key)
            # It is about something that was replaced: look at what is true now.
            now_true = self.successor(target)
            if now_true is None:
                word, target = "new", None
            elif norm(now_true.text) == norm(row.text):
                return self._same(now_true, stored, claim, key)
            elif now_true.source == stored.ref:
                # "Got a new phone. The old one is in the drawer": the first
                # claim has replaced the old fact, the second speaks of that one.
                word, target = "new", None
            else:
                word, target = "replace", now_true
        if word == "same" and target:
            return self._same(target, stored, claim, key)

        if word == "conflict" and target and target.source != USER and self._long_before(row, target):
            word = "replace"  # What was said long ago is what was true then.
        if word == "replace" and target and self._older(row, target):
            old = row.but(path=target.path, history=True, until=_day(target), by=target.id)
            self.store.commit("late", stored.ref, [Edit(None, old)], Extra(evidence=proof, claim=key), {row.id: vec})
            return "late", row.id
        if word == "replace" and target and (target.source == USER or not self._newer(row, target)):
            # An automatic write never removes a line of the user, and a text
            # of unknown age never removes a fact that has a date.
            word = "conflict"

        if word == "detail" and target and self._grown(row, target):
            # The claim says all of the old line and more: one line, not two.
            grown = target.but(text=row.text, date=row.date, source=stored.ref, at=row.at)
            proof = [(target.id, stored.ref, claim.quote, claim.event_date)]
            self.store.commit("detail", stored.ref, [Edit(target, grown)], Extra(evidence=proof, claim=key), {target.id: vec})
            return "detail", target.id

        if word == "new" or target is None:
            path, head = self._place(claim, verdict)
        else:
            path, head = target.path, {}
        row = row.but(path=path)
        edits = [Edit(None, row, below=target.id if target else "")]
        if word == "replace" and target:
            edits.insert(0, Edit(target, target.but(history=True, until=_day(row), by=row.id, conflict="")))
            edits += self.store.unlink(target.id)
        elif word == "conflict" and target:
            edits = [Edit(None, row.but(conflict=target.id), below=target.id),
                     Edit(target, target.but(conflict=row.id))]
        touched = {e.after.id for e in edits if e.after}
        for other_id in verdict.outdated:
            other = self.index.get(other_id)
            # A claim never ends another claim of its own source: "back in the
            # old team, the new one was closed" says both.
            if other is None or other.history or other.id in touched or other.source == stored.ref or not self._newer(row, other):
                continue
            if other.source == USER:
                edits.append(Edit(other, other.but(conflict=row.id)))
            else:
                edits.append(Edit(other, other.but(history=True, until=_day(row), by=row.id, conflict="")))
            touched.add(other.id)
        self.store.commit(word, stored.ref, edits, Extra(topics=head, evidence=proof, claim=key), {row.id: vec})
        return word, row.id

    def _grown(self, row: Row, target: Row) -> bool:
        """Every word that tells something in ``target`` is also in ``row``,
        and the line may be changed: it is not the user's and not newer."""
        words = content_words(target.text)
        return (
            bool(words) and overlap(words, row.text) == 1.0 and target.source != USER and not target.conflict
            and self._newer(row, target)
        )

    def _long_before(self, row: Row, target: Row) -> bool:
        last = self._last_said(target)
        if not row.date or not last.date:
            return False
        return (date.fromisoformat(last.date) - date.fromisoformat(row.date)).days >= LONG_BEFORE_DAYS

    def _older(self, row: Row, than: Row) -> bool:
        return is_older(row, self._last_said(than))

    def _newer(self, row: Row, than: Row) -> bool:
        """Or as new. False when the order is not known."""
        than = self._last_said(than)
        return order_known(row, than) and not is_older(row, than)

    def _last_said(self, than: Row) -> Row:
        """A fact that was said again later is as new as the last time."""
        last = self.index.one("SELECT max(day) FROM evidence WHERE fact=?", (than.id,))
        if last and last[0] and last[0] > than.date:
            than = than.but(date=last[0], at="")
        return than

    def _same(self, target: Row, stored: Stored, claim: Claim, key: tuple[str, str, int]) -> tuple[str, str]:
        with self.index.write():
            self.store.add_evidence(target.id, stored.ref, claim.quote, claim.event_date)
            self.store.claim_done(key)
        return "same", target.id

    def successor(self, row: Row) -> Row | None:
        seen = {row.id}
        while row.history:
            following = self.index.get(row.by) if row.by else None
            if following is None or following.id in seen:
                return None
            seen.add(following.id)
            row = following
        return row

    def _place(self, claim: Claim, verdict: Verdict) -> tuple[str, dict[str, tuple[str, str]]]:
        path = verdict.topic or fallback_topic(claim)
        same = self.index.one("SELECT path FROM topics WHERE lower(path)=lower(?)", (path,))
        if same:
            return same[0], {}
        name = path.rpartition("/")[2].removesuffix(".md").replace("-", " ")
        return path, {path: (verdict.title or name[:1].upper() + name[1:], verdict.summary)}


def _day(row: Row) -> str:
    """The day of a fact, or of its import when nobody knows it."""
    return row.date or row.at[:10]


def order_known(row: Row, than: Row) -> bool:
    """A fact without a date is at most as new as its import. So a statement
    of a later day is newer; nothing else is known. Two versions of one file
    are in the order in which they were saved."""
    if row.date and than.date or _versions(row, than):
        return True
    return bool(row.date and than.at and row.date >= than.at[:10])


def _versions(row: Row, than: Row) -> bool:
    return not row.date and not than.date and row.source == than.source != USER and "" != row.at != than.at != ""


def is_older(row: Row, than: Row) -> bool:
    """By the day; on one day by the time of the source, when both have it.
    False when the order is not known."""
    if _versions(row, than):
        return row.at < than.at
    if not row.date or not than.date:
        return bool(not row.date and row.at and than.date and than.date > row.at[:10])
    if row.date != than.date:
        return row.date < than.date
    return bool(row.at and than.at and row.at < than.at and row.source != than.source)


def pack_claims(claims: Sequence[Claim]) -> list[str]:
    return [json.dumps(asdict(c), ensure_ascii=False) for c in claims]

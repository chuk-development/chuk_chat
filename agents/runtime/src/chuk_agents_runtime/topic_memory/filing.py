"""Filing claims: look, decide, write.

The lookup and the model run without the lock. Then, under the lock, the
lookup runs again when the index changed. Only when it finds the same
candidates does the decision count. So two writers never file one fact twice,
and an edit in the app does not wait for a model."""

from __future__ import annotations

import json
from collections.abc import Sequence
from dataclasses import asdict

from .decide import Asked, TopicChoice, Verdict, decide, fallback_topic
from .index import Index, pack, unpack
from .sources import Stored
from .store import Edit, Extra, Store
from .sync import sync
from .text import new_id, norm
from .types import USER, Claim, Decision, Embedder, Llm, Row

#: Claims in one model call, and stored facts per claim.
BATCH = 8
CANDIDATES = 6
#: Below this cosine a vector hit is not even shown to the model.
MIN_CANDIDATE = 0.30
#: Two claims of one batch are shown to each other from here.
MIN_SIBLING = 0.55
NEAR_TOPICS = 10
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
        for start in range(0, len(texts), 64):
            part = texts[start : start + 64]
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

    async def fill(self) -> int:
        """Embed what has no vector yet: user edits, a new index."""
        count = 0
        while rows := self._index.without_vector(64):
            for (fact_id, text), vec in zip(rows, await self.texts([t for _, t in rows]), strict=True):
                self._index.set_vector(fact_id, text, vec)
            count += len(rows)
        while topics := self._index.all("SELECT path, title, summary FROM topics WHERE vec IS NULL LIMIT 64"):
            vectors = await self.texts([f"{t}. {s} ({p})" for p, t, s in topics])
            for (path, title, summary), vec in zip(topics, vectors, strict=True):
                self._index.run(
                    "UPDATE topics SET vec=? WHERE path=? AND title=? AND summary=?", (vec, path, title, summary)
                )
        return count


class Filing:
    def __init__(self, store: Store, llm: Llm, embeddings: Embeddings) -> None:
        self.store = store
        self.index = store.index
        self.llm = llm
        self.embeddings = embeddings

    async def file(self, stored: Stored, claims: list[tuple[int, Claim]]) -> list[Decision]:
        out: list[Decision] = []
        for start in range(0, len(claims), BATCH):
            out += await self._batch(stored, claims[start : start + BATCH])
        return out

    async def _batch(self, stored: Stored, claims: list[tuple[int, Claim]]) -> list[Decision]:
        await self.embeddings.fill()
        vectors = await self.embeddings.texts([c.text for _, c in claims])
        ids = [new_id() for _ in claims]
        for attempt in range(3):
            if attempt == 2:  # Others write all the time: now they wait.
                async with self.store.lock.hold():
                    sync(self.store)
                    asked = self.look(stored, ids, claims, vectors)
                    verdicts = await self._decide(asked, vectors)
                    return self._write(stored, claims, asked, verdicts, vectors)
            rev = self.index.rev
            asked = self.look(stored, ids, claims, vectors)
            verdicts = await self._decide(asked, vectors)
            async with self.store.lock.hold():
                sync(self.store)
                if self.index.rev == rev or self.look(stored, ids, claims, vectors) == asked:
                    return self._write(stored, claims, asked, verdicts, vectors)
        raise AssertionError("unreachable")

    # -- look ------------------------------------------------------------------

    def look(
        self, stored: Stored, ids: list[str], claims: list[tuple[int, Claim]], vectors: list[bytes]
    ) -> list[Asked]:
        out: list[Asked] = []
        for i, (_, claim) in enumerate(claims):
            rows = self.candidates(claim.text, claim.entity, claim.attribute, vectors[i])
            siblings = [
                self._new_row(stored, ids[j], claims[j][1], fallback_topic(claims[j][1]))
                for j in range(i)
                if norm(claims[j][1].text) == norm(claim.text)
                or float(unpack(vectors[j]) @ unpack(vectors[i])) >= MIN_SIBLING
                or (norm(claims[j][1].entity), norm(claims[j][1].attribute))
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
        self, stored: Stored, claims: list[tuple[int, Claim]], asked: list[Asked],
        verdicts: dict[str, Verdict], vectors: list[bytes],
    ) -> list[Decision]:
        """Locked."""
        out: list[Decision] = []
        real: dict[str, str] = {}  # a claim that was filed as another fact
        for (n, claim), item, vec in zip(claims, asked, vectors, strict=True):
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
            out.append(Decision(
                claim, action, verdict.answer, fact_id, target.id if target else "",
                tuple(r.id for r in item.candidates),
            ))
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
            if word == "same" and row.date <= (target.until or target.date):
                return self._same(target, stored, claim, key)
            # It is about something that was replaced: look at what is true now.
            now_true = self.successor(target)
            if now_true is None:
                word, target = "new", None
            elif norm(now_true.text) == norm(row.text):
                return self._same(now_true, stored, claim, key)
            else:
                word, target = "replace", now_true
        if word == "same" and target:
            return self._same(target, stored, claim, key)

        if word == "replace" and target and self._older(row, target):
            old = row.but(path=target.path, history=True, until=target.date, by=target.id)
            self.store.commit("late", stored.ref, [Edit(None, old)], Extra(evidence=proof, claim=key), {row.id: vec})
            return "late", row.id
        if word == "replace" and target and target.source == USER:
            word = "conflict"  # An automatic write never removes a line of the user.

        if word == "new" or target is None:
            path, head = self._place(claim, verdict)
        else:
            path, head = target.path, {}
        row = row.but(path=path)
        edits = [Edit(None, row, below=target.id if target else "")]
        if word == "replace" and target:
            edits.insert(0, Edit(target, target.but(history=True, until=row.date, by=row.id, conflict="")))
            edits += self.store.unlink(target.id)
        elif word == "conflict" and target:
            edits = [Edit(None, row.but(conflict=target.id), below=target.id),
                     Edit(target, target.but(conflict=row.id))]
        touched = {e.after.id for e in edits if e.after}
        for other_id in verdict.outdated:
            other = self.index.get(other_id)
            if other is None or other.history or other.id in touched or self._older(row, other):
                continue
            if other.source == USER:
                edits.append(Edit(other, other.but(conflict=row.id)))
            else:
                edits.append(Edit(other, other.but(history=True, until=row.date, by=row.id, conflict="")))
            touched.add(other.id)
        self.store.commit(word, stored.ref, edits, Extra(topics=head, evidence=proof, claim=key), {row.id: vec})
        return word, row.id

    def _older(self, row: Row, than: Row) -> bool:
        """A fact that was said again later is as new as the last time."""
        last = self.index.one("SELECT max(day) FROM evidence WHERE fact=?", (than.id,))
        if last and last[0] and last[0] > than.date:
            than = than.but(date=last[0], at="")
        return is_older(row, than)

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


def is_older(row: Row, than: Row) -> bool:
    """By the day; on one day by the time of the source, when both have it."""
    if row.date != than.date:
        return row.date < than.date
    return bool(row.at and than.at and row.at < than.at and row.source != than.source)


def pack_claims(claims: Sequence[Claim]) -> list[str]:
    return [json.dumps(asdict(c), ensure_ascii=False) for c in claims]

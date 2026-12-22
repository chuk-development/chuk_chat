"""Memories and a reader that know the labels. No model, no network."""

from __future__ import annotations

from dataclasses import replace

from topic_memory.cases import Case, Decision, Question, Src
from topic_memory.grade import find_target
from topic_memory.match import _MONTHS, matches, speaks_of_past
from topic_memory.memories import Hit, Line


class KnowsTheCase:
    def __init__(self, case: Case) -> None:
        self.case = case
        self.lines: list[Line] = []
        self.step = 0
        self.count = 0
        # A line that the user edited was there first, also when a later
        # source claims the old value again.
        edited = {s.target for s in case.sources if s.op == "edit"}
        claimed = {d.claim for d in case.decisions if d.claim != d.target} - edited
        # A, B, A and "said again after a deletion": the claim was there before.
        for n, s in enumerate(case.sources, 1):
            before = {d.claim for d in case.decisions if d.source < n}
            if s.op == "forget":
                claimed -= {s.target} - before
        for d in case.decisions:
            if d.target and not any(o.claim == d.target and o.source <= d.source for o in case.decisions if o is not d):
                claimed.discard(d.target)
        by_user = {k for k, f in case.facts.items() for s in case.sources
                   if s.op in ("edit", "line") and matches(f.match, s.text)}
        self.first = [k for k in case.facts if k not in claimed | by_user]
        self.first_step = next(n for n, s in enumerate(case.sources, 1) if s.op == "ingest")

    def add(self, text: str, path: str = "topics/a.md", **extra) -> Line:
        self.count += 1
        line = Line(str(self.count), text, path, **extra)
        self.lines.append(line)
        return line

    def change(self, line: Line, **values) -> None:
        self.lines[self.lines.index(line)] = replace(line, **values)

    async def ingest(self, src: Src) -> None:
        self.step += 1
        if self.step == self.first_step:
            for key in self.first:
                self.add(self.case.facts[key].text)
        for d in self.case.decisions:
            if d.source == self.step:
                self.decide(d)

    async def user_action(self, src: Src, line: Line | None) -> None:
        self.step += 1
        if src.op == "move":
            self.change(line, path=src.path)
        elif src.op == "edit":
            self.change(line, text=src.text)
        elif src.op == "forget":
            self.lines.remove(line)
        elif src.op == "upkeep":
            self.upkeep()
        else:
            self.add(src.text, src.path)

    async def recall(self, query: str, limit: int, include_history: bool) -> list[Hit]:
        """The old facts of the lookup first, then everything."""
        wanted = [self.case.facts[d.target].match for d in self.case.decisions if d.probe == query and d.target]
        lines = [x for x in self.lines if x.current or include_history]
        lines.sort(key=lambda x: not any(matches(m, x.text) for m in wanted))
        return [Hit(x.text, x.date, x.until, x.conflict) for x in lines]

    def snapshot(self) -> list[Line]:
        return list(self.lines)

    def decide(self, d: Decision) -> None:
        raise NotImplementedError

    def upkeep(self) -> None:
        pass


class Perfect(KnowsTheCase):
    def upkeep(self) -> None:
        for f in self.case.history:
            for x in find_target(self.case, f.id, self.lines):
                self.change(x, current=False, until="2026-01-01")
        for f in self.case.current:
            for x in find_target(self.case, f.id, self.lines)[:-1]:
                self.lines.remove(x)

    def decide(self, d: Decision) -> None:
        olds, label = find_target(self.case, d.target, self.lines), d.accept[0]
        text = self.case.facts[d.claim].text if d.claim else ""
        there = [x for x in self.lines if text and x.text == text]
        if label == "same":
            return
        if d.late:
            if not there:
                self.add(text, current=False, until="2026-01-01")
        elif label == "replace":
            for old in olds:
                self.change(old, current=False, until="2026-01-01")
            if not any(x.current for x in there):
                self.add(text)
        elif label == "conflict":
            new = there[0] if there else self.add(text)
            for old in olds:
                self.change(old, conflict=new.id)
            self.change(new, conflict=olds[0].id)
        elif not there:
            self.add(text)


class OnlyAppends(KnowsTheCase):
    def decide(self, d: Decision) -> None:
        self.add(self.case.facts[d.claim or d.target].text)


class Forgets(Perfect):
    """Perfect decisions, but no line survives the end of the input."""

    def snapshot(self) -> list[Line]:
        return [] if self.step == len(self.case.sources) else super().snapshot()


def right_answer(spec: str) -> str:
    """A text that satisfies a matcher: the first word of each group."""
    words = []
    for group in spec.partition("!")[0].split("&"):
        term = group.split("|")[0].strip()
        if term.startswith("d:"):
            _, month, day = term[2:].split("-")
            term = f"{int(day)}. {_MONTHS[int(month) - 1].split('|')[0]}"
        words.append(term.lstrip("*="))
    return " / ".join(words)


class HonestReader:
    """Answers right, unless the hits hold a stale statement or miss a fact."""

    async def answer(self, case: Case, q: Question, hits, today: str) -> tuple[str, str]:
        texts = [h.text for h in hits if not h.until and not h.conflict]
        if any(matches(s, t) and not speaks_of_past(t) for s in case.forbidden for t in texts):
            return "answered", "an old value"
        if not all(any(matches(f.match, h.text) for h in hits) for f in case.current):
            return "unknown", "I do not know"
        if q.grade == "unknown":
            return "unknown", "I do not know"
        return "answered", q.answer or right_answer(q.match)

    async def judge(self, q: Question, answer: str) -> bool:
        return answer == q.answer


class NoLlm:
    async def complete_json(self, system: str, user: str, schema: dict) -> dict:
        raise AssertionError("no model call in this test")

    async def embed(self, texts: list[str]) -> list[list[float]]:
        raise AssertionError("no embedding call in this test")

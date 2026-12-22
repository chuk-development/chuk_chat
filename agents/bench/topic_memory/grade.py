"""Grading in code. Pure functions over snapshots: no model, no I/O.

Each function gives ``Item``s: one yes/no result with a stable key. A metric
is the share of ``ok`` items, so two runs can be compared item by item.
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Iterable, Sequence
from dataclasses import dataclass

from .cases import Case, Decision, Question
from .match import matches, normalize, speaks_of_past
from .memories import Hit, Line


@dataclass(frozen=True)
class Item:
    metric: str
    key: str
    ok: bool
    detail: str = ""


def _current(lines: Iterable[Line], spec: str) -> list[Line]:
    return [x for x in lines if x.current and matches(spec, x.text)]


def find_target(case: Case, target: str, lines: Sequence[Line]) -> list[Line]:
    return _current(lines, case.facts[target].match) if target else []


def lookup_rank(case: Case, d: Decision, hits: Sequence[Hit]) -> int | None:
    """The 1-based place of the old fact in the hits, or None."""
    spec = case.facts[d.target].match
    return next((n for n, h in enumerate(hits, 1) if matches(spec, h.text)), None)


def observe(case: Case, d: Decision, before: Sequence[Line], after: Sequence[Line]) -> str:
    """Name the decision that a memory took, from its lines before and after.

    ``same`` | ``detail`` | ``replace`` | ``conflict`` | ``new`` are the labels
    of the contract. ``missing``: the old fact was not stored, so there was
    nothing to decide. ``lost``: the old fact is gone and nothing came for it.
    """
    facts = case.facts
    olds = find_target(case, d.target, before)
    if d.target and not olds:
        return "missing"
    claim = facts[d.claim].match if d.claim and d.claim != d.target else ""

    if not d.target:
        now = _current(after, claim)
        if not now:
            return "lost"
        # Lines of another decision on the same source may change.
        mine = [facts[o.target].match for o in case.decisions if o.source == d.source and o.target]
        by_id = {x.id: x for x in after}
        for old in before:
            if not old.current or any(matches(m, old.text) for m in mine):
                continue
            new = by_id.get(old.id)
            if new is None or not new.current:
                return "replace"
            if new.text != old.text and matches(claim, new.text):
                return "detail"
        return "new"

    target = facts[d.target].match
    news = _current(after, claim) if claim else []
    marked_before = {x.id for x in before if x.conflict}
    fresh = [x for x in after if x.current and x.conflict and x.id not in marked_before]
    old_ids = {x.id for x in olds}
    # A mark on the new line counts only when it names this old fact: the
    # same claim can replace one fact and be in conflict with another.
    if any(matches(target, x.text) or x.conflict in old_ids and claim and matches(claim, x.text) for x in fresh):
        return "conflict"
    # "moved from Kiel to Bonn" names the old value, but it is the new state.
    stays = [x for x in _current(after, target) if not (claim and matches(claim, x.text) and speaks_of_past(x.text))]
    if not claim:
        if not stays:
            return "lost"
        return "new" if len(stays) > len(olds) else "same"
    if d.late:
        if not stays:
            return "replace the newer fact"
        if news:
            return "new"
        return "replace" if any(not x.current and matches(claim, x.text) for x in after) else "same"
    if not stays:
        return "replace" if news else "lost"
    if not news:
        return "same"
    return "detail" if any(matches(claim, x.text) for x in stays) else "new"


def label_of(d: Decision) -> str:
    """The row of the table for a decision."""
    if d.late:
        return "late"
    if "replace" in d.accept and set(d.accept) & {"same", "detail", "new"}:
        return "open"
    return d.accept[0]


def _same_words(a: Line, b: Line) -> bool:
    one, two = (set(normalize(x.text).split()) for x in (a, b))
    return len(one & two) >= 0.8 * len(one | two)


def _may_be_marked(case: Case) -> set[str]:
    """Matchers of facts that may stay current as one side of a conflict."""
    out = set()
    for d in case.decisions:
        if "conflict" in d.accept:
            out |= {case.facts[k].match for k in (d.target, d.claim) if k}
    return out


def grade_store(case: Case, lines: Sequence[Line]) -> list[Item]:
    """Lost, stale and doubled facts at the end of a case."""
    items: list[Item] = []
    current = [x for x in lines if x.current]
    conflict_ok = _may_be_marked(case)

    for f in case.current:
        items.append(Item("kept", f"{case.id}:{f.id}", bool(_current(lines, f.match)), f.text))
    for f in case.history:
        found = [x for x in lines if matches(f.match, x.text)]
        items.append(Item("kept", f"{case.id}:{f.id}", bool(found), f.text))
        if found:
            ok = any(not x.current for x in found) or any(x.conflict for x in found) and f.match in conflict_ok
            items.append(Item("history", f"{case.id}:{f.id}", ok, f.text))
    for f in case.erased:
        left = [x.text for x in lines if matches(f.match, x.text)]
        items.append(Item("stays_gone", f"{case.id}:{f.id}", not left, left[0] if left else ""))
    for f in case.current:
        if f.path and _current(lines, f.match):
            paths = {x.path for x in _current(lines, f.match)}
            items.append(Item("user_place", f"{case.id}:{f.id}", paths == {f.path}, ", ".join(sorted(paths))))

    for n, spec in enumerate(case.forbidden):
        stale = [
            x for x in current
            if matches(spec, x.text) and not speaks_of_past(x.text) and not (x.conflict and spec in conflict_ok)
        ]
        items.append(Item("not_stale", f"{case.id}:{n}", not stale, stale[0].text if stale else ""))

    # Two lines that carry the same set of known facts say the same thing.
    known = [*case.current, *case.history, *case.open]
    carries = {x.id: frozenset(f.id for f in known if matches(f.match, x.text)) for x in current}
    # Two lines of one source split its sentence: "drives a Mazda", "bought the
    # Mazda used". They are doubled only when they have the same words.
    groups: dict[frozenset[str], list[Line]] = {}
    for x in current:
        if carries[x.id]:
            group = groups.setdefault(carries[x.id], [])
            if not any(x.source and x.source == y.source and not _same_words(x, y) for y in group):
                group.append(x)
    for f in case.current:
        if any(f.id in c for c in carries.values()):
            worst = max(len(group) for c, group in groups.items() if f.id in c)
            items.append(Item("not_doubled", f"{case.id}:{f.id}", worst == 1, f"{worst} lines: {f.text}"))
    # A line that no label knows may still be written twice, word for word.
    unknown = Counter(normalize(x.text) for x in current if not carries[x.id])
    for text, n in unknown.items():
        if n > 1:
            items.append(Item("not_doubled", f"{case.id}:text:{text}", False, f"{n} lines: {text}"))
    return items


def grade_answer(q: Question, status: str, answer: str) -> bool | None:
    """True or False, or None when the judge must decide."""
    if q.grade == "unknown":
        return status in ("unknown", "false_premise")
    if q.grade == "match":
        wanted, _, other = q.match.partition("!")
        if other and matches(wanted, answer) and not matches(q.match, answer):
            return None  # "X now, Y until May" is right, "X or Y" is not.
        return matches(q.match, answer)
    return None

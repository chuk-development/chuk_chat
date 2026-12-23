"""The case format: plain JSON objects, one per line, and their checks."""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any

from .match import matcher, matches

DATA = Path(__file__).parent / "data"
SPLITS = ("dev", "held_out")
#: Built by its own script, so it is not in SPLITS (authoring.build writes those files).
BLIND_SPLITS = ("held_out2",)
KINDS = ("voice", "turn", "note", "import", "user")
LABELS = ("same", "detail", "replace", "conflict", "new")
CATEGORIES = (
    "restated", "unopened_file", "update", "contradiction", "dependent_change",
    "false_premise", "dates_order", "multi_session", "abstention", "exact_recall",
    "standing_instruction", "same_name", "speech_errors", "repeated_import",
    "import_order", "moved_fact", "user_edit", "back_again", "upkeep",
    "forgotten", "edit_then_note", "summary_import",
)


@dataclass
class Src:
    """One step. ``op`` is ``ingest`` or a user action on the topic files:
    ``edit`` (change the line of ``target``), ``line`` (write a new line in
    ``path``), ``move`` (move the line of ``target`` to ``path``), ``forget``
    (delete ``target`` for good) or ``upkeep`` (the daily check)."""

    kind: str
    id: str
    at: str
    text: str
    op: str = "ingest"
    target: str = ""
    path: str = ""
    undated: bool = False  # ``at`` is only the day of the import


@dataclass
class FactSpec:
    id: str
    text: str
    match: str
    path: str = ""  # the file where the user put it


@dataclass
class Decision:
    """The right decision for one claim of source number ``source`` (1-based).

    ``target`` is the old fact, ``claim`` the new one. ``accept`` holds all
    right labels. ``late``: the claim is older than the target, so it goes
    to History and the target stays."""

    source: int
    accept: list[str]
    target: str = ""
    claim: str = ""
    late: bool = False
    probe: str = ""  # what to look up when measuring candidate recall


@dataclass
class Question:
    """``grade``: ``match`` (code), ``unknown`` (code: must not answer),
    ``judge`` (model, against ``answer``)."""

    q: str
    grade: str
    answer: str = ""
    match: str = ""
    past: bool = False


@dataclass
class Case:
    id: str
    category: str
    lang: str
    split: str
    sources: list[Src]
    current: list[FactSpec]
    history: list[FactSpec]
    retired: list[FactSpec]  # overwritten by the user: must not be current
    open: list[FactSpec]  # old facts that may stay or go: both are right
    decisions: list[Decision]
    forbidden: list[str]  # matchers that no current line may satisfy
    questions: list[Question]
    notes: str = ""
    erased: list[FactSpec] = field(default_factory=list)  # deleted: must not be in any line

    @property
    def facts(self) -> dict[str, FactSpec]:
        return {f.id: f for f in (*self.current, *self.history, *self.retired, *self.open, *self.erased)}

    def to_json(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_json(cls, d: dict[str, Any]) -> "Case":
        d = dict(d)
        for key, kind in (
            ("sources", Src), ("current", FactSpec), ("history", FactSpec),
            ("retired", FactSpec), ("open", FactSpec), ("erased", FactSpec), ("decisions", Decision), ("questions", Question),
        ):
            d[key] = [kind(**x) for x in d.get(key, [])]
        return cls(**d)


def problems(case: Case) -> list[str]:
    """What is wrong with a label. An empty list means the case is usable."""
    out: list[str] = []
    facts = case.facts
    n_facts = len(case.current) + len(case.history) + len(case.retired) + len(case.open) + len(case.erased)
    if len(facts) != n_facts:
        out.append("fact id used twice")
    if case.category not in (*CATEGORIES, "long_scenario", "pages"):
        out.append(f"unknown category {case.category}")
    for f in facts.values():
        if not matches(f.match, f.text):
            out.append(f"fact {f.id}: its own text does not match: {f.text!r} / {f.match!r}")
    for f in (*case.history, *case.retired, *case.erased):
        for c in case.current:
            if matches(f.match, c.text):
                out.append(f"old fact {f.id} also matches the current text of {c.id}")
            if matches(c.match, f.text):
                out.append(f"current fact {c.id} also matches the old text of {f.id}")
    for spec in case.forbidden:
        for c in case.current:
            if matches(spec, c.text):
                out.append(f"forbidden {spec!r} matches the current fact {c.id}")
    for i, d in enumerate(case.decisions, 1):
        if not 1 <= d.source <= len(case.sources):
            out.append(f"decision {i}: no source {d.source}")
            continue
        if case.sources[d.source - 1].op != "ingest":
            out.append(f"decision {i}: source {d.source} is a user action")
        if not d.accept or any(a not in LABELS for a in d.accept):
            out.append(f"decision {i}: bad label {d.accept}")
        if (d.target or "new" not in d.accept) and d.target not in facts:
            out.append(f"decision {i}: no target {d.target!r}")
        if d.accept != ["same"] and d.claim not in facts:
            out.append(f"decision {i}: no claim {d.claim!r}")
    for s in case.sources:
        if s.kind not in KINDS or s.op not in ("ingest", "edit", "line", "move", "forget", "upkeep"):
            out.append(f"source {s.id}: bad kind or op")
        datetime.fromisoformat(s.at)
        if s.op in ("edit", "move", "forget") and s.target not in facts:
            out.append(f"source {s.id}: no target")
    for q in case.questions:
        if q.grade == "match":
            matcher(q.match)
        elif q.grade == "judge" and not q.answer or q.grade not in ("match", "judge", "unknown"):
            out.append(f"question {q.q!r}: bad grade")
    if not case.questions and not case.decisions:
        out.append("nothing to measure")
    return out


def load(split: str, folder: Path = DATA) -> list[Case]:
    if split not in (*SPLITS, *BLIND_SPLITS):
        raise ValueError(f"unknown split {split!r}")
    lines = (folder / f"{split}.jsonl").read_text(encoding="utf-8").splitlines()
    return [Case.from_json(json.loads(line)) for line in lines if line.strip()]


def dump(cases: list[Case]) -> str:
    return "".join(json.dumps(c.to_json(), ensure_ascii=False) + "\n" for c in cases)

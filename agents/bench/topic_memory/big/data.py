"""The data types of the large test."""

from __future__ import annotations

import json
from collections.abc import Iterable
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any


@dataclass(frozen=True)
class BaseFact:
    """A fact that is written into the files directly, without a model."""

    id: str
    path: str
    text: str
    date: str
    until: str = ""  # History: the day on which it ended ...
    by: str = ""  # ... and the fact that came for it.

    @property
    def past(self) -> bool:
        return bool(self.until)


@dataclass(frozen=True)
class Spoken:
    """One source that goes through the real ingest."""

    kind: str
    id: str
    at: str
    text: str
    title: str = ""


@dataclass(frozen=True)
class Gold:
    """One thing that the AI must see to answer. ``id`` and ``path``: a filled
    fact. ``match``: a line that the ingest wrote. ``turn``: the words of a
    chat that prove the answer, in the source ``source``."""

    text: str
    id: str = ""
    path: str = ""
    match: str = ""
    turn: str = ""
    source: str = ""


@dataclass(frozen=True)
class Question:
    """``grade``: ``match`` (code first, then the judge), ``judge`` or
    ``unknown`` (the memory does not hold it)."""

    id: str
    kind: str
    lang: str
    q: str
    grade: str
    answer: str
    match: str = ""
    gold: tuple[Gold, ...] = ()
    via: str = "fill"  # fill | ingest


@dataclass
class Corpus:
    """One memory and its questions."""

    name: str
    today: str
    base: list[BaseFact] = field(default_factory=list)
    titles: dict[str, tuple[str, str]] = field(default_factory=dict)  # path -> (title, summary)
    sources: list[Spoken] = field(default_factory=list)
    files: dict[str, str] = field(default_factory=dict)  # a ZIP that the user drops
    questions: list[Question] = field(default_factory=list)
    bulk: bool = False  # all sources with one ``ingest_many``


def write_lines(path: Path, rows: Iterable[Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = "".join(json.dumps(r if isinstance(r, dict) else asdict(r), ensure_ascii=False) + "\n" for r in rows)
    path.write_text(text, encoding="utf-8")


def read_lines(path: Path) -> list[dict]:
    if not path.exists():
        return []
    out = []
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            out.append(json.loads(line))
        except ValueError:
            continue  # Stopped in the middle of a line.
    return out

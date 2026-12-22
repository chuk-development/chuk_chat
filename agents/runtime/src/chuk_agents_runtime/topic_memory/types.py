"""The data types of the topic memory (docs/agents/TOPIC_MEMORY.md)."""

from __future__ import annotations

from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field, replace
from datetime import datetime
from typing import Any, Protocol

DECISIONS = ("same", "detail", "replace", "conflict", "new")
SOURCE_KINDS = ("voice", "turn", "note", "import", "user")
#: The source reference of a line that the user wrote or changed.
USER = "user"


class TopicMemoryError(ValueError):
    """A refused operation. The message can be shown."""


class BadAnswer(ValueError):
    """The model answered, but not with usable JSON. Every other exception
    of an :class:`Llm` is a failed call (network, account), except
    :class:`CallRefused`."""


class RouteDown(RuntimeError):
    """The model or the embedder could not be reached. It is no fault of the
    source, so it uses up no try."""


class CallRefused(RuntimeError):
    """The route works and refuses this one request. It uses up a try."""


class Llm(Protocol):
    async def complete_json(self, system: str, user: str, schema: dict) -> dict: ...


class Embedder(Protocol):
    """``embed_query`` and ``name`` are optional. A changed ``name`` makes
    the index embed every fact again."""

    async def embed(self, texts: list[str]) -> list[list[float]]: ...


@dataclass(frozen=True)
class Source:
    """One raw input. ``at`` is an ISO date, an ISO time or a ``datetime``.

    A chat (``turn``, ``import``) marks its speakers with lines that start
    with ``User:`` or ``Assistant:``. Text before the first marker, and all
    text of the other kinds, is the user's.

    ``dated=False``: nobody knows how old the text is (a file that the user
    dropped into the chat). ``at`` is then only the time of the import. Such a
    text never replaces a dated fact, unless it names a newer date itself."""

    kind: str
    id: str
    text: str
    at: str | datetime = ""
    title: str = ""
    dated: bool = True


@dataclass(frozen=True)
class Claim:
    """One small statement that the extraction found."""

    text: str
    entity: str = ""
    attribute: str = ""
    event_date: str = ""
    quote: str = ""
    topic_hint: str = ""


#: ``await claim_filter(source, claims)`` gives those of ``claims`` that may be
#: filed. It is asked once per source, right before the filing. The quote of
#: each other claim is cut out of the stored source, so it does not come back.
ClaimFilter = Callable[["StoredSource", list["Claim"]], Awaitable[list["Claim"]]]


@dataclass(frozen=True)
class Fact:
    id: str
    text: str
    path: str
    date: str = ""
    #: ``<kind>-<id>`` of the source, or ``user``.
    source: str = USER
    source_kind: str = USER
    source_title: str = ""
    quote: str = ""
    until: str | None = None
    replaced_by: str | None = None
    conflict_with: str | None = None
    #: The cosine to the query; only set by ``recall``.
    score: float = 0.0


@dataclass(frozen=True)
class Row:
    """One fact as the files and the index hold it."""

    id: str
    path: str
    text: str
    date: str = ""
    source: str = USER
    history: bool = False
    until: str = ""
    by: str = ""
    conflict: str = ""
    entity: str = ""
    attribute: str = ""
    #: The full time of the source, to order two statements of one day. For a
    #: fact without a ``date`` it is the import: the fact is not newer.
    at: str = ""

    def but(self, **changes: Any) -> "Row":
        return replace(self, **changes)


@dataclass(frozen=True)
class TopicInfo:
    path: str
    title: str
    summary: str
    fact_count: int
    updated_at: str


@dataclass(frozen=True)
class TopicDetail:
    path: str
    title: str
    summary: str
    facts: list[Fact]
    history: list[Fact]
    #: The current facts that have a ``conflict_with``.
    conflicts: list[Fact]


@dataclass(frozen=True)
class Change:
    id: str
    at: str
    #: ``new``, ``detail``, ``replace``, ``conflict``, ``late`` (an older fact
    #: that went to History), ``edit``, ``move``, ``delete``, ``merge``,
    #: ``split``, ``undo``.
    op: str
    fact_ids: list[str]
    paths: list[str]
    before: str | None
    after: str | None
    source: str
    undone: bool = False


@dataclass(frozen=True)
class Decision:
    """What happened to one claim. The evaluation reads it."""

    claim: Claim
    #: What the code did, after its own checks.
    action: str
    #: What the model answered; ``""`` when no model was asked.
    answer: str
    fact_id: str
    target_id: str = ""
    candidates: tuple[str, ...] = ()


@dataclass
class IngestResult:
    #: ``done``, ``unchanged`` or ``pending``; for many sources ``pending``
    #: when at least one is left.
    status: str = "done"
    sources: int = 0
    skipped: int = 0
    failed: int = 0
    claims: int = 0
    #: Claims without a quote in the source, or with an injected instruction.
    dropped: int = 0
    paths: list[str] = field(default_factory=list)
    decisions: list[Decision] = field(default_factory=list)
    #: The kind of the last failure, for a log. Never content.
    error: str = ""
    #: The last failure was the route. The sources keep their tries.
    route_down: bool = False

    def count(self, action: str) -> int:
        return sum(1 for d in self.decisions if d.action == action)

    def add(self, other: "IngestResult") -> None:
        self.sources += other.sources
        self.skipped += other.skipped
        self.failed += other.failed
        self.claims += other.claims
        self.dropped += other.dropped
        self.decisions.extend(other.decisions)
        self.paths = sorted({*self.paths, *other.paths})


@dataclass(frozen=True)
class Progress:
    """How far :meth:`TopicMemory.ingest_many` is, and what this call did."""

    total: int
    done: int
    failed: int
    #: Claims that became a line, that changed one, and that were known.
    new: int = 0
    updated: int = 0
    same: int = 0
    conflicts: int = 0
    #: Claims older than what is known; they went to History.
    older: int = 0


@dataclass(frozen=True)
class StoredSource:
    """A source that the memory has on the disk."""

    ref: str
    kind: str
    id: str
    title: str
    at: str
    #: Grows with each source that comes in.
    number: int
    filed: bool


@dataclass
class UpkeepResult:
    pairs_checked: int = 0
    merged: int = 0
    replaced: int = 0
    conflicts: int = 0
    topics_split: int = 0
    topics_merged: int = 0
    paths: list[str] = field(default_factory=list)

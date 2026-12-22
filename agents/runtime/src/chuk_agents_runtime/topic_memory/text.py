"""Text helpers: words, quotes, sentences, dates, ids, secrets."""

from __future__ import annotations

import hashlib
import re
import secrets as _random
import unicodedata
from collections.abc import Iterable, Iterator
from datetime import date, datetime, timezone

from ..context import _SECRET_PATTERNS, REDACTED
from ..memory_files import _INVISIBLE, _SECRET_VALUE

_WORD = re.compile(r"\w+", re.UNICODE)
#: What stands in a stored source where a forgotten quote was. It has no word
#: in it that a claim could quote.
REMOVED = "[…]"
_ID_CHARS = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

_ENGLISH = frozenset(
    """a an and are as at be but by do does did for from had has have he her his how i in is it its
    me my of on or our she that the their them they this to user was we were what when where which
    who whose will with you your about""".split()
)
_GERMAN = frozenset(
    """aber als am an auch auf aus bei bin bist da das dass dem den der des die du ein eine einem einen
    einer er es für hat hatte habe ich ihr im in ist ja man mein meine meinem meinen meiner mit nach
    nicht noch oder sein seine sie sind so um und uns von vom war was wann wer wie wir wo zu zum zur
    nutzer benutzer über welche welcher welches""".split()
)
STOPWORDS = _ENGLISH | _GERMAN
_PAST = re.compile(
    r"\b(?:used to|previous(?:ly)?|formerly|former|before|earlier|in the past|history|back then|"
    r"früher\w*|vorher\w*|damals|ehemalig\w*|bisherig\w*|davor|vergangen\w*|zuvor)\b",
    re.IGNORECASE,
)
#: A year, "in February", "last week" or a verb in the past. History lines
#: carry their end date, so a wrong guess here costs little.
_TIME = re.compile(
    r"\b(?:(?:19|20)\d\d|"
    r"(?:in|im|last|since|letzte[nrsm]?|vorige[nrsm]?|vergangene[nrsm]?) (?:year|month|week|spring|summer|autumn|fall|winter|"
    r"jahr|monat|woche|frühling|frühjahr|sommer|herbst|"
    r"jan|feb|mar|mär|apr|may|mai|jun|jul|aug|sep|okt|oct|nov|dez|dec)\w*|"
    r"did|were|had|was (?:i|my|the)|(?:i|it) was|hatten?|hattest|war|waren|warst|wurden?)\b",
    re.IGNORECASE,
)


def new_id() -> str:
    """50 random bits. Short, because it stands in the user's file."""
    return "".join(_random.choice(_ID_CHARS) for _ in range(10))


def now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def norm(text: str) -> str:
    """The words of ``text``, for comparison: no case, no punctuation."""
    return " ".join(_WORD.findall(unicodedata.normalize("NFKC", text).casefold()))


def digest(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8", "surrogatepass")).hexdigest()


def content_words(text: str) -> list[str]:
    """The distinct words that carry meaning, in order."""
    words = [w for w in norm(text).split() if w not in STOPWORDS and (len(w) > 1 or w.isdigit())]
    return list(dict.fromkeys(words))


def language(text: str) -> str:
    """``English``, ``German`` or ``""`` when the small words do not tell. A
    small model that is not told sometimes answers in the other one."""
    words = norm(text).split()
    english = sum(w in _ENGLISH and w not in _GERMAN for w in words)
    german = sum(w in _GERMAN and w not in _ENGLISH for w in words)
    if max(english, german) < 2 * min(english, german) + 1:
        return ""
    return "English" if english > german else "German"


def overlap(query: Iterable[str], text: str) -> float:
    """The share of ``query`` words that ``text`` has. Two words also match
    when one starts with the other (``car``/``cars``), from 4 letters."""
    wanted = list(query)
    if not wanted:
        return 0.0
    have = set(norm(text).split())
    hits = 0
    for word in wanted:
        if word in have or (
            len(word) > 3
            and any(len(h) > 3 and (h.startswith(word) or word.startswith(h)) for h in have)
        ):
            hits += 1
    return hits / len(wanted)


def asks_past(query: str) -> bool:
    return bool(_PAST.search(query) or _TIME.search(query))


def without_past(query: str) -> str:
    """The query without "before" and the like: no fact has those words."""
    return _PAST.sub(" ", query)


# -- quotes ------------------------------------------------------------------


def _tokens(text: str) -> list[tuple[str, int, int]]:
    return [(norm(m.group()), m.start(), m.end()) for m in _WORD.finditer(text)]


def find_spans(text: str, quote: str) -> list[tuple[int, int]]:
    """Where the words of ``quote`` stand in ``text``, in the same order.
    Case, white space and punctuation do not count."""
    want = norm(quote).split()
    if not want:
        return []
    words = _tokens(text)
    spans: list[tuple[int, int]] = []
    i = 0
    while i <= len(words) - len(want):
        if words[i][0] == want[0] and all(words[i + k][0] == w for k, w in enumerate(want)):
            spans.append((words[i][1], words[i + len(want) - 1][2]))
            i += len(want)
        else:
            i += 1
    return spans


def tombstone(quote: str) -> str:
    """A forgotten quote as ``<word count>:<hash>``. The text is gone, but the
    same words are found again."""
    words = norm(quote).split()
    return f"{len(words)}:{digest(' '.join(words))}"


def drop_forgotten(text: str, tombstones: Iterable[str]) -> str:
    """``text`` without the quotes behind ``tombstones``."""
    by_length: dict[int, set[str]] = {}
    for item in tombstones:
        count, _, hashed = item.partition(":")
        if count.isdigit() and int(count) > 0 and hashed:
            by_length.setdefault(int(count), set()).add(hashed)
    if not by_length:
        return text
    words = _tokens(text)
    spans: list[tuple[int, int]] = []
    for count, hashes in by_length.items():
        for i in range(len(words) - count + 1):
            if digest(" ".join(w[0] for w in words[i : i + count])) in hashes:
                spans.append((words[i][1], words[i + count - 1][2]))
    return cut_spans(text, spans)


def cut_spans(text: str, spans: Iterable[tuple[int, int]]) -> str:
    out: list[str] = []
    at = 0
    for start, end in sorted(spans):
        if end <= at:
            continue
        if start >= at:
            out.append(text[at:start])
            out.append(REMOVED)
        at = end
    out.append(text[at:])
    return "".join(out)


# -- splitting ---------------------------------------------------------------

_SENTENCE_END = re.compile(r"(?<=[.!?…])[\"'”’)\]]*\s+|\n+")


def sentences(text: str) -> Iterator[str]:
    """The sentences of ``text``. Joined again they are ``text``, exactly."""
    at = 0
    for match in _SENTENCE_END.finditer(text):
        if match.end() > at:
            yield text[at : match.end()]
            at = match.end()
    if at < len(text):
        yield text[at:]


def pieces(text: str, limit: int) -> Iterator[str]:
    """Sentences, and a sentence above ``limit`` in parts at word borders
    (speech recognition often gives no punctuation). Nothing is lost."""
    for sentence in sentences(text):
        while len(sentence) > limit:
            cut = max(sentence.rfind(" ", 0, limit), sentence.rfind("\n", 0, limit)) + 1
            if cut <= limit // 2:
                cut = limit
            yield sentence[:cut]
            sentence = sentence[cut:]
        if sentence:
            yield sentence


# -- dates -------------------------------------------------------------------

_DATE = re.compile(r"^\s*(\d{4})(?:-(\d{1,2})(?:-(\d{1,2}))?)?(?![\d-])")


def iso_date(value: object, default: str = "") -> str:
    """``YYYY-MM-DD`` from an ISO date, a month or a year; else ``default``."""
    match = _DATE.match(str(value or ""))
    if not match:
        return default
    year, month, day = (int(g) if g else 1 for g in match.groups())
    try:
        return date(year, month, day).isoformat()
    except ValueError:
        return default


def iso_time(value: object) -> str:
    """A sortable UTC time from what :class:`Source` allows for ``at``."""
    if isinstance(value, str) and value.strip():
        try:
            value = datetime.fromisoformat(value.strip())
        except ValueError:
            day = iso_date(value)
            value = datetime.fromisoformat(day) if day else None
    if not isinstance(value, datetime):
        value = datetime.now(timezone.utc)
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def local_date(value: object) -> str:
    """The calendar day of ``at`` in the time zone that it names."""
    if isinstance(value, datetime):
        return value.date().isoformat()
    return iso_date(value) or iso_time(value)[:10]


# -- safety ------------------------------------------------------------------


def scrub(text: str) -> str:
    """Secrets out, with the patterns that already guard MEMORY.md. Not
    ``redact_secrets``: its loose rule also eats "password manager"."""
    for pattern, replacement in _SECRET_PATTERNS:
        text = pattern.sub(replacement, text)
    return _SECRET_VALUE.sub(REDACTED, text)


def one_line(text: str) -> str:
    """Safe as one bullet: no line break, no comment mark, no hidden signs."""
    flat = " ".join(_INVISIBLE.sub("", str(text)).split())
    flat = flat.replace("<!--", "<! --").replace("-->", "-- >")
    return flat.encode("utf-8", "replace").decode("utf-8")

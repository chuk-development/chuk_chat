"""Matching of free text against labelled facts, in code.

A matcher is a small string: ``term|alt & term ! not``. Every ``&`` group
needs one alternative in the text. No term after ``!`` may be in the text.

- A term matches at the start of a word: ``wohn`` matches ``wohnt``.
- ``*term`` matches inside a word: ``*zahnarzt`` matches ``Kinderzahnarzt``.
- ``=term`` matches the whole word only. So does a term of up to three
  letters (``no`` must not match ``now``).
- A number matches the whole number only. 2 to 12 also match as words.
- ``d:2026-05-03`` matches the usual ways to write that day (de and en).
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from functools import lru_cache

_UMLAUT = str.maketrans({"ä": "ae", "ö": "oe", "ü": "ue", "ß": "ss", "é": "e", "è": "e", "á": "a"})
_NUMBERS = {
    "2": "zwei|two", "3": "drei|three", "4": "vier|four", "5": "fuenf|five",
    "6": "sechs|six", "7": "sieben|seven", "8": "acht|eight", "9": "neun|nine",
    "10": "zehn|ten", "11": "elf|eleven", "12": "zwoelf|twelve",
}
_MONTHS = [
    "januar|january|jan", "februar|february|feb", "maerz|march|mar|mrz", "april|apr",
    "mai|may", "juni|june|jun", "juli|july|jul", "august|aug",
    "september|sept|sep", "oktober|october|okt|oct", "november|nov",
    "dezember|december|dez|dec",
]
_ORDINALS = {
    1: "ersten?|first", 2: "zweiten?|second", 3: "dritten?|third",
    4: "vierten?|fourth", 5: "fuenften?|fifth",
}

#: A line with one of these words speaks about the past. It is not a stale
#: statement even when it names the old value.
PAST = re.compile(
    r"(?<!\w)(?:nicht mehr|kein\w* mehr|frueher\w*|ehemalig\w*|vorher\w*|zuvor|bis vor kurzem|"
    r"statt|anstatt|umgezogen von|gewechselt von|"
    r"no longer|not anymore|formerly|previous\w*|used to|instead of|moved from|"
    r"switched from|changed from|until)(?!\w)"
)


def normalize(text: str) -> str:
    text = text.casefold().translate(_UMLAUT)
    text = re.sub(r"(?<=\d)[.,](?=\d{3}(?!\d))", "", text)  # 1.200 / 1,200
    text = re.sub(r"(?<=\d),(?=\d)", ".", text)  # 3,5
    text = re.sub(r"[^\w.:/-]+", " ", text)
    text = re.sub(r"(?<!\d)[.:/-]+|[.:/-]+(?!\d)", " ", text)
    return re.sub(r"\s+", " ", text).strip()


def _date_pattern(iso: str) -> str:
    year, month, day = (int(p) for p in iso.split("-"))
    name = _MONTHS[month - 1]
    end = r"(?!\d)"
    day_words = f"0?{day}(?:st|nd|rd|th|ten|er)?"
    if day in _ORDINALS:
        day_words += "|" + _ORDINALS[day]
    parts = [
        rf"(?<![\d.])0?{day}[./]0?{month}{end}",
        rf"{year}-0?{month}-0?{day}{end}",
        rf"(?<!\w)(?:{day_words}) (?:of )?(?:{name})(?!\w)",
        rf"(?<!\w)(?:{name}) (?:the )?(?:{day_words})(?!\w)",
    ]
    return "|".join(parts)


@lru_cache(maxsize=None)
def _term(term: str) -> re.Pattern[str]:
    term = term.strip()
    if term.startswith("d:"):
        return re.compile(_date_pattern(term[2:]))
    infix, whole = term.startswith("*"), term.startswith("=")
    word = normalize(term.lstrip("*="))
    whole = whole or (not infix and len(word) <= 3 and word.isalpha())
    if not word:
        raise ValueError(f"empty term: {term!r}")
    body = re.escape(word)
    if word in _NUMBERS:
        return re.compile(rf"(?<![\w.:/-]){body}(?![\w]|[.:]\d)|(?<!\w)(?:{_NUMBERS[word]})(?!\w)")
    head = "" if infix else (r"(?<![\w.:])" if word[0].isdigit() else r"(?<!\w)")
    tail = r"(?!\d|[.:]\d)" if word[-1].isdigit() else (r"(?!\w)" if whole else "")
    return re.compile(head + body + tail)


@dataclass(frozen=True)
class Matcher:
    groups: tuple[tuple[str, ...], ...]
    none: tuple[str, ...] = ()

    @classmethod
    def parse(cls, spec: str) -> "Matcher":
        spec, _, none = spec.partition("!")
        groups = tuple(
            tuple(t.strip() for t in g.split("|") if t.strip()) for g in spec.split("&") if g.strip()
        )
        matcher = cls(groups, tuple(t.strip() for t in none.split("|") if t.strip()))
        if not groups:
            raise ValueError(f"matcher without terms: {spec!r}")
        for t in (*matcher.none, *(t for g in groups for t in g)):
            _term(t)
        return matcher

    def __call__(self, text: str) -> bool:
        norm = normalize(text)
        return all(any(_term(t).search(norm) for t in g) for g in self.groups) and not any(
            _term(t).search(norm) for t in self.none
        )


@lru_cache(maxsize=None)
def matcher(spec: str) -> Matcher:
    return Matcher.parse(spec)


def matches(spec: str, text: str) -> bool:
    return matcher(spec)(text)


def speaks_of_past(text: str) -> bool:
    return bool(PAST.search(normalize(text)))

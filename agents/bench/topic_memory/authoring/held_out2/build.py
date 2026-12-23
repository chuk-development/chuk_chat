"""Build ``data/held_out2.jsonl`` from ``cases/*.txt``.

    python -m topic_memory.authoring.held_out2.build     # from agents/bench
    python -m topic_memory.authoring.held_out2.check     # all checks

BLIND SET: who works on the engine must not read ``cases/`` or the JSONL.

Text format, one block per case::

    # category lang tag          tag: change | trap | other
    v 03-02 | spoken note        kind v/t/n/i/u, date (2026 if no year);
    i 03-05 undated | file text  more words as in authoring/dsl.py; ``\\n`` = new line
    a: fact text ;; matcher      first matcher group = the value
    > 2 replace a>b; 3 new >c    decisions as in authoring/dsl.py
    ? question ;; matcher        ``;; ?`` unknown, ``;; ~ text`` judge, ``@past`` in front
    ! matcher                    must not stand in any current line

Marks after a fact key: ``~`` a wrong hearing (must not stay current, need not
be in History), ``?`` a plan or an opinion (may be filed or not).

``tag`` goes to ``Case.notes``. ``trap``: nothing in the case may be merged,
replaced or ended. ``change``: at least one old fact stops. ``other``: neither.

Old facts get exclusions: a line that names the new value, or says that the
old state ended (``END``), is not a stale statement.
"""

from __future__ import annotations

import re
from collections import Counter
from pathlib import Path

from ...cases import DATA, Case, dump
from ...match import normalize
from ..dsl import make
from .spoken import clock_words, date_words, spoken

HERE = Path(__file__).parent
SPLIT = "held_out2"
OUT = DATA / f"{SPLIT}.jsonl"
TAGS = ("change", "trap", "other")

END = (
    "gekündigt|gekuendigt|kündigt|kündigung|aufgehört|aufgegeben|beendet|abgesagt|storniert|verkauft|abgemeldet|ausgetreten|"
    "zurückgegeben|abgebrochen|abgesetzt|abgeschafft|ausgezogen|weggezogen|wegfällt|weggefallen|entfällt|gestrichen|"
    "ersetzt|war|=waren|hatte|ehemalige|=alte|=alter|=altes|=alten|=nicht|kein|keine|keinen|falsch|verhört|irrtümlich|"
    "quit|cancelled|canceled|cancellation|=sold|stopped|gave up|given up|=ended|=ends|former|was|=were|had|replaced|returned|"
    "ran out|expired|handed|übergeben|terminated|moved out|vacated|last day|abgelaufen|ausgelaufen|läuft aus|lief aus|endet|letzter tag|abgegeben|"
    "dropped|old one|not|no|never|wrong|misheard|mistakenly|incorrect|resigned"
)
#: For a new fact that only says "it is over".
OVER = (
    "gekündigt|kündigung|kündigt|gekuendigt|aufgehört|aufgegeben|beendet|endet|abgesagt|storniert|verkauft|abgemeldet|ausgetreten|"
    "zurückgegeben|abgebrochen|abgesetzt|abgeschafft|eingestellt|nicht mehr|=nicht|kein|keine|keinen|"
    "quit|cancelled|canceled|sold|stopped|gave up|ended|ends|no longer|not|no|without|ohne|dropped|returned|resigned|left"
)
_DAYS = {
    "mo": "montag|monday", "di": "dienstag|tuesday", "mi": "mittwoch|wednesday", "do": "donnerstag|thursday",
    "fr": "freitag|friday", "sa": "samstag|saturday|sonnabend", "so": "sonntag|sunday",
}


def _clock(found: re.Match[str]) -> str:
    """``@18:30`` or ``@18``: the usual ways to write a time."""
    hour, minute = int(found[1]), found[2] or "00"
    out = []
    for h in {hour, hour - 12 if hour > 12 else hour}:
        out += [f"{h}:{minute}", f"{h}.{minute}", f"0{h}:{minute}"] if h < 10 else [f"{h}:{minute}", f"{h}.{minute}"]
        if minute == "00":
            out += [f"{h} Uhr", f"{h} pm", f"{h} am", f"{h}pm", f"{h}am", f"{h} o'clock"]
    return "|".join(out + clock_words(hour, int(minute)))


def _forms(term: str) -> list[str]:
    """A number or a date, also as somebody says it. ``=200``: the same."""
    bare = term.lstrip("=")
    if term.startswith("d:"):
        return [term, *date_words(term[2:])]
    return [term, *spoken(bare)] if re.fullmatch(r"\d+(\.\d+)?", bare) else [term]


def expand(spec: str) -> str:
    spec = spec.replace("$over", OVER)
    spec = re.sub(r"@(mo|di|mi|do|fr|sa|so)\b", lambda m: _DAYS[m[1]], spec)
    spec = re.sub(r"@(\d{1,2})(?::(\d\d))?", _clock, spec).replace("#", "")
    parts = [["|".join(f for t in g.split("|") if t.strip() for f in _forms(t.strip())) for g in part.split("&")]
             for part in spec.split("!")]
    return " ! ".join(" & ".join(groups) for groups in parts)


def with_none(spec: str, terms: list[str]) -> str:
    """Add terms to the ``!`` part, each one once."""
    head, _, none = spec.partition("!")
    seen, out = set(), []
    for t in [*none.split("|"), *terms]:
        t = t.strip()
        key = t if t.startswith("d:") else t[:1].strip("*=x") + normalize(t)
        if t and key not in seen:
            seen.add(key)
            out.append(t)
    return head.strip() + (" ! " + "|".join(out) if out else "")


def read(path: Path) -> list[dict]:
    blocks: list[dict] = []
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line:
            continue
        where = f"{path.name}:{n}"
        if line.startswith("# "):
            cat, lang, tag = line[2:].split()
            assert tag in TAGS, where
            blocks.append(dict(cat=cat, lang=lang, tag=tag, where=where, sources=[], facts={}, marks={},
                               decide=[], ask=[], forbid=[], note=tag))
            continue
        b = blocks[-1]
        if line.startswith("> "):
            b["decide"] += [d.strip() for d in line[2:].split(";") if d.strip()]
        elif line.startswith("? "):
            q, _, spec = line[2:].partition(";;")
            assert spec.strip(), where
            b["ask"].append(q + ";;" + (spec if spec.strip()[0] in "?~" else " " + expand(spec.strip())))
        elif line.startswith("! "):
            b["forbid"].append(expand(line[2:]))
        elif found := re.match(r"([vtniu](?:#\S+)?) (\S+)([^|]*)\| ?(.*)$", line):
            kind, day, more, text = found.groups()
            day = day if day.startswith("20") else f"2026-{day}"
            b["sources"].append(f"{kind} {day}{more.rstrip()} :: " + text.replace("\\n", "\n"))
        elif found := re.match(r"(\w+)([~?]?): (.*?) ;; (.*)$", line):
            key, mark, text, spec = found.groups()
            assert key not in b["facts"], where
            b["facts"][key], b["marks"][key] = f"{text} ;; {expand(spec)}", mark
        else:
            raise SystemExit(f"{where}: cannot read {line[:40]!r}")
    return blocks


def _exclusions(raw: dict, old: set[str]) -> dict[str, str]:
    """The matchers of old facts, with the new values and ``END`` ruled out."""
    after: dict[str, set[str]] = {}
    for d in raw["decide"]:
        _, label, refs = d.partition("<<")[0].split()
        target, _, claim = refs.partition(">")
        if not (target and claim):
            continue
        if label == "late":
            after.setdefault(claim, set()).add(target)
        elif label in ("edit", "gone") or "replace" in label:
            after.setdefault(target, set()).add(claim)
    out = dict(raw["facts"])
    for key in old:
        todo, seen = [key], {key}
        while todo:
            for nxt in after.get(todo.pop(), ()):
                if nxt not in seen:
                    seen.add(nxt)
                    todo.append(nxt)
        text, _, spec = out[key].partition(";;")
        own = {normalize(t) for g in spec.partition("!")[0].split("&") for t in g.split("|")}
        terms = [t for k in sorted(seen - {key})
                 for t in raw["facts"][k].partition(";;")[2].partition("!")[0].split("&")[0].split("|")]
        words = f" {normalize(text)} "
        end = [t for t in END.split("|") if f" {normalize(t)}" not in words]
        out[key] = f"{text.strip()} ;; " + with_none(spec, [t for t in terms if normalize(t) not in own] + end)
    return out


def convert(raw: dict, case_id: str) -> Case:
    plain = make(raw, case_id, SPLIT)
    old = {f.id for f in (*plain.history, *plain.retired)}
    case = make({**raw, "facts": _exclusions(raw, old)}, case_id, SPLIT)
    wrong = {k for k, m in raw["marks"].items() if m == "~"}
    maybe = {k for k, m in raw["marks"].items() if m == "?"}
    assert wrong <= old, f"{raw['where']}: {wrong - old} is marked ~ but stays current"
    case.retired += [f for f in case.history if f.id in wrong]
    case.history = [f for f in case.history if f.id not in wrong]
    case.open += [f for f in case.current if f.id in maybe]
    case.current = [f for f in case.current if f.id not in maybe]
    return case


def raws() -> list[dict]:
    return [b for path in sorted((HERE / "cases").glob("*.txt")) for b in read(path)]


def build() -> list[Case]:
    seen: Counter[str] = Counter()
    out = []
    for raw in raws():
        seen[raw["cat"]] += 1
        out.append(convert(raw, f"h2-{raw['cat']}-{seen[raw['cat']]:02d}"))
    return out


if __name__ == "__main__":
    cases = build()
    OUT.write_text(dump(cases), encoding="utf-8")
    print(SPLIT, len(cases))

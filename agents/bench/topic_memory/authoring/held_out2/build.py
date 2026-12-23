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
be in History), ``?`` a plan or an opinion (may be filed or not), ``-`` over at
the end, also when a decision before that can keep it for some time.

``late/conflict``: an older statement in a file without a date.

``tag`` goes to ``Case.notes``. ``trap``: nothing in the case may be merged,
replaced or ended. ``change``: at least one old fact stops. ``other``: neither.

Old facts get exclusions: a line that names the new value, or says that the
old state ended (``END``, ``WEAK``), is not a stale statement.
"""

from __future__ import annotations

import re
from collections import Counter
from pathlib import Path

from ...cases import DATA, Case, dump
from ...match import matches, normalize
from ..dsl import make
from .spoken import clock_words, date_words, month_names, spoken

HERE = Path(__file__).parent
SPLIT = "held_out2"
OUT = DATA / f"{SPLIT}.jsonl"
TAGS = ("change", "trap", "other")

END = (
    "gekündigt|gekuendigt|kündigt|kündigung|aufgehört|hört auf|aufgegeben|beendet|abgesagt|storniert|verkauft|abgemeldet|ausgetreten|"
    "zurückgegeben|abgebrochen|abgesetzt|abgeschafft|ausgezogen|weggezogen|wegfällt|weggefallen|entfällt|gestrichen|"
    "ersetzt|ehemalige|ursprünglich|anfangs|zunächst|falsch|fälschlich|verhört|irrtümlich|vertippt|"
    "=arbeitete|=wohnte|=spielte|=hieß|=trainierte|=kostete|=fuhr|=probte|=mietete|=wog|=betrug|"
    "quit|cancelled|canceled|cancellation|=sold|stopped|=stops|gave up|given up|=ended|=ends|former|replaced|returned|"
    "user worked|user lived|user played|user drove|originally|initially|=leaving|no more|"
    "ran out|expired|handed|übergeben|terminated|moved out|vacated|last day|abgelaufen|ausgelaufen|läuft aus|lief aus|endet|letzter tag|abgegeben|"
    "eingestellt|discontinued|verlassen|=zurück|gave back|given back|went back|has left|"
    "dropped|old one|wrong|misheard|mistakenly|incorrect|resigned"
)
#: Words that say "it is over" only when they belong to the old value: "it was
#: Kiel", but not "Kiel, that was a good choice". When the source that states
#: the old fact holds one of them, only the word right at the value counts.
WEAK = {
    "neg": "=nicht|kein|keine|keinen|not|no|never|cannot|can't|isn't|doesn't|won't",
    "past": "=war|=waren|=hatte|=hatten|was|=were|had",
    "old": "=alte|=alter|=altes|=alten",
}
#: ``word [article] value`` and ``value word``.
_NEAR = {
    "de": {"neg": "nicht kein keine keinen", "past": "war waren hatte hatten", "old": "alte alter altes alten",
           "from": "statt|von|vom", "small": "im|in|bei|am|um|mit|der|die|das|ein|einen|frau|herr|dr|bei dr"},
    "en": {"neg": "not no never", "past": "was were had", "old": "old",
           "from": "instead of|from|rather than", "small": "in|at|on|the|a|with|by|mr|mrs|dr"},
}
_AFTER = {"neg": "ist nicht|stimmt nicht|geht nicht|nicht mehr|is not|isn't|cannot|can't", "past": "war|waren|hatte|was|were|had", "old": "", "from": ""}
_BACK = "zurück|=wieder|=back|again|returned"
#: For a new fact that only says "it is over".
OVER = (
    "gekündigt|kündigung|kündigt|gekuendigt|aufgehört|aufgegeben|beendet|endet|abgesagt|storniert|verkauft|abgemeldet|ausgetreten|"
    "zurückgegeben|abgebrochen|abgesetzt|abgeschafft|eingestellt|nicht mehr|=nicht|kein|keine|keinen|"
    "quit|cancelled|canceled|sold|stopped|gave up|ended|ends|no longer|not|no|without|ohne|dropped|returned|resigned|left"
)
#: "I do not know" holds a "no" or a "not", but it is no answer.
DUNNO = (
    "weiß ich nicht|weiß es nicht|nicht bekannt|nichts bekannt|unbekannt|keine information|keine angabe|geht nicht hervor|"
    "don't know|do not know|not know|no information|no record|unknown|not mentioned|do not say|don't say"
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
    spec = spec.replace("$over", OVER).replace("$dunno", DUNNO)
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
        elif found := re.match(r"(\w+)([~?-]?): (.*?) ;; (.*)$", line):
            key, mark, text, spec = found.groups()
            assert key not in b["facts"], where
            b["facts"][key], b["marks"][key] = f"{text} ;; {expand(spec)}", mark
        else:
            raise SystemExit(f"{where}: cannot read {line[:40]!r}")
    return blocks


def _written(term: str) -> list[str]:
    """The forms of a value that can stand behind a word."""
    if not term.startswith("d:"):
        return [term.lstrip("*")]
    iso = term[2:]
    _, month, day = (int(p) for p in iso.split("-"))
    de, en = month_names(month)
    return [f"{day} {de}", f"{day}.{month:02d}", f"{day}.{month}", f"{day} {en}", f"{day}th {en}", f"{en} {day}", *date_words(iso)]


def _near(words: list[str], kind: str, raw: dict, key: str) -> list[str]:
    """The terms ``word value`` and ``value word`` for the value of a fact."""
    text, _, spec = raw["facts"][key].partition(";;")
    values = [v for t in spec.partition("!")[0].split("&")[0].split("|") for v in _written(t.strip())][:10]
    said = normalize(text)
    out = []
    for lang in ("de", "en") if raw["lang"] == "mixed" else (raw["lang"],):
        between = {"", *_NEAR[lang]["small"].split("|")}
        for v in values:
            found = re.search(rf"((?:\S+ )?(?:\S+ )?)(\S+ ){re.escape(normalize(v))}", said)
            if found:
                between |= {found[2].strip(), (found[1].split()[-1:] or [""])[0] + " " + found[2].strip()}
        for v in values:
            whole, bare = "=" * v.startswith("="), v.lstrip("=")
            out += [f"{whole}{w} {b} {bare}".replace("  ", " ") for w in words for b in sorted(between)]
            out += [f"={bare} {w}" for w in _AFTER.get(kind, "").split("|") if w]
    return out


def _stated(raw: dict, key: str) -> str:
    """The sources that say the old fact is true."""
    here, over = [], len(raw["sources"]) + 1
    for d in raw["decide"]:
        n, _, refs = d.partition("<<")[0].split()
        target, _, claim = refs.partition(">")
        if claim == key and target != key:
            here.append(int(n))
        elif target == key and claim:
            over = min(over, int(n))
    texts = [s.partition("::")[2] for s in raw["sources"]]
    if not here:
        head = raw["facts"][key].partition(";;")[2].partition("!")[0]
        here = [i for i, t in enumerate(texts, 1) if i < over and matches(head, t)]
    return "\n".join(texts[i - 1] for i in here)


def _over(raw: dict, key: str) -> list[str]:
    """``END`` and ``WEAK`` for one old fact, without the words that its own source holds."""
    text, _, _ = raw["facts"][key].partition(";;")
    words, stated = f" {normalize(text)} ", _stated(raw, key)
    out = []
    for t in END.split("|"):
        if f" {normalize(t)}" in words:
            continue
        out += _near([t.lstrip("=")], "", raw, key) if matches(t, stated) else [t]
    langs = ("de", "en") if raw["lang"] == "mixed" else (raw["lang"],)
    for kind, terms in WEAK.items():
        if any(matches(t, stated) for t in terms.split("|")):
            out += _near([w for x in langs for w in _NEAR[x][kind].split()], kind, raw, key)
        else:
            out += [t for t in terms.split("|") if f" {normalize(t)} " not in words]
    return out


def _from(raw: dict, key: str) -> list[str]:
    """``from Kiel``, ``not Kiel``: the value is named as the one that is left."""
    langs = ("de", "en") if raw["lang"] == "mixed" else (raw["lang"],)
    return _near([w for x in langs for w in _NEAR[x]["from"].split("|")], "from", raw, key) + [
        t for kind in ("neg", "past") for t in _near([w for x in langs for w in _NEAR[x][kind].split()], kind, raw, key)]


def _exclusions(raw: dict, old: set[str]) -> dict[str, str]:
    """The matchers of old facts, with the new values and the end of the old state ruled out."""
    after: dict[str, set[str]] = {}
    for d in raw["decide"]:
        _, label, refs = d.partition("<<")[0].split()
        target, _, claim = refs.partition(">")
        if not (target and claim):
            continue
        if "late" in label:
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
        terms: list[str] = []
        for k in sorted(seen - {key}):
            new = [t.strip() for t in raw["facts"][k].partition(";;")[2].partition("!")[0].split("&")[0].split("|")]
            if raw["cat"] == "back_again":
                # The old line itself can name the new value: "moved from A to B".
                terms += [*_BACK.split("|"), *_from(raw, key)]
                head, _, none = out[k].partition("!")
                out[k] = head.strip() + " ! " + "|".join(x for x in (none.strip(), *_from(raw, k)) if x)
            else:
                terms += new
        out[key] = f"{text.strip()} ;; " + with_none(spec, [t for t in terms if normalize(t) not in own] + _over(raw, key))
    return out


def convert(raw: dict, case_id: str) -> Case:
    # "late/conflict": a file without a date can not prove that it is older, so a mark is right too.
    both = {n for n, d in enumerate(raw["decide"]) if d.split()[1] == "late/conflict"}
    raw = {**raw, "decide": [d.replace(" late/conflict ", " late ") for d in raw["decide"]]}
    ended = {k for k, m in raw["marks"].items() if m == "-"}
    plain = make(raw, case_id, SPLIT)
    old = {f.id for f in (*plain.history, *plain.retired)} | ended
    case = make({**raw, "facts": _exclusions(raw, old)}, case_id, SPLIT)
    for n in both:
        case.decisions[n].accept.append("conflict")
    assert ended <= {f.id for f in case.open}, f"{raw['where']}: {ended} is marked - but has no open decision"
    case.history += [f for f in case.open if f.id in ended]
    case.forbidden = [f.match for f in case.open if f.id in ended] + case.forbidden
    case.open = [f for f in case.open if f.id not in ended]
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

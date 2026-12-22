"""Short form for one case.

sources   ``"v 2026-03-02 :: text"``; kind letter v/t/n/i/u, optional
          ``#id`` after the letter, optional ``THH:MM`` after the day.
          User actions: ``"u 2026-03-05 edit a :: new text"``,
          ``"u 2026-03-05 line home/car.md :: text"``,
          ``"u 2026-03-05 move a home/car.md ::"``,
          ``"u 2026-03-05 forget a ::"``, ``"u 2026-03-05 upkeep ::"``.
          ``"i 2026-03-05 undated :: text"``: a file that came on that day and
          does not say how old it is.
facts     ``{"a": "text ;; matcher"}``
decide    ``"2 replace a>b"``, ``"2 same a"``, ``"2 new >b"``,
          ``"2 replace/conflict a>b"``, ``"2 late a>b"`` (b is older than a),
          ``"2 edit a>b"`` (the user wrote b over a; not scored).
          ``"3 gone a>b"`` (the upkeep at source 3 retires a; not scored).
          ``"3 replace b>a"`` after ``"2 replace a>b"``: back to a.
          ``" << text"`` at the end sets the lookup text.
ask       ``"question ;; matcher"``, ``";; ?"`` for unknown,
          ``";; ~ reference"`` for the judge. ``@past `` in front: about the past.
"""

from __future__ import annotations

from ..cases import Case, Decision, FactSpec, Question, Src

_KIND = {"v": "voice", "t": "turn", "n": "note", "i": "import", "u": "user"}
#: 1-based positions inside a category that belong to the held-out split.
HELD_OUT = {3, 5, 8, 10}

RAW: list[dict] = []


def C(cat: str, lang: str, sources, facts=None, decide=(), ask=(), forbid=(), note="") -> None:
    RAW.append(dict(cat=cat, lang=lang, sources=sources, facts=facts or {}, decide=decide,
                    ask=ask, forbid=forbid, note=note))


def _source(line: str, case_id: str, n: int) -> Src:
    head, _, text = line.partition("::")
    parts = head.split()
    letter, _, sid = parts[0].partition("#")
    at = parts[1] if "T" in parts[1] else f"{parts[1]}T{8 + n:02d}:00"
    src = Src(_KIND[letter], sid or f"{case_id}-s{n}", at + ":00+00:00", text.strip())
    if parts[2:] == ["undated"]:
        src.undated = True
    elif len(parts) > 2:
        src.op = parts[2]
        if src.op == "line":
            src.path = parts[3]
        elif src.op != "upkeep":
            src.target = parts[3]
            src.path = parts[4] if len(parts) > 4 else ""
    return src


def _question(line: str) -> Question:
    q, _, spec = line.partition(";;")
    past = q.startswith("@past ")
    q, spec = q.removeprefix("@past ").strip(), spec.strip()
    if spec == "?":
        return Question(q, "unknown", past=past)
    if spec.startswith("~"):
        return Question(q, "judge", answer=spec[1:].strip(), past=past)
    return Question(q, "match", match=spec, past=past)


def make(raw: dict, case_id: str, split: str) -> Case:
    sources = [_source(s, case_id, i) for i, s in enumerate(raw["sources"], 1)]
    facts = {}
    for key, value in raw["facts"].items():
        text, _, spec = value.partition(";;")
        facts[key] = FactSpec(key, text.strip(), spec.strip())
    decisions, old, retired, free = [], set(), set(), set()
    erased = {s.target for s in sources if s.op == "forget"}
    for line in raw["decide"]:
        line, _, probe = line.partition("<<")
        n, label, refs = line.split()
        target, _, claim = refs.partition(">")
        if label == "edit":
            retired.add(target)
            continue
        if label == "gone":
            old.add(target)
            continue
        late = label == "late"
        accept = ["replace"] if late else label.split("/")
        if "same" in accept and claim and claim != target and "new" not in accept:
            accept.append("new")  # the old line stays, the new one comes
        if "new" in accept and raw["cat"] != "same_name" and "detail" not in accept:
            accept.append("detail")  # one line or two: both keep the fact
        if late:
            old.add(claim)
        elif "replace" in accept:
            (free if set(accept) & {"same", "detail", "new"} else old).add(target)
        if not late:
            old.discard(claim)
            if any(s.op == "forget" and s.target == claim for s in sources[: int(n) - 1]):
                erased.discard(claim)  # said again after the deletion
        source = sources[int(n) - 1]
        default = source.text if accept == ["same"] else facts[claim].text
        decisions.append(Decision(int(n), accept, target, claim, late, probe.strip() or default))
    for s in sources:
        if s.op == "move":
            facts[s.target].path = s.path
        elif s.op == "line":
            for f in facts.values():
                if f.text == s.text:
                    f.path = s.path
    return Case(
        id=case_id, category=raw["cat"], lang=raw["lang"], split=split, sources=sources,
        current=[f for k, f in facts.items() if k not in old | retired | free | erased],
        history=[f for k, f in facts.items() if k in old - retired],
        retired=[f for k, f in facts.items() if k in retired],
        open=[f for k, f in facts.items() if k in free - old - retired],
        erased=[f for k, f in facts.items() if k in erased],
        decisions=decisions,
        forbidden=[*(facts[k].match for k in facts if k in old | retired), *raw["forbid"]],
        questions=[_question(q) for q in raw["ask"]], notes=raw["note"],
    )

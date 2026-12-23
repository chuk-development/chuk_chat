"""The other memories: long spoken notes, a ZIP of files, and LoCoMo.

LoCoMo (Maharana et al., 2024, github.com/snap-research/locomo) is under
CC BY-NC 4.0. It is only read for this internal test. The file stays outside
of the repository."""

from __future__ import annotations

import json
import random
import re
from collections import defaultdict
from dataclasses import replace
from datetime import date, datetime, timedelta
from pathlib import Path

from ..pages import generate as english_pages
from .data import Corpus, Gold, Question, Spoken
from .world import CHATTER, Thing, World, _key_word, make_questions, spoken_day, term

TODAY = "2026-12-01"


def _heard(questions: list[Question], world: World) -> list[Question]:
    """The same questions for a memory that the ingest fills: a line is found
    by its words, not by its id."""
    thing_of = {f.id: t for t in world.first for f in t.facts}
    words: dict[str, str] = {}
    for t in world.first:
        for key, rows in t.by_key.items():
            if key == "filler":
                continue
            prop = {p.key: p for p in t.kind.props}.get(key)
            values = {"link": [t.person], "marker": [f"d:{t.days['marker'][0].isoformat()}"]}.get(key) or t.values[key]
            for row, value in zip(rows, values):
                told = value if value.startswith("d:") else " & ".join(value.split()) if key == "link" else term(value)
                words[row.id] = f"{_key_word(t.name)} & {told}"
                assert prop or key in ("link", "marker", "triple")
    return [
        replace(q, via="ingest", gold=tuple(Gold(g.text, match=words[g.id]) for g in q.gold if g.id in thing_of)) for q in questions
    ]


# -- long spoken notes ---------------------------------------------------------------------

_FILLERS = (*CHATTER, "Äh, ja genau.", "Also, wie soll ich sagen.", "Moment, da kommt gerade ein Radfahrer.", "Hm, was noch.", "Das nur so nebenbei.",
            "Ich lauf hier gerade durch den Park, deswegen das Rauschen.", "Na ja, jedenfalls.", "Ich red schon wieder zu viel.", "Wie auch immer.",
            "Gestern hab ich schlecht geschlafen, das merkt man vielleicht.", "Das Wetter ist heute auch nicht so der Hit.", "Ich glaub, der Akku ist gleich leer.",
            "Und dann dachte ich mir, das sprech ich lieber gleich ein.", "Sonst vergess ich das ja wieder alles.", "Ist halt so.", "Moment, ich muss kurz über die Straße.")


def _said(t: Thing, key: str, n: int, rng: random.Random) -> str:
    """One fact as the person says it, sometimes with a slip of the tongue."""
    k = t.kind
    if key == "link":
        return k.link.say.format(e=t.name, v=t.person)
    if key == "marker":
        return k.marker.say.format(e=t.name, v=spoken_day(t.days["marker"][0]))
    if key == "triple":
        return k.triple.say.format(e=t.name, v=t.values["triple"][n])
    prop = next(p for p in k.props if p.key == key)
    value = t.values[key][n]
    shown = value
    if value.isdigit() and rng.random() < 0.3:
        wrong = str(int(value) + rng.choice((-3, 4, 11, 20)))
        shown = f"{wrong}, äh nee, Quatsch, {value}"
    return (prop.now if n else prop.say).format(e=t.name, v=shown)


def notes(seed: int = 77, count: int = 12) -> Corpus:
    """Notes of four to eight minutes, spoken without a plan."""
    world = World(seed, {"person": 10, "auto": 3, "wohnung": 3, "praxis": 4, "projekt": 6, "reise": 4, "geraet": 4, "vertrag": 3}, per_thing=1, tag="N")
    questions, _, _ = make_questions(world, spoken=False)
    rng = random.Random(seed)
    parts: dict[int, list[str]] = defaultdict(list)
    for t in world.first:
        here = rng.randrange(count // 2)  # Most of one thing is told together ...
        for key, rows in t.by_key.items():
            for n in range(len(rows)):
                if key == "filler":
                    continue
                place = here if rng.random() < 0.6 else rng.randrange(count // 2)
                if n and key not in ("triple",):  # ... and a change comes later.
                    place = rng.randrange(count // 2, count)
                parts[place].append(_said(t, key, n, rng))
    # The first half would be much longer: spread what never changes.
    for place in range(count // 2):
        rng.shuffle(parts[place])
        half = len(parts[place]) // 3
        still = [s for s in parts[place] if "jetzt" not in s][:half]
        parts[place] = [s for s in parts[place] if s not in still]
        old = {p.say.format(e=t.name, v=t.values[p.key][0]) for t in world.first for p in t.kind.props if len(t.values.get(p.key, ())) == 2}
        for s in still:
            parts[place if s in old else count // 2 + place].append(s)
    sources = []
    for place in range(count):
        text = ["So, neue Notiz."]
        for s in parts[place]:
            text += rng.sample(_FILLERS, rng.randrange(1, 4))
            text.append(rng.choice(("Also, ", "Und ", "Ach, und ", "Dann noch: ", "")) + s + ".")
        text.append("So, das war's erst mal.")
        day = date(2026, 6, 1) + timedelta(days=14 * place)
        sources.append(Spoken("voice", f"note-{place + 1:02d}", f"{day}T18:10:00+02:00", " ".join(text)))
    return Corpus("notes", TODAY, sources=sources, questions=_heard(questions, world))


# -- a ZIP of files -----------------------------------------------------------------------------

PAGE = 2_500
_PROSE = (
    "Dazu gab es im Lauf der Jahre immer wieder Gespräche.", "Mehr ist dazu nicht bekannt.", "Das wurde an mehreren Stellen so festgehalten.",
    "Der Punkt kam später noch einmal kurz zur Sprache.", "Einzelheiten standen damals nicht im Vordergrund.", "Für den Alltag ist das selten wichtig, es wird aber gelegentlich gebraucht.",
    "Hier lohnt es sich, bei Rückfragen genau hinzusehen.", "Die Angabe stammt aus einem längeren Gespräch.", "Ob sich daran noch etwas ändert, ist offen.",
    "Der Nutzer hat das ohne besonderen Anlass erwähnt.",
)


def files(seed: int = 88, german: int = 110, english: int = 40) -> Corpus:
    """A summary of about 150 pages, as another assistant writes it."""
    world = World(seed, {"person": 12, "auto": 4, "wohnung": 4, "praxis": 5, "projekt": 7, "reise": 5, "geraet": 5, "vertrag": 4}, per_thing=26, tag="F")
    questions, _, _ = make_questions(world, spoken=False)
    rng = random.Random(seed)
    share = german * PAGE // len(world.first)
    texts: dict[str, list[str]] = defaultdict(list)
    for t in world.first:
        rows = []
        for f in t.facts:
            rows.append(f"Bis zum {spoken_day(date.fromisoformat(f.until))} galt: {f.text}" if f.past else f.text)
        rng.shuffle(rows)
        out, line = [f"## {t.title}\n"], ""
        spare = max(0, share - sum(len(r) + 1 for r in rows)) // max(1, len(rows))
        for r in rows:
            line += r + " "
            room = spare
            while room > 60:
                more = rng.choice(_PROSE)
                line += more + " "
                room -= len(more) + 1
            if rng.random() < 0.3:
                out.append(line.strip() + "\n")
                line = ""
        out.append(line.strip() + "\n")
        texts[t.kind.folder].append("\n".join(out))
    archive: dict[str, str] = {}
    for n, (folder, parts) in enumerate(texts.items()):
        for start in range(0, len(parts), 4):  # About ten pages in one file.
            head = f"# {folder.capitalize()}, Teil {start // 4 + 1}\n\n" + ("Stand: 2026-10-30\n\n" if n % 2 else "")
            archive[f"zusammenfassung/{folder}-{start // 4 + 1}.md"] = head + "\n".join(parts[start : start + 4])
    more = english_pages(english, seed=seed)
    for src in more.sources:
        archive[f"zusammenfassung/english/{src.id}"] = src.text
    asked = random.Random(seed).sample(more.current, min(40, len(more.current)))
    extra = [
        Question(f"file_en-{n:03d}", "file_en", "en", f"Which number belongs here: {f.text.replace(f.match, '...')}", "match", f.match, f.match,
                 (Gold(f.text, match=f.match),), "ingest")
        for n, f in enumerate(asked, 1)
    ]
    return Corpus("files", TODAY, files=archive, questions=[*_heard(questions, world), *extra])


# -- LoCoMo ------------------------------------------------------------------------------------------

LOCOMO_KINDS = {1: "several sessions", 2: "time", 3: "open domain", 4: "single fact", 5: "never said"}
FIRST_SAMPLE = 300


def _when(text: str) -> datetime:
    return datetime.strptime(text.strip(), "%I:%M %p on %d %B, %Y")


def _turn(turn: dict) -> str:
    shared = f" [shares a photo: {turn['blip_caption']}]" if turn.get("blip_caption") else ""
    return f"{turn['speaker']}: {' '.join(str(turn['text']).split())}{shared}"


def locomo(file: Path, seed: int = 1) -> tuple[list[Corpus], list[str]]:
    """``(one memory per conversation, all question ids in their order)``. The
    first 300 are 60 of each kind, drawn at random; the rest follows."""
    corpora: list[Corpus] = []
    by_kind: dict[int, list[str]] = defaultdict(list)
    for item in json.loads(file.read_text(encoding="utf-8")):
        name, talk = item["sample_id"], item["conversation"]
        turns: dict[str, tuple[str, str]] = {}
        sources = []
        last = datetime(1990, 1, 1)
        for n in sorted(int(k.split("_")[1]) for k, v in talk.items() if re.fullmatch(r"session_\d+", k) and v):
            when = _when(talk[f"session_{n}_date_time"])
            last = max(last, when)
            rows = [_turn(t) for t in talk[f"session_{n}"]]
            head = f"Chat between {talk['speaker_a']} and {talk['speaker_b']}, {when:%A} {when.day} {when:%B %Y}, {when:%H:%M}"
            ident = f"{name}-s{n:02d}"
            sources.append(Spoken("note", ident, when.strftime("%Y-%m-%dT%H:%M:00+00:00"), head + "\n\n" + "\n".join(rows), head))
            turns |= {t["dia_id"]: (row, ident) for t, row in zip(talk[f"session_{n}"], rows)}
        questions = []
        for i, q in enumerate(item["qa"]):
            found = [turns[k] for k in dict.fromkeys(f"D{int(a)}:{int(b)}" for e in q.get("evidence") or [] for a, b in re.findall(r"D:?(\d+):(\d+)", e)) if k in turns]
            kind = LOCOMO_KINDS[q["category"]]
            never = q["category"] == 5
            answer = f"This was never said. A wrong answer is: {q.get('adversarial_answer')}" if never else str(q["answer"])
            questions.append(Question(
                f"{name}:{i:03d}", kind, "en", q["question"], "unknown" if never else "judge", answer,
                gold=() if never else tuple(Gold(row, turn=row, source=ident) for row, ident in found), via="ingest"))
            by_kind[q["category"]].append(questions[-1].id)
        corpora.append(Corpus(f"locomo-{name}", (last + timedelta(days=1)).date().isoformat(), sources=sources, questions=questions, bulk=True))
    rng = random.Random(seed)
    first: list[str] = []
    rest: list[str] = []
    for kind in sorted(by_kind):
        rows = by_kind[kind]
        rng.shuffle(rows)
        cut = FIRST_SAMPLE // len(by_kind)
        first += rows[:cut]
        rest += rows[cut:]
    rng.shuffle(first)
    rng.shuffle(rest)
    return corpora, first + rest

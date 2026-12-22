"""A large summary of one person in Markdown files, as another assistant writes
it: undated, third person, many facts. It measures what an import of such a
ZIP costs. Every fact has a number of its own, so code can find it again."""

from __future__ import annotations

import random

from .cases import Case, FactSpec, Question, Src

#: Characters of one page.
PAGE = 2_500
PAGES_PER_FILE = 10
_WHO = ("The user", "The user's sister Wanda", "The user's partner Joris", "The user's father", "The user's friend Tilda",
        "The user's colleague Emre", "The user's neighbour Agnes", "The user's son Mika")
_WHAT = (
    ("Contracts", "{who} pays {n} euros a year for the {x} contract.", ("water", "phone", "legal insurance", "bike insurance", "newspaper", "allotment", "storage", "streaming")),
    ("Things", "{who} bought a {x} with the serial number {n}.", ("camera", "drill", "sewing machine", "tent", "printer", "amplifier", "heater", "telescope")),
    ("Places", "{who} has the locker {n} at the {x}.", ("station", "pool", "gym", "library", "theatre", "school", "harbour", "clinic")),
    ("Projects", "{who} has a budget of {n} euros for the {x} project.", ("garden", "kitchen", "attic", "film", "boat", "archive", "fence", "studio")),
    ("Club", "{who} is member number {n} of the {x} club.", ("chess", "rowing", "camera", "hiking", "radio", "dance", "judo", "bee")),
)
_FILLER = (
    "This was mentioned in passing and came up again later in the conversation.",
    "The assistant should keep this in mind when a related question comes up.",
    "No further details were given at that point.",
    "The tone of the exchange was relaxed.",
)


def generate(n_pages: int, seed: int = 11) -> Case:
    rng = random.Random(seed)
    numbers = rng.sample(range(10_000, 99_999), n_pages * 40)
    combos = [(w, k, x) for w in _WHO for k in range(len(_WHAT)) for x in _WHAT[k][2]]
    rng.shuffle(combos)
    sources, facts = [], []
    files = max(1, round(n_pages / PAGES_PER_FILE))
    limit = n_pages * PAGE // files
    place = 0
    for file in range(1, files + 1):
        text = f"# What I know about the user, part {file}\n"
        while len(text) < limit:
            text += f"\n## Section {len(text) // PAGE + 1}\n\n"
            for _ in range(6):
                # After the last combination a second thing of the kind comes.
                (who, kind, x), again = combos[place % len(combos)], place // len(combos)
                n = str(numbers[place])
                place += 1
                line = _WHAT[kind][1].format(who=who, x=(f"{('second', 'third', 'fourth', 'fifth')[min(again, 4) - 1]} " if again else "") + x, n=n)
                facts.append(FactSpec(f"p{place}", line, n))
                text += f"- {line}" + (f" {rng.choice(_FILLER)}" if rng.random() < 0.5 else "") + "\n"
        sources.append(Src("note", f"part-{file}.md", f"2026-06-01T08:{file % 60:02d}:00+00:00", text, undated=True))
    asked = rng.sample(facts, min(10, len(facts)))
    questions = [Question(f"Which number belongs to this: {f.text.replace(f.match, '...')}", "match", match=f.match) for f in asked]
    return Case(
        id=f"pages-{n_pages}", category="pages", lang="en", split="pages", sources=sources, current=facts, history=[],
        retired=[], open=[], decisions=[], forbidden=[], questions=questions, notes="generated",
    )

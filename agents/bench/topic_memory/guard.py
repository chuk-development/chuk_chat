"""The two similarity limits of ``topic_takeover``, on labelled pairs.

- ``SAME_SCORE``: after "forget this", a waiting statement that says the same
  is dropped. A miss brings a forgotten fact back. A false hit loses a fact
  that the user did not name.
- ``KNOWN_SCORE``: an old memory stays out of recall when the new memory knows
  something about it. A miss shows an outdated memory next to the right one.

    python -m topic_memory.guard --offline          # the word rule alone, no calls
    python -m topic_memory.guard --split dev        # with vectors; sweeps both limits
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
from dataclasses import dataclass
from pathlib import Path

SPLITS = ("dev", "held_out")
STEPS = [round(0.60 + 0.025 * n, 3) for n in range(15)]


@dataclass(frozen=True)
class Pair:
    rule: str  # same | known
    split: str
    first: str  # the forgotten statement; the old memory
    second: str  # the waiting statement; the newest fact
    hit: bool


#: (split, forgotten, says the same, says something else)
_SAME = (
    ("dev", "The user has a dog.", ["The user owns a dog.", "Der Nutzer hat einen Hund.", "There is a dog in the user's household."],
     ["The user has a dog named Rex.", "The dog has to go to the vet on Friday.", "The user is allergic to dogs.", "The user has a cat."]),
    ("dev", "Der Nutzer hat 4.000 Euro Schulden bei seinem Bruder.",
     ["Der Nutzer schuldet seinem Bruder 4000 Euro.", "The user owes their brother 4,000 euros."],
     ["Der Bruder des Nutzers wohnt in Ulm.", "Der Nutzer hat seinem Bruder ein Fahrrad geliehen.", "Der Nutzer spart 4000 Euro für ein Auto."]),
    ("dev", "The user takes sertraline for depression.",
     ["The user is on sertraline because of a depression.", "Der Nutzer nimmt Sertralin gegen Depressionen."],
     ["The user takes vitamin D every morning.", "The user's sister studies psychology.", "The user's pharmacy is on Kelp Street."]),
    ("dev", "Die Ex-Freundin des Nutzers heißt Svenja.",
     ["Svenja ist die Ex-Freundin des Nutzers.", "The user's ex-girlfriend is called Svenja."],
     ["Die Freundin des Nutzers heißt Paula.", "Svenja aus dem Chor hat am Montag Geburtstag.", "Der Nutzer hat eine Schwester."]),
    ("dev", "The user was fired from Colby & Finch in 2024.",
     ["Colby & Finch fired the user in 2024.", "The user lost the job at Colby & Finch in 2024."],
     ["The user worked at Colby & Finch as an accountant.", "The user started at Marlow Tea in 2025.", "Colby & Finch has its office in Hull."]),
    ("dev", "Der Nutzer wiegt 104 Kilo.", ["Das Gewicht des Nutzers ist 104 kg.", "The user weighs 104 kilos."],
     ["Der Nutzer will zehn Kilo abnehmen.", "Der Koffer des Nutzers wiegt 14 Kilo.", "Der Nutzer geht zweimal pro Woche schwimmen."]),
    ("held_out", "The user has a tattoo on the left shoulder.",
     ["There is a tattoo on the user's left shoulder.", "Der Nutzer hat ein Tattoo auf der linken Schulter."],
     ["The user's left shoulder hurts.", "The user's brother has a tattoo studio.", "The user has a scar on the right knee."]),
    ("held_out", "Der Nutzer ist durch das Abitur gefallen.",
     ["Der Nutzer hat das Abitur nicht bestanden.", "The user failed the Abitur."],
     ["Der Nutzer hat das Abitur in Kassel gemacht.", "Die Tochter des Nutzers macht 2027 Abitur.", "Der Nutzer hat eine Ausbildung zum Tischler."]),
    ("held_out", "The user is looking for a new flat.",
     ["The user is flat hunting.", "Der Nutzer sucht eine neue Wohnung."],
     ["The user's flat has 60 square metres.", "The user's flat is on the third floor.", "The user is looking for a new bike."]),
    ("held_out", "Die Mutter des Nutzers hat Parkinson.",
     ["Bei der Mutter des Nutzers wurde Parkinson festgestellt.", "The user's mother has Parkinson's."],
     ["Die Mutter des Nutzers wohnt in Fulda.", "Der Vater des Nutzers hat Diabetes.", "Die Mutter des Nutzers heißt Ingeborg."]),
)
#: (split, old memory, new facts about it, new facts about something else)
_KNOWN = (
    ("dev", "The user lives in Bremen.", ["The user moved to Trier in May.", "The user lives in Bremen-Vegesack."],
     ["The user works in Bremen.", "The user's parents live in Bremen.", "The user likes to cook."]),
    ("dev", "Der Nutzer fährt einen Seat Ibiza.", ["Das Auto des Nutzers ist jetzt ein Cupra Born.", "Der Nutzer hat den Seat Ibiza verkauft."],
     ["Der Nutzer fährt im Sommer nach Ibiza.", "Die Frau des Nutzers fährt einen Fiat.", "Der Nutzer hat eine Garage gemietet."]),
    ("dev", "The user is a teacher at Hollow Oak School.", ["The user now teaches at Pinegate College.", "The user left teaching and works as an editor."],
     ["The user's son goes to Hollow Oak School.", "The user is a volunteer at the library.", "The user drinks green tea."]),
    ("dev", "Der Nutzer isst kein Fleisch.", ["Der Nutzer isst seit Juni wieder Geflügel.", "Der Nutzer ernährt sich vegan."],
     ["Der Nutzer isst gern spät.", "Der Metzger des Nutzers schließt mittwochs früher.", "Der Nutzer backt sein Brot selbst."]),
    ("held_out", "The user's phone number ends in 4471.", ["The user has a new phone number that ends in 9032.", "The user's phone number ends in 4471 (mobile)."],
     ["The user's phone is a Pixel.", "The user's customer number ends in 4471.", "The user prefers text messages."]),
    ("held_out", "Die Tochter des Nutzers geht in die Kita Regenbogen.", ["Die Tochter des Nutzers ist jetzt in der ersten Klasse.", "Die Kita der Tochter heißt Regenbogen."],
     ["Der Sohn des Nutzers spielt Handball.", "Die Tochter des Nutzers mag Pferde.", "Der Nutzer arbeitet in einer Kita."]),
)


def pairs(split: str) -> list[Pair]:
    return [
        Pair(rule, where, first, text, hit)
        for rule, rows in (("same", _SAME), ("known", _KNOWN)) for where, first, yes, no in rows if where == split
        for hit, texts in ((True, yes), (False, no)) for text in texts
    ]


def table(name: str, limit: float, scored: list[tuple[Pair, float, bool]]) -> list[str]:
    """``scored``: the pair, its cosine, and if the word rule hits alone."""
    yes, no = [s for s in scored if s[0].hit], [s for s in scored if not s[0].hit]
    out = [f"## {name} (now {limit})", "", f"| Limit | Missed of {len(yes)} | Wrong of {len(no)} |", "|---|---|---|"]
    for step in sorted({*STEPS, limit}):
        missed = sum(not (words or score >= step) for _, score, words in yes)
        wrong = sum(words or score >= step for _, score, words in no)
        out.append(f"| {step}{' (now)' if step == limit else ''} | {missed} | {wrong} |")
    out += ["", "At the limit of now:"]
    for pair, score, words in scored:
        if (words or score >= limit) != pair.hit:
            why = "by words" if words else f"{score:.2f}"
            out.append(f"- {'missed' if pair.hit else 'wrong'} ({why}): {pair.first} / {pair.second}")
    return [*out, ""]


async def measure(split: str, embedder) -> str:  # noqa: ANN001 - None = offline
    from chuk_agents_runtime import topic_takeover as takeover
    from chuk_agents_runtime.topic_memory.index import pack

    chosen = pairs(split)
    texts = list(dict.fromkeys(t for p in chosen for t in (p.first, p.second)))
    vectors = dict(zip(texts, map(pack, await embedder.embed(texts)))) if embedder else {}

    def score(p: Pair) -> float:
        if not vectors:
            return -1.0
        return float(takeover.unpack(vectors[p.first]) @ takeover.unpack(vectors[p.second]))

    def words(p: Pair) -> bool:
        """The words decide alone. A vector that points away from the other
        one leaves only them; without vectors it is the rule for that."""
        if p.rule != "same":
            return False
        if not vectors:
            return takeover.matches(takeover.mark(p.first, None, "s"), p.second, None, "s")
        away = pack([-x for x in takeover.unpack(vectors[p.first])])
        return takeover.matches(takeover.mark(p.first, vectors[p.first], "s"), p.second, away, "s")

    lines = [f"# Forget guard on {split}{'' if vectors else ', words only'}", ""]
    for rule, limit in (("same", takeover.SAME_SCORE), ("known", takeover.KNOWN_SCORE)):
        rows = [(p, score(p), words(p)) for p in chosen if p.rule == rule]
        if vectors or rule == "same":
            lines += table(f"{rule.upper()}_SCORE", limit, rows)
    return "\n".join(lines)


async def _run(args: argparse.Namespace) -> int:
    from .llm import ApiClient, Budget, BudgetExceeded, Cache, Refused

    if args.offline:
        print(await measure(args.split, None))
        return 0
    results = Path(__file__).parent / "results"
    client = ApiClient(Budget(args.max_cost), cache=Cache(results / "cache.sqlite"))
    try:
        text = await measure(args.split, client)
    except BudgetExceeded as error:
        print(error, file=sys.stderr)
        return 4 if isinstance(error, Refused) else 2
    finally:
        await client.close()
    (results / f"guard-{args.split}.md").write_text(text, encoding="utf-8")
    print(text)
    return 0


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="python -m topic_memory.guard", description=__doc__.splitlines()[0])
    p.add_argument("--split", choices=SPLITS, default="dev")
    p.add_argument("--offline", action="store_true", help="only the word rule; no calls")
    p.add_argument("--max-cost", type=float, default=0.05)
    return asyncio.run(_run(p.parse_args(argv)))


if __name__ == "__main__":
    sys.exit(main())

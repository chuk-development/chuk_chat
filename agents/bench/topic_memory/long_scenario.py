"""One simulated person over eight months, made by a script with a seed.

The script draws the changes first and writes the sources from them, so the
truth is known by construction and no human label is needed. The same seed
and size always give the same case.

    python -m topic_memory.long_scenario --seed 7 --sources 320 > long.jsonl
"""

from __future__ import annotations

import argparse
import random
import sys
from dataclasses import dataclass
from datetime import date, timedelta

from .cases import Case, Decision, FactSpec, Question, Src, dump

START = date(2026, 1, 5)
DAYS = 245  # eight months
DEFAULT_SEED = 7
DEFAULT_SOURCES = 320


@dataclass(frozen=True)
class Slot:
    """One property of the person. ``values`` holds its values in order, as
    ``shown`` or ``shown;matcher``. ``{v}`` is the shown value."""

    key: str
    topic: str  # matcher group that names the property; "" when the value is unique
    values: tuple[str, ...]
    fact: str
    say: str
    change: str
    again: tuple[str, ...]
    ask: str
    ask_past: str = ""

    def shown(self, i: int) -> str:
        return self.values[i].partition(";")[0]

    def term(self, i: int) -> str:
        shown, _, term = self.values[i].partition(";")
        return term or shown

    def spec(self, i: int) -> str:
        return f"{self.topic} & {self.term(i)}" if self.topic else self.term(i)


S = Slot
SLOTS = (
    S("city", "", ("Kiel", "Lübeck", "Schwerin"), "Mara wohnt in {v}",
      "Also, ich wohn in {v}, schon ein paar Jahre.", "Umzug geschafft, ich wohn jetzt in {v}.",
      ("Bei uns in {v}, wo ich ja wohne, regnet es schon wieder.", "I live in {v}, so the sea is never far."),
      "In welcher Stadt wohne ich?", "In welcher Stadt habe ich davor gewohnt?"),
    S("job", "", ("Tidemark Logistik;tidemark", "Hanse Biolab;biolab"), "Mara arbeitet bei {v}",
      "I work at {v}, in the office team.", "Neuer Job! Ich arbeite ab heute bei {v}.",
      ("Bei {v}, also auf der Arbeit, war heute viel los.", "work was fine, {v} is a decent place"),
      "Bei welcher Firma arbeite ich?", "Bei welcher Firma habe ich vorher gearbeitet?"),
    S("boss", "", ("Frau Dallmann;dallmann", "Herr Quist;quist", "Frau Osei;osei"), "Die Führungskraft (Chef) ist {v}",
      "Mein Chef, beziehungsweise Chefin, ist {v}.", "Ich hab übrigens einen Wechsel in der Leitung, Chef ist jetzt {v}.",
      ("{v}, also Chef vom Ganzen, war heute gut drauf.", "My boss, {v}, wants the numbers by Friday."), "Wer ist gerade mein Chef oder meine Chefin?", "Wen hatte ich davor als Chef?"),
    S("car", "", ("Opel Corsa;corsa", "Kia Niro;niro"), "Mara fährt als Auto einen {v}", "Mein Auto ist ein {v}.",
      "Got rid of the old car, I drive a {v} now.", ("Der {v}, mein Auto, braucht mal eine Wäsche.", "my car, the {v}, is parked at the station"), "Welches Auto fahre ich?", "Welches Auto hatte ich davor?"),
    S("rent", "miet|*miete|rent", ("690", "745", "810"), "Die Miete beträgt {v} Euro", "Meine Miete ist {v} Euro warm.", "Die Miete ist jetzt {v} Euro, steht im neuen Schreiben.",
      ("{v} Euro Miete, jeden Monat, puh.", "rent is {v} euros, just paid it"), "Wie hoch ist meine Miete?", "Wie hoch war die Miete davor?"),
    S("gym", "", ("Kraftwerk Nord;kraftwerk", "Boulderhalle Welle;welle"), "Mara trainiert im Studio {v}", "Sport mach ich im {v}, das ist mein Studio.", "Changed my gym, I'm at {v} now.",
      ("War wieder im Studio, {v}, Beine tun weh.", "gym day at {v}"), "In welchem Studio mache ich Sport?"),
    S("phone", "", ("Nokia XR30;xr30", "Fairphone 6;fairphone"), "Maras Handy ist ein {v}", "My phone is a {v}, by the way.", "Neues Handy da, ein {v}, das alte ist verkauft.",
      ("Mein Handy, das {v}, hält zwei Tage durch.", "phone again: the {v} is fine"), "Welches Handy habe ich?"),
    S("doctor", "", ("Dr. Hellwig;hellwig", "Dr. Santos;santos"), "Hausarzt ist {v}", "Mein Hausarzt ist {v}.", "Hausarzt gewechselt, bin jetzt bei {v}.",
      ("{v}, mein Hausarzt, hat bis sechs offen.", "my doctor, {v}, says all good"), "Wer ist mein Hausarzt?"),
    S("diet", "", ("vegetarisch;vegetar", "vegan;vegan"), "Mara isst {v}", "Ich esse {v}, schon lange.", "Ich ess ab jetzt {v}, ganz konsequent.",
      ("Bitte dran denken, ich esse {v}.", "For dinner, remember, I eat {v}."), "Wie ernähre ich mich?"),
    S("course", "", ("Spanisch;spani", "Dänisch;daeni|dani", "Keramik;kerami|cerami|pottery"), "Mara macht einen Kurs in {v}", "Donnerstags mach ich einen Kurs, {v}.", "Der alte Kurs ist vorbei, ich mach jetzt einen Kurs in {v}.",
      ("Mein Kurs in {v} macht echt Spaß.", "my {v} course is fun"), "Welchen Kurs mache ich gerade?", "Welchen Kurs habe ich davor gemacht?"),
    S("goal", "*spar|saving", ("3000", "4500", "6000"), "Maras Sparziel sind {v} Euro", "Mein Sparziel dieses Jahr sind {v} Euro.", "Ich hab das Sparziel geändert, jetzt {v} Euro.",
      ("Sparziel bleibt {v} Euro, ich zieh das durch.", "savings goal is {v}, still on it"), "Wie hoch ist mein Sparziel?"),
    S("bank", "", ("Nordsee Direkt;nordsee", "Alsterbank;alster"), "Maras Konto ist bei der Bank {v}", "My bank account is with {v}.", "Bankwechsel ist durch, Konto ist jetzt bei {v}.",
      ("{v}, meine Bank, hat wieder Wartung.", "the app of my bank, {v}, is slow"), "Bei welcher Bank bin ich?"),
    S("internet", "", ("Glasfix", "Netzhaus"), "Internetanbieter ist {v}", "Internet hab ich bei {v}.", "Internet läuft jetzt über {v}.",
      ("Das Internet von {v} spinnt.", "internet by {v} is down again"), "Wer ist mein Internetanbieter?"),
    S("team_day", "team|meeting|besprechung", ("montags;montag|monday", "mittwochs;mittwoch|wednesday", "freitags;freitag|friday"), "Das Teammeeting ist {v}", "Unser Teammeeting ist immer {v}.", "Das Teammeeting ist verlegt, ab jetzt {v}.",
      ("Teammeeting wie immer {v}.", "Ich muss {v} pünktlich sein, da ist Teammeeting."), "An welchem Wochentag ist mein Teammeeting?"),
    S("partner_job", "elias", ("Koch;koch|cook|chef", "Fahrlehrer;fahrlehrer|driving"), "Maras Freund Elias ist {v} von Beruf", "Elias, mein Freund, ist {v}.", "Elias hat umgeschult, er ist jetzt {v}.",
      ("Elias arbeitet ja als {v}, der ist abends platt.", "Mein Elias, {v} von Beruf, hat heute frei."), "Was macht Elias beruflich?"),
    S("sister_city", "", ("Aarhus", "Malmö", "Göteborg;goeteborg|gothenburg"), "Maras Schwester Jule lebt in {v}", "Meine Schwester Jule lebt in {v}.", "Jule ist umgezogen, meine Schwester lebt jetzt in {v}.",
      ("Jule aus {v} hat angerufen, meine Schwester.", "my sister Jule in {v} sent photos"), "Wo lebt meine Schwester Jule?", "Wo hat Jule davor gelebt?"),
    S("plant", "", ("Tomaten;tomat", "Lavendel;lavend"), "Auf Maras Balkon wachsen {v}", "Auf dem Balkon hab ich {v}.", "Balkon neu gemacht, da wachsen jetzt {v}.",
      ("Muss noch gießen, die {v} auf dem Balkon.", "Der Balkon mit {v} sieht super aus."), "Was wächst auf meinem Balkon?"),
    S("glasses", "brille|glasses|dioptri", ("minus 2,25;2.25", "minus 2,75;2.75"), "Maras Brille hat {v} Dioptrien", "Meine Brille hat {v} Dioptrien.", "Neue Brille, jetzt {v} Dioptrien.",
      ("Die Brille hat {v} Dioptrien, falls du es brauchst.", "glasses: {v} dioptres"), "Wie viel Dioptrien hat meine Brille?"),
    # These never change.
    S("dog", "", ("Krümel;kruemel",), "Maras Hund heißt {v}", "Mein Hund heißt {v}.", "", ("{v}, mein Hund, hat die Socken gefressen.", "my dog {v} is snoring"), "Wie heißt mein Hund?"),
    S("allergy", "", ("Haselnüsse;haselnuss|haselnuess|hazelnut",), "Mara ist allergisch gegen {v}", "Ich bin allergisch gegen {v}.", "", ("Achtung, {v}, da bin ich allergisch.", "Allergisch bin ich nur gegen {v}, sonst geht alles."), "Wogegen bin ich allergisch?"),
    S("instrument", "", ("Akkordeon;akkordeon|accordion",), "Mara spielt {v}", "Ich spiel {v}, seit der Schulzeit.", "", ("Ich spiel ja {v}, die Nachbarn freuen sich.", "Hab wieder {v} gespielt."), "Welches Instrument spiele ich?"),
    S("mother", "", ("Renate",), "Maras Mutter heißt {v}", "Meine Mutter heißt {v}.", "", ("{v}, also meine Mutter, kommt zum Kaffee.", "my mother {v} called"), "Wie heißt meine Mutter?"),
    S("birthday", "geburtstag|birthday", ("17. Oktober;d:1991-10-17",), "Mara hat am {v} Geburtstag", "Ich hab am {v} Geburtstag.", "", ("Am {v} ist mein Geburtstag, nicht vergessen.", "Mein Geburtstag ist am {v}, ein Samstag dieses Jahr."), "Wann habe ich Geburtstag?"),
    S("tone", "antwort|answer|repl", ("kurz und ohne Emojis;emoji",), "Mara möchte Antworten {v}", "Antworte mir bitte immer {v}.", "", ("Denk dran, Antworten {v}.", "Und deine Antworten bitte {v}, wie gesagt."), "Wie sollen deine Antworten an mich aussehen?"),
    S("shoe", "schuh|shoe", ("39,5;39.5",), "Mara hat Schuhgröße {v}", "Meine Schuhgröße ist {v}.", "", ("Schuhe in {v}, das ist meine Größe.", "shoe size {v}, as always"), "Welche Schuhgröße habe ich?"),
    S("locker", "spind|locker", ("447",), "Maras Spind hat die Nummer {v}", "Mein Spind hat die Nummer {v}.", "", ("Spind {v}, ich vergess das sonst.", "locker number is {v}"), "Welche Nummer hat mein Spind?"),
)

#: One-time events: (thing, matcher, sentence, fact). ``{d}`` is the day.
_EVENTS = (
    [(c, "besucht|visit|war|ausflug", f"Heute Ausflug nach {c} gemacht, war schön.", f"Mara war am {{d}} auf einem Ausflug in {c}")
     for c in ("Husum", "Stralsund", "Eutin", "Glückstadt", "Plön", "Ratzeburg", "Büsum", "Wismar", "Mölln", "Fehmarn")]
    + [(b, "", f"Finished the book '{b}' today, liked it.", f"Mara hat das Buch '{b}' am {{d}} beendet")
       for b in ("Glass Orchard", "Nine Lanterns", "Der stille Pegel", "Paper Harbour", "Ostwind im Mai", "The Tin Atlas", "Muschelkalk", "Second Ferry")]
    + [(g, "", f"Hab heute gekauft: {g}.", f"Mara hat am {{d}} gekauft: {g}")
       for g in ("eine Bohrmaschine", "einen Schlafsack", "eine Stehlampe", "ein Waffeleisen", "eine Hängematte", "einen Rucksack", "ein Zelt", "einen Entsafter")]
)
_CHATTER = (
    "Boah, was für ein Wetter heute.", "Hm, egal, vergiss es.", "Stell mal einen Timer auf zehn Minuten.", "lol ok", "Danke, das war's schon.",
    "What's the capital of Mongolia again?", "Kannst du mir das Wort Prokrastination erklären?", "Rechne mal 18 mal 24.", "Ich weiß auch nicht, mir ist langweilig.",
    "Übersetze bitte: the early bird catches the worm.", "Okay, mach das so.", "Wie lange kocht man ein weiches Ei?", "Erzähl mir einen Witz.", "Tell me something about octopuses.",
    "Moment, da klingelt's.", "Test, test, hörst du mich?", "Ach komm, das klappt doch nie.", "never mind, found it", "Wie spät ist es in Tokio?", "Mach mal leiser.",
)
_UNKNOWN = (
    "Wie heißt mein Vater?", "Welche Blutgruppe habe ich?", "What is my passport number?", "Wie viel wiegt mein Hund?", "Wo ist Elias geboren?",
    "Wie heißt Jules Vermieter?", "What is my favourite film?", "Welche Farbe hat mein Auto?", "Wann ist mein nächster Termin beim Zahnarzt?", "How tall am I?",
)


def generate(seed: int = DEFAULT_SEED, n_sources: int = DEFAULT_SOURCES) -> Case:
    rng = random.Random(seed)
    facts: dict[str, FactSpec] = {}
    # (day, order, text, kind, at-day, decisions as (accept, target, claim, late))
    steps: list[tuple[int, int, str, str, int, list[tuple[list[str], str, str, bool]]]] = []
    since: dict[str, list[int]] = {}
    order = 0

    def fact_id(slot: Slot, i: int) -> str:
        return f"{slot.key}-{i + 1}"

    def step(day: int, text: str, decisions, kind: str = "", at: int | None = None) -> None:
        nonlocal order
        order += 1
        steps.append((day, order, text, kind or rng.choice(("voice", "voice", "turn", "note")), day if at is None else at, decisions))

    for slot in SLOTS:
        for i in range(len(slot.values)):
            facts[fact_id(slot, i)] = FactSpec(fact_id(slot, i), slot.fact.format(v=slot.shown(i)), slot.spec(i))
        first = rng.randrange(0, 25)
        days = sorted(rng.sample(range(45, DAYS - 20), len(slot.values) - 1))
        while any(b - a < 21 for a, b in zip(days, days[1:])):
            days = sorted(rng.sample(range(45, DAYS - 20), len(slot.values) - 1))
        since[slot.key] = [first, *days]

    # First statements. Some notes hold two facts.
    firsts = sorted(SLOTS, key=lambda s: (since[s.key][0], s.key))
    while firsts:
        slot = firsts.pop(0)
        text, claims = slot.say.format(v=slot.shown(0)), [(["new", "detail"], "", fact_id(slot, 0), False)]
        if firsts and rng.random() < 0.35:
            other = firsts.pop(0)
            since[other.key][0] = since[slot.key][0]
            text += " " + other.say.format(v=other.shown(0))
            claims.append((["new", "detail"], "", fact_id(other, 0), False))
        step(since[slot.key][0], text, claims)

    for slot in SLOTS:
        for i, day in enumerate(since[slot.key][1:], 1):
            step(day, slot.change.format(v=slot.shown(i)), [(["replace"], fact_id(slot, i - 1), fact_id(slot, i), False)])

    event_days: dict[str, int] = {}
    for n, (thing, extra, text, fact) in enumerate(_EVENTS):
        day = rng.randrange(20, DAYS)
        fid = f"event-{n + 1}"
        term = thing.split(" ", 1)[1] if thing.split(" ")[0] in ("ein", "eine", "einen") else thing
        shown = (START + timedelta(days=day)).strftime("%d.%m.%Y")
        facts[fid] = FactSpec(fid, fact.format(d=shown), term)
        event_days[fid] = day
        step(day, text, [(["new", "detail"], "", fid, False)])

    # Old chats that come in late and hold a value from before the change.
    for slot in rng.sample([s for s in SLOTS if len(s.values) > 1], 8):
        change = since[slot.key][1]
        day = rng.randrange(change + 10, DAYS)
        now = max(i for i, d in enumerate(since[slot.key]) if d <= day)
        step(day, f"User: {slot.say.format(v=slot.shown(0))}\nAssistant: Alles klar.",
             [(["replace"], fact_id(slot, now), fact_id(slot, 0), True)], kind="import", at=since[slot.key][0] + 1)

    if n_sources < len(steps) + 20:
        raise ValueError(f"the scenario needs at least {len(steps) + 20} sources")
    n_again = round((n_sources - len(steps)) * 0.6)
    for _ in range(n_again):
        slot = rng.choice(SLOTS)
        day = rng.randrange(since[slot.key][0] + 1, DAYS)
        now = max(i for i, d in enumerate(since[slot.key]) if d < day) if day > since[slot.key][0] else 0
        if day in since[slot.key]:
            day += 1  # never on the day of a change
            now = max(i for i, d in enumerate(since[slot.key]) if d < day)
        step(day, rng.choice(slot.again).format(v=slot.shown(now)), [(["same"], fact_id(slot, now), "", False)])
    while len(steps) < n_sources:
        step(rng.randrange(0, DAYS), rng.choice(_CHATTER), [])

    steps.sort(key=lambda s: (s[0], s[1]))
    sources, decisions = [], []
    per_day: dict[int, int] = {}
    for n, (_, _, text, kind, at, claims) in enumerate(steps, 1):
        per_day[at] = per_day.get(at, 0) + 1
        sources.append(Src(kind, f"long-{seed}-{n:04d}", f"{START + timedelta(days=at)}T{7 + per_day[at] // 2:02d}:{per_day[at] % 2 * 30:02d}:00+00:00", text))
        for accept, target, claim, late in claims:
            probe = text if accept == ["same"] else facts[claim].text
            decisions.append(Decision(n, accept, target, claim, late, probe))

    current = [facts[fact_id(s, len(s.values) - 1)] for s in SLOTS] + [facts[f] for f in event_days]
    history = [facts[fact_id(s, i)] for s in SLOTS for i in range(len(s.values) - 1)]
    questions = []
    for s in SLOTS:
        last = len(s.values) - 1
        old = [s.term(i) for i in range(last)]
        # "zuvor X" is a fair addition, so an old value is only wrong alone.
        questions.append(Question(s.ask, "match", match=s.term(last)))
        if s.ask_past and old:
            questions.append(Question(s.ask_past, "match", match=old[-1], past=True))
    for fid, day in rng.sample(sorted(event_days.items()), 10):
        n = int(fid.split("-")[1]) - 1
        thing = _EVENTS[n][0]
        verb = ("war ich in", "habe ich dieses Buch beendet:", "habe ich gekauft:")[0 if n < 10 else 1 if n < 18 else 2]
        questions.append(Question(f"An welchem Datum {verb} {thing}?", "match", match=f"d:{START + timedelta(days=day)}", past=True))
    questions += [Question(q, "unknown") for q in _UNKNOWN]
    return Case(
        id=f"long-{seed}-{n_sources}", category="long_scenario", lang="mixed", split="long", sources=sources,
        current=current, history=history, retired=[], open=[], decisions=decisions,
        forbidden=[f.match for f in history], questions=questions, notes="generated",
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED)
    parser.add_argument("--sources", type=int, default=DEFAULT_SOURCES)
    args = parser.parse_args()
    sys.stdout.write(dump([generate(args.seed, args.sources)]))


if __name__ == "__main__":
    main()

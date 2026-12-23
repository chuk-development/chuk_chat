"""One fictional person over twelve years: up to 20,000 facts, made with a seed.

Each thing in the life (a car, a flat, a doctor, a person, a project, a trip,
a device, a contract) has one topic file. All things of a kind have the same
properties, so the memory is full of facts that look alike. The first things
hold everything that is asked about. A larger memory has the same first things
and more others, so the same questions run on every size.
"""

from __future__ import annotations

import random
from collections.abc import Iterator
from dataclasses import dataclass, field
from datetime import date, timedelta

from .data import BaseFact, Corpus, Gold, Question, Spoken

TODAY = "2026-12-01"
FIRST, LAST = date(2014, 2, 1), date(2026, 10, 20)
SEED = 20261223


# -- words ------------------------------------------------------------------------

FIRST_NAMES = (
    "Anna Anne Anja Annika Jan Jens Jonas Johannes Lena Lene Lea Leah Marie Maria Marina Marlene Tim Timo Tom Thomas "
    "Katrin Katja Karin Karla Stefan Steffen Sven Swen Nora Nele Nina Paul Paula Pauline Felix Fabian Ole Olaf Oskar "
    "Ida Ines Inga Ralf Rolf Rainer Heike Heidi Helga Bernd Benno Bjarne").split()
LAST_NAMES = (
    "Berger Bergner Bergmann Meier Meyer Maier Mayer Schmidt Schmitt Schmied Hofmann Hoffmann Hofer Peters Petersen "
    "Petermann Krause Krauss Kraus Lange Langer Langner Brandt Brand Brandes Wolf Wolff Wulf Vogt Voigt Vogel").split()
TOWNS = (
    "Husum Eutin Ratzeburg Wismar Celle Goslar Fulda Marburg Siegen Trier Speyer Worms Aalen Passau Bautzen Zittau "
    "Zwickau Jena Weimar Gotha Dessau Stendal Schwedt Cottbus Emden Leer Verden Soest Unna Bocholt Kleve Neuss Bamberg "
    "Coburg Ansbach Lindau Kempten Singen Lahr Bruchsal").split()
FAR = (
    "Lissabon Porto Sevilla Bergen Turku Riga Tallinn Krakau Triest Palermo Split Dubrovnik Izmir Haifa Tromsø Uppsala "
    "Aarhus Gent Lille Nantes Toulouse Cardiff Galway Cork Bilbao Valencia Bologna Verona Ljubljana Zagreb").split()
_HEADS = "Al Bor Cor Dal Elm Fal Gor Hal Ilm Jor Kal Lor Mar Nor Ost Pal Quer Ros Sol Tal Ur Vel Wes Zir".split()
_TAILS = "bach berg dorf feld hof kamp mark stein tann wald werk brück gard heim lund sund".split()
CARS = (
    "Skoda Octavia|Opel Zafira|Ford Focus|Seat Leon|Mazda CX-5|Fiat Panda|Volvo V60|Peugeot 308|Toyota Yaris|Kia Ceed|"
    "Dacia Jogger|Honda Jazz|Renault Kangoo|Audi A3|Skoda Fabia|Opel Astra").split("|")
STREETS = (
    "Lindenstraße 14|Lindenweg 41|Hafenstraße 7|Bergstraße 22|Talstraße 9|Gartenweg 3|Mühlenweg 18|Ringstraße 60|"
    "Kirchgasse 5|Seestraße 33|Birkenallee 12|Marktplatz 2").split("|")
FIELDS = (
    "Orthopädie|Zahnmedizin|Augenheilkunde|Hautheilkunde|Kardiologie|HNO|Neurologie|Allgemeinmedizin|Urologie|"
    "Radiologie|Physiotherapie|Allergologie|Kieferorthopädie|Pneumologie").split("|")
PROJECTS = [f"{a}{b}" for a in "Nord Süd Ost West Mond Stern Silber Blau Morgen Winter".split()
            for b in "licht wind stern pfad brücke anker feder segel".split()]
DEVICES = (
    "ThinkPad T14|ThinkPad T14s|ThinkPad X13|Pixel 6|Pixel 7a|Pixel 9|Galaxy Tab S8|Galaxy S21|Brother HL-2350|"
    "Brother DCP-L3550|Canon EOS R10|Canon EOS 250D|Bosch GSR 18|Bosch PSB 750|Sonos One|Sonos Beam|Kindle Oasis|"
    "Garmin Edge 530|Garmin Fenix 6|Fritzbox 7590|Fritzbox 6690|Synology DS220|Synology DS923|LG 27UL850|Dell U2723|"
    "Miele WCD330|Miele G7110|Siemens EQ6|Roomba i7|Dyson V11|Philips Hue Bridge|Raspberry Pi 4|Raspberry Pi 5|"
    "Logitech MX Keys|Logitech MX Master|Nikon Z50|Bose QC45|Sony WH-1000XM4|Makita DHP484|Stihl MSA 120").split("|")
CONTRACTS = (
    "Stromvertrag Gasvertrag Handyvertrag Internetvertrag Hausratversicherung Haftpflichtversicherung "
    "Rechtsschutzversicherung Zahnzusatzversicherung Fitnessvertrag Zeitungsabo Musikabo Filmabo Lagerraum Kleingarten "
    "Bausparvertrag Depotvertrag Kreditkarte Leasingvertrag Unfallversicherung Reiseversicherung Fahrradversicherung "
    "Cloudspeicher Carsharing Bibliotheksausweis Sportverein Schließfach Wartungsvertrag Hosting Domainvertrag "
    "Wasservertrag").split()
DISHES = (
    "Linsencurry Kürbisrisotto Zwiebelkuchen Fischfrikadellen Ofengemüse Käsespätzle Pilzragout Reibekuchen Kartoffelgratin "
    "Spargelquiche Erbsensuppe Rinderrouladen Auberginenauflauf Maultaschen Matjes Schupfnudeln Tomatentarte Grünkohl "
    "Kichererbseneintopf Labskaus").split()
GIFTS = (
    "einen Füller|eine Teekanne|ein Fernglas|einen Wollschal|eine Hängematte|ein Kochmesser|einen Globus|eine Taschenlampe|"
    "ein Schachspiel|einen Bildband|eine Gießkanne|ein Radio|einen Rucksack|eine Armbanduhr|ein Waffeleisen|einen Regenschirm|"
    "eine Schallplatte|ein Puzzle|einen Kaktus|eine Stehlampe|ein Teleskop|einen Korkenzieher|eine Picknickdecke|ein Tagebuch").split("|")
PETS = "Krümel Balu Mogli Filou Pepper Nacho Keks Oreo Socke Pixel Bruno Lotti Zorro Momo Yuki Tapsi Rudi Flocke Muffin Kalle".split()
COLORS = "petrol weinrot senfgelb mintgrün anthrazit kupfern lavendelfarben olivgrün türkis cremeweiß".split()


class Words:
    """Values without repeats, as long as the pool lasts."""

    def __init__(self, rng: random.Random) -> None:
        self.rng = rng
        self._pools: dict[str, list[str]] = {}
        self._numbers: set[int] = set()

    def pick(self, name: str, pool: tuple | list) -> str:
        left = self._pools.get(name)
        if not left:
            left = self._pools[name] = list(pool)
            self.rng.shuffle(left)
        return left.pop()

    def number(self, low: int, high: int) -> int:
        for _ in range(50):
            n = self.rng.randrange(low, high)
            if n not in self._numbers and n % 100 and not 1900 < n < 2100:
                break
        self._numbers.add(n)
        return n

    def firm(self) -> str:
        return self.pick("firm", [a + b for a in _HEADS for b in _TAILS])

    def day(self, low: date = FIRST, high: date = LAST) -> date:
        return low + timedelta(days=self.rng.randrange(max(1, (high - low).days)))


MONTHS = "Januar Februar März April Mai Juni Juli August September Oktober November Dezember".split()


def spoken_day(d: date, *, year: bool = True) -> str:
    return f"{d.day}. {MONTHS[d.month - 1]}" + (f" {d.year}" if year else "")


# -- what a kind of thing has ---------------------------------------------------------


@dataclass(frozen=True)
class Prop:
    """One property. ``{e}`` is the thing, ``{v}`` the value. ``say`` is how
    the person says it, ``now`` how they say that it changed."""

    key: str
    fact: str
    say: str
    ask: str
    ask_en: str
    value: str  # which value, see ``World.value``
    now: str = ""
    before: str = ""


@dataclass(frozen=True)
class Kind:
    name: str
    folder: str
    summary: str
    props: tuple[Prop, ...]
    link: Prop  # its value is a person
    marker: Prop  # one event; the question is about its day
    triple: Prop  # three events; the question wants all three values
    filler: tuple[str, ...]


P = Prop
KINDS: dict[str, Kind] = {k.name: k for k in (
    Kind("auto", "autos", "Auto des Nutzers: Kauf, Werkstatt, Versicherung, Fahrten.", (
        P("preis", "Der {e} des Nutzers hat beim Kauf {v} Euro gekostet.", "für den {e} hab ich beim Kauf {v} Euro bezahlt",
          "Was habe ich beim Kauf für den {e} bezahlt?", "How much did I pay for the {e}?", "euro5"),
        P("versicherung", "Der {e} des Nutzers ist bei der {v} Versicherung versichert.", "der {e} ist bei der {v} Versicherung versichert",
          "Bei welcher Versicherung ist mein {e}?", "Which company insures my {e}?", "firm",
          "der {e} ist jetzt bei der {v} Versicherung, ich hab gewechselt", "Bei welcher Versicherung war mein {e} vorher?"),
        P("werkstatt", "Der {e} des Nutzers wird in der Werkstatt {v} gewartet.", "mit dem {e} geh ich immer in die Werkstatt {v}",
          "In welche Werkstatt bringe ich den {e}?", "Which garage services my {e}?", "firm",
          "mit dem {e} fahr ich ab jetzt in die Werkstatt {v}, die alte hat zugemacht", "In welcher Werkstatt war der {e} früher?"),
        P("stellplatz", "Der {e} des Nutzers steht auf dem Stellplatz {v}.", "der {e} steht auf Stellplatz {v}",
          "Welche Nummer hat der Stellplatz vom {e}?", "What is the number of the parking space of the {e}?", "number3"),
        P("dachbox", "Die Dachbox für den {e} ist von der Marke {v}.", "die Dachbox für den {e} ist von {v}",
          "Von welcher Marke ist die Dachbox für den {e}?", "What brand is the roof box of the {e}?", "firm"),
    ),
        P("kaeufer", "Der Nutzer hat den {e} an {v} verkauft.", "den {e} hab ich an {v} verkauft", "die Person, die mir den {e} abgekauft hat", "", "person"),
        P("zahnriemen", "Beim {e} wurde am {v} der Zahnriemen gewechselt.", "beim {e} haben sie am {v} den Zahnriemen gewechselt",
          "An welchem Tag wurde beim {e} der Zahnriemen gewechselt?", "On which day was the timing belt of the {e} replaced?", "day"),
        P("beule", "Der Nutzer hatte mit dem {e} einen Blechschaden in {v}.", "mit dem {e} hatte ich mal einen Blechschaden in {v}",
          "In welchen drei Orten hatte ich mit dem {e} einen Blechschaden?", "", "town"),
        ("Am {d} hat der Nutzer den {e} für {n} Euro vollgetankt, in {t}.", "Der {e} hatte am {d} einen Kilometerstand von {m}.",
         "{p} hat am {d} den {e} ausgeliehen und in {t} abgestellt.", "Die Inspektion des {e} am {d} hat {n} Euro gekostet.",
         "Am {d} war beim {e} eine Lampe defekt, der Austausch hat {n} Euro gekostet.", "Mit dem {e} ist der Nutzer am {d} von {t} nach {u} gefahren.",
         "Für den {e} hat der Nutzer am {d} neue Fußmatten für {n} Euro gekauft.", "Der Nutzer hat am {d} mit dem {e} in {t} einen Strafzettel über {n} Euro bekommen.",
         "Am {d} hat {p} beim Reifenwechsel am {e} geholfen.", "Der TÜV-Termin des {e} am {d} war in {t}, Gebühr {n} Euro.")),
    Kind("wohnung", "wohnen", "Wohnung des Nutzers: Miete, Vermieter, Reparaturen, Nachbarn.", (
        P("miete", "Die Miete der {e} beträgt {v} Euro.", "die Miete in der {e} ist {v} Euro", "Wie hoch ist die Miete in der {e}?",
          "How high is the rent of the {e}?", "euro3", "die Miete in der {e} ist jetzt {v} Euro, da kam ein Schreiben", "Wie hoch war die Miete in der {e} davor?"),
        P("internet", "Den Internetanschluss der {e} liefert {v}.", "das Internet in der {e} kommt von {v}", "Von welchem Anbieter kommt das Internet in der {e}?",
          "Who provides the internet in the {e}?", "firm", "das Internet in der {e} kommt jetzt von {v}", "Von wem kam das Internet in der {e} vorher?"),
        P("zaehler", "Der Stromzähler der {e} hat die Nummer {v}.", "der Stromzähler in der {e} hat die Nummer {v}", "Welche Nummer hat der Stromzähler in der {e}?",
          "What is the number of the electricity meter in the {e}?", "number5"),
        P("kaution", "Die Kaution für die {e} war {v} Euro.", "für die {e} hab ich {v} Euro Kaution hinterlegt", "Wie viel Kaution habe ich für die {e} hinterlegt?",
          "How big was the deposit for the {e}?", "euro4"),
        P("kueche", "Die Küche in der {e} ist {v} gestrichen.", "die Küche in der {e} hab ich {v} gestrichen", "In welcher Farbe ist die Küche in der {e} gestrichen?",
          "What colour is the kitchen in the {e}?", "color"),
    ),
        P("vermieter", "Vermietet wird die {e} von {v}.", "die {e} vermietet mir {v}", "die Person, die mir die {e} vermietet", "", "person"),
        P("rohrbruch", "In der {e} gab es am {v} einen Rohrbruch.", "in der {e} hatten wir am {v} einen Rohrbruch", "Wann war der Rohrbruch in der {e}?",
          "When did the pipe burst in the {e}?", "day"),
        P("nachbar", "Ein Nachbar des Nutzers in der {e} ist {v}.", "in der {e} ist {v} mein Nachbar", "Welche drei Nachbarn in der {e} habe ich erwähnt?", "", "lastname"),
        ("Am {d} hat der Nutzer in der {e} eine Steckdose für {n} Euro reparieren lassen.", "Die Nebenkosten der {e} für das Jahr {y} waren {n} Euro.",
         "Am {d} war {p} zu Besuch in der {e}.", "Für die {e} hat der Nutzer am {d} ein Regal für {n} Euro gekauft.",
         "In der {e} wurde am {d} der Wasserzähler abgelesen: {m} Liter.", "Der Schornsteinfeger war am {d} in der {e}.",
         "Der Nutzer hat am {d} in der {e} einen Schlüssel an {p} gegeben.", "Am {d} fiel in der {e} für {n} Minuten der Strom aus.",
         "Die Heizung der {e} wurde am {d} gewartet, das hat {n} Euro gekostet.", "In der {e} hat der Nutzer am {d} mit {p} das Bad geputzt.")),
    Kind("praxis", "gesundheit", "Arztpraxis: Termine, Befunde, Mittel.", (
        P("mittel", "Von der {e} bekommt der Nutzer das Mittel {v}.", "von der {e} bekomm ich das Mittel {v}", "Welches Mittel bekomme ich von der {e}?",
          "Which medicine do I get from {e}?", "firm", "die {e} hat mich auf ein anderes Mittel umgestellt, {v} heißt das jetzt", "Welches Mittel hatte ich von der {e} davor?"),
        P("telefon", "Die Telefonnummer der {e} endet auf {v}.", "die Nummer von der {e} endet auf {v}", "Auf welche Ziffern endet die Telefonnummer der {e}?",
          "What does the phone number of {e} end with?", "number4"),
        P("patient", "Die Patientennummer des Nutzers in der {e} ist {v}.", "meine Patientennummer in der {e} ist {v}", "Welche Patientennummer habe ich in der {e}?",
          "What is my patient number at {e}?", "number5"),
        P("ort", "Die {e} ist in {v}.", "die {e} ist in {v}", "In welchem Ort ist die {e}?", "In which town is {e}?", "town",
          "die {e} ist umgezogen, die sind jetzt in {v}", "In welchem Ort war die {e} früher?"),
        P("parken", "Parken kann der Nutzer bei der {e} hinter dem Haus von {v}.", "parken kann man bei der {e} hinter dem Haus von {v}",
          "Hinter welchem Haus kann ich bei der {e} parken?", "Behind which building can I park at {e}?", "firm"),
    ),
        P("empfohlen", "Die {e} hat {v} dem Nutzer empfohlen.", "die {e} hat mir {v} empfohlen", "die Person, die mir die {e} empfohlen hat", "", "person"),
        P("mrt", "Die {e} hat beim Nutzer am {v} ein MRT veranlasst.", "die {e} hat am {v} ein MRT veranlasst", "An welchem Tag hat die {e} das MRT veranlasst?",
          "On which day did {e} order the MRI?", "day"),
        P("vertretung", "In der {e} hat den Nutzer einmal die Vertretung Dr. {v} behandelt.", "in der {e} war mal Dr. {v} als Vertretung da",
          "Welche drei Vertretungen haben mich in der {e} behandelt?", "", "lastname"),
        ("Am {d} hatte der Nutzer einen Termin in der {e}, Wartezeit {n} Minuten.", "Der Termin am {d} in der {e} wurde verschoben.",
         "Die {e} hat am {d} eine Rechnung über {n} Euro geschickt.", "In der {e} wurde am {d} ein Blutdruck von {n} gemessen.",
         "{p} hat den Nutzer am {d} zur {e} gefahren.", "Die {e} war vom {d} an zwei Wochen im Urlaub.",
         "Der Nutzer hat am {d} in der {e} ein Rezept abgeholt.", "Am {d} hat der Nutzer in der {e} {p} getroffen.",
         "Die {e} hat am {d} einen Befund an die Praxis in {t} geschickt.", "Für ein Attest hat die {e} am {d} {n} Euro berechnet.")),
    Kind("person", "personen", "Person im Leben des Nutzers: Wohnort, Arbeit, Vorlieben, Treffen.", (
        P("ort", "{e} wohnt in {v}.", "{e} wohnt in {v}", "Wo wohnt {e}?", "Where does {e} live?", "town", "{e} ist umgezogen und wohnt jetzt in {v}", "Wo hat {e} vorher gewohnt?"),
        P("arbeit", "{e} arbeitet bei der Firma {v}.", "{e} arbeitet bei der Firma {v}", "Bei welcher Firma arbeitet {e}?", "Which company does {e} work for?", "firm",
          "{e} hat den Job gewechselt und arbeitet jetzt bei der Firma {v}", "Bei welcher Firma war {e} vorher?"),
        P("essen", "{e} isst am liebsten {v}.", "{e} isst am liebsten {v}", "Was isst {e} am liebsten?", "What is the favourite food of {e}?", "dish"),
        P("hund", "Der Hund von {e} heißt {v}.", "der Hund von {e} heißt {v}", "Wie heißt der Hund von {e}?", "What is the name of the dog of {e}?", "pet"),
        P("telefon", "Die Handynummer von {e} endet auf {v}.", "die Handynummer von {e} endet auf {v}", "Auf welche Ziffern endet die Handynummer von {e}?",
          "What does the mobile number of {e} end with?", "number4"),
    ),
        P("vorgestellt", "{e} hat der Nutzer über {v} kennengelernt.", "{e} hab ich über {v} kennengelernt", "die Person, über die ich {e} kennengelernt habe", "", "person"),
        P("hochzeit", "{e} hat am {v} geheiratet.", "{e} hat am {v} geheiratet", "Wann hat {e} geheiratet?", "When did {e} get married?", "day"),
        P("geschenk", "Der Nutzer hat {e} einmal {v} geschenkt.", "{e} hab ich mal {v} geschenkt", "Welche drei Dinge habe ich {e} geschenkt?", "", "gift"),
        ("Am {d} war der Nutzer mit {e} in {t} essen, die Rechnung war {n} Euro.", "{e} hat dem Nutzer am {d} {n} Euro geliehen.",
         "{e} hat am {d} erzählt, dass die Arbeit gerade stressig ist.", "Am {d} hat der Nutzer mit {e} {n} Minuten telefoniert.",
         "{e} war am {d} mit {p} beim Nutzer zum Grillen.", "{e} hat am {d} beim Umzug nach {t} geholfen.",
         "Der Nutzer hat {e} am {d} ein Buch geliehen.", "{e} hat am {d} einen Marathon in {t} in {n} Minuten geschafft.",
         "{e} hat dem Nutzer am {d} einen Handwerker in {t} empfohlen.", "Am {d} hat {e} den Nutzer nach {p} gefragt.")),
    Kind("projekt", "arbeit", "Projekt auf der Arbeit: Budget, Kunde, Termine, Entscheidungen.", (
        P("budget", "Das {e} hat ein Budget von {v} Euro.", "das {e} hat ein Budget von {v} Euro", "Wie hoch ist das Budget vom {e}?", "What is the budget of {e}?", "euro5",
          "das Budget vom {e} wurde geändert, das sind jetzt {v} Euro", "Wie hoch war das Budget vom {e} vor der Änderung?"),
        P("kunde", "Der Kunde im {e} ist die Firma {v}.", "der Kunde im {e} ist die Firma {v}", "Für welchen Kunden ist das {e}?", "Who is the client of {e}?", "firm"),
        P("server", "Das {e} läuft auf dem Server {v}.", "das {e} läuft auf dem Server {v}", "Auf welchem Server läuft das {e}?", "On which server does {e} run?", "firm",
          "das {e} ist umgezogen, das läuft jetzt auf dem Server {v}", "Auf welchem Server lief das {e} früher?"),
        P("raum", "Die Besprechungen zum {e} sind in Raum {v}.", "die Besprechungen zum {e} sind in Raum {v}", "In welchem Raum sind die Besprechungen zum {e}?",
          "In which room are the meetings of {e}?", "number3"),
        P("ordner", "Die Unterlagen zum {e} liegen im Ordner {v}.", "die Unterlagen zum {e} liegen im Ordner {v}", "In welchem Ordner liegen die Unterlagen zum {e}?",
          "In which folder are the documents of {e}?", "number5"),
    ),
        P("kontakt", "Ansprechpartner beim Kunden im {e} ist {v}.", "mein Ansprechpartner im {e} ist {v}", "mein Ansprechpartner im {e}", "", "person"),
        P("abnahme", "Die Abnahme im {e} war am {v}.", "die Abnahme im {e} war am {v}", "An welchem Tag war die Abnahme im {e}?", "On which day was the acceptance of {e}?", "day"),
        P("workshop", "Zum {e} gab es einen Workshop in {v}.", "zum {e} hatten wir einen Workshop in {v}", "In welchen drei Orten gab es Workshops zum {e}?", "", "town"),
        ("Am {d} hat der Nutzer für das {e} {n} Minuten Überstunden gemacht.", "Im {e} wurde am {d} beschlossen, den Test um {n} Stunden zu verschieben.",
         "{p} ist seit dem {d} im Team vom {e}.", "Die Rechnung vom {d} im {e} beläuft sich auf {n} Euro.",
         "Im {e} gab es am {d} einen Ausfall von {n} Minuten.", "Der Nutzer hat das {e} am {d} in {t} vorgestellt.",
         "Am {d} hat {p} im {e} eine Änderung verlangt.", "Der Zwischenbericht zum {e} vom {d} hat {n} Seiten.",
         "Im {e} wurden am {d} {n} Fehler geschlossen.", "Für das {e} ist der Nutzer am {d} nach {t} gefahren.")),
    Kind("reise", "reisen", "Reise des Nutzers: Unterkunft, Kosten, Begleitung.", (
        P("hotel", "Auf der {e} hat der Nutzer im Hotel {v} übernachtet.", "auf der {e} war ich im Hotel {v}", "In welchem Hotel war ich auf der {e}?",
          "In which hotel did I stay on the {e}?", "firm"),
        P("kosten", "Die {e} hat den Nutzer insgesamt {v} Euro gekostet.", "die {e} hat insgesamt {v} Euro gekostet", "Was hat die {e} insgesamt gekostet?",
          "What did the {e} cost in total?", "euro4"),
        P("zimmer", "Der Nutzer hatte auf der {e} das Zimmer {v}.", "auf der {e} hatte ich Zimmer {v}", "Welche Zimmernummer hatte ich auf der {e}?",
          "What was my room number on the {e}?", "number3"),
        P("flug", "Der Hinflug der {e} hatte die Nummer {v}.", "der Hinflug der {e} hatte die Nummer {v}", "Welche Nummer hatte der Hinflug der {e}?",
          "What was the number of the outbound flight of the {e}?", "number4"),
        P("andenken", "Von der {e} hat der Nutzer {v} mitgebracht.", "von der {e} hab ich {v} mitgebracht", "Was habe ich von der {e} mitgebracht?",
          "What did I bring home from the {e}?", "gift"),
    ),
        P("begleitung", "Auf der {e} war {v} dabei.", "auf der {e} war {v} dabei", "die Person, die auf der {e} dabei war", "", "person"),
        P("koffer", "Auf der {e} ging am {v} der Koffer des Nutzers verloren.", "auf der {e} ging am {v} mein Koffer verloren", "An welchem Tag ging auf der {e} mein Koffer verloren?",
          "On which day did my suitcase get lost on the {e}?", "day"),
        P("lokal", "Auf der {e} hat der Nutzer im Lokal {v} gegessen.", "auf der {e} hab ich im Lokal {v} gegessen", "In welchen drei Lokalen habe ich auf der {e} gegessen?", "", "firm"),
        ("Auf der {e} hat der Nutzer am {d} ein Museum besucht, Eintritt {n} Euro.", "Am {d} hat es auf der {e} den ganzen Tag geregnet.",
         "Auf der {e} hat der Nutzer am {d} ein Fahrrad für {n} Euro gemietet.", "Der Nutzer hat auf der {e} am {d} {p} zufällig getroffen.",
         "Auf der {e} ist der Nutzer am {d} {n} Kilometer gewandert.", "Der Nutzer hat {p} am {d} eine Postkarte von der {e} geschickt.",
         "Auf der {e} hatte der Zug am {d} {n} Minuten Verspätung.", "Für die {e} hat der Nutzer am {d} einen Reiseführer für {n} Euro gekauft.",
         "Am {d} hat der Nutzer auf der {e} Fotos für {p} gemacht.", "Auf der {e} hat ein Taxi am {d} {n} Euro gekostet.")),
    Kind("geraet", "technik", "Gerät des Nutzers: Kauf, Garantie, Reparatur.", (
        P("preis", "Das Gerät {e} hat den Nutzer {v} Euro gekostet.", "das Gerät {e} hat mich {v} Euro gekostet", "Was hat das Gerät {e} gekostet?", "What did the {e} cost me?", "euro3"),
        P("seriennummer", "Die Seriennummer des Geräts {e} endet auf {v}.", "die Seriennummer vom Gerät {e} endet auf {v}", "Worauf endet die Seriennummer vom Gerät {e}?",
          "What does the serial number of the {e} end with?", "number5"),
        P("laden", "Das Gerät {e} hat der Nutzer beim Händler {v} gekauft.", "das Gerät {e} hab ich beim Händler {v} gekauft", "Bei welchem Händler habe ich das Gerät {e} gekauft?",
          "Where did I buy the {e}?", "firm"),
        P("standort", "Das Gerät {e} liegt im Schrankfach {v}.", "das Gerät {e} liegt im Schrankfach {v}", "In welchem Schrankfach liegt das Gerät {e}?",
          "In which locker is the {e}?", "number3", "das Gerät {e} hab ich umgeräumt, das liegt jetzt im Schrankfach {v}", "In welchem Schrankfach lag das Gerät {e} vorher?"),
        P("huelle", "Die Hülle für das Gerät {e} ist {v}.", "die Hülle für das Gerät {e} ist {v}", "Welche Farbe hat die Hülle vom Gerät {e}?", "What colour is the case of the {e}?", "color"),
    ),
        P("verliehen", "Das Gerät {e} hat der Nutzer an {v} verliehen.", "das Gerät {e} hab ich an {v} verliehen", "die Person, der ich das Gerät {e} geliehen habe", "", "person"),
        P("reparatur", "Das Gerät {e} war am {v} in der Reparatur.", "das Gerät {e} war am {v} in der Reparatur", "An welchem Tag war das Gerät {e} in der Reparatur?",
          "On which day was the {e} in repair?", "day"),
        P("zubehoer", "Für das Gerät {e} hat der Nutzer Zubehör von {v} gekauft.", "für das Gerät {e} hab ich Zubehör von {v} gekauft",
          "Von welchen drei Marken habe ich Zubehör für das Gerät {e}?", "", "firm"),
        ("Am {d} hat der Nutzer ein Update auf dem Gerät {e} installiert, Dauer {n} Minuten.", "Das Gerät {e} ist am {d} {n} Mal abgestürzt.",
         "Der Nutzer hat {p} am {d} das Gerät {e} erklärt.", "Für das Gerät {e} hat der Nutzer am {d} ein Kabel für {n} Euro gekauft.",
         "Das Gerät {e} war am {d} mit in {t}.", "Am {d} hat der Nutzer das Gerät {e} gereinigt.",
         "{p} hat am {d} nach dem Gerät {e} gefragt.", "Das Gerät {e} hat am {d} {n} Stunden am Stück gelaufen.",
         "Der Nutzer hat am {d} die Garantie vom Gerät {e} geprüft.", "Das Netzteil vom Gerät {e} hat der Nutzer am {d} für {n} Euro ersetzt.")),
    Kind("vertrag", "finanzen", "Vertrag des Nutzers: Beitrag, Nummer, Kündigung.", (
        P("beitrag", "Der {e} kostet den Nutzer {v} Euro im Jahr.", "der {e} kostet {v} Euro im Jahr", "Was kostet der {e} im Jahr?", "What does the {e} cost per year?", "euro3",
          "der {e} kostet jetzt {v} Euro im Jahr", "Was hat der {e} vorher im Jahr gekostet?"),
        P("nummer", "Der {e} hat die Vertragsnummer {v}.", "der {e} hat die Vertragsnummer {v}", "Welche Vertragsnummer hat der {e}?", "What is the contract number of the {e}?", "number5"),
        P("anbieter", "Der {e} läuft über {v}.", "der {e} läuft über {v}", "Über welchen Anbieter läuft der {e}?", "Who is the provider of the {e}?", "firm",
          "den {e} hab ich gewechselt, der läuft jetzt über {v}", "Über welchen Anbieter lief der {e} vorher?"),
        P("konto", "Der {e} wird von dem Konto mit der Endziffer {v} abgebucht.", "der {e} geht von dem Konto mit der Endziffer {v} ab", "Von welchem Konto wird der {e} abgebucht?",
          "From which account is the {e} paid?", "number4"),
        P("mappe", "Die Unterlagen zum {e} sind in der Mappe {v}.", "die Unterlagen zum {e} sind in der Mappe {v}", "In welcher Mappe sind die Unterlagen zum {e}?",
          "In which binder are the documents of the {e}?", "color"),
    ),
        P("berater", "Beraten wurde der Nutzer beim {e} von {v}.", "beim {e} hat mich {v} beraten", "die Person, die mich beim {e} beraten hat", "", "person"),
        P("unterschrift", "Den {e} hat der Nutzer am {v} unterschrieben.", "den {e} hab ich am {v} unterschrieben", "An welchem Tag habe ich den {e} unterschrieben?",
          "On which day did I sign the {e}?", "day"),
        P("angebot", "Zum {e} hatte der Nutzer ein Angebot von {v}.", "zum {e} hatte ich ein Angebot von {v}", "Von welchen drei Firmen hatte ich Angebote zum {e}?", "", "firm"),
        ("Am {d} wurden für den {e} {n} Euro abgebucht.", "Der Nutzer hat am {d} beim {e} {n} Minuten in der Warteschleife gehangen.",
         "Zum {e} kam am {d} ein Brief aus {t}.", "Für den {e} gab es am {d} eine Gutschrift von {n} Euro.",
         "Der Nutzer hat am {d} mit {p} über den {e} gesprochen.", "Am {d} hat der Nutzer die Adresse beim {e} geändert.",
         "Der {e} wurde am {d} um {n} Tage verlängert.", "Beim {e} gab es am {d} eine Störung.",
         "Der Nutzer hat am {d} für den {e} eine Mahnung über {n} Euro bekommen.", "{p} hat am {d} den gleichen {e} abgeschlossen.")),
)}
#: The same properties, asked in words that no stored line has.
VAGUE = {
    "auto": {"preis": "Wie viel Geld ist damals für den {e} draufgegangen?", "stellplatz": "Wo muss ich hin, wenn ich meinen {e} suche?",
             "dachbox": "Wer hat das Ding gebaut, das im Urlaub oben auf den {e} kommt?"},
    "wohnung": {"zaehler": "Der Energieversorger will für die {e} eine Kennung wissen, welche ist das?",
                "kaution": "Wie viel Geld bekomme ich zurück, wenn ich aus der {e} ausziehe?",
                "kueche": "Welchen Farbton muss ich nachkaufen, wenn ich in der {e} beim Kochen die Wand ruiniere?"},
    "praxis": {"telefon": "Ich finde den Zettel nicht: Wie hört die Nummer der {e} hinten auf?", "patient": "Womit weise ich mich am Empfang der {e} aus?",
               "parken": "Wo stelle ich das Auto ab, wenn ich zur {e} muss?"},
    "person": {"essen": "Was koche ich, wenn {e} zu Besuch kommt und sich freuen soll?", "hund": "Wie ruft {e} sein Haustier?",
               "telefon": "Ich finde den Zettel nicht: Wie hört die Nummer von {e} hinten auf?"},
    "projekt": {"kunde": "Wer bezahlt uns eigentlich für das {e}?", "raum": "Wo muss ich hin, wenn wir über das {e} reden?",
                "ordner": "Wo finde ich den Papierkram zum {e}?"},
    "reise": {"hotel": "Wo habe ich auf der {e} geschlafen?", "kosten": "Wie teuer war der ganze Spaß bei der {e}?",
              "zimmer": "Hinter welcher Tür habe ich auf der {e} gewohnt?", "flug": "Unter welcher Kennung ging es bei der {e} in die Luft?",
              "andenken": "Welches Souvenir gab es von der {e}?"},
    "geraet": {"preis": "Wie viel Geld habe ich für mein {e} hingelegt?", "seriennummer": "Der Support will die letzten Stellen von dem Aufkleber unter dem {e}, welche sind das?",
               "laden": "Wo muss ich hin, um mein {e} zu reklamieren?", "huelle": "An welcher Farbe erkenne ich mein {e} in der Tasche?"},
    "vertrag": {"nummer": "Womit melde ich mich, wenn ich wegen dem {e} anrufe?", "konto": "Wo geht das Geld für den {e} runter?",
                "mappe": "Wo habe ich den {e} abgeheftet?"},
}
#: How many of the first things of each kind are asked about.
ASKED = {"auto": 4, "wohnung": 4, "praxis": 5, "person": 8, "projekt": 5, "reise": 3, "geraet": 4, "vertrag": 2}


@dataclass
class Thing:
    kind: Kind
    name: str
    path: str
    title: str
    #: key -> values in order; the last one is current.
    values: dict[str, list[str]] = field(default_factory=dict)
    days: dict[str, list[date]] = field(default_factory=dict)
    person: str = ""
    missing: str = ""  # the property that nobody ever said
    facts: list[BaseFact] = field(default_factory=list)
    by_key: dict[str, list[BaseFact]] = field(default_factory=dict)


def _slug(text: str) -> str:
    text = text.casefold()
    for a, b in (("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss"), ("ø", "o")):
        text = text.replace(a, b)
    return "-".join("".join(c if c.isalnum() else " " for c in text).split())


class World:
    """The things in their order. ``facts(n)`` is a memory of ``n`` facts."""

    def __init__(self, seed: int = SEED, asked: dict[str, int] | None = None, per_thing: int = 27, tag: str = "W") -> None:
        self.rng = random.Random(seed)
        self.words = Words(self.rng)
        self.asked = asked or ASKED
        self._per_thing = per_thing
        self._tag, self._count = tag, 0
        self._names = self._all_names()
        self.things: list[Thing] = []
        self.people: list[str] = [next(self._names["person"]) for _ in range(self.asked["person"])]
        for name in self.people:
            self._make("person", name)
        for kind, n in self.asked.items():
            for _ in range(n if kind != "person" else 0):
                self._make(kind, next(self._names[kind]))
        self.first = list(self.things)

    # -- names -----------------------------------------------------------------

    def _all_names(self) -> dict[str, Iterator[str]]:
        rng = self.rng

        def shuffled(rows: list[str]) -> Iterator[str]:
            rng.shuffle(rows)
            return iter(rows)

        # Neighbours in this list look alike: Anna Berger, Anne Berger, Anna Bergner.
        people = [f"{a} {b}" for b in LAST_NAMES for a in FIRST_NAMES]
        starts = list(range(0, len(people) - 2, 26))
        rng.shuffle(starts)
        twins = [people[s + k] for s in starts for k in (0, 1)]
        fields = [f"Praxis Dr. {n} ({f})" for f in FIELDS for n in ("Meier", "Meyer")]
        rng.shuffle(fields)
        trips = [f"Reise nach {t} {y}" for t in FAR for y in (2016, 2019, 2022)]
        return {
            "person": iter([*twins, *(p for p in people if p not in set(twins))]),
            "auto": shuffled(list(CARS)), "wohnung": shuffled([f"Wohnung {s}" for s in STREETS]),
            "praxis": iter(fields), "projekt": shuffled([f"Projekt {p}" for p in PROJECTS]), "reise": shuffled(trips),
            "geraet": shuffled(list(DEVICES)), "vertrag": shuffled(list(CONTRACTS)),
        }

    # -- values ------------------------------------------------------------------

    def value(self, prop: Prop) -> str:
        w = self.words
        kind = prop.value
        if kind == "firm":
            return w.firm()
        if kind.startswith(("euro", "number")):
            digits = int(kind[-1])
            return str(w.number(10 ** (digits - 1) + 7, 10**digits - 1))
        pools = {"town": TOWNS, "dish": DISHES, "pet": PETS, "gift": GIFTS, "color": COLORS, "lastname": LAST_NAMES}
        return w.pick(f"{kind}:{prop.key}", pools[kind])

    # -- one thing -----------------------------------------------------------------

    def _id(self) -> str:
        self._count += 1
        return f"{self._tag}{self._count:07d}"

    def _add(self, thing: Thing, key: str, text: str, day: date, until: str = "", by: str = "") -> BaseFact:
        fact = BaseFact(self._id(), thing.path, text, day.isoformat(), until, by)
        thing.facts.append(fact)
        thing.by_key.setdefault(key, []).append(fact)
        return fact

    def _make(self, kind_name: str, name: str) -> Thing:
        kind, rng, w = KINDS[kind_name], self.rng, self.words
        thing = Thing(kind, name, f"{kind.folder}/{_slug(name)}.md", name)
        self.things.append(thing)
        # One property is never told, but all others of this kind have it.
        fixed = [p.key for p in kind.props if not p.now]
        thing.missing = rng.choice(fixed)
        for prop in kind.props:
            if prop.key == thing.missing:
                continue
            first = w.day(FIRST, date(2023, 6, 1))
            values, days = [self.value(prop)], [first]
            # Half of what can change has changed once.
            if prop.now and rng.random() < 0.6:
                values.append(self.value(prop))
                days.append(w.day(first + timedelta(days=90), LAST))
            rows = [self._add(thing, prop.key, prop.fact.format(e=name, v=v), d) for v, d in zip(values, days)]
            if len(rows) == 2:
                old = BaseFact(rows[0].id, rows[0].path, rows[0].text, rows[0].date, days[1].isoformat(), rows[1].id)
                thing.facts[thing.facts.index(rows[0])] = old
                thing.by_key[prop.key][0] = old
            thing.values[prop.key], thing.days[prop.key] = values, days
        others = [p for p in self.people if p != name] or [name]
        thing.person = rng.choice(others)
        self._add(thing, "link", kind.link.fact.format(e=name, v=thing.person), w.day())
        happened = w.day()
        thing.days["marker"] = [happened]
        self._add(thing, "marker", kind.marker.fact.format(e=name, v=spoken_day(happened)), happened)
        three: list[str] = []
        while len(three) < 3:
            value = self.value(kind.triple)
            if value not in three:
                three.append(value)
        thing.values["triple"] = three
        for value in three:
            self._add(thing, "triple", kind.triple.fact.format(e=name, v=value), w.day())
        while len(thing.facts) < self._per_thing + rng.randrange(-4, 5):
            day = w.day()
            town, other = rng.sample(TOWNS, 2)
            text = rng.choice(kind.filler).format(
                e=name, d=spoken_day(day), n=rng.randrange(12, 480), m=rng.randrange(10_000, 190_000), y=day.year, t=town, u=other,
                p=rng.choice(others))
            if all(text != f.text for f in thing.facts):
                self._add(thing, "filler", text, day)
        return thing

    def grow(self, n: int) -> list[BaseFact]:
        """Exactly ``n`` facts: the first things, then others until it is full."""
        order = [k for k, share in (("person", 8), ("projekt", 4), ("reise", 3), ("geraet", 2), ("praxis", 2), ("vertrag", 2),
                                    ("auto", 1), ("wohnung", 1)) for _ in range(share)]
        # A real life has more to tell about the later things.
        while sum(len(t.facts) for t in self.things) < n:
            self._per_thing = 42
            kind = order[self.rng.randrange(len(order))]
            name = next(self._names[kind], None)
            if name is None:
                kind, name = "person", next(self._names["person"])
            self._make(kind, name)
        return [f for t in self.things for f in t.facts][:n]


# -- questions ------------------------------------------------------------------------------

_TERMS = {"cremeweiß": "creme", "mintgrün": "mint", "olivgrün": "oliv", "lavendelfarben": "lavend"}


def term(value: str) -> str:
    """The value as a matcher: the word that tells it."""
    word = value.split()[-1]
    return _TERMS.get(value, word)


def _key_word(name: str) -> str:
    """What a line about the thing must name."""
    if name in CARS:
        return name.split()[-1]
    words = name.replace("(", " ").replace(")", " ").split()
    return " & ".join(w for w in words if w not in ("Praxis", "Dr.", "Wohnung", "Projekt", "Reise", "nach", "Gerät"))


def gold_of(fact: BaseFact) -> Gold:
    return Gold(fact.text, id=fact.id, path=fact.path)


@dataclass
class Told:
    """A fact that is spoken instead of filled."""

    thing: Thing
    prop: Prop
    value: str
    text: str  # as the person says it


def make_questions(world: World, *, spoken: bool = True, seed: int = 5) -> tuple[list[Question], list[Told], set[str]]:
    """``(questions, what is told, ids of facts that are not filled)``."""
    rng = random.Random(seed)
    out: list[Question] = []
    told: list[Told] = []
    unfilled: set[str] = set()
    counts: dict[str, int] = {}

    def add(kind: str, lang: str, q: str, grade: str, answer: str, match: str, gold: tuple[Gold, ...], via: str = "fill") -> None:
        counts[kind] = counts.get(kind, 0) + 1
        out.append(Question(f"{kind}-{counts[kind]:03d}", kind, lang, q, grade, answer, match, gold, via))

    by_name = {t.name: t for t in world.first}
    for number, t in enumerate(world.first):
        kind, e = t.kind, t.name
        props = [p for p in kind.props if p.key != t.missing]
        steady = [p for p in props if len(t.values[p.key]) == 1]
        moved = [p for p in props if len(t.values[p.key]) == 2]
        rng.shuffle(steady)
        still = [p for p in steady if not p.now]
        for i, p in enumerate(still[:2]):
            value, fact = t.values[p.key][0], t.by_key[p.key][0]
            english = (number + i) % 4 == 0
            gold, via = gold_of(fact), "fill"
            if spoken and (number + i) % 3 == 1:
                told.append(Told(t, p, value, p.say.format(e=e, v=value)))
                unfilled.add(fact.id)
                gold, via = Gold(fact.text, match=f"{_key_word(e)} & {term(value)}"), "ingest"
            add("single", "en" if english else "de", (p.ask_en if english else p.ask).format(e=e), "match", value, term(value), (gold,), via)
        if still:
            p = still[0]
            fact, value = t.by_key[p.key][0], t.values[p.key][0]
            heard = fact.id in unfilled
            add("vague", "de", VAGUE[kind.name][p.key].format(e=e), "match", value, term(value),
                (Gold(fact.text, match=f"{_key_word(e)} & {term(value)}") if heard else gold_of(fact),), "ingest" if heard else "fill")
        for p in moved:
            old, new = t.by_key[p.key]
            was, now = t.values[p.key]
            add("now", "de", p.ask.format(e=e), "match", now, f"{term(now)} ! {term(was)}", (gold_of(new),))
            add("before", "de", p.before.format(e=e), "match", was, f"{term(was)} ! {term(now)}", (gold_of(old),))
        changing = [p for p in steady if p.now]
        if spoken and changing:
            # The old value stands in the files. The new one is told now.
            p = changing[0]
            was = t.values[p.key][0]
            now = world.value(p)
            while now == was:
                now = world.value(p)
            told.append(Told(t, p, now, p.now.format(e=e, v=now)))
            add("now", "de", p.ask.format(e=e), "match", now, f"{term(now)} ! {term(was)}",
                (Gold(p.fact.format(e=e, v=now), match=f"{_key_word(e)} & {term(now)}"),), "ingest")
            add("before", "de", p.before.format(e=e), "match", was, f"{term(was)} ! {term(now)}",
                (Gold(t.by_key[p.key][0].text, id=t.by_key[p.key][0].id, path=t.path),), "ingest")
        day = t.days["marker"][0]
        lang = "en" if number % 4 == 2 else "de"
        add("when", lang, (kind.marker.ask_en if lang == "en" else kind.marker.ask).format(e=e), "match", spoken_day(day),
            f"d:{day.isoformat()} & {day.year}", (gold_of(t.by_key["marker"][0]),))
        three = t.values["triple"]
        add("collect", "de", kind.triple.ask.format(e=e), "match", ", ".join(three), " & ".join(term(v) for v in three),
            tuple(gold_of(f) for f in t.by_key["triple"]))
        gone = next(p for p in kind.props if p.key == t.missing)
        lang = "en" if number % 4 == 1 else "de"
        add("unknown", lang, (gone.ask_en if lang == "en" else gone.ask).format(e=e), "unknown", "The memory does not hold this.", "", ())
    # Last, when it is known which facts are told and not filled.
    for number, t in enumerate(world.first):
        friend = by_name.get(t.person)
        if friend is None:
            continue
        open_ = [p for p in friend.kind.props if p.key != friend.missing and not p.now and friend.by_key[p.key][0].id not in unfilled]
        if not open_:
            continue
        p = open_[number % len(open_)]
        value, fact = friend.values[p.key][0], friend.by_key[p.key][0]
        ask = {"essen": "Was isst {w} am liebsten?", "hund": "Wie heißt der Hund, der dieser Person gehört: {w}?",
               "telefon": "Auf welche Ziffern endet die Handynummer dieser Person: {w}?"}[p.key]
        add("two_hops", "de", ask.format(w=t.kind.link.ask.format(e=t.name)), "match", value, term(value),
            (gold_of(t.by_key["link"][0]), gold_of(fact)))
    return out, told, unfilled


CHATTER = (
    "Boah, war das ein Tag.", "Ich steh grad noch in der Schlange.", "Kannst du dir merken, oder?", "Ist auch egal warum.", "So, was wollte ich noch sagen.",
    "Ach ja, bevor ich's vergess.", "Der Kaffee hier ist übrigens furchtbar.", "Muss gleich weiter, die Bahn kommt.", "Egal, zurück zum Thema.",
)


def spoken_sources(told: list[Told], seed: int = 9) -> list[Spoken]:
    """Short notes and chat messages with one to three facts each."""
    rng = random.Random(seed)
    order = list(told)
    rng.shuffle(order)
    out: list[Spoken] = []
    day = date(2026, 11, 2)
    while order:
        part, order = order[: (n := rng.choice((1, 2, 2, 3)))], order[n:]
        text = rng.choice(CHATTER) + " " + " ".join(f"{s.text[:1].upper()}{s.text[1:]}. {rng.choice(('', rng.choice(CHATTER) + ' '))}".rstrip() for s in part)
        kind = rng.choice(("voice", "turn"))
        at = f"{day + timedelta(days=len(out) % 26)}T{8 + len(out) % 12:02d}:{rng.randrange(60):02d}:00+01:00"
        out.append(Spoken(kind, f"told-{len(out) + 1:03d}", at, f"User: {text}\n\nAssistant: Alles klar, notiert." if kind == "turn" else text))
    return sorted(out, key=lambda s: s.at)


def corpus(size: int, seed: int = SEED) -> Corpus:
    """A memory of ``size`` facts. The questions are the same for each size."""
    world = World(seed)
    questions, told, unfilled = make_questions(world)
    first = sum(len(t.facts) for t in world.first)
    if size < first:
        raise ValueError(f"a memory needs at least {first} facts")
    base = [f for f in world.grow(size) if f.id not in unfilled]
    titles = {t.path: (t.title, t.kind.summary) for t in world.things}
    used = {f.path for f in base}
    return Corpus(
        f"world-{size}", TODAY, base=base, titles={p: v for p, v in titles.items() if p in used},
        sources=spoken_sources(told), questions=questions,
    )

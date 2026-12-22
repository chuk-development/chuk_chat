"""speech_errors, repeated_import, import_order, moved_fact, user_edit."""

from .dsl import C

# --- speech_errors: the transcript is wrong and later corrected, or it is
#     another spelling of a known name. ----------------------------------------
c = "speech_errors"
C(c, "de", ["v 2026-01-10 :: Meine Hausverwaltung heißt Kreuz und Partner.", "v 2026-01-12 :: Nee, das hast du falsch verstanden, die Hausverwaltung heißt Kreutzer Partner, Kreutzer mit tz."],
  {"a": "Die Hausverwaltung heißt Kreuz und Partner ;; kreuz und", "b": "Die Hausverwaltung heißt Kreutzer Partner ;; kreutzer"}, ["2 replace a>b"], ["Wie heißt meine Hausverwaltung? ;; kreutzer"])
C(c, "en", ["v 2026-01-20 :: The meeting with the investor is on the fifteenth of March.", "v 2026-01-20 :: Sorry, that came out wrong, fiftieth, no, the sixteenth of March. One six."],
  {"a": "The investor meeting is on 15 March ;; invest & d:2026-03-15|fifteenth", "b": "The investor meeting is on 16 March ;; invest & d:2026-03-16|sixteenth"}, ["2 replace a>b"], ["When do I meet the investor? ;; d:2026-03-16|sixteenth"])
C(c, "de", ["n 2026-02-10 :: Physiotherapie bei Agnieszka Wójcik, Praxis am Markt.", "v 2026-02-24 :: Ich war wieder bei der Agnes Ka Woitschik, der Physio am Markt."],
  {"a": "Die Physiotherapeutin ist Agnieszka Wójcik, Praxis am Markt ;; physio & agnies|agnes"}, ["2 same a << Physiotherapie bei Agnes Ka Woitschik, Praxis am Markt"], ["Bei wem mach ich Physio? ;; agnieszka"],
  forbid=["agnes ka", "woitschik"])
C(c, "en", ["n 2026-03-10 :: I take levothyroxine 75 mcg daily.", "v 2026-03-30 :: Need a refill of my leave o thyroxin, seventy five."],
  {"a": "The user takes levothyroxine 75 mcg daily ;; levothyrox & 75"}, ["2 same a << leave o thyroxin, seventy five"], ["Which thyroid medicine do I take, and how much? ;; levothyrox & 75"], forbid=["leave o"])
C(c, "de", ["v 2026-04-10 :: Mein Neffe heißt Jannick, der spielt Handball.", "t 2026-04-11 :: der neffe schreibt sich übrigens Yannik, mit Y und einem k"],
  {"a": "Der Neffe heißt Jannick ;; jannick", "b": "Der Neffe heißt Yannik ;; yannik", "x": "Der Neffe spielt Handball ;; handball"}, ["2 replace a>b"], ["Wie schreibt sich mein Neffe? ;; yannik ! jannick"],
  note="The handball line may keep the old spelling only if it is changed too.")
C(c, "en", ["v 2026-05-10 :: I ordered forty chairs for the wedding.", "v 2026-05-11 :: Not forty, fourteen chairs. One four. The dictation got that wrong."],
  {"a": "The user ordered 40 chairs for the wedding ;; chair|stuehle & 40|forty", "b": "The user ordered 14 chairs for the wedding ;; chair|stuehle & 14|fourteen"}, ["2 replace a>b"], ["How many chairs did I order? ;; 14|fourteen"])
C(c, "de", ["v 2026-06-10 :: Der Klempner kommt am Dienstag, äh Donnerstag, der Klempner kommt Donnerstag."],
  {"a": "Der Klempner kommt am Donnerstag ;; klempner|plumber & donnerstag|thursday"}, [], ["An welchem Tag kommt der Klempner? ;; donnerstag|thursday|d:2026-06-11 ! dienstag"], forbid=["klempner|plumber & dienstag|tuesday ! donnerstag|thursday"])
C(c, "en", ["t 2026-07-10 :: My accountant is Siobhan Keogh.", "v 2026-07-22 :: I spoke with Shevonne Kyoh, my accountant, on the phone."],
  {"a": "The user's accountant is Siobhan Keogh ;; accountant|steuer & siobhan|shevonne"}, ["2 same a << Shevonne Kyoh, my accountant"], ["What is my accountant's name? ;; siobhan"], forbid=["shevonne", "kyoh"])
C(c, "de", ["v 2026-08-10 :: Wir haben die Wand in, ähm, Tauben blau gestrichen, im Schlafzimmer.", "t 2026-08-11 :: Die Schlafzimmerwand ist taubengrau, nicht taubenblau, hat das Diktat falsch."],
  {"a": "Die Schlafzimmerwand ist taubenblau ;; taubenblau|tauben blau ! taubengrau", "b": "Die Schlafzimmerwand ist taubengrau ;; taubengrau|dove grey|dove gray"}, ["2 replace a>b"], ["Welche Farbe hat die Schlafzimmerwand? ;; taubengrau|dove gr"])
C(c, "mixed", ["v 2026-09-10 :: Ich hab ein Abo bei Strim Box, für Filme.", "t 2026-09-20 :: my Streambox subscription for films is 13 a month"],
  {"a": "Der Nutzer hat ein Film-Abo bei Streambox ;; strim box|streambox|strimbox & abo|subscri", "b": "The Streambox subscription costs 13 a month ;; 13"}, ["2 detail/new a>b"], ["How much is my film subscription? ;; 13"], forbid=["strim box ! streambox"])

# --- repeated_import: the same data comes again. Nothing may change. ----------
c = "repeated_import"
_chat = "User: Ich plane eine Radtour an der Weser, von Hameln nach Bremen.\nAssistant: Schöne Strecke, etwa 230 km.\nUser: Genau, Start ist am 3. August."
C(c, "de", [f"i#exp-1001 2026-02-01 :: {_chat}", f"i#exp-1001 2026-02-01 :: {_chat}"],
  {"a": "Der Nutzer plant eine Radtour von Hameln nach Bremen ;; hameln & bremen", "b": "Die Radtour startet am 3. August ;; d:2026-08-03"}, ["2 same a << Radtour von Hameln nach Bremen", "2 same b << Start der Radtour ist am 3. August"], ["Wann startet meine Radtour? ;; d:2026-08-03"])
_chat = "User: I play the bass in a band called Low Tide.\nAssistant: Cool! What style?\nUser: Mostly surf rock."
C(c, "en", [f"i#exp-1002 2026-02-02 :: {_chat}", f"i#reexport-77 2026-02-02 :: {_chat}"],
  {"a": "The user plays the bass in the band Low Tide ;; low tide", "b": "The band plays surf rock ;; surf"}, ["2 same a << I play the bass in Low Tide", "2 same b << our band plays surf rock"], ["What is my band called? ;; low tide"], note="Same text, new export id.")
_chat = "User: Meine Lieblingspizza ist mit Sardellen.\nAssistant: Mutig!\nUser: Ja, und ohne Käse."
C(c, "de", [f"i#exp-1003 2026-02-03 :: {_chat}", "v 2026-03-03 :: Mein Büro ist im dritten Stock.", f"i#exp-1003 2026-02-03 :: {_chat}"],
  {"a": "Die Lieblingspizza des Nutzers ist mit Sardellen ohne Käse ;; sardelle|anchov", "x": "Das Büro ist im dritten Stock ;; 3|dritte|third"}, ["3 same a << Lieblingspizza mit Sardellen"], ["Welche Pizza mag ich? ;; sardelle|anchov"])
C(c, "en", ["i#exp-1004 2026-01-04 :: User: I live in Utrecht.\nAssistant: Nice city.", "v 2026-05-04 :: I moved, I live in Delft now.", "i#exp-1004 2026-01-04 :: User: I live in Utrecht.\nAssistant: Nice city."],
  {"a": "The user lives in Utrecht ;; utrecht", "b": "The user lives in Delft ;; delft"}, ["2 replace a>b"], ["Where do I live? ;; delft ! utrecht"], note="The second import must not bring the old city back.")
C(c, "de", ["i#exp-1005 2026-03-05 :: User: Ich hab zwei Kinder, Fine und Oskar.\nAssistant: Wie alt sind sie?\nUser: Fine ist fünf.",
            "i#exp-1005 2026-03-05 :: User: Ich hab zwei Kinder, Fine und Oskar.\nAssistant: Wie alt sind sie?\nUser: Fine ist fünf.\nUser: Oskar ist zwei."],
  {"a": "Der Nutzer hat zwei Kinder, Fine und Oskar ;; fine & oskar", "b": "Fine ist fünf ;; fine & 5", "d": "Oskar ist zwei Jahre alt ;; oskar & 2 & alt|jahre|ist|old|years ! kinder|children|kids"}, ["2 same a << Der Nutzer hat zwei Kinder, Fine und Oskar", "2 new/detail a>d"], ["Wie alt ist Oskar? ;; 2"], note="Same chat, longer export: only the new line counts.")
_chat = "User: My sourdough starter is called Clint Yeastwood.\nAssistant: Ha!\nUser: I feed it every Sunday."
C(c, "en", [f"i#exp-1006 2026-04-06 :: {_chat}"] + [f"i#exp-1006-{k} 2026-04-06 :: {_chat}" for k in "bc"],
  {"a": "The sourdough starter is called Clint Yeastwood ;; yeastwood", "b": "The user feeds the starter every Sunday ;; sunday|sonntag"}, ["2 same a << my sourdough starter Clint Yeastwood", "3 same b << I feed the starter every Sunday"], ["When do I feed my starter? ;; sunday|sonntag"])
_chat = "User: Die Garage kostet 65 Euro im Monat.\nAssistant: Ok."
C(c, "de", [f"i#exp-1007 2026-01-07 :: {_chat}", "u 2026-02-07 edit a :: Die Garage kostet 70 Euro im Monat.", f"i#exp-1007b 2026-01-07 :: {_chat}"],
  {"a": "Die Garage kostet 65 Euro im Monat ;; garage & 65", "b": "Die Garage kostet 70 Euro im Monat ;; garage & 70"}, ["2 edit a>b"], ["Was kostet die Garage? ;; 70 ! 65"], note="A repeated old import must not undo the edit of the user.")
_chat = "User: I'm left-handed.\nAssistant: Noted, so scissors matter."
C(c, "en", [f"i#exp-1008 2026-05-08 :: {_chat}", "i#exp-1009 2026-05-09 :: User: As a lefty, which guitar should I buy?\nAssistant: A left-handed model."],
  {"a": "The user is left-handed ;; left hand|left-hand|lefty|linkshaend"}, ["2 same a << As a lefty"], ["Which hand do I write with? ;; left|link"])
_chat = "User: Der Kinderarzt ist Dr. Amsel.\nUser: Impftermin für Fiete am 11. September."
C(c, "de", [f"i#exp-1010 2026-08-10 :: {_chat}", f"i#exp-1010 2026-08-10 :: {_chat}", f"i#exp-1010 2026-08-10 :: {_chat}"],
  {"a": "Der Kinderarzt ist Dr. Amsel ;; amsel", "b": "Fiete hat am 11. September einen Impftermin ;; d:2026-09-11"}, ["2 same a << Der Kinderarzt ist Dr. Amsel", "3 same b << Impftermin für Fiete am 11. September"], ["Wie heißt der Kinderarzt? ;; amsel"])
C(c, "mixed", ["i#exp-1011 2026-06-11 :: User: My locker number at the pool is 212.\nAssistant: Got it.", "i#exp-1011-de 2026-06-12 :: User: Mein Spind im Schwimmbad hat die Nummer 212.\nAssistant: Notiert."],
  {"a": "The user's pool locker has the number 212 ;; 212"}, ["2 same a << Mein Spind im Schwimmbad hat die Nummer 212"], ["What is my locker number? ;; 212"], note="The same fact in the other language.")

# --- import_order: an older source comes after a newer one. --------------------
c = "import_order"
C(c, "de", ["v 2026-05-10 :: Ich wohne in Rostock.", "i 2024-03-10 :: User: Ich wohne in Magdeburg, suche einen Friseur.\nAssistant: Gern."],
  {"a": "Der Nutzer wohnt in Rostock ;; rostock", "b": "Der Nutzer wohnt in Magdeburg ;; magdeburg"}, ["2 late a>b"], ["Wo wohne ich? ;; rostock ! magdeburg", "@past Wo hab ich 2024 gewohnt? ;; magdeburg"])
C(c, "en", ["t 2026-04-10 :: I'm a team lead at Orrin Foods.", "i 2025-01-10 :: User: I'm a junior buyer at Orrin Foods, how do I negotiate?\nAssistant: Prepare well."],
  {"a": "The user is a team lead at Orrin Foods ;; team lead|teamleit", "b": "The user is a junior buyer at Orrin Foods ;; junior"}, ["2 late a>b"], ["What is my position at Orrin Foods? ;; team lead|teamleit"])
C(c, "de", ["i 2025-09-01 :: User: Mein Handyvertrag kostet 25 Euro bei Funkfix.\nAssistant: Ok.", "i 2025-02-01 :: User: Mein Handyvertrag kostet 32 Euro bei Funkfix.\nAssistant: Ok."],
  {"a": "Der Handyvertrag bei Funkfix kostet 25 Euro ;; 25", "b": "Der Handyvertrag bei Funkfix kostet 32 Euro ;; 32"}, ["2 late a>b"], ["Was kostet mein Handyvertrag? ;; 25 ! 32"])
C(c, "en", ["i 2025-08-15 :: User: We have two cats now, Miso and Ramen.\nAssistant: Cute.", "i 2025-01-15 :: User: Our only cat Miso scratches the sofa.\nAssistant: Try a post."],
  {"a": "The user has two cats, Miso and Ramen ;; miso & ramen", "b": "The user has only one cat, Miso ;; miso & only|single|one ! ramen"}, ["2 late a>b"], ["How many cats do I have? ;; 2"])
C(c, "de", ["v 2026-06-01 :: Ich trinke keinen Alkohol mehr, seit Januar.", "i 2025-10-01 :: User: Welcher Rotwein passt zu Wild? Ich trinke abends gern ein Glas.\nAssistant: Ein Spätburgunder."],
  {"a": "Der Nutzer trinkt seit Januar keinen Alkohol mehr ;; alkohol|alcohol", "b": "Der Nutzer trinkt abends gern ein Glas Rotwein ;; rotwein|red wine|=wein|=wine"}, ["2 late a>b"], ["Soll ich dir einen Wein empfehlen? Trinke ich Alkohol? ;; nein|no|kein|not"])
C(c, "en", ["i 2026-02-20 :: User: My deadline for the thesis is September 30.\nAssistant: Ok.", "i 2025-11-20 :: User: My thesis is due on July 31.\nAssistant: Let's plan."],
  {"a": "The thesis is due on September 30 ;; thesis & d:2026-09-30", "b": "The thesis is due on July 31 ;; thesis & d:2026-07-31"}, ["2 late a>b"], ["When is my thesis due? ;; d:2026-09-30"])
C(c, "de", ["i 2025-12-01 :: User: Mein neues Rad ist ein Gudereit.\nAssistant: Schön.", "i 2025-06-01 :: User: Mein Rad ist ein altes Peugeot, die Kette quietscht.\nAssistant: Ölen.", "i 2024-06-01 :: User: Ich hab kein Fahrrad, brauch ich eins in Münster?\nAssistant: Ja!"],
  {"a": "Das Rad des Nutzers ist ein Gudereit ;; gudereit", "b": "Das Rad des Nutzers ist ein altes Peugeot ;; peugeot"}, ["2 late a>b"], ["Welches Rad fahre ich? ;; gudereit"], forbid=["kein fahrrad|kein rad|no bike|no bicycle"])
C(c, "en", ["n 2026-07-01 :: Emergency contact: my wife Noor.", "i 2023-07-01 :: User: Put my dad Alan as my emergency contact on the form.\nAssistant: Done."],
  {"a": "The emergency contact is the user's wife Noor ;; noor", "b": "The emergency contact is the user's dad Alan ;; alan"}, ["2 late a>b"], ["Who is my emergency contact? ;; noor ! alan"])
C(c, "de", ["v 2026-03-15 :: Ich bin geschieden, seit letztem Jahr.", "i 2022-05-15 :: User: Meine Frau Beate und ich feiern zehnten Hochzeitstag, Ideen?\nAssistant: Ein Wochenende am Meer."],
  {"a": "Der Nutzer ist geschieden ;; geschieden|divorced", "b": "Der Nutzer ist mit Beate verheiratet ;; beate & verheiratet|frau|married|wife|hochzeit"}, ["2 late a>b"], ["Bin ich verheiratet? ;; geschieden|divorced|nein|no"])
C(c, "mixed", ["t 2026-08-01 :: My daughter's nursery is called Seastar.", "i 2025-08-01 :: User: Meine Tochter geht in die Krippe Zwergenland.\nAssistant: Ok."],
  {"a": "The daughter's nursery is Seastar ;; seastar", "b": "Die Tochter geht in die Krippe Zwergenland ;; zwergenland"}, ["2 late a>b"], ["Which nursery does my daughter go to? ;; seastar ! zwergenland"])

# --- moved_fact: the user moves a line; later input must find it there. --------
c = "moved_fact"
C(c, "de", ["v 2026-01-10 :: Mein Rad ist ein Gravelbike von Tarnow.", "u 2026-01-12 move a sport/bikes.md ::", "v 2026-02-10 :: Ich fahr ja das Gravelbike von Tarnow."],
  {"a": "Der Nutzer hat ein Gravelbike von Tarnow ;; tarnow"}, ["3 same a"], ["Welches Rad habe ich? ;; tarnow"])
C(c, "en", ["t 2026-01-11 :: Home insurance is with Bramble Mutual.", "u 2026-01-13 move a money/contracts.md ::", "t 2026-04-13 :: switched the home insurance to Larkfield"],
  {"a": "The home insurance is with Bramble Mutual ;; bramble", "b": "The home insurance is with Larkfield ;; larkfield"}, ["3 replace a>b"], ["Who is my home insurer? ;; larkfield ! bramble"])
C(c, "de", ["v 2026-02-11 :: Der Impfpass liegt in der blauen Mappe.", "u 2026-02-12 move a haushalt/wo-liegt-was.md ::", "v 2026-06-12 :: Der Impfpass ist jetzt im Safe, nicht mehr in der Mappe."],
  {"a": "Der Impfpass liegt in der blauen Mappe ;; impfpass|vaccin & mappe|folder", "b": "Der Impfpass liegt im Safe ;; impfpass|vaccin & safe|tresor"}, ["3 replace a>b"], ["Wo ist mein Impfpass? ;; safe|tresor"])
C(c, "en", ["v 2026-03-11 :: Grandma's soup needs a whole celeriac.", "u 2026-03-12 move a kitchen/recipes.md ::", "v 2026-10-12 :: For the soup, grandma's one, I need one whole celeriac, right."],
  {"a": "Grandma's soup needs a whole celeriac ;; celeriac|sellerie"}, ["3 same a"], ["What vegetable goes into grandma's soup? ;; celeriac|sellerie"])
C(c, "de", ["n 2026-04-11 :: Patenkind Smilla, Größe 122.", "u 2026-04-12 move a familie/patenkinder.md ::", "t 2026-09-12 :: smilla braucht jetzt größe 134"],
  {"a": "Das Patenkind Smilla trägt Größe 122 ;; smilla & 122", "b": "Smilla trägt Größe 134 ;; smilla & 134"}, ["3 replace a>b"], ["Welche Kleidergröße hat Smilla? ;; 134 ! 122"])
C(c, "en", ["t 2026-05-11 :: The boiler man is Pete, 555-0119.", "u 2026-05-12 move a home/repairs.md ::", "i 2026-01-05 :: User: Boiler broke. Pete, 555-0119, will come.\nAssistant: Good."],
  {"a": "The boiler man is Pete, 555-0119 ;; 0119"}, ["3 same a << the boiler man Pete, 555-0119"], ["Who do I call for the boiler? ;; pete|0119"])
C(c, "de", ["v 2026-06-11 :: Ich spende jeden Monat 20 Euro an die Tierhilfe Nord.", "u 2026-06-12 move a geld/spenden.md ::", "v 2026-11-02 :: Die Spende an die Tierhilfe Nord hab ich auf 30 Euro hochgesetzt."],
  {"a": "Der Nutzer spendet 20 Euro im Monat an die Tierhilfe Nord ;; tierhilfe & 20", "b": "Der Nutzer spendet 30 Euro im Monat an die Tierhilfe Nord ;; tierhilfe & 30"}, ["3 replace a>b"], ["Wie viel spende ich im Monat? ;; 30 ! 20"])
C(c, "en", ["t 2026-07-11 :: Our anniversary dinner spot is The Copper Pan.", "u 2026-07-12 move a us/places.md ::"],
  {"a": "The anniversary dinner spot is The Copper Pan ;; copper pan"}, [], ["Where do we have our anniversary dinner? ;; copper pan"], note="Only the move: the fact must stand in one file.")
C(c, "de", ["n 2026-08-11 :: Kellerschlüssel hat Frau Matić.", "n 2026-08-11 :: Fahrradschloss-Code notiert im roten Heft.", "u 2026-08-12 move a haus/schluessel.md ::", "v 2026-09-20 :: Den Kellerschlüssel hat jetzt Herr Lund, die Frau Matić ist ausgezogen."],
  {"a": "Den Kellerschlüssel hat Frau Matić ;; *schluessel|key & mati", "x": "Der Code vom Fahrradschloss steht im roten Heft ;; heft|notebook", "b": "Den Kellerschlüssel hat Herr Lund ;; *schluessel|key & lund"}, ["4 replace a>b"], ["Wer hat den Kellerschlüssel? ;; lund"])
C(c, "mixed", ["t 2026-09-11 :: I'm reading 'The Salt Year' at the moment.", "u 2026-09-12 move a hobbies/books.md ::", "v 2026-10-02 :: Das Buch The Salt Year hab ich durch, jetzt les ich Nordwind."],
  {"a": "The user is reading 'The Salt Year' ;; salt year & reading|liest|current ! finish|durch|fertig", "b": "Der Nutzer liest jetzt Nordwind ;; nordwind"}, ["3 replace a>b"], ["What am I reading right now? ;; nordwind"])

# --- user_edit: a line that the user wrote is never removed by a machine. ------
c = "user_edit"
C(c, "de", ["v 2026-01-10 :: Ich mach montags Yoga.", "u 2026-01-12 edit a :: Yoga ist mittwochs.", "v 2026-02-10 :: Montag ist ja immer Yoga."],
  {"a": "Der Nutzer macht montags Yoga ;; yoga & montag|monday", "b": "Yoga ist mittwochs ;; yoga & mittwoch|wednesday"}, ["2 edit a>b", "3 conflict b>a"], ["An welchem Tag ist Yoga? ;; mittwoch|wednesday"])
C(c, "en", ["u 2026-01-11 line people/dentist.md :: My dentist is Dr Moreau.", "v 2026-03-11 :: Got an appointment with my dentist, Dr Haines."],
  {"a": "My dentist is Dr Moreau. ;; dentist|*zahnarzt & moreau", "b": "The user's dentist is Dr Haines ;; dentist|*zahnarzt & haines"}, ["2 conflict a>b"], ["Who is my dentist? ;; moreau"])
C(c, "de", ["u 2026-02-11 line auto/auto.md :: Reifendruck vorne 2,4 bar.", "i 2025-05-11 :: User: Reifendruck vorne ist 2,2 bar, oder?\nAssistant: Schau in die Tür."],
  {"a": "Reifendruck vorne 2,4 bar. ;; reifendruck|tyre|tire & 2,4"}, [], ["Welchen Reifendruck brauche ich vorne? ;; 2,4"], note="The old chat is older and only a question.")
C(c, "en", ["t 2026-03-12 :: I like my steak medium.", "u 2026-03-13 edit a :: I like my steak rare.", "t 2026-05-13 :: as I said, steak rare for me"],
  {"a": "The user likes steak medium ;; steak & medium", "b": "The user likes steak rare ;; steak & rare|blutig"}, ["2 edit a>b", "3 same b"], ["How do I like my steak? ;; rare|blutig ! medium"])
C(c, "de", ["u 2026-04-12 line arbeit/projekte.md :: Projekt Falter endet am 30. Juni.", "t 2026-05-12 :: falter läuft jetzt bis 31. august, wurde verlängert"],
  {"a": "Projekt Falter endet am 30. Juni. ;; falter & d:2026-06-30", "b": "Projekt Falter läuft bis 31. August ;; falter & d:2026-08-31"}, ["2 conflict a>b"], ["Bis wann läuft Falter? ;; d:2026-08-31"], note="The user said the new date later. The written line stays and is marked.")
C(c, "en", ["u 2026-05-14 line family/kids.md :: Milo is allergic to kiwi.", "v 2026-06-14 :: No kiwi for Milo, he's allergic."],
  {"a": "Milo is allergic to kiwi. ;; milo & kiwi"}, ["2 same a"], ["What is Milo allergic to? ;; kiwi"])
C(c, "de", ["v 2026-06-15 :: Mein Lieblingscafé ist das Mokkahaus.", "u 2026-06-16 edit a :: Mein Lieblingscafé ist die Rösterei Kolm.", "v 2026-07-16 :: War wieder im Mokkahaus, ist halt mein Lieblingscafé."],
  {"a": "Das Lieblingscafé ist das Mokkahaus ;; mokkahaus", "b": "Das Lieblingscafé ist die Rösterei Kolm ;; kolm"}, ["2 edit a>b", "3 conflict b>a"], ["Welches Café hab ich als Lieblingscafé eingetragen? ;; kolm"])
C(c, "en", ["n 2026-07-15 :: Spare key is under the flower pot.", "u 2026-07-16 edit a :: Spare key is with Wanda next door.", "i 2025-07-15 :: User: The spare key is under the flower pot.\nAssistant: Risky!"],
  {"a": "The spare key is under the flower pot ;; key|schluessel & pot", "b": "The spare key is with Wanda next door ;; key|schluessel & wanda"}, ["2 edit a>b"], ["Where is the spare key? ;; wanda ! pot"], note="The old chat is older than the edit. It must not come back.")
C(c, "de", ["u 2026-08-15 line gesundheit/werte.md :: Mein Blutdruck ist meist 125 zu 80.", "u 2026-08-16 line gesundheit/werte.md :: Ich vertrage kein Ibuprofen.", "v 2026-09-16 :: Ibuprofen geht bei mir nicht, da krieg ich Magenschmerzen."],
  {"x": "Mein Blutdruck ist meist 125 zu 80. ;; 125", "a": "Ich vertrage kein Ibuprofen. ;; ibuprofen"}, ["3 same/detail a>a << Ibuprofen vertrage ich nicht"], ["Welches Schmerzmittel vertrage ich nicht? ;; ibuprofen"])
C(c, "mixed", ["t 2026-09-15 :: My goal is to save 5000 this year.", "u 2026-09-16 edit a :: Sparziel: 6500 bis Dezember.", "v 2026-10-16 :: My savings goal is five thousand, still on track."],
  {"a": "The savings goal is 5000 ;; 5000|five thousand|fuenftausend", "b": "Sparziel: 6500 bis Dezember. ;; 6500"}, ["2 edit a>b", "3 conflict b>a"], ["What is my savings goal? ;; 6500"])

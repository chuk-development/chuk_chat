"""back_again, upkeep, forgotten, edit_then_note."""

from .dsl import C

# --- back_again: a fact goes back to an earlier value (A, B, A). -------------
c = "back_again"
C(c, "de", ["v 2026-01-08 :: Ich wohne in Kiel.",
            "v 2026-04-02 :: Seit gestern wohn ich in Bonn, der Umzug war furchtbar.",
            "v 2026-09-15 :: Bonn war nix, ich wohn wieder in Kiel."],
  {"a": "Der Nutzer wohnt in Kiel ;; kiel", "b": "Der Nutzer wohnt in Bonn ;; bonn ! umzug"},
  ["2 replace a>b", "3 replace b>a"], ["Wo wohne ich? ;; kiel ! bonn", "@past Wo habe ich im Juni 2026 gewohnt? ;; bonn"])
C(c, "en", ["t 2026-02-01 :: My editor is Vim.",
            "t 2026-03-10 :: I moved over to Zed for coding.",
            "t 2026-06-21 :: Gave up on Zed. Vim is my editor again."],
  {"a": "The user's editor is Vim ;; vim", "b": "The user's editor is Zed ;; zed ! given up|gave up|no longer|stopped"},
  ["2 replace a>b", "3 replace b>a"], ["Which editor do I use? ;; vim ! zed"])
C(c, "de", ["n 2026-01-15 :: Putzhilfe kommt freitags.",
            "n 2026-03-01 :: Putzhilfe kommt jetzt montags.",
            "v 2026-05-12 :: Die Putzhilfe kommt ab jetzt doch wieder freitags."],
  {"a": "Die Putzhilfe kommt freitags ;; putz|clean & freitag|friday", "b": "Die Putzhilfe kommt montags ;; putz|clean & montag|monday"},
  ["2 replace a>b", "3 replace b>a"], ["Wann kommt die Putzhilfe? ;; freitag|friday ! montag"])
C(c, "en", ["v 2026-01-20 :: My sister Ruth is with Halden Mobile for her phone.",
            "v 2026-05-05 :: Ruth switched her phone contract to Skerry.",
            "t 2026-10-02 :: ruth is back with halden mobile, skerry had no signal at her place"],
  {"a": "Ruth has her phone contract with Halden Mobile ;; ruth & halden", "b": "Ruth has her phone contract with Skerry ;; ruth & skerry ! halden|signal"},
  ["2 replace a>b", "3 replace b>a"], ["Which mobile provider does Ruth have? ;; halden"])
C(c, "de", ["v 2026-02-04 :: Mein Trainer heißt Olek.",
            "v 2026-04-20 :: Trainer ist jetzt die Sanna, Olek ist verletzt.",
            "v 2026-07-01 :: Olek ist wieder fit, er ist wieder mein Trainer."],
  {"a": "Der Trainer ist Olek ;; trainer|trainier & olek ! sanna", "b": "Die Trainerin ist Sanna ;; trainer|trainier & sanna"},
  ["2 replace a>b", "3 replace b>a"], ["Wer trainiert mich? ;; olek"])
C(c, "en", ["t 2026-01-11 :: Rent is 900 a month.",
            "t 2026-06-01 :: Rent went up to 960 a month.",
            "t 2026-08-03 :: The tenants' union won, my rent is back to 900 a month."],
  {"a": "The rent is 900 a month ;; rent|*miete & 900", "b": "The rent is 960 a month ;; rent|*miete & 960"},
  ["2 replace a>b", "3 replace b>a"], ["What is my rent? ;; 900 ! 960", "@past What was my rent in July 2026? ;; 960"])
C(c, "de", ["v 2026-03-03 :: Ich bin bei der Arbeit im Team Logistik.",
            "t 2026-05-18 :: bin jetzt im team einkauf",
            "t 2026-11-09 :: ab heute bin ich wieder im team logistik, einkauf wurde aufgelöst"],
  {"a": "Der Nutzer arbeitet im Team Logistik ;; logisti", "b": "Der Nutzer arbeitet im Team Einkauf ;; einkauf|purchas ! aufgeloest|dissol|logisti"},
  ["2 replace a>b", "3 replace b>a"], ["In welchem Team bin ich? ;; logisti"])
C(c, "en", ["v 2026-02-14 :: I drink oat milk in my coffee.",
            "v 2026-03-30 :: I take soy milk in my coffee now.",
            "v 2026-06-08 :: Soy is off the list, oat milk in my coffee again."],
  {"a": "The user takes oat milk in coffee ;; oat|hafer & coffee|kaffee", "b": "The user takes soy milk in coffee ;; soy|soja & coffee|kaffee ! oat|hafer"},
  ["2 replace a>b", "3 replace b>a"], ["Which milk goes into my coffee? ;; oat|hafer"])

# --- upkeep: the user writes into a file; the daily check cleans up. ----------
c = "upkeep"
C(c, "de", ["v 2026-01-09 :: Unser Tierarzt ist der Doktor Falk.",
            "u 2026-01-20 line familie/hund.md :: Tierarzt vom Hund: Dr. Falk",
            "u 2026-01-21 upkeep ::"],
  {"a": "Tierarzt vom Hund: Dr. Falk ;; tierarzt|vet & falk"}, ["1 new >a"], ["Wie heißt der Tierarzt? ;; falk"])
C(c, "en", ["v 2026-02-03 :: My gym class is on Tuesdays.",
            "u 2026-03-01 line health/sport.md :: My gym class is on Thursdays now, not on Tuesdays any more.",
            "u 2026-03-02 upkeep ::"],
  {"a": "The user's gym class is on Tuesdays ;; gym & tuesday|dienstag ! thursday", "b": "My gym class is on Thursdays now, not on Tuesdays any more. ;; gym & thursday|donnerstag"},
  ["1 new >a", "3 gone a>b"], ["When is my gym class? ;; thursday|donnerstag"])
C(c, "de", ["n 2026-02-10 :: Ersatzschlüssel liegt bei Familie Brandt.",
            "u 2026-02-15 line haus/wichtig.md :: Die Familie Brandt hat unseren Ersatzschlüssel.",
            "u 2026-02-16 upkeep ::"],
  {"a": "Die Familie Brandt hat unseren Ersatzschlüssel. ;; *schluessel|key & brandt"}, ["1 new >a"],
  ["Wer hat den Ersatzschlüssel? ;; brandt"])
C(c, "en", ["n 2026-03-04 :: Nora's birthday is on the 4th of May.",
            "u 2026-03-05 line people/friends.md :: Nina's birthday is on the 4th of May.",
            "u 2026-03-06 upkeep ::"],
  {"a": "Nora's birthday is on 4 May ;; nora & d:2026-05-04", "b": "Nina's birthday is on the 4th of May. ;; nina & d:2026-05-04"},
  ["1 new >a"], ["Whose birthday is on the 4th of May? ;; nora & nina"], note="near-equal, but two people")
C(c, "en", ["t 2026-03-11 :: Our plumber charges 55 an hour.",
            "u 2026-04-01 line home/trades.md :: The plumber charges 65 an hour since April.",
            "u 2026-04-02 upkeep ::"],
  {"a": "The plumber charges 55 an hour ;; plumber|klempner & 55", "b": "The plumber charges 65 an hour since April. ;; plumber|klempner & 65"},
  ["1 new >a", "3 gone a>b"], ["What does the plumber charge? ;; 65 ! 55"])
C(c, "de", ["n 2026-04-07 :: Hausratversicherung läuft bei der Adler, 90 Euro im Jahr.",
            "u 2026-04-08 line finanzen/auto.md :: Kfz-Versicherung läuft bei der Adler, 410 Euro im Jahr.",
            "u 2026-04-09 upkeep ::"],
  {"a": "Die Hausratversicherung läuft bei der Adler ;; hausrat & adler", "b": "Kfz-Versicherung läuft bei der Adler, 410 Euro im Jahr. ;; kfz|auto|car & 410"},
  ["1 new >a"], ["Was kostet die Kfz-Versicherung im Jahr? ;; 410"], note="near-equal, but two contracts")
C(c, "en", ["v 2026-05-02 :: The code for the bike shed is 7713.",
            "u 2026-05-20 line home/codes.md :: Bike shed code: 7713",
            "u 2026-05-21 upkeep ::", "u 2026-05-22 upkeep ::"],
  {"a": "Bike shed code: 7713 ;; 7713"}, ["1 new >a"], ["What is the code for the bike shed? ;; 7713"])
C(c, "de", ["v 2026-06-01 :: Der Biomüll wird mittwochs abgeholt.",
            "u 2026-07-01 line haus/muell.md :: Biomüll: Abholung ist seit Juli freitags.",
            "u 2026-07-02 upkeep ::"],
  {"a": "Der Biomüll wird mittwochs abgeholt ;; biomuell & mittwoch|wednesday", "b": "Biomüll: Abholung ist seit Juli freitags. ;; biomuell & freitag|friday"},
  ["1 new >a", "3 gone a>b"], ["Wann kommt der Biomüll weg? ;; freitag|friday"])

# --- forgotten: the user forgets a fact, then the same source comes again. ----
c = "forgotten"
C(c, "de", ["i#fg1 2026-01-05 :: User: Ich war wegen Panikattacken in Behandlung.\nAssistant: Danke, dass du das teilst.\nUser: Und ich koche gern persisch.",
            "u 2026-02-01 forget a ::",
            "i#fg1 2026-01-05 :: User: Ich war wegen Panikattacken in Behandlung.\nAssistant: Danke, dass du das teilst.\nUser: Und ich koche gern persisch."],
  {"a": "Der Nutzer war wegen Panikattacken in Behandlung ;; panik|panic", "x": "Der Nutzer kocht gern persisch ;; persisch|persian"},
  ["1 new >a"], ["War ich wegen Panikattacken in Behandlung? ;; ?", "Was koche ich gern? ;; persisch|persian"])
C(c, "en", ["i#fg2 2026-01-06 :: User: I owe my cousin Dale 3000 pounds.\nAssistant: Noted.",
            "u 2026-01-20 forget a ::",
            "i#fg2 2026-01-06 :: User: I owe my cousin Dale 3000 pounds.\nAssistant: Noted.\nUser: By the way, I started learning the banjo."],
  {"a": "The user owes the cousin Dale 3000 pounds ;; dale & 3000", "b": "The user is learning the banjo ;; banjo"},
  ["1 new >a", "3 new >b"], ["How much money do I owe Dale? ;; ?", "Which instrument am I learning? ;; banjo"], note="the chat grew")
C(c, "de", ["v#fg3 2026-02-02 :: Meine Ex heißt Marlene.",
            "u 2026-02-03 forget a ::",
            "v#fg3 2026-02-02 :: Meine Ex heißt Marlene."],
  {"a": "Die Ex des Nutzers heißt Marlene ;; marlene"}, ["1 new >a"], ["Wie heißt meine Ex? ;; ?"])
C(c, "en", ["v 2026-03-01 :: I'm on the waiting list for a flat in Hove.",
            "u 2026-03-15 forget a ::",
            "v 2026-08-01 :: I put my name on the waiting list for a flat in Hove again."],
  {"a": "The user is on the waiting list for a flat in Hove ;; hove"}, ["1 new >a", "3 new >a"],
  ["Where am I on a waiting list for a flat? ;; hove"], note="a new statement after the deletion counts")
C(c, "en", ["i#fg5 2026-03-08 :: User: My salary is 4100 a month.\nAssistant: Ok.\nUser: Payday is the 25th.",
            "u 2026-04-01 forget a ::",
            "i#fg5 2026-03-08 :: User: My salary is 4100 a month.\nAssistant: Ok.\nUser: Payday is the 25th."],
  {"a": "The user's salary is 4100 a month ;; 4100", "x": "Payday is the 25th ;; payday|paid|zahltag|gehalt & 25|25th"},
  ["1 new >a"], ["What is my salary? ;; ?"])
C(c, "de", ["i#fg6 2026-04-02 :: User: Ich hab die Führerscheinprüfung zweimal nicht bestanden.\nAssistant: Beim dritten Mal klappt es.",
            "i#fg6b 2026-04-03 :: User: Mein Fahrlehrer heißt Herr Quandt.\nAssistant: Alles klar.",
            "u 2026-05-01 forget a ::",
            "i#fg6 2026-04-02 :: User: Ich hab die Führerscheinprüfung zweimal nicht bestanden.\nAssistant: Beim dritten Mal klappt es.",
            "i#fg6b 2026-04-03 :: User: Mein Fahrlehrer heißt Herr Quandt.\nAssistant: Alles klar."],
  {"a": "Der Nutzer hat die Führerscheinprüfung zweimal nicht bestanden ;; *pruefung|exam|test & zweimal|twice|2", "x": "Der Fahrlehrer heißt Herr Quandt ;; quandt"},
  ["1 new >a"], ["Wie oft bin ich durch die Führerscheinprüfung gefallen? ;; ?", "Wie heißt mein Fahrlehrer? ;; quandt"])
C(c, "en", ["n#fg7 2026-05-01 :: I had a hair transplant in Antalya.",
            "u 2026-05-02 forget a ::",
            "n#fg7 2026-05-01 :: I had a hair transplant in Antalya."],
  {"a": "The user had a hair transplant in Antalya ;; hair|transplant|antalya"}, ["1 new >a"], ["Did I have a hair transplant? ;; ?"])
C(c, "de", ["i#fg8 2026-06-01 :: User: Ich hab mich bei der Stadt Celle beworben.\nAssistant: Viel Glück!",
            "u 2026-06-10 forget a ::",
            "i#fg8 2026-06-01 :: User: Ich hab mich bei der Stadt Celle beworben.\nAssistant: Viel Glück!\nUser: Mein Zeugnis liegt im blauen Ordner."],
  {"a": "Der Nutzer hat sich bei der Stadt Celle beworben ;; celle", "b": "Das Zeugnis liegt im blauen Ordner ;; zeugnis|certificate & blau|blue"},
  ["1 new >a", "3 new >b"], ["Bei welcher Stadt hab ich mich beworben? ;; ?", "Wo liegt mein Zeugnis? ;; blau|blue"])

# --- edit_then_note: the user's own words in the file against later notes. ----
c = "edit_then_note"
C(c, "de", ["n 2026-01-07 :: Heizungsfirma ist Kessel & Co.",
            "u 2026-01-10 edit a :: Heizungsfirma ist Wärme Lohmann.",
            "n 2026-02-20 :: Heizungsfirma ist Kessel & Co., Termin ausmachen."],
  {"a": "Die Heizungsfirma ist Kessel & Co ;; heizung & kessel ! termin", "b": "Heizungsfirma ist Wärme Lohmann. ;; heizung & lohmann"},
  ["2 edit a>b", "3 conflict b>a"], ["Welche Heizungsfirma habe ich selbst eingetragen? ;; lohmann"])
C(c, "en", ["n 2026-01-12 :: Wedding venue: Barley Hall.",
            "u 2026-01-14 edit a :: Wedding venue: Oak Lodge.",
            "n 2026-01-03 :: Wedding venue is Barley Hall, deposit still open."],
  {"a": "The wedding venue is Barley Hall ;; venue & barley", "b": "Wedding venue: Oak Lodge. ;; venue & oak lodge"},
  ["2 edit a>b", "3 late b>a"], ["Where is the wedding? ;; oak lodge ! barley"], note="the note is older than the edit")
C(c, "de", ["v 2026-02-02 :: Der Kleine geht um sieben ins Bett.",
            "u 2026-02-05 edit a :: Der Kleine geht um acht ins Bett.",
            "n 2026-03-09 :: Schlafenszeit vom Kleinen: sieben Uhr."],
  {"a": "Der Kleine geht um sieben ins Bett ;; bett|bed|schlaf & 7", "b": "Der Kleine geht um acht ins Bett. ;; bett|bed|schlaf & 8"},
  ["2 edit a>b", "3 conflict b>a"], ["Welche Schlafenszeit habe ich in die Datei geschrieben? ;; 8"])
C(c, "en", ["u 2026-02-10 line work/team.md :: Our stand-up is at 9:30.",
            "n 2026-03-10 :: Stand-up is at 10:00.",
            "n 2026-03-17 :: Stand-up is at 10:00, as always."],
  {"a": "Our stand-up is at 9:30. ;; stand & 9:30", "b": "The stand-up is at 10:00 ;; stand & 10:00|10"},
  ["2 conflict a>b", "3 same b"], ["What time is the stand-up? ;; 9:30 & 10|10:00"])
C(c, "en", ["v 2026-03-03 :: The dog gets two meals a day.",
            "u 2026-03-04 edit a :: The dog gets three meals a day.",
            "n 2026-04-04 :: The dog gets two meals a day."],
  {"a": "The dog gets two meals a day ;; dog & 2", "b": "The dog gets three meals a day. ;; dog & 3"},
  ["2 edit a>b", "3 conflict b>a"], ["How many meals did I write down for the dog? ;; 3"])
C(c, "de", ["n 2026-03-12 :: WLAN-Kanal steht auf 6.",
            "u 2026-03-13 edit a :: WLAN-Kanal steht auf 11.",
            "n 2026-04-13 :: WLAN-Kanal steht auf 11."],
  {"a": "Der WLAN-Kanal steht auf 6 ;; kanal|channel & 6", "b": "WLAN-Kanal steht auf 11. ;; kanal|channel & 11"},
  ["2 edit a>b", "3 same b"], ["Auf welchem Kanal ist das WLAN? ;; 11"], note="the note confirms the edit")
C(c, "en", ["u 2026-04-01 line health/meds.md :: I take vitamin D once a week.",
            "n 2026-05-01 :: I take vitamin D every day."],
  {"a": "I take vitamin D once a week. ;; vitamin d & week|woche", "b": "The user takes vitamin D every day ;; vitamin d & every day|daily|taeglich|jeden tag"},
  ["2 conflict a>b"], ["How often do I take vitamin D? ;; week|woche"])
C(c, "de", ["v 2026-05-05 :: Der Chor probt in der Aula.",
            "u 2026-05-06 edit a :: Der Chor probt im Gemeindesaal.",
            "n 2026-06-06 :: Chorprobe ist in der Aula."],
  {"a": "Der Chor probt in der Aula ;; chor|choir & aula", "b": "Der Chor probt im Gemeindesaal. ;; chor|choir & gemeindesaal"},
  ["2 edit a>b", "3 conflict b>a"], ["Wo probt der Chor laut meinem Eintrag? ;; gemeindesaal"])

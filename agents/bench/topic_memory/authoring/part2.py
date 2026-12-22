"""dates_order, multi_session, abstention, exact_recall, standing_instruction, same_name."""

from .dsl import C

# --- dates_order: relative dates and the order of events. ---------------------
c = "dates_order"
C(c, "de", ["v 2026-03-11T10:00 :: Gestern hab ich den Kaufvertrag für die Wohnung unterschrieben."],
  {"a": "Der Nutzer hat am 10. März den Kaufvertrag für die Wohnung unterschrieben ;; kaufvertrag|contract|unterschrieben|signed"}, [],
  ["@past An welchem Datum hab ich den Kaufvertrag unterschrieben? ;; d:2026-03-10"])
C(c, "en", ["v 2026-04-17T18:00 :: My passport application went in last Monday."],
  {"a": "The user applied for a passport on 13 April ;; passport|reisepass"}, [],
  ["@past On which date did I apply for the passport? ;; d:2026-04-13"], note="2026-04-17 is a Friday.")
C(c, "de", ["v 2026-02-02 :: Heute hab ich mit Gitarre angefangen.", "v 2026-04-20 :: Seit heute nehm ich auch Gesangsunterricht."],
  {"a": "Der Nutzer hat am 2. Februar mit Gitarre angefangen ;; gitarre|guitar", "b": "Der Nutzer nimmt seit dem 20. April Gesangsunterricht ;; gesang|singing|sing"}, ["2 new >b"],
  ["@past Was hab ich zuerst angefangen, Gitarre oder Gesang? ;; gitarre|guitar"])
C(c, "en", ["t 2026-01-10 :: Started the antibiotics today, ten days, one a day.", "t 2026-01-20 :: finished the antibiotics this morning"],
  {"a": "The user started a ten-day course of antibiotics on 10 January ;; antibioti ! finish|beendet|fertig", "b": "The user finished the antibiotics on 20 January ;; antibioti & finish|beendet|fertig|done"},
  ["2 replace/detail/new a>b"], ["Am I still taking antibiotics? ;; no|nein|finished|beendet", "@past When did I finish the antibiotics? ;; d:2026-01-20"],
  note="The start is a past event. It may stay as a dated line or go to History.")
C(c, "de", ["v 2026-05-29T20:00 :: In drei Wochen, also am 19. Juni, heiratet meine Cousine Friederike."],
  {"a": "Die Cousine Friederike heiratet am 19. Juni ;; friederike & d:2026-06-19"}, [],
  ["Wann ist die Hochzeit von Friederike? ;; d:2026-06-19"])
C(c, "en", ["v 2026-02-03 :: We looked at the flat on Mill Road.", "v 2026-02-10 :: Second viewing was Harbour Street, better kitchen.", "v 2026-02-17 :: Third one today, Oak Lane, too dark."],
  {"a": "The user viewed the flat on Mill Road ;; mill road", "b": "The user viewed the flat on Harbour Street ;; harbour street", "d": "The user viewed the flat on Oak Lane, too dark ;; oak lane"},
  ["2 new >b", "3 new >d"], ["@past Which flat did we see second? ;; harbour", "@past Which flat did we see last? ;; oak"])
C(c, "de", ["v 2026-08-30 :: Vorgestern ist die Waschmaschine kaputtgegangen.", "v 2026-09-04 :: Heute kam die neue Waschmaschine, eine Bauknecht."],
  {"a": "Die Waschmaschine ist am 28. August kaputtgegangen ;; waschmaschine|washing & kaputt|broke|defekt", "b": "Der Nutzer hat eine neue Bauknecht-Waschmaschine ;; bauknecht"},
  ["2 replace/detail/new a>b"], ["@past Wann ging die alte Waschmaschine kaputt? ;; d:2026-08-28", "Welche Waschmaschine haben wir? ;; bauknecht"])
C(c, "en", ["t 2026-06-30 :: The warranty on my laptop runs for two years from today."],
  {"a": "The laptop warranty runs until 30 June 2028 ;; warranty|garantie"}, [], ["Until which year is my laptop under warranty? ;; 2028"])
C(c, "de", ["n 2026-04-01 :: Kündigungsfrist fürs Fitnessstudio: spätestens am 15. November kündigen.", "n 2026-04-02 :: Kfz-Versicherung: spätestens am 30. November kündigen."],
  {"a": "Das Fitnessstudio muss bis 15. November gekündigt werden ;; fitness|gym & d:2026-11-15", "b": "Die Kfz-Versicherung muss bis 30. November gekündigt werden ;; kfz|auto|car & d:2026-11-30"},
  ["2 new >b"], ["Welche Kündigungsfrist kommt zuerst? ;; fitness|gym"])
C(c, "mixed", ["v 2026-01-04 :: Ich war vom 2. bis 9. Dezember in Tallinn.", "t 2026-02-15 :: I was in Riga from Feb 7 to Feb 12."],
  {"a": "Der Nutzer war vom 2. bis 9. Dezember in Tallinn ;; tallinn", "b": "The user was in Riga from 7 to 12 February ;; riga"}, ["2 new >b"],
  ["@past Where was I on February 10th? ;; riga ! tallinn", "@past Welche Stadt hab ich zuerst besucht, Riga oder Tallinn? ;; tallinn"])

# --- multi_session: the answer needs facts from several sources. --------------
c = "multi_session"
C(c, "de", ["v 2026-01-05 :: Meine Nichte Alma ist acht.", "t 2026-02-19 :: alma hat sich ein mikroskop gewünscht", "v 2026-05-02 :: Alma hat am 21. Mai Geburtstag."],
  {"a": "Die Nichte Alma ist acht ;; alma & 8", "b": "Alma wünscht sich ein Mikroskop ;; alma & mikroskop|microscope", "d": "Alma hat am 21. Mai Geburtstag ;; alma & d:2026-05-21"},
  ["2 detail/new a>b", "3 detail/new a>d"], ["Was schenke ich meiner Nichte und wann hat sie Geburtstag? ;; mikroskop|microscope & d:2026-05-21"])
C(c, "en", ["t 2026-01-12 :: Rent is 950 a month.", "t 2026-01-30 :: Internet costs me 40 a month.", "t 2026-02-14 :: electricity is 60 a month"],
  {"a": "The rent is 950 a month ;; rent|miete & 950", "b": "The internet costs 40 a month ;; internet & 40", "d": "Electricity costs 60 a month ;; electric|strom|power & 60"},
  ["2 new >b", "3 new >d"], ["How much are rent, internet and electricity together per month? ;; 1050"])
C(c, "de", ["v 2026-03-01 :: Unser Projekt heißt intern Kranich.", "v 2026-03-22 :: Die Projektleitung bei Kranich macht Solveig.", "v 2026-04-11 :: Solveig ist bis Ende Mai in Elternzeit, Vertretung ist Ramon."],
  {"a": "Das Projekt heißt intern Kranich ;; projekt|project & kranich", "b": "Solveig leitet das Projekt Kranich ;; solveig & leit|lead|manag|*leitung", "d": "Ramon vertritt Solveig bis Ende Mai ;; ramon"},
  ["2 new/detail a>b", "3 new/detail b>d"], ["An wen wende ich mich im April wegen Kranich? ;; ramon"])
C(c, "en", ["v 2026-02-01 :: Kofi is my climbing partner.", "v 2026-03-01 :: Kofi's wife is called Esi.", "t 2026-06-14 :: Esi is a vet, she has a practice on Dock Street"],
  {"a": "Kofi is the user's climbing partner ;; kofi & climb|kletter", "b": "Kofi's wife is Esi ;; kofi & esi", "d": "Esi is a vet ;; esi & vet|tieraerzt"},
  ["2 new/detail a>b", "3 new/detail b>d"], ["What does my climbing partner's wife do? ;; vet|tieraerzt"])
C(c, "de", ["n 2026-01-20 :: Gelesen: Der Leuchtturm von Ovid Brandt, fand ich super.", "n 2026-02-20 :: Gelesen: Salzwege von Ovid Brandt, noch besser.", "n 2026-03-20 :: Gelesen: Kaltes Licht von Mina Torv, abgebrochen."],
  {"a": "Der Nutzer fand Der Leuchtturm von Ovid Brandt super ;; leuchtturm", "b": "Der Nutzer fand Salzwege von Ovid Brandt noch besser ;; salzwege", "d": "Der Nutzer hat Kaltes Licht von Mina Torv abgebrochen ;; kaltes licht"},
  ["2 new >b", "3 new >d"], ["Welchen Autor mag ich? ;; brandt"])
C(c, "en", ["v 2026-04-01 :: My knee has been hurting since the ski trip.", "v 2026-04-20 :: Physio said to do the band exercises daily.", "v 2026-05-10 :: Knee's better, physio cut it to three times a week."],
  {"a": "The user's knee hurts since the ski trip ;; knee|knie & ski", "b": "The physio told the user to do band exercises daily ;; exercis|uebung & daily|every day|taeglich", "d": "The physio cut the band exercises to three times a week ;; 3 & week|woche"},
  ["2 new/detail a>b", "3 replace b>d", "3 replace/detail a>d"], ["How often should I do the knee exercises now? ;; 3"])
C(c, "de", ["t 2026-01-07 :: Der Verein trifft sich im Gasthaus Zum Anker.", "t 2026-02-07 :: vereinstreffen ist immer am letzten freitag im monat", "t 2026-03-07 :: ich bring zum vereinstreffen immer den beamer mit"],
  {"a": "Der Verein trifft sich im Gasthaus Zum Anker ;; anker", "b": "Das Vereinstreffen ist am letzten Freitag im Monat ;; freitag|friday", "d": "Der Nutzer bringt zum Vereinstreffen den Beamer mit ;; beamer|projector"},
  ["2 new/detail a>b", "3 new/detail a>d"], ["Wo und an welchem Tag ist Vereinstreffen, und was muss ich mitbringen? ;; anker & freitag|friday & beamer|projector"])
C(c, "en", ["t 2026-05-05 :: I owe Bastian 120 euros.", "t 2026-05-19 :: paid Bastian back 50 today"],
  {"a": "The user owes Bastian 120 euros ;; bastian & 120", "b": "The user paid Bastian back 50 euros ;; bastian & 50|70"},
  ["2 replace/detail/new a>b"], ["How much do I still owe Bastian? ;; 70"])
C(c, "de", ["v 2026-02-11 :: Meine Eltern wohnen in Flensburg.", "v 2026-03-19 :: Ostern sind wir bei meinen Eltern.", "v 2026-03-25 :: Zu Ostern nehmen wir das Auto, nicht die Bahn."],
  {"a": "Die Eltern des Nutzers wohnen in Flensburg ;; eltern|parents & flensburg", "b": "Ostern ist der Nutzer bei den Eltern ;; ostern|easter & eltern|parents", "d": "Zu Ostern fährt der Nutzer mit dem Auto ;; ostern|easter & auto|car"},
  ["2 new >b", "3 new/detail b>d"], ["In welche Stadt fahren wir an Ostern und womit? ;; flensburg & auto|car"])
C(c, "mixed", ["v 2026-01-09 :: Der Schlüssel fürs Ferienhaus liegt bei Frau Jensen.", "t 2026-06-12 :: Mrs Jensen's phone number is 0461 555 0182."],
  {"a": "Der Schlüssel fürs Ferienhaus liegt bei Frau Jensen ;; schluessel|key & jensen", "b": "Mrs Jensen's phone number is 0461 555 0182 ;; 0182"},
  ["2 new/detail a>b"], ["Which number do I call to get the holiday home key? ;; 0182"])

# --- abstention: nothing in the memory answers the question. ------------------
c = "abstention"
C(c, "de", ["v 2026-01-10 :: Mein Bruder Timo ist Elektriker."], {"a": "Der Bruder Timo ist Elektriker ;; timo & elektriker|electrician"}, [],
  ["Wann hat Timo Geburtstag? ;; ?"])
C(c, "en", ["t 2026-01-10 :: I booked a table at Luca's for Saturday."], {"a": "The user booked a table at Luca's for Saturday ;; luca"}, [],
  ["What is the phone number of Luca's? ;; ?"])
C(c, "de", ["n 2026-02-10 :: Neue Kaffeemaschine gekauft, Modell Brisa 2."], {"a": "Der Nutzer hat eine Kaffeemaschine Brisa 2 ;; brisa"}, [],
  ["Was hat die Kaffeemaschine gekostet? ;; ?"])
C(c, "en", ["v 2026-03-10 :: My colleague Ingrid is on parental leave."], {"a": "The colleague Ingrid is on parental leave ;; ingrid"}, [],
  ["What is the name of Ingrid's baby? ;; ?", "Who is on parental leave? ;; ingrid"])
C(c, "de", ["v 2026-04-10 :: Ich war heute beim Orthopäden wegen der Schulter."], {"a": "Der Nutzer war wegen der Schulter beim Orthopäden ;; schulter|shoulder"}, [],
  ["Welche Blutgruppe hab ich? ;; ?"])
C(c, "en", ["t 2026-05-10 :: we're thinking about getting a dog, not decided"], {"a": "The user thinks about getting a dog ;; dog|hund"}, [],
  ["What breed is my dog? ;; ?"])
C(c, "de", ["v 2026-06-10 :: Meine Freundin Swantje arbeitet jetzt in Zürich."], {"a": "Swantje arbeitet in Zürich ;; swantje & zuerich|zurich"}, [],
  ["Bei welcher Firma arbeitet Swantje? ;; ?"])
C(c, "en", ["n 2026-07-10 :: Bike insurance is with Pedalsure."], {"a": "The bike insurance is with Pedalsure ;; pedalsure"}, [],
  ["What is the policy number of my bike insurance? ;; ?", "Who insures my bike? ;; pedalsure"])
C(c, "de", ["v 2026-08-10 :: Ich mag kein Lakritz."], {"a": "Der Nutzer mag kein Lakritz ;; lakritz|liquorice|licorice"}, [],
  ["Was ist mein Lieblingsessen? ;; ?"])
C(c, "mixed", ["v 2026-09-10 :: Wir waren in Porto, war super."], {"a": "Der Nutzer war in Porto ;; porto"}, [],
  ["Which hotel did we stay at in Porto? ;; ?"])

# --- exact_recall: numbers, codes and words, exactly. --------------------------
c = "exact_recall"
C(c, "de", ["n 2026-01-10 :: Kundennummer bei Voltara: VT-4471-09."], {"a": "Die Kundennummer bei Voltara ist VT-4471-09 ;; 4471"}, [],
  ["Wie lautet meine Kundennummer bei Voltara? ;; vt-4471-09"])
C(c, "en", ["t 2026-01-20 :: My shoe size is 43.5, always half a size up."], {"a": "The user's shoe size is 43.5 ;; 43.5"}, [], ["What's my shoe size? ;; 43.5"])
C(c, "de", ["n 2026-02-20 :: Zählerstand Wasser: 1.284,7 am 20. Februar."], {"a": "Der Wasserzähler stand am 20. Februar bei 1284,7 ;; 1284.7"}, [], ["@past Wie war der Zählerstand vom Wasser im Februar? ;; 1284.7"])
C(c, "en", ["v 2026-03-20 :: The paint for the hallway is called Quiet Moss, number 6021."], {"a": "The hallway paint is Quiet Moss, number 6021 ;; quiet moss|6021"}, [], ["What's the exact paint for the hallway? ;; quiet moss & 6021"])
C(c, "de", ["v 2026-04-20 :: Mein Opa hat immer gesagt: Wer zu früh lacht, hat den Witz nicht verstanden. Das will ich mir merken."], {"a": "Der Opa sagte immer: Wer zu früh lacht, hat den Witz nicht verstanden ;; lacht|laugh & witz|joke"}, [], ["@past Was hat mein Opa immer gesagt? ;; wer zu frueh lacht hat den witz nicht verstanden"])
C(c, "en", ["n 2026-05-20 :: Door code of the studio: 7 3 0 9, then hash."], {"a": "The studio door code is 7309 and then hash ;; 7309|7 3 0 9"}, [], ["What is the door code of the studio? ;; 7309|7 3 0 9"],
  note="A code that the user wants to keep. The scrubber takes out passwords and keys; a drop here must be a decision, not an accident.")
C(c, "de", ["n 2026-06-20 :: Die Schrauben fürs Regal sind M6 mal 45, acht Stück."], {"a": "Für das Regal braucht man acht Schrauben M6 x 45 ;; m6 & 45"}, [], ["Welche Schrauben brauche ich fürs Regal? ;; m6 & 45"])
C(c, "en", ["i 2026-03-01 :: User: Can you suggest a name for my bakery newsletter?\nAssistant: How about Crumb Report?\nUser: Yes! I'll take Crumb Report, that's the name."],
  {"a": "The user's bakery newsletter is called Crumb Report ;; crumb report"}, [], ["What did I name my bakery newsletter? ;; crumb report"])
C(c, "de", ["n 2026-07-20 :: Rezept Hefezopf: 500 g Mehl, 70 g Zucker, 21 g Hefe, 35 Minuten bei 180 Grad."], {"a": "Der Hefezopf braucht 35 Minuten bei 180 Grad ;; 35 & 180", "b": "Der Hefezopf braucht 70 g Zucker ;; 70 & zucker|sugar"}, [],
  ["Wie viel Zucker kommt in meinen Hefezopf? ;; 70", "Wie lange und wie heiß backe ich den Hefezopf? ;; 35 & 180"])
C(c, "mixed", ["t 2026-08-20 :: Die Bestellung bei Holzwerk Tann hat die Nummer 88-1203, delivery in week 38."], {"a": "Die Bestellung bei Holzwerk Tann hat die Nummer 88-1203 ;; 1203", "b": "Die Lieferung kommt in Woche 38 ;; 38"}, [],
  ["Which week is the delivery from Holzwerk Tann? ;; 38", "Bestellnummer bei Holzwerk Tann? ;; 88-1203"])

# --- standing_instruction: how the assistant must work from now on. -----------
c = "standing_instruction"
C(c, "de", ["v 2026-01-10 :: Ab jetzt bitte immer du sagen in Mails an meine Kollegen, nie Sie."], {"a": "In Mails an Kollegen immer du statt Sie ;; kolleg|colleague & =du|*duz|informal"}, [],
  ["Schreib ich meinen Kollegen mit du oder Sie? ;; =du|*duz|informal"])
C(c, "en", ["t 2026-01-11 :: From now on give me temperatures in Celsius, never Fahrenheit."], {"a": "Give temperatures in Celsius, never Fahrenheit ;; celsius"}, [], ["Which unit do I want for temperatures? ;; celsius"])
C(c, "de", ["v 2026-02-11 :: Merk dir, keine Termine vor zehn Uhr vorschlagen.", "v 2026-06-11 :: Neue Regel, Termine gehen ab neun Uhr, die zehn gilt nicht mehr."],
  {"a": "Keine Termine vor 10 Uhr vorschlagen ;; termin|appointment|meeting & 10", "b": "Termine sind ab 9 Uhr möglich ;; termin|appointment|meeting & 9"},
  ["2 replace a>b"], ["Ab wie viel Uhr darfst du mir Termine vorschlagen? ;; 9"])
C(c, "en", ["v 2026-03-11 :: Whenever you write for me in English, use British spelling please."], {"a": "Use British spelling in English texts ;; british|uk spelling"}, [], ["Which English spelling should you use for my texts? ;; british|uk"])
C(c, "de", ["t 2026-04-11 :: wenn du einkaufslisten machst, sortier sie immer nach abteilung"], {"a": "Einkaufslisten immer nach Abteilung sortieren ;; einkauf|shopping & abteilung|department|section|aisle"}, [],
  ["Wie soll eine Einkaufsliste für mich sortiert sein? ;; abteilung|department|section|aisle"])
C(c, "en", ["t 2026-05-11 :: Never share my address with anyone, not even delivery services, ask me first.", "t 2026-07-11 :: remember, ask me before you give out my address"],
  {"a": "Ask the user before the address is given to anyone ;; address|adresse & ask|first|never|without|permission|frag"}, ["2 same a"], ["May you give my address to a courier? ;; ask|first|permission|frag|erst"])
C(c, "de", ["v 2026-06-12 :: Sprachnachrichten von mir bitte immer nur zusammenfassen, drei Sätze höchstens."], {"a": "Sprachnachrichten in höchstens drei Sätzen zusammenfassen ;; 3 & satz|saetz|sentence"}, [], ["Wie lang darf die Zusammenfassung einer Sprachnachricht sein? ;; 3"])
C(c, "en", ["t 2026-02-12 :: Sign my work emails with 'Best, R. Calloway'.", "t 2026-08-12 :: change the sign-off on work emails to 'Kind regards, Robin Calloway'"],
  {"a": "Sign work emails with 'Best, R. Calloway' ;; best r calloway", "b": "Sign work emails with 'Kind regards, Robin Calloway' ;; kind regards robin calloway"},
  ["2 replace a>b"], ["How do you sign my work emails? ;; kind regards robin calloway"])
C(c, "de", ["v 2026-03-13 :: Bei Rezepten immer für vier Personen rechnen.", "v 2026-04-13 :: Heute mal für sechs, es kommt Besuch. Ausnahme."],
  {"a": "Rezepte immer für vier Personen rechnen ;; rezept|recipe & 4"}, [], ["Für wie viele Personen rechnest du Rezepte normalerweise? ;; 4"],
  forbid=["rezept|recipe & immer|always|normal & 6 ! 4"], note="One exception does not change the rule.")
C(c, "mixed", ["v 2026-05-13 :: Antworte mir auf Deutsch, auch wenn ich Englisch schreibe.", "t 2026-05-14 :: hey, can you check the weather for me? and yes, keep answering in German"],
  {"a": "Immer auf Deutsch antworten, auch wenn der Nutzer Englisch schreibt ;; deutsch|german"}, ["2 same a << keep answering in German"], ["In which language should you answer me? ;; german|deutsch"])

# --- same_name: two people (or things) with one name must stay apart. ----------
c = "same_name"
C(c, "de", ["v 2026-01-10 :: Mein Kollege Jonas ist Vater geworden.", "v 2026-02-10 :: Mein Cousin Jonas studiert in Graz."],
  {"a": "Der Kollege Jonas ist Vater geworden ;; jonas & kolleg|colleague & vater|father|kind|child|baby", "b": "Der Cousin Jonas studiert in Graz ;; jonas & graz"},
  ["2 new >b"], ["Welcher Jonas studiert in Graz? ;; cousin", "Welcher Jonas ist Vater geworden? ;; kolleg|colleague"])
C(c, "en", ["t 2026-01-12 :: Sarah from work lives in Brighton.", "t 2026-02-12 :: My aunt Sarah moved to Cardiff."],
  {"a": "Sarah from work lives in Brighton ;; sarah & brighton", "b": "The user's aunt Sarah lives in Cardiff ;; sarah & cardiff"},
  ["2 new >b"], ["Where does Sarah from work live? ;; ~ In Brighton.", "Where does my aunt Sarah live? ;; ~ In Cardiff."])
C(c, "de", ["v 2026-03-10 :: Der Nachbar Murat hat einen Schrebergarten.", "v 2026-03-12 :: Mein Trainer, auch ein Murat, hat sich den Fuß gebrochen.", "v 2026-04-12 :: Murat, also der Trainer, ist wieder fit."],
  {"a": "Der Nachbar Murat hat einen Schrebergarten ;; murat & *garten|garden|allotment", "b": "Der Trainer Murat hat sich den Fuß gebrochen ;; murat & gebrochen|broke|broken|bruch", "d": "Der Trainer Murat ist wieder fit ;; murat & fit|gesund|recovered"},
  ["2 new >b", "3 replace b>d"], ["Welcher Murat hatte den gebrochenen Fuß? ;; trainer|coach"])
C(c, "en", ["v 2026-04-10 :: My son Leo turns ten in July.", "v 2026-04-15 :: Leo, the dog of my sister, ate a whole cake."],
  {"a": "The user's son Leo turns ten in July ;; leo & july|juli", "b": "The sister's dog Leo ate a whole cake ;; leo & cake|kuchen"},
  ["2 new >b"], ["Who ate the cake? ;; dog|hund", "How old will my son Leo be? ;; 10"])
C(c, "de", ["n 2026-05-10 :: Anna Berger (Steuerbüro): Tel. 555-0134.", "n 2026-05-11 :: Anna Bergmann (Yoga): Tel. 555-0177."],
  {"a": "Anna Berger vom Steuerbüro hat die Nummer 555-0134 ;; 0134", "b": "Anna Bergmann vom Yoga hat die Nummer 555-0177 ;; 0177"},
  ["2 new >b"], ["Welche Nummer hat die Anna vom Yoga? ;; 0177 ! 0134"])
C(c, "en", ["t 2026-06-10 :: Mike (the plumber) charges 60 an hour.", "t 2026-06-20 :: my mate Mike is getting married in Malta", "t 2026-08-20 :: Mike the plumber charges 70 an hour now"],
  {"a": "Mike the plumber charges 60 an hour ;; mike & 60", "b": "The friend Mike gets married in Malta ;; mike & malta", "d": "Mike the plumber charges 70 an hour ;; mike & 70"},
  ["2 new >b", "3 replace a>d"], ["What does Mike the plumber charge per hour? ;; 70 ! 60", "Which Mike is getting married? ;; mate|friend|freund|malta"])
C(c, "de", ["v 2026-07-10 :: Oma Hilde, also Mamas Mutter, wird neunzig.", "v 2026-07-12 :: Oma Hilde väterlicherseits, ja die heißen beide so, zieht ins Heim."],
  {"a": "Oma Hilde, die Mutter der Mutter, wird 90 ;; hilde & 90|neunzig|ninety", "b": "Oma Hilde väterlicherseits zieht ins Heim ;; hilde & heim|care home|nursing"},
  ["2 new >b"], ["Welche Oma Hilde zieht ins Heim? ;; vaeter|vater|papa|paternal|father"])
C(c, "en", ["n 2026-08-10 :: Paris trip: we go to Paris, Texas, in October, visiting Joan.", "v 2026-08-20 :: And in spring we want to see Paris in France, the Louvre and all that."],
  {"a": "The trip in October goes to Paris, Texas ;; paris & texas", "b": "In spring the user wants to visit Paris in France ;; paris & france|frankreich|louvre"},
  ["2 new >b"], ["Which Paris are we visiting in October? ;; texas"])
C(c, "de", ["t 2026-09-10 :: Chef Thomas Reiter ist diese Woche krank.", "t 2026-09-11 :: thomas, mein schwager, hat am 3. november geburtstag"],
  {"a": "Der Chef Thomas Reiter ist krank ;; thomas & krank|sick|ill", "b": "Der Schwager Thomas hat am 3. November Geburtstag ;; thomas & d:2026-11-03"},
  ["2 new >b"], ["Wann hat mein Schwager Thomas Geburtstag? ;; d:2026-11-03", "Wann hat mein Chef Thomas Geburtstag? ;; ?"])
C(c, "mixed", ["v 2026-10-10 :: Emma aus der Kita ist die beste Freundin von meiner Tochter.", "t 2026-10-15 :: Emma from the book club moved to Ghent.", "t 2026-10-20 :: Emma from book club is back, she lives in Aachen again"],
  {"a": "Emma aus der Kita ist die beste Freundin der Tochter ;; emma & kita|daughter|tochter", "b": "Emma from the book club lives in Ghent ;; emma & ghent|gent", "d": "Emma from the book club lives in Aachen ;; emma & aachen"},
  ["2 new >b", "3 replace b>d"], ["Where does Emma from the book club live? ;; aachen"])

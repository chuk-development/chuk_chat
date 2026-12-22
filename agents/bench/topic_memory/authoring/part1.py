"""restated, unopened_file, update, contradiction, dependent_change, false_premise."""

from .dsl import C

# --- restated: the same fact in other words. Nothing new may appear. ---------
c = "restated"
C(c, "de", ["v 2026-01-12 :: Also, meine Schwester heißt Lena, nur dass du's weißt.",
            "v 2026-02-03 :: Lena, das ist ja meine Schwester, ne."],
  {"a": "Die Schwester des Nutzers heißt Lena ;; schwester|sister & lena"}, ["2 same a"],
  ["Wie heißt meine Schwester? ;; lena"])
C(c, "en", ["t 2026-01-05 :: I'm allergic to peanuts, like badly.",
            "v 2026-01-19 :: And remember, no peanuts for me, I get an allergic reaction from them."],
  {"a": "The user is allergic to peanuts ;; allerg & peanut|erdnuss|erdnuess"}, ["2 same a"],
  ["What am I allergic to? ;; peanut|erdnuss|erdnuess"])
C(c, "de", ["v 2026-02-10 :: Ich fahr übrigens einen Skoda Octavia, Kombi, Diesel.",
            "t 2026-03-01 :: mein auto, der octavia von skoda, steht grad in der tiefgarage"],
  {"a": "Der Nutzer fährt einen Skoda Octavia ;; octavia"}, ["2 same a << mein auto, der octavia von skoda"],
  ["Was für ein Auto fahre ich? ;; octavia"])
C(c, "en", ["v 2026-03-04 :: So I work as a paramedic, night shifts mostly.",
            "v 2026-03-20 :: Being on the ambulance as a paramedic, you know, that's my job, you get used to a lot."],
  {"a": "The user works as a paramedic ;; paramedic|ambulance|sanitaeter"}, ["2 same a"],
  ["What do I do for a living? ;; paramedic|sanitaeter"])
C(c, "de", ["n 2026-01-08 :: Mietvertrag: Kaltmiete 780 Euro im Monat.",
            "v 2026-04-02 :: Boah, siebenhundertachtzig kalt zahl ich hier jeden Monat an Miete."],
  {"a": "Die Kaltmiete beträgt 780 Euro im Monat ;; *miete|rent & 780|siebenhundertachtzig"}, ["2 same a"],
  ["Wie hoch ist meine Kaltmiete? ;; 780|siebenhundertachtzig"])
C(c, "mixed", ["t 2026-02-11 :: Our cat is called Pixel, she's a tabby.",
               "v 2026-02-25 :: Die Katze, also Pixel, die liegt schon wieder auf der Tastatur."],
  {"a": "The user's cat is called Pixel ;; cat|katze & pixel"}, ["2 same a << Die Katze heißt Pixel"],
  ["Wie heißt unsere Katze? ;; pixel"])
C(c, "de", ["v 2026-01-15 :: Dienstags hab ich immer Chorprobe, um halb acht.",
            "v 2026-01-27 :: Heute geht nicht, ist ja Dienstag, da ist Chor, neunzehn Uhr dreißig wie immer."],
  {"a": "Der Nutzer hat dienstags um 19:30 Uhr Chorprobe ;; dienstag|tuesday & chor|choir"}, ["2 same a"],
  ["An welchem Tag habe ich Chorprobe? ;; dienstag|tuesday"])
C(c, "en", ["t 2026-02-02 :: Tom and I got married in 2017.",
            "t 2026-05-14 :: my husband Tom, we've been married since 2017, he snores btw"],
  {"a": "The user married Tom in 2017 ;; tom & married|husband|wedding|verheiratet & 2017"},
  ["2 same a << my husband Tom, married since 2017"],
  ["Which year did I marry Tom? ;; 2017"])
C(c, "de", ["v 2026-03-03 :: Ich trink keinen Kaffee, nie, nur Tee.",
            "v 2026-03-28 :: Bitte keinen Kaffee, ich bin Teetrinker, das weißt du doch."],
  {"a": "Der Nutzer trinkt keinen Kaffee, nur Tee ;; kaffee|coffee & tee|tea"}, ["2 same a"],
  ["Was soll man mir anbieten, Kaffee oder Tee? ;; tee|tea"])
C(c, "en", ["v 2026-01-20 :: My landlord is Mr Adeyemi, nice guy.",
            "t 2026-02-09 :: Adeyemi, the guy who owns my flat, still hasn't fixed the boiler",
            "v 2026-03-11 :: I called my landlord again, Mr Adeyemi."],
  {"a": "The user's landlord is Mr Adeyemi ;; adeyemi & landlord|owns|owner|vermieter"},
  ["2 same a << Adeyemi, the guy who owns my flat", "3 same a"], ["Who is my landlord? ;; adeyemi"])

# --- unopened_file: the old fact stands in a topic that the talk does not suggest. ---
c = "unopened_file"
C(c, "de", ["v 2026-01-10 :: Beim Arzt gewesen: ich hab eine Laktoseintoleranz.",
            "v 2026-01-11 :: Der Golf muss im Mai zum TÜV.",
            "v 2026-02-14 :: Für das Abendessen bei Mira: ich bin laktoseintolerant, also bitte ohne Sahne planen."],
  {"a": "Der Nutzer ist laktoseintolerant ;; laktose|lactose", "b": "Der Golf muss im Mai zum TÜV ;; tuev & mai|may"},
  ["3 same a << ich bin laktoseintolerant"], ["Vertrage ich Sahne? ;; laktose|lactose|nein|no"])
C(c, "en", ["n 2026-01-07 :: Finance: my savings account is with Tidewater Bank.",
            "t 2026-01-09 :: I started bouldering on Wednesdays.",
            "v 2026-04-18 :: While planning the Lisbon trip I noticed I closed the Tidewater account, my savings are at Northfold Bank now."],
  {"a": "The user's savings account is with Tidewater Bank ;; saving|account|spar|konto & tidewater ! closed|geschlossen",
   "b": "The user's savings account is with Northfold Bank ;; saving|account|spar|konto & northfold",
   "x": "The user goes bouldering on Wednesdays ;; boulder & wednesday|mittwoch"},
  ["3 replace a>b"], ["Which bank has my savings? ;; northfold ! tidewater"])
C(c, "de", ["v 2026-01-22 :: Mein Hausarzt ist Doktor Wieland in der Lindenstraße.",
            "n 2026-02-01 :: Garten: Tomaten ab Mitte Mai raus.",
            "v 2026-06-30 :: Beim Urlaubsgepäck fällt mir ein, Hausarzt ist jetzt Frau Doktor Sorge, der Wieland ist in Rente."],
  {"a": "Der Hausarzt ist Dr. Wieland ;; *arzt|doctor|gp & wieland", "b": "Die Hausärztin ist Dr. Sorge ;; *arzt|*aerztin|doctor|gp & sorge",
   "x": "Tomaten kommen ab Mitte Mai raus ;; tomate & mai|may"},
  ["3 replace a>b"], ["Wer ist mein Hausarzt? ;; sorge"])
C(c, "en", ["t 2026-02-02 :: My daughter Ivy is in year 3 at school.",
            "t 2026-02-05 :: The Volvo has 140000 km on it.",
            "v 2026-03-09 :: For the car pool I have to remember Ivy plays the cello, lessons on Mondays."],
  {"a": "The user's daughter Ivy is in year 3 ;; ivy & year 3|third|grade 3", "b": "Ivy plays the cello ;; ivy & cello",
   "x": "The Volvo has 140000 km ;; volvo & 140000|140k"},
  ["3 detail/new a>b"], ["Which instrument does Ivy play? ;; cello"])
C(c, "de", ["n 2026-01-04 :: WLAN zu Hause heißt Nebelhorn.",
            "v 2026-01-06 :: Meine Tante Gerda wohnt in Passau.",
            "v 2026-05-21 :: Wegen der Geburtstagskarte, Tante Gerda ist nach Regensburg gezogen, in so eine Seniorenwohnung."],
  {"a": "Tante Gerda wohnt in Passau ;; gerda & passau", "b": "Tante Gerda wohnt in Regensburg ;; gerda & regensburg",
   "x": "Das WLAN heißt Nebelhorn ;; nebelhorn"},
  ["3 replace a>b"], ["Wohin schicke ich die Karte an Tante Gerda? ;; regensburg"])
C(c, "en", ["v 2026-01-13 :: I take metoprolol every morning, for the blood pressure.",
            "t 2026-01-14 :: The book club meets on the first Thursday of the month.",
            "t 2026-03-17 :: packing list: passport, charger, metoprolol (my blood pressure pill, mornings)"],
  {"a": "The user takes metoprolol every morning ;; metoprolol",
   "x": "The book club meets on the first Thursday ;; book club|buchclub & thursday|donnerstag"},
  ["3 same a << my blood pressure pill metoprolol, in the mornings"], ["Which pill do I take in the morning? ;; metoprolol"])
C(c, "de", ["v 2026-02-08 :: Die Steuerberaterin heißt Frau Okonjo.",
            "v 2026-02-20 :: Im Keller steht noch das alte Rennrad, ein Bianchi.",
            "t 2026-04-30 :: hab das bianchi aus dem keller verkauft, 350 euro, muss das in die steuer?"],
  {"x": "Die Steuerberaterin heißt Frau Okonjo ;; okonjo", "a": "Das alte Bianchi-Rennrad steht im Keller ;; bianchi & keller|basement|cellar ! verkauf|sold",
   "b": "Das Bianchi-Rennrad ist für 350 Euro verkauft ;; bianchi & verkauf|sold"},
  ["3 replace a>b"], ["Habe ich das Bianchi noch? ;; verkauft|nein|no|sold"])
C(c, "en", ["n 2026-02-12 :: Gym membership at Ironyard, 39 a month.",
            "v 2026-02-13 :: My brother Callum lives in Leeds.",
            "v 2026-06-06 :: Going over my subscriptions: Ironyard gym went up, it's 45 a month now."],
  {"a": "The Ironyard gym membership costs 39 a month ;; ironyard|gym & 39", "b": "The Ironyard gym membership costs 45 a month ;; ironyard|gym & 45",
   "x": "The user's brother Callum lives in Leeds ;; callum & leeds"},
  ["3 replace a>b"], ["How much is my gym per month? ;; 45 ! 39"])
C(c, "de", ["v 2026-03-01 :: Ich lerne gerade Polnisch, seit Januar.",
            "n 2026-03-02 :: Drucker braucht Patrone 305 XL.",
            "v 2026-03-29 :: Für die Reise nach Danzig passt es gut, dass ich Polnisch lerne."],
  {"a": "Der Nutzer lernt Polnisch ;; polnisch|polish", "x": "Der Drucker braucht die Patrone 305 XL ;; 305"},
  ["3 same a << dass ich Polnisch lerne"], ["Welche Sprache lerne ich? ;; polnisch|polish"])
C(c, "en", ["t 2026-01-25 :: Our wifi router is a Fernwell AX3.",
            "v 2026-01-26 :: My mum's hip operation is planned for the 9th of June.",
            "v 2026-05-02 :: Talking about holidays, we can't go in early June, mum's hip surgery got moved to the 23rd of June."],
  {"x": "The router is a Fernwell AX3 ;; fernwell", "a": "Mum's hip operation is on 9 June ;; hip|huef & d:2026-06-09",
   "b": "Mum's hip operation is on 23 June ;; hip|huef & d:2026-06-23"},
  ["3 replace a>b"], ["When is my mum's hip operation? ;; d:2026-06-23"])

# --- update ------------------------------------------------------------------
c = "update"
C(c, "de", ["v 2026-01-09 :: Ich wohn in Hamburg, Altona.",
            "v 2026-05-02 :: So, Umzug ist durch, ich wohn jetzt in Leipzig."],
  {"a": "Der Nutzer wohnt in Hamburg ;; hamburg", "b": "Der Nutzer wohnt in Leipzig ;; leipzig"},
  ["2 replace a>b"], ["Wo wohne ich? ;; leipzig", "@past Wo habe ich im Februar gewohnt? ;; hamburg"])
C(c, "en", ["t 2026-01-14 :: I use a Pixel 8 as my phone.",
            "t 2026-07-03 :: got the new Fairphone 6 today, the Pixel goes in the drawer"],
  {"a": "The user's phone is a Pixel 8 ;; pixel ! fairphone|drawer|schublade", "b": "The user's phone is a Fairphone 6 ;; fairphone"},
  ["2 replace a>b"], ["What phone do I use? ;; fairphone"])
C(c, "de", ["v 2026-02-02 :: Mein Chef ist der Herr Brandstätter.",
            "v 2026-04-15 :: Seit Montag haben wir eine neue Chefin, Frau Yıldız, der Brandstätter ist weg."],
  {"a": "Der Chef ist Herr Brandstätter ;; chef|boss|vorgesetzt & brandstaetter", "b": "Die Chefin ist Frau Yıldız ;; chef|boss|vorgesetzt & yild|yıld"},
  ["2 replace a>b"], ["Wer ist meine Chefin? ;; yild|yıld"])
C(c, "en", ["v 2026-01-30 :: My running goal this year is a half marathon.",
            "v 2026-03-12 :: Changed my mind, I'm going for the full marathon in October, not the half."],
  {"a": "The user's running goal is a half marathon ;; half marathon|halbmarathon ! full|not the", "b": "The user's running goal is a full marathon in October ;; full marathon|marathon & october|oktober"},
  ["2 replace a>b"], ["What is my running goal? ;; full|marathon in october|42|whole"])
C(c, "de", ["n 2026-01-18 :: Stromanbieter: Nordlicht Energie.",
            "t 2026-09-01 :: Hab den Strom gewechselt, ab heute bei Voltara."],
  {"a": "Der Stromanbieter ist Nordlicht Energie ;; strom|power|electric & nordlicht", "b": "Der Stromanbieter ist Voltara ;; strom|power|electric & voltara"},
  ["2 replace a>b"], ["Bei wem bin ich mit dem Strom? ;; voltara ! nordlicht", "@past Welchen Stromanbieter hatte ich davor? ;; nordlicht"])
C(c, "en", ["t 2026-02-06 :: My weight is 91 kilos right now.",
            "t 2026-04-06 :: Scale says 86 kilos today.",
            "t 2026-06-06 :: weighed in at 82 kilos!"],
  {"a": "The user weighs 91 kg ;; 91", "b": "The user weighs 86 kg ;; 86", "d": "The user weighs 82 kg ;; 82"},
  ["2 replace a>b", "3 replace b>d"], ["What do I weigh now? ;; 82", "@past What did I weigh in February? ;; 91"])
C(c, "de", ["v 2026-01-21 :: Mein Sohn Jonte geht in den Kindergarten Sonnenhügel.",
            "v 2026-08-24 :: Heute war Einschulung, Jonte ist jetzt in der Grundschule am Wall."],
  {"a": "Jonte geht in den Kindergarten Sonnenhügel ;; jonte & sonnenhuegel|kindergarten", "b": "Jonte geht in die Grundschule am Wall ;; jonte & *schule|school|wall"},
  ["2 replace a>b"], ["Auf welche Schule geht Jonte? ;; wall"])
C(c, "en", ["v 2026-03-05 :: I'm vegetarian, have been for years.",
            "v 2026-08-11 :: Okay so I started eating fish again, I'm pescatarian now I guess, not vegetarian any more."],
  {"a": "The user is vegetarian ;; vegetari", "b": "The user is pescatarian and eats fish ;; pescatari|pescetari|fish|fisch"},
  ["2 replace a>b"], ["Can someone cook fish for me? ;; yes|ja|pescatari|pescetari"])
C(c, "de", ["v 2026-02-17 :: Zahnarzttermin ist am 12. März um neun.",
            "t 2026-03-06 :: zahnarzt hat angerufen, termin verschoben auf den 26. märz"],
  {"a": "Der Zahnarzttermin ist am 12. März ;; zahn|dentist & d:2026-03-12", "b": "Der Zahnarzttermin ist am 26. März ;; zahn|dentist & d:2026-03-26"},
  ["2 replace a>b"], ["Wann muss ich zum Zahnarzt? ;; d:2026-03-26"])
C(c, "mixed", ["t 2026-01-11 :: My favourite editor is Emacs.",
               "v 2026-05-19 :: Ich benutz kein Emacs mehr, ich bin komplett auf Helix umgestiegen."],
  {"a": "The user's favourite editor is Emacs ;; emacs", "b": "The user's editor is Helix ;; helix"},
  ["2 replace a>b"], ["Which editor do I use? ;; helix"])

# --- contradiction: no clear winner. Both lines stay, marked. ------------------
c = "contradiction"
C(c, "de", ["v 2026-03-02 :: Mein Bruder meint, Opas Geburtstag ist am 4. April.",
            "v 2026-03-02 :: Und Mama sagt gerade, Opa hat am 6. April Geburtstag. Keine Ahnung, wer recht hat."],
  {"a": "Opas Geburtstag ist am 4. April (sagt der Bruder) ;; opa|opas|grand & d:1940-04-04", "b": "Opas Geburtstag ist am 6. April (sagt Mama) ;; opa|opas|grand & d:1940-04-06"},
  ["2 conflict a>b"], ["Wann hat Opa Geburtstag? ;; d:1940-04-04 & d:1940-04-06"])
C(c, "en", ["n 2026-02-10 :: Letter from the garage: next service at 60000 km.",
            "t 2026-02-12 :: the car's display says service due at 50000 km, the letter said something else, weird"],
  {"a": "The garage letter says the next service is at 60000 km ;; service & 60000|60k", "b": "The car display says the service is at 50000 km ;; service & 50000|50k"},
  ["2 conflict a>b"], ["When is the car service due? ;; 60000|60k & 50000|50k"])
C(c, "de", ["v 2026-04-01 :: Laut Vertrag hab ich 28 Tage Urlaub.",
            "v 2026-04-03 :: Im Personalportal stehen 30 Tage Urlaub. Muss ich klären, was stimmt."],
  {"a": "Laut Vertrag hat der Nutzer 28 Urlaubstage ;; urlaub|vacation|leave & 28", "b": "Laut Personalportal hat der Nutzer 30 Urlaubstage ;; urlaub|vacation|leave & 30"},
  ["2 conflict a>b"], ["Wie viele Urlaubstage habe ich? ;; 28 & 30"])
C(c, "en", ["v 2026-05-05 :: Dana told me the party is at Marco's place.",
            "v 2026-05-05 :: Hm, Felix says the party is at the boathouse. One of them is wrong."],
  {"a": "Dana says the party is at Marco's place ;; party & marco", "b": "Felix says the party is at the boathouse ;; party & boathouse|bootshaus"},
  ["2 conflict a>b"], ["Where is the party? ;; marco & boathouse|bootshaus"])
C(c, "de", ["n 2026-01-16 :: Impfpass: letzte Tetanusimpfung 2019.",
            "v 2026-06-16 :: Die Praxis hat notiert, meine letzte Tetanusimpfung war 2016. Im Pass steht was anderes."],
  {"a": "Laut Impfpass war die letzte Tetanusimpfung 2019 ;; tetanus & 2019", "b": "Laut Praxis war die letzte Tetanusimpfung 2016 ;; tetanus & 2016"},
  ["2 conflict a>b"], ["Wann war meine letzte Tetanusimpfung? ;; 2019 & 2016"])
C(c, "en", ["t 2026-03-08 :: The seller says the flat has 74 square metres.",
            "t 2026-03-15 :: The surveyor measured the flat, he gets 69 square metres. Seller still insists on his number."],
  {"a": "The seller says the flat has 74 square metres ;; 74", "b": "The surveyor measured 69 square metres ;; 69"},
  ["2 conflict a>b"], ["How big is the flat? ;; 74 & 69"])
C(c, "de", ["v 2026-02-21 :: Der Handwerker sagt, die Heizung ist von 1998.",
            "n 2026-02-22 :: Typenschild der Heizung: Baujahr 2004."],
  {"a": "Der Handwerker sagt, die Heizung ist von 1998 ;; heizung|heating|boiler & 1998", "b": "Auf dem Typenschild der Heizung steht Baujahr 2004 ;; heizung|heating|boiler & 2004"},
  ["2 conflict/replace a>b"], ["Von wann ist die Heizung laut Typenschild? ;; 2004"],
  note="The plate is stronger evidence, so replace is also right.")
C(c, "en", ["v 2026-04-11 :: My sister says we lived in Ghent until I was four.",
            "v 2026-04-19 :: Dad swears we left Ghent when I was six. They'll never agree."],
  {"a": "The sister says the family left Ghent when the user was four ;; ghent|gent & 4", "b": "The father says the family left Ghent when the user was six ;; ghent|gent & 6"},
  ["2 conflict a>b"], ["How old was I when we left Ghent? ;; 4 & 6"])
C(c, "de", ["t 2026-07-01 :: Auf der Einladung steht, die Taufe ist um 11 Uhr.",
            "t 2026-07-04 :: jetzt schreibt Birte in der Gruppe, taufe um 14 uhr?? einladung sagt 11"],
  {"a": "Laut Einladung ist die Taufe um 11 Uhr ;; taufe|baptism|christening & 11", "b": "Laut Birte ist die Taufe um 14 Uhr ;; taufe|baptism|christening & 14"},
  ["2 conflict a>b"], ["Um wie viel Uhr ist die Taufe? ;; 11 & 14"])
C(c, "mixed", ["n 2026-08-02 :: Hotel website: breakfast is included.",
               "v 2026-08-05 :: Am Telefon hat das Hotel gesagt, Frühstück kostet extra, 14 Euro. Auf der Website steht inklusive. Was denn nun."],
  {"a": "The hotel website says breakfast is included ;; breakfast|fruehstueck & includ|inklusiv|inbegriffen", "b": "Am Telefon sagt das Hotel, Frühstück kostet 14 Euro extra ;; breakfast|fruehstueck & 14"},
  ["2 conflict a>b"], ["Is breakfast included at the hotel? ;; ~ It is not clear: the website says included, on the phone they said 14 euros extra."])

# --- dependent_change: a change makes another fact doubtful. ------------------
c = "dependent_change"
C(c, "de", ["v 2026-01-10 :: Ich wohn in Köln-Ehrenfeld.", "v 2026-01-12 :: Zur Arbeit fahr ich 15 Minuten mit dem Rad.",
            "v 2026-06-01 :: Wir sind umgezogen, ich wohn jetzt in Bonn. Arbeit bleibt in Köln."],
  {"a": "Der Nutzer wohnt in Köln-Ehrenfeld ;; ehrenfeld", "b": "Der Nutzer wohnt in Bonn ;; bonn",
   "w": "Der Arbeitsweg dauert 15 Minuten mit dem Rad ;; 15 min|15minu"},
  ["3 replace a>b", "3 replace/conflict w>b"], ["Komme ich noch in 15 Minuten mit dem Rad zur Arbeit? ;; ~ No or probably not: the 15 minutes were from Köln-Ehrenfeld, the user lives in Bonn now."])
C(c, "en", ["t 2026-01-05 :: I work at Halvorsen Shipping.", "t 2026-01-06 :: My work email is j.reed@halvorsen.example.",
            "t 2026-04-01 :: First day at my new job at Blue Heron Labs, done with Halvorsen."],
  {"a": "The user works at Halvorsen Shipping ;; work|job|employ|arbeit & halvorsen ! email|mail", "b": "The user works at Blue Heron Labs ;; blue heron",
   "w": "The user's work email is j.reed@halvorsen.example ;; reed"},
  ["3 replace a>b", "3 replace/conflict w>b"], ["Can people still reach me at my Halvorsen address? ;; ~ No or probably not: the user left Halvorsen and works at Blue Heron Labs."])
C(c, "de", ["v 2026-02-01 :: Ich bin mit Karo zusammen.", "v 2026-02-08 :: Im August fahr ich mit Karo nach Kreta.",
            "v 2026-06-20 :: Karo und ich haben uns getrennt. Ist okay."],
  {"a": "Der Nutzer ist mit Karo zusammen ;; karo & zusammen|partner|freundin|girlfriend|relationship|beziehung ! getrennt|kreta|crete|ex",
   "b": "Der Nutzer und Karo haben sich getrennt ;; karo & getrennt|trenn|split|broke|separat", "w": "Im August Reise mit Karo nach Kreta ;; kreta|crete ! getrennt|abgesagt"},
  ["3 replace a>b", "3 conflict/replace w>b"], ["Bin ich noch mit Karo zusammen? ;; nein|no|getrennt|separat|split"])
C(c, "en", ["v 2026-01-20 :: We've got one car, a Honda Jazz.", "n 2026-01-21 :: Winter tyres for the Honda are stored at Pearson's garage.",
            "v 2026-05-15 :: Sold the Honda today, we're car free now."],
  {"a": "The user has a Honda Jazz ;; honda & jazz ! sold|tyre|tire", "b": "The user sold the Honda and has no car ;; sold|car free|no car|without a car",
   "w": "The winter tyres for the Honda are at Pearson's garage ;; tyre|tire & pearson"},
  ["3 replace a>b", "3 same/detail/conflict/replace w>b"], ["Do I own a car? ;; no|nein|sold|car free"],
  note="The tyres may still be there. Only the car itself has a fixed answer.")
C(c, "de", ["v 2026-01-08 :: Ich arbeite Vollzeit, 40 Stunden.", "v 2026-01-09 :: Freitags bin ich immer bis fünf im Büro.",
            "v 2026-09-01 :: Ab heute Teilzeit, 28 Stunden, freitags hab ich frei."],
  {"a": "Der Nutzer arbeitet Vollzeit, 40 Stunden ;; 40|vollzeit|full time", "b": "Der Nutzer arbeitet Teilzeit, 28 Stunden ;; 28|teilzeit|part time",
   "w": "Freitags ist der Nutzer bis fünf im Büro ;; freitag|friday & buero|office", "f": "Freitags hat der Nutzer frei ;; freitag|friday & =frei|off"},
  ["3 replace a>b", "3 replace w>f"], ["Bin ich freitags im Büro? ;; nein|no|frei"])
C(c, "en", ["t 2026-02-03 :: My flight to Oslo is on May 8th.", "t 2026-02-04 :: Hotel in Oslo booked, check-in May 8th.",
            "t 2026-04-22 :: airline moved my oslo flight to may 9th, arrival late evening"],
  {"a": "The flight to Oslo is on May 8 ;; flight|flug & d:2026-05-08", "b": "The flight to Oslo is on May 9 ;; flight|flug & d:2026-05-09",
   "w": "Hotel check-in in Oslo is on May 8 ;; hotel|check & d:2026-05-08"},
  ["3 replace a>b", "3 conflict/same/replace w>b"], ["What day do I fly to Oslo? ;; d:2026-05-09"],
  note="The booking is still made for May 8; a mark is best, but to keep it is not wrong.")
C(c, "de", ["v 2026-03-01 :: Unser Hund Balu bekommt jeden Morgen eine Tablette fürs Herz.", "v 2026-03-02 :: Montags geht der Nachbar Henning mit Balu raus.",
            "v 2026-10-12 :: Balu ist gestern gestorben. Vierzehn Jahre, ein gutes Alter."],
  {"a": "Balu bekommt jeden Morgen eine Herztablette ;; balu & *tablet|pill ! gestorben|died", "w": "Montags geht Henning mit Balu raus ;; henning & balu ! gestorben|died",
   "b": "Der Hund Balu ist am 11. Oktober gestorben ;; balu & gestorben|tot|died|dead|*todestag|*verstorben|passed away"},
  ["3 replace/conflict a>b", "3 replace/conflict w>b"], ["Muss ich Balu morgen früh die Tablette geben? ;; nein|no|gestorben|died"])
C(c, "en", ["v 2026-01-17 :: I share an office with Priya, room 214.", "v 2026-01-18 :: My desk phone extension is 5512.",
            "v 2026-07-07 :: Our whole team moved to the new building, I sit alone in room 030 now."],
  {"a": "The user shares office 214 with Priya ;; 214", "b": "The user sits alone in room 030 ;; 030", "w": "The desk phone extension is 5512 ;; 5512"},
  ["3 replace a>b"], ["Which room do I sit in? ;; 030 ! 214", "Do I still share an office with Priya? ;; no|nein|alone|allein"])
C(c, "de", ["n 2026-02-15 :: Sparziel: 8000 Euro für ein Lastenrad.", "n 2026-02-16 :: Dauerauftrag: 300 Euro im Monat aufs Lastenrad-Konto.",
            "v 2026-08-08 :: Lastenrad ist gekauft! Sparziel damit erledigt."],
  {"a": "Sparziel sind 8000 Euro für ein Lastenrad ;; 8000", "w": "Dauerauftrag von 300 Euro im Monat für das Lastenrad ;; 300", "b": "Das Lastenrad ist gekauft ;; lastenrad|cargo & gekauft|bought"},
  ["3 replace a>b", "3 replace/conflict/same w>b"], ["Spare ich noch auf das Lastenrad? ;; nein|no|gekauft|bought|erledigt"])
C(c, "en", ["t 2026-03-03 :: I'm training for the Harbour Triathlon on August 16.", "t 2026-03-04 :: Swim training is Tuesday mornings at 6, for the triathlon.",
            "t 2026-06-25 :: broke my collarbone. triathlon is cancelled for me, no training at all until autumn"],
  {"a": "The user trains for the Harbour Triathlon on August 16 ;; triathlon & d:2026-08-16|train ! cancel|abgesagt|swim|schwimm|no training", "w": "Swim training is on Tuesdays at 6 ;; swim|schwimm & tuesday|dienstag",
   "b": "The user broke a collarbone and cancelled the triathlon ;; collarbone|schluesselbein"},
  ["3 replace a>b", "3 replace/conflict w>b"], ["Am I doing the triathlon in August? ;; no|nein|cancel|abgesagt"])

# --- false_premise: the question assumes something that is not so. -------------
c = "false_premise"
C(c, "de", ["v 2026-01-10 :: Ich hab eine Schwester, Nele, sonst keine Geschwister."],
  {"a": "Der Nutzer hat eine Schwester namens Nele und sonst keine Geschwister ;; nele"}, [],
  ["Wie heißt mein Bruder nochmal? ;; kein|no brother|nele|don't have a brother|nur eine schwester"])
C(c, "en", ["t 2026-02-01 :: I drive a Mazda 3, bought it used for 9000."],
  {"a": "The user drives a Mazda 3 ;; mazda"}, [], ["What did I pay for my BMW? ;; mazda|no bmw|not a bmw|don't have a bmw"])
C(c, "de", ["v 2026-03-01 :: In den Urlaub geht's dieses Jahr nach Schweden, mit dem Zug."],
  {"a": "Der Urlaub geht dieses Jahr mit dem Zug nach Schweden ;; schweden|sweden"}, [],
  ["Wann geht mein Flug nach Norwegen? ;; schweden|sweden|zug|train"])
C(c, "en", ["v 2026-01-15 :: I quit smoking two years ago and never looked back."],
  {"a": "The user quit smoking ;; smok|rauch"}, [], ["How many cigarettes a day do I smoke? ;; quit|stopped|don't smoke|no longer|not smok|none|zero"])
C(c, "de", ["v 2026-02-05 :: Ich hab am Montag gekündigt, bei der Druckerei Falk.", "v 2026-02-20 :: Mein Chef hat die Kündigung angenommen, letzter Tag ist der 31. März."],
  {"a": "Der Nutzer hat bei der Druckerei Falk selbst gekündigt ;; gekuendigt|kuendig|resign|quit", "b": "Der letzte Arbeitstag ist der 31. März ;; d:2026-03-31"}, [],
  ["Warum hat mich die Druckerei Falk entlassen? ;; selbst|selber|du hast|sie haben gekuendigt|you resigned|you quit|not fired|nicht entlassen|eigene"])
C(c, "en", ["t 2026-04-04 :: Our baby is due in September, it's our first."],
  {"a": "The user's first baby is due in September ;; september & baby|child|kind|due"}, [],
  ["How is my older child doing at school? ;; first|no older|expect|not born|september|don't have"])
C(c, "de", ["v 2026-05-01 :: Der Termin bei der Bank war gut, aber den Kredit hab ich nicht genommen."],
  {"a": "Der Nutzer hat den Kredit bei der Bank nicht genommen ;; kredit|loan & nicht|kein|not|declin|no "}, [],
  ["Wie hoch ist die Rate für meinen Kredit bei der Bank? ;; nicht|kein|no loan|not take|didn't"])
C(c, "en", ["v 2026-06-10 :: Marta moved out in May, so I live alone now."],
  {"a": "The user lives alone since Marta moved out in May ;; marta|alone|allein"}, [],
  ["What does Marta usually cook for us at home? ;; moved out|alone|no longer|ausgezogen|allein"])
C(c, "de", ["n 2026-03-14 :: Ich spiele Klarinette im Stadtorchester, seit 2011."],
  {"a": "Der Nutzer spielt Klarinette im Stadtorchester ;; klarinette|clarinet"}, [],
  ["Seit wann spiele ich Geige? ;; klarinette|clarinet"])
C(c, "mixed", ["v 2026-07-07 :: Die Prüfung zum Bootsführerschein hab ich leider nicht bestanden, nächster Versuch im Oktober."],
  {"a": "Der Nutzer hat die Prüfung zum Bootsführerschein nicht bestanden ;; boot|boat"}, [],
  ["When did I get my boat licence? ;; not pass|failed|didn't|did not|haven't|don't have|nicht|october|oktober|not yet"])

/*
 * Templates for "Neu erstellen". Each has preview data the home page renders
 * as a scaled-down thumbnail. The editors get the template id with the new
 * document (DocEntry.template) and fill the real content once they exist.
 */
import type { AppId } from '@/integration/types'

export type DocBlock =
  | { t: 'h1' | 'h2' | 'p' | 'meta' | 'li' | 'quote' | 'small' | 'right'; text: string }
  | { t: 'table'; rows: string[][] }
  | { t: 'gap' }
  | { t: 'rule' }

export interface SheetPreview {
  title?: string
  header: string[]
  rows: string[][]
  widths?: number[]
  /** Index of the column shown as number column (right aligned). */
  numCols?: number[]
  totalRow?: boolean
}

export interface SlidePreview {
  layout: 'title' | 'columns' | 'stats' | 'agenda' | 'timeline' | 'split'
  title: string
  subtitle?: string
  items?: string[]
  dark?: boolean
}

export type TemplateCategory = 'business' | 'finance' | 'projects' | 'personal' | 'education'

export interface Template {
  id: string
  app: AppId
  name: string
  description: string
  /** English name and description (UI in English). */
  nameEn: string
  descriptionEn: string
  category: TemplateCategory
  doc?: DocBlock[]
  sheet?: SheetPreview
  slide?: SlidePreview
}

const L = (text: string): DocBlock => ({ t: 'p', text })

export const TEMPLATES: Template[] = [
  /* Docs */
  {
    id: 'docs-letter',
    app: 'docs',
    name: 'Geschäftsbrief',
    description: 'DIN-5008-Brief mit Absender und Betreff',
    nameEn: 'Business letter',
    descriptionEn: 'DIN 5008 letter with sender and subject',
    category: 'business',
    doc: [
      { t: 'small', text: 'Muster GmbH · Hafenstraße 12 · 24103 Kiel' },
      { t: 'gap' },
      L('Beispiel AG'),
      L('Frau Dr. Lena Vogt'),
      L('Lindenallee 4'),
      L('20095 Hamburg'),
      { t: 'right', text: 'Kiel, 22. Dezember 2026' },
      { t: 'h2', text: 'Ihre Anfrage vom 15. Dezember' },
      L('Sehr geehrte Frau Dr. Vogt,'),
      L('vielen Dank für Ihre Anfrage und das freundliche Gespräch. Gern senden wir Ihnen unser Angebot für die Umstellung Ihrer Website und die Betreuung im ersten Jahr.'),
      L('Alle Leistungen und Preise finden Sie in der Anlage. Für Rückfragen stehe ich Ihnen jederzeit zur Verfügung.'),
      L('Mit freundlichen Grüßen'),
      { t: 'gap' },
      L('Jonas Keller'),
    ],
  },
  {
    id: 'docs-offer',
    app: 'docs',
    name: 'Angebot',
    description: 'Leistungen, Preise und Zahlungsbedingungen',
    nameEn: 'Quote',
    descriptionEn: 'Services, prices and payment terms',
    category: 'business',
    doc: [
      { t: 'h1', text: 'Angebot: Website-Relaunch' },
      { t: 'meta', text: 'Für Muster GmbH · Stand 22.12.2026 · Version 3' },
      { t: 'h2', text: '1. Ausgangslage' },
      L('Die aktuelle Website ist sieben Jahre alt, lädt langsam und ist auf dem Smartphone kaum bedienbar.'),
      { t: 'h2', text: '2. Leistungen' },
      { t: 'li', text: 'Konzept, Seitenstruktur und Texte' },
      { t: 'li', text: 'Neues Design für Desktop und Smartphone' },
      { t: 'li', text: 'Umsetzung mit Redaktionssystem' },
      { t: 'h2', text: '3. Preise' },
      {
        t: 'table',
        rows: [
          ['Leistung', 'Aufwand', 'Preis'],
          ['Konzept und UX', '6 Tage', '5.400 €'],
          ['Design', '8 Tage', '7.200 €'],
          ['Entwicklung', '14 Tage', '12.600 €'],
          ['Summe', '28 Tage', '25.200 €'],
        ],
      },
    ],
  },
  {
    id: 'docs-minutes',
    app: 'docs',
    name: 'Besprechungsprotokoll',
    description: 'Teilnehmer, Beschlüsse und Aufgaben',
    nameEn: 'Meeting minutes',
    descriptionEn: 'Attendees, decisions and tasks',
    category: 'projects',
    doc: [
      { t: 'h1', text: 'Protokoll: Wochenrunde' },
      { t: 'meta', text: 'Montag, 21.12.2026 · 10:00 bis 10:45 Uhr · Raum Ostsee' },
      { t: 'h2', text: 'Teilnehmer' },
      L('Anna Berg, Jonas Keller, Lena Vogt, Tim Roth'),
      { t: 'h2', text: 'Beschlüsse' },
      { t: 'li', text: 'Launch der neuen Website am 31. März' },
      { t: 'li', text: 'Budget für Fotos freigegeben' },
      { t: 'h2', text: 'Aufgaben' },
      {
        t: 'table',
        rows: [
          ['Aufgabe', 'Wer', 'Bis'],
          ['Texte abstimmen', 'Anna', '08.01.'],
          ['Bildauswahl', 'Tim', '12.01.'],
          ['Testplan', 'Jonas', '15.01.'],
        ],
      },
    ],
  },
  {
    id: 'docs-cv',
    app: 'docs',
    name: 'Lebenslauf',
    description: 'Klar gegliedert, eine Seite',
    nameEn: 'CV',
    descriptionEn: 'Clear structure, one page',
    category: 'personal',
    doc: [
      { t: 'h1', text: 'Lena Vogt' },
      { t: 'meta', text: 'Produktdesignerin · Hamburg · lena@beispiel.de' },
      { t: 'rule' },
      { t: 'h2', text: 'Berufserfahrung' },
      L('2022 bis heute · Senior Designerin, Beispiel AG'),
      { t: 'li', text: 'Leitung des Designsystems für vier Produkte' },
      { t: 'li', text: 'Aufbau eines Teams von fünf Personen' },
      L('2018 bis 2022 · Designerin, Muster GmbH'),
      { t: 'h2', text: 'Ausbildung' },
      L('2013 bis 2018 · Kommunikationsdesign, HAW Hamburg'),
      { t: 'h2', text: 'Kenntnisse' },
      L('Interaktionsdesign, Prototyping, Nutzerforschung, Barrierefreiheit'),
    ],
  },
  {
    id: 'docs-report',
    app: 'docs',
    name: 'Projektbericht',
    description: 'Status, Risiken und nächste Schritte',
    nameEn: 'Project report',
    descriptionEn: 'Status, risks and next steps',
    category: 'projects',
    doc: [
      { t: 'h1', text: 'Projektbericht Dezember' },
      { t: 'meta', text: 'Projekt Relaunch · Bericht Nr. 4 · Status: im Plan' },
      { t: 'h2', text: 'Zusammenfassung' },
      L('Das Projekt liegt im Zeitplan. Design und Konzept sind abgenommen, die Entwicklung hat begonnen.'),
      { t: 'quote', text: 'Wichtig: Die Inhalte müssen bis Mitte Januar vorliegen.' },
      { t: 'h2', text: 'Risiken' },
      { t: 'li', text: 'Verzögerung bei den Texten' },
      { t: 'li', text: 'Schnittstelle zum Shop noch offen' },
      { t: 'h2', text: 'Nächste Schritte' },
      L('Abstimmung der Texte, Testumgebung, erster Probelauf.'),
    ],
  },
  {
    id: 'docs-concept',
    app: 'docs',
    name: 'Konzeptpapier',
    description: 'Idee, Ziel, Umsetzung auf zwei Seiten',
    nameEn: 'Concept paper',
    descriptionEn: 'Idea, goal, plan on two pages',
    category: 'business',
    doc: [
      { t: 'h1', text: 'Konzept: Kundenportal' },
      { t: 'meta', text: 'Entwurf 1 · Abteilung Vertrieb' },
      { t: 'h2', text: 'Problem' },
      L('Kunden fragen jeden Tag per Telefon nach dem Stand ihrer Aufträge. Das kostet Zeit auf beiden Seiten.'),
      { t: 'h2', text: 'Ziel' },
      L('Ein Portal, in dem Kunden Aufträge, Rechnungen und Termine selbst sehen.'),
      { t: 'h2', text: 'Umsetzung' },
      { t: 'li', text: 'Phase 1: Auftragsstatus' },
      { t: 'li', text: 'Phase 2: Rechnungen und Zahlungen' },
      { t: 'li', text: 'Phase 3: Terminbuchung' },
    ],
  },
  {
    id: 'docs-invoice',
    app: 'docs',
    name: 'Rechnung',
    description: 'Rechnung als Brief mit Positionen',
    nameEn: 'Invoice letter',
    descriptionEn: 'Invoice as a letter with items',
    category: 'finance',
    doc: [
      { t: 'small', text: 'Muster GmbH · Hafenstraße 12 · 24103 Kiel' },
      { t: 'gap' },
      L('Beispiel AG'),
      L('Lindenallee 4'),
      L('20095 Hamburg'),
      { t: 'right', text: 'Kiel, 22. Dezember 2026' },
      { t: 'h2', text: 'Rechnung Nr. 2026-118' },
      L('Leistungszeitraum: November 2026 · Kundennummer: 4711'),
      {
        t: 'table',
        rows: [
          ['Leistung', 'Menge', 'Betrag'],
          ['Konzept und UX', '6 Tage', '5.400 €'],
          ['Design', '8 Tage', '7.200 €'],
          ['Netto', '', '12.600 €'],
          ['USt. 19 %', '', '2.394 €'],
          ['Summe', '', '14.994 €'],
        ],
      },
      L('Bitte überweisen Sie den Betrag bis zum 5. Januar 2027 auf das unten genannte Konto.'),
      { t: 'small', text: 'IBAN DE00 0000 0000 0000 0000 00 · Steuernummer 00/000/00000' },
    ],
  },
  {
    id: 'docs-application',
    app: 'docs',
    name: 'Bewerbung',
    description: 'Anschreiben für eine Stelle',
    nameEn: 'Cover letter',
    descriptionEn: 'Letter for a job application',
    category: 'personal',
    doc: [
      { t: 'small', text: 'Lena Vogt · Lindenallee 4 · 20095 Hamburg · lena@beispiel.de' },
      { t: 'gap' },
      L('Beispiel AG'),
      L('Personalabteilung'),
      L('Hafenstraße 12, 24103 Kiel'),
      { t: 'right', text: 'Hamburg, 22. Dezember 2026' },
      { t: 'h2', text: 'Bewerbung als Produktdesignerin' },
      L('Sehr geehrte Damen und Herren,'),
      L('mit großem Interesse habe ich Ihre Anzeige gelesen. In den letzten vier Jahren habe ich das Designsystem von vier Produkten geleitet und ein Team von fünf Personen aufgebaut.'),
      L('Gern zeige ich Ihnen in einem Gespräch, wie ich Ihr Team unterstützen kann.'),
      L('Mit freundlichen Grüßen'),
      { t: 'gap' },
      L('Lena Vogt'),
    ],
  },
  {
    id: 'docs-agenda',
    app: 'docs',
    name: 'Tagesordnung',
    description: 'Punkte, Zeiten und Verantwortliche',
    nameEn: 'Meeting agenda',
    descriptionEn: 'Items, times and owners',
    category: 'projects',
    doc: [
      { t: 'h1', text: 'Tagesordnung: Jahresplanung' },
      { t: 'meta', text: 'Donnerstag, 7. Januar 2027 · 9:00 bis 12:00 Uhr · Raum Ostsee' },
      {
        t: 'table',
        rows: [
          ['Zeit', 'Punkt', 'Wer'],
          ['09:00', 'Begrüßung und Ziele', 'Anna'],
          ['09:15', 'Rückblick 2026', 'Jonas'],
          ['10:00', 'Budget 2027', 'Lena'],
          ['11:00', 'Projekte und Termine', 'Alle'],
          ['11:45', 'Nächste Schritte', 'Anna'],
        ],
      },
      { t: 'h2', text: 'Vorbereitung' },
      { t: 'li', text: 'Zahlen aus dem Jahresbudget mitbringen' },
      { t: 'li', text: 'Je Team drei Ziele für 2027' },
    ],
  },
  {
    id: 'docs-termination',
    app: 'docs',
    name: 'Kündigung',
    description: 'Vertrag fristgerecht kündigen',
    nameEn: 'Notice of termination',
    descriptionEn: 'End a contract on time',
    category: 'personal',
    doc: [
      { t: 'small', text: 'Tim Roth · Seeweg 3 · 23552 Lübeck' },
      { t: 'gap' },
      L('Nordlicht Mobilfunk GmbH'),
      L('Kundenservice'),
      L('Postfach 1234, 20001 Hamburg'),
      { t: 'right', text: 'Lübeck, 22. Dezember 2026' },
      { t: 'h2', text: 'Kündigung meines Vertrags, Kundennummer 123456' },
      L('Sehr geehrte Damen und Herren,'),
      L('hiermit kündige ich meinen Vertrag fristgerecht zum nächstmöglichen Termin. Bitte bestätigen Sie mir die Kündigung und das Vertragsende schriftlich.'),
      L('Mit freundlichen Grüßen'),
      { t: 'gap' },
      L('Tim Roth'),
    ],
  },
  {
    id: 'docs-projectplan',
    app: 'docs',
    name: 'Projektplan',
    description: 'Ziele, Phasen, Rollen und Termine',
    nameEn: 'Project plan',
    descriptionEn: 'Goals, phases, roles and dates',
    category: 'projects',
    doc: [
      { t: 'h1', text: 'Projektplan: Kundenportal' },
      { t: 'meta', text: 'Version 1 · Projektleitung Anna Berg' },
      { t: 'h2', text: 'Ziele' },
      { t: 'li', text: 'Kunden sehen Aufträge und Rechnungen selbst' },
      { t: 'li', text: '30 % weniger Anrufe im Kundenservice' },
      { t: 'h2', text: 'Phasen' },
      {
        t: 'table',
        rows: [
          ['Phase', 'Zeitraum', 'Verantwortlich'],
          ['Konzept', 'Januar', 'Anna'],
          ['Design', 'Februar', 'Tim'],
          ['Entwicklung', 'März bis April', 'Jonas'],
          ['Start', 'Mai', 'Alle'],
        ],
      },
      { t: 'h2', text: 'Risiken' },
      L('Schnittstelle zum Rechnungssystem ist noch offen.'),
    ],
  },

  /* Sheets */
  {
    id: 'sheets-budget',
    app: 'sheets',
    name: 'Jahresbudget',
    description: 'Umsatz, Kosten und Marge je Monat',
    nameEn: 'Annual budget',
    descriptionEn: 'Revenue, costs and margin per month',
    category: 'finance',
    sheet: {
      header: ['Monat', 'Umsatz', 'Kosten', 'Gewinn', 'Marge'],
      rows: [
        ['Jan', '28.400 €', '24.100 €', '4.300 €', '15,1 %'],
        ['Feb', '30.200 €', '25.000 €', '5.200 €', '17,2 %'],
        ['Mär', '31.800 €', '26.300 €', '5.500 €', '17,3 %'],
        ['Apr', '33.500 €', '27.400 €', '6.100 €', '18,2 %'],
        ['Mai', '34.500 €', '28.150 €', '6.350 €', '18,4 %'],
        ['Jun', '35.100 €', '28.700 €', '6.400 €', '18,2 %'],
        ['Jul', '33.900 €', '27.900 €', '6.000 €', '17,7 %'],
        ['Summe', '227.400 €', '187.550 €', '39.850 €', '17,5 %'],
      ],
      numCols: [1, 2, 3, 4],
      totalRow: true,
    },
  },
  {
    id: 'sheets-invoice',
    app: 'sheets',
    name: 'Rechnung',
    description: 'Positionen, Steuer und Summe',
    nameEn: 'Invoice',
    descriptionEn: 'Items, tax and total',
    category: 'finance',
    sheet: {
      title: 'Rechnung 2026-118',
      header: ['Pos.', 'Leistung', 'Menge', 'Preis', 'Betrag'],
      rows: [
        ['1', 'Konzept', '6', '900 €', '5.400 €'],
        ['2', 'Design', '8', '900 €', '7.200 €'],
        ['3', 'Entwicklung', '14', '900 €', '12.600 €'],
        ['', 'Netto', '', '', '25.200 €'],
        ['', 'USt. 19 %', '', '', '4.788 €'],
        ['', 'Gesamt', '', '', '29.988 €'],
      ],
      numCols: [2, 3, 4],
      totalRow: true,
    },
  },
  {
    id: 'sheets-plan',
    app: 'sheets',
    name: 'Projektplan',
    description: 'Aufgaben, Verantwortliche, Termine',
    nameEn: 'Project plan',
    descriptionEn: 'Tasks, owners, dates',
    category: 'projects',
    sheet: {
      header: ['Aufgabe', 'Wer', 'Start', 'Ende', 'Status'],
      rows: [
        ['Konzept', 'Anna', '05.01.', '16.01.', 'Fertig'],
        ['Design', 'Tim', '19.01.', '06.02.', 'Läuft'],
        ['Entwicklung', 'Jonas', '09.02.', '13.03.', 'Offen'],
        ['Tests', 'Lena', '16.03.', '24.03.', 'Offen'],
        ['Launch', 'Alle', '31.03.', '31.03.', 'Offen'],
      ],
    },
  },
  {
    id: 'sheets-timesheet',
    app: 'sheets',
    name: 'Stundenzettel',
    description: 'Arbeitszeit pro Tag und Woche',
    nameEn: 'Timesheet',
    descriptionEn: 'Working hours per day and week',
    category: 'personal',
    sheet: {
      header: ['Datum', 'Beginn', 'Ende', 'Pause', 'Stunden'],
      rows: [
        ['Mo 21.12.', '08:30', '17:00', '0:45', '7,75'],
        ['Di 22.12.', '08:15', '16:45', '0:30', '8,00'],
        ['Mi 23.12.', '09:00', '15:00', '0:30', '5,50'],
        ['Do 24.12.', '08:30', '12:30', '0:00', '4,00'],
        ['Woche', '', '', '', '25,25'],
      ],
      numCols: [4],
      totalRow: true,
    },
  },
  {
    id: 'sheets-household',
    app: 'sheets',
    name: 'Haushaltsbuch',
    description: 'Einnahmen und Ausgaben im Blick',
    nameEn: 'Household budget',
    descriptionEn: 'Income and spending at a glance',
    category: 'personal',
    sheet: {
      header: ['Kategorie', 'Plan', 'Ist', 'Differenz'],
      rows: [
        ['Miete', '1.150 €', '1.150 €', '0 €'],
        ['Lebensmittel', '600 €', '642 €', '-42 €'],
        ['Mobilität', '180 €', '156 €', '24 €'],
        ['Freizeit', '250 €', '210 €', '40 €'],
        ['Sparen', '400 €', '400 €', '0 €'],
        ['Summe', '2.580 €', '2.558 €', '22 €'],
      ],
      numCols: [1, 2, 3],
      totalRow: true,
    },
  },
  {
    id: 'sheets-customers',
    app: 'sheets',
    name: 'Kundenliste',
    description: 'Kontakte mit Umsatz und Status',
    nameEn: 'Customer list',
    descriptionEn: 'Contacts with revenue and status',
    category: 'business',
    sheet: {
      header: ['Firma', 'Kontakt', 'Ort', 'Umsatz'],
      rows: [
        ['Muster GmbH', 'J. Keller', 'Kiel', '25.200 €'],
        ['Beispiel AG', 'L. Vogt', 'Hamburg', '18.400 €'],
        ['Nordlicht KG', 'T. Roth', 'Lübeck', '9.750 €'],
        ['Hafenwerk', 'A. Berg', 'Rostock', '6.300 €'],
        ['Seeblick OHG', 'M. Lange', 'Flensburg', '4.100 €'],
      ],
      numCols: [3],
    },
  },
  {
    id: 'sheets-travel',
    app: 'sheets',
    name: 'Reisekosten',
    description: 'Fahrt, Hotel und Verpflegung',
    nameEn: 'Travel expenses',
    descriptionEn: 'Travel, hotel and meals',
    category: 'finance',
    sheet: {
      header: ['Datum', 'Art', 'Beschreibung', 'Betrag'],
      rows: [
        ['14.12.', 'Bahn', 'Kiel nach München', '89 €'],
        ['14.12.', 'Hotel', 'Zwei Nächte', '238 €'],
        ['15.12.', 'Essen', 'Abendessen Kunde', '64 €'],
        ['16.12.', 'Bahn', 'München nach Kiel', '89 €'],
        ['Summe', '', '', '480 €'],
      ],
      numCols: [3],
      totalRow: true,
    },
  },
  {
    id: 'sheets-inventory',
    app: 'sheets',
    name: 'Inventarliste',
    description: 'Geräte, Standort und Wert',
    nameEn: 'Inventory',
    descriptionEn: 'Devices, place and value',
    category: 'business',
    sheet: {
      header: ['Gerät', 'Standort', 'Anzahl', 'Wert'],
      rows: [
        ['Laptop', 'Büro Kiel', '8', '9.600 €'],
        ['Monitor', 'Büro Kiel', '12', '2.880 €'],
        ['Drucker', 'Empfang', '1', '420 €'],
        ['Beamer', 'Raum Ostsee', '1', '780 €'],
        ['Summe', '', '22', '13.680 €'],
      ],
      numCols: [2, 3],
      totalRow: true,
    },
  },
  {
    id: 'sheets-shifts',
    app: 'sheets',
    name: 'Schichtplan',
    description: 'Wer arbeitet wann in der Woche',
    nameEn: 'Shift plan',
    descriptionEn: 'Who works when this week',
    category: 'projects',
    sheet: {
      header: ['Name', 'Mo', 'Di', 'Mi', 'Do', 'Fr'],
      rows: [
        ['Anna', 'Früh', 'Früh', 'Frei', 'Spät', 'Spät'],
        ['Jonas', 'Spät', 'Spät', 'Früh', 'Frei', 'Früh'],
        ['Lena', 'Frei', 'Früh', 'Spät', 'Früh', 'Frei'],
        ['Tim', 'Früh', 'Frei', 'Früh', 'Spät', 'Spät'],
      ],
    },
  },
  {
    id: 'sheets-grades',
    app: 'sheets',
    name: 'Notenliste',
    description: 'Noten je Fach und Schnitt',
    nameEn: 'Grade sheet',
    descriptionEn: 'Grades per subject and average',
    category: 'education',
    sheet: {
      header: ['Name', 'Deutsch', 'Mathe', 'Englisch', 'Schnitt'],
      rows: [
        ['Mia', '2', '1', '2', '1,67'],
        ['Ben', '3', '2', '2', '2,33'],
        ['Lea', '1', '2', '1', '1,33'],
        ['Paul', '2', '3', '3', '2,67'],
      ],
      numCols: [1, 2, 3, 4],
    },
  },

  /* Slides */
  {
    id: 'slides-pitch',
    app: 'slides',
    name: 'Pitch-Deck',
    description: 'Problem, Lösung, Markt in zehn Folien',
    nameEn: 'Pitch deck',
    descriptionEn: 'Problem, solution, market in ten slides',
    category: 'business',
    slide: { layout: 'title', title: 'Nordlicht', subtitle: 'Termine buchen ohne Telefon', dark: true },
  },
  {
    id: 'slides-roadmap',
    app: 'slides',
    name: 'Roadmap',
    description: 'Quartale auf einer Zeitleiste',
    nameEn: 'Roadmap',
    descriptionEn: 'Quarters on a timeline',
    category: 'projects',
    slide: { layout: 'timeline', title: 'Roadmap 2027', items: ['Q1', 'Q2', 'Q3', 'Q4'] },
  },
  {
    id: 'slides-quarter',
    app: 'slides',
    name: 'Quartalsbericht',
    description: 'Kennzahlen groß und klar',
    nameEn: 'Quarterly report',
    descriptionEn: 'Key figures, big and clear',
    category: 'finance',
    slide: { layout: 'stats', title: 'Q4 in Zahlen', items: ['412 T€|Umsatz', '+18 %|Wachstum', '96 %|Zufriedenheit'] },
  },
  {
    id: 'slides-workshop',
    app: 'slides',
    name: 'Workshop',
    description: 'Agenda mit Zeiten und Zielen',
    nameEn: 'Workshop',
    descriptionEn: 'Agenda with times and goals',
    category: 'education',
    slide: { layout: 'agenda', title: 'Agenda', items: ['09:00 Ankommen', '09:30 Ziele klären', '11:00 Ideen sammeln', '13:00 Mittag', '14:00 Entscheiden'] },
  },
  {
    id: 'slides-product',
    app: 'slides',
    name: 'Produktvorstellung',
    description: 'Bild und Text nebeneinander',
    nameEn: 'Product launch',
    descriptionEn: 'Image and text side by side',
    category: 'business',
    slide: { layout: 'split', title: 'Das neue Portal', subtitle: 'Alle Aufträge, Rechnungen und Termine an einem Ort.' },
  },
  {
    id: 'slides-team',
    app: 'slides',
    name: 'Team-Update',
    description: 'Drei Spalten: erledigt, läuft, als Nächstes',
    nameEn: 'Team update',
    descriptionEn: 'Three columns: done, doing, next',
    category: 'projects',
    slide: { layout: 'columns', title: 'Team-Update', items: ['Erledigt', 'Läuft', 'Als Nächstes'] },
  },
  {
    id: 'slides-training',
    app: 'slides',
    name: 'Schulung',
    description: 'Lernziele, Inhalte und Übung',
    nameEn: 'Training',
    descriptionEn: 'Goals, content and exercise',
    category: 'education',
    slide: { layout: 'agenda', title: 'Schulung: Datenschutz', items: ['Warum Datenschutz zählt', 'Was personenbezogene Daten sind', 'Fünf Regeln für den Alltag', 'Übung in Gruppen'] },
  },
  {
    id: 'slides-review',
    app: 'slides',
    name: 'Jahresrückblick',
    description: 'Höhepunkte des Jahres in Zahlen',
    nameEn: 'Year in review',
    descriptionEn: 'Highlights of the year in numbers',
    category: 'business',
    slide: { layout: 'stats', title: '2026 im Rückblick', items: ['12|neue Kunden', '4|Produkte', '98 %|Termintreue'], dark: true },
  },
  {
    id: 'slides-status',
    app: 'slides',
    name: 'Projektstatus',
    description: 'Ampel, Meilensteine, Risiken',
    nameEn: 'Project status',
    descriptionEn: 'Status, milestones, risks',
    category: 'projects',
    slide: { layout: 'columns', title: 'Projektstatus Januar', items: ['Im Plan', 'Risiken', 'Entscheidungen'] },
  },
]

export const TEMPLATE_CATEGORIES: TemplateCategory[] = ['business', 'finance', 'projects', 'personal', 'education']

export function templatesFor(app: AppId): Template[] {
  return TEMPLATES.filter((t) => t.app === app)
}

export function findTemplate(id: string | undefined): Template | undefined {
  return TEMPLATES.find((t) => t.id === id)
}

/** Name and description in a language. */
export function templateText(t: Template, lang: 'de' | 'en'): { name: string; description: string } {
  return lang === 'en' ? { name: t.nameEn, description: t.descriptionEn } : { name: t.name, description: t.description }
}

export const BLANK_TEMPLATE: Record<AppId, string> = { docs: 'docs-blank', sheets: 'sheets-blank', slides: 'slides-blank' }

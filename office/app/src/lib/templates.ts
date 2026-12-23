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

export interface Template {
  id: string
  app: AppId
  name: string
  description: string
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

  /* Sheets */
  {
    id: 'sheets-budget',
    app: 'sheets',
    name: 'Jahresbudget',
    description: 'Umsatz, Kosten und Marge je Monat',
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

  /* Slides */
  {
    id: 'slides-pitch',
    app: 'slides',
    name: 'Pitch-Deck',
    description: 'Problem, Lösung, Markt in zehn Folien',
    slide: { layout: 'title', title: 'Nordlicht', subtitle: 'Termine buchen ohne Telefon', dark: true },
  },
  {
    id: 'slides-roadmap',
    app: 'slides',
    name: 'Roadmap',
    description: 'Quartale auf einer Zeitleiste',
    slide: { layout: 'timeline', title: 'Roadmap 2027', items: ['Q1', 'Q2', 'Q3', 'Q4'] },
  },
  {
    id: 'slides-quarter',
    app: 'slides',
    name: 'Quartalsbericht',
    description: 'Kennzahlen groß und klar',
    slide: { layout: 'stats', title: 'Q4 in Zahlen', items: ['412 T€|Umsatz', '+18 %|Wachstum', '96 %|Zufriedenheit'] },
  },
  {
    id: 'slides-workshop',
    app: 'slides',
    name: 'Workshop',
    description: 'Agenda mit Zeiten und Zielen',
    slide: { layout: 'agenda', title: 'Agenda', items: ['09:00 Ankommen', '09:30 Ziele klären', '11:00 Ideen sammeln', '13:00 Mittag', '14:00 Entscheiden'] },
  },
  {
    id: 'slides-product',
    app: 'slides',
    name: 'Produktvorstellung',
    description: 'Bild und Text nebeneinander',
    slide: { layout: 'split', title: 'Das neue Portal', subtitle: 'Alle Aufträge, Rechnungen und Termine an einem Ort.' },
  },
  {
    id: 'slides-team',
    app: 'slides',
    name: 'Team-Update',
    description: 'Drei Spalten: erledigt, läuft, als Nächstes',
    slide: { layout: 'columns', title: 'Team-Update', items: ['Erledigt', 'Läuft', 'Als Nächstes'] },
  },
]

export function templatesFor(app: AppId): Template[] {
  return TEMPLATES.filter((t) => t.app === app)
}

export function findTemplate(id: string | undefined): Template | undefined {
  return TEMPLATES.find((t) => t.id === id)
}

export const BLANK_TEMPLATE: Record<AppId, string> = { docs: 'docs-blank', sheets: 'sheets-blank', slides: 'slides-blank' }

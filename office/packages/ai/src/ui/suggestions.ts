import type { OfficeApp } from '../types'

/** Three starter prompts per app for the empty state. */
export const SUGGESTIONS: Record<OfficeApp, string[]> = {
  docs: [
    'Fasse das Dokument in fünf Sätzen zusammen.',
    'Mach den Ton förmlicher.',
    'Prüfe Rechtschreibung und Zeichensetzung.',
  ],
  sheets: [
    'Füge eine Summenzeile unter der Tabelle hinzu.',
    'Markiere negative Werte rot.',
    'Erkläre die Formeln in Spalte D.',
  ],
  slides: [
    'Gestalte Folie 1 klarer.',
    'Füge eine Folie mit den nächsten Schritten hinzu.',
    'Kürze den Text auf allen Folien.',
  ],
}

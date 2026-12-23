import { FileText, Presentation, Sheet, type LucideIcon } from 'lucide-react'

import type { AppId } from '@/integration/types'

export type { AppId }

export interface AppInfo {
  id: AppId
  /** Short type name: Dokument, Tabelle, Präsentation. */
  label: string
  labelEn: string
  newLabel: string
  untitled: string
  icon: LucideIcon
  /** Default export extension shown after the title. */
  ext: string
  /** Ribbon tabs, in Office order. */
  tabs: string[]
  importFormats: string[]
  exportFormats: string[]
}

export const APPS: Record<AppId, AppInfo> = {
  docs: {
    id: 'docs',
    label: 'Dokument',
    labelEn: 'Document',
    newLabel: 'Neues Dokument',
    untitled: 'Unbenanntes Dokument',
    icon: FileText,
    ext: '.docx',
    tabs: ['Datei', 'Start', 'Einfügen', 'Entwurf', 'Layout', 'Referenzen', 'Überprüfen', 'Ansicht', 'KI'],
    importFormats: ['docx', 'odt', 'md', 'txt', 'html'],
    exportFormats: ['docx', 'pdf', 'odt', 'md', 'html', 'txt'],
  },
  sheets: {
    id: 'sheets',
    label: 'Tabelle',
    labelEn: 'Spreadsheet',
    newLabel: 'Neue Tabelle',
    untitled: 'Unbenannte Tabelle',
    icon: Sheet,
    ext: '.xlsx',
    tabs: ['Datei', 'Start', 'Einfügen', 'Seitenlayout', 'Formeln', 'Daten', 'Überprüfen', 'Ansicht', 'KI'],
    importFormats: ['xlsx', 'ods', 'csv'],
    exportFormats: ['xlsx', 'ods', 'csv'],
  },
  slides: {
    id: 'slides',
    label: 'Präsentation',
    labelEn: 'Presentation',
    newLabel: 'Neue Präsentation',
    untitled: 'Unbenannte Präsentation',
    icon: Presentation,
    ext: '.pptx',
    tabs: ['Datei', 'Start', 'Einfügen', 'Entwurf', 'Übergänge', 'Animationen', 'Bildschirmpräsentation', 'Überprüfen', 'Ansicht', 'KI'],
    importFormats: ['pptx'],
    exportFormats: ['pptx', 'pdf', 'png'],
  },
}

export const APP_ORDER: AppId[] = ['docs', 'sheets', 'slides']

/** Type name in a language ("Dokument" / "Document"). */
export function appLabel(app: AppId, lang: 'de' | 'en'): string {
  return lang === 'en' ? APPS[app].labelEn : APPS[app].label
}

/** CSS variable of the type accent (set by the theme). */
export function accentVar(app: AppId) {
  return `var(--accent-${app})`
}

/** Import routing: file extension -> editor. */
export const IMPORT_EXTENSIONS: Record<string, AppId> = {
  docx: 'docs',
  odt: 'docs',
  md: 'docs',
  markdown: 'docs',
  txt: 'docs',
  html: 'docs',
  xlsx: 'sheets',
  ods: 'sheets',
  csv: 'sheets',
  pptx: 'slides',
}

export const IMPORT_ACCEPT = ['docx', 'xlsx', 'pptx', 'odt', 'ods', 'csv', 'md', 'txt', 'html'].map((e) => '.' + e).join(',')

export function splitFileName(name: string): { base: string; ext: string } {
  const i = name.lastIndexOf('.')
  if (i <= 0) return { base: name, ext: '' }
  return { base: name.slice(0, i), ext: name.slice(i + 1).toLowerCase() }
}

/** Which editor opens this file, or null when the format is not supported. */
export function routeImport(fileName: string): { app: AppId; format: string; title: string } | null {
  const { base, ext } = splitFileName(fileName)
  const app = IMPORT_EXTENSIONS[ext]
  if (!app) return null
  return { app, format: ext === 'markdown' ? 'md' : ext, title: base || fileName }
}

export const FORMAT_LABELS: Record<string, string> = {
  docx: 'Word-Dokument (.docx)',
  odt: 'OpenDocument-Text (.odt)',
  pdf: 'PDF (.pdf)',
  md: 'Markdown (.md)',
  html: 'Webseite (.html)',
  txt: 'Nur Text (.txt)',
  xlsx: 'Excel-Arbeitsmappe (.xlsx)',
  ods: 'OpenDocument-Tabelle (.ods)',
  csv: 'CSV, durch Trennzeichen getrennt (.csv)',
  pptx: 'PowerPoint-Präsentation (.pptx)',
  odp: 'OpenDocument-Präsentation (.odp)',
  png: 'Aktuelle Folie als Bild (.png)',
}

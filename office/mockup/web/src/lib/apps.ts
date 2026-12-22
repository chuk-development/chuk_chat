import { FileText, Presentation, Sheet, type LucideIcon } from 'lucide-react'

export type AppId = 'docs' | 'sheets' | 'slides'
export type Overlay = 'none' | 'share' | 'history'
export type Theme = 'light' | 'dark'

export interface AppInfo {
  id: AppId
  /** Label in the app tile dropdown. */
  label: string
  icon: LucideIcon
  /** Type accent (DESIGN.md, "Type accents"). */
  accent: string
  docName: string
  ext: string
  tabs: string[]
}

export const APPS: Record<AppId, AppInfo> = {
  docs: {
    id: 'docs',
    label: 'Dokument',
    icon: FileText,
    accent: '#2563eb',
    docName: 'Angebot Q1 2027',
    ext: '.docx',
    tabs: ['Datei', 'Start', 'Einfügen', 'Entwurf', 'Layout', 'Referenzen', 'Überprüfen', 'Ansicht', 'KI'],
  },
  sheets: {
    id: 'sheets',
    label: 'Tabelle',
    icon: Sheet,
    accent: '#16a34a',
    docName: 'Budget 2027',
    ext: '.xlsx',
    tabs: ['Datei', 'Start', 'Einfügen', 'Seitenlayout', 'Formeln', 'Daten', 'Überprüfen', 'Ansicht', 'KI'],
  },
  slides: {
    id: 'slides',
    label: 'Präsentation',
    icon: Presentation,
    accent: '#ea580c',
    docName: 'Roadmap 2027',
    ext: '.pptx',
    tabs: ['Datei', 'Start', 'Einfügen', 'Entwurf', 'Übergänge', 'Animationen', 'Bildschirmpräsentation', 'Überprüfen', 'Ansicht', 'KI'],
  },
}

export const APP_ORDER: AppId[] = ['docs', 'sheets', 'slides']

/** Deep links: ?app=docs|sheets|slides&overlay=none|share|history&theme=light|dark */
export function readStartState(): { app: AppId; overlay: Overlay; theme: Theme } {
  const q = new URLSearchParams(window.location.search)
  const pick = <T extends string>(key: string, allowed: readonly T[], fallback: T): T => {
    const v = q.get(key) as T | null
    return v && allowed.includes(v) ? v : fallback
  }
  return {
    app: pick('app', ['docs', 'sheets', 'slides'] as const, 'docs'),
    overlay: pick('overlay', ['none', 'share', 'history'] as const, 'none'),
    theme: pick('theme', ['light', 'dark'] as const, 'light'),
  }
}

/*
 * Demo data while the adapters are placeholders: a few files, folders,
 * collaborators and versions, so the shell can be seen and tested.
 * Switch off with DEMO_ENABLED = false when @office/sync is integrated.
 */
import type { DemoPeer } from '@/integration/sync'
import type { VersionInfo } from '@/integration/types'
import { PLACEHOLDER } from '@/integration/sync'

import type { DocEntry, Folder, Person } from './documents'

export const DEMO_ENABLED = PLACEHOLDER

export const PEOPLE: Record<string, Person> = {
  anna: { id: 'anna', name: 'Anna Berg', email: 'anna.berg@muster.de', color: '#0f766e' },
  jonas: { id: 'jonas', name: 'Jonas Keller', email: 'jonas.keller@muster.de', color: '#57534e' },
  lena: { id: 'lena', name: 'Lena Vogt', email: 'lena.vogt@beispiel.de', color: '#9f1239' },
}

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR

function keys(seed: string) {
  return { docKey: `demo-${seed}-doc`, signKey: `demo-${seed}-sign`, verifyKey: `demo-${seed}-verify` }
}

export function demoSeed(owner: Person): { docs: DocEntry[]; folders: Folder[] } | null {
  if (!DEMO_ENABLED) return null
  const now = Date.now()
  const folders: Folder[] = [
    { id: 'f-vertrieb', name: 'Vertrieb', createdAt: now - 40 * DAY },
    { id: 'f-projekte', name: 'Projekte', createdAt: now - 30 * DAY },
    { id: 'f-privat', name: 'Privat', createdAt: now - 20 * DAY },
  ]
  const base = { lastOpenedAt: null, trashedAt: null, links: [], pendingImport: null }
  const d = (p: Partial<DocEntry> & Pick<DocEntry, 'id' | 'app' | 'title' | 'template' | 'updatedAt'>): DocEntry => ({
    ...base,
    owner,
    createdAt: p.updatedAt - 5 * DAY,
    starred: false,
    folderId: null,
    members: [],
    keys: keys(p.id),
    ...p,
  })
  const docs: DocEntry[] = [
    d({
      id: 'demo-angebot',
      app: 'docs',
      title: 'Angebot Q1 2027',
      template: 'docs-offer',
      updatedAt: now - 12 * MIN,
      starred: true,
      folderId: 'f-vertrieb',
      members: [
        { person: PEOPLE.anna, role: 'editor' },
        { person: PEOPLE.jonas, role: 'commenter' },
      ],
      links: [
        {
          id: 'l-angebot',
          role: 'viewer',
          url: `${typeof location !== 'undefined' ? location.origin : 'https://docs.chuk.chat'}/d/demo-angebot#pw`,
          passwordProtected: true,
          expiresAt: null,
          createdAt: now - 2 * DAY,
        },
      ],
    }),
    d({ id: 'demo-budget', app: 'sheets', title: 'Budget 2027', template: 'sheets-budget', updatedAt: now - 2 * HOUR, members: [{ person: PEOPLE.jonas, role: 'editor' }] }),
    d({ id: 'demo-roadmap', app: 'slides', title: 'Roadmap 2027', template: 'slides-roadmap', updatedAt: now - 26 * HOUR, folderId: 'f-projekte' }),
    d({ id: 'demo-protokoll', app: 'docs', title: 'Protokoll Wochenrunde', template: 'docs-minutes', updatedAt: now - 3 * DAY, owner: PEOPLE.anna, members: [{ person: owner, role: 'editor' }] }),
    d({ id: 'demo-kunden', app: 'sheets', title: 'Kundenliste Nord', template: 'sheets-customers', updatedAt: now - 6 * DAY, owner: PEOPLE.jonas, members: [{ person: owner, role: 'viewer' }] }),
    d({ id: 'demo-pitch', app: 'slides', title: 'Pitch Nordlicht', template: 'slides-pitch', updatedAt: now - 4 * DAY, starred: true, folderId: 'f-vertrieb' }),
    d({ id: 'demo-bericht', app: 'docs', title: 'Projektbericht Dezember', template: 'docs-report', updatedAt: now - 8 * DAY, owner: PEOPLE.anna, folderId: null, members: [{ person: owner, role: 'commenter' }] }),
    d({ id: 'demo-cv', app: 'docs', title: 'Lebenslauf Lena Vogt', template: 'docs-cv', updatedAt: now - 15 * DAY, folderId: 'f-privat' }),
    d({ id: 'demo-haushalt', app: 'sheets', title: 'Haushaltsbuch 2027', template: 'sheets-household', updatedAt: now - 10 * DAY, folderId: 'f-privat' }),
    d({ id: 'demo-entwurf', app: 'docs', title: 'Alter Entwurf Kundenportal', template: 'docs-concept', updatedAt: now - 20 * DAY, trashedAt: now - DAY }),
  ]
  return { docs, folders }
}

/** Placeholder versions for a document (the sample offer gets the mockup history). */
export function demoVersions(entry: DocEntry): VersionInfo[] {
  if (!DEMO_ENABLED) return []
  const t = (msAgo: number) => entry.updatedAt - msAgo
  if (entry.id === 'demo-angebot') {
    const now = entry.updatedAt
    const y = new Date(now - DAY)
    const yesterday1412 = new Date(y.getFullYear(), y.getMonth(), y.getDate(), 14, 12).getTime()
    return [
      { id: 'v4', createdAt: now, author: { id: 'ai', name: 'KI', ai: true }, summary: 'Preisteil gekürzt (3 Änderungen)' },
      { id: 'v3', createdAt: now - 12 * MIN, author: { id: entry.owner.id, name: 'Du' }, summary: 'Abschnitt Leistungen ergänzt' },
      { id: 'v2', createdAt: now - 157 * MIN, author: { id: 'anna', name: 'Anna Berg' }, summary: 'Kommentar zu den Preisen' },
      { id: 'v1', createdAt: Math.min(yesterday1412, now - 157 * MIN - HOUR), label: 'Import', author: { id: 'jonas', name: 'Jonas Keller' }, summary: 'Dokument aus Word importiert' },
    ]
  }
  return [
    { id: 'v2', createdAt: t(40 * MIN), author: { id: entry.owner.id, name: entry.owner.id === 'me' ? 'Du' : entry.owner.name }, summary: 'Inhalt überarbeitet' },
    { id: 'v1', createdAt: entry.createdAt, label: 'Erstellt', author: { id: entry.owner.id, name: entry.owner.id === 'me' ? 'Du' : entry.owner.name }, summary: 'Dokument erstellt' },
  ]
}

/** Collaborators shown in presence for shared demo files. */
export function demoPeers(entry: DocEntry, meId: string): DemoPeer[] {
  if (!DEMO_ENABLED) return []
  const people = [entry.owner, ...entry.members.map((m) => m.person)].filter((p) => p.id !== meId)
  const peers: DemoPeer[] = people.slice(0, 2).map((p) => ({ id: p.id, name: p.name, color: p.color }))
  if (entry.id === 'demo-angebot') peers.push({ id: 'ai', name: 'KI', color: '#71717a', ai: true })
  return peers
}

/** Demo comment threads for the sample files. */
export function demoComments(entry: DocEntry): { anchor: string; text: string; author: { id: string; name: string; color: string; ai?: boolean }; minutesAgo: number; resolved?: boolean; replies?: string[] }[] {
  if (!DEMO_ENABLED) return []
  if (entry.id === 'demo-angebot')
    return [
      { anchor: 'Alle Preise verstehen sich netto zuzüglich Umsatzsteuer.', text: 'Rabatt prüfen? Bei 30 Tagen könnten wir 5 % anbieten.', author: { ...PEOPLE.anna }, minutesAgo: 95 },
      { anchor: 'Launch, Weiterleitungen und eine Schulung', text: 'Schulung für wie viele Personen? Bitte ergänzen.', author: { ...PEOPLE.jonas }, minutesAgo: 240, replies: ['Bis zu acht Personen, steht jetzt im Text.'] },
      { anchor: 'Start im Januar 2027', text: 'Termin mit dem Kunden abgestimmt.', author: { ...PEOPLE.anna }, minutesAgo: 60 * 26, resolved: true },
    ]
  if (entry.id === 'demo-budget') return [{ anchor: 'C7', text: 'Kosten im Juni wirken hoch. Ist die Messe schon drin?', author: { ...PEOPLE.jonas }, minutesAgo: 130 }]
  return []
}

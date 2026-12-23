import { Info, Lock } from 'lucide-react'

import { ENCRYPTION_DETAILS } from '@/integration/crypto'
import { PLACEHOLDER, SERVER_URL } from '@/integration/sync'
import { APPS } from '@/lib/apps'
import { formatRelative } from '@/lib/i18n'
import { useIndex, type DocEntry } from '@/stores/documents'

import { PaneHeader } from './PaneHeader'

export function InfoRows({ rows }: { rows: [string, React.ReactNode][] }) {
  return (
    <dl className="grid grid-cols-[120px_minmax(0,1fr)] gap-x-3 gap-y-2 text-[13px]">
      {rows.map(([k, v]) => (
        <div key={k} className="contents">
          <dt className="text-muted-foreground">{k}</dt>
          <dd className="min-w-0 break-words">{v}</dd>
        </div>
      ))}
    </dl>
  )
}

export function docInfoRows(doc: DocEntry, folderName: string | undefined, status: Record<string, string | number>, versions: number): [string, React.ReactNode][] {
  const rows: [string, React.ReactNode][] = [
    ['Typ', APPS[doc.app].label],
    ['Besitzer', doc.owner.id === 'me' ? 'Du' : doc.owner.name],
    ['Erstellt', new Date(doc.createdAt).toLocaleString('de-DE', { dateStyle: 'medium', timeStyle: 'short' })],
    ['Geändert', formatRelative(doc.updatedAt)],
    ['Ort', folderName ?? 'Start'],
    ['Freigabe', doc.members.length + doc.links.length === 0 ? 'Nur du' : `${doc.members.length} ${doc.members.length === 1 ? 'Person' : 'Personen'}, ${doc.links.length} ${doc.links.length === 1 ? 'Link' : 'Links'}`],
    ['Versionen', String(versions)],
  ]
  if (status.words !== undefined) rows.push(['Wörter', String(status.words)])
  if (status.slides !== undefined) rows.push(['Folien', String(status.slides)])
  return rows
}

export function encryptionRows(doc: DocEntry, fingerprint: string): [string, React.ReactNode][] {
  return [
    ['Verfahren', ENCRYPTION_DETAILS.cipher],
    ['Signatur', ENCRYPTION_DETAILS.signature],
    ['Passwort-Links', ENCRYPTION_DETAILS.keyWrap],
    ['Schlüssel', ENCRYPTION_DETAILS.keyLocation],
    ['Fingerabdruck', <span className="font-mono text-xs">{fingerprint}</span>],
    ['Dokument-ID', <span className="font-mono text-xs">{doc.id}</span>],
    ['Server', <span className="font-mono text-xs">{PLACEHOLDER ? 'Vorschau (lokal, ohne Server)' : SERVER_URL}</span>],
  ]
}

export function InfoPane({ doc, fingerprint, status, versions, onClose }: { doc: DocEntry; fingerprint: string; status: Record<string, string | number>; versions: number; onClose: () => void }) {
  const folder = useIndex((s) => s.folders.find((f) => f.id === doc.folderId))
  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-pane="info">
      <PaneHeader icon={Info} title="Dokumentinfo" onClose={onClose} />
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="flex flex-col gap-6 p-4">
          <section className="flex flex-col gap-3">
            <h3 className="text-[13px] font-semibold">{doc.title}</h3>
            <InfoRows rows={docInfoRows(doc, folder?.name, status, versions)} />
          </section>
          <section className="flex flex-col gap-3">
            <h3 className="flex items-center gap-2 text-[13px] font-semibold">
              <Lock className="size-4" strokeWidth={1.75} /> Verschlüsselung
            </h3>
            <InfoRows rows={encryptionRows(doc, fingerprint)} />
          </section>
        </div>
      </div>
    </div>
  )
}

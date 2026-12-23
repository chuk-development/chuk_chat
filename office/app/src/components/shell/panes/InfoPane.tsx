import { Info, Lock } from 'lucide-react'

import { ENCRYPTION_DETAILS } from '@/integration/crypto'
import { getServerUrl } from '@/integration/sync'
import { appLabel } from '@/lib/apps'
import { formatDateTime, formatRelative, lang, t, useT } from '@/lib/i18n'
import { me } from '@/stores/documents'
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
    [t('info.type'), appLabel(doc.app, lang())],
    [t('info.owner'), doc.owner.id === me().id ? t('common.you') : doc.owner.name],
    [t('info.created'), formatDateTime(doc.createdAt)],
    [t('info.changed'), formatRelative(doc.updatedAt)],
    [t('info.location'), folderName ?? t('nav.home')],
    [t('info.sharing'), doc.members.length + doc.links.length === 0 ? t('info.onlyYou') : t('info.sharingText', { p: doc.members.length, l: doc.links.length })],
    [t('info.versions'), String(versions)],
  ]
  if (status.words !== undefined) rows.push([t('words.words'), String(status.words)])
  if (status.slides !== undefined) rows.push([t('info.slides'), String(status.slides)])
  return rows
}

export function encryptionRows(doc: DocEntry, fingerprint: string): [string, React.ReactNode][] {
  return [
    [t('info.cipher'), ENCRYPTION_DETAILS.cipher],
    [t('info.signature'), ENCRYPTION_DETAILS.signature],
    [t('info.passwordLinks'), t('info.passwordLinksValue')],
    [t('info.key'), t('info.keyLocation')],
    [t('info.fingerprint'), <span className="font-mono text-xs">{fingerprint}</span>],
    [t('info.docId'), <span className="font-mono text-xs">{doc.id}</span>],
    [t('info.server'), <span className="font-mono text-xs">{getServerUrl()}</span>],
  ]
}

export function InfoPane({ doc, fingerprint, status, versions, onClose }: { doc: DocEntry; fingerprint: string; status: Record<string, string | number>; versions: number; onClose: () => void }) {
  const folder = useIndex((s) => s.folders.find((f) => f.id === doc.folderId))
  const tt = useT()
  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-pane="info">
      <PaneHeader icon={Info} title={tt('title.info')} onClose={onClose} />
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="flex flex-col gap-6 p-4">
          <section className="flex flex-col gap-3">
            <h3 className="text-[13px] font-semibold">{doc.title}</h3>
            <InfoRows rows={docInfoRows(doc, folder?.name, status, versions)} />
          </section>
          <section className="flex flex-col gap-3">
            <h3 className="flex items-center gap-2 text-[13px] font-semibold">
              <Lock className="size-4" strokeWidth={1.75} /> {tt('backstage.encryption')}
            </h3>
            <InfoRows rows={encryptionRows(doc, fingerprint)} />
          </section>
        </div>
      </div>
    </div>
  )
}

import { ArrowLeft, CopyPlus, FileDown, FilePlus2, FolderOpen, History, Info, Lock, Printer, Share2, X, type LucideIcon } from 'lucide-react'
import { useEffect, useMemo, useRef, useState } from 'react'
import { useNavigate } from 'react-router'
import { toast } from 'sonner'

import { DocTable } from '@/components/home/DocViews'
import { TemplateGallery } from '@/components/home/TemplateGallery'
import { TemplateThumb } from '@/components/preview/Previews'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { NotAvailableError } from '@/integration/adapter'
import type { AppEditorApi as EditorApi, VersionInfo } from '@/integration/types'
import { APPS, type AppId } from '@/lib/apps'
import { formatDateTime, formatRelative, t as tNow, useLang, useT, type I18nKey } from '@/lib/i18n'
import { findTemplate } from '@/lib/templates'
import { cn } from '@/lib/utils'
import { createDoc, duplicateDoc, flatFolderTree, me, queryDocs, useIndex, type DocEntry } from '@/stores/documents'

import { AppTile, PersonAvatar } from './common'
import { docInfoRows, encryptionRows, InfoRows } from './panes/InfoPane'
import { roleLabel } from './ShareDialog'

export type BackstageSection = 'new' | 'open' | 'info' | 'saveCopy' | 'export' | 'print' | 'share' | 'history'

const NAV: { id: BackstageSection; label: I18nKey; icon: LucideIcon }[] = [
  { id: 'new', label: 'backstage.new', icon: FilePlus2 },
  { id: 'open', label: 'backstage.open', icon: FolderOpen },
  { id: 'info', label: 'backstage.info', icon: Info },
  { id: 'saveCopy', label: 'backstage.saveCopy', icon: CopyPlus },
  { id: 'export', label: 'backstage.export', icon: FileDown },
  { id: 'print', label: 'backstage.print', icon: Printer },
  { id: 'share', label: 'backstage.share', icon: Share2 },
  { id: 'history', label: 'backstage.history', icon: History },
]

/** Format names in the current language. */
const FORMAT_KEY: Record<string, I18nKey> = {
  docx: 'format.docx',
  odt: 'format.odt',
  pdf: 'format.pdf',
  md: 'format.md',
  html: 'format.html',
  txt: 'format.txt',
  xlsx: 'format.xlsx',
  ods: 'format.ods',
  csv: 'format.csv',
  pptx: 'format.pptx',
  odp: 'format.odp',
  png: 'format.png',
}

export function downloadBlob(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = name
  document.body.appendChild(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

export async function exportDoc(api: EditorApi | null, doc: DocEntry, format: string) {
  if (!api) return
  try {
    const blob = await api.exportFile(format)
    downloadBlob(blob, `${doc.title}.${format}`)
    toast.success(tNow('export.done', { format: format.toUpperCase() }))
  } catch (e) {
    if (e instanceof NotAvailableError) toast(tNow('export.soon', { format: format.toUpperCase() }), { description: tNow('export.soonText') })
    else toast.error(tNow('export.failed'), { description: e instanceof Error ? e.message : String(e) })
  }
}

interface Props {
  app: AppId
  doc: DocEntry
  api: EditorApi | null
  status: Record<string, string | number>
  fingerprint: string
  versions: VersionInfo[]
  initial?: BackstageSection
  onClose: () => void
  onShare: () => void
  onHistory: () => void
  onPrint: () => void
}

export function Backstage({ app, doc, api, status, fingerprint, versions, initial = 'info', onClose, onShare, onHistory, onPrint }: Props) {
  const t = useT()
  const lang = useLang()
  const [section, setSection] = useState<BackstageSection>(initial)
  const navigate = useNavigate()
  const docs = useIndex((s) => s.docs)
  const folders = useIndex((s) => s.folders)
  const folder = folders.find((f) => f.id === doc.folderId)
  const [q, setQ] = useState('')
  const [copyName, setCopyName] = useState(t('backstage.copyName', { title: doc.title }))
  const [copyFolder, setCopyFolder] = useState<string>(doc.folderId ?? 'none')
  const ref = useRef<HTMLDivElement>(null)
  const recent = useMemo(() => queryDocs(docs, { view: 'home', search: q }, me().id).slice(0, 12), [docs, q])

  useEffect(() => {
    ref.current?.focus()
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose()
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onClose])

  const create = async (a: AppId, template?: string) => {
    try {
      const d = await createDoc({ app: a, template })
      onClose()
      navigate(`/d/${d.id}`)
    } catch (e) {
      toast.error(t('home.newDocFailed'), { description: e instanceof Error ? e.message : String(e) })
    }
  }

  return (
    <div ref={ref} tabIndex={-1} role="dialog" aria-modal="true" aria-label={t('backstage.file')} className="fixed inset-0 z-40 flex bg-background outline-none max-md:flex-col" data-backstage={section}>
      <nav className="flex w-[240px] shrink-0 flex-col gap-0.5 border-r bg-canvas p-3 max-md:w-full max-md:flex-row max-md:overflow-x-auto max-md:border-r-0 max-md:border-b" aria-label={t('backstage.menu')}>
        <button type="button" onClick={onClose} className="mb-3 flex h-9 items-center gap-2.5 rounded-md px-2.5 text-[13px] font-medium outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring max-md:mb-0" aria-label={t('backstage.backToDoc')}>
          <ArrowLeft className="size-4" strokeWidth={1.75} />
          <span className="max-md:hidden">{t('common.back')}</span>
        </button>
        {NAV.map((n) => (
          <button
            key={n.id}
            type="button"
            data-backstage-nav={n.id}
            aria-current={section === n.id ? 'page' : undefined}
            onClick={() => setSection(n.id)}
            className={cn(
              'flex h-9 shrink-0 items-center gap-2.5 rounded-md px-2.5 text-[13px] whitespace-nowrap outline-none focus-visible:ring-2 focus-visible:ring-ring',
              section === n.id ? 'bg-background font-medium text-foreground shadow-xs ring-1 ring-border' : 'text-muted-foreground hover:bg-accent hover:text-foreground',
            )}
          >
            <n.icon className="size-4" strokeWidth={1.75} />
            {t(n.label)}
          </button>
        ))}
        <div className="mt-auto max-md:hidden" />
        <button type="button" onClick={() => navigate('/')} className="flex h-9 shrink-0 items-center gap-2.5 rounded-md px-2.5 text-[13px] whitespace-nowrap text-muted-foreground outline-none hover:bg-accent hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring">
          <X className="size-4" strokeWidth={1.75} />
          {t('common.close')}
        </button>
      </nav>

      <main className="min-w-0 flex-1 overflow-y-auto">
        <div className="mx-auto flex max-w-[960px] flex-col gap-6 px-10 py-8 max-md:px-4">
          {section === 'new' && (
            <>
              <h1 className="text-xl font-semibold tracking-tight">{t('backstage.new')}</h1>
              <TemplateGallery onCreate={create} initialApp={app} wrap />
            </>
          )}

          {section === 'open' && (
            <>
              <h1 className="text-xl font-semibold tracking-tight">{t('backstage.open')}</h1>
              <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('home.search')} aria-label={t('home.search')} className="h-9 max-w-md text-[13px] md:text-[13px]" />
              <DocTable
                docs={recent}
                meId={me().id}
                compact
                actions={{
                  open: (d) => {
                    onClose()
                    navigate(`/d/${d.id}`)
                  },
                  openNewTab: (d) => window.open(`/d/${d.id}`, '_blank', 'noopener'),
                  rename: () => {},
                  star: () => {},
                  move: () => {},
                  duplicate: () => {},
                  share: () => onShare(),
                  trash: () => {},
                  restore: () => {},
                  deleteForever: () => {},
                }}
              />
            </>
          )}

          {section === 'info' && (
            <>
              <div className="flex items-center gap-3">
                <AppTile icon={APPS[app].icon} app={app} size={36} iconSize={20} />
                <div className="flex min-w-0 flex-col">
                  <h1 className="truncate text-xl font-semibold tracking-tight">{doc.title}</h1>
                  <span className="text-xs text-muted-foreground">{folder ? t('backstage.inFolder', { name: folder.name }) : t('nav.home')} · {t('backstage.changed', { when: formatRelative(doc.updatedAt) })}</span>
                </div>
              </div>
              <div className="grid gap-6 md:grid-cols-[minmax(0,1fr)_280px]">
                <div className="flex flex-col gap-6">
                  <section className="flex flex-col gap-3 rounded-lg border p-5">
                    <h2 className="flex items-center gap-2 text-[13px] font-semibold">
                      <Lock className="size-4" strokeWidth={1.75} /> {t('backstage.encryption')}
                    </h2>
                    <p className="text-xs leading-5 text-muted-foreground">{t('backstage.encryptionText')}</p>
                    <InfoRows rows={encryptionRows(doc, fingerprint)} />
                  </section>
                  <section className="flex flex-col gap-3 rounded-lg border p-5">
                    <h2 className="flex items-center gap-2 text-[13px] font-semibold">
                      <History className="size-4" strokeWidth={1.75} /> {t('backstage.versions')}
                    </h2>
                    <p className="text-xs leading-5 text-muted-foreground">{versions[0] ? t('backstage.versionsText', { n: versions.length, when: formatRelative(versions[0].createdAt) }) : t('backstage.versionsNone')}</p>
                    <Button variant="outline" size="sm" className="h-8 w-fit text-[13px]" onClick={onHistory}>
                      {t('backstage.openHistory')}
                    </Button>
                  </section>
                </div>
                <section className="flex flex-col gap-3">
                  <h2 className="text-[13px] font-semibold">{t('backstage.properties')}</h2>
                  <InfoRows rows={docInfoRows(doc, folder?.name, status, versions.length)} />
                </section>
              </div>
            </>
          )}

          {section === 'saveCopy' && (
            <>
              <h1 className="text-xl font-semibold tracking-tight">{t('backstage.saveCopy')}</h1>
              <section className="flex flex-col gap-3 rounded-lg border p-5">
                <h2 className="text-[13px] font-semibold">{t('backstage.copyInOffice')}</h2>
                <p className="text-xs text-muted-foreground">{t('backstage.copyText')}</p>
                <div className="flex flex-wrap items-center gap-2">
                  <Input value={copyName} onChange={(e) => setCopyName(e.target.value)} aria-label={t('backstage.copyNameLabel')} className="h-9 max-w-sm min-w-60 flex-1 text-[13px] md:text-[13px]" />
                  <Select value={copyFolder} onValueChange={setCopyFolder}>
                    <SelectTrigger className="h-9 w-48 text-[13px]" aria-label={t('nav.folders')}>
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      <SelectItem value="none" className="text-[13px]">
                        {t('nav.home')}
                      </SelectItem>
                      {flatFolderTree(folders).map(({ folder: f, depth }) => (
                        <SelectItem key={f.id} value={f.id} className="text-[13px]">
                          <span style={{ paddingLeft: depth * 12 }}>{f.name}</span>
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                  <Button
                    className="h-9 text-[13px]"
                    onClick={async () => {
                      const c = await duplicateDoc(doc.id, { title: copyName, folderId: copyFolder === 'none' ? null : copyFolder }).catch((e: unknown) => {
                        toast.error(t('home.copyFailed'), { description: e instanceof Error ? e.message : String(e) })
                        return null
                      })
                      if (!c) return
                      toast.success(t('backstage.copySaved', { title: c.title }), { action: { label: t('action.open'), onClick: () => navigate(`/d/${c.id}`) } })
                    }}
                  >
                    {t('backstage.saveCopy')}
                  </Button>
                </div>
              </section>
              <FormatList app={app} onPick={(f) => exportDoc(api, doc, f)} title={t('backstage.downloadAs')} />
            </>
          )}

          {section === 'export' && (
            <>
              <h1 className="text-xl font-semibold tracking-tight">{t('backstage.export')}</h1>
              <p className="-mt-3 text-[13px] text-muted-foreground">{t('backstage.exportText')}</p>
              <FormatList app={app} onPick={(f) => exportDoc(api, doc, f)} />
            </>
          )}

          {section === 'print' && (
            <>
              <h1 className="text-xl font-semibold tracking-tight">{t('backstage.print')}</h1>
              <div className="flex flex-wrap gap-8">
                <div className="overflow-hidden rounded-md border">
                  <TemplateThumb app={app} template={findTemplate(doc.template)} width={320} />
                </div>
                <div className="flex min-w-60 flex-col gap-3">
                  <InfoRows
                    rows={[
                      [t('print.printer'), t('print.systemDialog')],
                      [t('print.what'), app === 'docs' ? t('print.allPages') : app === 'slides' ? t('print.slidePerPage') : t('print.printArea')],
                      [t('print.paper'), app === 'docs' ? t('print.a4Portrait') : t('print.a4Landscape')],
                    ]}
                  />
                  <Button className="mt-2 h-9 w-fit gap-2 text-[13px]" onClick={onPrint} data-print="">
                    <Printer className="size-4" strokeWidth={1.75} /> {t('backstage.print')}
                  </Button>
                  <p className="max-w-xs text-xs leading-5 text-muted-foreground">{t('print.hint')}</p>
                </div>
              </div>
            </>
          )}

          {section === 'share' && (
            <>
              <h1 className="text-xl font-semibold tracking-tight">{t('backstage.share')}</h1>
              <section className="flex flex-col gap-4 rounded-lg border p-5">
                <div className="flex items-center gap-2 text-[13px] font-semibold">{t('share.people')}</div>
                <ul className="flex flex-col gap-2.5">
                  <li className="flex items-center gap-3 text-[13px]">
                    <PersonAvatar name={doc.owner.name} color={doc.owner.color} size={28} />
                    <span className="flex-1">{doc.owner.id === me().id ? t('common.you') : doc.owner.name}</span>
                    <span className="text-muted-foreground">{t('share.owner')}</span>
                  </li>
                  {doc.members.map((m) => (
                    <li key={m.person.id} className="flex items-center gap-3 text-[13px]">
                      <PersonAvatar name={m.person.name} color={m.person.color} size={28} />
                      <span className="flex-1">{m.person.id === me().id ? t('common.you') : m.person.name}</span>
                      <span className="text-muted-foreground">{roleLabel(m.role, t)}</span>
                    </li>
                  ))}
                </ul>
                <div className="text-xs text-muted-foreground">{doc.links.length === 0 ? t('backstage.noLinks') : t('backstage.linksActive', { n: doc.links.length })}</div>
                <Button className="h-9 w-fit gap-2 text-[13px]" onClick={onShare}>
                  <Share2 className="size-4" strokeWidth={1.75} /> {t('backstage.shareButton')}
                </Button>
              </section>
            </>
          )}

          {section === 'history' && (
            <>
              <h1 className="text-xl font-semibold tracking-tight">{t('backstage.history')}</h1>
              <ul className="flex flex-col divide-y rounded-lg border">
                {versions.slice(0, 8).map((v) => (
                  <li key={v.id} className="flex items-center gap-3 px-4 py-3 text-[13px]">
                    <span className="w-36 text-muted-foreground tabular-nums">{formatDateTime(v.createdAt, lang)}</span>
                    <span className="font-medium">{v.author.id === me().id ? t('common.you') : v.author.name}</span>
                    <span className="truncate text-muted-foreground">{v.label ? `${v.label} · ` : ''}{v.summary}</span>
                  </li>
                ))}
              </ul>
              <Button className="h-9 w-fit text-[13px]" onClick={onHistory}>
                {t('backstage.openHistory')}
              </Button>
            </>
          )}
        </div>
      </main>
    </div>
  )
}

function FormatList({ app, onPick, title }: { app: AppId; onPick: (format: string) => void; title?: string }) {
  const t = useT()
  return (
    <section className="flex flex-col gap-3">
      {title && <h2 className="text-[13px] font-semibold">{title}</h2>}
      <div className="grid gap-2 sm:grid-cols-2">
        {APPS[app].exportFormats.map((f) => (
          <button
            key={f}
            type="button"
            data-export={f}
            onClick={() => onPick(f)}
            className="flex h-14 items-center gap-3 rounded-lg border px-4 text-left outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring"
          >
            <span className="flex size-8 items-center justify-center rounded-md bg-muted font-mono text-[10px] font-semibold uppercase">{f}</span>
            <span className="text-[13px]">{FORMAT_KEY[f] ? t(FORMAT_KEY[f]) : f}</span>
          </button>
        ))}
      </div>
    </section>
  )
}

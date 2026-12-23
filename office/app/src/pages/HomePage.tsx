import { FileUp, Folder, LayoutGrid, List, Menu, Search, Settings, Trash2, Upload } from 'lucide-react'
import { useEffect, useMemo, useRef, useState } from 'react'
import { useNavigate, useParams } from 'react-router'
import { toast } from 'sonner'

import { DocGrid, DocTable, type DocActions } from '@/components/home/DocViews'
import { ConfirmDialog, RenameDialog } from '@/components/home/dialogs'
import { BrandMark, NewMenu, Sidebar } from '@/components/home/Sidebar'
import { TemplateGallery } from '@/components/home/TemplateGallery'
import { IconButton, PersonAvatar } from '@/components/shell/common'
import { ShareDialog } from '@/components/shell/ShareDialog'
import { ThemeMenu } from '@/components/shell/ThemeMenu'
import { Button } from '@/components/ui/button'
import { Kbd } from '@/components/ui/kbd'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { Sheet, SheetContent, SheetDescription, SheetTitle } from '@/components/ui/sheet'
import { useLayoutMode } from '@/hooks/useLayoutMode'
import type { AppId } from '@/integration/types'
import { APP_ORDER, APPS, IMPORT_ACCEPT, routeImport } from '@/lib/apps'
import { useT, type I18nKey } from '@/lib/i18n'
import { cn } from '@/lib/utils'
import {
  createDoc,
  deleteForever,
  duplicateDoc,
  emptyTrash,
  importFile,
  me,
  moveToFolder,
  queryDocs,
  renameDoc,
  restoreDoc,
  setStarred,
  trashDoc,
  useIndex,
  type DocEntry,
  type HomeView,
} from '@/stores/documents'
import { updateSettings, useSettings } from '@/stores/settings'

const EMPTY: Record<HomeView, [I18nKey, I18nKey]> = {
  home: ['home.emptyTitle', 'home.emptyText'],
  starred: ['home.emptyStarred', 'home.emptyStarredText'],
  shared: ['home.emptyShared', 'home.emptySharedText'],
  trash: ['home.emptyTrash', 'home.emptyTrashText'],
  folder: ['home.emptyFolder', 'home.emptyText'],
}

/** Read files, route each to its editor, create the documents. Returns the created entries. */
export async function importFiles(files: File[], folderId: string | null = null): Promise<DocEntry[]> {
  const out: DocEntry[] = []
  for (const f of files) {
    const route = routeImport(f.name)
    if (!route) {
      toast.error(`${f.name}: Format nicht unterstützt`, { description: 'Möglich sind docx, xlsx, pptx, odt, ods, odp, csv und md.' })
      continue
    }
    const data = await f.arrayBuffer()
    out.push(await importFile({ name: f.name, data }, route, folderId))
  }
  return out
}

export function HomePage({ view }: { view: HomeView }) {
  const t = useT()
  const navigate = useNavigate()
  const { folderId } = useParams()
  const mode = useLayoutMode()
  const loaded = useIndex((s) => s.loaded)
  const docs = useIndex((s) => s.docs)
  const folders = useIndex((s) => s.folders)
  const homeView = useSettings((s) => s.homeView)
  const user = useSettings((s) => s.user)
  const [search, setSearch] = useState('')
  const [type, setType] = useState<AppId | 'all'>('all')
  const [owner, setOwner] = useState<'any' | 'me' | 'others'>('any')
  const [renaming, setRenaming] = useState<DocEntry | null>(null)
  const [sharing, setSharing] = useState<string | null>(null)
  const [deleting, setDeleting] = useState<DocEntry | null>(null)
  const [emptying, setEmptying] = useState(false)
  const [navOpen, setNavOpen] = useState(false)
  const [dragging, setDragging] = useState(false)
  const fileRef = useRef<HTMLInputElement>(null)
  const searchRef = useRef<HTMLInputElement>(null)

  const folder = folders.find((f) => f.id === folderId)
  const list = useMemo(() => queryDocs(docs, { view, folderId: folderId ?? null, search, type, owner }, me().id), [docs, view, folderId, search, type, owner])

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement
      const typing = target.closest('input,textarea,[contenteditable=true]')
      if ((e.key === '/' && !typing) || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'f')) {
        e.preventDefault()
        searchRef.current?.focus()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [])

  const create = async (app: AppId, template?: string) => {
    try {
      const d = await createDoc({ app, template, folderId: view === 'folder' ? (folderId ?? null) : null })
      navigate(`/d/${d.id}`)
    } catch (e) {
      toast.error('Neues Dokument', { description: e instanceof Error ? e.message : String(e) })
    }
  }

  const runImport = async (files: File[]) => {
    let created: Awaited<ReturnType<typeof importFiles>>
    try {
      created = await importFiles(files, view === 'folder' ? (folderId ?? null) : null)
    } catch (e) {
      return void toast.error('Import', { description: e instanceof Error ? e.message : String(e) })
    }
    if (created.length === 1) navigate(`/d/${created[0].id}`)
    else if (created.length > 1) toast.success(`${created.length} Dateien importiert`)
  }

  const actions: DocActions = {
    open: (d) => (d.trashedAt == null ? navigate(`/d/${d.id}`) : setDeleting(d)),
    openNewTab: (d) => window.open(`/d/${d.id}`, '_blank', 'noopener'),
    rename: (d) => setRenaming(d),
    star: (d, on) => void setStarred(d.id, on),
    move: async (d, f) => {
      await moveToFolder(d.id, f)
      toast(`Verschoben nach ${f ? (folders.find((x) => x.id === f)?.name ?? '') : 'Start'}`)
    },
    duplicate: async (d) => {
      try {
        const c = await duplicateDoc(d.id)
        toast.success(`„${c.title}“ erstellt`)
      } catch (e) {
        toast.error('Kopie', { description: e instanceof Error ? e.message : String(e) })
      }
    },
    share: (d) => setSharing(d.id),
    trash: async (d) => {
      await trashDoc(d.id)
      toast(`„${d.title}“ in den Papierkorb verschoben`, { action: { label: 'Rückgängig', onClick: () => void restoreDoc(d.id) } })
    },
    restore: async (d) => {
      await restoreDoc(d.id)
      toast(`„${d.title}“ wiederhergestellt`)
    },
    deleteForever: (d) => setDeleting(d),
  }

  const heading =
    view === 'folder' ? (folder?.name ?? t('nav.folders')) : view === 'starred' ? t('nav.starred') : view === 'shared' ? t('nav.shared') : view === 'trash' ? t('nav.trash') : t('home.recent')
  const [emptyTitle, emptyText] = search || type !== 'all' || owner !== 'any' ? (['home.emptySearch', 'home.emptySearchText'] as [I18nKey, I18nKey]) : EMPTY[view]
  const phone = mode === 'phone'
  const showSidebar = typeof window !== 'undefined' && window.innerWidth >= 1024

  return (
    <div
      className="relative flex h-full min-h-0 bg-background"
      data-page="home"
      onDragOver={(e) => {
        if (e.dataTransfer.types.includes('Files')) {
          e.preventDefault()
          setDragging(true)
        }
      }}
      onDragLeave={(e) => {
        if (e.currentTarget === e.target || !e.currentTarget.contains(e.relatedTarget as Node)) setDragging(false)
      }}
      onDrop={(e) => {
        e.preventDefault()
        setDragging(false)
        void runImport([...e.dataTransfer.files])
      }}
    >
      {showSidebar ? (
        <Sidebar onCreate={(a) => create(a)} onImport={() => fileRef.current?.click()} />
      ) : (
        <Sheet open={navOpen} onOpenChange={setNavOpen}>
          <SheetContent side="left" className="w-[264px] p-0 sm:max-w-[264px]">
            <SheetTitle className="sr-only">Navigation</SheetTitle>
            <SheetDescription className="sr-only">Bereiche und Ordner</SheetDescription>
            <Sidebar className="h-full w-full border-r-0" onCreate={(a) => create(a)} onImport={() => fileRef.current?.click()} onNavigate={() => setNavOpen(false)} />
          </SheetContent>
        </Sheet>
      )}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="flex h-14 shrink-0 items-center gap-3 border-b px-4 lg:px-6">
          {!showSidebar && (
            <>
              <IconButton icon={Menu} label="Navigation öffnen" size={32} onClick={() => setNavOpen(true)} />
              {!phone && <BrandMark className="mr-2" />}
            </>
          )}
          <div className={cn('flex h-9 min-w-0 flex-1 items-center gap-2 rounded-md border bg-background pr-1.5 pl-2.5 text-muted-foreground shadow-xs focus-within:border-ring dark:bg-input/30', !phone && 'max-w-[560px]')}>
            <Search className="size-4 shrink-0" strokeWidth={1.75} />
            <input
              ref={searchRef}
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              aria-label={t('home.search')}
              placeholder={t('home.search')}
              type="search"
              className="h-full min-w-0 flex-1 bg-transparent text-[13px] text-foreground outline-none placeholder:text-muted-foreground [&::-webkit-search-cancel-button]:hidden"
            />
            {!phone && <Kbd className="h-5 border bg-muted px-1.5 font-sans text-[11px]">/</Kbd>}
          </div>
          <div className="ml-auto flex items-center gap-1">
            {phone && (
              <NewMenu onCreate={(a) => create(a)} onImport={() => fileRef.current?.click()} onNewFolder={() => navigate('/')}>
                <Button size="sm" className="h-8 px-3 text-[13px]">
                  {t('home.new')}
                </Button>
              </NewMenu>
            )}
            <ThemeMenu />
            {!phone && <IconButton icon={Settings} label={t('nav.settings')} size={32} onClick={() => navigate('/settings')} />}
            <span className="ml-1.5 inline-flex" title={user.name}>
              <PersonAvatar name={user.name === 'Du' ? 'Du' : user.name} color={user.color} size={30} />
            </span>
          </div>
        </header>

        <main className="min-h-0 flex-1 overflow-y-auto" id="main">
          <div className={cn('mx-auto flex w-full max-w-[1180px] flex-col gap-8 py-6', phone ? 'px-4' : 'px-6 lg:px-10')}>
            {view === 'home' && !search && (
              <section aria-labelledby="create-h" className="flex flex-col gap-3">
                <h1 id="create-h" className="text-[15px] font-semibold">
                  {t('home.create')}
                </h1>
                <TemplateGallery onCreate={create} cardWidth={phone ? 132 : 124} />
              </section>
            )}

            <section aria-labelledby="files-h" className="flex flex-col gap-3">
              <div className="flex flex-wrap items-center gap-2">
                <h2 id="files-h" className="mr-auto flex items-center gap-2 text-[15px] font-semibold">
                  {view === 'folder' && <Folder className="size-4" strokeWidth={1.75} />}
                  {view === 'trash' && <Trash2 className="size-4" strokeWidth={1.75} />}
                  {heading}
                </h2>
                {view !== 'trash' && (
                  <>
                    <Select value={type} onValueChange={(v) => setType(v as AppId | 'all')}>
                      <SelectTrigger size="sm" aria-label={t('home.type')} className="h-8 w-[150px] text-[13px] shadow-none">
                        <SelectValue />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="all" className="text-[13px]">
                          {t('home.typeAll')}
                        </SelectItem>
                        {APP_ORDER.map((a) => (
                          <SelectItem key={a} value={a} className="text-[13px]">
                            {APPS[a].label === 'Dokument' ? 'Dokumente' : APPS[a].label === 'Tabelle' ? 'Tabellen' : 'Präsentationen'}
                          </SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                    {!phone && (
                      <Select value={owner} onValueChange={(v) => setOwner(v as typeof owner)}>
                        <SelectTrigger size="sm" aria-label={t('home.owner')} className="h-8 w-[150px] text-[13px] shadow-none">
                          <SelectValue />
                        </SelectTrigger>
                        <SelectContent>
                          <SelectItem value="any" className="text-[13px]">
                            {t('home.ownerAny')}
                          </SelectItem>
                          <SelectItem value="me" className="text-[13px]">
                            {t('home.ownerMe')}
                          </SelectItem>
                          <SelectItem value="others" className="text-[13px]">
                            {t('home.ownerOthers')}
                          </SelectItem>
                        </SelectContent>
                      </Select>
                    )}
                    <div role="radiogroup" aria-label="Ansicht" className="flex items-center rounded-md border p-0.5">
                      <IconButton icon={List} label={t('home.list')} size={26} iconSize={15} active={homeView === 'list'} role="radio" aria-checked={homeView === 'list'} onClick={() => updateSettings({ homeView: 'list' })} />
                      <IconButton icon={LayoutGrid} label={t('home.grid')} size={26} iconSize={15} active={homeView === 'grid'} role="radio" aria-checked={homeView === 'grid'} onClick={() => updateSettings({ homeView: 'grid' })} />
                    </div>
                    <Button variant="outline" size="sm" className="h-8 gap-1.5 px-3 text-[13px]" onClick={() => fileRef.current?.click()} data-import-button="">
                      <Upload className="size-4" strokeWidth={1.75} />
                      {t('home.import')}
                    </Button>
                  </>
                )}
                {view === 'trash' && list.length > 0 && (
                  <Button variant="outline" size="sm" className="h-8 gap-1.5 px-3 text-[13px]" onClick={() => setEmptying(true)}>
                    <Trash2 className="size-4" strokeWidth={1.75} />
                    {t('home.emptyTrashButton')}
                  </Button>
                )}
              </div>
              {view === 'trash' && list.length > 0 && <p className="text-xs text-muted-foreground">{t('home.trashNote')}</p>}

              {!loaded ? (
                <div className="flex flex-col gap-2" aria-busy="true">
                  {[0, 1, 2].map((i) => (
                    <div key={i} className="h-12 animate-pulse rounded-md bg-muted/60" />
                  ))}
                </div>
              ) : list.length === 0 ? (
                <div className="flex flex-col items-center gap-2 rounded-lg border border-dashed px-6 py-14 text-center" data-empty="">
                  <span className="mb-1 flex size-10 items-center justify-center rounded-full bg-muted">
                    <FileUp className="size-5 text-muted-foreground" strokeWidth={1.75} />
                  </span>
                  <div className="text-[13px] font-medium">{t(emptyTitle)}</div>
                  <div className="max-w-sm text-xs leading-5 text-muted-foreground">{t(emptyText)}</div>
                </div>
              ) : homeView === 'grid' && view !== 'trash' ? (
                <DocGrid docs={list} actions={actions} meId={me().id} />
              ) : (
                <DocTable docs={list} actions={actions} meId={me().id} compact={phone || mode === 'tablet'} />
              )}
            </section>
          </div>
        </main>
      </div>

      <input
        ref={fileRef}
        type="file"
        multiple
        accept={IMPORT_ACCEPT}
        className="hidden"
        data-import-input=""
        onChange={(e) => {
          const files = [...(e.target.files ?? [])]
          e.target.value = ''
          void runImport(files)
        }}
      />

      {dragging && (
        <div className="pointer-events-none absolute inset-3 z-50 flex items-center justify-center rounded-xl border-2 border-dashed border-ring bg-background/90">
          <div className="flex flex-col items-center gap-2 text-center">
            <Upload className="size-6" strokeWidth={1.75} />
            <div className="text-[13px] font-medium">Dateien hier ablegen</div>
            <div className="text-xs text-muted-foreground">docx, xlsx, pptx, odt, ods, odp, csv, md</div>
          </div>
        </div>
      )}

      <RenameDialog
        open={!!renaming}
        initial={renaming?.title ?? ''}
        onOpenChange={(o) => !o && setRenaming(null)}
        onSave={async (v) => {
          if (renaming) await renameDoc(renaming.id, v)
          setRenaming(null)
        }}
      />
      <ShareDialog docId={sharing} open={!!sharing} onOpenChange={(o) => !o && setSharing(null)} />
      <ConfirmDialog
        open={!!deleting}
        onOpenChange={(o) => !o && setDeleting(null)}
        title="Endgültig löschen?"
        text={`„${deleting?.title ?? ''}“ wird von diesem Gerät und vom Server gelöscht. Das lässt sich nicht rückgängig machen.`}
        confirm={t('action.deleteForever')}
        destructive
        onConfirm={async () => {
          if (deleting) await deleteForever(deleting.id)
          setDeleting(null)
        }}
      />
      <ConfirmDialog
        open={emptying}
        onOpenChange={setEmptying}
        title="Papierkorb leeren?"
        text="Alle Dateien im Papierkorb werden endgültig gelöscht."
        confirm={t('home.emptyTrashButton')}
        destructive
        onConfirm={async () => {
          await emptyTrash()
          setEmptying(false)
        }}
      />
    </div>
  )
}

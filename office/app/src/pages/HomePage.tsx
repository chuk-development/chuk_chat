import { ArrowDownUp, ChevronRight, FileUp, Folder, FolderPlus, LayoutGrid, LayoutTemplate, List, Menu, RotateCcw, Search, Settings, Star, StarOff, Trash2, Upload, X } from 'lucide-react'
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { toast } from 'sonner'

import { DocGrid, DocTable, MoveSubmenu, type DocActions, type Selection } from '@/components/home/DocViews'
import { ConfirmDialog, RenameDialog } from '@/components/home/dialogs'
import { BrandMark, DND_DOCS, folderEdit, NewMenu, Sidebar } from '@/components/home/Sidebar'
import { CategoryChips, TemplateGallery } from '@/components/home/TemplateGallery'
import { IconButton, PersonAvatar } from '@/components/shell/common'
import { NotificationBell } from '@/components/shell/NotificationBell'
import { ShareDialog } from '@/components/shell/ShareDialog'
import { ThemeMenu } from '@/components/shell/ThemeMenu'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuLabel, DropdownMenuRadioGroup, DropdownMenuRadioItem, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { Kbd } from '@/components/ui/kbd'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { Sheet, SheetContent, SheetDescription, SheetTitle } from '@/components/ui/sheet'
import { useLayoutMode } from '@/hooks/useLayoutMode'
import { offlineStates, type OfflineState } from '@/integration/offline'
import type { AppId } from '@/integration/types'
import { APP_ORDER, IMPORT_ACCEPT, routeImport } from '@/lib/apps'
import { t as tNow, useT, type I18nKey } from '@/lib/i18n'
import type { TemplateCategory } from '@/lib/templates'
import { cn } from '@/lib/utils'
import {
  bulkDeleteForever,
  bulkMove,
  bulkRestore,
  bulkStar,
  bulkTrash,
  childFolders,
  createDoc,
  createFolder,
  duplicateDoc,
  emptyTrash,
  folderPath,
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
  type SortKey,
} from '@/stores/documents'
import { loadNotifications } from '@/stores/notifications'
import { settingsStore, updateSettings, useSettings } from '@/stores/settings'

export type HomeRoute = HomeView | 'templates'

const EMPTY: Record<HomeView, [I18nKey, I18nKey]> = {
  home: ['home.emptyTitle', 'home.emptyText'],
  recent: ['home.emptyRecent', 'home.emptyRecentText'],
  starred: ['home.emptyStarred', 'home.emptyStarredText'],
  shared: ['home.emptyShared', 'home.emptySharedText'],
  trash: ['home.emptyTrash', 'home.emptyTrashText'],
  folder: ['home.emptyFolder', 'home.emptyText'],
}

const SORTS: { key: SortKey; label: I18nKey }[] = [
  { key: 'updated', label: 'home.sortUpdated' },
  { key: 'opened', label: 'home.sortOpened' },
  { key: 'created', label: 'home.sortCreated' },
  { key: 'name', label: 'home.sortName' },
  { key: 'owner', label: 'home.sortOwner' },
]

/** Read files, route each to its editor, create the documents. Returns the created entries. */
export async function importFiles(files: File[], folderId: string | null = null): Promise<DocEntry[]> {
  const out: DocEntry[] = []
  for (const f of files) {
    const route = routeImport(f.name)
    if (!route) {
      toast.error(tNow('import.unsupported', { name: f.name }), { description: tNow('import.unsupportedText') })
      continue
    }
    const data = await f.arrayBuffer()
    out.push(await importFile({ name: f.name, data }, route, folderId))
  }
  return out
}

/** Selection of rows: click with Ctrl, Shift for a range, Space on a focused row. */
function useSelection(list: DocEntry[]): Selection & { clear: () => void } {
  const [ids, setIds] = useState<Set<string>>(new Set())
  const anchor = useRef<string | null>(null)
  // Drop ids that left the list (deleted, moved, filtered).
  useEffect(() => {
    setIds((cur) => {
      const keep = new Set([...cur].filter((id) => list.some((d) => d.id === id)))
      return keep.size === cur.size ? cur : keep
    })
  }, [list])
  return {
    ids,
    toggle(id, range) {
      setIds((cur) => {
        const next = new Set(cur)
        if (range && anchor.current) {
          const a = list.findIndex((d) => d.id === anchor.current)
          const b = list.findIndex((d) => d.id === id)
          if (a >= 0 && b >= 0) {
            for (const d of list.slice(Math.min(a, b), Math.max(a, b) + 1)) next.add(d.id)
            return next
          }
        }
        if (next.has(id)) next.delete(id)
        else next.add(id)
        anchor.current = id
        return next
      })
    },
    setAll(on) {
      setIds(on ? new Set(list.map((d) => d.id)) : new Set())
    },
    clear() {
      setIds(new Set())
    },
  }
}

/** Offline state of the listed documents (re-read when the list changes and on focus). */
function useOfflineStates(ids: string[]): Record<string, OfflineState> {
  const [map, setMap] = useState<Record<string, OfflineState>>({})
  const key = ids.join(',')
  useEffect(() => {
    let alive = true
    const read = () => void offlineStates(ids).then((m) => alive && setMap(m))
    read()
    window.addEventListener('focus', read)
    // Changes reach the server in the background: read the small state rows again now and then.
    const timer = setInterval(read, 15_000)
    return () => {
      alive = false
      clearInterval(timer)
      window.removeEventListener('focus', read)
    }
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  return map
}

export function HomePage({ view: route }: { view: HomeRoute }) {
  const t = useT()
  const navigate = useNavigate()
  const { folderId } = useParams()
  const mode = useLayoutMode()
  const loaded = useIndex((s) => s.loaded)
  const docs = useIndex((s) => s.docs)
  const folders = useIndex((s) => s.folders)
  const homeView = useSettings((s) => s.homeView)
  const homeSort = useSettings((s) => s.homeSort)
  const user = useSettings((s) => s.user)
  const [search, setSearch] = useState('')
  const [type, setType] = useState<AppId | 'all'>('all')
  const [owner, setOwner] = useState<'any' | 'me' | 'others'>('any')
  const [category, setCategory] = useState<TemplateCategory | 'all'>('all')
  const [renaming, setRenaming] = useState<DocEntry | null>(null)
  const [sharing, setSharing] = useState<string | null>(null)
  const [deleting, setDeleting] = useState<DocEntry[] | null>(null)
  const [emptying, setEmptying] = useState(false)
  const [navOpen, setNavOpen] = useState(false)
  const [dragging, setDragging] = useState(false)
  const fileRef = useRef<HTMLInputElement>(null)
  const searchRef = useRef<HTMLInputElement>(null)
  const view: HomeView = route === 'templates' ? 'home' : route

  useEffect(() => loadNotifications(user.id), [user.id])

  const folder = folders.find((f) => f.id === folderId)
  const crumbs = view === 'folder' ? folderPath(folders, folderId) : []
  const subfolders = view === 'folder' ? childFolders(folders, folderId ?? null) : []
  const list = useMemo(
    () => queryDocs(docs, { view, folderId: folderId ?? null, search, type, owner, ...(homeSort && view !== 'trash' ? { sort: homeSort.key, dir: homeSort.dir } : {}) }, me().id),
    [docs, view, folderId, search, type, owner, homeSort],
  )
  const selection = useSelection(list)
  const offline = useOfflineStates(useMemo(() => list.map((d) => d.id), [list]))

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement
      const typing = target.closest('input,textarea,[contenteditable=true]')
      if ((e.key === '/' && !typing) || ((e.ctrlKey || e.metaKey) && (e.key.toLowerCase() === 'f' || e.key.toLowerCase() === 'k'))) {
        e.preventDefault()
        searchRef.current?.focus()
      }
      if (e.key === 'Escape' && !typing && selection.ids.size) selection.clear()
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [selection])

  const create = async (app: AppId, template?: string) => {
    try {
      const d = await createDoc({ app, template, folderId: view === 'folder' ? (folderId ?? null) : null })
      navigate(`/d/${d.id}`)
    } catch (e) {
      toast.error(t('home.newDocFailed'), { description: e instanceof Error ? e.message : String(e) })
    }
  }

  const runImport = async (files: File[]) => {
    let created: Awaited<ReturnType<typeof importFiles>>
    try {
      created = await importFiles(files, view === 'folder' ? (folderId ?? null) : null)
    } catch (e) {
      return void toast.error(t('home.import'), { description: e instanceof Error ? e.message : String(e) })
    }
    if (created.length === 1) navigate(`/d/${created[0].id}`)
    else if (created.length > 1) toast.success(t('import.many', { n: created.length }))
  }

  const folderName = useCallback((id: string | null) => (id ? (folders.find((x) => x.id === id)?.name ?? '') : t('nav.home')), [folders, t])

  const actions: DocActions = {
    open: (d) => (d.trashedAt == null ? navigate(`/d/${d.id}`) : setDeleting([d])),
    openNewTab: (d) => window.open(`/d/${d.id}`, '_blank', 'noopener'),
    rename: (d) => setRenaming(d),
    star: (d, on) => void setStarred(d.id, on),
    move: async (d, f) => {
      await moveToFolder(d.id, f)
      toast(t('home.movedTo', { folder: folderName(f) }))
    },
    duplicate: async (d) => {
      try {
        const c = await duplicateDoc(d.id)
        toast.success(t('home.copied', { title: c.title }))
      } catch (e) {
        toast.error(t('home.copyFailed'), { description: e instanceof Error ? e.message : String(e) })
      }
    },
    share: (d) => setSharing(d.id),
    trash: async (d) => {
      await trashDoc(d.id)
      toast(t('home.trashed', { title: d.title }), { action: { label: t('common.undo'), onClick: () => void restoreDoc(d.id) } })
    },
    restore: async (d) => {
      await restoreDoc(d.id)
      toast(t('home.restored', { title: d.title }))
    },
    deleteForever: (d) => setDeleting([d]),
  }

  const selected = list.filter((d) => selection.ids.has(d.id))
  const bulk = {
    star: async (on: boolean) => {
      await bulkStar(selected.map((d) => d.id), on)
      selection.clear()
    },
    move: async (f: string | null) => {
      await bulkMove(selected.map((d) => d.id), f)
      toast(t('home.movedN', { n: selected.length, folder: folderName(f) }))
      selection.clear()
    },
    trash: async () => {
      const ids = selected.map((d) => d.id)
      await bulkTrash(ids)
      selection.clear()
      toast(t('home.trashedN', { n: ids.length }), { action: { label: t('common.undo'), onClick: () => void bulkRestore(ids) } })
    },
    restore: async () => {
      await bulkRestore(selected.map((d) => d.id))
      selection.clear()
    },
  }

  const onSort = (k: SortKey) => {
    const cur = homeSort
    const dir = cur?.key === k ? (cur.dir === 'asc' ? 'desc' : 'asc') : k === 'name' || k === 'owner' ? 'asc' : 'desc'
    updateSettings({ homeSort: { key: k, dir } })
  }

  const heading =
    route === 'templates'
      ? t('home.templates')
      : view === 'folder'
        ? (folder?.name ?? t('nav.folders'))
        : view === 'starred'
          ? t('nav.starred')
          : view === 'shared'
            ? t('nav.shared')
            : view === 'trash'
              ? t('nav.trash')
              : view === 'recent'
                ? t('nav.recent')
                : t('home.allFiles')
  const [emptyTitle, emptyText] = search || type !== 'all' || owner !== 'any' ? (['home.emptySearch', 'home.emptySearchText'] as [I18nKey, I18nKey]) : EMPTY[view]
  const phone = mode === 'phone'
  const showSidebar = typeof window !== 'undefined' && window.innerWidth >= 1024
  const selecting = selection.ids.size > 0

  return (
    <div
      className="relative flex h-full min-h-0 bg-background"
      data-page="home"
      data-view={route}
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
        if (!e.dataTransfer.types.includes('Files')) return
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
            <SheetTitle className="sr-only">{t('nav.label')}</SheetTitle>
            <SheetDescription className="sr-only">{t('nav.labelText')}</SheetDescription>
            <Sidebar className="h-full w-full border-r-0" onCreate={(a) => create(a)} onImport={() => fileRef.current?.click()} onNavigate={() => setNavOpen(false)} />
          </SheetContent>
        </Sheet>
      )}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="flex h-14 shrink-0 items-center gap-3 border-b px-4 lg:px-6">
          {!showSidebar && (
            <>
              <IconButton icon={Menu} label={t('nav.open')} size={32} onClick={() => setNavOpen(true)} />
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
              <NewMenu
                onCreate={(a) => create(a)}
                onImport={() => fileRef.current?.click()}
                onNewFolder={async () => {
                  const f = await createFolder(t('nav.newFolder'), view === 'folder' ? (folderId ?? null) : null)
                  folderEdit.set({ id: f.id })
                  navigate(`/folder/${f.id}`)
                }}
              >
                <Button size="sm" className="h-8 px-3 text-[13px]">
                  {t('home.new')}
                </Button>
              </NewMenu>
            )}
            <NotificationBell size={32} />
            <ThemeMenu />
            {!phone && <IconButton icon={Settings} label={t('nav.settings')} size={32} onClick={() => navigate('/settings')} />}
            <span className="ml-1.5 inline-flex" title={user.name}>
              <PersonAvatar name={user.name} color={user.color} size={30} />
            </span>
          </div>
        </header>

        <main className="min-h-0 flex-1 overflow-y-auto" id="main">
          <div className={cn('mx-auto flex w-full max-w-[1180px] flex-col gap-8 py-6', phone ? 'px-4' : 'px-6 lg:px-10')}>
            {route === 'templates' ? (
              <section aria-labelledby="tpl-h" className="flex flex-col gap-4" data-templates-page="">
                <h1 id="tpl-h" className="flex items-center gap-2 text-[15px] font-semibold">
                  <LayoutTemplate className="size-4" strokeWidth={1.75} />
                  {t('home.templates')}
                </h1>
                <CategoryChips value={category} onChange={setCategory} />
                <TemplateGallery onCreate={create} wrap cardWidth={phone ? 150 : 180} category={category} />
              </section>
            ) : (
              <>
                {view === 'home' && !search && (
                  <section aria-labelledby="create-h" className="flex flex-col gap-3">
                    <div className="flex items-center justify-between gap-3">
                      <h1 id="create-h" className="text-[15px] font-semibold">
                        {t('home.create')}
                      </h1>
                      <Button asChild variant="ghost" size="sm" className="h-7 gap-1 px-2 text-[13px] text-muted-foreground">
                        <Link to="/templates" data-all-templates="">
                          {t('home.allTemplates')}
                          <ChevronRight className="size-4" strokeWidth={1.75} />
                        </Link>
                      </Button>
                    </div>
                    <TemplateGallery onCreate={create} cardWidth={phone ? 132 : 124} />
                  </section>
                )}

                <section aria-labelledby="files-h" className="flex flex-col gap-3">
                  {view === 'folder' && crumbs.length > 1 && (
                    <nav aria-label={t('home.breadcrumb')} className="-mb-1 flex flex-wrap items-center gap-1 text-xs text-muted-foreground" data-breadcrumb="">
                      {crumbs.slice(0, -1).map((c) => (
                        <span key={c.id} className="flex items-center gap-1">
                          <Link to={`/folder/${c.id}`} className="rounded-sm hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none">
                            {c.name}
                          </Link>
                          <ChevronRight className="size-3" strokeWidth={1.75} />
                        </span>
                      ))}
                    </nav>
                  )}
                  {selecting ? (
                    <div className="flex h-9 flex-wrap items-center gap-1 rounded-md border bg-muted/60 px-2" role="toolbar" aria-label={t('home.bulkToolbar')} data-bulk-bar="">
                      <IconButton icon={X} label={t('home.clearSelection')} size={28} onClick={() => selection.clear()} />
                      <span className="mr-2 text-[13px] font-medium tabular-nums" data-selected-count={selection.ids.size}>
                        {t('home.selected', { n: selection.ids.size })}
                      </span>
                      {view === 'trash' ? (
                        <>
                          <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-[13px]" onClick={bulk.restore}>
                            <RotateCcw className="size-4" strokeWidth={1.75} /> {t('action.restore')}
                          </Button>
                          <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-[13px] text-destructive hover:text-destructive" onClick={() => setDeleting(selected)}>
                            <Trash2 className="size-4" strokeWidth={1.75} /> {t('action.deleteForever')}
                          </Button>
                        </>
                      ) : (
                        <>
                          <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-[13px]" onClick={() => bulk.star(!selected.every((d) => d.starred))} data-bulk="star">
                            {selected.every((d) => d.starred) ? <StarOff className="size-4" strokeWidth={1.75} /> : <Star className="size-4" strokeWidth={1.75} />}
                            {selected.every((d) => d.starred) ? t('action.unstar') : t('action.star')}
                          </Button>
                          <DropdownMenu>
                            <DropdownMenuTrigger asChild>
                              <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-[13px]" data-bulk="move">
                                <Folder className="size-4" strokeWidth={1.75} /> {t('action.move')}
                              </Button>
                            </DropdownMenuTrigger>
                            <DropdownMenuContent align="start" className="w-56">
                              <MoveSubmenu onMove={bulk.move} />
                            </DropdownMenuContent>
                          </DropdownMenu>
                          <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-[13px] text-destructive hover:text-destructive" onClick={bulk.trash} data-bulk="trash">
                            <Trash2 className="size-4" strokeWidth={1.75} /> {t('action.delete')}
                          </Button>
                        </>
                      )}
                    </div>
                  ) : (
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
                                  {t(a === 'docs' ? 'home.typeDocs' : a === 'sheets' ? 'home.typeSheets' : 'home.typeSlides')}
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
                          <DropdownMenu>
                            <DropdownMenuTrigger asChild>
                              <span className="inline-flex">
                                <IconButton icon={ArrowDownUp} label={t('home.sort')} size={32} data-sort-menu="" />
                              </span>
                            </DropdownMenuTrigger>
                            <DropdownMenuContent align="end" className="w-56">
                              <DropdownMenuLabel className="text-xs font-normal text-muted-foreground">{t('home.sort')}</DropdownMenuLabel>
                              <DropdownMenuRadioGroup value={homeSort?.key ?? 'default'} onValueChange={(v) => (v === 'default' ? updateSettings({ homeSort: null }) : onSort(v as SortKey))}>
                                <DropdownMenuRadioItem value="default" className="text-[13px]">
                                  {t('home.sortDefault')}
                                </DropdownMenuRadioItem>
                                {SORTS.map((s) => (
                                  <DropdownMenuRadioItem key={s.key} value={s.key} className="text-[13px]" data-sort-option={s.key}>
                                    {t(s.label)}
                                  </DropdownMenuRadioItem>
                                ))}
                              </DropdownMenuRadioGroup>
                              {homeSort && (
                                <>
                                  <DropdownMenuSeparator />
                                  <DropdownMenuRadioGroup value={homeSort.dir} onValueChange={(v) => updateSettings({ homeSort: { key: homeSort.key, dir: v as 'asc' | 'desc' } })}>
                                    <DropdownMenuRadioItem value="asc" className="text-[13px]">
                                      {t('home.sortAsc')}
                                    </DropdownMenuRadioItem>
                                    <DropdownMenuRadioItem value="desc" className="text-[13px]">
                                      {t('home.sortDesc')}
                                    </DropdownMenuRadioItem>
                                  </DropdownMenuRadioGroup>
                                </>
                              )}
                            </DropdownMenuContent>
                          </DropdownMenu>
                          <div role="radiogroup" aria-label={t('home.viewMode')} className="flex items-center rounded-md border p-0.5">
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
                  )}
                  {view === 'trash' && list.length > 0 && <p className="text-xs text-muted-foreground">{t('home.trashNote')}</p>}

                  {view === 'folder' && (subfolders.length > 0 || !search) && (
                    <div className="flex flex-wrap gap-2" aria-label={t('home.subfolders')} data-subfolders="">
                      {subfolders.map((f) => (
                        <SubfolderChip key={f.id} id={f.id} name={f.name} count={docs.filter((d) => d.folderId === f.id && d.trashedAt == null).length} />
                      ))}
                      <Button
                        variant="ghost"
                        size="sm"
                        className="h-9 gap-1.5 px-3 text-[13px] text-muted-foreground"
                        onClick={async () => {
                          const f = await createFolder(t('nav.newFolder'), folderId ?? null)
                          folderEdit.set({ id: f.id })
                          updateSettings({ openFolders: [...new Set([...settingsStore.get().openFolders, folderId!])] })
                          navigate(`/folder/${f.id}`)
                        }}
                      >
                        <FolderPlus className="size-4" strokeWidth={1.75} />
                        {t('nav.newSubfolder')}
                      </Button>
                    </div>
                  )}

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
                    <DocGrid docs={list} actions={actions} meId={me().id} offline={offline} selection={selection} />
                  ) : (
                    <DocTable docs={list} actions={actions} meId={me().id} compact={phone || mode === 'tablet'} selection={selection} offline={offline} sort={view === 'trash' ? null : homeSort} onSort={view === 'trash' ? undefined : onSort} />
                  )}
                </section>
              </>
            )}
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
            <div className="text-[13px] font-medium">{t('home.dropHere')}</div>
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
        title={t('home.deleteForeverTitle')}
        text={deleting && deleting.length > 1 ? t('home.deleteForeverManyText', { n: deleting.length }) : t('home.deleteForeverText', { title: deleting?.[0]?.title ?? '' })}
        confirm={t('action.deleteForever')}
        destructive
        onConfirm={async () => {
          if (deleting) await bulkDeleteForever(deleting.map((d) => d.id))
          selection.clear()
          setDeleting(null)
        }}
      />
      <ConfirmDialog
        open={emptying}
        onOpenChange={setEmptying}
        title={t('home.emptyTrashTitle')}
        text={t('home.emptyTrashText2')}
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

/** A subfolder as a chip; documents can be dropped on it. */
function SubfolderChip({ id, name, count }: { id: string; name: string; count: number }) {
  const t = useT()
  const [over, setOver] = useState(false)
  return (
    <Link
      to={`/folder/${id}`}
      data-subfolder={id}
      onDragOver={(e) => {
        if (!e.dataTransfer.types.includes(DND_DOCS)) return
        e.preventDefault()
        setOver(true)
      }}
      onDragLeave={() => setOver(false)}
      onDrop={async (e) => {
        setOver(false)
        const raw = e.dataTransfer.getData(DND_DOCS)
        if (!raw) return
        e.preventDefault()
        const ids = JSON.parse(raw) as string[]
        await bulkMove(ids, id)
        toast(t('home.movedN', { n: ids.length, folder: name }))
      }}
      className={cn('flex h-9 items-center gap-2 rounded-md border px-3 text-[13px] outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring', over && 'bg-accent ring-2 ring-ring')}
    >
      <Folder className="size-4 text-muted-foreground" strokeWidth={1.75} />
      <span className="max-w-[200px] truncate">{name}</span>
      {count > 0 && <span className="text-xs text-muted-foreground tabular-nums">{count}</span>}
    </Link>
  )
}

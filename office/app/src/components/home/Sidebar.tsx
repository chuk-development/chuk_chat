import { Check, ChevronRight, Clock, Folder, FolderOpen, FolderPlus, HardDrive, Home, LayoutTemplate, Lock, MoreHorizontal, PenLine, Settings, Star, Trash2, Upload, Users } from 'lucide-react'
import { useEffect, useState, type DragEvent, type ReactNode } from 'react'
import { NavLink, useNavigate } from 'react-router'
import { toast } from 'sonner'

import { AppTile } from '@/components/shell/common'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { hasAccessToken } from '@/integration/auth'
import { accountStorageUse, localStorageUse } from '@/integration/offline'
import type { AppId } from '@/integration/types'
import { APP_ORDER, APPS, appLabel } from '@/lib/apps'
import { formatBytes, useLang, useT } from '@/lib/i18n'
import { createStore, useStore } from '@/lib/store'
import { cn } from '@/lib/utils'
import { bulkMove, childFolders, createFolder, deleteFolder, moveFolder, renameFolder, useIndex, type Folder as FolderT } from '@/stores/documents'
import { updateSettings, useSettings } from '@/stores/settings'

/** The folder whose name is being edited in the tree (a new folder starts so). */
export const folderEdit = createStore<{ id: string | null }>({ id: null })

/** Drag payload of documents and folders (home list, sidebar tree). */
export const DND_DOCS = 'application/x-chuk-office-docs'
export const DND_FOLDER = 'application/x-chuk-office-folder'

export function BrandMark({ className }: { className?: string }) {
  return (
    <span className={cn('flex items-center gap-2.5', className)}>
      <span className="flex size-7 items-center justify-center rounded-sm bg-primary text-primary-foreground" aria-hidden>
        <svg viewBox="0 0 32 32" className="size-4">
          <path d="M11 6h8l6 6v13a1 1 0 0 1-1 1H11a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1z" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinejoin="round" />
          <path d="M14 17h7M14 21h5" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" />
        </svg>
      </span>
      <span className="text-[15px] font-semibold tracking-tight">Chuk Office</span>
    </span>
  )
}

export function NewMenu({ onCreate, onImport, onNewFolder, children }: { onCreate: (app: AppId) => void; onImport: () => void; onNewFolder: () => void; children: ReactNode }) {
  const t = useT()
  const lang = useLang()
  const navigate = useNavigate()
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>{children}</DropdownMenuTrigger>
      <DropdownMenuContent align="start" className="w-56">
        {APP_ORDER.map((a) => (
          <DropdownMenuItem key={a} onSelect={() => onCreate(a)} className="gap-2.5 text-[13px]" data-new={a}>
            <AppTile icon={APPS[a].icon} app={a} size={22} iconSize={13} />
            {appLabel(a, lang)}
          </DropdownMenuItem>
        ))}
        <DropdownMenuItem onSelect={() => navigate('/templates')} className="gap-2.5 text-[13px]">
          <LayoutTemplate className="size-4" strokeWidth={1.75} />
          {t('home.allTemplates')}
        </DropdownMenuItem>
        <DropdownMenuSeparator />
        <DropdownMenuItem onSelect={onImport} className="gap-2.5 text-[13px]">
          <Upload className="size-4" strokeWidth={1.75} />
          {t('home.import')} …
        </DropdownMenuItem>
        <DropdownMenuItem onSelect={onNewFolder} className="gap-2.5 text-[13px]">
          <FolderPlus className="size-4" strokeWidth={1.75} />
          {t('nav.newFolder')}
        </DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

function NavItem({ to, icon: Icon, label, end, count, onDropDocs, extra }: { to: string; icon: typeof Home; label: string; end?: boolean; count?: number; onDropDocs?: (ids: string[]) => void; extra?: ReactNode }) {
  const [over, setOver] = useState(false)
  const dropProps = onDropDocs
    ? {
        onDragOver: (e: DragEvent) => {
          if (!e.dataTransfer.types.includes(DND_DOCS)) return
          e.preventDefault()
          e.dataTransfer.dropEffect = 'move'
          setOver(true)
        },
        onDragLeave: () => setOver(false),
        onDrop: (e: DragEvent) => {
          setOver(false)
          const raw = e.dataTransfer.getData(DND_DOCS)
          if (!raw) return
          e.preventDefault()
          onDropDocs(JSON.parse(raw) as string[])
        },
      }
    : {}
  return (
    <NavLink
      to={to}
      end={end}
      {...dropProps}
      className={({ isActive }) =>
        cn(
          'flex h-8 w-full min-w-0 shrink-0 items-center gap-2.5 rounded-md px-2.5 text-[13px] transition-colors outline-none focus-visible:ring-2 focus-visible:ring-ring',
          isActive ? 'bg-accent font-medium text-foreground' : 'text-muted-foreground hover:bg-accent hover:text-foreground',
          over && 'bg-accent text-foreground ring-2 ring-ring',
        )
      }
    >
      {extra}
      <span className="flex size-4 shrink-0 items-center justify-center">
        <Icon className="size-4" strokeWidth={1.75} />
      </span>
      <span className="flex-1 truncate">{label}</span>
      {count !== undefined && count > 0 && <span className="text-xs text-muted-foreground tabular-nums">{count}</span>}
    </NavLink>
  )
}

function FolderNode({ folder, depth, onNavigate }: { folder: FolderT; depth: number; onNavigate?: () => void }) {
  const t = useT()
  const navigate = useNavigate()
  const folders = useIndex((s) => s.folders)
  const docs = useIndex((s) => s.docs)
  const openFolders = useSettings((s) => s.openFolders)
  const kids = childFolders(folders, folder.id)
  const open = openFolders.includes(folder.id)
  const editId = useStore(folderEdit, (s) => s.id)
  const editing = editId === folder.id
  const setEditing = (on: boolean) => folderEdit.set({ id: on ? folder.id : null })
  const [draft, setDraft] = useState(folder.name)
  useEffect(() => {
    if (editing) setDraft(folder.name)
  }, [editing]) // eslint-disable-line react-hooks/exhaustive-deps
  const [over, setOver] = useState(false)
  const count = docs.filter((d) => d.folderId === folder.id && d.trashedAt == null).length
  const toggle = () => updateSettings({ openFolders: open ? openFolders.filter((x) => x !== folder.id) : [...openFolders, folder.id] })

  if (editing)
    return (
      <form
        className="flex h-8 items-center gap-1 px-1"
        style={{ paddingLeft: 4 + depth * 14 }}
        onSubmit={async (e) => {
          e.preventDefault()
          await renameFolder(folder.id, draft)
          setEditing(false)
        }}
      >
        <input
          autoFocus
          value={draft}
          onChange={(e) => setDraft(e.target.value)}
          onBlur={async () => {
            await renameFolder(folder.id, draft)
            setEditing(false)
          }}
          aria-label={t('nav.folderName')}
          className="h-7 min-w-0 flex-1 rounded-sm border bg-background px-2 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
        />
        <button type="submit" aria-label={t('common.apply')} className="flex size-7 items-center justify-center rounded-sm hover:bg-accent">
          <Check className="size-4" strokeWidth={1.75} />
        </button>
      </form>
    )

  return (
    <li role="treeitem" aria-expanded={kids.length ? open : undefined} aria-level={depth + 1} aria-selected={false} data-folder-node={folder.id}>
      <div
        className={cn('group relative flex items-center rounded-md', over && 'ring-2 ring-ring')}
        style={{ paddingLeft: depth * 14 }}
        draggable
        onDragStart={(e) => {
          e.dataTransfer.setData(DND_FOLDER, folder.id)
          e.dataTransfer.effectAllowed = 'move'
        }}
        onDragOver={(e) => {
          if (!e.dataTransfer.types.includes(DND_DOCS) && !e.dataTransfer.types.includes(DND_FOLDER)) return
          e.preventDefault()
          setOver(true)
        }}
        onDragLeave={() => setOver(false)}
        onDrop={async (e) => {
          setOver(false)
          const docIds = e.dataTransfer.getData(DND_DOCS)
          const fid = e.dataTransfer.getData(DND_FOLDER)
          if (!docIds && !fid) return
          e.preventDefault()
          e.stopPropagation()
          if (docIds) {
            const ids = JSON.parse(docIds) as string[]
            await bulkMove(ids, folder.id)
            toast(t('home.movedN', { n: ids.length, folder: folder.name }))
          } else if (fid && fid !== folder.id) {
            const ok = await moveFolder(fid, folder.id)
            if (!ok) toast.error(t('nav.folderCycle'))
            else if (!open) toggle()
          }
        }}
      >
        <button
          type="button"
          aria-label={open ? t('nav.collapse', { name: folder.name }) : t('nav.expand', { name: folder.name })}
          onClick={toggle}
          className={cn('flex size-6 shrink-0 items-center justify-center rounded-sm text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none', !kids.length && 'invisible')}
          tabIndex={kids.length ? 0 : -1}
        >
          <ChevronRight className={cn('size-3.5 transition-transform', open && 'rotate-90')} strokeWidth={1.75} />
        </button>
        <span className="min-w-0 flex-1" onClick={() => onNavigate?.()}>
          <NavItem to={`/folder/${folder.id}`} icon={open && kids.length ? FolderOpen : Folder} label={folder.name} count={count} />
        </span>
        <DropdownMenu>
          <DropdownMenuTrigger asChild>
            <button type="button" aria-label={t('nav.editFolder', { name: folder.name })} className="absolute top-1 right-1 flex size-6 items-center justify-center rounded-sm bg-accent text-muted-foreground opacity-0 group-hover:opacity-100 hover:text-foreground focus-visible:opacity-100 focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none data-[state=open]:opacity-100">
              <MoreHorizontal className="size-3.5" strokeWidth={1.75} />
            </button>
          </DropdownMenuTrigger>
          <DropdownMenuContent align="start" className="w-48">
            <DropdownMenuItem
              className="gap-2.5 text-[13px]"
              onSelect={async () => {
                const f = await createFolder(t('nav.newFolder'), folder.id)
                if (!open) toggle()
                folderEdit.set({ id: f.id })
                navigate(`/folder/${f.id}`)
              }}
            >
              <FolderPlus className="size-4" strokeWidth={1.75} />
              {t('nav.newSubfolder')}
            </DropdownMenuItem>
            <DropdownMenuItem
              className="gap-2.5 text-[13px]"
              onSelect={() => {
                setDraft(folder.name)
                setEditing(true)
              }}
            >
              <PenLine className="size-4" strokeWidth={1.75} />
              {t('action.rename')}
            </DropdownMenuItem>
            {folder.parentId && (
              <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => moveFolder(folder.id, null)}>
                <Folder className="size-4" strokeWidth={1.75} />
                {t('nav.toTopLevel')}
              </DropdownMenuItem>
            )}
            <DropdownMenuSeparator />
            <DropdownMenuItem
              variant="destructive"
              className="gap-2.5 text-[13px]"
              onSelect={async () => {
                await deleteFolder(folder.id)
                navigate(folder.parentId ? `/folder/${folder.parentId}` : '/')
              }}
            >
              <Trash2 className="size-4" strokeWidth={1.75} />
              {t('nav.deleteFolder')}
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>
      </div>
      {open && kids.length > 0 && (
        <ul role="group" className="flex flex-col gap-0.5 pt-0.5">
          {kids.map((k) => (
            <FolderNode key={k.id} folder={k} depth={depth + 1} onNavigate={onNavigate} />
          ))}
        </ul>
      )}
    </li>
  )
}

/** Storage: the account quota when signed in and the sync adapter can tell, else this browser. */
function StorageMeter() {
  const t = useT()
  const [use, setUse] = useState<{ used: number; quota: number; account: boolean } | null>(null)
  useEffect(() => {
    let alive = true
    void (async () => {
      const acc = hasAccessToken() ? await accountStorageUse() : null
      if (acc) return alive && setUse({ used: acc.usedBytes, quota: acc.quotaBytes, account: true })
      const loc = await localStorageUse()
      if (loc && alive) setUse({ used: loc.usage, quota: loc.quota, account: false })
    })()
    return () => {
      alive = false
    }
  }, [])
  if (!use) return null
  const pct = use.quota > 0 ? Math.min(100, (use.used / use.quota) * 100) : 0
  return (
    <div className="flex flex-col gap-1.5 px-2.5" data-storage={use.account ? 'account' : 'device'}>
      <div className="flex items-center gap-2 text-xs text-muted-foreground">
        <HardDrive className="size-3.5" strokeWidth={1.75} />
        <span className="flex-1">{use.account ? t('storage.account') : t('storage.device')}</span>
      </div>
      <div className="h-1.5 overflow-hidden rounded-full bg-muted" role="progressbar" aria-label={use.account ? t('storage.account') : t('storage.device')} aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(pct)}>
        <div className="h-full rounded-full bg-foreground" style={{ width: `${Math.max(pct, 1.5)}%` }} />
      </div>
      <span className="text-[11px] text-muted-foreground tabular-nums">{t('storage.of', { used: formatBytes(use.used), quota: formatBytes(use.quota) })}</span>
    </div>
  )
}

export function Sidebar({ onCreate, onImport, className, onNavigate }: { onCreate: (app: AppId) => void; onImport: () => void; className?: string; onNavigate?: () => void }) {
  const t = useT()
  const folders = useIndex((s) => s.folders)
  const docs = useIndex((s) => s.docs)
  const trashCount = docs.filter((d) => d.trashedAt != null).length
  const navigate = useNavigate()

  const newFolder = async () => {
    const f = await createFolder(t('nav.newFolder'))
    folderEdit.set({ id: f.id })
    navigate(`/folder/${f.id}`)
  }

  return (
    <aside className={cn('flex w-[248px] shrink-0 flex-col gap-4 overflow-y-auto border-r bg-background px-3 py-3', className)} aria-label={t('nav.label')} onClick={(e) => (e.target as HTMLElement).closest('a') && onNavigate?.()}>
      <div className="flex h-9 items-center px-1.5">
        <BrandMark />
      </div>
      <NewMenu onCreate={onCreate} onImport={onImport} onNewFolder={newFolder}>
        <Button className="h-9 w-fit gap-2 px-3.5 text-[13px]" data-new-button="">
          <span className="flex size-4 items-center justify-center">
            <svg viewBox="0 0 16 16" className="size-4" aria-hidden>
              <path d="M8 3v10M3 8h10" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" />
            </svg>
          </span>
          {t('home.new')}
        </Button>
      </NewMenu>
      <nav className="flex flex-col gap-0.5" aria-label={t('nav.views')}>
        <NavItem to="/" end icon={Home} label={t('nav.home')} onDropDocs={(ids) => bulkMove(ids, null).then(() => toast(t('home.movedHome', { n: ids.length })))} />
        <NavItem to="/recent" icon={Clock} label={t('nav.recent')} />
        <NavItem to="/shared" icon={Users} label={t('nav.shared')} />
        <NavItem to="/starred" icon={Star} label={t('nav.starred')} />
        <NavItem to="/templates" icon={LayoutTemplate} label={t('home.templates')} />
        <NavItem to="/trash" icon={Trash2} label={t('nav.trash')} count={trashCount} />
      </nav>
      <div className="flex flex-col gap-0.5">
        <div className="flex h-7 items-center justify-between pr-0.5 pl-2.5">
          <span className="text-xs text-muted-foreground">{t('nav.folders')}</span>
          <button type="button" aria-label={t('nav.newFolder')} onClick={newFolder} className="flex size-6 items-center justify-center rounded-sm text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none">
            <FolderPlus className="size-3.5" strokeWidth={1.75} />
          </button>
        </div>
        {folders.length === 0 ? (
          <p className="px-2.5 py-1 text-xs leading-5 text-muted-foreground">{t('nav.noFolders')}</p>
        ) : (
          <ul role="tree" aria-label={t('nav.folders')} className="flex flex-col gap-0.5">
            {childFolders(folders, null).map((f) => (
              <FolderNode key={f.id} folder={f} depth={0} onNavigate={onNavigate} />
            ))}
          </ul>
        )}
      </div>
      <div className="mt-auto flex flex-col gap-3">
        <StorageMeter />
        <div className="flex gap-2.5 rounded-lg border bg-card p-3 text-xs leading-[18px] text-muted-foreground">
          <span className="flex h-[18px] items-center">
            <Lock className="size-3.5 text-foreground" strokeWidth={1.75} />
          </span>
          <span>{t('nav.e2e')}</span>
        </div>
        <NavItem to="/settings" icon={Settings} label={t('nav.settings')} />
      </div>
    </aside>
  )
}

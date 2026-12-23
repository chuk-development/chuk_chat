import { Check, Folder, FolderPlus, Home, Lock, MoreHorizontal, PenLine, Settings, Star, Trash2, Upload, Users } from 'lucide-react'
import { useState } from 'react'
import { NavLink, useNavigate } from 'react-router'

import { AppTile } from '@/components/shell/common'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { APP_ORDER, APPS } from '@/lib/apps'
import { useT } from '@/lib/i18n'
import { cn } from '@/lib/utils'
import { createFolder, deleteFolder, renameFolder, useIndex } from '@/stores/documents'
import type { AppId } from '@/integration/types'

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

export function NewMenu({ onCreate, onImport, onNewFolder, children }: { onCreate: (app: AppId) => void; onImport: () => void; onNewFolder: () => void; children: React.ReactNode }) {
  const t = useT()
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>{children}</DropdownMenuTrigger>
      <DropdownMenuContent align="start" className="w-56">
        {APP_ORDER.map((a) => (
          <DropdownMenuItem key={a} onSelect={() => onCreate(a)} className="gap-2.5 text-[13px]" data-new={a}>
            <AppTile icon={APPS[a].icon} app={a} size={22} iconSize={13} />
            {APPS[a].label}
          </DropdownMenuItem>
        ))}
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

function NavItem({ to, icon: Icon, label, end, count }: { to: string; icon: typeof Home; label: string; end?: boolean; count?: number }) {
  return (
    <NavLink
      to={to}
      end={end}
      className={({ isActive }) =>
        cn(
          'flex h-8 items-center gap-2.5 rounded-md px-2.5 text-[13px] transition-colors outline-none focus-visible:ring-2 focus-visible:ring-ring',
          isActive ? 'bg-accent font-medium text-foreground' : 'text-muted-foreground hover:bg-accent hover:text-foreground',
        )
      }
    >
      <span className="flex size-4 items-center justify-center">
        <Icon className="size-4" strokeWidth={1.75} />
      </span>
      <span className="flex-1 truncate">{label}</span>
      {count !== undefined && count > 0 && <span className="text-xs text-muted-foreground tabular-nums">{count}</span>}
    </NavLink>
  )
}

export function Sidebar({ onCreate, onImport, className, onNavigate }: { onCreate: (app: AppId) => void; onImport: () => void; className?: string; onNavigate?: () => void }) {
  const t = useT()
  const folders = useIndex((s) => s.folders)
  const docs = useIndex((s) => s.docs)
  const trashCount = docs.filter((d) => d.trashedAt != null).length
  const navigate = useNavigate()
  const [editing, setEditing] = useState<string | null>(null)
  const [draft, setDraft] = useState('')

  const newFolder = async () => {
    const f = await createFolder(t('nav.newFolder'))
    setEditing(f.id)
    setDraft(f.name)
    navigate(`/folder/${f.id}`)
  }

  return (
    <aside className={cn('flex w-[248px] shrink-0 flex-col gap-4 border-r bg-background px-3 py-3', className)} aria-label="Navigation" onClick={(e) => (e.target as HTMLElement).closest('a') && onNavigate?.()}>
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
      <nav className="flex flex-col gap-0.5">
        <NavItem to="/" end icon={Home} label={t('nav.home')} />
        <NavItem to="/shared" icon={Users} label={t('nav.shared')} />
        <NavItem to="/starred" icon={Star} label={t('nav.starred')} />
        <NavItem to="/trash" icon={Trash2} label={t('nav.trash')} count={trashCount} />
      </nav>
      <div className="flex flex-col gap-0.5">
        <div className="flex h-7 items-center justify-between pr-0.5 pl-2.5">
          <span className="text-xs text-muted-foreground">{t('nav.folders')}</span>
          <button type="button" aria-label={t('nav.newFolder')} onClick={newFolder} className="flex size-6 items-center justify-center rounded-sm text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none">
            <FolderPlus className="size-3.5" strokeWidth={1.75} />
          </button>
        </div>
        {folders.map((f) =>
          editing === f.id ? (
            <form
              key={f.id}
              className="flex h-8 items-center gap-1 px-1"
              onSubmit={async (e) => {
                e.preventDefault()
                await renameFolder(f.id, draft)
                setEditing(null)
              }}
            >
              <input autoFocus value={draft} onChange={(e) => setDraft(e.target.value)} onBlur={async () => { await renameFolder(f.id, draft); setEditing(null) }} aria-label="Ordnername" className="h-7 min-w-0 flex-1 rounded-sm border bg-background px-2 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring" />
              <button type="submit" aria-label="Übernehmen" className="flex size-7 items-center justify-center rounded-sm hover:bg-accent">
                <Check className="size-4" strokeWidth={1.75} />
              </button>
            </form>
          ) : (
            <div key={f.id} className="group relative">
              <NavItem to={`/folder/${f.id}`} icon={Folder} label={f.name} count={docs.filter((d) => d.folderId === f.id && d.trashedAt == null).length} />
              <DropdownMenu>
                <DropdownMenuTrigger asChild>
                  <button type="button" aria-label={`Ordner ${f.name} bearbeiten`} className="absolute top-1 right-1 flex size-6 items-center justify-center rounded-sm bg-accent text-muted-foreground opacity-0 group-hover:opacity-100 hover:text-foreground focus-visible:opacity-100 focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none data-[state=open]:opacity-100">
                    <MoreHorizontal className="size-3.5" strokeWidth={1.75} />
                  </button>
                </DropdownMenuTrigger>
                <DropdownMenuContent align="start" className="w-44">
                  <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => { setEditing(f.id); setDraft(f.name) }}>
                    <PenLine className="size-4" strokeWidth={1.75} />
                    {t('action.rename')}
                  </DropdownMenuItem>
                  <DropdownMenuItem variant="destructive" className="gap-2.5 text-[13px]" onSelect={async () => { await deleteFolder(f.id); navigate('/') }}>
                    <Trash2 className="size-4" strokeWidth={1.75} />
                    Ordner löschen
                  </DropdownMenuItem>
                </DropdownMenuContent>
              </DropdownMenu>
            </div>
          ),
        )}
      </div>
      <div className="mt-auto flex flex-col gap-3">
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

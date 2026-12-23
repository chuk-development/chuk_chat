import { ArrowDown, ArrowUp, CloudOff, CloudUpload, Copy, Ellipsis, ExternalLink, FolderInput, HardDriveDownload, Lock, PenLine, RotateCcw, Share2, Star, StarOff, Trash2, Users } from 'lucide-react'
import type { ReactNode } from 'react'

import { TemplateThumb } from '@/components/preview/Previews'
import { AppTile, IconButton, PersonAvatar, Tip } from '@/components/shell/common'
import { Checkbox } from '@/components/ui/checkbox'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuSub,
  DropdownMenuSubContent,
  DropdownMenuSubTrigger,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import type { OfflineState } from '@/integration/offline'
import { APPS } from '@/lib/apps'
import { formatRelative, useT, type I18nKey } from '@/lib/i18n'
import { findTemplate } from '@/lib/templates'
import { cn } from '@/lib/utils'
import { flatFolderTree, isShared, me, useIndex, type DocEntry, type SortKey } from '@/stores/documents'
import { useSettings } from '@/stores/settings'

import { DND_DOCS } from './Sidebar'

export interface DocActions {
  open: (d: DocEntry) => void
  openNewTab: (d: DocEntry) => void
  rename: (d: DocEntry) => void
  star: (d: DocEntry, on: boolean) => void
  move: (d: DocEntry, folderId: string | null) => void
  duplicate: (d: DocEntry) => void
  share: (d: DocEntry) => void
  trash: (d: DocEntry) => void
  restore: (d: DocEntry) => void
  deleteForever: (d: DocEntry) => void
}

/** Selection of the home list (bulk actions). */
export interface Selection {
  ids: Set<string>
  toggle: (id: string, range?: boolean) => void
  setAll: (on: boolean) => void
}

const Item = ({ icon: Icon, children, onSelect, destructive }: { icon: typeof Star; children: ReactNode; onSelect: () => void; destructive?: boolean }) => (
  <DropdownMenuItem onSelect={onSelect} variant={destructive ? 'destructive' : 'default'} className="gap-2.5 text-[13px]">
    <Icon className="size-4" strokeWidth={1.75} />
    {children}
  </DropdownMenuItem>
)

/** "Verschieben nach" with the folder tree. */
export function MoveSubmenu({ onMove, current }: { onMove: (folderId: string | null) => void; current?: string | null }) {
  const t = useT()
  const folders = useIndex((s) => s.folders)
  return (
    <DropdownMenuSub>
      <DropdownMenuSubTrigger className="gap-2.5 text-[13px]">
        <FolderInput className="size-4 text-muted-foreground" strokeWidth={1.75} />
        {t('action.move')}
      </DropdownMenuSubTrigger>
      <DropdownMenuSubContent className="max-h-80 w-56 overflow-y-auto">
        <DropdownMenuItem className="text-[13px]" disabled={current === null} onSelect={() => onMove(null)}>
          {t('action.noFolder')}
        </DropdownMenuItem>
        {flatFolderTree(folders).map(({ folder: f, depth }) => (
          <DropdownMenuItem key={f.id} className="text-[13px]" disabled={current === f.id} onSelect={() => onMove(f.id)}>
            <span style={{ paddingLeft: depth * 12 }}>{f.name}</span>
          </DropdownMenuItem>
        ))}
      </DropdownMenuSubContent>
    </DropdownMenuSub>
  )
}

export function DocMenu({ d, actions, trigger }: { d: DocEntry; actions: DocActions; trigger?: ReactNode }) {
  const t = useT()
  const trashed = d.trashedAt != null
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>{trigger ?? <IconButton icon={Ellipsis} label={t('action.more')} size={28} data-doc-menu={d.id} />}</DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-56">
        {trashed ? (
          <>
            <Item icon={RotateCcw} onSelect={() => actions.restore(d)}>
              {t('action.restore')}
            </Item>
            <DropdownMenuSeparator />
            <Item icon={Trash2} destructive onSelect={() => actions.deleteForever(d)}>
              {t('action.deleteForever')}
            </Item>
          </>
        ) : (
          <>
            <Item icon={ExternalLink} onSelect={() => actions.openNewTab(d)}>
              {t('action.openNewTab')}
            </Item>
            <Item icon={PenLine} onSelect={() => actions.rename(d)}>
              {t('action.rename')}
            </Item>
            <Item icon={d.starred ? StarOff : Star} onSelect={() => actions.star(d, !d.starred)}>
              {d.starred ? t('action.unstar') : t('action.star')}
            </Item>
            <Item icon={Share2} onSelect={() => actions.share(d)}>
              {t('action.share')}
            </Item>
            <MoveSubmenu current={d.folderId} onMove={(f) => actions.move(d, f)} />
            <Item icon={Copy} onSelect={() => actions.duplicate(d)}>
              {t('action.duplicate')}
            </Item>
            <DropdownMenuSeparator />
            <Item icon={Trash2} destructive onSelect={() => actions.trash(d)}>
              {t('action.delete')}
            </Item>
          </>
        )}
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

function E2EMark() {
  const t = useT()
  return (
    <Tip label={t('common.e2eLong')}>
      <span className="inline-flex size-4 shrink-0 items-center justify-center text-muted-foreground" aria-label={t('common.e2eLong')}>
        <Lock className="size-3" strokeWidth={2} />
      </span>
    </Tip>
  )
}

const OFFLINE: Record<OfflineState, { icon: typeof Lock; key: I18nKey } | null> = {
  offline: { icon: HardDriveDownload, key: 'offline.available' },
  pending: { icon: CloudUpload, key: 'offline.pending' },
  syncing: { icon: CloudUpload, key: 'offline.syncing' },
  none: { icon: CloudOff, key: 'offline.none' },
}

/** Offline state of one document on this device. */
export function OfflineMark({ state }: { state?: OfflineState }) {
  const t = useT()
  if (!state) return null
  const m = OFFLINE[state]
  if (!m) return null
  return (
    <Tip label={t(m.key)}>
      <span className={cn('inline-flex size-4 shrink-0 items-center justify-center', state === 'offline' ? 'text-muted-foreground' : 'text-foreground')} aria-label={t(m.key)} data-offline={state}>
        <m.icon className="size-3.5" strokeWidth={1.75} />
      </span>
    </Tip>
  )
}

/** Owner: for own documents the current profile (name, colour) and "Ich". */
function Owner({ d, meId }: { d: DocEntry; meId: string }) {
  const t = useT()
  const user = useSettings((s) => s.user)
  const mine = d.owner.id === meId
  return (
    <span className="flex min-w-0 items-center gap-2" data-owner={mine ? 'me' : d.owner.id}>
      <PersonAvatar name={mine ? user.name : d.owner.name} color={mine ? user.color : d.owner.color} size={20} />
      <span className="truncate">{mine ? t('home.me') : d.owner.name}</span>
    </span>
  )
}

function Sharing({ d }: { d: DocEntry }) {
  const t = useT()
  if (!isShared(d))
    return (
      <span className="flex items-center gap-1.5 text-muted-foreground">
        <Lock className="size-3.5" strokeWidth={1.75} />
        {t('home.private')}
      </span>
    )
  return (
    <span className="flex items-center gap-2">
      <Users className="size-3.5 text-muted-foreground" strokeWidth={1.75} />
      <span className="flex items-center">
        {d.members.slice(0, 3).map((m, i) => (
          <span key={m.person.id} className={cn('inline-flex', i > 0 && '-ml-1')}>
            <PersonAvatar name={m.person.name} color={m.person.color} size={18} ring />
          </span>
        ))}
      </span>
      <span className="text-muted-foreground">{d.members.length > 0 ? t('home.nPeople', { n: d.members.length + 1 }) : t('home.byLink')}</span>
    </span>
  )
}

/** Column header that sorts. */
function SortHeader({ label, k, sort, onSort, className }: { label: string; k: SortKey; sort?: { key: SortKey; dir: 'asc' | 'desc' } | null; onSort?: (k: SortKey) => void; className?: string }) {
  const t = useT()
  const on = sort?.key === k
  if (!onSort) return <span role="columnheader" className={className}>{label}</span>
  return (
    <span role="columnheader" aria-sort={on ? (sort!.dir === 'asc' ? 'ascending' : 'descending') : 'none'} className={className}>
      <button type="button" onClick={() => onSort(k)} className="-ml-1 flex h-7 items-center gap-1 rounded-sm px-1 outline-none hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring" aria-label={t('home.sortBy', { col: label })} data-sort={k}>
        {label}
        {on && (sort!.dir === 'asc' ? <ArrowUp className="size-3" strokeWidth={2} /> : <ArrowDown className="size-3" strokeWidth={2} />)}
      </button>
    </span>
  )
}

const dragStart = (e: React.DragEvent, d: DocEntry, sel?: Selection) => {
  const ids = sel && sel.ids.has(d.id) ? [...sel.ids] : [d.id]
  e.dataTransfer.setData(DND_DOCS, JSON.stringify(ids))
  e.dataTransfer.effectAllowed = 'move'
}

export function DocTable({
  docs,
  actions,
  meId = me().id,
  compact,
  selection,
  offline,
  sort,
  onSort,
}: {
  docs: DocEntry[]
  actions: DocActions
  meId?: string
  compact?: boolean
  selection?: Selection
  offline?: Record<string, OfflineState>
  sort?: { key: SortKey; dir: 'asc' | 'desc' } | null
  onSort?: (k: SortKey) => void
}) {
  const t = useT()
  const cols = compact ? (selection ? 'grid-cols-[28px_minmax(0,1fr)_72px]' : 'grid-cols-[minmax(0,1fr)_72px]') : selection ? 'grid-cols-[28px_minmax(0,1fr)_180px_150px_170px_72px]' : 'grid-cols-[minmax(0,1fr)_180px_150px_170px_72px]'
  const allOn = !!selection && docs.length > 0 && docs.every((d) => selection.ids.has(d.id))
  const someOn = !!selection && docs.some((d) => selection.ids.has(d.id))
  return (
    <div role="table" aria-label={t('home.files')} className="flex flex-col text-[13px]">
      {(!compact || selection) && (
        <div role="row" className={cn('grid h-9 items-center border-b px-3 text-xs text-muted-foreground', cols)}>
          {selection && (
            <span role="columnheader" className="flex items-center">
              <Checkbox checked={allOn ? true : someOn ? 'indeterminate' : false} onCheckedChange={(c) => selection.setAll(c === true)} aria-label={t('home.selectAll')} data-select-all="" />
            </span>
          )}
          <SortHeader label={t('home.colName')} k="name" sort={sort} onSort={onSort} />
          {!compact && (
            <>
              <SortHeader label={t('home.colOwner')} k="owner" sort={sort} onSort={onSort} />
              <SortHeader label={t('home.colEdited')} k="updated" sort={sort} onSort={onSort} />
              <span role="columnheader">{t('home.colShared')}</span>
            </>
          )}
          <span role="columnheader" className="sr-only">
            {t('action.more')}
          </span>
        </div>
      )}
      {docs.map((d) => {
        const Icon = APPS[d.app].icon
        const selected = selection?.ids.has(d.id)
        return (
          <div
            key={d.id}
            role="row"
            data-doc-row={d.id}
            aria-selected={selection ? !!selected : undefined}
            tabIndex={0}
            draggable={d.trashedAt == null}
            onDragStart={(e) => dragStart(e, d, selection)}
            onKeyDown={(e) => {
              if (e.key === 'Enter') actions.open(d)
              if (e.key === ' ' && selection) {
                e.preventDefault()
                selection.toggle(d.id)
              }
            }}
            onClick={(e) => {
              if ((e.target as HTMLElement).closest('button,[role=menu],[role=checkbox]')) return
              if (selection && (e.ctrlKey || e.metaKey || e.shiftKey || selection.ids.size > 0)) {
                selection.toggle(d.id, e.shiftKey)
                return
              }
              actions.open(d)
            }}
            className={cn(
              'group grid cursor-default items-center rounded-md px-3 outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring',
              compact ? 'h-14' : 'h-12',
              cols,
              selected && 'bg-accent',
            )}
          >
            {selection && (
              <span role="cell" className="flex items-center">
                <Checkbox checked={!!selected} onCheckedChange={() => selection.toggle(d.id)} aria-label={t('home.select', { title: d.title })} className={cn(!selected && selection.ids.size === 0 && 'opacity-0 group-hover:opacity-100 focus-visible:opacity-100')} data-select={d.id} />
              </span>
            )}
            <span role="cell" className="flex min-w-0 items-center gap-3">
              <AppTile icon={Icon} app={d.app} size={24} iconSize={14} />
              <span className="flex min-w-0 flex-col">
                <span className="flex min-w-0 items-center gap-1.5">
                  <span className="truncate font-medium" data-doc-title>
                    {d.title}
                  </span>
                  <E2EMark />
                  <OfflineMark state={offline?.[d.id]} />
                  {d.starred && <Star className="size-3.5 shrink-0 fill-current text-foreground" strokeWidth={1.75} aria-label={t('nav.starred')} />}
                </span>
                {compact && (
                  <span className="truncate text-xs text-muted-foreground">
                    {formatRelative(d.updatedAt)} · {d.owner.id === meId ? t('home.me') : d.owner.name}
                  </span>
                )}
              </span>
            </span>
            {!compact && (
              <>
                <span role="cell" className="min-w-0 pr-3">
                  <Owner d={d} meId={meId} />
                </span>
                <span role="cell" className="text-muted-foreground tabular-nums">
                  {formatRelative(d.trashedAt ?? d.updatedAt)}
                </span>
                <span role="cell">
                  <Sharing d={d} />
                </span>
              </>
            )}
            <span role="cell" className="flex items-center justify-end gap-0.5">
              {d.trashedAt == null && (
                <IconButton
                  icon={Star}
                  label={d.starred ? t('action.unstar') : t('action.star')}
                  size={28}
                  className={cn('opacity-0 group-hover:opacity-100 focus-visible:opacity-100', d.starred && 'opacity-100 [&_svg]:fill-current', compact && 'hidden')}
                  onClick={() => actions.star(d, !d.starred)}
                />
              )}
              <DocMenu d={d} actions={actions} />
            </span>
          </div>
        )
      })}
    </div>
  )
}

export function DocGrid({ docs, actions, meId = me().id, offline, selection }: { docs: DocEntry[]; actions: DocActions; meId?: string; offline?: Record<string, OfflineState>; selection?: Selection }) {
  const t = useT()
  return (
    <div className="grid grid-cols-[repeat(auto-fill,minmax(200px,1fr))] gap-4" role="list" aria-label={t('home.files')}>
      {docs.map((d) => {
        const Icon = APPS[d.app].icon
        const selected = selection?.ids.has(d.id)
        return (
          <div
            key={d.id}
            role="listitem"
            data-doc-card={d.id}
            tabIndex={0}
            draggable
            onDragStart={(e) => dragStart(e, d, selection)}
            onKeyDown={(e) => e.key === 'Enter' && actions.open(d)}
            onClick={(e) => {
              if ((e.target as HTMLElement).closest('button,[role=menu],[role=checkbox]')) return
              if (selection && (e.ctrlKey || e.metaKey || selection.ids.size > 0)) return selection.toggle(d.id)
              actions.open(d)
            }}
            className={cn('group relative flex cursor-default flex-col overflow-hidden rounded-lg border bg-card outline-none hover:border-ring focus-visible:ring-2 focus-visible:ring-ring', selected && 'border-ring ring-1 ring-ring')}
          >
            {selection && (
              <span className={cn('absolute top-2 left-2 z-10 flex rounded-[5px] bg-background', !selected && selection.ids.size === 0 && 'opacity-0 group-hover:opacity-100 focus-within:opacity-100')}>
                <Checkbox checked={!!selected} onCheckedChange={() => selection.toggle(d.id)} aria-label={t('home.select', { title: d.title })} />
              </span>
            )}
            <div className="border-b">
              <ThumbFill d={d} />
            </div>
            <div className="flex items-center gap-2.5 py-2.5 pr-1.5 pl-3">
              <AppTile icon={Icon} app={d.app} size={20} iconSize={12} />
              <div className="flex min-w-0 flex-1 flex-col">
                <span className="flex items-center gap-1.5">
                  <span className="truncate text-[13px] font-medium" data-doc-title>
                    {d.title}
                  </span>
                  <E2EMark />
                  <OfflineMark state={offline?.[d.id]} />
                </span>
                <span className="truncate text-xs text-muted-foreground">
                  {formatRelative(d.updatedAt)} · {d.owner.id === meId ? t('home.me') : d.owner.name}
                </span>
              </div>
              <DocMenu d={d} actions={actions} />
            </div>
          </div>
        )
      })}
    </div>
  )
}

/** Thumbnail that fills the card width (fixed 4:3 box, the 240px rendering scaled). */
export function ThumbFill({ d, template }: { d?: DocEntry; template?: string }) {
  const tid = template ?? d?.template
  const app = d?.app ?? (tid?.split('-')[0] as DocEntry['app'])
  return (
    <div className="relative aspect-[4/3] w-full overflow-hidden bg-canvas">
      <div className="absolute inset-0 origin-top-left" style={{ width: 240, transform: 'scale(var(--thumb-scale, 1))' }}>
        <TemplateThumb app={app} template={findTemplate(tid)} width={240} />
      </div>
      <ScaleToWidth />
    </div>
  )
}

/** Sets --thumb-scale on the parent so the 240px thumbnail fills the card. */
function ScaleToWidth() {
  return (
    <span
      aria-hidden
      ref={(el) => {
        const p = el?.parentElement
        if (!p) return
        const apply = () => p.style.setProperty('--thumb-scale', String(p.clientWidth / 240))
        apply()
        const ro = new ResizeObserver(apply)
        ro.observe(p)
        return () => ro.disconnect()
      }}
    />
  )
}

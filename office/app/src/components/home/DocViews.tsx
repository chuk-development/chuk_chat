import { Copy, Ellipsis, ExternalLink, FolderInput, Lock, PenLine, RotateCcw, Share2, Star, StarOff, Trash2, Users } from 'lucide-react'
import type { ReactNode } from 'react'

import { TemplateThumb } from '@/components/preview/Previews'
import { AppTile, IconButton, PersonAvatar, Tip } from '@/components/shell/common'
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
import { APPS } from '@/lib/apps'
import { formatRelative, useT } from '@/lib/i18n'
import { findTemplate } from '@/lib/templates'
import { cn } from '@/lib/utils'
import { isShared, useIndex, type DocEntry } from '@/stores/documents'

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

const Item = ({ icon: Icon, children, onSelect, destructive }: { icon: typeof Star; children: ReactNode; onSelect: () => void; destructive?: boolean }) => (
  <DropdownMenuItem onSelect={onSelect} variant={destructive ? 'destructive' : 'default'} className="gap-2.5 text-[13px]">
    <Icon className="size-4" strokeWidth={1.75} />
    {children}
  </DropdownMenuItem>
)

export function DocMenu({ d, actions, trigger }: { d: DocEntry; actions: DocActions; trigger?: ReactNode }) {
  const t = useT()
  const folders = useIndex((s) => s.folders)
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
            <DropdownMenuSub>
              <DropdownMenuSubTrigger className="gap-2.5 text-[13px]">
                <FolderInput className="size-4 text-muted-foreground" strokeWidth={1.75} />
                {t('action.move')}
              </DropdownMenuSubTrigger>
              <DropdownMenuSubContent className="w-48">
                <DropdownMenuItem className="text-[13px]" onSelect={() => actions.move(d, null)}>
                  {t('action.noFolder')}
                </DropdownMenuItem>
                {folders.map((f) => (
                  <DropdownMenuItem key={f.id} className="text-[13px]" onSelect={() => actions.move(d, f.id)}>
                    {f.name}
                  </DropdownMenuItem>
                ))}
              </DropdownMenuSubContent>
            </DropdownMenuSub>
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
  return (
    <Tip label="Ende-zu-Ende verschlüsselt">
      <span className="inline-flex size-4 shrink-0 items-center justify-center text-muted-foreground" aria-label="Ende-zu-Ende verschlüsselt">
        <Lock className="size-3" strokeWidth={2} />
      </span>
    </Tip>
  )
}

function Owner({ d, meId }: { d: DocEntry; meId: string }) {
  const t = useT()
  const mine = d.owner.id === meId
  return (
    <span className="flex min-w-0 items-center gap-2">
      <PersonAvatar name={mine ? 'Du' : d.owner.name} color={d.owner.color} size={20} />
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
            <PersonAvatar name={m.person.id === 'me' ? 'Du' : m.person.name} color={m.person.color} size={18} ring />
          </span>
        ))}
      </span>
      <span className="text-muted-foreground">{d.members.length > 0 ? `${d.members.length + 1} Personen` : 'Per Link'}</span>
    </span>
  )
}

export function DocTable({ docs, actions, meId, compact }: { docs: DocEntry[]; actions: DocActions; meId: string; compact?: boolean }) {
  const t = useT()
  return (
    <div role="table" aria-label="Dateien" className="flex flex-col text-[13px]">
      {!compact && (
        <div role="row" className="grid h-9 grid-cols-[minmax(0,1fr)_180px_150px_170px_72px] items-center border-b px-3 text-xs text-muted-foreground">
          <span role="columnheader">{t('home.colName')}</span>
          <span role="columnheader">{t('home.colOwner')}</span>
          <span role="columnheader">{t('home.colEdited')}</span>
          <span role="columnheader">{t('home.colShared')}</span>
          <span role="columnheader" className="sr-only">
            {t('action.more')}
          </span>
        </div>
      )}
      {docs.map((d) => {
        const Icon = APPS[d.app].icon
        return (
          <div
            key={d.id}
            role="row"
            data-doc-row={d.id}
            tabIndex={0}
            onKeyDown={(e) => {
              if (e.key === 'Enter') actions.open(d)
            }}
            onClick={(e) => {
              if ((e.target as HTMLElement).closest('button,[role=menu]')) return
              actions.open(d)
            }}
            className={cn(
              'group grid cursor-default items-center rounded-md px-3 outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring',
              compact ? 'h-14 grid-cols-[minmax(0,1fr)_72px]' : 'h-12 grid-cols-[minmax(0,1fr)_180px_150px_170px_72px]',
            )}
          >
            <span role="cell" className="flex min-w-0 items-center gap-3">
              <AppTile icon={Icon} app={d.app} size={24} iconSize={14} />
              <span className="flex min-w-0 flex-col">
                <span className="flex min-w-0 items-center gap-1.5">
                  <span className="truncate font-medium" data-doc-title>
                    {d.title}
                  </span>
                  <E2EMark />
                  {d.starred && <Star className="size-3.5 shrink-0 fill-current text-foreground" strokeWidth={1.75} aria-label="Mit Stern" />}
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

export function DocGrid({ docs, actions, meId }: { docs: DocEntry[]; actions: DocActions; meId: string }) {
  const t = useT()
  return (
    <div className="grid grid-cols-[repeat(auto-fill,minmax(200px,1fr))] gap-4" role="list" aria-label="Dateien">
      {docs.map((d) => {
        const Icon = APPS[d.app].icon
        return (
          <div
            key={d.id}
            role="listitem"
            data-doc-card={d.id}
            tabIndex={0}
            onKeyDown={(e) => e.key === 'Enter' && actions.open(d)}
            onClick={(e) => {
              if ((e.target as HTMLElement).closest('button,[role=menu]')) return
              actions.open(d)
            }}
            className="group flex cursor-default flex-col overflow-hidden rounded-lg border bg-card outline-none hover:border-ring focus-visible:ring-2 focus-visible:ring-ring"
          >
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

/** Thumbnail that fills the card width (measured with a container query-free trick: fixed 4:3 box). */
function ThumbFill({ d }: { d: DocEntry }) {
  return (
    <div className="relative aspect-[4/3] w-full overflow-hidden bg-canvas">
      <div className="absolute inset-0 origin-top-left" style={{ width: 240, transform: 'scale(var(--thumb-scale, 1))' }}>
        <TemplateThumb app={d.app} template={findTemplate(d.template)} width={240} />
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

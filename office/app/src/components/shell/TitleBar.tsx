import { ArrowLeft, Check, CloudCheck, CloudOff, Ellipsis, Eye, History, Home, Info, Loader2, Lock, MessageSquare, Printer, Redo2, Save, Search, Share2, Sparkles, Undo2, X } from 'lucide-react'
import { forwardRef, useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router'

import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuLabel, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { Kbd } from '@/components/ui/kbd'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import { ENCRYPTION_DETAILS } from '@/integration/crypto'
import type { SyncStatus } from '@/integration/types'
import { APP_ORDER, APPS, type AppId } from '@/lib/apps'
import { useT } from '@/lib/i18n'
import { cn } from '@/lib/utils'

import { AiAvatar, AppTile, IconButton, PersonAvatar, Tip } from './common'
import { ThemeMenu } from './ThemeMenu'

export interface Presence {
  clientId: number
  name: string
  color: string
  ai?: boolean
}

export function SaveState({ status, compact }: { status: SyncStatus; compact?: boolean }) {
  const t = useT()
  const map = {
    synced: { icon: CloudCheck, text: t('title.saved') },
    online: { icon: Loader2, text: t('title.saving') },
    connecting: { icon: Loader2, text: t('title.connecting') },
    offline: { icon: CloudOff, text: t('title.offline') },
  } as const
  const { icon: Icon, text } = map[status]
  const spin = status === 'online' || status === 'connecting'
  return (
    <span className="flex shrink-0 items-center gap-1.5 text-xs whitespace-nowrap text-muted-foreground" role="status" aria-live="polite" data-save-state={status} title={text}>
      <Icon className={cn('size-3.5', spin && 'animate-spin [animation-duration:1.6s]')} strokeWidth={1.75} aria-hidden />
      {compact ? <span className="sr-only">{text}</span> : text}
    </span>
  )
}

export function E2EBadge({ fingerprint }: { fingerprint: string }) {
  const t = useT()
  return (
    <Popover>
      <PopoverTrigger asChild>
        <button type="button" className="shrink-0 rounded-full outline-none focus-visible:ring-2 focus-visible:ring-ring" aria-label="Verschlüsselung anzeigen" data-e2e-badge="">
          <Badge variant="outline" className="h-5 cursor-pointer gap-1 rounded-full px-2 text-[11px] font-medium text-foreground hover:bg-accent">
            <Lock className="size-3" strokeWidth={2} />
            {t('title.e2e')}
          </Badge>
        </button>
      </PopoverTrigger>
      <PopoverContent align="start" className="w-80 gap-3 p-4 text-[13px]">
        <div className="flex items-center gap-2 font-medium">
          <Lock className="size-4" strokeWidth={1.75} />
          Ende-zu-Ende verschlüsselt
        </div>
        <p className="mt-2 text-xs leading-5 text-muted-foreground">Inhalt, Titel, Kommentare und Versionen werden in diesem Browser verschlüsselt, bevor sie das Gerät verlassen.</p>
        <dl className="mt-3 grid grid-cols-[96px_1fr] gap-x-3 gap-y-1.5 text-xs">
          <dt className="text-muted-foreground">Verfahren</dt>
          <dd>{ENCRYPTION_DETAILS.cipher}</dd>
          <dt className="text-muted-foreground">Signatur</dt>
          <dd>{ENCRYPTION_DETAILS.signature}</dd>
          <dt className="text-muted-foreground">Schlüssel</dt>
          <dd className="font-mono text-[11px] leading-4">{fingerprint || '…'}</dd>
        </dl>
      </PopoverContent>
    </Popover>
  )
}

export function TitleInput({ title, ext, onRename, readOnly }: { title: string; ext: string; onRename: (v: string) => void; readOnly?: boolean }) {
  const t = useT()
  const [editing, setEditing] = useState(false)
  const [v, setV] = useState(title)
  const ref = useRef<HTMLInputElement>(null)
  useEffect(() => setV(title), [title])
  useEffect(() => {
    if (editing) ref.current?.select()
  }, [editing])
  const commit = () => {
    setEditing(false)
    if (v.trim() && v.trim() !== title) onRename(v.trim())
    else setV(title)
  }
  if (editing)
    return (
      <input
        ref={ref}
        value={v}
        aria-label={t('title.rename')}
        data-title-input=""
        onChange={(e) => setV(e.target.value)}
        onBlur={commit}
        onKeyDown={(e) => {
          if (e.key === 'Enter') commit()
          if (e.key === 'Escape') {
            setV(title)
            setEditing(false)
          }
        }}
        className="h-7 w-[min(260px,40vw)] min-w-0 rounded-sm border bg-background px-1.5 text-[13px] font-medium outline-none focus-visible:ring-2 focus-visible:ring-ring"
      />
    )
  return (
    <Tip label={readOnly ? undefined : t('title.rename')}>
      <button
        type="button"
        disabled={readOnly}
        onClick={() => setEditing(true)}
        data-doc-title=""
        className="flex h-7 min-w-0 items-baseline rounded-sm px-1 outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring disabled:hover:bg-transparent"
      >
        <span className="truncate text-[13px] font-medium">{title}</span>
        <span className="shrink-0 text-[13px] text-muted-foreground">{ext}</span>
      </button>
    </Tip>
  )
}

export const SearchBox = forwardRef<HTMLInputElement, { onSearch: (q: string) => void; className?: string }>(function SearchBox({ onSearch, className }, ref) {
  const t = useT()
  const [q, setQ] = useState('')
  return (
    <form
      role="search"
      onSubmit={(e) => {
        e.preventDefault()
        if (q.trim()) onSearch(q.trim())
      }}
      className={cn('flex h-8 items-center gap-2 rounded-md border bg-background pr-1.5 pl-2.5 text-muted-foreground shadow-xs focus-within:border-ring dark:bg-input/30', className)}
    >
      <Search className="size-4 shrink-0" strokeWidth={1.75} aria-hidden />
      <input
        ref={ref}
        value={q}
        onChange={(e) => setQ(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Escape') {
            setQ('')
            ;(e.target as HTMLInputElement).blur()
          }
        }}
        aria-label="Im Dokument suchen"
        placeholder={t('title.search')}
        data-doc-search=""
        className="h-full min-w-0 flex-1 bg-transparent text-[13px] text-foreground outline-none placeholder:text-muted-foreground"
      />
      <Kbd className="h-5 border bg-muted px-1.5 font-sans text-[11px]">Strg F</Kbd>
    </form>
  )
})

export function PresenceStack({ people, following, onFollow, max = 3 }: { people: Presence[]; following: number | null; onFollow: (p: Presence | null) => void; max?: number }) {
  const shown = people.slice(0, max)
  const rest = people.length - shown.length
  return (
    <div className="mr-1 flex items-center" aria-label="Personen im Dokument" role="group">
      {shown.map((p, i) => {
        const on = following === p.clientId
        return (
          <Tip key={p.clientId} label={p.ai ? 'KI' : on ? `${p.name}: Folgen beenden` : `${p.name}: Folgen`}>
            <button
              type="button"
              aria-label={p.ai ? 'KI' : on ? `${p.name} nicht mehr folgen` : `${p.name} folgen`}
              aria-pressed={p.ai ? undefined : on}
              data-presence={p.name}
              disabled={p.ai}
              onClick={() => onFollow(on ? null : p)}
              className={cn('relative inline-flex rounded-full outline-none focus-visible:ring-2 focus-visible:ring-ring', i > 0 && '-ml-1.5')}
              style={{ zIndex: 30 - i, boxShadow: on ? `0 0 0 2px var(--background), 0 0 0 4px ${p.color}` : undefined }}
            >
              {p.ai ? <AiAvatar ring /> : <PersonAvatar name={p.name} color={p.color} ring />}
            </button>
          </Tip>
        )
      })}
      {rest > 0 && <span className="-ml-1.5 inline-flex size-7 items-center justify-center rounded-full bg-muted text-[11px] font-medium ring-2 ring-background">+{rest}</span>}
    </div>
  )
}

export interface TitleBarProps {
  app: AppId
  title: string
  status: SyncStatus
  fingerprint: string
  readOnly?: boolean
  people: Presence[]
  following: Presence | null
  pane: string | null
  canUndo: boolean
  canRedo: boolean
  onRename: (v: string) => void
  onFollow: (p: Presence | null) => void
  onSearch: (q: string) => void
  onExec: (cmd: string, args?: unknown) => void
  onNewDoc: (app: AppId) => void
  searchRef: React.Ref<HTMLInputElement>
  variant: 'desktop' | 'tablet' | 'phone'
}

export function TitleBar(p: TitleBarProps) {
  const t = useT()
  const navigate = useNavigate()
  const info = APPS[p.app]
  const [searchOpen, setSearchOpen] = useState(false)

  if (p.variant === 'phone') {
    return (
      <header className="flex h-12 shrink-0 items-center gap-1.5 border-b px-2" data-titlebar="phone">
        <IconButton icon={ArrowLeft} label={t('title.home')} size={32} onClick={() => navigate('/')} />
        <AppTile icon={info.icon} app={p.app} size={24} iconSize={14} />
        <div className="min-w-0 flex-1">
          <TitleInput title={p.title} ext="" onRename={p.onRename} readOnly={p.readOnly} />
        </div>
        <SaveState status={p.status} compact />
        <IconButton icon={Undo2} label="Rückgängig" size={32} disabled={p.readOnly || !p.canUndo} onClick={() => p.onExec('edit.undo')} />
        <IconButton icon={Share2} label={t('title.share')} size={32} onClick={() => p.onExec('file.share')} />
        <DropdownMenu>
          <DropdownMenuTrigger asChild>
            <IconButton icon={Ellipsis} label={t('action.more')} size={32} data-phone-menu="" />
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end" className="w-60">
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('view.focusSearch')}>
              <Search className="size-4" strokeWidth={1.75} /> Suchen
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.ai')}>
              <Sparkles className="size-4" strokeWidth={1.75} /> KI-Assistent
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.comments')}>
              <MessageSquare className="size-4" strokeWidth={1.75} /> Kommentare
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.history')}>
              <History className="size-4" strokeWidth={1.75} /> Versionsverlauf
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.info')}>
              <Info className="size-4" strokeWidth={1.75} /> Dokumentinfo
            </DropdownMenuItem>
            <DropdownMenuSeparator />
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('edit.redo')} disabled={p.readOnly || !p.canRedo}>
              <Redo2 className="size-4" strokeWidth={1.75} /> Wiederholen
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('file.export')}>
              <Save className="size-4" strokeWidth={1.75} /> Exportieren …
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('file.print')}>
              <Printer className="size-4" strokeWidth={1.75} /> Drucken
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>
      </header>
    )
  }

  const tablet = p.variant === 'tablet'
  return (
    <header className="relative flex h-12 shrink-0 items-center gap-2 border-b px-3" data-titlebar={p.variant}>
      <div className="flex min-w-0 flex-1 items-center gap-2">
        <DropdownMenu>
          <Tip label="Startseite und neue Datei">
            <DropdownMenuTrigger asChild>
              <button type="button" aria-label="App-Menü" data-icon-button="" data-app-tile="" className="inline-flex size-7 shrink-0 items-center justify-center rounded-sm outline-none focus-visible:ring-2 focus-visible:ring-ring">
                <AppTile icon={info.icon} app={p.app} />
              </button>
            </DropdownMenuTrigger>
          </Tip>
          <DropdownMenuContent align="start" className="w-56">
            <DropdownMenuItem onSelect={() => navigate('/')} className="gap-2.5 text-[13px]">
              <span className="flex size-6 items-center justify-center">
                <Home className="size-4" strokeWidth={1.75} />
              </span>
              {t('title.home')}
            </DropdownMenuItem>
            <DropdownMenuSeparator />
            <DropdownMenuLabel className="text-xs font-normal text-muted-foreground">Neu</DropdownMenuLabel>
            {APP_ORDER.map((id) => {
              const a = APPS[id]
              return (
                <DropdownMenuItem key={id} onSelect={() => p.onNewDoc(id)} className="gap-2.5 text-[13px]">
                  <AppTile icon={a.icon} app={id} size={24} iconSize={14} />
                  <span className="flex-1">{a.label}</span>
                  {id === p.app && <Check className="size-4 text-muted-foreground" />}
                </DropdownMenuItem>
              )
            })}
          </DropdownMenuContent>
        </DropdownMenu>

        <div className="flex items-center" role="group" aria-label="Schnellzugriff">
          <IconButton icon={Save} label="Speichern" tooltip="Speichern (Strg+S)" onClick={() => p.onExec('file.save')} />
          <IconButton icon={Undo2} label="Rückgängig" tooltip="Rückgängig (Strg+Z)" disabled={p.readOnly || !p.canUndo} onClick={() => p.onExec('edit.undo')} />
          <IconButton icon={Redo2} label="Wiederholen" tooltip="Wiederholen (Strg+Y)" disabled={p.readOnly || !p.canRedo} onClick={() => p.onExec('edit.redo')} />
        </div>

        <div className="h-5 w-px shrink-0 bg-border" />

        <TitleInput title={p.title} ext={info.ext} onRename={p.onRename} readOnly={p.readOnly} />
        {!tablet && <E2EBadge fingerprint={p.fingerprint} />}
        {p.readOnly && (
          <Badge variant="secondary" className="h-5 shrink-0 gap-1 rounded-full px-2 text-[11px] font-medium">
            <Eye className="size-3" strokeWidth={2} />
            Nur lesen
          </Badge>
        )}
        <SaveState status={p.status} compact={tablet} />
      </div>

      {!tablet && (
        <div className="absolute top-1/2 left-1/2 w-80 -translate-x-1/2 -translate-y-1/2 max-[1360px]:w-64">
          <SearchBox ref={p.searchRef} onSearch={p.onSearch} />
        </div>
      )}
      {!tablet && <div className="w-80 shrink-0 max-[1360px]:w-64" aria-hidden />}

      <div className="flex flex-1 items-center justify-end gap-2">
        {p.following && (
          <span className="flex h-7 items-center gap-1.5 rounded-full border pr-1 pl-2.5 text-xs whitespace-nowrap" data-following="">
            Du folgst {p.following.name}
            <button type="button" aria-label="Folgen beenden" onClick={() => p.onFollow(null)} className="flex size-5 items-center justify-center rounded-full hover:bg-accent">
              <X className="size-3" strokeWidth={2} />
            </button>
          </span>
        )}
        <PresenceStack people={p.people} following={p.following?.clientId ?? null} onFollow={p.onFollow} max={tablet ? 2 : 3} />
        <div className="flex items-center gap-0.5">
          {tablet && (
            <Popover open={searchOpen} onOpenChange={setSearchOpen}>
              <PopoverTrigger asChild>
                <IconButton icon={Search} label="Suchen" size={32} />
              </PopoverTrigger>
              <PopoverContent align="end" className="w-80 p-2">
                <SearchBox ref={p.searchRef} onSearch={(q) => p.onSearch(q)} />
              </PopoverContent>
            </Popover>
          )}
          <IconButton icon={Sparkles} label="KI-Assistent" tooltip="KI-Assistent (Strg+J)" size={32} active={p.pane === 'ai'} onClick={() => p.onExec('pane.ai')} data-pane-toggle="ai" />
          <IconButton icon={MessageSquare} label={t('title.comments')} size={32} active={p.pane === 'comments'} onClick={() => p.onExec('pane.comments')} data-pane-toggle="comments" />
          <IconButton icon={History} label={t('title.history')} size={32} active={p.pane === 'history'} onClick={() => p.onExec('pane.history')} data-pane-toggle="history" />
          <ThemeMenu />
        </div>
        <Button size="sm" className="h-8 gap-1.5 px-3 text-[13px]" onClick={() => p.onExec('file.share')} data-share-button="">
          <Share2 className="size-4" strokeWidth={1.75} />
          {t('title.share')}
        </Button>
      </div>
    </header>
  )
}

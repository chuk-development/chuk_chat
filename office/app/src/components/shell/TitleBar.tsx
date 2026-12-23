import { ArrowLeft, Check, CloudCheck, CloudOff, Command, Ellipsis, Eye, History, Home, Info, Loader2, Lock, MessageSquare, Printer, Redo2, Save, Search, Share2, Sparkles, Undo2, X } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router'

import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuLabel, DropdownMenuSeparator, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import { ENCRYPTION_DETAILS } from '@/integration/crypto'
import type { SyncStatus } from '@/integration/types'
import { APP_ORDER, APPS, appLabel, type AppId } from '@/lib/apps'
import { useLang, useT } from '@/lib/i18n'
import { cn } from '@/lib/utils'

import { TitleSearch } from './CommandSearch'
import { AiAvatar, AppTile, IconButton, PersonAvatar, Tip } from './common'
import { NotificationBell } from './NotificationBell'
import { ThemeMenu } from './ThemeMenu'
import { countRender } from '@/lib/renderCount'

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
      {/* Below 1360 px the label gives its room to the title (icon + tooltip stay). */}
      <span className={compact ? 'sr-only' : 'max-[1360px]:sr-only'}>{text}</span>
    </span>
  )
}

export function E2EBadge({ fingerprint }: { fingerprint: string }) {
  const t = useT()
  return (
    <Popover>
      <PopoverTrigger asChild>
        <button type="button" className="shrink-0 rounded-full outline-none focus-visible:ring-2 focus-visible:ring-ring" aria-label={t('title.showEncryption')} data-e2e-badge="">
          <Badge variant="outline" className="h-5 cursor-pointer gap-1 rounded-full px-2 text-[11px] font-medium text-foreground hover:bg-accent max-[1360px]:px-1.5">
            <Lock className="size-3" strokeWidth={2} />
            <span className="max-[1360px]:sr-only">{t('title.e2e')}</span>
          </Badge>
        </button>
      </PopoverTrigger>
      <PopoverContent align="start" className="w-80 gap-3 p-4 text-[13px]">
        <div className="flex items-center gap-2 font-medium">
          <Lock className="size-4" strokeWidth={1.75} />
          {t('common.e2eLong')}
        </div>
        <p className="mt-2 text-xs leading-5 text-muted-foreground">{t('title.e2eText')}</p>
        <dl className="mt-3 grid grid-cols-[96px_1fr] gap-x-3 gap-y-1.5 text-xs">
          <dt className="text-muted-foreground">{t('info.cipher')}</dt>
          <dd>{ENCRYPTION_DETAILS.cipher}</dd>
          <dt className="text-muted-foreground">{t('info.signature')}</dt>
          <dd>{ENCRYPTION_DETAILS.signature}</dd>
          <dt className="text-muted-foreground">{t('info.key')}</dt>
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
        className="flex h-7 min-w-0 items-center rounded-sm px-1 outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring disabled:hover:bg-transparent"
      >
        <span className="truncate text-[13px] font-medium">{title}</span>
        <span className="shrink-0 text-[13px] text-muted-foreground">{ext}</span>
      </button>
    </Tip>
  )
}

export function PresenceStack({ people, following, onFollow, max = 3 }: { people: Presence[]; following: number | null; onFollow: (p: Presence | null) => void; max?: number }) {
  const t = useT()
  const shown = people.slice(0, max)
  const rest = people.length - shown.length
  return (
    <div className="mr-1 flex items-center" aria-label={t('title.people')} role="group">
      {shown.map((p, i) => {
        const on = following === p.clientId
        return (
          <Tip key={p.clientId} label={p.ai ? t('common.ai') : on ? t('title.unfollowTip', { name: p.name }) : t('title.followTip', { name: p.name })}>
            <button
              type="button"
              aria-label={p.ai ? t('common.ai') : on ? t('title.unfollow', { name: p.name }) : t('title.follow', { name: p.name })}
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
  /** Why a command cannot run now (title search lists it disabled). */
  why: (cmd: string) => string | null
  onNewDoc: (app: AppId) => void
  searchRef: React.Ref<HTMLInputElement>
  variant: 'desktop' | 'tablet' | 'phone'
}

export function TitleBar(p: TitleBarProps) {
  countRender('TitleBar')
  const t = useT()
  const lang = useLang()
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
        <NotificationBell size={32} />
        <IconButton icon={Undo2} label={t('title.undo')} size={32} disabled={p.readOnly || !p.canUndo} onClick={() => p.onExec('edit.undo')} />
        <IconButton icon={Share2} label={t('title.share')} size={32} onClick={() => p.onExec('file.share')} />
        <DropdownMenu>
          <DropdownMenuTrigger asChild>
            <IconButton icon={Ellipsis} label={t('action.more')} size={32} data-phone-menu="" />
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end" className="w-60">
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('view.commands')} data-menu-palette="">
              <Command className="size-4" strokeWidth={1.75} /> {t('palette.menu')}
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('view.focusSearch')}>
              <Search className="size-4" strokeWidth={1.75} /> {t('title.searchShort')}
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.ai')}>
              <Sparkles className="size-4" strokeWidth={1.75} /> {t('title.ai')}
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.comments')}>
              <MessageSquare className="size-4" strokeWidth={1.75} /> {t('title.comments')}
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.history')}>
              <History className="size-4" strokeWidth={1.75} /> {t('title.history')}
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('pane.info')}>
              <Info className="size-4" strokeWidth={1.75} /> {t('title.info')}
            </DropdownMenuItem>
            <DropdownMenuSeparator />
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('edit.redo')} disabled={p.readOnly || !p.canRedo}>
              <Redo2 className="size-4" strokeWidth={1.75} /> {t('title.redo')}
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('file.export')}>
              <Save className="size-4" strokeWidth={1.75} /> {t('title.export')}
            </DropdownMenuItem>
            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onExec('file.print')}>
              <Printer className="size-4" strokeWidth={1.75} /> {t('title.print')}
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
          <Tip label={t('title.appMenuTip')}>
            <DropdownMenuTrigger asChild>
              <button type="button" aria-label={t('title.appMenu')} data-icon-button="" data-app-tile="" className="inline-flex size-7 shrink-0 items-center justify-center rounded-sm outline-none focus-visible:ring-2 focus-visible:ring-ring">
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
            <DropdownMenuLabel className="text-xs font-normal text-muted-foreground">{t('home.new')}</DropdownMenuLabel>
            {APP_ORDER.map((id) => {
              const a = APPS[id]
              return (
                <DropdownMenuItem key={id} onSelect={() => p.onNewDoc(id)} className="gap-2.5 text-[13px]">
                  <AppTile icon={a.icon} app={id} size={24} iconSize={14} />
                  <span className="flex-1">{appLabel(id, lang)}</span>
                  {id === p.app && <Check className="size-4 text-muted-foreground" />}
                </DropdownMenuItem>
              )
            })}
          </DropdownMenuContent>
        </DropdownMenu>

        <div className="flex items-center" role="group" aria-label={t('title.quickAccess')}>
          <IconButton icon={Save} label={t('title.save')} tooltip={t('title.saveTip')} onClick={() => p.onExec('file.save')} />
          <IconButton icon={Undo2} label={t('title.undo')} tooltip={t('title.undoTip')} disabled={p.readOnly || !p.canUndo} onClick={() => p.onExec('edit.undo')} />
          <IconButton icon={Redo2} label={t('title.redo')} tooltip={t('title.redoTip')} disabled={p.readOnly || !p.canRedo} onClick={() => p.onExec('edit.redo')} />
        </div>

        <div className="h-5 w-px shrink-0 bg-border" />

        <TitleInput title={p.title} ext={info.ext} onRename={p.onRename} readOnly={p.readOnly} />
        {!tablet && <E2EBadge fingerprint={p.fingerprint} />}
        {p.readOnly && (
          <Badge variant="secondary" className="h-5 shrink-0 gap-1 rounded-full px-2 text-[11px] font-medium">
            <Eye className="size-3" strokeWidth={2} />
            {t('title.readOnly')}
          </Badge>
        )}
        <SaveState status={p.status} compact={tablet} />
      </div>

      {!tablet && (
        <div className="absolute top-1/2 left-1/2 z-50 w-80 -translate-x-1/2 -translate-y-1/2 max-[1360px]:w-64">
          <TitleSearch ref={p.searchRef} app={p.app} onRun={p.onExec} onFind={p.onSearch} why={p.why} />
        </div>
      )}
      {!tablet && <div className="w-80 shrink-0 max-[1360px]:w-64" aria-hidden />}

      <div className="flex flex-1 items-center justify-end gap-2">
        {p.following && (
          <span className="flex h-7 items-center gap-1.5 rounded-full border pr-1 pl-2.5 text-xs whitespace-nowrap" data-following="">
            {t('title.following', { name: p.following.name })}
            <button type="button" aria-label={t('title.stopFollowing')} onClick={() => p.onFollow(null)} className="flex size-5 items-center justify-center rounded-full hover:bg-accent">
              <X className="size-3" strokeWidth={2} />
            </button>
          </span>
        )}
        <PresenceStack people={p.people} following={p.following?.clientId ?? null} onFollow={p.onFollow} max={tablet ? 2 : 3} />
        <div className="flex items-center gap-0.5">
          {tablet && (
            <Popover open={searchOpen} onOpenChange={setSearchOpen}>
              <PopoverTrigger asChild>
                <IconButton icon={Search} label={t('title.searchShort')} size={32} />
              </PopoverTrigger>
              <PopoverContent align="end" className="w-80 p-2">
                <TitleSearch ref={p.searchRef} app={p.app} onRun={(c, a) => (setSearchOpen(false), p.onExec(c, a))} onFind={(q) => p.onSearch(q)} why={p.why} />
              </PopoverContent>
            </Popover>
          )}
          <IconButton icon={Sparkles} label={t('title.ai')} tooltip={t('title.aiTip')} size={32} active={p.pane === 'ai'} onClick={() => p.onExec('pane.ai')} data-pane-toggle="ai" />
          <IconButton icon={MessageSquare} label={t('title.comments')} size={32} active={p.pane === 'comments'} onClick={() => p.onExec('pane.comments')} data-pane-toggle="comments" />
          <IconButton icon={History} label={t('title.history')} size={32} active={p.pane === 'history'} onClick={() => p.onExec('pane.history')} data-pane-toggle="history" />
          <NotificationBell size={32} />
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

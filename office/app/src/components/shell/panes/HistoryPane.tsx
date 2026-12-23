import { Bookmark, CopyPlus, Ellipsis, Eye, GitCompareArrows, History, Plus, RotateCcw, Tag, X } from 'lucide-react'
import { useState } from 'react'

import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { Checkbox } from '@/components/ui/checkbox'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { Switch } from '@/components/ui/switch'
import type { VersionInfo } from '@/integration/types'
import { dayLabel, formatTime, useT } from '@/lib/i18n'
import { cn } from '@/lib/utils'

import { AiAvatar, IconButton, PersonAvatar } from '../common'
import { PaneHeader } from './PaneHeader'

/** The id of the live state (the document as it is now) in the history list. */
export const LIVE = 'live'

export type HistoryVersion = VersionInfo & { authors?: { id: string; name: string; ai?: boolean; color?: string }[] }

export function groupVersions<T extends { createdAt: number }>(list: T[], now = Date.now()) {
  const groups: { label: string; entries: T[] }[] = []
  for (const v of list) {
    const label = dayLabel(v.createdAt, undefined, now)
    const g = groups.find((x) => x.label === label)
    if (g) g.entries.push(v)
    else groups.push({ label, entries: [v] })
  }
  return groups
}

/** Only named versions (the filter of Google Docs). */
export function namedOnly<T extends { label?: string }>(list: T[]): T[] {
  return list.filter((v) => !!v.label)
}

/** Writers of a version: the list from the sync adapter when it has one, else the person who saved it. */
export function authorsOf(v: HistoryVersion): { id: string; name: string; ai?: boolean; color?: string }[] {
  return v.authors?.length ? v.authors : [v.author]
}

const PALETTE = ['#0f766e', '#57534e', '#9f1239', '#1e40af', '#854d0e', '#3f6212', '#6b21a8', '#0e7490']
export function colorFor(id: string): string {
  let h = 0
  for (const c of id) h = (h * 31 + c.charCodeAt(0)) >>> 0
  return PALETTE[h % PALETTE.length]
}

export interface HistoryPaneProps {
  versions: HistoryVersion[]
  selectedId: string | null
  previewId: string | null
  meId: string
  meColor: string
  readOnly?: boolean
  /** Ids of the two versions being compared (older, newer), or null. */
  comparing?: [string, string] | null
  onSelect: (id: string) => void
  onPreview: (id: string | null) => void
  onRestore: (id: string) => void
  onName: (id: string, label: string) => void
  onCreate: (label?: string) => void
  onCopy?: (id: string) => void
  onCompare: (a: string, b: string) => void
  onClose: () => void
}

export function HistoryPane(p: HistoryPaneProps) {
  const t = useT()
  const [naming, setNaming] = useState<string | null>(null)
  const [draft, setDraft] = useState('')
  const [creating, setCreating] = useState(false)
  const [named, setNamed] = useState(false)
  const [picking, setPicking] = useState(false)
  const [picked, setPicked] = useState<string[]>([])
  const selected = p.selectedId === LIVE ? null : p.versions.find((v) => v.id === p.selectedId)
  const shown = named ? namedOnly(p.versions) : p.versions

  const commitName = (id: string) => {
    if (draft.trim()) p.onName(id, draft.trim())
    setNaming(null)
  }
  const togglePick = (id: string) =>
    setPicked((cur) => {
      if (cur.includes(id)) return cur.filter((x) => x !== id)
      return [...cur, id].slice(-2)
    })
  const startCompare = () => {
    if (picked.length !== 2) return
    // Older first: the live state is always the newer one.
    const at = (id: string) => (id === LIVE ? Infinity : (p.versions.find((v) => v.id === id)?.createdAt ?? 0))
    const [a, b] = [...picked].sort((x, y) => at(x) - at(y))
    setPicking(false)
    setPicked([])
    p.onCompare(a, b)
  }

  const nameOf = (a: { id: string; name: string }) => (a.id === p.meId ? t('common.you') : a.name)

  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-pane="history">
      <PaneHeader
        icon={History}
        title={t('history.title')}
        onClose={p.onClose}
        actions={
          !p.readOnly && (
            <IconButton
              icon={Plus}
              label={t('history.saveCurrent')}
              size={28}
              onClick={() => {
                setCreating(true)
                setDraft('')
              }}
            />
          )
        }
      />
      {creating && (
        <form
          className="flex items-center gap-2 border-b p-3"
          onSubmit={(e) => {
            e.preventDefault()
            p.onCreate(draft.trim() || undefined)
            setCreating(false)
          }}
        >
          <input
            autoFocus
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            placeholder={t('history.namePlaceholder')}
            aria-label={t('history.newName')}
            className="h-8 min-w-0 flex-1 rounded-md border bg-background px-2.5 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
          />
          <Button type="submit" size="sm" className="h-8 text-[13px]">
            {t('common.save')}
          </Button>
          <Button type="button" size="sm" variant="ghost" className="h-8 text-[13px]" onClick={() => setCreating(false)}>
            {t('common.cancel')}
          </Button>
        </form>
      )}
      <div className="flex items-center gap-2 border-b px-4 py-2">
        <Switch id="history-named" checked={named} onCheckedChange={setNamed} aria-label={t('history.namedOnly')} data-named-only="" />
        <label htmlFor="history-named" className="text-xs text-muted-foreground">
          {t('history.namedOnly')}
        </label>
        <Button
          size="sm"
          variant={picking ? 'secondary' : 'ghost'}
          className="ml-auto h-7 gap-1.5 px-2 text-xs"
          aria-pressed={picking}
          data-compare-mode=""
          onClick={() => {
            setPicking((x) => !x)
            setPicked([])
          }}
        >
          <GitCompareArrows className="size-3.5" strokeWidth={1.75} />
          {t('history.compare')}
        </Button>
      </div>
      {picking && (
        <div className="flex items-center gap-2 border-b bg-muted/50 px-4 py-2 text-xs" role="status" data-compare-bar="">
          <span className="min-w-0 flex-1 text-muted-foreground">{picked.length < 2 ? t('history.pickTwo', { n: 2 - picked.length }) : t('history.pickedTwo')}</span>
          <Button size="sm" className="h-7 px-2.5 text-xs" disabled={picked.length !== 2} onClick={startCompare} data-compare-start="">
            {t('history.compareStart')}
          </Button>
        </div>
      )}
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="flex flex-col gap-4 px-2 py-3">
          {/* The live state: what everyone sees now. */}
          <div
            className={cn('group relative flex min-h-12 items-center gap-3 rounded-md px-2 py-1.5 transition-colors hover:bg-accent', (p.selectedId === LIVE || (!p.selectedId && !p.previewId)) && 'bg-accent')}
            data-version={LIVE}
          >
            <button type="button" className="absolute inset-0 rounded-md outline-none focus-visible:ring-2 focus-visible:ring-ring" aria-label={t('history.liveLabel')} aria-pressed={p.selectedId === LIVE} onClick={() => (picking ? togglePick(LIVE) : (p.onSelect(LIVE), p.onPreview(null)))} />
            {picking && (
              <Checkbox checked={picked.includes(LIVE)} onCheckedChange={() => togglePick(LIVE)} aria-label={t('history.pickVersion', { name: t('history.live') })} className="relative z-10" />
            )}
            <span className="flex size-6 shrink-0 items-center justify-center rounded-full border border-dashed">
              <span className="size-2 rounded-full bg-foreground" />
            </span>
            <div className="pointer-events-none flex min-w-0 flex-1 flex-col gap-0.5">
              <span className="flex items-center gap-2 text-[13px] leading-5 font-medium">
                {t('history.live')}
                <Badge variant="outline" className="h-4 rounded-sm bg-background px-1 text-[10px] leading-none font-medium" data-current="">
                  {t('history.current')}
                </Badge>
              </span>
              <span className="text-xs leading-4 text-muted-foreground">{t('history.liveText')}</span>
            </div>
          </div>

          {shown.length === 0 && <p className="px-2 py-8 text-center text-xs text-muted-foreground">{named ? t('history.emptyNamed') : t('history.empty')}</p>}
          {groupVersions(shown).map((g) => (
            <section key={g.label} className="flex flex-col gap-0.5" aria-label={g.label}>
              <h3 className="px-2 pb-1 text-[11px] text-muted-foreground">{g.label}</h3>
              {g.entries.map((e) => {
                const authors = authorsOf(e)
                const lead = authors[0]
                const name = authors.length > 1 ? `${nameOf(lead)} +${authors.length - 1}` : nameOf(lead)
                const time = formatTime(e.createdAt)
                const isSel = e.id === p.selectedId
                const isCmp = p.comparing?.includes(e.id)
                return (
                  <div key={e.id} className={cn('group relative flex min-h-14 items-center gap-3 rounded-md px-2 py-1.5 transition-colors hover:bg-accent', (isSel || isCmp) && 'bg-accent')} data-version={e.id} data-named={e.label ? '' : undefined}>
                    <button
                      type="button"
                      className="absolute inset-0 rounded-md outline-none focus-visible:ring-2 focus-visible:ring-ring"
                      aria-label={t('history.versionLabel', { time, name })}
                      aria-pressed={isSel}
                      onClick={() => (picking ? togglePick(e.id) : p.onSelect(e.id))}
                    />
                    {picking && <Checkbox checked={picked.includes(e.id)} onCheckedChange={() => togglePick(e.id)} aria-label={t('history.pickVersion', { name: e.label ?? time })} className="relative z-10" />}
                    <span className="flex shrink-0 items-center">
                      {authors.slice(0, 3).map((a, i) =>
                        a.ai ? (
                          <span key={a.id} className={cn('inline-flex', i > 0 && '-ml-2')}>
                            <AiAvatar size={24} iconSize={12} ring={i > 0} />
                          </span>
                        ) : (
                          <span key={a.id} className={cn('inline-flex', i > 0 && '-ml-2')}>
                            <PersonAvatar name={a.name} color={a.id === p.meId ? p.meColor : (a.color ?? colorFor(a.id))} size={24} ring={i > 0} />
                          </span>
                        ),
                      )}
                    </span>
                    <div className="pointer-events-none flex min-w-0 flex-1 flex-col gap-0.5">
                      <div className="flex items-center gap-2">
                        <span className="truncate text-[13px] leading-5 font-medium" data-version-author="">
                          {name}
                        </span>
                        {authors.some((a) => a.ai) && (
                          <Badge variant="outline" className="h-4 rounded-sm bg-background px-1 text-[10px] leading-none font-medium">
                            {t('common.ai')}
                          </Badge>
                        )}
                        <span className="ml-auto text-xs text-muted-foreground tabular-nums">{time}</span>
                      </div>
                      {naming === e.id ? null : (
                        <span className="flex min-w-0 items-center gap-1.5 text-xs leading-4 text-muted-foreground">
                          {e.label && (
                            <span className="flex shrink-0 items-center gap-1 font-medium text-foreground">
                              <Tag className="size-3" strokeWidth={2} />
                              {e.label}
                            </span>
                          )}
                          <span className="truncate">{e.summary}</span>
                        </span>
                      )}
                      {naming === e.id && (
                        <form
                          className="pointer-events-auto relative z-10"
                          onSubmit={(ev) => {
                            ev.preventDefault()
                            commitName(e.id)
                          }}
                        >
                          <input
                            autoFocus
                            value={draft}
                            onChange={(ev) => setDraft(ev.target.value)}
                            onBlur={() => commitName(e.id)}
                            onKeyDown={(ev) => ev.key === 'Escape' && setNaming(null)}
                            aria-label={t('history.versionName')}
                            className="h-7 w-full rounded-sm border bg-background px-2 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring"
                          />
                        </form>
                      )}
                    </div>
                    {!picking && (
                      <DropdownMenu>
                        <DropdownMenuTrigger asChild>
                          <button
                            type="button"
                            aria-label={t('history.actions')}
                            className="relative z-10 flex size-7 shrink-0 items-center justify-center rounded-sm opacity-0 group-hover:opacity-100 hover:bg-background focus-visible:opacity-100 focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none data-[state=open]:opacity-100"
                          >
                            <Ellipsis className="size-4" strokeWidth={1.75} />
                          </button>
                        </DropdownMenuTrigger>
                        <DropdownMenuContent align="end" className="w-56">
                          <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onPreview(e.id)}>
                            <Eye className="size-4" strokeWidth={1.75} /> {t('history.preview')}
                          </DropdownMenuItem>
                          <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onCompare(e.id, LIVE)}>
                            <GitCompareArrows className="size-4" strokeWidth={1.75} /> {t('history.compareWithLive')}
                          </DropdownMenuItem>
                          <DropdownMenuItem
                            className="gap-2.5 text-[13px]"
                            disabled={p.readOnly}
                            onSelect={() => {
                              setNaming(e.id)
                              setDraft(e.label ?? '')
                            }}
                          >
                            <Bookmark className="size-4" strokeWidth={1.75} /> {t('history.name')}
                          </DropdownMenuItem>
                          {p.onCopy && (
                            <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onCopy!(e.id)}>
                              <CopyPlus className="size-4" strokeWidth={1.75} /> {t('history.copy')}
                            </DropdownMenuItem>
                          )}
                          <DropdownMenuItem className="gap-2.5 text-[13px]" disabled={p.readOnly} onSelect={() => p.onRestore(e.id)}>
                            <RotateCcw className="size-4" strokeWidth={1.75} /> {t('history.restore')}
                          </DropdownMenuItem>
                        </DropdownMenuContent>
                      </DropdownMenu>
                    )}
                  </div>
                )
              })}
            </section>
          ))}
        </div>
      </div>
      <div className="flex shrink-0 items-center gap-2 border-t p-3">
        {p.previewId ? (
          <Button size="sm" variant="outline" className="h-8 px-3 text-[13px]" onClick={() => p.onPreview(null)}>
            <X className="size-4" strokeWidth={1.75} />
            {t('common.close')}
          </Button>
        ) : (
          <Button size="sm" variant="outline" className="h-8 px-3 text-[13px]" disabled={!selected} onClick={() => selected && p.onPreview(selected.id)}>
            <Eye className="size-4" strokeWidth={1.75} />
            {t('history.preview')}
          </Button>
        )}
        <Button size="sm" className="h-8 min-w-0 flex-1 px-3 text-[13px]" disabled={p.readOnly || !selected} onClick={() => selected && p.onRestore(selected.id)} data-restore="">
          {t('history.restore')}
        </Button>
        <Button size="sm" variant="ghost" className="h-8 px-2.5 text-[13px]" disabled={!selected} onClick={() => selected && p.onCompare(selected.id, LIVE)} data-compare-live="">
          {t('history.compare')}
        </Button>
      </div>
    </div>
  )
}

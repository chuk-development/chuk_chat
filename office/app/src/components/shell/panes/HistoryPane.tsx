import { Bookmark, Ellipsis, Eye, History, Plus, RotateCcw, Tag, X } from 'lucide-react'
import { useState } from 'react'

import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import type { VersionInfo } from '@/integration/types'
import { cn } from '@/lib/utils'

import { AiAvatar, IconButton, PersonAvatar, Tip } from '../common'
import { PaneHeader } from './PaneHeader'

function dayLabel(ms: number, now = Date.now()) {
  const d = new Date(ms)
  const today = new Date(now)
  if (d.toDateString() === today.toDateString()) return 'Heute'
  if (d.toDateString() === new Date(now - 86400000).toDateString()) return 'Gestern'
  return d.toLocaleDateString('de-DE', { weekday: 'long', day: 'numeric', month: 'long' })
}

export function groupVersions(list: VersionInfo[]) {
  const groups: { label: string; entries: VersionInfo[] }[] = []
  for (const v of list) {
    const label = dayLabel(v.createdAt)
    const g = groups.find((x) => x.label === label)
    if (g) g.entries.push(v)
    else groups.push({ label, entries: [v] })
  }
  return groups
}

const COLORS: Record<string, string> = { anna: '#0f766e', jonas: '#57534e', lena: '#9f1239' }

export interface HistoryPaneProps {
  versions: VersionInfo[]
  selectedId: string | null
  previewId: string | null
  meId: string
  meColor: string
  readOnly?: boolean
  onSelect: (id: string) => void
  onPreview: (id: string | null) => void
  onRestore: (id: string) => void
  onName: (id: string, label: string) => void
  onCreate: (label?: string) => void
  onClose: () => void
}

export function HistoryPane(p: HistoryPaneProps) {
  const [naming, setNaming] = useState<string | null>(null)
  const [draft, setDraft] = useState('')
  const [creating, setCreating] = useState(false)
  const latest = p.versions[0]?.id
  const selected = p.versions.find((v) => v.id === p.selectedId)

  const commitName = (id: string) => {
    if (draft.trim()) p.onName(id, draft.trim())
    setNaming(null)
  }

  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-pane="history">
      <PaneHeader
        icon={History}
        title="Versionsverlauf"
        onClose={p.onClose}
        actions={
          !p.readOnly && (
            <IconButton
              icon={Plus}
              label="Aktuelle Version speichern"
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
            placeholder="Name der Version (optional)"
            aria-label="Name der neuen Version"
            className="h-8 min-w-0 flex-1 rounded-md border bg-background px-2.5 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
          />
          <Button type="submit" size="sm" className="h-8 text-[13px]">
            Speichern
          </Button>
          <Button type="button" size="sm" variant="ghost" className="h-8 text-[13px]" onClick={() => setCreating(false)}>
            Abbrechen
          </Button>
        </form>
      )}
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="flex flex-col gap-4 px-2 py-3">
          {p.versions.length === 0 && <p className="px-2 py-8 text-center text-xs text-muted-foreground">Noch keine Versionen. Versionen entstehen beim Bearbeiten von selbst.</p>}
          {groupVersions(p.versions).map((g) => (
            <section key={g.label} className="flex flex-col gap-0.5" aria-label={g.label}>
              <h3 className="px-2 pb-1 text-[11px] text-muted-foreground">{g.label}</h3>
              {g.entries.map((e) => {
                const mine = e.author.id === p.meId
                const name = mine ? 'Du' : e.author.name
                const time = new Date(e.createdAt).toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })
                const isSel = e.id === p.selectedId
                return (
                  <div
                    key={e.id}
                    className={cn('group relative flex min-h-14 items-center gap-3 rounded-md px-2 py-1.5 transition-colors hover:bg-accent', isSel && 'bg-accent')}
                    data-version={e.id}
                  >
                    <button type="button" className="absolute inset-0 rounded-md outline-none focus-visible:ring-2 focus-visible:ring-ring" aria-label={`Version ${time} von ${name}`} aria-pressed={isSel} onClick={() => p.onSelect(e.id)} />
                    {e.author.ai ? <AiAvatar size={24} iconSize={12} /> : <PersonAvatar name={name} color={mine ? p.meColor : (COLORS[e.author.id] ?? '#52525b')} size={24} />}
                    <div className="pointer-events-none flex min-w-0 flex-1 flex-col gap-0.5">
                      <div className="flex items-center gap-2">
                        <span className="text-[13px] leading-5 font-medium">{name}</span>
                        {e.author.ai && (
                          <Badge variant="outline" className="h-4 rounded-sm bg-background px-1 text-[10px] leading-none font-medium">
                            KI
                          </Badge>
                        )}
                        {e.id === latest && <span className="text-[11px] text-muted-foreground">Aktuell</span>}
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
                            aria-label="Versionsname"
                            className="h-7 w-full rounded-sm border bg-background px-2 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring"
                          />
                        </form>
                      )}
                    </div>
                    <DropdownMenu>
                      <DropdownMenuTrigger asChild>
                        <button
                          type="button"
                          aria-label="Aktionen für diese Version"
                          className="relative z-10 flex size-7 shrink-0 items-center justify-center rounded-sm opacity-0 group-hover:opacity-100 hover:bg-background focus-visible:opacity-100 focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none data-[state=open]:opacity-100"
                        >
                          <Ellipsis className="size-4" strokeWidth={1.75} />
                        </button>
                      </DropdownMenuTrigger>
                      <DropdownMenuContent align="end" className="w-52">
                        <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => p.onPreview(e.id)}>
                          <Eye className="size-4" strokeWidth={1.75} /> Vorschau
                        </DropdownMenuItem>
                        <DropdownMenuItem
                          className="gap-2.5 text-[13px]"
                          disabled={p.readOnly}
                          onSelect={() => {
                            setNaming(e.id)
                            setDraft(e.label ?? '')
                          }}
                        >
                          <Bookmark className="size-4" strokeWidth={1.75} /> Version benennen
                        </DropdownMenuItem>
                        <DropdownMenuItem className="gap-2.5 text-[13px]" disabled={p.readOnly || e.id === latest} onSelect={() => p.onRestore(e.id)}>
                          <RotateCcw className="size-4" strokeWidth={1.75} /> Wiederherstellen
                        </DropdownMenuItem>
                      </DropdownMenuContent>
                    </DropdownMenu>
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
            Schließen
          </Button>
        ) : (
          <Button size="sm" variant="outline" className="h-8 px-3 text-[13px]" disabled={!selected} onClick={() => selected && p.onPreview(selected.id)}>
            <Eye className="size-4" strokeWidth={1.75} />
            Vorschau
          </Button>
        )}
        <Button size="sm" className="h-8 min-w-0 flex-1 px-3 text-[13px]" disabled={p.readOnly || !selected || selected.id === latest} onClick={() => selected && p.onRestore(selected.id)} data-restore="">
          Wiederherstellen
        </Button>
        <Tip label="Vergleichen kommt bald">
          <span>
            <Button size="sm" variant="ghost" className="h-8 px-2.5 text-[13px]" disabled>
              Vergleichen
            </Button>
          </span>
        </Tip>
      </div>
    </div>
  )
}

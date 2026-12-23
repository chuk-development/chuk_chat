import { Check, Ellipsis, MessageSquare, MessageSquarePlus, RotateCcw, Trash2 } from 'lucide-react'
import { useState, useSyncExternalStore } from 'react'

import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import type { CommentAuthor, CommentsApi, CommentThread } from '@/integration/comments'
import { formatRelative } from '@/lib/i18n'
import { cn } from '@/lib/utils'

import { AiAvatar, IconButton, PersonAvatar } from '../common'
import { PaneHeader } from './PaneHeader'

export type CommentFilter = 'open' | 'resolved' | 'all'

export function filterThreads(list: CommentThread[], f: CommentFilter) {
  return list.filter((t) => (f === 'all' ? true : f === 'open' ? !t.resolved : t.resolved))
}

function Composer({ placeholder, onSubmit, onCancel, autoFocus, submitLabel = 'Kommentieren' }: { placeholder: string; onSubmit: (t: string) => void; onCancel?: () => void; autoFocus?: boolean; submitLabel?: string }) {
  const [v, setV] = useState('')
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault()
        if (!v.trim()) return
        onSubmit(v.trim())
        setV('')
      }}
      className="flex flex-col gap-2"
    >
      <textarea
        autoFocus={autoFocus}
        rows={2}
        value={v}
        onChange={(e) => setV(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
            e.preventDefault()
            if (v.trim()) {
              onSubmit(v.trim())
              setV('')
            }
          }
          if (e.key === 'Escape') onCancel?.()
        }}
        placeholder={placeholder}
        aria-label={placeholder}
        className="w-full resize-none rounded-md border bg-background px-2.5 py-2 text-[13px] leading-5 outline-none placeholder:text-muted-foreground focus-visible:border-ring focus-visible:ring-2 focus-visible:ring-ring/40"
      />
      <div className="flex justify-end gap-2">
        {onCancel && (
          <Button type="button" variant="ghost" size="sm" className="h-7 px-2.5 text-xs" onClick={onCancel}>
            Abbrechen
          </Button>
        )}
        <Button type="submit" size="sm" className="h-7 px-2.5 text-xs" disabled={!v.trim()}>
          {submitLabel}
        </Button>
      </div>
    </form>
  )
}

function Author({ a, me }: { a: CommentAuthor; me: string }) {
  void me
  return a.ai ? <AiAvatar size={24} iconSize={12} /> : <PersonAvatar name={a.name} color={a.color} size={24} />
}

export function CommentsPane({
  api,
  me,
  composing,
  composeAnchor,
  onCompose,
  onComposeDone,
  onClose,
  readOnly,
  activeId,
  onSelect,
  onError,
}: {
  api: CommentsApi
  me: CommentAuthor
  composing: boolean
  composeAnchor: string
  onCompose: () => void
  onComposeDone: () => void
  onClose: () => void
  readOnly?: boolean
  activeId?: string | null
  onSelect?: (id: string) => void
  onError?: (message: string) => void
}) {
  const guard = (fn: () => void) => {
    try {
      fn()
      return true
    } catch (e) {
      onError?.(e instanceof Error ? e.message : String(e))
      return false
    }
  }
  const all = useSyncExternalStore(api.subscribe, api.list)
  const [filter, setFilter] = useState<CommentFilter>('open')
  const [replying, setReplying] = useState<string | null>(null)
  const list = filterThreads(all, filter)
  const counts = { open: filterThreads(all, 'open').length, resolved: filterThreads(all, 'resolved').length, all: all.length }

  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-pane="comments">
      <PaneHeader
        icon={MessageSquare}
        title="Kommentare"
        onClose={onClose}
        actions={!readOnly && !composing && <IconButton icon={MessageSquarePlus} label="Neuer Kommentar" size={28} onClick={onCompose} />}
      />
      <div className="flex items-center gap-1 border-b px-3 py-2" role="radiogroup" aria-label="Filter">
        {(['open', 'resolved', 'all'] as CommentFilter[]).map((f) => (
          <button
            key={f}
            type="button"
            role="radio"
            aria-checked={filter === f}
            onClick={() => setFilter(f)}
            className={cn('flex h-7 items-center gap-1.5 rounded-md px-2.5 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring', filter === f ? 'bg-accent font-medium text-foreground' : 'text-muted-foreground hover:text-foreground')}
          >
            {f === 'open' ? 'Offen' : f === 'resolved' ? 'Erledigt' : 'Alle'}
            <span className="text-muted-foreground tabular-nums">{counts[f]}</span>
          </button>
        ))}
      </div>
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="flex flex-col gap-3 p-3">
          {composing && (
            <div className="flex flex-col gap-2 rounded-lg border p-3" data-new-comment="">
              <div className="flex items-center gap-2">
                <Author a={me} me={me.id} />
                <span className="text-[13px] font-medium">Du</span>
              </div>
              <blockquote className="truncate border-l-2 pl-2 text-xs text-muted-foreground">{composeAnchor}</blockquote>
              <Composer
                autoFocus
                placeholder="Kommentar schreiben …"
                onSubmit={(text) => {
                  if (!guard(() => api.add(composeAnchor, text, me))) return
                  onComposeDone()
                  setFilter('open')
                }}
                onCancel={onComposeDone}
              />
            </div>
          )}
          {list.length === 0 && !composing && (
            <div className="flex flex-col items-center gap-2 px-4 py-12 text-center">
              <MessageSquare className="size-5 text-muted-foreground" strokeWidth={1.75} />
              <div className="text-[13px] font-medium">{filter === 'resolved' ? 'Keine erledigten Kommentare' : 'Keine offenen Kommentare'}</div>
              <p className="text-xs leading-5 text-muted-foreground">Markiere Text und wähle „Neuer Kommentar“ oder drücke Strg+Alt+M.</p>
            </div>
          )}
          {list.map((t) => (
            <article
              key={t.id}
              className={cn('flex flex-col gap-2 rounded-lg border p-3', t.resolved && 'bg-muted/40', activeId === t.id && 'border-ring')}
              data-thread={t.id}
              aria-current={activeId === t.id ? 'true' : undefined}
              aria-label={`Kommentar von ${t.author.name}`}
              onClick={(e) => {
                if ((e.target as HTMLElement).closest('button,textarea,input,[role=menu]')) return
                onSelect?.(t.id)
              }}
            >
              <div className="flex items-center gap-2">
                <Author a={t.author} me={me.id} />
                <div className="flex min-w-0 flex-1 flex-col">
                  <span className="truncate text-[13px] leading-5 font-medium">{t.author.id === me.id ? 'Du' : t.author.name}</span>
                  <span className="text-[11px] leading-4 text-muted-foreground">{formatRelative(t.createdAt)}</span>
                </div>
                {!readOnly && (
                  <IconButton
                    icon={t.resolved ? RotateCcw : Check}
                    label={t.resolved ? 'Wieder öffnen' : 'Als erledigt markieren'}
                    size={28}
                    onClick={() => guard(() => api.setResolved(t.id, !t.resolved))}
                  />
                )}
                {!readOnly && (
                  <DropdownMenu>
                    <DropdownMenuTrigger asChild>
                      <IconButton icon={Ellipsis} label="Weitere Aktionen" size={28} />
                    </DropdownMenuTrigger>
                    <DropdownMenuContent align="end" className="w-44">
                      <DropdownMenuItem variant="destructive" className="gap-2.5 text-[13px]" onSelect={() => guard(() => api.remove(t.id))}>
                        <Trash2 className="size-4" strokeWidth={1.75} /> Löschen
                      </DropdownMenuItem>
                    </DropdownMenuContent>
                  </DropdownMenu>
                )}
              </div>
              <blockquote className="truncate border-l-2 pl-2 text-xs text-muted-foreground">{t.anchor}</blockquote>
              <p className="text-[13px] leading-5">{t.text}</p>
              {t.replies.map((r) => (
                <div key={r.id} className="flex gap-2 border-t pt-2">
                  <Author a={r.author} me={me.id} />
                  <div className="flex min-w-0 flex-col">
                    <span className="text-xs">
                      <span className="font-medium">{r.author.id === me.id ? 'Du' : r.author.name}</span>
                      <span className="text-muted-foreground"> · {formatRelative(r.createdAt)}</span>
                    </span>
                    <p className="text-[13px] leading-5">{r.text}</p>
                  </div>
                </div>
              ))}
              {!readOnly &&
                !t.resolved &&
                (replying === t.id ? (
                  <Composer
                    autoFocus
                    placeholder="Antworten …"
                    submitLabel="Antworten"
                    onSubmit={(text) => {
                      if (guard(() => api.reply(t.id, text, me))) setReplying(null)
                    }}
                    onCancel={() => setReplying(null)}
                  />
                ) : (
                  <button type="button" onClick={() => setReplying(t.id)} className="h-8 rounded-md border px-2.5 text-left text-xs text-muted-foreground outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring">
                    Antworten …
                  </button>
                ))}
            </article>
          ))}
        </div>
      </div>
    </div>
  )
}

import { AtSign, Check, Ellipsis, LocateFixed, MessageSquare, MessageSquarePlus, RotateCcw, Trash2 } from 'lucide-react'
import { useMemo, useRef, useState, useSyncExternalStore } from 'react'

import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import type { CommentAuthor, CommentsApi, CommentThread } from '@/integration/comments'
import { formatRelative, useT, type I18nKey } from '@/lib/i18n'
import { mentionQuery, mentionsPerson, splitMentions } from '@/lib/mentions'
import { cn } from '@/lib/utils'

import { AiAvatar, IconButton, PersonAvatar } from '../common'
import { PaneHeader } from './PaneHeader'
import { countRender } from '@/lib/renderCount'

export type CommentFilter = 'open' | 'resolved' | 'mine' | 'mentions' | 'all'

export const COMMENT_FILTERS: CommentFilter[] = ['open', 'mine', 'mentions', 'resolved', 'all']

const FILTER_KEY: Record<CommentFilter, I18nKey> = {
  open: 'comments.filterOpen',
  resolved: 'comments.filterResolved',
  mine: 'comments.filterMine',
  mentions: 'comments.filterMentions',
  all: 'comments.filterAll',
}

/** Pure filter (tested). "mine" = started or answered by me; "mentions" = names me, open or resolved. */
export function filterThreads(list: CommentThread[], f: CommentFilter, me?: { id: string; name: string }) {
  return list.filter((t) => {
    switch (f) {
      case 'all':
        return true
      case 'open':
        return !t.resolved
      case 'resolved':
        return t.resolved
      case 'mine':
        return !!me && (t.author.id === me.id || t.replies.some((r) => r.author.id === me.id))
      case 'mentions':
        return !!me && (mentionsPerson(t.text, me.name, t.mentions) || t.replies.some((r) => mentionsPerson(r.text, me.name, r.mentions)))
    }
  })
}

export interface MentionPerson {
  id: string
  name: string
  color: string
}

/** Text with @mentions drawn as chips. */
function MentionText({ text, known, className }: { text: string; known: string[]; className?: string }) {
  return (
    <p className={cn('text-[13px] leading-5 break-words whitespace-pre-wrap', className)}>
      {splitMentions(text, known).map((p, i) =>
        p.mention ? (
          <span key={i} className="rounded-sm bg-muted px-0.5 font-medium text-foreground" data-mention="">
            {p.text}
          </span>
        ) : (
          <span key={i}>{p.text}</span>
        ),
      )}
    </p>
  )
}

/** Textarea with @mention suggestions (people of the document). */
function Composer({ placeholder, onSubmit, onCancel, autoFocus, submitLabel, people }: { placeholder: string; onSubmit: (t: string) => void; onCancel?: () => void; autoFocus?: boolean; submitLabel: string; people: MentionPerson[] }) {
  const t = useT()
  const [v, setV] = useState('')
  const [caret, setCaret] = useState(0)
  const [active, setActive] = useState(0)
  const [closed, setClosed] = useState(false)
  const ref = useRef<HTMLTextAreaElement>(null)
  const mq = mentionQuery(v, caret)
  const matches = useMemo(() => {
    if (!mq) return []
    const q = mq.query.toLocaleLowerCase('de')
    return people.filter((p) => p.name.toLocaleLowerCase('de').split(/\s+/).some((w) => w.startsWith(q)) || p.name.toLocaleLowerCase('de').startsWith(q)).slice(0, 6)
  }, [mq, people])
  const showList = !!mq && matches.length > 0 && !closed

  const insert = (p: MentionPerson) => {
    if (!mq) return
    const next = `${v.slice(0, mq.start)}@${p.name} ${v.slice(caret)}`
    const pos = mq.start + p.name.length + 2
    setV(next)
    setCaret(pos)
    requestAnimationFrame(() => {
      ref.current?.focus()
      ref.current?.setSelectionRange(pos, pos)
    })
  }
  const submit = () => {
    if (!v.trim()) return
    onSubmit(v.trim())
    setV('')
    setCaret(0)
  }

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault()
        submit()
      }}
      className="relative flex flex-col gap-2"
    >
      <textarea
        ref={ref}
        autoFocus={autoFocus}
        rows={2}
        value={v}
        onChange={(e) => {
          setV(e.target.value)
          setCaret(e.target.selectionStart)
          setClosed(false)
          setActive(0)
        }}
        onSelect={(e) => setCaret((e.target as HTMLTextAreaElement).selectionStart)}
        onKeyDown={(e) => {
          if (showList) {
            if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
              e.preventDefault()
              setActive((a) => (a + (e.key === 'ArrowDown' ? 1 : -1) + matches.length) % matches.length)
              return
            }
            if (e.key === 'Enter' || e.key === 'Tab') {
              e.preventDefault()
              insert(matches[active])
              return
            }
            if (e.key === 'Escape') {
              e.preventDefault()
              e.stopPropagation()
              setClosed(true)
              return
            }
          }
          if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
            e.preventDefault()
            submit()
          }
          if (e.key === 'Escape') onCancel?.()
        }}
        placeholder={placeholder}
        aria-label={placeholder}
        aria-autocomplete="list"
        aria-expanded={showList}
        className="w-full resize-none rounded-md border bg-background px-2.5 py-2 text-[13px] leading-5 outline-none placeholder:text-muted-foreground focus-visible:border-ring focus-visible:ring-2 focus-visible:ring-ring/40"
      />
      {showList && (
        <ul role="listbox" aria-label={t('comments.mentionPeople')} className="absolute top-[58px] left-0 z-30 w-60 rounded-md border bg-popover p-1 text-popover-foreground shadow-md" data-mention-list="">
          {matches.map((p, i) => (
            <li
              key={p.id}
              role="option"
              aria-selected={i === active}
              onMouseDown={(e) => {
                e.preventDefault()
                insert(p)
              }}
              onMouseEnter={() => setActive(i)}
              className={cn('flex cursor-default items-center gap-2 rounded-sm px-2 py-1.5 text-[13px]', i === active && 'bg-accent')}
            >
              <PersonAvatar name={p.name} color={p.color} size={20} />
              <span className="truncate">{p.name}</span>
            </li>
          ))}
        </ul>
      )}
      <div className="flex items-center justify-between gap-2">
        <IconButton
          icon={AtSign}
          label={t('comments.mention')}
          size={26}
          iconSize={14}
          className="text-muted-foreground"
          onClick={() => {
            const el = ref.current
            const pos = el?.selectionStart ?? v.length
            const pre = v.slice(0, pos)
            const add = pre && !/\s$/.test(pre) ? ' @' : '@'
            const next = pre + add + v.slice(pos)
            setV(next)
            setCaret(pos + add.length)
            setClosed(false)
            requestAnimationFrame(() => {
              el?.focus()
              el?.setSelectionRange(pos + add.length, pos + add.length)
            })
          }}
        />
        <div className="flex gap-2">
          {onCancel && (
            <Button type="button" variant="ghost" size="sm" className="h-7 px-2.5 text-xs" onClick={onCancel}>
              {t('common.cancel')}
            </Button>
          )}
          <Button type="submit" size="sm" className="h-7 px-2.5 text-xs" disabled={!v.trim()}>
            {submitLabel}
          </Button>
        </div>
      </div>
    </form>
  )
}

function Author({ a }: { a: CommentAuthor }) {
  return a.ai ? <AiAvatar size={24} iconSize={12} /> : <PersonAvatar name={a.name} color={a.color} size={24} />
}

export interface CommentsPaneProps {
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
  /** People to @mention (presence, members, contacts). */
  people?: MentionPerson[]
  /** Threads with unread notifications (dot). */
  unread?: Set<string>
  initialFilter?: CommentFilter
}

export function CommentsPane({ api, me, composing, composeAnchor, onCompose, onComposeDone, onClose, readOnly, activeId, onSelect, onError, people = [], unread, initialFilter = 'open' }: CommentsPaneProps) {
  countRender('CommentsPane')
  const t = useT()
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
  const [filter, setFilter] = useState<CommentFilter>(initialFilter)
  const [replying, setReplying] = useState<string | null>(null)
  const meRef = { id: me.id, name: me.name }
  const list = filterThreads(all, filter, meRef)
  const counts = Object.fromEntries(COMMENT_FILTERS.map((f) => [f, filterThreads(all, f, meRef).length])) as Record<CommentFilter, number>
  const known = useMemo(() => [...new Set([...people.map((p) => p.name), me.name, ...all.map((x) => x.author.name)])], [people, me.name, all])
  const mentionable = useMemo(() => {
    const m = new Map<string, MentionPerson>()
    for (const p of people) if (p.id !== me.id) m.set(p.id, p)
    for (const th of all) {
      if (th.author.id !== me.id && !th.author.ai) m.set(th.author.id, { id: th.author.id, name: th.author.name, color: th.author.color })
      for (const r of th.replies) if (r.author.id !== me.id && !r.author.ai) m.set(r.author.id, { id: r.author.id, name: r.author.name, color: r.author.color })
    }
    return [...m.values()].sort((a, b) => a.name.localeCompare(b.name, 'de'))
  }, [people, all, me.id])

  const emptyKey: I18nKey = filter === 'resolved' ? 'comments.emptyResolved' : filter === 'mine' ? 'comments.emptyMine' : filter === 'mentions' ? 'comments.emptyMentions' : filter === 'all' ? 'comments.emptyAll' : 'comments.emptyOpen'

  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-pane="comments">
      <PaneHeader icon={MessageSquare} title={t('comments.title')} onClose={onClose} actions={!readOnly && !composing && <IconButton icon={MessageSquarePlus} label={t('comments.new')} size={28} onClick={onCompose} />} />
      <div className="flex items-center gap-0.5 overflow-x-auto border-b px-2 py-2 [scrollbar-width:none]" role="radiogroup" aria-label={t('comments.filter')}>
        {COMMENT_FILTERS.map((f) => (
          <button
            key={f}
            type="button"
            role="radio"
            aria-checked={filter === f}
            data-filter={f}
            onClick={() => setFilter(f)}
            className={cn('flex h-7 shrink-0 items-center gap-1 rounded-md px-2 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring', filter === f ? 'bg-accent font-medium text-foreground' : 'text-muted-foreground hover:text-foreground')}
          >
            {t(FILTER_KEY[f])}
            <span className="text-muted-foreground tabular-nums">{counts[f]}</span>
          </button>
        ))}
      </div>
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="flex flex-col gap-3 p-3">
          {composing && (
            <div className="flex flex-col gap-2 rounded-lg border p-3" data-new-comment="">
              <div className="flex items-center gap-2">
                <Author a={me} />
                <span className="text-[13px] font-medium">{t('common.you')}</span>
              </div>
              <blockquote className="truncate border-l-2 pl-2 text-xs text-muted-foreground">{composeAnchor}</blockquote>
              <Composer
                autoFocus
                people={mentionable}
                placeholder={t('comments.write')}
                submitLabel={t('comments.submit')}
                onSubmit={(text) => {
                  if (!guard(() => api.add(composeAnchor, text, me))) return
                  onComposeDone()
                  if (filter !== 'all' && filter !== 'mine') setFilter('open')
                }}
                onCancel={onComposeDone}
              />
            </div>
          )}
          {list.length === 0 && !composing && (
            <div className="flex flex-col items-center gap-2 px-4 py-12 text-center" data-comments-empty="">
              <MessageSquare className="size-5 text-muted-foreground" strokeWidth={1.75} />
              <div className="text-[13px] font-medium">{t(emptyKey)}</div>
              <p className="text-xs leading-5 text-muted-foreground">{t('comments.emptyHint')}</p>
            </div>
          )}
          {list.map((th) => {
            const isNew = unread?.has(th.id)
            return (
              <article
                key={th.id}
                className={cn('relative flex flex-col gap-2 rounded-lg border p-3', th.resolved && 'bg-muted/40', activeId === th.id && 'border-ring')}
                data-thread={th.id}
                aria-current={activeId === th.id ? 'true' : undefined}
                aria-label={t('comments.by', { name: th.author.name })}
                onClick={(e) => {
                  if ((e.target as HTMLElement).closest('button,textarea,input,[role=menu],[role=listbox]')) return
                  onSelect?.(th.id)
                }}
              >
                <div className="flex items-center gap-2">
                  <Author a={th.author} />
                  <div className="flex min-w-0 flex-1 flex-col">
                    <span className="flex items-center gap-1.5 truncate text-[13px] leading-5 font-medium">
                      {th.author.id === me.id ? t('common.you') : th.author.name}
                      {isNew && <span className="size-1.5 shrink-0 rounded-full bg-foreground" aria-label={t('notify.unread')} data-unread="" />}
                    </span>
                    <span className="text-[11px] leading-4 text-muted-foreground">
                      {formatRelative(th.createdAt)}
                      {th.resolved ? ` · ${t('comments.resolved')}` : ''}
                    </span>
                  </div>
                  {!readOnly && (
                    <IconButton icon={th.resolved ? RotateCcw : Check} label={th.resolved ? t('comments.reopen') : t('comments.resolve')} size={28} onClick={() => guard(() => api.setResolved(th.id, !th.resolved))} />
                  )}
                  {!readOnly && (
                    <DropdownMenu>
                      <DropdownMenuTrigger asChild>
                        <IconButton icon={Ellipsis} label={t('common.moreActions')} size={28} />
                      </DropdownMenuTrigger>
                      <DropdownMenuContent align="end" className="w-44">
                        <DropdownMenuItem variant="destructive" className="gap-2.5 text-[13px]" onSelect={() => guard(() => api.remove(th.id))}>
                          <Trash2 className="size-4" strokeWidth={1.75} /> {t('common.delete')}
                        </DropdownMenuItem>
                      </DropdownMenuContent>
                    </DropdownMenu>
                  )}
                </div>
                {th.anchor && (
                  <button
                    type="button"
                    onClick={() => onSelect?.(th.id)}
                    className="group flex min-w-0 items-center gap-1.5 rounded-r-sm border-l-2 pl-2 text-left text-xs text-muted-foreground outline-none hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring"
                    aria-label={t('comments.jump', { anchor: th.anchor })}
                    data-jump=""
                  >
                    <span className="truncate">{th.anchor}</span>
                    <LocateFixed className="size-3.5 shrink-0 opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" strokeWidth={1.75} aria-hidden />
                  </button>
                )}
                <MentionText text={th.text} known={known} />
                {th.replies.map((r) => (
                  <div key={r.id} className="flex gap-2 border-t pt-2" data-reply={r.id}>
                    <Author a={r.author} />
                    <div className="flex min-w-0 flex-col">
                      <span className="text-xs">
                        <span className="font-medium">{r.author.id === me.id ? t('common.you') : r.author.name}</span>
                        <span className="text-muted-foreground"> · {formatRelative(r.createdAt)}</span>
                      </span>
                      <MentionText text={r.text} known={known} />
                    </div>
                  </div>
                ))}
                {!readOnly &&
                  !th.resolved &&
                  (replying === th.id ? (
                    <Composer autoFocus people={mentionable} placeholder={t('comments.replyPlaceholder')} submitLabel={t('comments.reply')} onSubmit={(text) => guard(() => api.reply(th.id, text, me)) && setReplying(null)} onCancel={() => setReplying(null)} />
                  ) : (
                    <button type="button" onClick={() => setReplying(th.id)} className="h-8 rounded-md border px-2.5 text-left text-xs text-muted-foreground outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring">
                      {t('comments.replyPlaceholder')}
                    </button>
                  ))}
              </article>
            )
          })}
        </div>
      </div>
    </div>
  )
}

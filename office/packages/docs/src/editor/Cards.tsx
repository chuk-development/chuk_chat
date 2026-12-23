import { useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { Check, RotateCcw, Sparkles, Trash2, X } from 'lucide-react'
import type { CommentThread } from '../collab/comments'
import type { SuggestionInfo } from '../extensions/suggestions'

export interface PersonInfo {
  id: string
  name: string
  color: string
}

export type CardItem =
  | { kind: 'comment'; key: string; y: number; thread: CommentThread }
  | { kind: 'suggestion'; key: string; y: number; parts: SuggestionInfo[] }
  | { kind: 'draft'; key: string; y: number }

export function initials(name: string) {
  const parts = name.trim().split(/\s+/)
  return ((parts[0]?.[0] ?? '') + (parts.length > 1 ? parts[parts.length - 1][0] : parts[0]?.[1] ?? '')).toUpperCase()
}

export function Avatar({ name, color, size = 18, ai = false }: { name: string; color: string; size?: number; ai?: boolean }) {
  if (ai || name === 'KI')
    return (
      <span className="od-avatar od-avatar-ai" style={{ width: size, height: size }} title="KI">
        <Sparkles size={Math.round(size * 0.6)} strokeWidth={1.75} />
      </span>
    )
  return (
    <span className="od-avatar" style={{ width: size, height: size, background: color, fontSize: Math.max(8, Math.round(size * 0.42)) }} title={name}>
      {initials(name)}
    </span>
  )
}

function time(ts: number) {
  const d = new Date(ts)
  const today = new Date()
  const hm = d.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })
  if (d.toDateString() === today.toDateString()) return `Heute, ${hm}`
  return `${d.toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit', year: 'numeric' })}, ${hm}`
}

function withMentions(text: string, known: string[]): ReactNode[] {
  const names = [...known].sort((a, b) => b.length - a.length)
  const out: ReactNode[] = []
  let rest = text
  let k = 0
  while (rest.length) {
    const i = rest.indexOf('@')
    if (i < 0) {
      out.push(rest)
      break
    }
    out.push(rest.slice(0, i))
    const after = rest.slice(i + 1)
    const name = names.find((n) => after.toLowerCase().startsWith(n.toLowerCase())) ?? /^[\p{L}\p{N}_.-]+/u.exec(after)?.[0]
    if (name) {
      out.push(
        <span key={k++} className="od-mention">
          @{after.slice(0, name.length)}
        </span>,
      )
      rest = after.slice(name.length)
    } else {
      out.push('@')
      rest = after
    }
  }
  return out
}

function MentionInput({
  value,
  onChange,
  people,
  placeholder,
  testId,
  onSubmit,
}: {
  value: string
  onChange: (v: string) => void
  people: PersonInfo[]
  placeholder: string
  testId: string
  onSubmit: () => void
}) {
  const ref = useRef<HTMLTextAreaElement>(null)
  const [caret, setCaret] = useState(0)
  const before = value.slice(0, caret)
  const m = /@([\p{L}\p{N}_.-]*)$/u.exec(before)
  const matches = m ? people.filter((p) => p.name.toLowerCase().startsWith(m[1].toLowerCase())).slice(0, 5) : []
  const pick = (p: PersonInfo) => {
    const start = caret - (m?.[0].length ?? 0)
    const next = value.slice(0, start) + '@' + p.name + ' ' + value.slice(caret)
    onChange(next)
    const pos = start + p.name.length + 2
    requestAnimationFrame(() => {
      ref.current?.focus()
      ref.current?.setSelectionRange(pos, pos)
      setCaret(pos)
    })
  }
  return (
    <div>
      <textarea
        ref={ref}
        className="od-input"
        data-testid={testId}
        value={value}
        placeholder={placeholder}
        autoFocus
        onChange={(e) => {
          onChange(e.target.value)
          setCaret(e.target.selectionStart)
        }}
        onSelect={(e) => setCaret((e.target as HTMLTextAreaElement).selectionStart)}
        onKeyDown={(e) => {
          if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
            e.preventDefault()
            onSubmit()
          }
        }}
      />
      {matches.length > 0 && (
        <div className="od-mention-list" role="listbox">
          {matches.map((p) => (
            <button key={p.id} type="button" className="od-mention-item" onMouseDown={(e) => (e.preventDefault(), pick(p))}>
              <Avatar name={p.name} color={p.color} size={18} />
              {p.name}
            </button>
          ))}
        </div>
      )}
    </div>
  )
}

const NODE_LABEL: Record<string, string> = {
  image: 'Bild',
  table: 'Tabelle',
  tableRow: 'Tabellenzeile',
  horizontalRule: 'Trennlinie',
  pageBreak: 'Seitenumbruch',
  tableOfContents: 'Inhaltsverzeichnis',
  textBox: 'Textfeld',
  bibliography: 'Literaturverzeichnis',
  bulletList: 'Liste',
  orderedList: 'Liste',
  taskList: 'Checkliste',
}

function suggestionLabel(parts: SuggestionInfo[]): { short: ReactNode; long: ReactNode } {
  const text = (t: SuggestionInfo['type']) => parts.filter((p) => p.type === t && !p.node).map((p) => p.text).join(' ')
  const del = text('deletion')
  const ins = text('insertion')
  const q = (s: string) => `„${s.length > 80 ? s.slice(0, 80) + '…' : s}“`
  const extra: ReactNode[] = []
  const shortExtra: string[] = []
  for (const p of parts) {
    if (p.type === 'format') {
      extra.push(<span key={p.id + 'f'}>Formatiert: {p.detail ?? 'Format'}</span>)
      shortExtra.push(`Formatiert: ${p.detail ?? 'Format'}`)
    } else if (p.type === 'split') {
      extra.push(<span key={p.id + 's'}>Neuer Absatz</span>)
      shortExtra.push('Neuer Absatz')
    } else if (p.type === 'join') {
      extra.push(<span key={p.id + 'j'}>Absätze verbunden</span>)
      shortExtra.push('Absätze verbunden')
    } else if (p.node) {
      const n = NODE_LABEL[p.node] ?? 'Element'
      extra.push(
        <span key={p.id + 'n'} className={p.type === 'insertion' ? 'od-chip-ins' : 'od-chip-del'}>
          {n} {p.type === 'insertion' ? 'eingefügt' : 'gelöscht'}
        </span>,
      )
      shortExtra.push(`${n} ${p.type === 'insertion' ? 'eingefügt' : 'gelöscht'}`)
    }
  }
  const sep = (list: ReactNode[]) => list.flatMap((x, i) => (i ? [<span key={'sep' + i}> · </span>, x] : [x]))
  let short: ReactNode
  let long: ReactNode
  if (del && ins) {
    short = <span className="od-chip-ins">{ins}</span>
    long = (
      <>
        Ersetzt <span className="od-chip-del">{q(del)}</span> durch <span className="od-chip-ins">{q(ins)}</span>
      </>
    )
  } else if (ins) {
    short = <span className="od-chip-ins">{ins}</span>
    long = (
      <>
        Eingefügt: <span className="od-chip-ins">{q(ins)}</span>
      </>
    )
  } else if (del) {
    short = <span className="od-chip-del">{del}</span>
    long = (
      <>
        Gelöscht: <span className="od-chip-del">{q(del)}</span>
      </>
    )
  } else {
    short = <span>{shortExtra.join(' · ')}</span>
    long = <>{sep(extra)}</>
    return { short, long }
  }
  if (extra.length) long = <>{long} · {sep(extra)}</>
  return { short, long }
}

export interface CardsProps {
  items: CardItem[]
  active: string | null
  me: PersonInfo
  people: PersonInfo[]
  width: number
  /** Room to the right edge of the visible area (unscaled px); open cards fit into it. */
  room: number
  readOnly: boolean
  /** May write and reply to comments (true in comment mode, where readOnly is true). */
  canComment?: boolean
  onActivate: (key: string | null) => void
  run: (command: string, args?: unknown) => void
  onDraftCancel: () => void
}

export function Cards({ items, active, me, people, width, room, readOnly, canComment = !readOnly, onActivate, run, onDraftCancel }: CardsProps) {
  const cardW = Math.max(220, Math.min(288, room))
  const cardStyle = (top: number) => ({ top, width: cardW, left: Math.min(0, room - cardW) })
  const refs = useRef(new Map<string, HTMLElement>())
  const [tops, setTops] = useState<Record<string, number>>({})
  const [reply, setReply] = useState<Record<string, string>>({})
  const known = people.map((p) => p.name)

  useLayoutEffect(() => {
    const sorted = [...items].sort((a, b) => a.y - b.y)
    const h = (k: string) => refs.current.get(k)?.offsetHeight ?? 30
    const GAP = 8
    const out: Record<string, number> = {}
    const ai = sorted.findIndex((i) => i.key === active)
    if (ai >= 0) {
      const a = sorted[ai]
      out[a.key] = a.y
      let next = a.y + h(a.key) + GAP
      for (let i = ai + 1; i < sorted.length; i++) {
        const t = Math.max(sorted[i].y, next)
        out[sorted[i].key] = t
        next = t + h(sorted[i].key) + GAP
      }
      let prev = a.y
      for (let i = ai - 1; i >= 0; i--) {
        const t = Math.min(sorted[i].y, prev - GAP - h(sorted[i].key))
        out[sorted[i].key] = t
        prev = t
      }
    } else {
      let next = -Infinity
      for (const it of sorted) {
        const t = Math.max(it.y, next)
        out[it.key] = t
        next = t + h(it.key) + GAP
      }
    }
    const same = Object.keys(out).length === Object.keys(tops).length && Object.entries(out).every(([k, v]) => Math.abs((tops[k] ?? NaN) - v) < 0.5)
    if (!same) setTops(out)
  })

  return (
    <>
      {items.map((it) => {
        const top = tops[it.key] ?? it.y
        const isActive = it.key === active || it.kind === 'draft'
        const setRef = (el: HTMLElement | null) => {
          if (el) refs.current.set(it.key, el)
          else refs.current.delete(it.key)
        }
        if (it.kind === 'draft') {
          const v = reply['__draft'] ?? ''
          const submit = () => {
            if (!v.trim()) return
            run('addComment', { text: v.trim() })
            setReply((r) => ({ ...r, __draft: '' }))
          }
          return (
            <div key={it.key} ref={setRef} className="od-card" style={cardStyle(top)} data-testid="comment-draft" onMouseDown={(e) => e.stopPropagation()}>
              <div className="od-card-head">
                <Avatar name={me.name} color={me.color} size={24} />
                <span className="od-card-name">{me.name}</span>
              </div>
              <MentionInput value={v} onChange={(x) => setReply((r) => ({ ...r, __draft: x }))} people={people} placeholder="Kommentar hinzufügen …" testId="draft-input" onSubmit={submit} />
              <div className="od-card-actions">
                <button type="button" className="od-btn" onClick={onDraftCancel}>
                  Abbrechen
                </button>
                <button type="button" className="od-btn od-btn-primary" data-testid="draft-submit" disabled={!v.trim()} onClick={submit}>
                  Kommentieren
                </button>
              </div>
            </div>
          )
        }
        if (it.kind === 'comment') {
          const t = it.thread
          if (!isActive)
            return (
              <button
                key={it.key}
                ref={setRef}
                type="button"
                className="od-chip"
                style={{ top, width }}
                data-testid="comment-chip"
                data-comment-id={t.id}
                onMouseDown={(e) => e.preventDefault()}
                onClick={() => onActivate(it.key)}
              >
                <Avatar name={t.author} color={t.color} size={18} />
                <span className="od-chip-text">{t.text}</span>
                {t.replies.length > 0 && <span style={{ color: 'var(--od-muted-foreground)' }}>{t.replies.length}</span>}
              </button>
            )
          const v = reply[t.id] ?? ''
          const submit = () => {
            if (!v.trim()) return
            run('replyComment', { id: t.id, text: v.trim() })
            setReply((r) => ({ ...r, [t.id]: '' }))
          }
          return (
            <div key={it.key} ref={setRef} className="od-card" style={cardStyle(top)} data-testid="comment-card" data-comment-id={t.id} onMouseDown={(e) => e.stopPropagation()}>
              <div className="od-card-head">
                <Avatar name={t.author} color={t.color} size={24} />
                <div style={{ minWidth: 0 }}>
                  <div className="od-card-name">{t.author}</div>
                  <div className="od-card-time">{time(t.createdAt)}</div>
                </div>
                <div className="od-card-icon-actions">
                  {canComment && (
                    <button type="button" className="od-icon-btn" title="Als erledigt markieren" aria-label="Erledigt" data-testid="resolve-comment" onClick={() => run('resolveComment', { id: t.id })}>
                      <Check size={16} strokeWidth={1.75} />
                    </button>
                  )}
                  {canComment && t.authorId === me.id && (
                    <button type="button" className="od-icon-btn" title="Kommentar löschen" aria-label="Löschen" onClick={() => run('deleteComment', { id: t.id })}>
                      <Trash2 size={16} strokeWidth={1.75} />
                    </button>
                  )}
                  <button type="button" className="od-icon-btn" title="Schließen" aria-label="Schließen" onClick={() => onActivate(null)}>
                    <X size={16} strokeWidth={1.75} />
                  </button>
                </div>
              </div>
              {t.quote && <div className="od-card-quote">„{t.quote}“</div>}
              <div className="od-card-text" data-testid="comment-text">
                {withMentions(t.text, known)}
              </div>
              {t.replies.map((r) => (
                <div key={r.id} className="od-reply" data-testid="comment-reply">
                  <div className="od-card-head">
                    <Avatar name={r.author} color={r.color} size={20} />
                    <span className="od-card-name">{r.author}</span>
                    <span className="od-card-time">{time(r.createdAt)}</span>
                  </div>
                  <div className="od-card-text">{withMentions(r.text, known)}</div>
                </div>
              ))}
              {canComment && (
                <>
                  <MentionInput value={v} onChange={(x) => setReply((r) => ({ ...r, [t.id]: x }))} people={people} placeholder="Antworten …" testId="reply-input" onSubmit={submit} />
                  <div className="od-card-actions">
                    <button type="button" className="od-btn od-btn-primary" data-testid="reply-submit" disabled={!v.trim()} onClick={submit}>
                      Antworten
                    </button>
                  </div>
                </>
              )}
            </div>
          )
        }
        // Suggestion
        const first = it.parts[0]
        const label = suggestionLabel(it.parts)
        const ids = it.parts.map((p) => p.id)
        if (!isActive)
          return (
            <button
              key={it.key}
              ref={setRef}
              type="button"
              className="od-chip"
              style={{ top, width }}
              data-testid="suggestion-chip"
              onMouseDown={(e) => e.preventDefault()}
              onClick={() => onActivate(it.key)}
            >
              <Avatar name={first.author} color={first.color ?? '#71717a'} size={18} ai={first.kind === 'ai'} />
              <span className="od-chip-text">{label.short}</span>
            </button>
          )
        return (
          <div key={it.key} ref={setRef} className="od-card" style={cardStyle(top)} data-testid="suggestion-card" onMouseDown={(e) => e.stopPropagation()}>
            <div className="od-card-head">
              <Avatar name={first.author} color={first.color ?? '#71717a'} size={24} ai={first.kind === 'ai'} />
              <div style={{ minWidth: 0 }}>
                <div className="od-card-name">{first.kind === 'ai' ? 'KI' : first.author}</div>
                <div className="od-card-time">{time(first.time)}</div>
              </div>
              <div className="od-card-icon-actions">
                <button type="button" className="od-icon-btn" title="Schließen" aria-label="Schließen" onClick={() => onActivate(null)}>
                  <X size={16} strokeWidth={1.75} />
                </button>
              </div>
            </div>
            <div className="od-card-text">{label.long}</div>
            {!readOnly && (
              <div className="od-card-actions">
                <button type="button" className="od-btn" data-testid="reject-suggestion" onClick={() => run('rejectSuggestion', { ids })}>
                  <RotateCcw size={14} strokeWidth={1.75} />
                  Ablehnen
                </button>
                <button type="button" className="od-btn od-btn-primary" data-testid="accept-suggestion" onClick={() => run('acceptSuggestion', { ids })}>
                  <Check size={14} strokeWidth={1.75} />
                  Annehmen
                </button>
              </div>
            )}
          </div>
        )
      })}
    </>
  )
}

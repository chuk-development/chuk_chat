import { ArrowDown, ArrowUp, Check, LogIn, LogOut, MessageSquarePlus, Play, RotateCcw, Star, Trash2, X } from 'lucide-react'
import { type ReactNode, useMemo, useState } from 'react'

import { animPlan, animSequence, defaultDuration } from '../model/anim'
import { listComments, type CommentThread } from '../model/comments'
import { designIdeas, previewIdea } from '../model/design'
import { paragraphsToPlain } from '../model/richtext'
import { ANIM_TYPES, type AnimType, type SlideElement, animClass } from '../model/schema'
import { SlideView } from '../render/SlideView'
import type { SlidesController } from './controller'
import { initials } from './Rail'

/* Side panel of the editor: comments, animation pane, design ideas. */

export const ANIM_NAMES: Record<AnimType, string> = {
  appear: 'Erscheinen',
  fade: 'Verblassen',
  flyIn: 'Hineinfliegen',
  zoom: 'Zoom',
  wipe: 'Wischen',
  pulse: 'Impuls',
  spin: 'Drehen',
  fadeOut: 'Verblassen (Ausgang)',
  flyOut: 'Hinausfliegen',
  zoomOut: 'Zoom (Ausgang)',
  disappear: 'Verschwinden',
}

export const DIR_NAMES = { left: 'Von links', right: 'Von rechts', top: 'Von oben', bottom: 'Von unten' }

function seconds(n: number | null | undefined) {
  return n === null || n === undefined ? '' : String(Math.round(n * 100) / 100).replace('.', ',')
}

export function SidePanel({ ctl }: { ctl: SlidesController }) {
  if (!ctl.panel) return null
  return (
    <aside className="os-panel" data-testid={`panel-${ctl.panel}`} onKeyDown={(e) => e.stopPropagation()}>
      {ctl.panel === 'comments' && <CommentsPanel ctl={ctl} />}
      {ctl.panel === 'animations' && <AnimationPane ctl={ctl} />}
      {ctl.panel === 'designer' && <DesignerPanel ctl={ctl} />}
    </aside>
  )
}

function Head({ title, ctl, children }: { title: string; ctl: SlidesController; children?: ReactNode }) {
  return (
    <div className="os-panel-head">
      <b>{title}</b>
      <span className="os-spacer" />
      {children}
      <button type="button" className="os-btn os-icon-btn" aria-label="Schließen" onClick={() => ctl.run(ctl.panel === 'comments' ? 'view.comments' : ctl.panel === 'animations' ? 'animation.pane' : 'design.ideas', { open: false })}>
        <X size={16} />
      </button>
    </div>
  )
}

// --------------------------------------------------------------- comments

function timeAgo(t: number) {
  const s = Math.max(0, (Date.now() - t) / 1000)
  if (s < 60) return 'gerade eben'
  if (s < 3600) return `vor ${Math.floor(s / 60)} Min.`
  if (s < 86400) return `vor ${Math.floor(s / 3600)} Std.`
  return new Date(t).toLocaleDateString('de-DE')
}

function MentionText({ text, names }: { text: string; names: string[] }) {
  const parts: ReactNode[] = []
  const sorted = [...names].sort((a, b) => b.length - a.length)
  let i = 0
  let buf = ''
  while (i < text.length) {
    if (text[i] === '@') {
      const rest = text.slice(i + 1)
      const n = sorted.find((x) => rest.toLowerCase().startsWith(x.toLowerCase())) ?? /^[\p{L}\p{N}_.-]+/u.exec(rest)?.[0]
      if (n) {
        if (buf) parts.push(buf)
        buf = ''
        parts.push(
          <span key={i} className="os-mention">
            @{text.slice(i + 1, i + 1 + n.length)}
          </span>,
        )
        i += n.length + 1
        continue
      }
    }
    buf += text[i]
    i++
  }
  if (buf) parts.push(buf)
  return <>{parts}</>
}

function Composer({ ctl, onSend, onCancel, placeholder, testId, autoFocus }: { ctl: SlidesController; onSend: (t: string) => void; onCancel?: () => void; placeholder: string; testId?: string; autoFocus?: boolean }) {
  const [text, setText] = useState('')
  const names = useKnownNames(ctl)
  const at = /@([\p{L}\p{N}_.-]*)$/u.exec(text)
  const hits = at ? names.filter((n) => n.toLowerCase().startsWith(at[1].toLowerCase()) && n !== ctl.user.name).slice(0, 5) : []
  const send = () => {
    if (!text.trim()) return
    onSend(text.trim())
    setText('')
  }
  return (
    <div className="os-composer">
      <textarea
        className="os-input os-textarea"
        data-testid={testId}
        placeholder={placeholder}
        value={text}
        autoFocus={autoFocus}
        onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => {
          e.stopPropagation()
          if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) send()
          if (e.key === 'Escape') onCancel?.()
        }}
      />
      {hits.length > 0 && (
        <div className="os-mention-list" role="listbox">
          {hits.map((n) => (
            <button key={n} type="button" onClick={() => setText(text.replace(/@([\p{L}\p{N}_.-]*)$/u, `@${n} `))}>
              {n}
            </button>
          ))}
        </div>
      )}
      <div className="os-row-end">
        {onCancel && (
          <button type="button" className="os-btn" onClick={onCancel}>
            Abbrechen
          </button>
        )}
        <button type="button" className="os-btn is-primary" data-testid={testId ? `${testId}-send` : undefined} disabled={!text.trim()} onClick={send}>
          {onCancel ? 'Kommentieren' : 'Antworten'}
        </button>
      </div>
    </div>
  )
}

function useKnownNames(ctl: SlidesController) {
  const names = new Set<string>()
  ctl.awareness.getStates().forEach((st) => {
    const u = st?.user as { name?: string } | undefined
    if (u?.name) names.add(u.name)
  })
  for (const c of listComments(ctl.model.doc)) names.add(c.author)
  return [...names]
}

function CommentsPanel({ ctl }: { ctl: SlidesController }) {
  const [filter, setFilter] = useState<'open' | 'all' | 'done' | 'mine'>('open')
  const [onlySlide, setOnlySlide] = useState(false)
  const names = useKnownNames(ctl)
  const order = new Map(ctl.model.slideIds().map((id, i) => [id, i]))
  const all = listComments(ctl.model.doc).sort((a, b) => (order.get(a.slideId) ?? 1e9) - (order.get(b.slideId) ?? 1e9) || a.createdAt - b.createdAt)
  const list = all.filter(
    (t) =>
      (filter === 'all' || (filter === 'open' && !t.resolved) || (filter === 'done' && t.resolved) || (filter === 'mine' && (t.mentions.includes(ctl.user.name) || t.replies.some((r) => r.mentions.includes(ctl.user.name))))) &&
      (!onlySlide || t.slideId === ctl.slideId),
  )
  const draft = ctl.commentDraft
  return (
    <>
      <Head title="Kommentare" ctl={ctl}>
        <button type="button" className="os-btn os-icon-btn" aria-label="Neuer Kommentar" data-testid="comment-new" disabled={ctl.readOnly && !ctl.commentOnly} onClick={() => ctl.run('insert.comment')}>
          <MessageSquarePlus size={16} />
        </button>
      </Head>
      <div className="os-panel-tools">
        <select className="os-select" aria-label="Filter" value={filter} onChange={(e) => setFilter(e.target.value as typeof filter)}>
          <option value="open">Offen</option>
          <option value="all">Alle</option>
          <option value="done">Erledigt</option>
          <option value="mine">Für mich</option>
        </select>
        <label className="os-check">
          <input type="checkbox" checked={onlySlide} onChange={(e) => setOnlySlide(e.target.checked)} /> Nur diese Folie
        </label>
      </div>
      <div className="os-panel-body">
        {draft && (
          <div className="os-card is-active" data-testid="comment-draft">
            <div className="os-card-quote">{anchorText(ctl, draft.slideId, draft.elementId)}</div>
            <Composer ctl={ctl} testId="comment-input" placeholder="Kommentar schreiben, @Name erwähnt" autoFocus onSend={(t) => ctl.run('addComment', { text: t })} onCancel={() => ctl.run('comment.cancel')} />
          </div>
        )}
        {!list.length && !draft && <p className="os-empty">{filter === 'open' ? 'Keine offenen Kommentare.' : 'Keine Kommentare.'}</p>}
        {list.map((t) => (
          <ThreadCard key={t.id} ctl={ctl} t={t} names={names} />
        ))}
      </div>
    </>
  )
}

function anchorText(ctl: SlidesController, slideId: string, elementId: string | null) {
  const n = ctl.model.slideIndex(slideId) + 1
  const el = elementId ? ctl.model.element(slideId, elementId) : undefined
  if (!el) return `Folie ${n}`
  const text = paragraphsToPlain(el.paragraphs).trim()
  const kind = el.placeholder === 'title' ? 'Titel' : el.type === 'image' ? 'Bild' : el.type === 'table' ? 'Tabelle' : el.type === 'chart' ? 'Diagramm' : el.type === 'shape' ? 'Form' : 'Text'
  return `Folie ${n} · ${kind}${text ? `: ${text.length > 36 ? `${text.slice(0, 36)} …` : text}` : ''}`
}

function Avatar({ name, color }: { name: string; color: string }) {
  return (
    <span className="os-avatar is-md" style={{ background: color }}>
      {initials(name)}
    </span>
  )
}

function ThreadCard({ ctl, t, names }: { ctl: SlidesController; t: CommentThread; names: string[] }) {
  const active = ctl.activeComment === t.id
  const gone = t.elementId && !ctl.model.slideOfElement(t.elementId)
  return (
    <div
      className={`os-card${active ? ' is-active' : ''}${t.resolved ? ' is-done' : ''}`}
      data-testid="comment-thread"
      data-comment-id={t.id}
      onClick={() => !active && ctl.run('setActiveComment', { id: t.id })}
    >
      <div className="os-card-quote">
        {t.quote}
        {gone ? ' (Element gelöscht)' : ''}
      </div>
      <div className="os-card-head">
        <Avatar name={t.author} color={t.color} />
        <span className="os-card-who">
          <b>{t.author}</b>
          <small>{timeAgo(t.createdAt)}</small>
        </span>
        <span className="os-spacer" />
        {(!ctl.readOnly || ctl.commentOnly) &&
          (t.resolved ? (
            <button type="button" className="os-btn os-icon-btn" aria-label="Wieder öffnen" onClick={(e) => (e.stopPropagation(), ctl.run('reopenComment', { id: t.id }))}>
              <RotateCcw size={15} />
            </button>
          ) : (
            <button type="button" className="os-btn os-icon-btn" aria-label="Als erledigt markieren" data-testid="comment-resolve" onClick={(e) => (e.stopPropagation(), ctl.run('resolveComment', { id: t.id }))}>
              <Check size={15} />
            </button>
          ))}
        {(!ctl.readOnly || ctl.commentOnly) && t.authorId === ctl.user.id && (
          <button type="button" className="os-btn os-icon-btn" aria-label="Kommentar löschen" onClick={(e) => (e.stopPropagation(), ctl.run('deleteComment', { id: t.id }))}>
            <Trash2 size={15} />
          </button>
        )}
      </div>
      <p className="os-card-text">
        <MentionText text={t.text} names={names} />
      </p>
      {t.replies.map((r) => (
        <div key={r.id} className="os-reply">
          <div className="os-card-head">
            <Avatar name={r.author} color={r.color} />
            <span className="os-card-who">
              <b>{r.author}</b>
              <small>{timeAgo(r.createdAt)}</small>
            </span>
          </div>
          <p className="os-card-text">
            <MentionText text={r.text} names={names} />
          </p>
        </div>
      ))}
      {active && (!ctl.readOnly || ctl.commentOnly) && <Composer ctl={ctl} testId="reply-input" placeholder="Antworten" onSend={(text) => ctl.run('replyComment', { id: t.id, text })} />}
      {t.resolved && t.resolvedBy && <small className="os-muted">Erledigt von {t.resolvedBy}</small>}
    </div>
  )
}

// ---------------------------------------------------------- animation pane

function elLabel(e: SlideElement) {
  const text = paragraphsToPlain(e.paragraphs).trim()
  const kind = e.placeholder === 'title' ? 'Titel' : e.type === 'image' ? 'Bild' : e.type === 'table' ? 'Tabelle' : e.type === 'chart' ? 'Diagramm' : e.type === 'icon' ? 'Symbol' : e.type === 'shape' ? 'Form' : 'Text'
  return e.name && !e.name.startsWith('Punkt ') ? e.name : text ? `${kind}: ${text.length > 24 ? `${text.slice(0, 24)} …` : text}` : kind
}

function AnimationPane({ ctl }: { ctl: SlidesController }) {
  const slide = ctl.currentSlide()
  const seq = slide ? animSequence(slide.elements) : []
  const plan = useMemo(() => animPlan(slide?.elements ?? []), [slide])
  const sel = ctl.selectedElements()[0]
  const run = (c: string, a?: unknown) => {
    try {
      ctl.run(c, a)
    } catch {
      /* the pane only offers valid actions */
    }
  }
  return (
    <>
      <Head title="Animationsbereich" ctl={ctl}>
        <button type="button" className="os-btn" data-testid="anim-play" disabled={!seq.length} onClick={() => ctl.run('animation.preview')}>
          <Play size={14} /> Wiedergeben
        </button>
      </Head>
      <div className="os-panel-body">
        {!seq.length && <p className="os-empty">Auf dieser Folie gibt es keine Animationen. Element wählen und unten einen Effekt wählen.</p>}
        <ol className="os-anim-list" data-testid="anim-list">
          {seq.map((e, i) => {
            const fx = plan.effects.get(e.id)!
            const cls = animClass(e.anim!.type)
            const Icon = cls === 'entr' ? LogIn : cls === 'exit' ? LogOut : Star
            const on = ctl.selection.includes(e.id)
            return (
              <li key={e.id} className={on ? 'is-on' : ''} data-anim-id={e.id} onClick={() => ctl.select([e.id])}>
                <span className="os-anim-step" title="Klick">
                  {(e.anim!.start ?? 'onClick') === 'onClick' ? fx.step : ''}
                </span>
                <Icon size={14} className={`os-anim-icon is-${cls}`} />
                <span className="os-anim-name">
                  <b>{elLabel(e)}</b>
                  <small>
                    {ANIM_NAMES[e.anim!.type]} · {e.anim!.start === 'withPrevious' ? 'Mit vorheriger' : e.anim!.start === 'afterPrevious' ? 'Nach vorheriger' : 'Bei Klick'}
                    {e.anim!.delay ? ` · +${seconds(e.anim!.delay / 1000)} s` : ''}
                  </small>
                </span>
                <span className="os-anim-bar" style={{ marginLeft: Math.min(40, fx.begin / 50), width: Math.max(4, Math.min(60, fx.dur / 25)) }} />
                <button type="button" className="os-btn os-icon-btn" aria-label="Nach oben" disabled={i === 0} onClick={(ev) => (ev.stopPropagation(), run('animation.move', { id: e.id, by: -1 }))}>
                  <ArrowUp size={14} />
                </button>
                <button type="button" className="os-btn os-icon-btn" aria-label="Nach unten" disabled={i === seq.length - 1} onClick={(ev) => (ev.stopPropagation(), run('animation.move', { id: e.id, by: 1 }))}>
                  <ArrowDown size={14} />
                </button>
              </li>
            )
          })}
        </ol>
        {sel && !ctl.readOnly && (
          <div className="os-anim-edit" data-testid="anim-edit">
            <div className="os-panel-label">Effekt für „{elLabel(sel)}“</div>
            <label className="os-field">
              <span>Effekt</span>
              <select className="os-select" data-testid="anim-type" value={sel.anim?.type ?? 'none'} onChange={(e) => run('animation.set', { value: e.target.value })}>
                <option value="none">Ohne</option>
                <optgroup label="Eingang">
                  {ANIM_TYPES.filter((t) => animClass(t) === 'entr').map((t) => (
                    <option key={t} value={t}>
                      {ANIM_NAMES[t]}
                    </option>
                  ))}
                </optgroup>
                <optgroup label="Hervorhebung">
                  {ANIM_TYPES.filter((t) => animClass(t) === 'emph').map((t) => (
                    <option key={t} value={t}>
                      {ANIM_NAMES[t]}
                    </option>
                  ))}
                </optgroup>
                <optgroup label="Ausgang">
                  {ANIM_TYPES.filter((t) => animClass(t) === 'exit').map((t) => (
                    <option key={t} value={t}>
                      {ANIM_NAMES[t]}
                    </option>
                  ))}
                </optgroup>
              </select>
            </label>
            {sel.anim && (
              <>
                {(sel.anim.type === 'flyIn' || sel.anim.type === 'flyOut' || sel.anim.type === 'wipe') && (
                  <label className="os-field">
                    <span>Richtung</span>
                    <select className="os-select" value={sel.anim.dir ?? (sel.anim.type === 'wipe' ? 'left' : 'bottom')} onChange={(e) => run('animation.dir', { value: e.target.value })}>
                      {Object.entries(DIR_NAMES).map(([k, v]) => (
                        <option key={k} value={k}>
                          {v}
                        </option>
                      ))}
                    </select>
                  </label>
                )}
                <label className="os-field">
                  <span>Start</span>
                  <select className="os-select" data-testid="anim-start" value={sel.anim.start ?? 'onClick'} onChange={(e) => run('animation.start', { value: e.target.value })}>
                    <option value="onClick">Bei Klick</option>
                    <option value="withPrevious">Mit vorheriger</option>
                    <option value="afterPrevious">Nach vorheriger</option>
                  </select>
                </label>
                <label className="os-field">
                  <span>Dauer (s)</span>
                  <input
                    className="os-input"
                    data-testid="anim-duration"
                    key={`d-${sel.id}-${sel.anim.duration}`}
                    defaultValue={seconds((sel.anim.duration ?? defaultDuration(sel.anim.type)) / 1000)}
                    onBlur={(e) => run('animation.duration', { value: e.target.value })}
                    onKeyDown={(e) => e.key === 'Enter' && (e.target as HTMLInputElement).blur()}
                  />
                </label>
                <label className="os-field">
                  <span>Verzögerung (s)</span>
                  <input
                    className="os-input"
                    data-testid="anim-delay"
                    key={`v-${sel.id}-${sel.anim.delay}`}
                    defaultValue={seconds((sel.anim.delay ?? 0) / 1000)}
                    onBlur={(e) => run('animation.delay', { value: e.target.value })}
                    onKeyDown={(e) => e.key === 'Enter' && (e.target as HTMLInputElement).blur()}
                  />
                </label>
                <button type="button" className="os-btn" onClick={() => run('animation.remove')}>
                  <Trash2 size={14} /> Animation entfernen
                </button>
              </>
            )}
          </div>
        )}
      </div>
    </>
  )
}

// --------------------------------------------------------------- designer

function DesignerPanel({ ctl }: { ctl: SlidesController }) {
  const deck = ctl.deck()
  const slide = ctl.currentSlide()
  const ideas = useMemo(() => (slide ? designIdeas(slide, deck.size, deck.theme) : []), [slide, deck.size, deck.theme])
  return (
    <>
      <Head title="Designideen" ctl={ctl} />
      <div className="os-panel-body">
        <p className="os-muted" style={{ marginTop: 0 }}>
          Vorschläge aus dem Inhalt dieser Folie. Ein Klick übernimmt das Layout, Text und Bilder bleiben.
        </p>
        <div className="os-ideas" data-testid="design-ideas">
          {slide &&
            ideas.map((idea, i) => (
              <button key={idea.id} type="button" className="os-idea" data-idea={idea.id} disabled={ctl.readOnly} onClick={() => ctl.run('design.apply', { id: idea.id })}>
                <SlideView slide={previewIdea(slide, idea)} size={deck.size} theme={deck.theme} width={292} mode="thumb" />
                <span>
                  {i + 1}. {idea.name}
                </span>
              </button>
            ))}
        </div>
      </div>
    </>
  )
}

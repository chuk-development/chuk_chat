import { ArrowDown, ArrowUp, ChevronDown, ChevronRight, Copy, Eye, EyeOff, LayoutTemplate, MessageSquare, Pencil, Plus, Rows3, Trash2 } from 'lucide-react'
import { type PointerEvent as RPointerEvent, useRef, useState } from 'react'

import { listComments } from '../model/comments'
import type { Section, SlideSnapshot } from '../model/schema'
import { SlideView } from '../render/SlideView'
import type { RemotePeer, SlidesController } from './controller'
import { ContextMenu, type MenuItem } from './ContextMenu'

/*
 * Thumbnail list (rail) and the slide sorter share the slide list logic:
 * click selects, Ctrl/Shift multi-select, drag reorders, right click opens
 * a menu (new, duplicate, delete, hide).
 */

export function initials(name: string): string {
  return name
    .split(/\s+/)
    .map((p) => p[0])
    .join('')
    .slice(0, 2)
    .toUpperCase()
}

export function PeerAvatars({ peers }: { peers: RemotePeer[] }) {
  if (!peers.length) return null
  return (
    <span className="os-thumb-peers">
      {peers.map((p) => (
        <span key={p.clientId} className="os-avatar" title={p.user.name} data-peer-avatar={p.user.name} style={{ background: p.user.color }}>
          {initials(p.user.name)}
        </span>
      ))}
    </span>
  )
}

interface DragState {
  ids: string[]
  x0: number
  y0: number
  active: boolean
  to: number
}

export function SlideList({ ctl, layout }: { ctl: SlidesController; layout: 'rail' | 'grid' }) {
  const deck = ctl.deck()
  const master = ctl.view === 'master'
  const slides = ctl.viewSlides()
  const peers = ctl.peers()
  const listRef = useRef<HTMLOListElement>(null)
  const drag = useRef<DragState | null>(null)
  const [dropAt, setDropAt] = useState<number | null>(null)
  const [menu, setMenu] = useState<{ x: number; y: number; section?: Section } | null>(null)
  const anchor = useRef<string | null>(null)
  const thumbW = layout === 'rail' ? 166 : 232
  const sections = master ? [] : (deck.sections ?? [])
  const starts = new Map(sections.map((s) => [s.start, s]))
  const openComments = new Map<string, number>()
  for (const t of listComments(ctl.model.doc)) if (!t.resolved) openComments.set(t.slideId, (openComments.get(t.slideId) ?? 0) + 1)

  const clickSlide = (e: React.MouseEvent | RPointerEvent, id: string) => {
    const ids = slides.map((s) => s.id)
    if (e.shiftKey && anchor.current) {
      const a = ids.indexOf(anchor.current)
      const b = ids.indexOf(id)
      const range = ids.slice(Math.min(a, b), Math.max(a, b) + 1)
      ctl.selectedSlides = range
      ctl.goToSlide(id, { keepSlides: true })
    } else if (e.ctrlKey || e.metaKey) {
      const has = ctl.selectedSlides.includes(id)
      ctl.selectedSlides = has && ctl.selectedSlides.length > 1 ? ctl.selectedSlides.filter((x) => x !== id) : [...new Set([...ctl.selectedSlides, id])]
      ctl.goToSlide(has && ctl.selectedSlides.length ? ctl.selectedSlides[ctl.selectedSlides.length - 1] : id, { keepSlides: true })
      anchor.current = id
    } else {
      anchor.current = id
      if (!ctl.selectedSlides.includes(id) || ctl.selectedSlides.length === 1) ctl.goToSlide(id)
      else ctl.goToSlide(id, { keepSlides: true })
    }
  }

  /** Insertion index from the pointer position over the list items. */
  const indexAt = (x: number, y: number): number => {
    const items = [...(listRef.current?.querySelectorAll<HTMLElement>('[data-slide-item]') ?? [])]
    for (let i = 0; i < items.length; i++) {
      const r = items[i].getBoundingClientRect()
      const at = slides.findIndex((s) => s.id === items[i].dataset.slideItem)
      if (layout === 'rail') {
        if (y < r.top + r.height / 2) return at
      } else if (y < r.bottom && x < r.left + r.width / 2 && y > r.top - 12) return at
    }
    return slides.length
  }

  const onPointerDown = (e: RPointerEvent, s: SlideSnapshot) => {
    if (e.button !== 0) return
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    if (!(e.shiftKey || e.ctrlKey || e.metaKey) && !ctl.selectedSlides.includes(s.id)) ctl.goToSlide(s.id)
    const ids = ctl.selectedSlides.includes(s.id) ? slides.filter((x) => ctl.selectedSlides.includes(x.id)).map((x) => x.id) : [s.id]
    drag.current = { ids, x0: e.clientX, y0: e.clientY, active: false, to: -1 }
    ;(e.currentTarget as HTMLElement).closest<HTMLElement>('.os-root')?.focus({ preventScroll: true })
  }

  const onPointerMove = (e: RPointerEvent) => {
    const d = drag.current
    if (!d) return
    if (!d.active && Math.hypot(e.clientX - d.x0, e.clientY - d.y0) < 6) return
    if (ctl.readOnly || master) return
    d.active = true
    d.to = indexAt(e.clientX, e.clientY)
    setDropAt(d.to)
  }

  const onPointerUp = (e: RPointerEvent, s: SlideSnapshot) => {
    const d = drag.current
    drag.current = null
    setDropAt(null)
    if (!d) return
    if (!d.active) {
      clickSlide(e, s.id)
      return
    }
    // Index in the list without the moved slides.
    const ids = slides.map((x) => x.id)
    const before = ids.slice(0, d.to).filter((x) => !d.ids.includes(x)).length
    ctl.run('slide.move', { ids: d.ids, to: before })
    ctl.selectedSlides = d.ids
    ctl.goToSlide(d.ids[0], { keepSlides: true })
  }

  const openMenu = (e: React.MouseEvent, s: SlideSnapshot) => {
    e.preventDefault()
    if (!ctl.selectedSlides.includes(s.id)) ctl.goToSlide(s.id)
    setMenu({ x: e.clientX, y: e.clientY })
  }

  const hiddenSel = slides.filter((s) => ctl.selectedSlides.includes(s.id)).every((s) => s.hidden)
  const cur = slides.find((s) => s.id === ctl.slideId)
  const custom = master && cur?.masterKind === 'layout' && !['titel', 'titel-inhalt', 'zwei-spalten', 'nur-titel', 'leer', 'abschnitt', 'bild-beschriftung'].includes(cur.layout)
  const items: MenuItem[] = menu?.section
    ? [
        { label: 'Abschnitt umbenennen', icon: Pencil, run: () => ctl.run('section.rename', { id: menu.section!.id }) },
        { label: 'Nach oben', icon: ArrowUp, run: () => ctl.run('section.move', { id: menu.section!.id, dir: -1 }) },
        { label: 'Nach unten', icon: ArrowDown, run: () => ctl.run('section.move', { id: menu.section!.id, dir: 1 }) },
        'sep',
        { label: 'Abschnitt entfernen', icon: Trash2, run: () => ctl.run('section.delete', { id: menu.section!.id }) },
        { label: 'Abschnitt und Folien entfernen', icon: Trash2, run: () => ctl.run('section.delete', { id: menu.section!.id, withSlides: true }) },
      ]
    : master
      ? [
          { label: 'Neues Layout', icon: LayoutTemplate, run: () => ctl.run('master.addLayout') },
          ...(cur?.masterKind === 'layout' ? [{ label: 'Layout umbenennen', icon: Pencil, run: () => ctl.run('master.renameLayout', { id: cur.layout }) } as MenuItem] : []),
          ...(custom ? [{ label: 'Layout löschen', icon: Trash2, run: () => ctl.run('master.deleteLayout', { id: cur!.layout }) } as MenuItem] : []),
        ]
      : [
          { label: 'Neue Folie', icon: Plus, kbd: 'Strg+M', run: () => ctl.run('slide.add') },
          { label: 'Folie duplizieren', icon: Copy, kbd: 'Strg+D', run: () => ctl.run('slide.duplicate') },
          { label: 'Folie löschen', icon: Trash2, kbd: 'Entf', run: () => ctl.run('slide.delete') },
          'sep',
          { label: hiddenSel ? 'Folie einblenden' : 'Folie ausblenden', icon: hiddenSel ? Eye : EyeOff, run: () => ctl.run('slide.hide') },
          { label: 'Abschnitt hinzufügen', icon: Rows3, run: () => ctl.run('slide.section') },
          { label: 'Kommentar', icon: MessageSquare, run: () => ctl.run('insert.comment', { elementId: null }) },
        ]

  // Section of each slide (collapsed sections hide their slides).
  let curSection: Section | undefined
  const sectionOf = new Map<string, Section | undefined>()
  for (const s of slides) {
    curSection = starts.get(s.id) ?? curSection
    sectionOf.set(s.id, curSection)
  }
  const countIn = (sec: Section | undefined) => slides.filter((s) => sectionOf.get(s.id) === sec).length

  const header = (sec: Section | undefined, key: string) => {
    const collapsed = sec ? ctl.collapsedSections.has(sec.id) : false
    return (
      <li key={key} className={`os-section${layout === 'grid' ? ' is-grid' : ''}`} data-section={sec?.id ?? 'default'}>
        <button
          type="button"
          className="os-section-head"
          aria-expanded={!collapsed}
          onClick={() => sec && ctl.run('section.collapse', { id: sec.id })}
          onDoubleClick={() => sec && !ctl.readOnly && ctl.run('section.rename', { id: sec.id })}
          onContextMenu={(e) => {
            if (!sec || ctl.readOnly) return
            e.preventDefault()
            setMenu({ x: e.clientX, y: e.clientY, section: sec })
          }}
        >
          {collapsed ? <ChevronRight size={14} /> : <ChevronDown size={14} />}
          <span className="os-section-name">{sec?.name ?? 'Standardabschnitt'}</span>
          <span className="os-section-count">{countIn(sec)}</span>
        </button>
      </li>
    )
  }

  return (
    <>
      {master && layout === 'rail' && (
        <div className="os-master-head">
          <b>Folienmaster</b>
        </div>
      )}
      <ol ref={listRef} data-testid={layout === 'rail' ? 'rail' : 'sorter'} className={master ? 'is-master' : undefined}>
        {slides.map((s, i) => {
          const active = s.id === ctl.slideId
          const sel = ctl.selectedSlides.includes(s.id)
          const here = peers.filter((p) => p.slide === s.id)
          const sec = sectionOf.get(s.id)
          const head = sections.length && (starts.has(s.id) || i === 0) ? header(starts.get(s.id), `h-${s.id}`) : null
          if (sec && ctl.collapsedSections.has(sec.id)) return head
          const nComments = openComments.get(s.id) ?? 0
          return [
            head,
            <li key={s.id} data-slide-item={s.id} className={s.masterKind === 'layout' ? 'is-layout' : undefined}>
              {dropAt === i && <span className="os-drop-line" style={layout === 'rail' ? { top: -7 } : undefined} />}
              {layout === 'rail' && (
                <span className={`os-rail-num${active ? ' is-active' : ''}`}>
                  <span style={s.hidden ? { textDecoration: 'line-through' } : undefined}>{master ? '' : i + 1}</span>
                </span>
              )}
              <button
                type="button"
                aria-label={master ? (s.name ?? s.layout) : `Folie ${i + 1}`}
                aria-current={active ? 'true' : undefined}
                className={`os-thumb${active ? ' is-active' : ''}${sel ? ' is-selected' : ''}${s.hidden ? ' is-hidden' : ''}`}
                onPointerDown={(e) => onPointerDown(e, s)}
                onPointerMove={onPointerMove}
                onPointerUp={(e) => onPointerUp(e, s)}
                onDoubleClick={() => layout === 'grid' && ctl.run('view.normal')}
                onContextMenu={(e) => openMenu(e, s)}
              >
                <SlideView slide={s} size={deck.size} theme={deck.theme} width={s.masterKind === 'layout' ? thumbW - 24 : thumbW} mode="thumb" />
                {s.hidden && (
                  <span className="os-thumb-hidden-icon">
                    <EyeOff size={12} />
                  </span>
                )}
                {nComments > 0 && (
                  <span className="os-thumb-comments" title={`${nComments} offene Kommentare`}>
                    <MessageSquare size={11} />
                    {nComments}
                  </span>
                )}
                <PeerAvatars peers={here} />
              </button>
              {master && <span className="os-master-name">{s.name}</span>}
              {layout === 'grid' && <span className="os-sorter-num">{i + 1}</span>}
            </li>,
          ]
        })}
        {dropAt === slides.length && (
          <li style={{ height: 0 }}>
            <span className="os-drop-line" style={layout === 'rail' ? { top: -7 } : undefined} />
          </li>
        )}
      </ol>
      {menu && <ContextMenu x={menu.x} y={menu.y} items={items} onClose={() => setMenu(null)} />}
    </>
  )
}

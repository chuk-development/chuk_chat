import { Copy, Eye, EyeOff, Plus, Trash2 } from 'lucide-react'
import { type PointerEvent as RPointerEvent, useRef, useState } from 'react'

import type { SlideSnapshot } from '../model/schema'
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
  const peers = ctl.peers()
  const listRef = useRef<HTMLOListElement>(null)
  const drag = useRef<DragState | null>(null)
  const [dropAt, setDropAt] = useState<number | null>(null)
  const [menu, setMenu] = useState<{ x: number; y: number } | null>(null)
  const anchor = useRef<string | null>(null)
  const thumbW = layout === 'rail' ? 166 : 232

  const clickSlide = (e: React.MouseEvent | RPointerEvent, id: string) => {
    const ids = deck.slides.map((s) => s.id)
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
      if (layout === 'rail') {
        if (y < r.top + r.height / 2) return i
      } else if (y < r.bottom && x < r.left + r.width / 2 && y > r.top - 12) return i
    }
    return items.length
  }

  const onPointerDown = (e: RPointerEvent, s: SlideSnapshot) => {
    if (e.button !== 0) return
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    if (!(e.shiftKey || e.ctrlKey || e.metaKey) && !ctl.selectedSlides.includes(s.id)) ctl.goToSlide(s.id)
    const ids = ctl.selectedSlides.includes(s.id) ? deck.slides.filter((x) => ctl.selectedSlides.includes(x.id)).map((x) => x.id) : [s.id]
    drag.current = { ids, x0: e.clientX, y0: e.clientY, active: false, to: -1 }
    ;(e.currentTarget as HTMLElement).closest<HTMLElement>('.os-root')?.focus({ preventScroll: true })
  }

  const onPointerMove = (e: RPointerEvent) => {
    const d = drag.current
    if (!d) return
    if (!d.active && Math.hypot(e.clientX - d.x0, e.clientY - d.y0) < 6) return
    if (ctl.readOnly) return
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
    const ids = deck.slides.map((x) => x.id)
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

  const hiddenSel = deck.slides.filter((s) => ctl.selectedSlides.includes(s.id)).every((s) => s.hidden)
  const items: MenuItem[] = [
    { label: 'Neue Folie', icon: Plus, kbd: 'Strg+M', run: () => ctl.run('slide.add') },
    { label: 'Folie duplizieren', icon: Copy, kbd: 'Strg+D', run: () => ctl.run('slide.duplicate') },
    { label: 'Folie löschen', icon: Trash2, kbd: 'Entf', run: () => ctl.run('slide.delete') },
    'sep',
    { label: hiddenSel ? 'Folie einblenden' : 'Folie ausblenden', icon: hiddenSel ? Eye : EyeOff, run: () => ctl.run('slide.hide') },
  ]

  return (
    <>
      <ol ref={listRef} data-testid={layout === 'rail' ? 'rail' : 'sorter'}>
        {deck.slides.map((s, i) => {
          const active = s.id === ctl.slideId
          const sel = ctl.selectedSlides.includes(s.id)
          const here = peers.filter((p) => p.slide === s.id)
          return (
            <li key={s.id} data-slide-item={s.id}>
              {dropAt === i && <span className="os-drop-line" style={layout === 'rail' ? { top: -7 } : undefined} />}
              {layout === 'rail' && (
                <span className={`os-rail-num${active ? ' is-active' : ''}`}>
                  <span style={s.hidden ? { textDecoration: 'line-through' } : undefined}>{i + 1}</span>
                </span>
              )}
              <button
                type="button"
                aria-label={`Folie ${i + 1}`}
                aria-current={active ? 'true' : undefined}
                className={`os-thumb${active ? ' is-active' : ''}${sel ? ' is-selected' : ''}${s.hidden ? ' is-hidden' : ''}`}
                onPointerDown={(e) => onPointerDown(e, s)}
                onPointerMove={onPointerMove}
                onPointerUp={(e) => onPointerUp(e, s)}
                onDoubleClick={() => layout === 'grid' && ctl.run('view.normal')}
                onContextMenu={(e) => openMenu(e, s)}
              >
                <SlideView slide={s} size={deck.size} theme={deck.theme} width={thumbW} mode="thumb" />
                {s.hidden && (
                  <span className="os-thumb-hidden-icon">
                    <EyeOff size={12} />
                  </span>
                )}
                <PeerAvatars peers={here} />
              </button>
              {layout === 'grid' && <span className="os-sorter-num">{i + 1}</span>}
            </li>
          )
        })}
        {dropAt === deck.slides.length && (
          <li style={{ height: 0 }}>
            <span className="os-drop-line" style={layout === 'rail' ? { top: -7 } : undefined} />
          </li>
        )}
      </ol>
      {menu && <ContextMenu x={menu.x} y={menu.y} items={items} onClose={() => setMenu(null)} />}
    </>
  )
}

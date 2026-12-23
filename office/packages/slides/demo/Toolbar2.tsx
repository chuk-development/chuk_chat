import {
  Grid3x3,
  Hash,
  LayoutDashboard,
  LayoutTemplate,
  MessageSquare,
  MessageSquarePlus,
  Omega,
  Paintbrush,
  PaintBucket,
  PanelBottom,
  Palette,
  PanelsTopLeft,
  Play,
  RectangleHorizontal,
  Rows3,
  Ruler,
  Settings2,
  Shapes,
  SwatchBook,
  Timer,
  Video,
  Wand2,
} from 'lucide-react'
import { type ReactNode, useEffect, useState } from 'react'

import { ANIM_NAMES } from '../src/editor/Panels'
import { ANIM_TYPES, TRANSITION_TYPES } from '../src/model/schema'
import type { EditorApi } from '../src/types'

/* Second demo toolbar row: the round-2 commands (the app maps its ribbon ids to the same names). */

const TRANSITION_NAMES: Record<string, string> = { none: 'Kein Übergang', fade: 'Verblassen', push: 'Schieben', wipe: 'Wischen', zoom: 'Zoom', cover: 'Aufdecken', morph: 'Morphen' }

function useApiState(api: EditorApi | undefined) {
  const [, set] = useState(0)
  useEffect(() => (api ? api.subscribe(() => set((n) => n + 1)) : undefined), [api])
  return api?.getState() ?? {}
}

function Btn({ label, on, children, onClick, testId }: { label: string; on?: boolean; children: ReactNode; onClick: () => void; testId?: string }) {
  return (
    <button type="button" className={`tb-btn${on ? ' is-on' : ''}`} title={label} aria-label={label} aria-pressed={on} data-testid={testId} onMouseDown={(e) => e.preventDefault()} onClick={onClick}>
      {children}
    </button>
  )
}

const Sep = () => <span className="tb-sep" />

export function Toolbar2({ api }: { api?: EditorApi }) {
  const st = useApiState(api)
  if (!api) return <div className="tb" />
  const run = (c: string, a?: unknown) => {
    try {
      api.run(c, a)
    } catch (e) {
      window.dispatchEvent(new CustomEvent('os-error', { detail: (e as Error).message }))
    }
  }
  return (
    <div className="tb tb-2">
      <select className="tb-select" aria-label="Übergang" data-testid="tb2-transition" value={String(st.transition ?? 'none')} style={{ width: 118 }} onChange={(e) => run('transition.set', { value: e.target.value })}>
        {TRANSITION_TYPES.map((t) => (
          <option key={t} value={t}>
            {TRANSITION_NAMES[t]}
          </option>
        ))}
      </select>
      <Btn label="Übergang: Vorschau" testId="tb2-transition-preview" onClick={() => run('transition.preview')}>
        <Play size={16} />
      </Btn>
      <select className="tb-select" aria-label="Animation" data-testid="tb2-animation" value={String(st.animation ?? 'none')} style={{ width: 132 }} onChange={(e) => run('animation.set', { value: e.target.value })}>
        <option value="none">Keine Animation</option>
        {ANIM_TYPES.map((t) => (
          <option key={t} value={t}>
            {ANIM_NAMES[t]}
          </option>
        ))}
      </select>
      <Btn label="Animationsbereich" on={Boolean(st.animationPane)} testId="tb2-anim-pane" onClick={() => run('animation.pane')}>
        <Wand2 size={16} />
      </Btn>
      <Sep />
      <Btn label="Kommentare" on={Boolean(st.commentsPane)} testId="tb2-comments" onClick={() => run('view.comments')}>
        <MessageSquare size={16} />
      </Btn>
      <Btn label="Neuer Kommentar (Strg+Alt+M)" testId="tb2-comment-new" onClick={() => run('insert.comment')}>
        <MessageSquarePlus size={16} />
      </Btn>
      <Sep />
      <Btn label="Designideen" on={Boolean(st.designerOpen)} testId="tb2-designer" onClick={() => run('design.ideas')}>
        <LayoutDashboard size={16} />
      </Btn>
      <Btn label="Varianten" testId="tb2-variants" onClick={() => run('design.variant')}>
        <Palette size={16} />
      </Btn>
      <Btn label="Farben und Schriften" testId="tb2-theme-editor" onClick={() => run('design.themeEditor')}>
        <SwatchBook size={16} />
      </Btn>
      <Btn label="Foliengröße" testId="tb2-size" onClick={() => run('design.slideSize')}>
        <RectangleHorizontal size={16} />
      </Btn>
      <Btn label="Hintergrund formatieren" testId="tb2-background" onClick={() => run('design.background')}>
        <PaintBucket size={16} />
      </Btn>
      <Btn label="Folienmaster" on={st.masterView === true} testId="tb2-master" onClick={() => run(st.masterView ? 'master.close' : 'view.master')}>
        <LayoutTemplate size={16} />
      </Btn>
      <Sep />
      <Btn label="Schnellformat" testId="tb2-quickstyle" onClick={() => run('arrange.quickStyle')}>
        <Shapes size={16} />
      </Btn>
      <Btn label="Format übertragen (Strg+Umschalt+C)" on={Boolean(st.painter)} testId="tb2-painter" onClick={() => run('format.painter')}>
        <Paintbrush size={16} />
      </Btn>
      <Btn label="Sonderzeichen" testId="tb2-symbol" onClick={() => run('insert.symbol')}>
        <Omega size={16} />
      </Btn>
      <Btn label="Symbole" testId="tb2-icons" onClick={() => run('insert.icon')}>
        <Shapes size={16} />
      </Btn>
      <Btn label="Video" testId="tb2-video" onClick={() => run('insert.video')}>
        <Video size={16} />
      </Btn>
      <Btn label="Abschnitt" testId="tb2-section" onClick={() => run('slide.section')}>
        <Rows3 size={16} />
      </Btn>
      <Btn label="Kopf- und Fußzeile" testId="tb2-footer" onClick={() => run('insert.footer')}>
        <PanelBottom size={16} />
      </Btn>
      <Btn label="Foliennummer" on={Boolean((st.footer as { number?: boolean } | null)?.number)} testId="tb2-number" onClick={() => run('insert.slideNumber')}>
        <Hash size={16} />
      </Btn>
      <Sep />
      <Btn label="Lineal" on={Boolean(st.ruler)} testId="tb2-ruler" onClick={() => run('view.ruler')}>
        <Ruler size={16} />
      </Btn>
      <Btn label="Gitternetzlinien" on={Boolean(st.gridlines)} testId="tb2-grid" onClick={() => run('view.gridlines')}>
        <Grid3x3 size={16} />
      </Btn>
      <Sep />
      <Btn label="Probelauf" testId="tb2-rehearse" onClick={() => run('show.rehearse')}>
        <Timer size={16} />
      </Btn>
      <Btn label="Bildschirmpräsentation einrichten" testId="tb2-setup" onClick={() => run('show.setup')}>
        <Settings2 size={16} />
      </Btn>
      <Btn label="Referentenansicht" testId="tb2-presenter" onClick={() => run('present.start', { from: 'current', presenter: true })}>
        <PanelsTopLeft size={16} />
      </Btn>
    </div>
  )
}

import {
  AlignCenter,
  AlignHorizontalDistributeCenter,
  AlignLeft,
  AlignRight,
  AlignStartVertical,
  ArrowDownToLine,
  ArrowUpToLine,
  BarChart3,
  Bold,
  Circle,
  Group,
  Image,
  Italic,
  LayoutGrid,
  List,
  ListOrdered,
  Minus,
  MoveRight,
  NotebookPen,
  PaintBucket,
  Presentation,
  Redo2,
  RectangleHorizontal,
  Search,
  Shapes,
  SquarePlus,
  Star,
  Table,
  Triangle,
  Type,
  Underline,
  Undo2,
  Ungroup,
  ZoomIn,
  ZoomOut,
} from 'lucide-react'
import { type ReactNode, useEffect, useState } from 'react'

import { LAYOUTS } from '../src/model/layouts'
import { ICON_NAMES } from '../src/render/icons'
import type { EditorApi } from '../src/types'

/* Small test toolbar for the demo page. The real ribbon belongs to the app shell. */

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

function Sel({ label, value, options, onChange, width = 110, testId }: { label: string; value: string; options: [string, string][]; onChange: (v: string) => void; width?: number; testId?: string }) {
  return (
    <select className="tb-select" aria-label={label} title={label} value={value} style={{ width }} data-testid={testId} onChange={(e) => onChange(e.target.value)}>
      {options.map(([v, l]) => (
        <option key={v} value={v}>
          {l}
        </option>
      ))}
    </select>
  )
}

const Sep = () => <span className="tb-sep" />

export function Toolbar({ api }: { api?: EditorApi }) {
  const st = useApiState(api)
  if (!api) return <div className="tb" />
  const run = (c: string, a?: unknown) => api.run(c, a)
  const sel = (st.selection as string[]) ?? []
  return (
    <div className="tb">
      <Btn label="Rückgängig (Strg+Z)" onClick={() => run('edit.undo')}>
        <Undo2 size={16} />
      </Btn>
      <Btn label="Wiederholen (Strg+Y)" onClick={() => run('edit.redo')}>
        <Redo2 size={16} />
      </Btn>
      <Sep />
      <Btn label="Neue Folie" testId="new-slide" onClick={() => run('slide.add', { layout: 'titel-inhalt' })}>
        <SquarePlus size={16} />
      </Btn>
      <Sel label="Layout" testId="layout" value={String(st.layout ?? '')} options={LAYOUTS.map((l) => [l.id, l.name])} onChange={(v) => run('slide.layout', { layout: v })} width={120} />
      <Sep />
      <Btn label="Textfeld" testId="insert-text" onClick={() => run('insert.text', { text: 'Neuer Text' })}>
        <Type size={16} />
      </Btn>
      <Btn label="Rechteck" testId="insert-rect" onClick={() => run('insert.shape', { shape: 'rect' })}>
        <RectangleHorizontal size={16} />
      </Btn>
      <Btn label="Ellipse" onClick={() => run('insert.shape', { shape: 'ellipse' })}>
        <Circle size={16} />
      </Btn>
      <Btn label="Dreieck" onClick={() => run('insert.shape', { shape: 'triangle' })}>
        <Triangle size={16} />
      </Btn>
      <Btn label="Pfeil" onClick={() => run('insert.shape', { shape: 'arrow' })}>
        <MoveRight size={16} />
      </Btn>
      <Btn label="Linie" onClick={() => run('insert.shape', { shape: 'line' })}>
        <Minus size={16} />
      </Btn>
      <Btn label="Stern" onClick={() => run('insert.shape', { shape: 'star' })}>
        <Star size={16} />
      </Btn>
      <Sel
        label="Weitere Formen"
        value=""
        options={[
          ['', 'Formen'],
          ['roundRect', 'Abgerundet'],
          ['callout', 'Sprechblase'],
        ]}
        onChange={(v) => v && run('insert.shape', { shape: v })}
        width={92}
      />
      <Btn label="Bild" onClick={() => run('insert.image')}>
        <Image size={16} />
      </Btn>
      <Btn label="Tabelle" testId="insert-table" onClick={() => run('insert.table', { rows: 3, cols: 3 })}>
        <Table size={16} />
      </Btn>
      <Btn label="Diagramm" onClick={() => run('insert.chart', { kind: 'bar' })}>
        <BarChart3 size={16} />
      </Btn>
      <Sel label="Symbol" value="" options={[['', 'Symbol'], ...ICON_NAMES.map((n) => [n, n] as [string, string])]} onChange={(v) => v && run('insert.icon', { name: v })} width={84} />
      <Sep />
      <Btn label="Fett (Strg+B)" on={Boolean(st.bold)} testId="bold" onClick={() => run('text.bold')}>
        <Bold size={16} />
      </Btn>
      <Btn label="Kursiv (Strg+I)" on={Boolean(st.italic)} onClick={() => run('text.italic')}>
        <Italic size={16} />
      </Btn>
      <Btn label="Unterstrichen (Strg+U)" on={Boolean(st.underline)} onClick={() => run('text.underline')}>
        <Underline size={16} />
      </Btn>
      <Sel
        label="Schriftgröße"
        value={String(Math.round(Number(st.fontSize ?? 18)))}
        options={[8, 10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 40, 44, 48, 54, 60, 72, 96].map((n) => [String(n), String(n)])}
        onChange={(v) => run('text.size', { size: Number(v) })}
        width={56}
        testId="font-size"
      />
      <label className="tb-color" title="Textfarbe">
        <span style={{ fontWeight: 600 }}>A</span>
        <input type="color" aria-label="Textfarbe" onChange={(e) => run('text.color', { color: e.target.value })} />
      </label>
      <Btn label="Linksbündig" on={st.align === 'left'} onClick={() => run('text.align', { align: 'left' })}>
        <AlignLeft size={16} />
      </Btn>
      <Btn label="Zentriert" on={st.align === 'center'} onClick={() => run('text.align', { align: 'center' })}>
        <AlignCenter size={16} />
      </Btn>
      <Btn label="Rechtsbündig" on={st.align === 'right'} onClick={() => run('text.align', { align: 'right' })}>
        <AlignRight size={16} />
      </Btn>
      <Btn label="Aufzählung" on={st.list === 'bullet'} onClick={() => run('text.list', { list: 'bullet' })}>
        <List size={16} />
      </Btn>
      <Btn label="Nummerierung" on={st.list === 'ordered'} onClick={() => run('text.list', { list: 'ordered' })}>
        <ListOrdered size={16} />
      </Btn>
      <label className="tb-color" title="Füllfarbe">
        <PaintBucket size={14} />
        <input type="color" aria-label="Füllfarbe" onChange={(e) => run('shape.fill', { color: e.target.value })} />
      </label>
      <Sep />
      <Btn label="Nach vorne" onClick={() => run('arrange.forward')}>
        <ArrowUpToLine size={16} />
      </Btn>
      <Btn label="Nach hinten" onClick={() => run('arrange.backward')}>
        <ArrowDownToLine size={16} />
      </Btn>
      <Btn label="Links ausrichten" onClick={() => run('align.left')}>
        <AlignStartVertical size={16} />
      </Btn>
      <Btn label="Horizontal verteilen" onClick={() => run('distribute.h')}>
        <AlignHorizontalDistributeCenter size={16} />
      </Btn>
      <Btn label="Gruppieren (Strg+G)" onClick={() => run('arrange.group')}>
        <Group size={16} />
      </Btn>
      <Btn label="Gruppierung aufheben" onClick={() => run('arrange.ungroup')}>
        <Ungroup size={16} />
      </Btn>
      <Sel
        label="Animation"
        value={String(st.animation ?? 'none')}
        options={[
          ['none', 'Keine Animation'],
          ['appear', 'Erscheinen'],
          ['fade', 'Einblenden'],
        ]}
        onChange={(v) => run('element.animation', { type: v })}
        width={120}
      />
      <Sep />
      <Sel
        label="Design"
        testId="theme"
        value={String(st.theme ?? 'hell')}
        options={[
          ['hell', 'Design: Hell'],
          ['dunkel', 'Design: Dunkel'],
          ['papier', 'Design: Papier'],
          ['blau', 'Design: Blau'],
          ...(['hell', 'dunkel', 'papier', 'blau'].includes(String(st.theme)) ? [] : [[String(st.theme), 'Design: Importiert'] as [string, string]]),
        ]}
        onChange={(v) => run('theme.apply', { id: v })}
        width={120}
      />
      <Sel
        label="Übergang"
        value={String(st.transition ?? 'none')}
        options={[
          ['none', 'Kein Übergang'],
          ['fade', 'Verblassen'],
          ['push', 'Schieben'],
        ]}
        onChange={(v) => run('slide.transition', { type: v })}
        width={112}
      />
      <label className="tb-color" title="Folienhintergrund">
        <Shapes size={14} />
        <input type="color" aria-label="Folienhintergrund" onChange={(e) => run('slide.background', { color: e.target.value })} />
      </label>
      <Sel
        label="Format"
        value={String(st.ratio ?? '16:9')}
        options={[
          ['16:9', '16:9'],
          ['4:3', '4:3'],
        ]}
        onChange={(v) => run('deck.ratio', { ratio: v })}
        width={60}
      />
      <Sep />
      <Btn label="Verkleinern" onClick={() => run('view.zoomOut')}>
        <ZoomOut size={16} />
      </Btn>
      <button type="button" className="tb-text" onClick={() => run('view.zoom', { value: 'fit' })} title="An Fenster anpassen">
        {Math.round(Number(st.zoom ?? 1) * 100)} %
      </button>
      <Btn label="Vergrößern" onClick={() => run('view.zoomIn')}>
        <ZoomIn size={16} />
      </Btn>
      <Btn label="Foliensortierung" on={st.view === 'sorter'} testId="tb-sorter" onClick={() => run(st.view === 'sorter' ? 'view.normal' : 'view.sorter')}>
        <LayoutGrid size={16} />
      </Btn>
      <Btn label="Notizen" on={Boolean(st.notesOpen)} onClick={() => run('view.notes')}>
        <NotebookPen size={16} />
      </Btn>
      <Btn label="Suchen und Ersetzen (Strg+H)" onClick={() => run('find.open', { replace: true })}>
        <Search size={16} />
      </Btn>
      <Btn label="Ab aktueller Folie präsentieren" testId="tb-present" onClick={() => run('present.start', { from: 'current' })}>
        <Presentation size={16} />
      </Btn>
      <span className="tb-info">{sel.length ? `${sel.length} ausgewählt` : ''}</span>
    </div>
  )
}

import { Minus, Pipette, Plus, X } from 'lucide-react'
import { prepareImageBytes } from '../security/image'
import { type ReactNode, useEffect, useMemo, useRef, useState } from 'react'

import { QUICK_STYLES, themeVariants } from '../model/design'
import type { ChartData, DeckRatio, Theme } from '../model/schema'
import { ChartSvg } from '../render/Chart'
import { ICON_NAMES, ICONS } from '../render/icons'
import { shapePath } from '../render/shapes'
import { SlideView } from '../render/SlideView'
import type { SlidesController } from './controller'
import { fmtTime } from './Present'
import { CHART_NAMES } from './StageExtras'

/* Dialogs of the editor (shadcn look: overlay, 12px radius, title, footer buttons). German texts. */

const CM = 28.3465

function Dialog({ title, children, footer, onClose, wide, testId }: { title: string; children: ReactNode; footer?: ReactNode; onClose: () => void; wide?: boolean; testId?: string }) {
  const ref = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const first = ref.current?.querySelector<HTMLElement>('input:not([type=hidden]), select, button.is-primary')
    if (first) first.focus()
    else ref.current?.focus()
    // Esc closes the dialog wherever the focus is.
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== 'Escape') return
      e.preventDefault()
      e.stopPropagation()
      onClose()
    }
    window.addEventListener('keydown', onKey, true)
    return () => window.removeEventListener('keydown', onKey, true)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])
  return (
    <div className="os-dialog-overlay" onPointerDown={(e) => e.target === e.currentTarget && onClose()}>
      <div
        ref={ref}
        className={`os-dialog${wide ? ' is-wide' : ''}`}
        tabIndex={-1}
        role="dialog"
        aria-modal="true"
        aria-label={title}
        data-testid={testId ?? 'dialog'}
        onKeyDown={(e) => e.stopPropagation()}
      >
        <div className="os-dialog-head">
          <b>{title}</b>
          <button type="button" className="os-btn os-icon-btn" aria-label="Schließen" onClick={onClose}>
            <X size={16} />
          </button>
        </div>
        <div className="os-dialog-body">{children}</div>
        {footer && <div className="os-dialog-foot">{footer}</div>}
      </div>
    </div>
  )
}

function Buttons({ onCancel, onOk, ok = 'Übernehmen', extra }: { onCancel: () => void; onOk: () => void; ok?: string; extra?: ReactNode }) {
  return (
    <>
      {extra}
      <span className="os-spacer" />
      <button type="button" className="os-btn" onClick={onCancel}>
        Abbrechen
      </button>
      <button type="button" className="os-btn is-primary" data-testid="dialog-ok" onClick={onOk}>
        {ok}
      </button>
    </>
  )
}

export function Dialogs({ ctl }: { ctl: SlidesController }) {
  const d = ctl.dialog
  if (!d) return null
  const close = () => ctl.run('dialog.close')
  const safe = (fn: () => void) => () => {
    try {
      fn()
      close()
    } catch (e) {
      alertError(e)
    }
  }
  switch (d.kind) {
    case 'slideSize':
      return <SlideSizeDialog ctl={ctl} close={close} safe={safe} />
    case 'footer':
      return <FooterDialog ctl={ctl} close={close} safe={safe} />
    case 'showSetup':
      return <ShowSetupDialog ctl={ctl} close={close} safe={safe} />
    case 'theme':
      return <ThemeDialog ctl={ctl} close={close} safe={safe} tab={(d.args?.tab as 'variants' | 'editor') ?? 'variants'} />
    case 'symbol':
      return <SymbolDialog ctl={ctl} close={close} />
    case 'icon':
      return <IconDialog ctl={ctl} close={close} />
    case 'chartData':
      return <ChartDataDialog ctl={ctl} close={close} safe={safe} id={String(d.args?.id ?? '')} />
    case 'quickStyle':
      return <QuickStyleDialog ctl={ctl} close={close} safe={safe} />
    case 'rehearsal':
      return <RehearsalDialog ctl={ctl} />
    case 'section':
      return <NameDialog ctl={ctl} close={close} safe={safe} title={d.args?.mode === 'rename' ? 'Abschnitt umbenennen' : 'Abschnitt hinzufügen'} initial={d.args?.mode === 'rename' ? (ctl.model.sections().find((s) => s.id === d.args?.id)?.name ?? '') : 'Neuer Abschnitt'} onOk={(name) => ctl.run(d.args?.mode === 'rename' ? 'section.rename' : 'slide.section', { id: d.args?.id, name })} />
    case 'layoutName':
      return <NameDialog ctl={ctl} close={close} safe={safe} title="Layout umbenennen" initial={ctl.model.layouts().find((l) => l.id === d.args?.id)?.name ?? ''} onOk={(name) => ctl.run('master.renameLayout', { id: d.args?.id, name })} />
    case 'background':
      return <BackgroundDialog ctl={ctl} close={close} safe={safe} />
  }
  return null
}

function alertError(e: unknown) {
  if (typeof window !== 'undefined') window.dispatchEvent(new CustomEvent('os-error', { detail: (e as Error).message }))
}

type DProps = { ctl: SlidesController; close: () => void; safe: (fn: () => void) => () => void }

function SlideSizeDialog({ ctl, close, safe }: DProps) {
  const size = ctl.model.size
  const [ratio, setRatio] = useState<DeckRatio>(size.ratio)
  const [w, setW] = useState(String(Math.round((size.w / CM) * 100) / 100).replace('.', ','))
  const [h, setH] = useState(String(Math.round((size.h / CM) * 100) / 100).replace('.', ','))
  const [mode, setMode] = useState<'fit' | 'max'>('fit')
  const presets: [DeckRatio, string, string][] = [
    ['16:9', 'Breitbild', '16:9 · 33,87 × 19,05 cm'],
    ['4:3', 'Standard', '4:3 · 25,4 × 19,05 cm'],
    ['16:10', 'Breitbild 16:10', '16:10 · 30,48 × 19,05 cm'],
    ['a4', 'A4 quer', '297 × 210 mm'],
    ['custom', 'Benutzerdefiniert', 'Breite und Höhe in cm'],
  ]
  const num = (s: string) => Number(s.replace(',', '.'))
  return (
    <Dialog
      title="Foliengröße"
      testId="dialog-slideSize"
      onClose={close}
      footer={
        <Buttons
          onCancel={close}
          onOk={safe(() => {
            if (ratio === 'custom') ctl.run('design.slideSize', { w: num(w) * CM, h: num(h) * CM, mode })
            else ctl.run('design.slideSize', { value: ratio })
          })}
        />
      }
    >
      <div className="os-choice-list">
        {presets.map(([id, name, sub]) => (
          <label key={id} className={`os-choice${ratio === id ? ' is-on' : ''}`}>
            <input type="radio" name="ratio" checked={ratio === id} onChange={() => setRatio(id)} />
            <span className="os-ratio-sample" style={{ aspectRatio: id === '4:3' ? '4/3' : id === '16:10' ? '16/10' : id === 'a4' ? '297/210' : id === 'custom' ? `${num(w)}/${num(h)}` : '16/9' }} />
            <span>
              <b>{name}</b>
              <small>{sub}</small>
            </span>
          </label>
        ))}
      </div>
      {ratio === 'custom' && (
        <div className="os-row">
          <label className="os-field">
            <span>Breite (cm)</span>
            <input className="os-input" data-testid="size-w" value={w} onChange={(e) => setW(e.target.value)} />
          </label>
          <label className="os-field">
            <span>Höhe (cm)</span>
            <input className="os-input" data-testid="size-h" value={h} onChange={(e) => setH(e.target.value)} />
          </label>
        </div>
      )}
      <div className="os-row">
        <label className="os-check">
          <input type="radio" name="mode" checked={mode === 'fit'} onChange={() => setMode('fit')} /> Passend skalieren
        </label>
        <label className="os-check">
          <input type="radio" name="mode" checked={mode === 'max'} onChange={() => setMode('max')} /> Maximieren
        </label>
      </div>
    </Dialog>
  )
}

function FooterDialog({ ctl, close, safe }: DProps) {
  const f = ctl.model.footer ?? {}
  const [date, setDate] = useState(f.date && f.date !== 'none')
  const [dateMode, setDateMode] = useState<'auto' | 'fixed'>(f.date === 'fixed' ? 'fixed' : 'auto')
  const [dateText, setDateText] = useState(f.dateText ?? new Date().toLocaleDateString('de-DE'))
  const [number, setNumber] = useState(Boolean(f.number))
  const [footer, setFooter] = useState(Boolean(f.text))
  const [text, setText] = useState(f.text ?? '')
  const [skip, setSkip] = useState(Boolean(f.skipTitle))
  return (
    <Dialog
      title="Kopf- und Fußzeile"
      testId="dialog-footer"
      onClose={close}
      footer={
        <Buttons
          onCancel={close}
          ok="Für alle übernehmen"
          onOk={safe(() => ctl.run('footer.set', { date: date ? dateMode : 'none', dateText, number, text: footer ? text : '', skipTitle: skip }))}
        />
      }
    >
      <label className="os-check">
        <input type="checkbox" data-testid="footer-date" checked={Boolean(date)} onChange={(e) => setDate(e.target.checked)} /> Datum und Uhrzeit
      </label>
      {date && (
        <div className="os-indent">
          <label className="os-check">
            <input type="radio" checked={dateMode === 'auto'} onChange={() => setDateMode('auto')} /> Automatisch aktualisieren ({new Date().toLocaleDateString('de-DE')})
          </label>
          <label className="os-check">
            <input type="radio" checked={dateMode === 'fixed'} onChange={() => setDateMode('fixed')} /> Fest
            <input className="os-input" value={dateText} disabled={dateMode !== 'fixed'} onChange={(e) => setDateText(e.target.value)} />
          </label>
        </div>
      )}
      <label className="os-check">
        <input type="checkbox" data-testid="footer-number" checked={number} onChange={(e) => setNumber(e.target.checked)} /> Foliennummer
      </label>
      <label className="os-check">
        <input type="checkbox" data-testid="footer-text-on" checked={footer} onChange={(e) => setFooter(e.target.checked)} /> Fußzeile
      </label>
      {footer && <input className="os-input os-indent" data-testid="footer-text" value={text} placeholder="Text der Fußzeile" onChange={(e) => setText(e.target.value)} />}
      <label className="os-check">
        <input type="checkbox" checked={skip} onChange={(e) => setSkip(e.target.checked)} /> Auf Titelfolie nicht anzeigen
      </label>
    </Dialog>
  )
}

function ShowSetupDialog({ ctl, close, safe }: DProps) {
  const s = ctl.model.show ?? {}
  const n = ctl.model.slideCount()
  const [loop, setLoop] = useState(Boolean(s.loop))
  const [noAnim, setNoAnim] = useState(Boolean(s.noAnimations))
  const [timings, setTimings] = useState(s.useTimings !== false)
  const [all, setAll] = useState(s.from === undefined && s.to === undefined)
  const [from, setFrom] = useState(String(s.from ?? 1))
  const [to, setTo] = useState(String(s.to ?? n))
  const [pen, setPen] = useState(s.penColor ?? '#ef4444')
  return (
    <Dialog
      title="Bildschirmpräsentation einrichten"
      testId="dialog-showSetup"
      onClose={close}
      footer={
        <Buttons
          onCancel={close}
          onOk={safe(() => ctl.run('show.set', { loop, noAnimations: noAnim, useTimings: timings, from: all ? null : Number(from), to: all ? null : Number(to), penColor: pen }))}
        />
      }
    >
      <div className="os-panel-label">Optionen</div>
      <label className="os-check">
        <input type="checkbox" data-testid="show-loop" checked={loop} onChange={(e) => setLoop(e.target.checked)} /> Wiederholen, bis Esc gedrückt wird
      </label>
      <label className="os-check">
        <input type="checkbox" checked={noAnim} onChange={(e) => setNoAnim(e.target.checked)} /> Präsentation ohne Animation
      </label>
      <label className="os-check">
        <input type="checkbox" checked={timings} onChange={(e) => setTimings(e.target.checked)} /> Gespeicherte Folienzeiten verwenden
      </label>
      <div className="os-panel-label">Folien anzeigen</div>
      <label className="os-check">
        <input type="radio" checked={all} onChange={() => setAll(true)} /> Alle
      </label>
      <label className="os-check">
        <input type="radio" checked={!all} onChange={() => setAll(false)} /> Von
        <input className="os-input is-num" value={from} disabled={all} onChange={(e) => setFrom(e.target.value)} /> bis
        <input className="os-input is-num" value={to} disabled={all} onChange={(e) => setTo(e.target.value)} />
      </label>
      <div className="os-panel-label">Stiftfarbe</div>
      <div className="os-swatches">
        {['#ef4444', '#2563eb', '#16a34a', '#09090b', '#ffffff', '#f59e0b'].map((c) => (
          <button key={c} type="button" className={`os-swatch${pen === c ? ' is-on' : ''}`} aria-label={`Farbe ${c}`} style={{ background: c }} onClick={() => setPen(c)} />
        ))}
      </div>
    </Dialog>
  )
}

const FONTS = ['Geist Variable', 'Georgia', 'Arial', 'Helvetica', 'Times New Roman', 'Verdana', 'Trebuchet MS', 'Courier New']

function ThemeDialog({ ctl, close, safe, tab: tab0 }: DProps & { tab: 'variants' | 'editor' }) {
  const deck = ctl.deck()
  const slide = ctl.currentSlide() ?? deck.slides[0]
  const [tab, setTab] = useState(tab0)
  const [t, setT] = useState<Theme>({ ...deck.theme })
  const variants = useMemo(() => themeVariants(deck.theme), [deck.theme])
  const colors: [keyof Theme, string][] = [
    ['background', 'Hintergrund'],
    ['text', 'Text'],
    ['muted', 'Text gedämpft'],
    ['accent', 'Akzent 1'],
    ['accent2', 'Akzent 2'],
    ['accent3', 'Akzent 3'],
  ]
  return (
    <Dialog
      title="Design"
      wide
      testId="dialog-theme"
      onClose={close}
      footer={tab === 'editor' ? <Buttons onCancel={close} onOk={safe(() => ctl.run('theme.set', { ...t, name: t.name }))} /> : <Buttons onCancel={close} ok="Schließen" onOk={close} />}
    >
      <div className="os-tabs">
        <button type="button" className={tab === 'variants' ? 'is-on' : ''} onClick={() => setTab('variants')}>
          Varianten
        </button>
        <button type="button" className={tab === 'editor' ? 'is-on' : ''} data-testid="theme-tab-editor" onClick={() => setTab('editor')}>
          Farben und Schriften
        </button>
      </div>
      {tab === 'variants' ? (
        <div className="os-variant-grid" data-testid="theme-variants">
          {variants.map((v, i) => (
            <button key={v.id + i} type="button" className={`os-idea${deck.theme.id === v.id ? ' is-on' : ''}`} onClick={() => ctl.run('design.variant', { index: i })}>
              {slide && <SlideView slide={slide} size={deck.size} theme={v} width={200} mode="thumb" />}
              <span>{i === 0 ? 'Aktuell' : v.name}</span>
            </button>
          ))}
        </div>
      ) : (
        <div className="os-theme-editor">
          <div>
            {colors.map(([k, label]) => (
              <label key={k} className="os-field is-row">
                <span>{label}</span>
                <input type="color" data-testid={`theme-${k}`} value={String(t[k])} onChange={(e) => setT({ ...t, [k]: e.target.value })} />
                <code>{String(t[k])}</code>
              </label>
            ))}
            <label className="os-field">
              <span>Überschriften</span>
              <select className="os-select" value={t.headingFont} onChange={(e) => setT({ ...t, headingFont: e.target.value })}>
                {[...new Set([t.headingFont, ...FONTS])].map((f) => (
                  <option key={f} value={f}>
                    {f.replace(/ Variable$/, '')}
                  </option>
                ))}
              </select>
            </label>
            <label className="os-field">
              <span>Text</span>
              <select className="os-select" value={t.bodyFont} onChange={(e) => setT({ ...t, bodyFont: e.target.value })}>
                {[...new Set([t.bodyFont, ...FONTS])].map((f) => (
                  <option key={f} value={f}>
                    {f.replace(/ Variable$/, '')}
                  </option>
                ))}
              </select>
            </label>
            <label className="os-field">
              <span>Name</span>
              <input className="os-input" value={t.name} onChange={(e) => setT({ ...t, name: e.target.value })} />
            </label>
          </div>
          <div className="os-theme-preview">{slide && <SlideView slide={slide} size={deck.size} theme={t} width={300} mode="thumb" />}</div>
        </div>
      )}
    </Dialog>
  )
}

const SYMBOLS = '€ £ ¥ ¢ © ® ™ § ¶ † ‡ ° ± × ÷ ≈ ≠ ≤ ≥ ∞ √ ∑ ∏ ∫ ∆ π µ Ω α β γ δ ε λ σ φ ← → ↑ ↓ ↔ ⇒ ⇔ • · … – — „ “ ” ‚ ‘ ’ « » ‹ › ½ ⅓ ¼ ¾ ¹ ² ³ ‰ ✓ ✗ ★ ☆ ♥ ♦ ♣ ♠ ☐ ☑ ⚠ ☎ ✉ ♪ ∅ ∈ ∩ ∪ ⊂ ¬ ∧ ∨ ∀ ∃'.split(' ')

function SymbolDialog({ ctl, close }: { ctl: SlidesController; close: () => void }) {
  return (
    <Dialog title="Symbol einfügen" testId="dialog-symbol" onClose={close}>
      <div className="os-symbol-grid">
        {SYMBOLS.map((s) => (
          <button
            key={s}
            type="button"
            className="os-symbol"
            data-symbol={s}
            onMouseDown={(e) => e.preventDefault()}
            onClick={() => {
              ctl.run('dialog.close')
              ctl.run('insert.symbol', { char: s })
            }}
          >
            {s}
          </button>
        ))}
      </div>
    </Dialog>
  )
}

function IconDialog({ ctl, close }: { ctl: SlidesController; close: () => void }) {
  const [q, setQ] = useState('')
  const list = ICON_NAMES.filter((n) => n.includes(q.toLowerCase().trim()))
  return (
    <Dialog title="Symbole" wide testId="dialog-icon" onClose={close}>
      <input className="os-input" placeholder="Symbol suchen, z. B. rocket" value={q} onChange={(e) => setQ(e.target.value)} />
      <div className="os-icon-grid">
        {list.map((n) => {
          const I = ICONS[n]
          return (
            <button
              key={n}
              type="button"
              className="os-icon-cell"
              title={n}
              data-icon={n}
              onClick={() => {
                ctl.run('dialog.close')
                ctl.run('insert.icon', { name: n })
              }}
            >
              <I size={22} strokeWidth={1.75} />
              <small>{n}</small>
            </button>
          )
        })}
        {!list.length && <p className="os-empty">Kein Symbol gefunden.</p>}
      </div>
    </Dialog>
  )
}

function ChartDataDialog({ ctl, close, safe, id }: DProps & { id: string }) {
  const sid = ctl.model.slideOfElement(id)
  const el = sid ? ctl.model.element(sid, id) : undefined
  const [data, setData] = useState<ChartData>(() => structuredClone(el?.chart ?? { kind: 'bar', labels: ['A'], series: [{ name: 'Reihe 1', values: [1] }] }))
  if (!el) return null
  const setCell = (r: number, c: number, v: string) => {
    const next = structuredClone(data)
    if (r < 0 && c < 0) return
    if (r < 0) next.series[c].name = v
    else if (c < 0) next.labels[r] = v
    else next.series[c].values[r] = Number(v.replace(',', '.')) || 0
    setData(next)
  }
  const addRow = () => setData({ ...data, labels: [...data.labels, `Kategorie ${data.labels.length + 1}`], series: data.series.map((s) => ({ ...s, values: [...s.values, 0] })) })
  const addCol = () => setData({ ...data, series: [...data.series, { name: `Reihe ${data.series.length + 1}`, values: data.labels.map(() => 0) }] })
  const delRow = (r: number) => data.labels.length > 1 && setData({ ...data, labels: data.labels.filter((_, i) => i !== r), series: data.series.map((s) => ({ ...s, values: s.values.filter((_, i) => i !== r) })) })
  const delCol = (c: number) => data.series.length > 1 && setData({ ...data, series: data.series.filter((_, i) => i !== c) })
  const onlyOne = data.kind === 'pie' || data.kind === 'doughnut'
  return (
    <Dialog title="Diagrammdaten bearbeiten" wide testId="dialog-chartData" onClose={close} footer={<Buttons onCancel={close} onOk={safe(() => ctl.run('chart.data', { id, chart: data }))} />}>
      <div className="os-row">
        <label className="os-field">
          <span>Typ</span>
          <select className="os-select" data-testid="chart-dlg-kind" value={data.kind} onChange={(e) => setData({ ...data, kind: e.target.value as ChartData['kind'] })}>
            {Object.entries(CHART_NAMES).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
        </label>
        <label className="os-field">
          <span>Titel</span>
          <input className="os-input" value={data.title ?? ''} onChange={(e) => setData({ ...data, title: e.target.value || undefined })} />
        </label>
      </div>
      <div className="os-chart-editor">
        <div className="os-grid-wrap">
          <table className="os-data-grid" data-testid="chart-grid">
            <thead>
              <tr>
                <th className="is-corner">{data.kind === 'scatter' ? 'X' : 'Kategorie'}</th>
                {data.series.map((s, c) => (
                  <th key={c}>
                    <input value={s.name} aria-label={`Reihe ${c + 1}`} onChange={(e) => setCell(-1, c, e.target.value)} />
                    {data.series.length > 1 && !onlyOne && (
                      <button type="button" aria-label="Reihe löschen" onClick={() => delCol(c)}>
                        <Minus size={12} />
                      </button>
                    )}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {data.labels.map((l, r) => (
                <tr key={r}>
                  <th>
                    <input value={l} aria-label={`Kategorie ${r + 1}`} onChange={(e) => setCell(r, -1, e.target.value)} />
                    {data.labels.length > 1 && (
                      <button type="button" aria-label="Kategorie löschen" onClick={() => delRow(r)}>
                        <Minus size={12} />
                      </button>
                    )}
                  </th>
                  {data.series.map((s, c) => (
                    <td key={c}>
                      <input data-cell={`${r}:${c}`} inputMode="decimal" value={String(s.values[r] ?? 0).replace('.', ',')} onChange={(e) => setCell(r, c, e.target.value)} />
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
          <div className="os-row">
            <button type="button" className="os-btn" data-testid="chart-add-row" onClick={addRow}>
              <Plus size={14} /> Kategorie
            </button>
            {!onlyOne && (
              <button type="button" className="os-btn" data-testid="chart-add-col" onClick={addCol}>
                <Plus size={14} /> Reihe
              </button>
            )}
          </div>
        </div>
        <div className="os-chart-preview" data-testid="chart-preview">
          <ChartSvg chart={data} w={300} h={200} theme={ctl.model.theme} />
        </div>
      </div>
    </Dialog>
  )
}

function QuickStyleDialog({ ctl, close, safe }: DProps) {
  const t = ctl.model.theme
  const col = (c: string | null | undefined) => (c ? ({ $accent: t.accent, $accent2: t.accent2, $accent3: t.accent3, $text: t.text, $muted: t.muted, $background: t.background } as Record<string, string>)[c] ?? c : 'none')
  return (
    <Dialog title="Schnellformatvorlagen" testId="dialog-quickStyle" onClose={close}>
      <div className="os-qs-grid">
        {QUICK_STYLES.map((q) => {
          const p = q.props(t)
          return (
            <button key={q.id} type="button" className="os-qs" data-style={q.id} title={q.name} onClick={safe(() => ctl.run('arrange.quickStyle', { style: q.id }))}>
              <svg width={72} height={44} viewBox="0 0 72 44">
                <path d={shapePath('roundRect', 68, 40)} transform="translate(2 2)" fill={col(p.fill as string)} stroke={col(p.stroke as string)} strokeWidth={p.strokeWidth ?? 0} strokeDasharray={p.dash === 'dash' ? '6 3' : undefined} />
                <text x={36} y={27} textAnchor="middle" fontSize={13} fill={col((p.color as string) ?? '$text')} fontFamily="Geist Variable, sans-serif">
                  Abc
                </text>
              </svg>
              <small>{q.name}</small>
            </button>
          )
        })}
      </div>
    </Dialog>
  )
}

function RehearsalDialog({ ctl }: { ctl: SlidesController }) {
  const r = ctl.rehearsal
  return (
    <Dialog
      title="Probelauf beendet"
      testId="dialog-rehearsal"
      onClose={() => ctl.run('show.discardTimings')}
      footer={
        <>
          <span className="os-spacer" />
          <button type="button" className="os-btn" data-testid="rehearsal-no" onClick={() => ctl.run('show.discardTimings')}>
            Nein
          </button>
          <button type="button" className="os-btn is-primary" data-testid="rehearsal-yes" onClick={() => ctl.run('show.saveTimings')}>
            Ja, speichern
          </button>
        </>
      }
    >
      <p>Die Präsentation dauerte insgesamt {fmtTime(r?.total ?? 0)}. Sollen die neuen Folienzeiten gespeichert werden? Die Folien wechseln dann in der Bildschirmpräsentation von selbst.</p>
    </Dialog>
  )
}

function NameDialog({ close, safe, title, initial, onOk }: DProps & { title: string; initial: string; onOk: (name: string) => void }) {
  const [v, setV] = useState(initial)
  return (
    <Dialog title={title} testId="dialog-name" onClose={close} footer={<Buttons onCancel={close} onOk={safe(() => onOk(v))} />}>
      <label className="os-field">
        <span>Name</span>
        <input className="os-input" data-testid="name-input" value={v} onChange={(e) => setV(e.target.value)} onKeyDown={(e) => e.key === 'Enter' && safe(() => onOk(v))()} />
      </label>
    </Dialog>
  )
}

function BackgroundDialog({ ctl, close, safe }: DProps) {
  const t = ctl.model.theme
  const cur = ctl.currentSlide()?.background?.color
  const [color, setColor] = useState(cur && cur.startsWith('#') ? cur : t.background)
  const file = useRef<HTMLInputElement>(null)
  return (
    <Dialog
      title="Hintergrund formatieren"
      testId="dialog-background"
      onClose={close}
      footer={
        <Buttons
          onCancel={close}
          onOk={safe(() => ctl.run('slide.background', { color }))}
          extra={
            <>
              <button type="button" className="os-btn" onClick={safe(() => ctl.run('slide.background', { color, all: true }))}>
                Für alle übernehmen
              </button>
              <button type="button" className="os-btn" onClick={safe(() => ctl.run('slide.background', { reset: true }))}>
                Zurücksetzen
              </button>
            </>
          }
        />
      }
    >
      <div className="os-swatches">
        {[t.background, t.text, t.accent, t.accent2, t.accent3, '#ffffff', '#f4f4f5', '#18181b', '#fef3c7', '#e0f2fe'].map((c, i) => (
          <button key={c + i} type="button" className={`os-swatch${color === c ? ' is-on' : ''}`} aria-label={`Farbe ${c}`} style={{ background: c }} onClick={() => setColor(c)} />
        ))}
        <label className="os-swatch is-custom" title="Eigene Farbe">
          <Pipette size={14} />
          <input type="color" value={color} onChange={(e) => setColor(e.target.value)} />
        </label>
      </div>
      <button type="button" className="os-btn" onClick={() => file.current?.click()}>
        Bild als Hintergrund …
      </button>
      <input
        ref={file}
        type="file"
        accept="image/*"
        hidden
        onChange={async (e) => {
          const f = e.target.files?.[0]
          if (!f) return
          // Size header checked (decode bombs), SVG sanitised, before it is stored.
          let img: { bytes: Uint8Array; mime: string }
          try {
            img = prepareImageBytes(new Uint8Array(await f.arrayBuffer()), f.type || 'image/png')
          } catch (err) {
            window.dispatchEvent(new CustomEvent('os-error', { detail: (err as Error).message }))
            return
          }
          const blob = new Blob([img.bytes as BlobPart], { type: img.mime })
          const src = ctl.blobs ? await ctl.blobs.put(blob, img.mime) : await new Promise<string>((res) => {
            const r = new FileReader()
            r.onload = () => res(String(r.result))
            r.readAsDataURL(blob)
          })
          ctl.run('slide.background', { image: src })
          close()
        }}
      />
    </Dialog>
  )
}

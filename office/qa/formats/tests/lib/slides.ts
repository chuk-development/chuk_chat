// Slides: import like SlidesEditor.importFile (importPptx + applyImport into
// a SlidesModel), feature checks, pptx export like exportFile, re-import and
// round trips. PDF and PNG export need a browser: e2e/slides.spec.ts.
import { readFileSync } from 'node:fs'
import * as Y from 'yjs'
import { applyImport, importPptx } from '../../../../packages/slides/src/io/pptxImport'
import { exportPptxBuffer } from '../../../../packages/slides/src/io/pptxExport'
import { SlidesModel } from '../../../../packages/slides/src/model/deck'
import { paragraphsToPlain } from '../../../../packages/slides/src/model/richtext'
import type { DeckSnapshot, SlideElement } from '../../../../packages/slides/src/model/schema'
import { ab, type Manifest, normText, Recorder, writeOut } from './record'

export async function open(bytes: Uint8Array, format: string): Promise<SlidesModel> {
  const f = format.toLowerCase()
  // SlidesEditor.importFile accepts pptx only.
  if (f !== 'pptx') throw new Error(`Format ${format} wird nicht unterstützt (nur pptx)`)
  const deck = await importPptx(ab(bytes))
  const m = new SlidesModel(new Y.Doc())
  m.init()
  applyImport(m, deck, 'import')
  return m
}

export async function savePptx(m: SlidesModel): Promise<Uint8Array> {
  return new Uint8Array(await exportPptxBuffer(m.snapshot()))
}

export interface DeckSummary {
  size: string
  slides: number
  hidden: number[]
  titles: string[]
  text: string
  notes: string[]
  elements: string[]
  shapes: string[]
  images: string[]
  tables: string[]
  merges: string[]
  charts: string[]
  chartData: string[]
  transitions: string[]
  anims: string[]
  sections: string[]
  backgrounds: string[]
  bullets: string[]
  runs: string[]
  autofit: string[]
  groups: number
  links: string[]
  videos: number
  rotation: string[]
  fills: string[]
}

const t = (s: string) => normText(s).slice(0, 50)
const elText = (e: SlideElement) => paragraphsToPlain(e.paragraphs ?? []) + (e.cells ? ' ' + e.cells.flat().join(' ') : '')

export function summarize(snap: DeckSnapshot): DeckSummary {
  const s: DeckSummary = {
    size: `${snap.size.w}x${snap.size.h}`, slides: snap.slides.length, hidden: [], titles: [], text: '', notes: [], elements: [], shapes: [], images: [], tables: [], merges: [], charts: [], chartData: [],
    transitions: [], anims: [], sections: (snap.sections ?? []).map((x) => x.name), backgrounds: [], bullets: [], runs: [], autofit: [], groups: 0, links: [], videos: 0, rotation: [], fills: [],
  }
  const texts: string[] = []
  const groups = new Set<string>()
  snap.slides.forEach((sl, i) => {
    const n = i + 1
    if (sl.hidden) s.hidden.push(n)
    if (sl.notes?.trim()) s.notes.push(`${n}:${t(sl.notes)}`)
    if (sl.transition && (sl.transition as any).type && (sl.transition as any).type !== 'none') s.transitions.push(`${n}:${(sl.transition as any).type}`)
    const bg = (sl.background as any)?.color ?? ((sl.background as any)?.image ? 'image' : undefined)
    if (bg) s.backgrounds.push(`${n}:${String(bg).toLowerCase()}`)
    const els = [...sl.elements].sort((a, b) => (a.y - b.y) || (a.x - b.x))
    const first = els.find((e) => e.paragraphs && elText(e).trim())
    s.titles.push(first ? t(elText(first)) : '')
    s.elements.push(`${n}:` + sl.elements.map((e) => e.type).sort().join(','))
    for (const e of sl.elements) {
      texts.push(elText(e))
      if (e.type === 'shape') s.shapes.push(`${n}:${e.shape}`)
      if (e.type === 'image') s.images.push(`${n}:${e.crop && (e.crop.l || e.crop.r || e.crop.t || e.crop.b) ? 'crop' : 'img'}`)
      if ((e.type as string) === 'video') s.videos++
      if (e.type === 'table') {
        s.tables.push(`${n}:${e.rows ?? e.cells?.length}x${e.cols ?? e.cells?.[0]?.length}`)
        for (const mg of e.merges ?? []) s.merges.push(`${n}:${JSON.stringify(mg)}`)
      }
      if (e.type === 'chart' && e.chart) {
        s.charts.push(`${n}:${e.chart.kind}`)
        s.chartData.push(`${n}:${e.chart.kind}:${e.chart.labels.join('|')}:${e.chart.series.map((x) => `${x.name}=${x.values.join('|')}`).join(';')}`)
      }
      if (e.anim) s.anims.push(`${n}:${(e.anim as any).type}:${(e.anim as any).start ?? ''}`)
      if (e.group) groups.add(e.group)
      if (e.link) s.links.push(`${n}:${e.link}`)
      if (e.autofit && e.autofit !== 'none') s.autofit.push(`${n}:${e.autofit}`)
      if (e.rot) s.rotation.push(`${n}:${Math.round(e.rot)}`)
      if (e.fill && e.type === 'shape') s.fills.push(`${n}:${String(e.fill).toLowerCase()}`)
      for (const p of e.paragraphs ?? []) {
        if (p.list) s.bullets.push(`${n}:${p.list}:${p.indent ?? 0}:${t(p.runs.map((r) => r.text).join(''))}`)
        for (const r of p.runs) {
          const f = [r.bold && 'b', r.italic && 'i', r.underline && 'u', r.strike && 's', r.color && 'c' + r.color.toLowerCase(), r.size && 'sz' + r.size].filter(Boolean)
          if (f.length && r.text.trim()) s.runs.push(`${n}:${t(r.text)}:${f.join(',')}`)
          if (r.link) s.links.push(`${n}:${r.link}`)
        }
      }
    }
  })
  s.groups = groups.size
  s.text = texts.join('\n') + '\n' + snap.slides.map((x) => x.notes).join('\n')
  for (const k of ['shapes', 'links', 'runs'] as const) s[k].sort()
  return s
}

interface Feature { id: string; label: string; value: (s: DeckSummary) => unknown; impact: number }
export const FEATURES: Feature[] = [
  { id: 'text', label: 'Text content', value: (s) => s.text, impact: 5 },
  { id: 'slides', label: 'Slide count and size', value: (s) => `${s.slides} ${s.size}`, impact: 5 },
  { id: 'titles', label: 'Slide titles', value: (s) => s.titles, impact: 3 },
  { id: 'runs', label: 'Character formats (bold, colour, size)', value: (s) => s.runs, impact: 3 },
  { id: 'bullets', label: 'Bullets, numbering, levels', value: (s) => s.bullets, impact: 3 },
  { id: 'autofit', label: 'Text box autofit', value: (s) => s.autofit, impact: 2 },
  { id: 'shapes', label: 'Shapes (kinds)', value: (s) => s.shapes, impact: 3 },
  { id: 'shape_style', label: 'Shape fill and rotation', value: (s) => [...s.fills, ...s.rotation.map((r) => 'rot' + r)], impact: 2 },
  { id: 'images', label: 'Images and crop', value: (s) => s.images, impact: 4 },
  { id: 'tables', label: 'Tables', value: (s) => s.tables, impact: 4 },
  { id: 'table_merges', label: 'Merged table cells', value: (s) => s.merges, impact: 2 },
  { id: 'charts', label: 'Charts (kinds)', value: (s) => s.charts, impact: 3 },
  { id: 'chart_data', label: 'Chart data', value: (s) => s.chartData, impact: 3 },
  { id: 'notes', label: 'Speaker notes', value: (s) => s.notes, impact: 4 },
  { id: 'transitions', label: 'Transitions', value: (s) => s.transitions, impact: 2 },
  { id: 'animations', label: 'Animations', value: (s) => s.anims, impact: 2 },
  { id: 'hidden', label: 'Hidden slides', value: (s) => s.hidden, impact: 2 },
  { id: 'sections', label: 'Sections', value: (s) => s.sections, impact: 2 },
  { id: 'backgrounds', label: 'Slide background', value: (s) => s.backgrounds, impact: 2 },
  { id: 'groups', label: 'Groups', value: (s) => s.groups, impact: 1 },
  { id: 'links', label: 'Hyperlinks', value: (s) => s.links, impact: 2 },
  { id: 'video', label: 'Video', value: (s) => s.videos, impact: 2 },
]

type Exp = (s: DeckSummary) => [boolean | 'partial', unknown, unknown]
const list = (xs: string[], want: string[]): ReturnType<Exp> => {
  const f = want.filter((w) => xs.some((x) => x.includes(w)))
  return [f.length === want.length ? true : f.length ? 'partial' : false, want, f.length === want.length ? 'all found' : { missing: want.filter((w) => !f.includes(w)), got: xs.slice(0, 20) }]
}

const RICH: Record<string, Exp> = {
  slides: (s) => [s.slides === 18 && s.size === '960x540', '18 slides 960x540', `${s.slides} ${s.size}`],
  titles: (s) => list(s.titles, ['Quartalsbericht 2027', 'Aufzählung', 'Autofit', 'Formen', 'Tabelle', 'Diagramm Säulen', 'Vergleich', 'Abschnittsüberschrift', 'Video']),
  runs: (s) => list(s.runs, ['Ebene eins:b,c#dc2626', 'Feste Größe, linksbündig, 24 pt:sz24']),
  bullets: (s) => list(s.bullets, ['2:bullet:0:Ebene eins', '2:bullet:1:Ebene zwei', '2:bullet:2:Ebene drei', '2:ordered:0:Nummer eins']),
  autofit: (s) => list(s.autofit, ['3:resize', '3:shrink']),
  shapes: (s) => {
    const kinds = s.shapes.filter((x) => x.startsWith('4:')).length
    return [kinds >= 17 ? (s.shapes.filter((x) => x.startsWith('4:rect')).length > 3 ? 'partial' : true) : 'partial', '16 preset shapes + 1 line on slide 4, each kept (rect, roundRect, ellipse, triangle, arrow, star, callout, diamond, hexagon, chevron, heart, cloud, can, pentagon, donut, lightning)', s.shapes.filter((x) => x.startsWith('4:'))]
  },
  shape_style: (s) => list([...s.fills, ...s.rotation.map((r) => 'rot' + r)], ['4:#2563eb', '4:#ea580c', 'rot4:15']),
  images: (s) => list(s.images, ['5:crop', '5:img']),
  tables: (s) => list(s.tables, ['6:4x4']),
  table_merges: (s) => [s.merges.filter((x) => x.startsWith('6:')).length >= 2, '2 merges on slide 6 (rows 1-2 col 0, row 3 cols 0-2)', s.merges],
  charts: (s) => {
    const want = ['7:bar', '7:barH', '7:stacked', '8:line', '8:pie', '8:doughnut', '9:scatter', '9:area', '9:radar', '9:bubble']
    return list(s.charts, want)
  },
  chart_data: (s) => list(s.chartData, ['Q1|Q2|Q3|Q4:Umsatz=120|150|170|210;Kosten=80|90|95|110', 'A|B|C:Anteil=50|30|20']),
  notes: (s) => list(s.notes, ['10:Begrüßung, dann Zahlen erklären']),
  transitions: (s) => list(s.transitions, ['10:push', '11:fade']),
  animations: (s) => list(s.anims, ['11:fade', '11:flyIn']),
  hidden: (s) => [s.hidden.includes(12), 'slide 12 hidden', s.hidden],
  sections: (s) => [JSON.stringify(s.sections) === JSON.stringify(['Start', 'Diagramme', 'Rest']), ['Start', 'Diagramme', 'Rest'], s.sections],
  groups: (s) => [s.groups >= 1, '1 group on slide 13', s.groups],
  backgrounds: (s) => list(s.backgrounds, ['17:#faf7f2']),
  links: (s) => list(s.links, ['https://example.org/folie']),
  video: (s) => [s.videos > 0 ? true : s.images.some((x) => x.startsWith('16:')) ? 'partial' : false, 'video on slide 16', s.videos ? 'video' : s.images.some((x) => x.startsWith('16:')) ? 'poster picture only' : 'lost'],
  text_chars: (s) => list([s.text], ['ÄÖÜ äöü ß €', '😀', 'مرحبا بالعالم', 'שלום', '中文']),
}

export function expectations(name: string): Record<string, Exp> {
  if (name === 'pptx_rich.pptx' || name === 'lo_resaved_rich.pptx' || name === 'lo_from_pptx_rich.odp') return RICH
  if (name === 'pptx_4x3.pptx') return { slides: (s) => [s.slides === 2 && s.size === '720x540', '2 slides 720x540 (4:3)', `${s.slides} ${s.size}`] }
  if (name === 'public_SmartArt.pptx' || name === 'public_smartart-simple.pptx') return { smartart: (s) => [s.text.trim().length > 20 ? 'partial' : false, 'SmartArt text (flattened is fine)', t(s.text)] }
  return {}
}

// ------------------------------------------------------------------ comparison

export function sameValue(a: unknown, b: unknown) {
  if (JSON.stringify(a) === JSON.stringify(b)) return { status: 'pass' as const }
  if (typeof a === 'string' && typeof b === 'string') {
    const wa = new Set(normText(a).toLowerCase().split(/\s+/)), wb = new Set(normText(b).toLowerCase().split(/\s+/))
    const lost = [...wa].filter((w) => !wb.has(w)), added = [...wb].filter((w) => !wa.has(w))
    if (!lost.length && !added.length) return { status: 'pass' as const }
    return { status: lost.length / Math.max(1, wa.size) < 0.4 ? ('partial' as const) : ('fail' as const), lost: lost.slice(0, 12), added: added.slice(0, 12) }
  }
  if (Array.isArray(a) && Array.isArray(b)) {
    const bag = b.map(String)
    const lost: string[] = []
    for (const x of a.map(String)) {
      const i = bag.indexOf(x)
      if (i >= 0) bag.splice(i, 1)
      else lost.push(x)
    }
    if (!lost.length && !bag.length) return { status: 'pass' as const }
    return { status: lost.length === a.length && a.length ? ('fail' as const) : ('partial' as const), lost: lost.slice(0, 12), added: bag.slice(0, 12) }
  }
  return { status: 'fail' as const, lost: a, added: b }
}
const isEmpty = (v: unknown) => (Array.isArray(v) ? !v.length : !v)

export interface SlidesArtifact { name: string; format: string; source: string; exports: Record<string, string>; snapshot?: string }

export async function runSlidesFile(m: Manifest, rec: Recorder, artifacts: SlidesArtifact[]) {
  const name = m.name
  const bytes = new Uint8Array(readFileSync(m.file))
  const imp = rec.for(name, m.format, 'import', `import ${name} (${m.format})`)
  let model: SlidesModel
  try {
    model = await open(bytes, m.format)
  } catch (e) {
    imp.fail('open', String((e as Error).message ?? e), { impact: m.format === 'odp' ? 3 : 5, expected: 'file opens' })
    return
  }
  imp.ok('open', true, 'opens')
  const snap0 = model.snapshot()
  const s0 = summarize(snap0)
  writeOut(`slides/${name}/import.json`, JSON.stringify(s0, null, 1))
  const snapPath = writeOut(`slides/${name}/snapshot.json`, JSON.stringify(snap0))
  for (const [fid, ex] of Object.entries(expectations(name))) {
    try {
      const [ok, expd, act] = ex(s0)
      imp.ok(fid, ok, expd, act, { impact: FEATURES.find((f) => f.id === fid)?.impact ?? 3 })
    } catch (e) {
      imp.fail(fid, 'check crashed: ' + String(e))
    }
  }
  const art: SlidesArtifact = { name, format: m.format, source: m.file, exports: {}, snapshot: snapPath }
  const exp = rec.for(name, 'pptx', 'export', `import ${name} -> export pptx -> import`)
  let out: Uint8Array | null = null
  try {
    out = await savePptx(model)
    art.exports.pptx = writeOut(`slides/${name}/export.pptx`, out)
    exp.ok('write', out.length > 0, 'non-empty', `${out.length} bytes`)
  } catch (e) {
    exp.fail('write', String((e as Error).message ?? e), { impact: 5 })
  }
  if (out) {
    try {
      const m1 = await open(out, 'pptx')
      const s1 = summarize(m1.snapshot())
      writeOut(`slides/${name}/export.pptx.import.json`, JSON.stringify(s1, null, 1))
      for (const f of FEATURES) {
        const v0 = f.value(s0)
        if (isEmpty(v0)) continue
        const r = sameValue(v0, f.value(s1))
        exp.ok(f.id, r.status === 'pass' ? true : r.status, v0, r.status === 'pass' ? 'same' : r, { impact: f.impact })
      }
      // round trip twice
      const rt = rec.for(name, 'pptx', 'roundtrip', `import ${name} -> export pptx -> import -> export pptx -> import`)
      const out2 = await savePptx(m1)
      writeOut(`slides/${name}/roundtrip2.pptx`, out2)
      const s2 = summarize((await open(out2, 'pptx')).snapshot())
      if (m.format === 'pptx')
        for (const f of FEATURES) {
          const v0 = f.value(s0)
          if (isEmpty(v0)) continue
          const stable = sameValue(f.value(s1), f.value(s2)).status === 'pass'
          const kept = sameValue(v0, f.value(s2))
          rt.ok(f.id, stable && kept.status === 'pass' ? true : stable ? 'partial' : false, v0, stable ? (kept.status === 'pass' ? 'same' : { stableButLost: kept }) : { round1vs2: sameValue(f.value(s1), f.value(s2)) }, {
            impact: f.impact,
            note: stable ? (kept.status === 'pass' ? undefined : 'stable after round 1, but lossy') : 'changes again in round 2',
          })
        }
    } catch (e) {
      exp.fail('open', `our own pptx does not open: ${String((e as Error).message ?? e)}`, { impact: 5 })
    }
  }
  artifacts.push(art)
}

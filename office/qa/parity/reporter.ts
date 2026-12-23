/*
 * Playwright reporter: after a run, read every result file
 * (_scratch/office/qa/parity/results/*.json), join them with the catalog and
 * write PARITY.md (table, summary per area, top 30 gaps). Curated context
 * (how Google and Microsoft do it) lives in the probe notes themselves.
 */
import fs from 'node:fs'
import path from 'node:path'

import type { FullResult, Reporter } from '@playwright/test/reporter'

import { AREAS, BY_ID, CATALOG, type Feature } from './catalog.ts'

interface Result {
  id: string
  vp: string
  status: 'works' | 'clumsy' | 'broken' | 'missing' | 'n/a'
  note: string
  repro?: string
  where?: string
  shot?: string
  ms: number
}

const ROOT = path.resolve(import.meta.dirname, '../../..')
const RESULTS = path.join(ROOT, '_scratch/office/qa/parity/results')
const OUT = path.join(import.meta.dirname, 'PARITY.md')
const DESKTOP = '1440x900'

/** Repro steps and likely place for gaps whose probe did not write them (found while probing). */
const REPRO: Record<string, string> = {
  'sheets.keyboard': 'Empty sheet, C1: type 1 Tab 2 Tab 3 Enter: the cursor lands in F2. Excel and Google return to the column where the Tab run started (C2)',
  'sheets.sort': 'A1:B5 = header Name/Umsatz + 4 rows, caret in A2, Daten > Aufsteigend: the header row "Name" is sorted into the data (Excel keeps it as header)',
  'sheets.names': 'Formeln > Namen definieren on J40:J41 ("Werte"), then =SUMME(Werte)',
  'sheets.notes': 'Cell L2, Umschalt+F2, type a note, click another cell: the note is gone',
  'slides.images': 'Einfügen > Bilder, pick a PNG',
  'slides.guides': 'Select a shape, drag it slowly to the slide centre: no smart guide lines appear',
  'slides.autofit': 'Double click the title box of a new slide, paste a long text: the text runs out of the box (no shrink on overflow)',
  'ai.undo': 'AI pane: a run with two tool calls, "Alle übernehmen", then Strg+Z twice in the text: both AI paragraphs stay',
  'ai.viewLinks': 'Open a "Kann lesen" link, click the KI-Assistent button: the pane column opens empty',
  'mobile.offline': 'Open a document, switch the network off, type, reload the page: the app does not load (no service worker)',
  'docs.spell': 'Type "Rechtschreibfehlr", right click the word: the app menu hides the browser suggestions',
  'docs.links': 'Select a word, press Strg+K: nothing opens (Einfügen > Link works)',
  'docs.find': 'Click into the text, press Strg+H: nothing opens; Strg+F goes to the title-bar search; Start > Ersetzen has no case / whole word / regex options',
  'docs.font': 'Select a word, click Start > Schriftfarbe or Texthervorhebungsfarbe: nothing happens, no palette (same for Füllfarbe in Sheets)',
  'docs.pagebreak': 'Caret at the end of a paragraph, Strg+Enter: a line break (<br>) appears, page count stays (Einfügen > Seitenumbruch works)',
  'docs.toc':'Template Angebot, Referenzen > Inhaltsverzeichnis: entries are not links (Strg+click does not jump)',
}
const WHERE: Record<string, string> = {
  'sheets.keyboard': 'office/packages/sheets/src/ui/controller.ts (Enter after Tab)',
  'sheets.notes': 'office/packages/sheets/src/ui/CommentCard.tsx / Grid.tsx (note card)',
  'docs.links': 'office/app/src/commands/shortcuts.ts / office/packages/docs (Mod-k not handled)',
  'docs.find': 'office/app/src/commands/shortcuts.ts (edit.replace Mod+H) + integration/docs.tsx (askText dialog)',
  'docs.font': 'office/app/src/components/shell/ribbon/Ribbon.tsx (color item calls ctx.exec(cmd) without { value: item.color }, no palette)',
  'docs.pagebreak': 'office/packages/docs (TipTap HardBreak keeps Mod-Enter)',
  'slides.images': 'office/packages/slides (insert.image file picker) / office/app/src/integration/slides.tsx',
  'slides.guides': 'office/packages/slides/src/editor/Stage.tsx (data-guide)',
  'slides.autofit': 'office/packages/slides (text.autofit default)',
}

const esc = (s: string) => s.replace(/\|/g, '\\|').replace(/\n/g, ' ')
const pct = (a: number, b: number) => (b ? `${Math.round((100 * a) / b)} %` : '–')

function load(): Result[] {
  if (!fs.existsSync(RESULTS)) return []
  const out: Result[] = []
  for (const f of fs.readdirSync(RESULTS)) if (f.endsWith('.json')) out.push(...(JSON.parse(fs.readFileSync(path.join(RESULTS, f), 'utf8')) as Result[]))
  return out
}

export function writeReport(results: Result[], runInfo = '') {
  // one result per id+viewport (the last one wins)
  const key = (r: Result) => `${r.id}@${r.vp}`
  const map = new Map<string, Result>()
  for (const r of results) map.set(key(r), r)
  const desk = (id: string) => map.get(`${id}@${DESKTOP}`) ?? [...map.values()].find((r) => r.id === id && BY_ID.get(id)?.area === 'Mobile and offline')

  const lines: string[] = []
  const counts: Record<string, number> = { works: 0, clumsy: 0, broken: 0, missing: 0, 'n/a': 0, 'not checked': 0 }
  for (const c of CATALOG) counts[desk(c.id)?.status ?? 'not checked']++

  lines.push('# Chuk Office: feature parity (probe results)', '')
  lines.push(`Generated by \`npm test\` in \`office/qa/parity\` (Playwright, headless system Chrome, real office server). ${runInfo}`)
  lines.push('Research list: `docs/notes/proposed/2026-12-23-office-feature-research.md` (all P0 and P1 rows of sections 1 to 8, plus two app rows of section 10).')
  lines.push('Status: **works**; **clumsy** = works but worse than Google Docs / Microsoft 365 (reason in the note); **broken** = the control exists but fails (repro in the note / gap list); **missing** = no way to do it in the UI; **n/a** = not testable in a browser.')
  lines.push('AI probes use the scripted test model of the e2e build: they check the pipeline (pane, tool calls, review, undo), not answer quality.')
  lines.push('Every probe acts like a user (ribbon by `data-cmd`, shortcuts, right click, typing, two browser contexts for collaboration) and reads the result from the page (DOM, status bar, the read-only AI view of the canvas grid). Probe code: `office/qa/parity/probes/*.spec.ts`, feature list: `office/qa/parity/catalog.ts`.')
  lines.push('Run: `cd office/qa/parity && npm test` (builds office/app in e2e mode, starts a server and a preview on random ports, 3 workers, at most 4 browser contexts at once). `PARITY_NO_BUILD=1` skips the build; `npx playwright test probes/docs.spec.ts` runs one area (the table then shows the other rows as "not checked" unless `PARITY_KEEP_RESULTS=1`).')
  lines.push('Timing note: the runs were made while the machine had a load average of 60 to 120; times in the notes (Argon2 check, 100k import) are much slower than on a normal machine.', '')
  lines.push(`Totals (${CATALOG.length} features, desktop 1440x900): ${Object.entries(counts).filter(([, n]) => n).map(([k, n]) => `${k} ${n}`).join(', ')}.`, '')

  // summary per area
  lines.push('## Summary per area', '')
  lines.push('| Area | P0 | P0 works | P0 works incl. clumsy | P1 | P1 works | P1 works incl. clumsy | broken | missing |')
  lines.push('|---|---|---|---|---|---|---|---|---|')
  const tot = { p0: 0, p0w: 0, p0c: 0, p1: 0, p1w: 0, p1c: 0, b: 0, m: 0 }
  for (const area of AREAS) {
    const fs_ = CATALOG.filter((c) => c.area === area)
    const testable = (c: Feature) => desk(c.id)?.status !== 'n/a'
    const p0 = fs_.filter((c) => c.prio === 'P0' && testable(c))
    const p1 = fs_.filter((c) => c.prio === 'P1' && testable(c))
    const w = (l: Feature[]) => l.filter((c) => desk(c.id)?.status === 'works').length
    const wc = (l: Feature[]) => l.filter((c) => ['works', 'clumsy'].includes(desk(c.id)?.status ?? '')).length
    const b = fs_.filter((c) => desk(c.id)?.status === 'broken').length
    const m = fs_.filter((c) => desk(c.id)?.status === 'missing').length
    tot.p0 += p0.length
    tot.p0w += w(p0)
    tot.p0c += wc(p0)
    tot.p1 += p1.length
    tot.p1w += w(p1)
    tot.p1c += wc(p1)
    tot.b += b
    tot.m += m
    lines.push(`| ${area} | ${p0.length} | ${w(p0)} (${pct(w(p0), p0.length)}) | ${wc(p0)} (${pct(wc(p0), p0.length)}) | ${p1.length} | ${w(p1)} (${pct(w(p1), p1.length)}) | ${wc(p1)} (${pct(wc(p1), p1.length)}) | ${b} | ${m} |`)
  }
  lines.push(`| **All** | ${tot.p0} | ${tot.p0w} (${pct(tot.p0w, tot.p0)}) | ${tot.p0c} (${pct(tot.p0c, tot.p0)}) | ${tot.p1} | ${tot.p1w} (${pct(tot.p1w, tot.p1)}) | ${tot.p1c} (${pct(tot.p1c, tot.p1)}) | ${tot.b} | ${tot.m} |`, '')
  lines.push('Rows marked n/a are left out of the percentages.', '')

  // gaps
  const W = { broken: 45, missing: 30, clumsy: 12 } as Record<string, number>
  const gaps = [...map.values()]
    .filter((r) => W[r.status] !== undefined)
    .map((r) => {
      const c = BY_ID.get(r.id)
      // a probe that crashed or timed out says little about the product: rank it last
      const probeError = /^probe step failed/.test(r.note) ? 120 : 0
      const score = (c?.prio === 'P0' ? 100 : 50) + W[r.status] + (c?.weight ?? 2) * 8 - (r.vp === DESKTOP ? 0 : 5) - probeError
      return { r: { ...r, repro: r.repro ?? REPRO[r.id], where: r.where ?? WHERE[r.id] }, c, score }
    })
    .sort((a, b) => b.score - a.score)
  const seen = new Set<string>()
  const top = gaps.filter((g) => (seen.has(g.r.id) ? false : (seen.add(g.r.id), true))).slice(0, 30)
  lines.push('## Top 30 gaps and bugs (ranked)', '')
  lines.push('Ranking: priority (P0 before P1), then broken before missing before clumsy, then how much a Google / Microsoft user misses it (catalog weight).', '')
  top.forEach((g, i) => {
    const r = g.r
    lines.push(`${i + 1}. **${g.c?.name ?? r.id}** (\`${r.id}\`, ${g.c?.prio ?? '?'}, ${r.status}${r.vp === DESKTOP ? '' : `, ${r.vp}`}). ${r.note}`)
    lines.push(`   - Repro: ${r.repro ?? 'see the probe of this id; the note says what was tried'}`)
    lines.push(`   - Likely at fault: ${r.where ? `\`${r.where}\`` : 'see note'}`)
    if (r.shot) lines.push(`   - Screenshot: ${r.shot}`)
  })
  lines.push('')

  // table
  lines.push('## Feature table (desktop 1440x900)', '')
  for (const area of AREAS) {
    lines.push(`### ${area}`, '')
    lines.push('| Feature | Priority | Status | Note | Screenshot |')
    lines.push('|---|---|---|---|---|')
    for (const c of CATALOG.filter((x) => x.area === area)) {
      const r = desk(c.id)
      lines.push(`| ${esc(c.name)} (\`${c.id}\`, §${c.sec}) | ${c.prio} | ${r?.status ?? 'not checked'} | ${esc(r?.note ?? '')} | ${r?.shot ?? ''} |`)
    }
    lines.push('')
  }

  // replays
  const replays = [...map.values()].filter((r) => r.vp !== DESKTOP && BY_ID.get(r.id)?.area !== 'Mobile and offline').sort((a, b) => a.id.localeCompare(b.id) || a.vp.localeCompare(b.vp))
  const mob = [...map.values()].filter((r) => r.vp !== DESKTOP && BY_ID.get(r.id)?.area === 'Mobile and offline')
  lines.push('## Key probes at phone (390x844) and tablet (1024x768) size, touch', '')
  lines.push('| Feature | Viewport | Priority | Status | Note | Screenshot |')
  lines.push('|---|---|---|---|---|---|')
  for (const r of [...mob, ...replays]) {
    const c = BY_ID.get(r.id)
    lines.push(`| ${esc(c?.name ?? r.id)} (\`${r.id}\`) | ${r.vp} | ${c?.prio ?? ''} | ${r.status} | ${esc(r.note)} | ${r.shot ?? ''} |`)
  }
  lines.push('')
  const unknown = [...new Set(results.map((r) => r.id).filter((id) => !BY_ID.has(id)))]
  if (unknown.length) lines.push(`Probe ids without a catalog row: ${unknown.join(', ')}`, '')
  fs.writeFileSync(OUT, lines.join('\n'))
  return OUT
}

export default class ParityReporter implements Reporter {
  private start = Date.now()
  onEnd(result: FullResult) {
    const min = ((Date.now() - this.start) / 60000).toFixed(1)
    const out = writeReport(load(), `Run of ${new Date().toISOString().slice(0, 16).replace('T', ' ')} UTC, ${min} min, Playwright status "${result.status}".`)
    console.log(`\n[parity] wrote ${out}`)
  }
}

/**
 * CalcEngine mirrors the Yjs workbook into an IronCalc model (WASM) and
 * reads computed values from it. The Yjs document is the truth; IronCalc
 * only calculates and formats.
 *
 * - Cell edits are applied one by one, then IronCalc evaluates once per
 *   Yjs transaction.
 * - Row/column structure, sheet names and named ranges rebuild the model,
 *   because every A1 reference after the change point moves.
 * - The model runs with German locale and language (SUMME, 1.234,56 €).
 *   Stored formulas are English; formula.ts translates.
 */
import type * as Y from 'yjs';
import { Model } from '@ironcalc/wasm';
import { decodeRefs, findRefs, refToA1, translate, type Lang } from '../model/formula';
import { cellKey, splitKey, type Workbook } from '../model/workbook';
import type { CellValue, IdRange } from '../model/types';
import { computePivot, type PivotSource } from '../model/pivot';

export const LOCALE = 'de';
export const TIMEZONE = 'Europe/Berlin';
const SCI = '0.00000000000000E+00';

export const CELL_NUMBER = 1;
export const CELL_TEXT = 2;
export const CELL_BOOL = 4;
export const CELL_ERROR = 16;

export type RawValue = number | string | boolean | null;

/** Hidden helper sheet at the end of every IronCalc model: spill-size probes and expression evaluation. */
export const PROBE_SHEET = '__probe';

/**
 * Functions that can return an array. A formula that uses one is probed for
 * its result size after every calculation; other formulas become spill
 * candidates when IronCalc shows #SPILL! for them (array operations like
 * =A1:A3*2, IF over ranges).
 */
const DYNAMIC_RE = /\b(FILTER|SORT|SORTBY|UNIQUE|SEQUENCE|RANDARRAY|TRANSPOSE|XLOOKUP|MMULT|MINVERSE|MUNIT|TEXTSPLIT|VSTACK|HSTACK|TOCOL|TOROW|TAKE|DROP|CHOOSECOLS|CHOOSEROWS|EXPAND|WRAPROWS|WRAPCOLS|FREQUENCY|MAKEARRAY|MAP|SCAN|BYROW|BYCOL|LINEST|LOGEST|TREND|GROWTH|MODE\.MULT|REGEXEXTRACT|TRIMRANGE)\s*\(/i;
/** Largest spill area (cells). */
const MAX_SPILL = 200_000;

/** A spilled array formula in the model: anchor key, position, size. */
export interface SpillInfo { key: string; row: number; col: number; h: number; w: number }

/** A cell that is shown but not stored: spill child or pivot output. */
export interface VirtualCell { t: number; v: RawValue; fmt?: string; hint?: string }
/** [sid, row, col, t, v, fmt, hint]; t = -1 removes the cell. */
export type VirtualChange = [sid: string, row: number, col: number, t: number, v: RawValue, fmt?: string, hint?: string];

/** Number formats IronCalc picks from typed input, in German style. */
export function normalizeAutoFormat(fmt: string): string {
  if (!fmt || fmt === 'general') return 'general';
  let f = fmt;
  // "5 €" → IronCalc picks "#,##0€"; Germans write a space before € and %.
  f = f.replace(/^(#,##0(?:\.0+)?)€$/, '$1 "€"');
  f = f.replace(/^€(#,##0(?:\.0+)?)$/, '$1 "€"');
  f = f.replace(/^(#,##0(?:\.0+)?)%$/, (_m, a: string) => a.replace('#,##', '') + ' %');
  if (/^d{1,2}\.m{1,2}\.y{2,4}$/.test(f)) f = 'dd.mm.yyyy';
  return f;
}

export function numberToInput(n: number): string {
  return String(n).replace('.', ',');
}

function parseSci(s: string): number | null {
  const m = /^(-?\d+)[.,](\d+)E([+-])(\d+)$/.exec(s.trim());
  if (!m) return null;
  if (m[4].length > 3) return null;
  return Number(`${m[1]}.${m[2]}e${m[3]}${m[4]}`);
}

export interface ParsedInput {
  /** undefined = clear the cell */
  value?: CellValue;
  numFmt?: string;
  /** English formula text (with A1 refs) when the input is a formula */
  formula?: string;
}

class Scratch {
  private model: Model;
  private uses = 0;
  constructor(private lang: Lang) { this.model = this.make(); }
  private make() {
    return this.lang === 'de' ? new Model('scratch', 'de', TIMEZONE, 'de') : new Model('scratch', 'en', TIMEZONE, 'en');
  }
  /** Number format IronCalc gives a formula's result (DATE → date, PMT → currency). */
  formulaFormat(formula: string): string | undefined {
    if (++this.uses > 400) { this.model.free(); this.model = this.make(); this.uses = 0; }
    try { this.model.setUserInput(0, 1, 1, formula); } catch { return undefined; }
    const f = normalizeAutoFormat(this.model.getCellStyle(0, 1, 1).style.num_fmt);
    this.model.rangeClearAll(0, 1, 1, 1, 1);
    return f === 'general' ? undefined : f;
  }

  parse(text: string): ParsedInput {
    if (++this.uses > 400) { this.model.free(); this.model = this.make(); this.uses = 0; }
    const m = this.model;
    m.setUserInput(0, 1, 1, text);
    const type = m.getCellType(0, 1, 1);
    const fmt = normalizeAutoFormat(m.getCellStyle(0, 1, 1).style.num_fmt);
    let out: ParsedInput;
    if (type === CELL_NUMBER) {
      const area = { sheet: 0, row: 1, column: 1, width: 1, height: 1 };
      m.updateRangeStyle(area, 'num_fmt', SCI);
      let v = parseSci(m.getFormattedCellValue(0, 1, 1));
      if (v === null) v = Number(m.getCellContent(0, 1, 1).replace(/\./g, '').replace(',', '.'));
      out = { value: v, numFmt: fmt !== 'general' ? fmt : undefined };
    } else if (type === CELL_BOOL) {
      const f = m.getFormattedCellValue(0, 1, 1).toUpperCase();
      out = { value: f === 'WAHR' || f === 'TRUE' };
    } else if (type === CELL_ERROR) {
      out = { value: { e: translate(text.trim().toUpperCase(), this.lang, 'en') } };
    } else {
      out = { value: text };
    }
    m.rangeClearAll(0, 1, 1, 1, 1);
    return out;
  }
}

/**
 * calc: formulas evaluated here (tests, Node, no Worker).
 * calc-sci: like calc, but formula cells keep a scientific format so their
 *   full-precision results can be read (used inside the worker).
 * display: no formulas; formula cells hold the results the worker sends.
 *   The UI thread then never waits for a recalculation.
 */
export type EngineMode = 'calc' | 'calc-sci' | 'display';

/** A formula result: IronCalc cell type and value (errors in English). */
export interface FormulaResult { t: number; v: RawValue }
export type ResultChange = [sid: string, key: string, t: number, v: RawValue];

export class CalcEngine {
  model!: Model;
  readonly mode: EngineMode;
  /** Increases after every recalculation; caches key on it. */
  version = 0;
  rebuilds = 0;
  private sheetIdx = new Map<string, number>();
  protected rawCache = new Map<string, RawValue>();
  private scratch: Record<Lang, Scratch | undefined> = { de: undefined, en: undefined };
  private listeners = new Set<() => void>();
  lastEvalMs = 0;

  /** Formula results by sheet and cell key (display: from the worker; calc-sci: last sent). */
  protected results = new Map<string, Map<string, FormulaResult>>();

  /** Spilled array formulas currently in the model, per sheet. */
  protected spills = new Map<string, SpillInfo[]>();
  /** Spill candidates: sheet id → anchor cell keys. */
  private candidates = new Map<string, Set<string>>();
  /** Probe row (1-based) per candidate "sid|key" and the probe text written there. */
  private probes = new Map<string, { row: number; text: string }>();
  private probeRows = 0;
  /** Virtual cells (spill children, pivot output) by sheet and "row:col". */
  protected virtual = new Map<string, Map<string, VirtualCell>>();
  /** Pivot output last written into the model (calc modes). */
  private pivotOut = new Map<string, Map<string, VirtualCell>>();
  /** Pivot areas at current positions, per sheet (for blocking and drawing). */
  pivotAreas = new Map<string, { id: string; r0: number; c0: number; r1: number; c1: number; blocked: boolean }[]>();
  /** calc-sci: virtual cells last sent to the UI thread. */
  private sentVirtual = new Map<string, Map<string, VirtualCell>>();

  constructor(readonly wb: Workbook, opts: { mode?: EngineMode } = {}) {
    this.mode = opts.mode ?? 'calc';
    this.rebuild();
    wb.doc.on('afterTransaction', this.onTxn);
  }

  /** Resolves when all changes so far are calculated (worker mode waits for it). */
  idle(): Promise<void> { return Promise.resolve(); }

  private isFormula(v: CellValue | undefined): v is { f: string } {
    return typeof v === 'object' && v !== null && 'f' in v;
  }

  /** Format IronCalc gets: the stored one, or SCI for formula cells in calc-sci mode. */
  private formatFor(v: CellValue | undefined, nf: string | undefined): string | null {
    if (this.mode === 'calc-sci' && this.isFormula(v)) return SCI;
    if (nf || typeof v === 'object' || (typeof v === 'number' && /e/i.test(String(v)))) return nf ?? 'general';
    return null;
  }

  private resultInput(r: FormulaResult | undefined): string {
    if (!r || r.v === null || r.v === '') return '';
    if (r.t === CELL_NUMBER && typeof r.v === 'number') return numberToInput(r.v);
    if (r.t === CELL_BOOL) return r.v ? 'TRUE' : 'FALSE';
    if (r.t === CELL_ERROR) return translate(String(r.v), 'en', 'de');
    return "'" + String(r.v);
  }

  /** Text for IronCalc for a stored cell, by key (display mode uses results). */
  private inputForKey(sid: string, key: string, v: CellValue): string {
    if (this.mode === 'display' && this.isFormula(v)) return this.resultInput(this.results.get(sid)?.get(key));
    return this.inputFor(sid, v);
  }

  destroy(): void {
    this.wb.doc.off('afterTransaction', this.onTxn);
    this.model?.free();
  }

  onChange(fn: () => void): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  protected emit() {
    this.version++;
    this.rawCache.clear();
    for (const l of this.listeners) l();
  }

  sheetIndex(sid: string): number {
    return this.sheetIdx.get(sid) ?? -1;
  }

  /** Text IronCalc gets for a stored cell (German notation). */
  inputFor(sid: string, v: CellValue): string {
    if (typeof v === 'number') return numberToInput(v);
    if (typeof v === 'boolean') return v ? 'TRUE' : 'FALSE';
    if (typeof v === 'string') return v === '' ? '' : "'" + v;
    if ('f' in v) return translate(decodeRefs(v.f, this.wb.idContext(sid)), 'en', 'de', true);
    return translate(v.e, 'en', 'de');
  }

  /** Builds a fresh IronCalc model from the Yjs document. */
  rebuild(): void {
    const t0 = performance.now();
    this.model?.free();
    const m = new Model('Arbeitsmappe', LOCALE, TIMEZONE, 'de');
    this.model = m;
    this.rebuilds++;
    const wb = this.wb;
    const sids = wb.sheetIds();
    this.sheetIdx.clear();
    sids.forEach((sid, i) => {
      if (i > 0) m.newSheet();
      this.sheetIdx.set(sid, i);
      try { m.renameSheet(i, wb.sheetName(sid)); } catch { /* duplicate name after a concurrent rename */ }
    });
    m.newSheet();
    this.probeIdx = sids.length || 1;
    try { m.renameSheet(this.probeIdx, PROBE_SHEET); m.hideSheet(this.probeIdx); } catch { /* name taken: probes still work */ }
    if (this.mode !== 'display') this.spills.clear();
    this.probes.clear();
    this.probeRows = 0;
    this.pivotOut.clear();
    m.pauseEvaluation();
    for (const [name, def] of wb.names) {
      try {
        const sid0 = sids[0] ?? 's1';
        const text = translate(decodeRefs(def.ref, wb.idContext(sid0)), 'en', 'de', true).replace(/^=/, '');
        m.newDefinedName(name, null, text);
      } catch { /* invalid name: formulas show #NAME? */ }
    }
    for (const sid of sids) {
      const si = this.sheetIdx.get(sid)!;
      const o = wb.order(sid);
      const fmt = wb.fmt(sid);
      for (const [key, v] of wb.cells(sid)) {
        const [r, c] = splitKey(key);
        const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
        if (ri === undefined || ci === undefined) continue;
        const text = this.inputForKey(sid, key, v);
        try { m.setUserInput(si, ri + 1, ci + 1, text); } catch { /* bad input */ }
        const sidStyle = fmt.get(key);
        const nf = sidStyle ? wb.styles.get(sidStyle)?.numFmt : undefined;
        // IronCalc picks formats from input (formulas, 1e21); the stored style decides.
        const f = this.formatFor(v, nf);
        if (f) m.updateRangeStyle({ sheet: si, row: ri + 1, column: ci + 1, width: 1, height: 1 }, 'num_fmt', f);
      }
      // Formats of empty cells (spill children and pivot output take them).
      for (const [key, stId] of fmt) {
        if (wb.cells(sid).has(key)) continue;
        const nf = wb.styles.get(stId)?.numFmt;
        if (!nf) continue;
        const [r, c] = splitKey(key);
        const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
        if (ri === undefined || ci === undefined) continue;
        m.updateRangeStyle({ sheet: si, row: ri + 1, column: ci + 1, width: 1, height: 1 }, 'num_fmt', nf);
      }
    }
    if (this.mode === 'display') this.reapplyVirtual();
    m.resumeEvaluation();
    m.evaluate();
    if (this.mode !== 'display') {
      this.scanCandidates(null);
      this.afterEvaluate();
    }
    this.lastEvalMs = performance.now() - t0;
    this.emit();
  }

  private probeIdx = 1;

  // ---- dynamic arrays (spill) ----------------------------------------------
  /** Finds spill candidates among formula cells (null = all). */
  private scanCandidates(only: [string, Set<string>][] | null): void {
    const wb = this.wb;
    const list: [string, Iterable<string>][] = only ?? wb.sheetIds().map((sid) => [sid, wb.cells(sid).keys()] as [string, Iterable<string>]);
    for (const [sid, keys] of list) {
      const si = this.sheetIdx.get(sid);
      if (si === undefined) continue;
      const cells = wb.cells(sid);
      const o = wb.order(sid);
      let set = this.candidates.get(sid);
      for (const key of keys) {
        const v = cells.get(key);
        if (!this.isFormula(v)) { if (set?.delete(key)) this.dropProbe(sid, key); continue; }
        let yes = DYNAMIC_RE.test(v.f);
        if (!yes) {
          const [r, c] = splitKey(key);
          const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
          if (ri === undefined || ci === undefined) continue;
          if (this.model.getCellType(si, ri + 1, ci + 1) === CELL_ERROR && this.model.getFormattedCellValue(si, ri + 1, ci + 1) === '#ÜBERLAUF!') yes = true;
        }
        if (yes) {
          if (!set) { set = new Set(); this.candidates.set(sid, set); }
          set.add(key);
        }
      }
    }
  }

  private dropProbe(sid: string, key: string) {
    const p = this.probes.get(sid + '|' + key);
    if (!p) return;
    try { this.model.rangeClearContents(this.probeIdx, p.row, 1, p.row, 1); } catch { /* ignore */ }
    this.probes.delete(sid + '|' + key);
  }

  /** English formula with every reference qualified by its sheet (for the probe sheet). */
  qualified(sid: string, enc: string): string {
    const en = decodeRefs(enc, this.wb.idContext(sid));
    const refs = findRefs(en, 'en');
    let out = '', pos = 0;
    const name = this.wb.sheetName(sid);
    for (const r of refs) {
      out += en.slice(pos, r.start) + refToA1({ ...r, sheet: r.sheet ?? name });
      pos = r.end;
    }
    return out + en.slice(pos);
  }

  /** Writes size probes for candidates that have none (or whose formula changed). True when something was written. */
  private writeProbes(): boolean {
    let wrote = false;
    for (const [sid, set] of this.candidates) {
      if (!this.sheetIdx.has(sid)) continue;
      const cells = this.wb.cells(sid);
      for (const key of [...set]) {
        const v = cells.get(key);
        if (!this.isFormula(v)) { set.delete(key); this.dropProbe(sid, key); continue; }
        const body = translate(this.qualified(sid, v.f), 'en', 'de', true).replace(/^=/, '');
        const text = `=ZEILEN(${body})&"|"&SPALTEN(${body})`;
        const id = sid + '|' + key;
        const p = this.probes.get(id);
        if (p && p.text === text) continue;
        const row = p?.row ?? ++this.probeRows;
        try { this.model.setUserInput(this.probeIdx, row, 1, text); } catch { /* bad formula: no spill */ }
        this.probes.set(id, { row, text });
        wrote = true;
      }
    }
    return wrote;
  }

  private spillText(sid: string, key: string): string | null {
    const v = this.wb.cells(sid).get(key);
    return this.isFormula(v) ? translate(decodeRefs(v.f, this.wb.idContext(sid)), 'en', 'de', true) : null;
  }

  /** Removes an array formula from the model (whole area), keeping the anchor's formula as a normal one. */
  private clearSpill(sid: string, sp: SpillInfo, restore = true): void {
    const si = this.sheetIdx.get(sid);
    if (si === undefined) return;
    try { this.model.rangeClearContents(si, sp.row + 1, sp.col + 1, sp.row + sp.h, sp.col + sp.w); } catch { /* ignore */ }
    const list = this.spills.get(sid);
    if (list) this.spills.set(sid, list.filter((x) => x !== sp));
    if (!restore) return;
    const text = this.spillText(sid, sp.key);
    if (text) try { this.model.setUserInput(si, sp.row + 1, sp.col + 1, text); } catch { /* ignore */ }
  }

  /** Spills that cover one of the given cell positions. */
  private spillsAt(sid: string, pos: { row: number; col: number }[]): SpillInfo[] {
    const list = this.spills.get(sid);
    if (!list?.length) return [];
    return list.filter((sp) => pos.some((p) => p.row >= sp.row && p.row < sp.row + sp.h && p.col >= sp.col && p.col < sp.col + sp.w));
  }

  /** Places, resizes or removes spills from the probe results. True when the model changed. */
  private updateSpills(): boolean {
    let changed = this.writeProbes();
    if (changed) return true; // evaluate first, then read the probes
    for (const [sid, set] of this.candidates) {
      const si = this.sheetIdx.get(sid);
      if (si === undefined) continue;
      const o = this.wb.order(sid);
      const cells = this.wb.cells(sid);
      for (const key of set) {
        const p = this.probes.get(sid + '|' + key);
        const [r, c] = splitKey(key);
        const row = o.rowIdx.get(r), col = o.colIdx.get(c);
        if (!p || row === undefined || col === undefined) continue;
        const m = /^(\d+)\|(\d+)$/.exec(this.model.getFormattedCellValue(this.probeIdx, p.row, 1));
        let h = m ? +m[1] : 1, w = m ? +m[2] : 1;
        let blocked = false;
        if (h * w > 1) {
          if (h * w > MAX_SPILL || row + h > o.rowIds.length || col + w > o.colIds.length) blocked = true;
          for (let i = 0; i < h && !blocked; i++) for (let j = 0; j < w && !blocked; j++) {
            if (!i && !j) continue;
            if (cells.has(cellKey(o.rowIds[row + i], o.colIds[col + j]))) blocked = true;
          }
          if (!blocked) {
            const others = (this.spills.get(sid) ?? []).filter((x) => x.key !== key);
            if (others.some((x) => x.row < row + h && x.row + x.h > row && x.col < col + w && x.col + x.w > col)) blocked = true;
            if ((this.pivotAreas.get(sid) ?? []).some((x) => x.r0 < row + h && x.r1 >= row && x.c0 < col + w && x.c1 >= col)) blocked = true;
          }
        }
        if (blocked || h * w <= 1) { h = 1; w = 1; }
        const cur = (this.spills.get(sid) ?? []).find((x) => x.key === key);
        if (cur && cur.h === h && cur.w === w && cur.row === row && cur.col === col) continue;
        if (!cur && h * w <= 1) continue;
        if (cur) this.clearSpill(sid, cur, h * w <= 1);
        if (h * w > 1) {
          const text = this.spillText(sid, key);
          if (!text) continue;
          try {
            this.model.setUserArrayFormula(si, row + 1, col + 1, w, h, text);
            const sp = { key, row, col, h, w };
            this.spills.set(sid, [...(this.spills.get(sid) ?? []), sp]);
            if (this.mode === 'calc-sci') this.model.updateRangeStyle({ sheet: si, row: row + 1, column: col + 1, width: w, height: h }, 'num_fmt', SCI);
          } catch {
            const t2 = this.spillText(sid, key);
            if (t2) try { this.model.setUserInput(si, row + 1, col + 1, t2); } catch { /* ignore */ }
          }
        }
        changed = true;
      }
    }
    return changed;
  }

  // ---- pivot tables ----------------------------------------------------------
  /** Computes every pivot table and writes its output into the model. True when the model changed. */
  private updatePivots(): boolean {
    let changed = false;
    const seen = new Set<string>();
    for (const sid of this.wb.sheetIds()) {
      const pivots = this.wb.pivots(sid);
      const si = this.sheetIdx.get(sid);
      if (si === undefined) continue;
      const next = new Map<string, VirtualCell>();
      const areas: { id: string; r0: number; c0: number; r1: number; c1: number; blocked: boolean }[] = [];
      if (pivots.size) {
        const o = this.wb.order(sid);
        const cells = this.wb.cells(sid);
        for (const spec of pivots.values()) {
          const ar = o.rowIdx.get(spec.anchor.row), ac = o.colIdx.get(spec.anchor.col);
          if (ar === undefined || ac === undefined) continue;
          const src = this.pivotSource(spec.source.sheet, spec.source.range);
          if (!src) { next.set(ar + ':' + ac, { t: CELL_ERROR, v: '#REF!', hint: 'h' }); continue; }
          const out = computePivot(spec, src);
          const area = { id: spec.id, r0: ar, c0: ac, r1: ar + out.h - 1, c1: ac + out.w - 1, blocked: false };
          if (area.r1 >= o.rowIds.length || area.c1 >= o.colIds.length) area.blocked = true;
          for (const x of out.cells) {
            if (area.blocked) break;
            const k = cellKey(o.rowIds[ar + x.r] ?? '', o.colIds[ac + x.c] ?? '');
            if (cells.has(k) || areas.some((a) => ar + x.r >= a.r0 && ar + x.r <= a.r1 && ac + x.c >= a.c0 && ac + x.c <= a.c1)) area.blocked = true;
          }
          areas.push(area);
          if (area.blocked) { if (!cells.has(cellKey(o.rowIds[ar], o.colIds[ac]))) next.set(ar + ':' + ac, { t: CELL_ERROR, v: '#SPILL!', hint: 'h' }); continue; }
          for (const x of out.cells) {
            const isNum = typeof x.v === 'number';
            next.set((ar + x.r) + ':' + (ac + x.c), { t: isNum ? CELL_NUMBER : CELL_TEXT, v: x.v === null ? '' : x.v, fmt: isNum && (x.hint === 'v' || x.hint === 't') ? spec.numFmt : undefined, hint: x.hint });
          }
        }
      }
      this.pivotAreas.set(sid, areas);
      const prev = this.pivotOut.get(sid) ?? new Map<string, VirtualCell>();
      if (!prev.size && !next.size) continue;
      seen.add(sid);
      for (const [k, cell] of next) {
        const old = prev.get(k);
        if (old && old.t === cell.t && old.v === cell.v && old.fmt === cell.fmt) continue;
        const [r, c] = k.split(':').map(Number);
        this.writeValue(si, r, c, cell);
        changed = true;
      }
      for (const k of prev.keys()) {
        if (next.has(k)) continue;
        const [r, c] = k.split(':').map(Number);
        const o = this.wb.order(sid);
        if (!this.wb.cells(sid).has(cellKey(o.rowIds[r] ?? '', o.colIds[c] ?? ''))) {
          try { this.model.rangeClearContents(si, r + 1, c + 1, r + 1, c + 1); } catch { /* inside a spill */ }
        }
        changed = true;
      }
      this.pivotOut.set(sid, next);
    }
    return changed;
  }

  private pivotSource(sid: string, range: IdRange): PivotSource | null {
    if (!this.sheetIdx.has(sid)) return null;
    const p = this.wb.fromIdRange(sid, range);
    if (!p) return null;
    const o = this.wb.order(sid);
    const headers = new Map<string, string>();
    for (let c = p.c0; c <= p.c1; c++) headers.set(o.colIds[c], this.formatted(sid, p.r0, c));
    const records: PivotSource['records'] = [];
    for (let r = p.r0 + 1; r <= p.r1; r++) {
      const shown = new Map<string, string>(), raw = new Map<string, unknown>();
      let any = false;
      for (let c = p.c0; c <= p.c1; c++) {
        const id = o.colIds[c];
        const v = this.raw(sid, r, c);
        if (v !== null && v !== '') any = true;
        raw.set(id, v);
        shown.set(id, this.formatted(sid, r, c));
      }
      if (any) records.push({ shown, raw });
    }
    return { headers, records };
  }

  /** Writes a computed value into the model (and its number format). */
  private writeValue(si: number, r: number, c: number, cell: VirtualCell) {
    const text = this.resultInput({ t: cell.t, v: cell.v });
    try {
      if (text === '') this.model.rangeClearContents(si, r + 1, c + 1, r + 1, c + 1);
      else this.model.setUserInput(si, r + 1, c + 1, text);
      if (cell.fmt || this.mode === 'calc-sci') this.model.updateRangeStyle({ sheet: si, row: r + 1, column: c + 1, width: 1, height: 1 }, 'num_fmt', this.mode === 'calc-sci' && cell.t === CELL_NUMBER ? SCI : cell.fmt ?? 'general');
    } catch { /* part of an array */ }
  }

  /** Spills and pivots after an evaluation (calc modes); evaluates again while they change. */
  private afterEvaluate(): void {
    // Nothing to do for workbooks without array formulas and pivots (the common case).
    const anyPivot = this.wb.sheetIds().some((sid) => this.wb.pivots(sid).size > 0) || [...this.pivotOut.values()].some((m) => m.size > 0);
    const anySpill = [...this.candidates.values()].some((c) => c.size > 0) || [...this.spills.values()].some((l) => l.length > 0);
    if (!anyPivot && !anySpill) {
      if (this.virtual.size) this.virtual.clear();
      if (this.pivotAreas.size) this.pivotAreas.clear();
      return;
    }
    for (let pass = 0; pass < 4; pass++) {
      this.rawCache.clear();
      const a = this.updateSpills();
      this.rawCache.clear();
      const b = this.updatePivots();
      if (!a && !b) break;
      this.model.evaluate();
    }
    this.rawCache.clear();
    this.collectVirtualMap();
  }

  /** Builds the virtual map (positions; values only in calc-sci, the worker sends them). */
  private collectVirtualMap(): void {
    this.virtual.clear();
    for (const sid of this.wb.sheetIds()) {
      const si = this.sheetIdx.get(sid);
      if (si === undefined) continue;
      const map = new Map<string, VirtualCell>();
      for (const sp of this.spills.get(sid) ?? []) {
        for (let i = 0; i < sp.h; i++) for (let j = 0; j < sp.w; j++) {
          if (!i && !j) continue;
          map.set((sp.row + i) + ':' + (sp.col + j), this.mode === 'calc-sci' ? this.readModel(si, sp.row + i, sp.col + j) : { t: 0, v: null });
        }
      }
      for (const [k, v] of this.pivotOut.get(sid) ?? []) if (!map.has(k)) map.set(k, v);
      if (map.size) this.virtual.set(sid, map);
    }
  }

  /** Type and value of a model cell (calc-sci: numbers in SCI format). */
  private readModel(si: number, row: number, col: number): VirtualCell {
    const m = this.model;
    const shown = m.getFormattedCellValue(si, row + 1, col + 1);
    const sci = parseSci(shown);
    const t = sci !== null ? CELL_NUMBER : m.getCellType(si, row + 1, col + 1);
    let v: RawValue;
    if (t === CELL_NUMBER) v = sci ?? Number(shown.replace(/\./g, '').replace(',', '.'));
    else if (t === CELL_BOOL) v = shown === 'WAHR';
    else if (t === CELL_ERROR) v = translate(shown, 'de', 'en');
    else v = shown;
    return { t, v };
  }

  /** calc-sci: virtual cells that changed since the last call, and the spill list. */
  collectVirtual(): { changes: VirtualChange[]; spills: [string, SpillInfo[]][]; pivots: [string, { id: string; r0: number; c0: number; r1: number; c1: number; blocked: boolean }[]][] } {
    const changes: VirtualChange[] = [];
    const sids = new Set([...this.virtual.keys(), ...this.sentVirtual.keys()]);
    for (const sid of sids) {
      const now = this.virtual.get(sid) ?? new Map<string, VirtualCell>();
      const prev = this.sentVirtual.get(sid) ?? new Map<string, VirtualCell>();
      for (const [k, v] of now) {
        const p = prev.get(k);
        if (p && p.t === v.t && p.v === v.v && p.fmt === v.fmt && p.hint === v.hint) continue;
        const [r, c] = k.split(':').map(Number);
        changes.push([sid, r, c, v.t, v.v, v.fmt, v.hint]);
      }
      for (const k of prev.keys()) if (!now.has(k)) { const [r, c] = k.split(':').map(Number); changes.push([sid, r, c, -1, null]); }
      this.sentVirtual.set(sid, new Map(now));
    }
    return { changes, spills: [...this.spills.entries()], pivots: [...this.pivotAreas.entries()] };
  }

  /** display: applies virtual cells from the worker. */
  applyVirtual(changes: VirtualChange[], spills?: [string, SpillInfo[]][], pivots?: [string, { id: string; r0: number; c0: number; r1: number; c1: number; blocked: boolean }[]][]): void {
    if (spills) { this.spills = new Map(spills); }
    if (pivots) this.pivotAreas = new Map(pivots);
    if (!changes.length) return;
    const m = this.model;
    m.pauseEvaluation();
    for (const [sid, r, c, t, v, fmt, hint] of changes) {
      let map = this.virtual.get(sid);
      if (!map) { map = new Map(); this.virtual.set(sid, map); }
      const k = r + ':' + c;
      if (t === -1) map.delete(k); else map.set(k, { t, v, fmt, hint });
      this.writeDisplay(sid, r, c, t === -1 ? null : { t, v, fmt });
    }
    m.resumeEvaluation();
    m.evaluate();
    this.emit();
  }

  private writeDisplay(sid: string, r: number, c: number, cell: VirtualCell | null) {
    const si = this.sheetIdx.get(sid);
    if (si === undefined) return;
    const o = this.wb.order(sid);
    const key = cellKey(o.rowIds[r] ?? '', o.colIds[c] ?? '');
    if (this.wb.cells(sid).has(key)) return; // a stored value wins (the spill is blocked)
    const text = cell ? this.resultInput({ t: cell.t, v: cell.v }) : '';
    try {
      if (text === '') this.model.rangeClearContents(si, r + 1, c + 1, r + 1, c + 1);
      else this.model.setUserInput(si, r + 1, c + 1, text);
      const stId = this.wb.fmt(sid).get(key);
      const nf = (stId ? this.wb.styles.get(stId)?.numFmt : undefined) ?? cell?.fmt ?? 'general';
      this.model.updateRangeStyle({ sheet: si, row: r + 1, column: c + 1, width: 1, height: 1 }, 'num_fmt', nf);
    } catch { /* ignore */ }
  }

  private reapplyVirtual() {
    for (const [sid, map] of this.virtual) for (const [k, v] of map) {
      const [r, c] = k.split(':').map(Number);
      this.writeDisplay(sid, r, c, v);
    }
  }

  // ---- virtual cells: reading ---------------------------------------------------
  virtualAt(sid: string, row: number, col: number): VirtualCell | undefined {
    return this.virtual.get(sid)?.get(row + ':' + col);
  }

  /** The spill area that contains a cell (anchor included). */
  spillAt(sid: string, row: number, col: number): SpillInfo | null {
    for (const sp of this.spills.get(sid) ?? []) if (row >= sp.row && row < sp.row + sp.h && col >= sp.col && col < sp.col + sp.w) return sp;
    return null;
  }

  spillList(sid: string): SpillInfo[] { return this.spills.get(sid) ?? []; }

  /**
   * Calculates an English formula as if it stood in a cell of sheet sid
   * (used by the formula explainer for sub-expressions). Returns the value
   * as shown and the raw value.
   */
  evaluateFormula(sid: string, enFormula: string): { shown: string; raw: RawValue; type: number } {
    if (!this.sheetIdx.has(sid)) return { shown: '#REF!', raw: '#REF!', type: CELL_ERROR };
    const enc = enFormula.startsWith('=') ? enFormula : '=' + enFormula;
    const refs = findRefs(enc, 'en');
    let q = '', pos = 0;
    const name = this.wb.sheetName(sid);
    for (const r of refs) { q += enc.slice(pos, r.start) + refToA1({ ...r, sheet: r.sheet ?? name }); pos = r.end; }
    q += enc.slice(pos);
    const m = this.model;
    const row = 1, col = 2;
    try {
      m.setUserInput(this.probeIdx, row, col, translate(q, 'en', 'de', true));
      m.evaluate();
      const out = this.readModel(this.probeIdx, row - 1, col - 1);
      const shown = m.getFormattedCellValue(this.probeIdx, row, col);
      return { shown, raw: out.v, type: out.t };
    } catch {
      return { shown: '#WERT!', raw: '#VALUE!', type: CELL_ERROR };
    } finally {
      try { m.rangeClearContents(this.probeIdx, row, col, row, col); } catch { /* ignore */ }
    }
  }

  /** A value shown with a number format code (preview in the format dialog). */
  formatSample(value: number | string, fmt: string): string {
    const m = (this.sampleModel ??= new Model('sample', 'de', TIMEZONE, 'de'));
    try {
      m.setUserInput(0, 1, 1, typeof value === 'number' ? numberToInput(value) : "'" + value);
      m.updateRangeStyle({ sheet: 0, row: 1, column: 1, width: 1, height: 1 }, 'num_fmt', fmt || 'general');
      return m.getFormattedCellValue(0, 1, 1);
    } catch { return '#WERT!'; }
  }
  private sampleModel: Model | null = null;

  /** Full recalculation (F9, "Alle aktualisieren"). */
  recalculate(): void { this.rebuild(); }

  protected onTxn = (tr: Y.Transaction) => {
    let structural = false;
    let pivotChange = false;
    const cellChanges: [string, Set<string>][] = [];
    const fmtChanges: [string, Set<string>][] = [];
    for (const [type, keys] of tr.changed) {
      const name = this.wb.typeName(type as Y.AbstractType<unknown>);
      if (!name) continue;
      if (name === 'sheets' || name === 'names' || name.startsWith('rows:') || name.startsWith('cols:')) structural = true;
      else if (name.startsWith('meta:')) {
        if (keys.has('name') || keys.has('deleted')) structural = true;
      } else if (name.startsWith('cells:')) cellChanges.push([name.slice(6), keys as Set<string>]);
      else if (name.startsWith('fmt:')) fmtChanges.push([name.slice(4), keys as Set<string>]);
      else if (name.startsWith('pivots:')) pivotChange = true;
    }
    if (structural) { this.rebuild(); return; }
    if (pivotChange && !cellChanges.length && !fmtChanges.length && this.mode !== 'display') {
      this.afterEvaluate();
      this.emit();
      return;
    }
    if (!cellChanges.length && !fmtChanges.length) return;
    // A sheet created in this transaction is unknown to the model.
    for (const [sid] of [...cellChanges, ...fmtChanges]) if (!this.sheetIdx.has(sid)) { this.rebuild(); return; }
    const t0 = performance.now();
    const m = this.model;
    m.pauseEvaluation();
    const wb = this.wb;
    // A change inside a spill area (anchor or child) first removes the array:
    // IronCalc refuses to write into array cells.
    for (const [sid, keys] of cellChanges) {
      if (!this.spills.get(sid)?.length) continue;
      const o = wb.order(sid);
      const pos: { row: number; col: number }[] = [];
      for (const key of keys) {
        const [r, c] = splitKey(key);
        const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
        if (ri !== undefined && ci !== undefined) pos.push({ row: ri, col: ci });
      }
      for (const sp of this.spillsAt(sid, pos)) this.clearSpill(sid, sp, !keys.has(sp.key));
    }
    for (const [sid, keys] of cellChanges) {
      const si = this.sheetIdx.get(sid)!;
      const o = wb.order(sid);
      const cells = wb.cells(sid);
      for (const key of keys) {
        const [r, c] = splitKey(key);
        const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
        if (ri === undefined || ci === undefined) continue;
        const v = cells.get(key);
        const text = v === undefined || v === '' ? '' : this.inputForKey(sid, key, v);
        if (text === '') m.rangeClearContents(si, ri + 1, ci + 1, ri + 1, ci + 1);
        else {
          try { m.setUserInput(si, ri + 1, ci + 1, text); } catch { /* ignore */ }
        }
        // Input can change the format in IronCalc ("5 €", =DATE()); the stored style decides.
        const stId = wb.fmt(sid).get(key);
        const nf = stId ? wb.styles.get(stId)?.numFmt : undefined;
        const f = this.formatFor(v, nf);
        if (f) m.updateRangeStyle({ sheet: si, row: ri + 1, column: ci + 1, width: 1, height: 1 }, 'num_fmt', f);
      }
    }
    for (const [sid, keys] of fmtChanges) {
      const si = this.sheetIdx.get(sid)!;
      const o = wb.order(sid);
      for (const key of keys) {
        const [r, c] = splitKey(key);
        const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
        if (ri === undefined || ci === undefined) continue;
        const stId = wb.fmt(sid).get(key);
        const nf = (stId ? wb.styles.get(stId)?.numFmt : undefined) ?? 'general';
        if (this.mode === 'calc-sci' && (this.isFormula(wb.cells(sid).get(key)) || this.virtual.get(sid)?.has(ri + ':' + ci))) continue;
        if (this.mode === 'display' && !wb.cells(sid).has(key) && this.virtual.get(sid)?.get(ri + ':' + ci)?.fmt && nf === 'general') continue;
        m.updateRangeStyle({ sheet: si, row: ri + 1, column: ci + 1, width: 1, height: 1 }, 'num_fmt', nf);
      }
    }
    m.resumeEvaluation();
    m.evaluate();
    if (this.mode !== 'display') {
      this.scanCandidates(cellChanges);
      this.afterEvaluate();
    }
    this.lastEvalMs = performance.now() - t0;
    this.emit();
  };

  // ---- reading ----------------------------------------------------------
  formatted(sid: string, row: number, col: number): string {
    const si = this.sheetIdx.get(sid);
    if (si === undefined) return '';
    return this.model.getFormattedCellValue(si, row + 1, col + 1);
  }

  cellType(sid: string, row: number, col: number): number {
    const si = this.sheetIdx.get(sid);
    if (si === undefined) return CELL_TEXT;
    return this.model.getCellType(si, row + 1, col + 1);
  }

  /** The computed value (numbers at full precision). */
  raw(sid: string, row: number, col: number): RawValue {
    const v = this.wb.getCell(sid, row, col);
    if (v === undefined || v === '') {
      const vc = this.virtual.get(sid)?.get(row + ':' + col);
      if (!vc) return null;
      if (this.mode === 'display') return vc.v === '' ? null : vc.v;
      if (vc.hint) return vc.v === '' ? null : vc.v; // pivot output: computed here
    } else if (typeof v !== 'object') return v;
    else if ('e' in v) return v.e;
    else if (this.mode === 'display') {
      const o = this.wb.order(sid);
      const r = this.results.get(sid)?.get(cellKey(o.rowIds[row], o.colIds[col]));
      return r ? r.v : null;
    }
    const key = sid + '|' + row + '|' + col;
    if (this.rawCache.has(key)) return this.rawCache.get(key)!;
    const si = this.sheetIdx.get(sid);
    if (si === undefined) return null;
    const type = this.model.getCellType(si, row + 1, col + 1);
    let out: RawValue;
    const shown = this.model.getFormattedCellValue(si, row + 1, col + 1);
    if (type === CELL_NUMBER && this.mode === 'calc-sci') {
      out = parseSci(shown) ?? Number(shown.replace(/\./g, '').replace(',', '.'));
    } else if (type === CELL_NUMBER) {
      const area = { sheet: si, row: row + 1, column: col + 1, width: 1, height: 1 };
      const st = this.model.getCellStyle(si, row + 1, col + 1).style.num_fmt;
      this.model.updateRangeStyle(area, 'num_fmt', SCI);
      out = parseSci(this.model.getFormattedCellValue(si, row + 1, col + 1));
      this.model.updateRangeStyle(area, 'num_fmt', st);
      if (out === null) out = Number(shown.replace(/\./g, '').replace(',', '.'));
    } else if (type === CELL_BOOL) out = shown === 'WAHR';
    else if (type === CELL_ERROR) out = translate(shown, 'de', 'en');
    else out = shown;
    this.rawCache.set(key, out);
    return out;
  }

  /** calc-sci: formula results that changed since the last call. */
  collectResults(): ResultChange[] {
    const out: ResultChange[] = [];
    const m = this.model;
    for (const sid of this.wb.sheetIds()) {
      const si = this.sheetIdx.get(sid);
      if (si === undefined) continue;
      const o = this.wb.order(sid);
      let prev = this.results.get(sid);
      if (!prev) { prev = new Map(); this.results.set(sid, prev); }
      const seen = new Set<string>();
      for (const [key, v] of this.wb.cells(sid)) {
        if (!this.isFormula(v)) continue;
        const [r, c] = splitKey(key);
        const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
        if (ri === undefined || ci === undefined) continue;
        seen.add(key);
        const shown = m.getFormattedCellValue(si, ri + 1, ci + 1);
        // Numbers show in the SCI format; only other results need the type (saves a WASM call).
        const sci = parseSci(shown);
        const t = sci !== null ? CELL_NUMBER : m.getCellType(si, ri + 1, ci + 1);
        let val: RawValue;
        if (t === CELL_NUMBER) val = sci ?? Number(shown.replace(/\./g, '').replace(',', '.'));
        else if (t === CELL_BOOL) val = shown === 'WAHR';
        else if (t === CELL_ERROR) val = translate(shown, 'de', 'en');
        else val = shown;
        const old = prev.get(key);
        if (!old || old.t !== t || old.v !== val) {
          prev.set(key, { t, v: val });
          out.push([sid, key, t, val]);
        }
      }
      for (const key of prev.keys()) if (!seen.has(key)) prev.delete(key);
    }
    return out;
  }

  /** display: writes results from the worker into the display model. */
  applyResults(changes: ResultChange[], evalMs?: number): void {
    if (!changes.length) { if (evalMs !== undefined) this.lastEvalMs = evalMs; return; }
    const m = this.model;
    m.pauseEvaluation();
    for (const [sid, key, t, v] of changes) {
      let map = this.results.get(sid);
      if (!map) { map = new Map(); this.results.set(sid, map); }
      map.set(key, { t, v });
      const si = this.sheetIdx.get(sid);
      if (si === undefined) continue;
      const cur = this.wb.cells(sid).get(key);
      if (!this.isFormula(cur)) continue;
      const o = this.wb.order(sid);
      const [r, c] = splitKey(key);
      const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
      if (ri === undefined || ci === undefined) continue;
      const text = this.resultInput({ t, v });
      if (text === '') m.rangeClearContents(si, ri + 1, ci + 1, ri + 1, ci + 1);
      else try { m.setUserInput(si, ri + 1, ci + 1, text); } catch { /* ignore */ }
      const stId = this.wb.fmt(sid).get(key);
      const nf = (stId ? this.wb.styles.get(stId)?.numFmt : undefined) ?? 'general';
      m.updateRangeStyle({ sheet: si, row: ri + 1, column: ci + 1, width: 1, height: 1 }, 'num_fmt', nf);
    }
    m.resumeEvaluation();
    m.evaluate();
    if (evalMs !== undefined) this.lastEvalMs = evalMs;
    this.emit();
  }

  isError(sid: string, row: number, col: number): boolean {
    return this.cellType(sid, row, col) === CELL_ERROR;
  }

  /** Parses typed input like Excel: numbers, dates, %, €, booleans, formulas. */
  parseInput(text: string, lang: Lang = 'de'): ParsedInput {
    if (text === '') return {};
    if (text.startsWith("'")) return { value: text.slice(1) };
    if (text.startsWith('=') && text.length > 1) {
      const en = translate(text, lang, 'en');
      // German scratch model: German formats (dd.mm.yyyy, € after the number).
      const sc = (this.scratch.de ??= new Scratch('de'));
      return { formula: en, numFmt: sc.formulaFormat(translate(en, 'en', 'de', true)) };
    }
    const sc = (this.scratch[lang] ??= new Scratch(lang));
    return sc.parse(text);
  }

  completion(sid: string, row: number, col: number, text: string, cursor: number) {
    const si = Math.max(0, this.sheetIdx.get(sid) ?? 0);
    try { return this.model.getFormulaCompletion(si, row + 1, col + 1, text, cursor); } catch { return null; }
  }
}

export { cellKey };

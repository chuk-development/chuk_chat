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
import { decodeRefs, translate, type Lang } from '../model/formula';
import { cellKey, splitKey, type Workbook } from '../model/workbook';
import type { CellValue } from '../model/types';

export const LOCALE = 'de';
export const TIMEZONE = 'Europe/Berlin';
const SCI = '0.00000000000000E+00';

export const CELL_NUMBER = 1;
export const CELL_TEXT = 2;
export const CELL_BOOL = 4;
export const CELL_ERROR = 16;

export type RawValue = number | string | boolean | null;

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
  private rawCache = new Map<string, RawValue>();
  private scratch: Record<Lang, Scratch | undefined> = { de: undefined, en: undefined };
  private listeners = new Set<() => void>();
  lastEvalMs = 0;

  /** Formula results by sheet and cell key (display: from the worker; calc-sci: last sent). */
  protected results = new Map<string, Map<string, FormulaResult>>();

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
    if ('f' in v) return translate(decodeRefs(v.f, this.wb.idContext(sid)), 'en', 'de');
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
    m.pauseEvaluation();
    for (const [name, def] of wb.names) {
      try {
        const sid0 = sids[0] ?? 's1';
        const text = translate(decodeRefs(def.ref, wb.idContext(sid0)), 'en', 'de').replace(/^=/, '');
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
    }
    m.resumeEvaluation();
    m.evaluate();
    this.lastEvalMs = performance.now() - t0;
    this.emit();
  }

  protected onTxn = (tr: Y.Transaction) => {
    let structural = false;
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
    }
    if (structural) { this.rebuild(); return; }
    if (!cellChanges.length && !fmtChanges.length) return;
    // A sheet created in this transaction is unknown to the model.
    for (const [sid] of [...cellChanges, ...fmtChanges]) if (!this.sheetIdx.has(sid)) { this.rebuild(); return; }
    const t0 = performance.now();
    const m = this.model;
    m.pauseEvaluation();
    const wb = this.wb;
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
        if (this.mode === 'calc-sci' && this.isFormula(wb.cells(sid).get(key))) continue;
        m.updateRangeStyle({ sheet: si, row: ri + 1, column: ci + 1, width: 1, height: 1 }, 'num_fmt', nf);
      }
    }
    m.resumeEvaluation();
    m.evaluate();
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
    if (v === undefined || v === '') return null;
    if (typeof v !== 'object') return v;
    if ('e' in v) return v.e;
    if (this.mode === 'display') {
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
      return { formula: en, numFmt: sc.formulaFormat(lang === 'de' ? text : translate(en, 'en', 'de')) };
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

/**
 * All changes to a workbook. The grid UI, the command API and the AI tools
 * call these. Each public method is one Yjs transaction with the given
 * origin (so undo removes it in one step).
 */
import * as Y from 'yjs';
import type { CalcEngine } from '../engine/engine';
import { numberToInput } from '../engine/engine';
import { colName, MAX_COLS, MAX_ROWS, normRange, type RangePos } from './a1';
import { decodeRefs, encodeRefs, encodedRefs, findRefs, refToA1, shiftFormula, translate, type Lang } from './formula';
import type {
  BandSpec, CellStyle, CellValue, CfRule, ChartSpec, CommentReplyData, FilterCriteria, IdRange, ImageSpec, NoteData,
  PivotAgg, PivotSpec, PrintSetup, ProtectionRule, SparklineSpec, ValidationRule, BorderSide,
} from './types';
import { quoteSheet } from './a1';
import { cellKey, cleanStyle, newId, splitKey, Workbook, DEFAULT_ROWS, DEFAULT_COLS } from './workbook';

export interface ClipCell { v?: CellValue; st?: string; note?: NoteData; link?: string }

/** A comment thread with its replies and state, at the current position. */
export interface SheetComment {
  id: string;
  sid: string;
  /** Current position (-1 when the row or column is gone). */
  row: number;
  col: number;
  /** "Blatt!B3" now, "#BEZUG!" when the cell is gone. Same field name as the Docs package (quote). */
  quote: string;
  anchored: boolean;
  authorId: string;
  author: string;
  color: string;
  text: string;
  mentions: string[];
  createdAt: number;
  resolved: boolean;
  resolvedBy: string | null;
  replies: CommentReplyData[];
}

export interface CommentUser { id: string; name: string; color: string }

/** `@Name` mentions; known names (with spaces) win, otherwise one word. */
export function parseMentions(text: string, known: string[] = []): string[] {
  const out = new Set<string>();
  const sorted = [...known].sort((a, b) => b.length - a.length);
  const re = /@([\p{L}\p{N}_.-]+)/gu;
  let m: RegExpExecArray | null;
  while ((m = re.exec(text))) {
    const rest = text.slice(m.index + 1);
    const full = sorted.find((n) => rest.toLowerCase().startsWith(n.toLowerCase()));
    out.add(full ?? m[1]);
  }
  return [...out];
}

/** Built-in cell styles (Excel "Zellenformatvorlagen", German names). */
export const CELL_STYLES: Record<string, CellStyle> = {
  Standard: {},
  Gut: { fill: '#C6EFCE', font: { color: '#006100' } },
  Schlecht: { fill: '#FFC7CE', font: { color: '#9C0006' } },
  Neutral: { fill: '#FFEB9C', font: { color: '#9C5700' } },
  Eingabe: { fill: '#FFCC99', font: { color: '#3F3F76' }, border: { t: { style: 'thin', color: '#7F7F7F' }, b: { style: 'thin', color: '#7F7F7F' }, l: { style: 'thin', color: '#7F7F7F' }, r: { style: 'thin', color: '#7F7F7F' } } },
  Ausgabe: { fill: '#F2F2F2', font: { color: '#3F3F3F', b: true }, border: { t: { style: 'thin', color: '#3F3F3F' }, b: { style: 'thin', color: '#3F3F3F' }, l: { style: 'thin', color: '#3F3F3F' }, r: { style: 'thin', color: '#3F3F3F' } } },
  Berechnung: { fill: '#F2F2F2', font: { color: '#FA7D00', b: true }, border: { t: { style: 'thin', color: '#7F7F7F' }, b: { style: 'thin', color: '#7F7F7F' }, l: { style: 'thin', color: '#7F7F7F' }, r: { style: 'thin', color: '#7F7F7F' } } },
  Notiz: { fill: '#FFFFCC', border: { t: { style: 'thin', color: '#B2B2B2' }, b: { style: 'thin', color: '#B2B2B2' }, l: { style: 'thin', color: '#B2B2B2' }, r: { style: 'thin', color: '#B2B2B2' } } },
  Warnung: { font: { color: '#FF0000' } },
  'Überschrift 1': { font: { b: true, sz: 15, color: '#1F3864' }, border: { b: { style: 'thick', color: '#4472C4' } } },
  'Überschrift 2': { font: { b: true, sz: 13, color: '#1F3864' }, border: { b: { style: 'thick', color: '#A9C4EB' } } },
  'Überschrift 3': { font: { b: true, color: '#1F3864' }, border: { b: { style: 'medium', color: '#8EA9DB' } } },
  Titel: { font: { b: true, sz: 18, color: '#1F3864' } },
  Ergebnis: { font: { b: true }, border: { t: { style: 'thin', color: '#4472C4' }, b: { style: 'double', color: '#4472C4' } } },
};

/** Paper sizes in mm (portrait). */
export const PAPER: Record<NonNullable<PrintSetup['size']>, [number, number]> = { A4: [210, 297], A3: [297, 420], A5: [148, 210], Letter: [216, 279], Legal: [216, 356] };
export const MARGINS: Record<NonNullable<PrintSetup['margins']>, number> = { normal: 19, wide: 25, narrow: 6 };
export interface Clip {
  sid: string;
  range: RangePos;
  cells: ClipCell[][];
  cut?: boolean;
}

/** Cells formatted per call at most; whole columns are clipped to the used area. */
const MAX_FORMAT_CELLS = 250_000;

export type StylePatch = {
  numFmt?: string | null;
  font?: Partial<NonNullable<CellStyle['font']>>;
  fill?: string | null;
  align?: Partial<NonNullable<CellStyle['align']>>;
  protection?: CellStyle['protection'] | null;
  rotate?: number | null;
  border?: CellStyle['border'] | null;
};

export function mergeStyle(base: CellStyle, p: StylePatch): CellStyle {
  const out: CellStyle = { ...base };
  if (p.numFmt !== undefined) out.numFmt = p.numFmt ?? undefined;
  if (p.font) out.font = { ...base.font, ...p.font };
  if (p.fill !== undefined) out.fill = p.fill ?? undefined;
  if (p.align) out.align = { ...base.align, ...p.align };
  if (p.protection !== undefined) out.protection = p.protection ?? undefined;
  if (p.rotate !== undefined) out.rotate = p.rotate ?? undefined;
  if (p.border !== undefined) out.border = p.border ?? undefined;
  return out;
}

function isDateFormat(f?: string): boolean {
  if (!f) return false;
  const bare = f.replace(/"[^"]*"/g, '').replace(/\[[^\]]*\]/g, '');
  return /[dy]/i.test(bare) || /h+:m+/i.test(bare);
}

export class SheetOps {
  constructor(readonly wb: Workbook, readonly engine: CalcEngine) {}

  private tx(origin: unknown, fn: () => void): void {
    this.wb.doc.transact(fn, origin);
  }

  // ---- reading helpers ----------------------------------------------------
  /** Text shown when the user edits a cell (German). */
  editText(sid: string, row: number, col: number): string {
    const v = this.wb.getCell(sid, row, col);
    if (v === undefined) return '';
    if (typeof v === 'string') return v;
    if (typeof v === 'boolean') return v ? 'WAHR' : 'FALSCH';
    if (typeof v === 'number') {
      const fmt = this.wb.getStyle(sid, row, col).numFmt;
      if (isDateFormat(fmt)) return this.engine.formatted(sid, row, col);
      if (fmt && fmt.includes('%')) return numberToInput(+(v * 100).toPrecision(15)) + ' %';
      return numberToInput(v);
    }
    if ('f' in v) return this.formulaText(sid, v.f, 'de');
    return translate(v.e, 'en', 'de');
  }

  formulaText(sid: string, enc: string, lang: Lang): string {
    const en = decodeRefs(enc, this.wb.idContext(sid));
    return lang === 'en' ? en : translate(en, 'en', 'de');
  }

  /** Builds the stored value for an English formula at a position. */
  encodeFormula(sid: string, enFormula: string): CellValue {
    return { f: encodeRefs(enFormula, this.wb.idContext(sid)) };
  }

  private writeCell(sid: string, row: number, col: number, v: CellValue | undefined, fmt?: string, fmtIfGeneral = false) {
    this.wb.ensureRows(sid, row + 1);
    this.wb.ensureCols(sid, col + 1);
    const o = this.wb.order(sid);
    const key = cellKey(o.rowIds[row], o.colIds[col]);
    const cells = this.wb.cells(sid);
    if (v === undefined || v === '') { if (cells.has(key)) cells.delete(key); }
    else {
      const old = cells.get(key);
      if (JSON.stringify(old) !== JSON.stringify(v)) cells.set(key, v);
    }
    if (fmt !== undefined) {
      const cur = this.wb.getStyle(sid, row, col);
      if (cur.numFmt !== fmt && !(fmtIfGeneral && cur.numFmt)) this.setStyleAt(sid, row, col, { ...cur, numFmt: fmt });
    }
  }

  private setStyleAt(sid: string, row: number, col: number, s: CellStyle) {
    const o = this.wb.order(sid);
    const key = cellKey(o.rowIds[row], o.colIds[col]);
    const id = this.wb.internStyle(s);
    const fmt = this.wb.fmt(sid);
    if (!id) { if (fmt.has(key)) fmt.delete(key); }
    else if (fmt.get(key) !== id) fmt.set(key, id);
  }

  /** Converts typed input to stored form. */
  inputToValue(sid: string, text: string, lang: Lang): { v?: CellValue; fmt?: string; fmtIfGeneral?: boolean } {
    const p = this.engine.parseInput(text, lang);
    // A formula's own format (=DATE → date) only applies to a cell without a format (Excel).
    if (p.formula) return { v: this.encodeFormula(sid, p.formula), fmt: p.numFmt, fmtIfGeneral: true };
    return { v: p.value, fmt: p.numFmt };
  }

  // ---- cells --------------------------------------------------------------
  setCellInput(sid: string, row: number, col: number, text: string, origin: unknown, lang: Lang = 'de'): void {
    const { v, fmt, fmtIfGeneral } = this.inputToValue(sid, text, lang);
    this.tx(origin, () => this.writeCell(sid, row, col, v, fmt, fmtIfGeneral));
  }

  /** Writes a 2D block of inputs starting at (row, col). null = clear. */
  setCells(sid: string, row: number, col: number, values: (string | number | boolean | null)[][], origin: unknown, lang: Lang = 'en'): void {
    const parsed = values.map((line) => line.map((x) => {
      if (x === null || x === undefined) return { v: undefined };
      if (typeof x === 'number' || typeof x === 'boolean') return { v: x as CellValue };
      return this.inputToValue(sid, String(x), lang);
    }));
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + values.length);
      this.wb.ensureCols(sid, col + Math.max(0, ...values.map((l) => l.length)));
      parsed.forEach((line, i) => line.forEach((p, j) => {
        // Formulas were encoded before the grid grew; re-encode is not needed
        // because ensureRows only appends ids after existing positions.
        this.writeCell(sid, row + i, col + j, p.v, p.fmt, p.fmtIfGeneral);
      }));
    });
  }

  clear(sid: string, r: RangePos, what: 'contents' | 'formats' | 'all', origin: unknown): void {
    const range = this.clipToUsed(sid, normRange(r));
    this.tx(origin, () => {
      const o = this.wb.order(sid);
      const cells = this.wb.cells(sid);
      const fmt = this.wb.fmt(sid);
      const keys = this.keysInRange(sid, range);
      for (const k of keys.cells) if (what !== 'formats') cells.delete(k);
      if (what !== 'contents') for (const k of keys.fmt) fmt.delete(k);
      void o;
    });
  }

  private keysInRange(sid: string, r: RangePos): { cells: string[]; fmt: string[] } {
    const o = this.wb.order(sid);
    const inR = (k: string) => {
      const [ri, ci] = splitKey(k);
      const a = o.rowIdx.get(ri), b = o.colIdx.get(ci);
      return a !== undefined && b !== undefined && a >= r.r0 && a <= r.r1 && b >= r.c0 && b <= r.c1;
    };
    return {
      cells: [...this.wb.cells(sid).keys()].filter(inR),
      fmt: [...this.wb.fmt(sid).keys()].filter(inR),
    };
  }

  /** Large ranges (whole columns) are cut to the used area. */
  clipToUsed(sid: string, r: RangePos): RangePos {
    const rc = this.wb.rowCount(sid), cc = this.wb.colCount(sid);
    let out = { r0: r.r0, c0: r.c0, r1: Math.min(r.r1, Math.max(rc - 1, r.r0)), c1: Math.min(r.c1, Math.max(cc - 1, r.c0)) };
    const n = (out.r1 - out.r0 + 1) * (out.c1 - out.c0 + 1);
    if (n > MAX_FORMAT_CELLS) {
      const used = this.wb.usedRange(sid);
      if (used) out = { r0: out.r0, c0: out.c0, r1: Math.min(out.r1, used.r1), c1: Math.min(out.c1, used.c1) };
    }
    return out;
  }

  // ---- styles -------------------------------------------------------------
  applyStyle(sid: string, r: RangePos, patch: StylePatch, origin: unknown): void {
    const range = this.clipToUsed(sid, normRange(r));
    this.tx(origin, () => {
      this.wb.ensureRows(sid, range.r1 + 1);
      this.wb.ensureCols(sid, range.c1 + 1);
      for (let row = range.r0; row <= range.r1; row++) {
        for (let col = range.c0; col <= range.c1; col++) {
          this.setStyleAt(sid, row, col, mergeStyle(this.wb.getStyle(sid, row, col), patch));
        }
      }
    });
  }

  /** Toggles bold/italic/underline/strike based on the first cell. */
  toggleFont(sid: string, r: RangePos, key: 'b' | 'i' | 'u' | 's', origin: unknown): void {
    const n = normRange(r);
    const on = !this.wb.getStyle(sid, n.r0, n.c0).font?.[key];
    this.applyStyle(sid, n, { font: { [key]: on } }, origin);
  }

  setBorders(sid: string, r: RangePos, kind: 'all' | 'outer' | 'none' | 'top' | 'bottom' | 'left' | 'right' | 'inner', side: BorderSide | null, origin: unknown): void {
    const range = this.clipToUsed(sid, normRange(r));
    const s = side ?? undefined;
    this.tx(origin, () => {
      this.wb.ensureRows(sid, range.r1 + 1);
      this.wb.ensureCols(sid, range.c1 + 1);
      for (let row = range.r0; row <= range.r1; row++) {
        for (let col = range.c0; col <= range.c1; col++) {
          const cur = this.wb.getStyle(sid, row, col);
          const b = { ...cur.border };
          const top = row === range.r0, bottom = row === range.r1, left = col === range.c0, right = col === range.c1;
          switch (kind) {
            case 'none': delete b.t; delete b.r; delete b.b; delete b.l; break;
            case 'all': b.t = s; b.r = s; b.b = s; b.l = s; break;
            case 'outer': if (top) b.t = s; if (bottom) b.b = s; if (left) b.l = s; if (right) b.r = s; break;
            case 'inner': if (!top) b.t = s; if (!bottom) b.b = s; if (!left) b.l = s; if (!right) b.r = s; break;
            case 'top': if (top) b.t = s; break;
            case 'bottom': if (bottom) b.b = s; break;
            case 'left': if (left) b.l = s; break;
            case 'right': if (right) b.r = s; break;
          }
          this.setStyleAt(sid, row, col, cleanStyle({ ...cur, border: b }));
        }
      }
    });
  }

  // ---- structure ----------------------------------------------------------
  insertRows(sid: string, at: number, count: number, origin: unknown): void {
    this.tx(origin, () => {
      this.wb.ensureRows(sid, at);
      const ids = Array.from({ length: count }, () => newId('r'));
      this.wb.insertIds(this.wb.rows(sid), ids, at, this.wb.order(sid).rowIds, sid);
    });
  }

  insertCols(sid: string, at: number, count: number, origin: unknown): void {
    this.tx(origin, () => {
      this.wb.ensureCols(sid, at);
      const ids = Array.from({ length: count }, () => newId('c'));
      this.wb.insertIds(this.wb.cols(sid), ids, at, this.wb.order(sid).colIds, sid);
    });
  }

  deleteRows(sid: string, at: number, count: number, origin: unknown): void {
    this.deleteLines(sid, 'row', at, count, origin);
  }

  deleteCols(sid: string, at: number, count: number, origin: unknown): void {
    this.deleteLines(sid, 'col', at, count, origin);
  }

  private deleteLines(sid: string, kind: 'row' | 'col', at: number, count: number, origin: unknown) {
    const o = this.wb.order(sid);
    const list = kind === 'row' ? o.rowIds : o.colIds;
    const gone = new Set(list.slice(at, at + count));
    if (!gone.size) return;
    this.tx(origin, () => {
      // 1. Range ends that point at deleted lines move inward (like Excel).
      for (const fsid of this.wb.sheetIds()) {
        const cells = this.wb.cells(fsid);
        for (const [key, v] of cells) {
          if (typeof v !== 'object' || !('f' in v)) continue;
          const nf = this.rewriteForDelete(v.f, fsid, sid, kind, gone, list);
          if (nf !== v.f) cells.set(key, { f: nf });
        }
      }
      for (const [name, def] of this.wb.names) {
        const nf = this.rewriteForDelete(def.ref, sid, sid, kind, gone, list);
        if (nf !== def.ref) this.wb.names.set(name, { ref: nf });
      }
      // 2. Ranges of merges, rules, charts and filters.
      const fixMap = <T,>(m: Y.Map<T>, get: (v: T) => IdRange | undefined, set: (v: T, r: IdRange) => T) => {
        for (const [k, v] of m) {
          const r = get(v);
          if (!r) continue;
          const nr = adjustIdRange(r, kind, gone, list);
          if (!nr) m.delete(k);
          else if (nr !== r) m.set(k, set(v, nr));
        }
      };
      fixMap(this.wb.merges(sid), (v) => v, (_v, r) => r);
      fixMap(this.wb.cf(sid), (v) => v.range, (v, r) => ({ ...v, range: r }));
      fixMap(this.wb.validation(sid), (v) => v.range, (v, r) => ({ ...v, range: r }));
      fixMap(this.wb.bands(sid), (v) => v.range, (v, r) => ({ ...v, range: r }));
      fixMap(this.wb.protection(sid), (v) => v.range, (v, r) => ({ ...v, range: r }));
      for (const psid of this.wb.sheetIds()) {
        fixMap(this.wb.pivots(psid), (v) => (v.source.sheet === sid ? v.source.range : undefined), (v, r) => ({ ...v, source: { ...v.source, range: r } }));
      }
      for (const [k, g] of this.wb.groups(sid)) {
        if (g.kind !== kind) continue;
        const nr = adjustIdRange({ r0: g.a, r1: g.b, c0: g.a, c1: g.b }, kind, gone, list);
        if (!nr) this.wb.groups(sid).delete(k);
        else if (kind === 'row' ? nr.r0 !== g.a || nr.r1 !== g.b : nr.c0 !== g.a || nr.c1 !== g.b) this.wb.groups(sid).set(k, { ...g, a: kind === 'row' ? nr.r0 : nr.c0, b: kind === 'row' ? nr.r1 : nr.c1 });
      }
      for (const csid of this.wb.sheetIds()) {
        fixMap(this.wb.charts(csid), (v) => ((v.dataSheet ?? csid) === sid ? v.range : undefined), (v, r) => ({ ...v, range: r }));
      }
      const fr = this.wb.filter(sid).get('range') as IdRange | undefined;
      if (fr) {
        const nr = adjustIdRange(fr, kind, gone, list);
        if (!nr) this.wb.filter(sid).clear();
        else if (nr !== fr) this.wb.filter(sid).set('range', nr);
      }
      // 3. Cells, formats, sizes, notes, links, comments of the deleted lines.
      const pos = kind === 'row' ? 0 : 1;
      for (const [id, c] of this.wb.comments(sid)) if (gone.has(kind === 'row' ? c.row : c.col)) this.dropComment(sid, id);
      for (const m of [this.wb.notes(sid), this.wb.links(sid), this.wb.sparklines(sid)] as Y.Map<unknown>[]) {
        for (const key of [...m.keys()]) if (gone.has(splitKey(key)[pos])) m.delete(key);
      }
      for (const m of [this.wb.images(sid), this.wb.charts(sid)] as unknown as Y.Map<{ anchor: { row: string; col: string } }>[]) {
        for (const [k, v] of m) {
          const id = kind === 'row' ? v.anchor.row : v.anchor.col;
          if (!gone.has(id)) continue;
          // Objects slide to the next line that stays (Excel moves them, never deletes).
          const at = list.indexOf(id);
          let j = at;
          while (j < list.length && gone.has(list[j])) j++;
          if (j >= list.length) { j = at; while (j >= 0 && gone.has(list[j])) j--; }
          if (j >= 0 && j < list.length) m.set(k, { ...v, anchor: { ...v.anchor, [kind === 'row' ? 'row' : 'col']: list[j] } } as never);
        }
      }
      for (const m of [this.wb.cells(sid), this.wb.fmt(sid)] as Y.Map<unknown>[]) {
        for (const key of [...m.keys()]) if (gone.has(splitKey(key)[pos])) m.delete(key);
      }
      const sizes = kind === 'row' ? [this.wb.rowHeights(sid), this.wb.hiddenRows(sid)] : [this.wb.colWidths(sid), this.wb.hiddenCols(sid)];
      for (const m of sizes as Y.Map<unknown>[]) for (const id of gone) if (m.has(id)) m.delete(id);
      // 4. The lines themselves.
      this.wb.deleteIds(kind === 'row' ? this.wb.rows(sid) : this.wb.cols(sid), gone, sid);
      // Keep the grid at least at its default size.
      if (kind === 'row' && this.wb.rowCount(sid) < DEFAULT_ROWS) this.wb.ensureRows(sid, DEFAULT_ROWS);
      if (kind === 'col' && this.wb.colCount(sid) < DEFAULT_COLS) this.wb.ensureCols(sid, DEFAULT_COLS);
    });
  }

  private rewriteForDelete(enc: string, formulaSid: string, sid: string, kind: 'row' | 'col', gone: Set<string>, list: string[]): string {
    const refs = encodedRefs(enc);
    if (!refs.length) return enc;
    const idx = new Map(list.map((id, i) => [id, i]));
    let out = '';
    let pos = 0;
    for (let i = 0; i < refs.length; i++) {
      const a = refs[i];
      const b = refs[i + 1];
      const isPair = b && enc.slice(a.end, b.start) === ':';
      const refSid = a.sid ?? formulaSid;
      if (!isPair || refSid !== sid) continue;
      const part = (p: string) => (kind === 'row' ? p : p);
      const ga = kind === 'row' ? a.row : a.col;
      const gb = kind === 'row' ? b.row : b.col;
      const strip = (s: string) => s.replace(/^\$/, '');
      const ia = idx.get(strip(ga)), ib = idx.get(strip(gb));
      if (ia === undefined || ib === undefined) { i++; continue; }
      const lo = Math.min(ia, ib), hi = Math.max(ia, ib);
      let nlo = lo, nhi = hi;
      while (nlo <= hi && gone.has(list[nlo])) nlo++;
      while (nhi >= lo && gone.has(list[nhi])) nhi--;
      if (nlo > nhi) { i++; continue; } // whole range deleted: #REF!
      const rep = (ref: typeof a, newId: string, which: 'row' | 'col') => {
        const abs = (which === 'row' ? ref.row : ref.col).startsWith('$') ? '$' : '';
        const body = (ref.sid ? ref.sid + '!' : '') + (which === 'col' ? abs + newId + ',' + ref.row : ref.col + ',' + abs + newId);
        return '\u27E6' + body + '\u27E7';
      };
      void part;
      const newA = ia <= ib ? list[nlo] : list[nhi];
      const newB = ia <= ib ? list[nhi] : list[nlo];
      out += enc.slice(pos, a.start) + rep(a, newA, kind) + ':' + rep(b, newB, kind);
      pos = b.end;
      i++;
    }
    return out + enc.slice(pos);
  }

  hide(sid: string, kind: 'row' | 'col', from: number, to: number, hidden: boolean, origin: unknown): void {
    this.tx(origin, () => {
      const o = this.wb.order(sid);
      const ids = (kind === 'row' ? o.rowIds : o.colIds).slice(from, to + 1);
      const m = kind === 'row' ? this.wb.hiddenRows(sid) : this.wb.hiddenCols(sid);
      for (const id of ids) { if (hidden) m.set(id, true); else if (m.has(id)) m.delete(id); }
    });
  }

  setSize(sid: string, kind: 'row' | 'col', from: number, to: number, px: number, origin: unknown): void {
    this.tx(origin, () => {
      const o = this.wb.order(sid);
      const ids = (kind === 'row' ? o.rowIds : o.colIds).slice(from, to + 1);
      const m = kind === 'row' ? this.wb.rowHeights(sid) : this.wb.colWidths(sid);
      for (const id of ids) m.set(id, Math.max(4, Math.round(px)));
    });
  }

  freeze(sid: string, rows: number, cols: number, origin: unknown): void {
    this.tx(origin, () => {
      const m = this.wb.meta(sid);
      m.set('frozenRows', Math.max(0, rows));
      m.set('frozenCols', Math.max(0, cols));
    });
  }

  merge(sid: string, r: RangePos, origin: unknown): void {
    const n = normRange(r);
    if (n.r0 === n.r1 && n.c0 === n.c1) return;
    this.tx(origin, () => {
      // Remove overlapping merges, keep only the top-left value.
      this.unmergeInside(sid, n);
      for (let row = n.r0; row <= n.r1; row++) for (let col = n.c0; col <= n.c1; col++) {
        if (row === n.r0 && col === n.c0) continue;
        this.writeCell(sid, row, col, undefined);
      }
      this.wb.merges(sid).set(newId('m'), this.wb.toIdRange(sid, n));
    });
  }

  unmerge(sid: string, r: RangePos, origin: unknown): void {
    this.tx(origin, () => this.unmergeInside(sid, normRange(r)));
  }

  private unmergeInside(sid: string, n: RangePos) {
    const m = this.wb.merges(sid);
    for (const [k, v] of m) {
      const p = this.wb.fromIdRange(sid, v);
      if (!p || (p.r1 >= n.r0 && p.r0 <= n.r1 && p.c1 >= n.c0 && p.c0 <= n.c1)) m.delete(k);
    }
  }

  /** Merged areas at current positions (overlaps dropped). */
  mergedAreas(sid: string): RangePos[] {
    const out: RangePos[] = [];
    const entries = [...this.wb.merges(sid).entries()].sort((a, b) => (a[0] < b[0] ? -1 : 1));
    for (const [, v] of entries) {
      const p = this.wb.fromIdRange(sid, v);
      if (!p) continue;
      if (out.some((q) => q.r1 >= p.r0 && q.r0 <= p.r1 && q.c1 >= p.c0 && q.c0 <= p.c1)) continue;
      out.push(p);
    }
    return out;
  }

  // ---- sheets ------------------------------------------------------------
  addSheet(name: string | undefined, origin: unknown, at?: number): string {
    const sid = newId('s');
    this.tx(origin, () => {
      const nm = this.wb.uniqueSheetName(name?.trim() || this.wb.nextSheetName());
      this.wb.createSheetTypes(sid, nm);
      const ids = this.wb.sheetIds();
      if (at === undefined || at >= ids.length) { this.wb.sheetList.push([sid]); this.wb.invalidate(); }
      else this.wb.insertIds(this.wb.sheetList, [sid], at, ids, '__sheets');
    });
    return sid;
  }

  renameSheet(sid: string, name: string, origin: unknown): boolean {
    const n = name.trim();
    if (!n || /[\\/?*[\]:]/.test(n) || n.length > 31) return false;
    const other = this.wb.sheetIdByName(n);
    if (other && other !== sid) return false;
    this.tx(origin, () => this.wb.meta(sid).set('name', n));
    return true;
  }

  deleteSheet(sid: string, origin: unknown): boolean {
    if (this.wb.sheetIds().length <= 1) return false;
    this.tx(origin, () => {
      this.wb.meta(sid).set('deleted', true);
      this.wb.invalidate();
      this.wb.deleteIds(this.wb.sheetList, new Set([sid]), '__sheets');
    });
    return true;
  }

  moveSheet(sid: string, to: number, origin: unknown): void {
    const ids = this.wb.sheetIds();
    const from = ids.indexOf(sid);
    if (from < 0 || from === to) return;
    this.tx(origin, () => {
      this.wb.deleteIds(this.wb.sheetList, new Set([sid]), '__sheets');
      const rest = ids.filter((s) => s !== sid);
      this.wb.insertIds(this.wb.sheetList, [sid], Math.max(0, Math.min(to, rest.length)), rest, '__sheets');
    });
  }

  setSheetColor(sid: string, color: string | null, origin: unknown): void {
    this.tx(origin, () => { if (color) this.wb.meta(sid).set('color', color); else this.wb.meta(sid).delete('color'); });
  }

  // ---- copy, paste, fill ---------------------------------------------------
  copy(sid: string, r: RangePos, cut = false): Clip {
    const n = this.clipToUsed(sid, normRange(r));
    return { sid, range: n, cells: this.snapshot(sid, n), cut };
  }

  /** Cells of a range as they are now (exact size). */
  snapshot(sid: string, n: RangePos): ClipCell[][] {
    const cells: ClipCell[][] = [];
    for (let row = n.r0; row <= n.r1; row++) {
      const line: ClipCell[] = [];
      for (let col = n.c0; col <= n.c1; col++) {
        const o = this.wb.order(sid);
        const key = cellKey(o.rowIds[row], o.colIds[col]);
        const note = this.wb.notes(sid).get(key), link = this.wb.links(sid).get(key);
        line.push({ v: this.wb.getCell(sid, row, col), st: this.wb.getStyleId(sid, row, col), ...(note ? { note } : {}), ...(link ? { link } : {}) });
      }
      cells.push(line);
    }
    return cells;
  }

  /** Converts a cell for another position: formulas shift relative refs. */
  private moveValue(fromSid: string, v: CellValue | undefined, dr: number, dc: number, toSid: string): CellValue | undefined {
    if (v === undefined || typeof v !== 'object' || !('f' in v)) return v;
    const en = decodeRefs(v.f, this.wb.idContext(fromSid));
    return this.encodeFormula(toSid, shiftFormula(en, 'en', dr, dc));
  }

  paste(sid: string, row: number, col: number, clip: Clip, origin: unknown, opts: { valuesOnly?: boolean; target?: RangePos } = {}): RangePos {
    if (opts.valuesOnly) clip = { ...clip, cut: false };
    const h = clip.cells.length, w = clip.cells[0]?.length ?? 0;
    // A target bigger than the clip is filled by repeating it (Excel).
    let rows = h, cols = w;
    if (opts.target) {
      const t = normRange(opts.target);
      const th = t.r1 - t.r0 + 1, tw = t.c1 - t.c0 + 1;
      if (th % h === 0 && tw % w === 0) { rows = th; cols = tw; }
    }
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + rows);
      this.wb.ensureCols(sid, col + cols);
      if (clip.cut && !opts.valuesOnly) {
        // Excel moves: formulas anywhere that point at the cut cells follow them,
        // and the cut cells' own content is read now (with those refs rewritten).
        const dr = row - clip.range.r0, dc = col - clip.range.c0;
        this.moveRefsForCut(clip.sid, clip.range, sid, dr, dc);
        clip = { ...clip, cells: this.snapshot(clip.sid, clip.range) };
        rows = h; cols = w;
        this.moveExtras(clip.sid, (r, c) => (r >= clip.range.r0 && r <= clip.range.r1 && c >= clip.range.c0 && c <= clip.range.c1 ? { sid, row: r + dr, col: c + dc } : null), true);
      }
      const values: { r: number; c: number; v: CellValue | undefined; st?: string; note?: NoteData; link?: string }[] = [];
      for (let i = 0; i < rows; i++) for (let j = 0; j < cols; j++) {
        const src = clip.cells[i % h][j % w];
        const dr = row + i - (clip.range.r0 + (i % h));
        const dc = col + j - (clip.range.c0 + (j % w));
        let v = src.v;
        if (opts.valuesOnly && v && typeof v === 'object' && 'f' in v) {
          const raw = this.engine.raw(clip.sid, clip.range.r0 + (i % h), clip.range.c0 + (j % w));
          v = raw === null ? undefined : raw;
        } else if (!clip.cut) v = this.moveValue(clip.sid, v, dr, dc, sid);
        else v = this.moveValue(clip.sid, v, 0, 0, sid);
        values.push({ r: row + i, c: col + j, v, st: src.st, note: clip.cut ? undefined : src.note, link: clip.cut ? undefined : src.link });
      }
      if (clip.cut) {
        for (let i = 0; i < h; i++) for (let j = 0; j < w; j++) {
          const r = clip.range.r0 + i, c = clip.range.c0 + j;
          const o = this.wb.order(clip.sid);
          const key = cellKey(o.rowIds[r], o.colIds[c]);
          this.wb.cells(clip.sid).delete(key);
          this.wb.fmt(clip.sid).delete(key);
        }
      }
      for (const x of values) {
        this.writeCell(sid, x.r, x.c, x.v);
        if (!opts.valuesOnly) {
          const o = this.wb.order(sid);
          const key = cellKey(o.rowIds[x.r], o.colIds[x.c]);
          if (x.st) this.wb.fmt(sid).set(key, x.st); else this.wb.fmt(sid).delete(key);
          if (x.note) this.wb.notes(sid).set(key, x.note);
          if (x.link) this.wb.links(sid).set(key, x.link);
        }
      }
    });
    return { r0: row, c0: col, r1: row + rows - 1, c1: col + cols - 1 };
  }

  /** Pastes plain text rows (TSV/CSV parsed) as typed input. */
  pasteText(sid: string, row: number, col: number, grid: string[][], origin: unknown, styles?: (CellStyle | undefined)[][]): RangePos {
    const parsed = grid.map((line) => line.map((t) => this.inputToValue(sid, t, 'de')));
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + grid.length);
      this.wb.ensureCols(sid, col + Math.max(1, ...grid.map((l) => l.length)));
      parsed.forEach((line, i) => line.forEach((p, j) => {
        this.writeCell(sid, row + i, col + j, p.v, p.fmt);
        const st = styles?.[i]?.[j];
        if (st) this.setStyleAt(sid, row + i, col + j, { ...this.wb.getStyle(sid, row + i, col + j), ...st });
      }));
    });
    const w = Math.max(1, ...grid.map((l) => l.length));
    return { r0: row, c0: col, r1: row + grid.length - 1, c1: col + w - 1 };
  }

  /**
   * Fill handle: extends src into the larger target (same rows or same
   * columns). Numbers and dates continue as a series, text with a number
   * counts up, month and weekday names continue, formulas shift.
   */
  fill(sid: string, src: RangePos, target: RangePos, origin: unknown): void {
    const s = normRange(src), t = normRange(target);
    const vertical = t.c0 === s.c0 && t.c1 === s.c1;
    this.tx(origin, () => {
      this.wb.ensureRows(sid, t.r1 + 1);
      this.wb.ensureCols(sid, t.c1 + 1);
      const lines = vertical ? s.c1 - s.c0 + 1 : s.r1 - s.r0 + 1;
      const len = vertical ? s.r1 - s.r0 + 1 : s.c1 - s.c0 + 1;
      const forward = vertical ? t.r1 > s.r1 : t.c1 > s.c1;
      const start = vertical ? (forward ? s.r1 + 1 : t.r0) : (forward ? s.c1 + 1 : t.c0);
      const end = vertical ? (forward ? t.r1 : s.r0 - 1) : (forward ? t.c1 : s.c0 - 1);
      for (let li = 0; li < lines; li++) {
        const at = (k: number): [number, number] => (vertical ? [s.r0 + k, s.c0 + li] : [s.r0 + li, s.c0 + k]);
        const srcVals = Array.from({ length: len }, (_, k) => this.wb.getCell(sid, ...at(k)));
        const srcSt = Array.from({ length: len }, (_, k) => this.wb.getStyleId(sid, ...at(k)));
        const isDate = len === 1 && isDateFormat(this.wb.getStyle(sid, ...at(0)).numFmt);
        const series = seriesFor(srcVals, isDate);
        for (let p = start; p <= end; p++) {
          // offset from the source block: forward 1.., backward -1..
          const off = forward ? p - (vertical ? s.r1 : s.c1) : p - (vertical ? s.r0 : s.c0);
          const k = ((forward ? off - 1 : off) % len + len) % len;
          const [sr, sc] = at(k);
          const [tr, tc] = vertical ? [p, s.c0 + li] : [s.r0 + li, p];
          let v: CellValue | undefined;
          if (series) v = series(forward ? len - 1 + off : off);
          else v = this.moveValue(sid, srcVals[k], tr - sr, tc - sc, sid);
          this.writeCell(sid, tr, tc, v);
          const o = this.wb.order(sid);
          const key = cellKey(o.rowIds[tr], o.colIds[tc]);
          if (srcSt[k]) this.wb.fmt(sid).set(key, srcSt[k]!); else this.wb.fmt(sid).delete(key);
        }
      }
    });
  }

  // ---- sort and filter -----------------------------------------------------
  sort(sid: string, r: RangePos, keys: { col: number; asc: boolean }[], hasHeader: boolean, origin: unknown): void {
    const n = this.clipToUsed(sid, normRange(r));
    const first = hasHeader ? n.r0 + 1 : n.r0;
    if (first >= n.r1) return;
    const rows = Array.from({ length: n.r1 - first + 1 }, (_, i) => first + i);
    const keyVals = rows.map((row) => keys.map((k) => this.engine.raw(sid, row, k.col)));
    const perm = rows.map((_, i) => i).sort((a, b) => {
      for (let k = 0; k < keys.length; k++) {
        const c = compareValues(keyVals[a][k], keyVals[b][k], keys[k].asc);
        if (c) return c;
      }
      return a - b;
    });
    this.tx(origin, () => {
      const snapshot = rows.map((row) => {
        const line: { v: CellValue | undefined; st?: string }[] = [];
        for (let col = n.c0; col <= n.c1; col++) line.push({ v: this.wb.getCell(sid, row, col), st: this.wb.getStyleId(sid, row, col) });
        return line;
      });
      const o = this.wb.order(sid);
      // Notes, links, sparklines and comments move with their cells (Excel).
      const rowMap = new Map<number, number>();
      perm.forEach((srcI, dstI) => { if (srcI !== dstI) rowMap.set(rows[srcI], rows[dstI]); });
      this.moveExtras(sid, (row, col) => (col >= n.c0 && col <= n.c1 && rowMap.has(row) ? { sid, row: rowMap.get(row)!, col } : null));
      perm.forEach((srcI, dstI) => {
        if (srcI === dstI) return;
        const line = snapshot[srcI];
        const dr = dstI - srcI;
        line.forEach((cell, j) => {
          const row = rows[dstI], col = n.c0 + j;
          this.writeCell(sid, row, col, this.moveValue(sid, cell.v, dr, 0, sid));
          const key = cellKey(o.rowIds[row], o.colIds[col]);
          if (cell.st) this.wb.fmt(sid).set(key, cell.st); else this.wb.fmt(sid).delete(key);
        });
      });
    });
  }

  setFilter(sid: string, r: RangePos | null, origin: unknown): void {
    this.tx(origin, () => {
      const f = this.wb.filter(sid);
      f.clear();
      if (r) f.set('range', this.wb.toIdRange(sid, normRange(r)));
    });
  }

  setFilterCriteria(sid: string, col: number, crit: FilterCriteria | null, origin: unknown): void {
    this.tx(origin, () => {
      const colId = this.wb.order(sid).colIds[col];
      const f = this.wb.filter(sid);
      if (!crit || (!crit.hidden?.length && crit.op === undefined)) f.delete('c:' + colId);
      else f.set('c:' + colId, crit);
    });
  }

  filterRange(sid: string): RangePos | null {
    const r = this.wb.filter(sid).get('range') as IdRange | undefined;
    return r ? this.wb.fromIdRange(sid, r) : null;
  }

  /** Rows hidden by the filter (data rows only, header stays). */
  filteredRows(sid: string): Set<number> {
    const out = new Set<number>();
    const range = this.filterRange(sid);
    if (!range) return out;
    const f = this.wb.filter(sid);
    const o = this.wb.order(sid);
    const crits: [number, FilterCriteria][] = [];
    for (const [k, v] of f) {
      if (!k.startsWith('c:')) continue;
      const ci = o.colIdx.get(k.slice(2));
      if (ci !== undefined) crits.push([ci, v as FilterCriteria]);
    }
    if (!crits.length) return out;
    for (let row = range.r0 + 1; row <= range.r1; row++) {
      for (const [ci, c] of crits) {
        const shown = this.engine.formatted(sid, row, ci);
        if (c.hidden?.includes(shown)) { out.add(row); break; }
        if (c.op) {
          const raw = this.engine.raw(sid, row, ci);
          const val = c.value;
          let ok = true;
          if (c.op === 'contains') ok = shown.toLowerCase().includes(String(val ?? '').toLowerCase());
          else if (c.op === 'eq') ok = String(raw) === String(val) || shown === String(val);
          else if (typeof raw === 'number') ok = c.op === 'gt' ? raw > Number(val) : raw < Number(val);
          else ok = false;
          if (!ok) { out.add(row); break; }
        }
      }
    }
    return out;
  }

  /** Distinct shown values of a column inside the filter range. */
  filterValues(sid: string, col: number): string[] {
    const range = this.filterRange(sid);
    if (!range) return [];
    const set = new Set<string>();
    for (let row = range.r0 + 1; row <= range.r1; row++) set.add(this.engine.formatted(sid, row, col));
    return [...set].sort((a, b) => a.localeCompare(b, 'de', { numeric: true }));
  }

  // ---- rules, charts, names ------------------------------------------------
  addConditionalFormat(sid: string, r: RangePos, rule: Omit<CfRule, 'id' | 'range' | 'priority'> & Partial<Pick<CfRule, 'priority'>>, origin: unknown): string {
    const id = newId('cf');
    this.tx(origin, () => {
      const range = this.wb.toIdRange(sid, normRange(r));
      const priority = rule.priority ?? this.wb.cf(sid).size;
      this.wb.cf(sid).set(id, { ...(rule as CfRule), id, range, priority });
    });
    return id;
  }

  removeConditionalFormats(sid: string, r: RangePos | null, origin: unknown): void {
    this.tx(origin, () => {
      for (const [k, v] of this.wb.cf(sid)) {
        const p = this.wb.fromIdRange(sid, v.range);
        if (!r || !p || (p.r1 >= r.r0 && p.r0 <= r.r1 && p.c1 >= r.c0 && p.c0 <= r.c1)) this.wb.cf(sid).delete(k);
      }
    });
  }

  addValidation(sid: string, r: RangePos, rule: Omit<ValidationRule, 'id' | 'range'>, origin: unknown): string {
    const id = newId('dv');
    this.tx(origin, () => {
      const range = this.wb.toIdRange(sid, normRange(r));
      // Rules that cover the same cells are replaced.
      for (const [k, v] of this.wb.validation(sid)) {
        const p = this.wb.fromIdRange(sid, v.range);
        const n = normRange(r);
        if (p && p.r0 >= n.r0 && p.r1 <= n.r1 && p.c0 >= n.c0 && p.c1 <= n.c1) this.wb.validation(sid).delete(k);
      }
      this.wb.validation(sid).set(id, { ...rule, id, range });
    });
    return id;
  }

  validationAt(sid: string, row: number, col: number): ValidationRule | undefined {
    for (const v of this.wb.validation(sid).values()) {
      const p = this.wb.fromIdRange(sid, v.range);
      if (p && row >= p.r0 && row <= p.r1 && col >= p.c0 && col <= p.c1) return v;
    }
    return undefined;
  }

  validationItems(sid: string, rule: ValidationRule): string[] {
    if (rule.items) return rule.items;
    if (rule.source) {
      const p = this.wb.fromIdRange(rule.source.sheet, rule.source.range);
      if (!p) return [];
      const out: string[] = [];
      for (let row = p.r0; row <= p.r1; row++) for (let col = p.c0; col <= p.c1; col++) {
        const s = this.engine.formatted(rule.source.sheet, row, col);
        if (s) out.push(s);
      }
      return out;
    }
    void sid;
    return [];
  }

  /** Checks typed input against the rule of the cell. Returns a German message (input is refused) or null. */
  checkValidation(sid: string, row: number, col: number, text: string): string | null {
    const rule = this.validationAt(sid, row, col);
    if (!rule || !rule.strict || text === '') return null;
    return this.validationProblem(sid, rule, text, row, col);
  }

  /** Why a value breaks a rule (German), or null. */
  validationProblem(sid: string, rule: ValidationRule, text: string, row?: number, col?: number): string | null {
    const own = rule.errorText;
    if (rule.kind === 'list') {
      const items = this.validationItems(sid, rule);
      return items.some((x) => x.toLowerCase() === text.toLowerCase()) ? null : own ?? `Ungültiger Wert. Erlaubt: ${items.join(', ')}`;
    }
    if (rule.kind === 'custom') {
      if (!rule.formula || row === undefined || col === undefined) return null;
      const p = this.wb.fromIdRange(sid, rule.range);
      if (!p) return null;
      const f = shiftFormula(rule.formula.startsWith('=') ? rule.formula : '=' + rule.formula, 'en', row - p.r0, col - p.c0);
      const res = this.engine.evaluateFormula(sid, f);
      return res.raw === true ? null : own ?? 'Der Wert erfüllt die Regel nicht.';
    }
    const parsed = this.engine.parseInput(text, 'de');
    const v = parsed.value;
    if (rule.kind === 'checkbox') return typeof v === 'boolean' ? null : own ?? 'Erlaubt sind nur WAHR und FALSCH (Kontrollkästchen).';
    if (rule.kind === 'textLength') {
      const len = text.length;
      return compareOk(rule.op ?? 'between', len, rule.min, rule.max) ? null : own ?? `Die Textlänge muss ${opText(rule.op ?? 'between', rule.min, rule.max, (n) => String(n))} sein.`;
    }
    if (typeof v !== 'number') return own ?? (rule.kind === 'date' ? 'Bitte ein Datum eingeben.' : 'Bitte eine Zahl eingeben.');
    if (rule.kind === 'whole' && !Number.isInteger(v)) return own ?? 'Bitte eine ganze Zahl eingeben.';
    const fmt = (n: number) => (rule.kind === 'date' ? serialText(n) : numberToInput(n));
    const op = rule.op ?? (rule.min !== undefined && rule.max === undefined ? 'ge' : rule.max !== undefined && rule.min === undefined ? 'le' : 'between');
    if (!compareOk(op, v, rule.min, rule.max)) {
      if (own) return own;
      if (op === 'between' && rule.min !== undefined && v < rule.min) return `Die Zahl muss mindestens ${fmt(rule.min)} sein.`;
      if (op === 'between' && rule.max !== undefined && v > rule.max) return `Die Zahl darf höchstens ${fmt(rule.max)} sein.`;
      return `Der Wert muss ${opText(op, rule.min, rule.max, fmt)} sein.`;
    }
    return null;
  }

  /** Cells that break their (warning-only or custom) rule get a red mark. */
  isInvalid(sid: string, row: number, col: number): boolean {
    const rule = this.validationAt(sid, row, col);
    if (!rule) return false;
    const v = this.wb.getCell(sid, row, col);
    if (v === undefined || v === '') return false;
    if (rule.kind === 'checkbox') return typeof this.engine.raw(sid, row, col) !== 'boolean';
    const text = rule.kind === 'list' || rule.kind === 'textLength' ? this.engine.formatted(sid, row, col) : this.editText(sid, row, col);
    return this.validationProblem(sid, rule, text, row, col) !== null;
  }

  /** Checkbox cells (data validation kind checkbox). */
  isCheckbox(sid: string, row: number, col: number): boolean {
    return this.validationAt(sid, row, col)?.kind === 'checkbox';
  }

  /** Turns the cells of a range into checkboxes (empty cells become FALSE). */
  insertCheckboxes(sid: string, r: RangePos, origin: unknown): void {
    const n = this.clipToUsed(sid, normRange(r));
    this.tx(origin, () => {
      this.addValidation(sid, n, { kind: 'checkbox', strict: true }, origin);
      for (let row = n.r0; row <= Math.min(n.r1, n.r0 + 9999); row++) for (let col = n.c0; col <= n.c1; col++) {
        const v = this.wb.getCell(sid, row, col);
        if (v === undefined || v === '') this.writeCell(sid, row, col, false);
        else if (typeof v !== 'boolean' && typeof v !== 'object') this.writeCell(sid, row, col, v === 1 || v === 'TRUE' || v === 'WAHR' || v === 'x');
      }
    });
  }

  toggleCheckbox(sid: string, row: number, col: number, origin: unknown): void {
    const v = this.engine.raw(sid, row, col);
    this.tx(origin, () => this.writeCell(sid, row, col, !(v === true)));
  }

  removeValidation(sid: string, r: RangePos, origin: unknown): void {
    const n = normRange(r);
    this.tx(origin, () => {
      for (const [k, v] of this.wb.validation(sid)) {
        const p = this.wb.fromIdRange(sid, v.range);
        if (!p || (p.r1 >= n.r0 && p.r0 <= n.r1 && p.c1 >= n.c0 && p.c0 <= n.c1)) this.wb.validation(sid).delete(k);
      }
    });
  }

  addChart(sid: string, spec: Omit<ChartSpec, 'id' | 'range' | 'anchor'> & { range: RangePos; at: { row: number; col: number } }, origin: unknown): string {
    const id = newId('ch');
    this.tx(origin, () => {
      const dataSid = spec.dataSheet && spec.dataSheet !== sid ? spec.dataSheet : undefined;
      const range = this.wb.toIdRange(dataSid ?? sid, normRange(spec.range));
      this.wb.ensureRows(sid, spec.at.row + 1);
      this.wb.ensureCols(sid, spec.at.col + 1);
      const o = this.wb.order(sid);
      const chart: ChartSpec = {
        id, type: spec.type, title: spec.title, range, w: spec.w, h: spec.h, ...(dataSid ? { dataSheet: dataSid } : {}),
        anchor: { row: o.rowIds[spec.at.row], col: o.colIds[spec.at.col], dx: 0, dy: 0 },
      };
      this.wb.charts(sid).set(id, chart);
    });
    return id;
  }

  updateChart(sid: string, id: string, patch: Partial<ChartSpec>, origin: unknown): void {
    this.tx(origin, () => {
      const c = this.wb.charts(sid).get(id);
      if (c) this.wb.charts(sid).set(id, { ...c, ...patch });
    });
  }

  deleteChart(sid: string, id: string, origin: unknown): void {
    this.tx(origin, () => this.wb.charts(sid).delete(id));
  }

  defineName(name: string, refText: string, sid: string, origin: unknown, lang: Lang = 'de'): boolean {
    if (!/^[A-Za-z_\u00C0-\u024F][A-Za-z0-9_.\u00C0-\u024F]*$/.test(name) || /^[A-Za-z]{1,3}\d+$/.test(name)) return false;
    let en = translate(refText.startsWith('=') ? refText : '=' + refText, lang, 'en');
    // Names always carry a sheet: qualify refs without one with the given sheet.
    const refs = findRefs(en, 'en');
    let out = '', pos = 0;
    for (const r of refs) {
      out += en.slice(pos, r.start) + refToA1({ ...r, sheet: r.sheet ?? this.wb.sheetName(sid) });
      pos = r.end;
    }
    en = out + en.slice(pos);
    this.tx(origin, () => this.wb.names.set(name, { ref: encodeRefs(en, this.wb.idContext(sid)) }));
    return true;
  }

  // ---- find and replace ------------------------------------------------------
  find(query: string, opts: { sheet?: string; matchCase?: boolean; whole?: boolean; formulas?: boolean } = {}): { sid: string; row: number; col: number }[] {
    if (!query) return [];
    const q = opts.matchCase ? query : query.toLowerCase();
    const out: { sid: string; row: number; col: number }[] = [];
    for (const sid of opts.sheet ? [opts.sheet] : this.wb.sheetIds()) {
      const o = this.wb.order(sid);
      for (const key of this.wb.cells(sid).keys()) {
        const [r, c] = splitKey(key);
        const row = o.rowIdx.get(r), col = o.colIdx.get(c);
        if (row === undefined || col === undefined) continue;
        let text = opts.formulas ? this.editText(sid, row, col) : this.engine.formatted(sid, row, col);
        if (!opts.matchCase) text = text.toLowerCase();
        if (opts.whole ? text === q : text.includes(q)) out.push({ sid, row, col });
      }
    }
    const sheetOrder = this.wb.sheetIds();
    return out.sort((a, b) => sheetOrder.indexOf(a.sid) - sheetOrder.indexOf(b.sid) || a.row - b.row || a.col - b.col);
  }

  replace(query: string, replacement: string, origin: unknown, opts: { sheet?: string; matchCase?: boolean; whole?: boolean; only?: { sid: string; row: number; col: number } } = {}): number {
    const hits = opts.only ? [opts.only] : this.find(query, { ...opts, formulas: true });
    let n = 0;
    const re = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), opts.matchCase ? 'g' : 'gi');
    const writes: { sid: string; row: number; col: number; text: string }[] = [];
    for (const h of hits) {
      const cur = this.editText(h.sid, h.row, h.col);
      const next = opts.whole ? (re.test(cur) && cur.length === query.length ? replacement : cur) : cur.replace(re, replacement);
      if (next !== cur) { writes.push({ ...h, text: next }); n++; }
    }
    const parsed = writes.map((w) => ({ ...w, p: this.inputToValue(w.sid, w.text, 'de') }));
    this.tx(origin, () => parsed.forEach((w) => this.writeCell(w.sid, w.row, w.col, w.p.v, w.p.fmt)));
    return n;
  }


  // ---- moving references and cell extras -------------------------------------
  /**
   * Cut + paste: every reference (formulas on all sheets, named ranges) that
   * lies fully inside the cut range moves to the target, like Excel.
   */
  private moveRefsForCut(srcSid: string, src: RangePos, dstSid: string, dr: number, dc: number): void {
    const so = this.wb.order(srcSid);
    this.wb.ensureRows(dstSid, src.r1 + dr + 1);
    this.wb.ensureCols(dstSid, src.c1 + dc + 1);
    const dO = this.wb.order(dstSid);
    const inside = (rowId: string, colId: string) => {
      const r = so.rowIdx.get(rowId.replace(/^\$/, '')), c = so.colIdx.get(colId.replace(/^\$/, ''));
      return r !== undefined && c !== undefined && r >= src.r0 && r <= src.r1 && c >= src.c0 && c <= src.c1 ? { r, c } : null;
    };
    const rewrite = (enc: string, formulaSid: string): string => {
      const refs = encodedRefs(enc);
      if (!refs.length) return enc;
      let out = '', pos = 0;
      for (let i = 0; i < refs.length; i++) {
        const a = refs[i];
        const b = refs[i + 1] && enc.slice(a.end, refs[i + 1].start) === ':' ? refs[i + 1] : undefined;
        const refSid = a.sid ?? formulaSid;
        if (refSid !== srcSid || a.col.startsWith('#') || a.row.startsWith('#')) { if (b) i++; continue; }
        const ia = inside(a.row, a.col);
        const ib = b && !b.col.startsWith('#') && !b.row.startsWith('#') ? inside(b.row, b.col) : null;
        if (!ia || (b && !ib)) { if (b) i++; continue; }
        const part = (ref: typeof a, p: { r: number; c: number }, withSheet: boolean) => {
          const absC = ref.col.startsWith('$') ? '$' : '', absR = ref.row.startsWith('$') ? '$' : '';
          const pre = withSheet && (ref.sid !== undefined || dstSid !== formulaSid) ? dstSid + '!' : '';
          return '\u27E6' + pre + absC + dO.colIds[p.c + dc] + ',' + absR + dO.rowIds[p.r + dr] + '\u27E7';
        };
        out += enc.slice(pos, a.start) + part(a, ia, true);
        pos = a.end;
        if (b && ib) {
          out += enc.slice(pos, b.start) + part(b, ib, false);
          pos = b.end;
          i++;
        }
      }
      return out + enc.slice(pos);
    };
    for (const fsid of this.wb.sheetIds()) {
      const cells = this.wb.cells(fsid);
      for (const [key, v] of cells) {
        if (typeof v !== 'object' || !('f' in v)) continue;
        const nf = rewrite(v.f, fsid);
        if (nf !== v.f) cells.set(key, { f: nf });
      }
    }
    const first = this.wb.sheetIds()[0];
    for (const [name, def] of this.wb.names) {
      const nf = rewrite(def.ref, first);
      if (nf !== def.ref) this.wb.names.set(name, { ref: nf });
    }
  }

  /**
   * Moves notes, links, sparklines and comment anchors: map(row, col) gives
   * the new place or null (stays). With cut, the source keys are removed.
   */
  private moveExtras(sid: string, map: (row: number, col: number) => { sid: string; row: number; col: number } | null, cut = false): void {
    const o = this.wb.order(sid);
    const pos = (key: string) => { const [r, c] = splitKey(key); return { row: o.rowIdx.get(r), col: o.colIdx.get(c) }; };
    for (const m of [this.wb.notes(sid), this.wb.links(sid), this.wb.sparklines(sid)] as Y.Map<unknown>[]) {
      const moves: [string, unknown, { sid: string; row: number; col: number }][] = [];
      for (const [key, v] of m) {
        const p = pos(key);
        if (p.row === undefined || p.col === undefined) continue;
        const to = map(p.row, p.col);
        if (to) moves.push([key, v, to]);
      }
      for (const [key] of moves) m.delete(key);
      const name = this.wb.typeName(m as Y.AbstractType<unknown>)!.split(':')[0];
      for (const [, v, to] of moves) {
        this.wb.ensureRows(to.sid, to.row + 1);
        this.wb.ensureCols(to.sid, to.col + 1);
        const t = this.wb.order(to.sid);
        (this.wb.doc.getMap(name + ':' + to.sid) as Y.Map<unknown>).set(cellKey(t.rowIds[to.row], t.colIds[to.col]), v);
      }
    }
    for (const [id, c] of [...this.wb.comments(sid)]) {
      const r = o.rowIdx.get(c.row), cc = o.colIdx.get(c.col);
      if (r === undefined || cc === undefined) continue;
      const to = map(r, cc);
      if (!to) continue;
      this.wb.ensureRows(to.sid, to.row + 1);
      this.wb.ensureCols(to.sid, to.col + 1);
      const t = this.wb.order(to.sid);
      const moved = { ...c, row: t.rowIds[to.row], col: t.colIds[to.col] };
      if (to.sid === sid) this.wb.comments(sid).set(id, moved);
      else {
        // Another sheet: the thread, its replies and state move together.
        const st = this.wb.commentState(sid).get(id);
        const reps = [...this.wb.replies(sid).entries()].filter(([, x]) => x.thread === id);
        this.dropComment(sid, id);
        this.wb.comments(to.sid).set(id, moved);
        if (st) this.wb.commentState(to.sid).set(id, st);
        for (const [rid, x] of reps) this.wb.replies(to.sid).set(rid, x);
      }
    }
    void cut;
  }

  // ---- comments (threads) and notes --------------------------------------------
  private dropComment(sid: string, id: string): void {
    this.wb.comments(sid).delete(id);
    this.wb.commentState(sid).delete(id);
    for (const [rid, r] of [...this.wb.replies(sid).entries()]) if (r.thread === id) this.wb.replies(sid).delete(rid);
  }

  addComment(sid: string, row: number, col: number, user: CommentUser, text: string, origin: unknown, opts: { id?: string; createdAt?: number; known?: string[] } = {}): string {
    const t = text.trim();
    if (!t) throw new Error('Der Kommentar ist leer.');
    const id = opts.id ?? newId('k');
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + 1);
      this.wb.ensureCols(sid, col + 1);
      const o = this.wb.order(sid);
      this.wb.comments(sid).set(id, {
        id, row: o.rowIds[row], col: o.colIds[col], authorId: user.id, author: user.name, color: user.color, text: t,
        mentions: parseMentions(t, opts.known), createdAt: opts.createdAt ?? Date.now(),
      });
    });
    return id;
  }

  /** Sheet of a comment thread. */
  commentSheet(id: string): string | undefined {
    return this.wb.sheetIds().find((s) => this.wb.comments(s).has(id));
  }

  replyComment(id: string, user: CommentUser, text: string, origin: unknown, known?: string[]): string {
    const sid = this.commentSheet(id);
    if (!sid) throw new Error('Kommentar nicht gefunden.');
    const t = text.trim();
    if (!t) throw new Error('Die Antwort ist leer.');
    const rid = newId('kr');
    this.tx(origin, () => {
      this.wb.replies(sid).set(rid, { id: rid, thread: id, authorId: user.id, author: user.name, color: user.color, text: t, mentions: parseMentions(t, known), createdAt: Date.now() });
      // A reply opens a resolved thread again (Google, Excel).
      const st = this.wb.commentState(sid).get(id);
      if (st?.resolved) this.wb.commentState(sid).set(id, { resolved: false, resolvedBy: null, at: Date.now() });
    });
    return rid;
  }

  setCommentResolved(id: string, resolved: boolean, by: string | null, origin: unknown): void {
    const sid = this.commentSheet(id);
    if (!sid) throw new Error('Kommentar nicht gefunden.');
    this.tx(origin, () => this.wb.commentState(sid).set(id, { resolved, resolvedBy: resolved ? by : null, at: Date.now() }));
  }

  editComment(id: string, text: string, origin: unknown, known?: string[]): void {
    const sid = this.commentSheet(id);
    const c = sid ? this.wb.comments(sid).get(id) : undefined;
    if (!sid || !c) throw new Error('Kommentar nicht gefunden.');
    this.tx(origin, () => this.wb.comments(sid).set(id, { ...c, text: text.trim(), mentions: parseMentions(text, known) }));
  }

  deleteComment(id: string, origin: unknown): void {
    const sid = this.commentSheet(id);
    if (!sid) return;
    this.tx(origin, () => this.dropComment(sid, id));
  }

  /** All threads (every sheet, or one), oldest first, at their current positions. */
  listComments(only?: string): SheetComment[] {
    const out: SheetComment[] = [];
    for (const sid of only ? [only] : this.wb.sheetIds()) {
      const o = this.wb.order(sid);
      const replies = new Map<string, CommentReplyData[]>();
      for (const r of this.wb.replies(sid).values()) {
        const l = replies.get(r.thread) ?? [];
        l.push(r);
        replies.set(r.thread, l);
      }
      for (const c of this.wb.comments(sid).values()) {
        const row = o.rowIdx.get(c.row), col = o.colIdx.get(c.col);
        const anchored = row !== undefined && col !== undefined;
        const st = this.wb.commentState(sid).get(c.id);
        out.push({
          id: c.id, sid, row: row ?? -1, col: col ?? -1, anchored,
          quote: anchored ? quoteSheet(this.wb.sheetName(sid)) + '!' + colName(col!) + (row! + 1) : '#BEZUG!',
          authorId: c.authorId, author: c.author, color: c.color, text: c.text, mentions: c.mentions ?? [], createdAt: c.createdAt,
          resolved: !!st?.resolved, resolvedBy: st?.resolvedBy ?? null,
          replies: (replies.get(c.id) ?? []).sort((a, b) => a.createdAt - b.createdAt || (a.id < b.id ? -1 : 1)),
        });
      }
    }
    return out.sort((a, b) => a.createdAt - b.createdAt || (a.id < b.id ? -1 : 1));
  }

  commentsAt(sid: string, row: number, col: number): SheetComment[] {
    return this.listComments(sid).filter((c) => c.row === row && c.col === col);
  }

  setNote(sid: string, row: number, col: number, text: string | null, user: CommentUser, origin: unknown): void {
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + 1);
      this.wb.ensureCols(sid, col + 1);
      const o = this.wb.order(sid);
      const key = cellKey(o.rowIds[row], o.colIds[col]);
      if (!text?.trim()) this.wb.notes(sid).delete(key);
      else this.wb.notes(sid).set(key, { text: text.trim(), authorId: user.id, author: user.name, createdAt: Date.now() });
    });
  }

  private keyAt(sid: string, row: number, col: number): string | null {
    const o = this.wb.order(sid);
    const r = o.rowIds[row], c = o.colIds[col];
    return r === undefined || c === undefined ? null : cellKey(r, c);
  }

  noteAt(sid: string, row: number, col: number): NoteData | undefined {
    const k = this.keyAt(sid, row, col);
    return k ? this.wb.notes(sid).get(k) : undefined;
  }

  // ---- links ---------------------------------------------------------------------
  /** Sets (or with url null removes) a hyperlink on every cell of a range; text fills empty cells. */
  setLink(sid: string, r: RangePos, url: string | null, origin: unknown, text?: string): void {
    const n = normRange(r);
    const clean = url ? normalizeUrl(url) : null;
    if (url && !clean) throw new Error('Ungültige Adresse. Erlaubt: http(s)://, mailto:, tel: oder ein Bezug wie #Blatt!A1.');
    this.tx(origin, () => {
      this.wb.ensureRows(sid, n.r1 + 1);
      this.wb.ensureCols(sid, n.c1 + 1);
      const o = this.wb.order(sid);
      for (let row = n.r0; row <= Math.min(n.r1, n.r0 + 999); row++) for (let col = n.c0; col <= Math.min(n.c1, n.c0 + 99); col++) {
        const key = cellKey(o.rowIds[row], o.colIds[col]);
        if (!clean) { this.wb.links(sid).delete(key); continue; }
        this.wb.links(sid).set(key, clean);
        const cur = this.wb.cells(sid).get(key);
        if ((cur === undefined || cur === '') ) this.wb.cells(sid).set(key, text?.trim() || clean.replace(/^mailto:|^tel:/, ''));
        else if (text?.trim() && row === n.r0 && col === n.c0) this.wb.cells(sid).set(key, text.trim());
      }
    });
  }

  linkAt(sid: string, row: number, col: number): string | undefined {
    const k = this.keyAt(sid, row, col);
    return k ? this.wb.links(sid).get(k) : undefined;
  }

  // ---- images and shapes -----------------------------------------------------------
  addImage(sid: string, spec: Omit<ImageSpec, 'id' | 'anchor'> & { at: { row: number; col: number } }, origin: unknown): string {
    const id = newId('im');
    this.tx(origin, () => {
      this.wb.ensureRows(sid, spec.at.row + 1);
      this.wb.ensureCols(sid, spec.at.col + 1);
      const o = this.wb.order(sid);
      const { at, ...rest } = spec;
      this.wb.images(sid).set(id, JSON.parse(JSON.stringify({ ...rest, id, anchor: { row: o.rowIds[at.row], col: o.colIds[at.col], dx: 0, dy: 0 } })));
    });
    return id;
  }

  updateImage(sid: string, id: string, patch: Partial<ImageSpec>, origin: unknown): void {
    this.tx(origin, () => { const c = this.wb.images(sid).get(id); if (c) this.wb.images(sid).set(id, { ...c, ...patch }); });
  }

  deleteImage(sid: string, id: string, origin: unknown): void {
    this.tx(origin, () => this.wb.images(sid).delete(id));
  }

  // ---- pivot tables ----------------------------------------------------------------
  addPivot(sid: string, spec: { sourceSid: string; range: RangePos; at: { row: number; col: number }; rows: number[]; cols: number[]; values: { col: number; agg: PivotAgg }[]; filters?: { col: number; hidden: string[] }[]; name?: string }, origin: unknown): string {
    const id = newId('pv');
    const src = normRange(spec.range);
    if (src.r1 <= src.r0) throw new Error('Die Quelle braucht eine Kopfzeile und mindestens eine Datenzeile.');
    const inSrc = (c: number) => { if (c < src.c0 || c > src.c1) throw new Error(`Spalte ${colName(c)} liegt nicht in der Quelle.`); return c; };
    this.tx(origin, () => {
      const so = this.wb.order(spec.sourceSid);
      const ids = (cols: number[]) => cols.map((c) => so.colIds[inSrc(c)]);
      const firstVal = spec.values[0];
      const numFmt = firstVal ? this.wb.getStyle(spec.sourceSid, src.r0 + 1, firstVal.col).numFmt : undefined;
      this.wb.ensureRows(sid, spec.at.row + 1);
      this.wb.ensureCols(sid, spec.at.col + 1);
      const o = this.wb.order(sid);
      const p: PivotSpec = {
        id, ...(spec.name ? { name: spec.name } : {}),
        source: { sheet: spec.sourceSid, range: this.wb.toIdRange(spec.sourceSid, src) },
        anchor: { row: o.rowIds[spec.at.row], col: o.colIds[spec.at.col] },
        rows: ids(spec.rows), cols: ids(spec.cols),
        values: spec.values.map((v) => ({ col: so.colIds[inSrc(v.col)], agg: v.agg })),
        filters: (spec.filters ?? []).map((f) => ({ col: so.colIds[inSrc(f.col)], hidden: f.hidden })),
        ...(numFmt ? { numFmt } : {}),
      };
      this.wb.pivots(sid).set(id, p);
    });
    return id;
  }

  updatePivot(sid: string, id: string, patch: Partial<PivotSpec>, origin: unknown): void {
    this.tx(origin, () => { const p = this.wb.pivots(sid).get(id); if (p) this.wb.pivots(sid).set(id, { ...p, ...patch }); });
  }

  deletePivot(sid: string, id: string, origin: unknown): void {
    this.tx(origin, () => this.wb.pivots(sid).delete(id));
  }

  /** The pivot table whose output contains a cell. */
  pivotAt(sid: string, row: number, col: number): PivotSpec | undefined {
    const a = (this.engine.pivotAreas.get(sid) ?? []).find((x) => row >= x.r0 && row <= x.r1 && col >= x.c0 && col <= x.c1);
    return a ? this.wb.pivots(sid).get(a.id) : undefined;
  }

  // ---- protection (client-side) ------------------------------------------------------
  addProtection(sid: string, r: RangePos | null, rule: Omit<ProtectionRule, 'id' | 'range'>, origin: unknown): string {
    const id = newId('pr');
    this.tx(origin, () => this.wb.protection(sid).set(id, JSON.parse(JSON.stringify({ ...rule, id, ...(r ? { range: this.wb.toIdRange(sid, normRange(r)) } : {}) }))));
    return id;
  }

  removeProtection(sid: string, id: string, origin: unknown): void {
    this.tx(origin, () => this.wb.protection(sid).delete(id));
  }

  /** Rules that cover a cell (sheet rules too). */
  protectionAt(sid: string, row: number, col: number): ProtectionRule[] {
    const out: ProtectionRule[] = [];
    for (const p of this.wb.protection(sid).values()) {
      if (!p.range) {
        // Cells formatted as unlocked stay editable on a protected sheet (Excel).
        if (this.wb.getStyle(sid, row, col).protection?.locked === false) continue;
        out.push(p);
        continue;
      }
      const q = this.wb.fromIdRange(sid, p.range);
      if (q && row >= q.r0 && row <= q.r1 && col >= q.c0 && col <= q.c1) out.push(p);
    }
    return out;
  }

  /** May this user change the cell? Returns the blocking rule otherwise. */
  canEditCell(sid: string, row: number, col: number, userId: string): { ok: boolean; rule?: ProtectionRule; warn?: boolean } {
    for (const p of this.protectionAt(sid, row, col)) {
      if (p.owner === userId || p.editors.includes(userId)) continue;
      return { ok: !!p.warnOnly, rule: p, warn: p.warnOnly };
    }
    return { ok: true };
  }

  /** Who may edit a cell (names), for the hint. */
  editorsText(p: ProtectionRule): string {
    const names = [p.ownerName, ...p.editors.filter((e) => e !== p.owner).map((e) => p.editorNames?.[e] ?? e)];
    return names.join(', ');
  }

  // ---- groups (outline) --------------------------------------------------------------
  group(sid: string, kind: 'row' | 'col', from: number, to: number, origin: unknown): string {
    const id = newId('g');
    this.tx(origin, () => {
      const o = this.wb.order(sid);
      const list = kind === 'row' ? o.rowIds : o.colIds;
      this.wb.groups(sid).set(id, { id, kind, a: list[Math.min(from, to)], b: list[Math.max(from, to)] });
    });
    return id;
  }

  /** Removes groups that lie inside [from, to] (innermost first like Excel: all of them). */
  ungroup(sid: string, kind: 'row' | 'col', from: number, to: number, origin: unknown): number {
    let n = 0;
    this.tx(origin, () => {
      for (const g of this.groupList(sid, kind)) {
        if (g.r0 >= Math.min(from, to) && g.r1 <= Math.max(from, to)) { this.wb.groups(sid).delete(g.id); n++; }
      }
    });
    return n;
  }

  setGroupCollapsed(sid: string, id: string, collapsed: boolean, origin: unknown): void {
    this.tx(origin, () => { const g = this.wb.groups(sid).get(id); if (g) this.wb.groups(sid).set(id, { ...g, collapsed }); });
  }

  /** Groups at current positions with their nesting level (1 = outermost). */
  groupList(sid: string, kind: 'row' | 'col'): { id: string; r0: number; r1: number; level: number; collapsed: boolean }[] {
    const o = this.wb.order(sid);
    const idx = kind === 'row' ? o.rowIdx : o.colIdx;
    const out: { id: string; r0: number; r1: number; level: number; collapsed: boolean }[] = [];
    for (const g of this.wb.groups(sid).values()) {
      if (g.kind !== kind) continue;
      const a = idx.get(g.a), b = idx.get(g.b);
      if (a === undefined || b === undefined) continue;
      out.push({ id: g.id, r0: Math.min(a, b), r1: Math.max(a, b), level: 1, collapsed: !!g.collapsed });
    }
    out.sort((x, y) => x.r0 - y.r0 || y.r1 - x.r1);
    for (const g of out) g.level = 1 + out.filter((h) => h !== g && h.r0 <= g.r0 && h.r1 >= g.r1 && !(h.r0 === g.r0 && h.r1 === g.r1 && h.id > g.id)).length;
    return out;
  }

  /** Lines hidden by collapsed groups. */
  collapsedLines(sid: string, kind: 'row' | 'col'): Set<number> {
    const out = new Set<number>();
    if (!this.wb.groups(sid).size) return out;
    for (const g of this.groupList(sid, kind)) if (g.collapsed) for (let i = g.r0; i <= g.r1; i++) out.add(i);
    return out;
  }

  // ---- banding (alternating colours) -----------------------------------------------
  addBanding(sid: string, r: RangePos, colors: { header?: string; odd: string; even: string }, origin: unknown, headerRow = true): string {
    const id = newId('b');
    this.tx(origin, () => {
      const n = normRange(r);
      for (const [k, b] of this.wb.bands(sid)) {
        const p = this.wb.fromIdRange(sid, b.range);
        if (!p || (p.r1 >= n.r0 && p.r0 <= n.r1 && p.c1 >= n.c0 && p.c0 <= n.c1)) this.wb.bands(sid).delete(k);
      }
      this.wb.bands(sid).set(id, JSON.parse(JSON.stringify({ id, range: this.wb.toIdRange(sid, n), ...colors, headerRow })));
    });
    return id;
  }

  removeBanding(sid: string, r: RangePos | null, origin: unknown): void {
    this.tx(origin, () => {
      for (const [k, b] of this.wb.bands(sid)) {
        const p = this.wb.fromIdRange(sid, b.range);
        if (!r || !p || (p.r1 >= r.r0 && p.r0 <= r.r1 && p.c1 >= r.c0 && p.c0 <= r.c1)) this.wb.bands(sid).delete(k);
      }
    });
  }

  /** Fill colour from banding (cells without their own fill). */
  bandFill(sid: string, row: number, col: number, list?: { p: RangePos; b: BandSpec }[]): string | undefined {
    const bands = list ?? this.bandAreas(sid);
    for (const { p, b } of bands) {
      if (row < p.r0 || row > p.r1 || col < p.c0 || col > p.c1) continue;
      if (b.headerRow !== false && row === p.r0) return b.header ?? b.odd;
      const k = row - p.r0 - (b.headerRow !== false ? 1 : 0);
      return k % 2 === 0 ? b.odd : b.even;
    }
    return undefined;
  }

  bandAreas(sid: string): { p: RangePos; b: BandSpec }[] {
    const out: { p: RangePos; b: BandSpec }[] = [];
    for (const b of this.wb.bands(sid).values()) { const p = this.wb.fromIdRange(sid, b.range); if (p) out.push({ p, b }); }
    return out;
  }

  // ---- sparklines -----------------------------------------------------------------------
  setSparkline(sid: string, row: number, col: number, spec: { type: SparklineSpec['type']; sourceSid: string; range: RangePos; color?: string } | null, origin: unknown): void {
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + 1);
      this.wb.ensureCols(sid, col + 1);
      const o = this.wb.order(sid);
      const key = cellKey(o.rowIds[row], o.colIds[col]);
      if (!spec) { this.wb.sparklines(sid).delete(key); return; }
      this.wb.sparklines(sid).set(key, JSON.parse(JSON.stringify({ type: spec.type, source: { sheet: spec.sourceSid, range: this.wb.toIdRange(spec.sourceSid, normRange(spec.range)) }, color: spec.color })));
    });
  }

  sparklineAt(sid: string, row: number, col: number): SparklineSpec | undefined {
    const k = this.keyAt(sid, row, col);
    return k ? this.wb.sparklines(sid).get(k) : undefined;
  }

  /** Numbers of a sparkline's source, in reading order. */
  sparklineValues(spec: SparklineSpec): (number | null)[] {
    const p = this.wb.fromIdRange(spec.source.sheet, spec.source.range);
    if (!p) return [];
    const out: (number | null)[] = [];
    for (let r = p.r0; r <= p.r1 && out.length < 500; r++) for (let c = p.c0; c <= p.c1 && out.length < 500; c++) {
      const v = this.engine.raw(spec.source.sheet, r, c);
      out.push(typeof v === 'number' ? v : null);
    }
    return out;
  }

  // ---- print setup and sheet view flags -----------------------------------------------------
  printSetup(sid: string): PrintSetup {
    return { orientation: 'portrait', size: 'A4', margins: 'normal', gridlines: false, headings: false, fit: 'none', ...((this.wb.meta(sid).get('print') as PrintSetup | undefined) ?? {}) };
  }

  setPrint(sid: string, patch: Partial<PrintSetup> & { areaRange?: RangePos | null; titleRange?: RangePos | null }, origin: unknown): void {
    this.tx(origin, () => {
      const cur = { ...((this.wb.meta(sid).get('print') as PrintSetup | undefined) ?? {}) };
      const { areaRange, titleRange, ...rest } = patch;
      const next: PrintSetup = { ...cur, ...rest };
      if (areaRange !== undefined) { if (areaRange) next.area = this.wb.toIdRange(sid, normRange(areaRange)); else delete next.area; }
      if (titleRange !== undefined) {
        if (titleRange) { const o = this.wb.order(sid); next.titleRows = { r0: o.rowIds[titleRange.r0], r1: o.rowIds[titleRange.r1] }; } else delete next.titleRows;
      }
      this.wb.meta(sid).set('print', JSON.parse(JSON.stringify(next)));
    });
  }

  /** Per-sheet view flags shared with everyone (like Excel's sheet view): gridlines, headings. */
  setSheetFlag(sid: string, flag: 'gridlines' | 'headings', on: boolean, origin: unknown): void {
    this.tx(origin, () => { if (on) this.wb.meta(sid).delete(flag); else this.wb.meta(sid).set(flag, false); });
  }

  sheetFlag(sid: string, flag: 'gridlines' | 'headings'): boolean {
    return this.wb.meta(sid).get(flag) !== false;
  }

  // ---- data tools ---------------------------------------------------------------------------
  /**
   * Removes rows whose values in the given columns repeat an earlier row
   * (Excel "Duplikate entfernen": cells below move up inside the range).
   */
  removeDuplicates(sid: string, r: RangePos, cols: number[], header: boolean, origin: unknown): { removed: number; kept: number } {
    const n = this.clipToUsed(sid, normRange(r));
    const first = header ? n.r0 + 1 : n.r0;
    const keys = cols.length ? cols : Array.from({ length: n.c1 - n.c0 + 1 }, (_, i) => n.c0 + i);
    const seen = new Set<string>();
    const keep: number[] = [];
    for (let row = first; row <= n.r1; row++) {
      const k = keys.map((c) => { const v = this.engine.raw(sid, row, c); return typeof v === 'string' ? 's' + v.toLowerCase() : JSON.stringify(v); }).join('\u0001');
      if (seen.has(k)) continue;
      seen.add(k);
      keep.push(row);
    }
    const removed = n.r1 - first + 1 - keep.length;
    if (!removed) return { removed: 0, kept: keep.length };
    this.tx(origin, () => {
      const snap = this.snapshot(sid, { r0: first, c0: n.c0, r1: n.r1, c1: n.c1 });
      const o = this.wb.order(sid);
      for (let i = 0; i <= n.r1 - first; i++) {
        const src = i < keep.length ? snap[keep[i] - first] : null;
        for (let j = 0; j <= n.c1 - n.c0; j++) {
          const row = first + i, col = n.c0 + j;
          const cell = src?.[j];
          const dr = src ? row - keep[i] : 0;
          this.writeCell(sid, row, col, src ? this.moveValue(sid, cell?.v, dr, 0, sid) : undefined);
          const key = cellKey(o.rowIds[row], o.colIds[col]);
          if (cell?.st) this.wb.fmt(sid).set(key, cell.st); else if (!src) this.wb.fmt(sid).delete(key); else this.wb.fmt(sid).delete(key);
        }
      }
    });
    return { removed, kept: keep.length };
  }

  /** Splits the text of one column into columns at a separator. Returns the number of columns. */
  textToColumns(sid: string, r: RangePos, sep: string, origin: unknown, opts: { merge?: boolean; quote?: boolean } = {}): number {
    const n = this.clipToUsed(sid, normRange(r));
    const col = n.c0;
    const lines: string[][] = [];
    for (let row = n.r0; row <= n.r1; row++) {
      const v = this.wb.getCell(sid, row, col);
      const text = v === undefined ? '' : typeof v === 'object' ? this.engine.formatted(sid, row, col) : typeof v === 'string' ? v : this.editText(sid, row, col);
      lines.push(splitText(text, sep, opts.merge !== false && sep === ' ', opts.quote !== false));
    }
    const width = Math.max(1, ...lines.map((l) => l.length));
    this.tx(origin, () => {
      this.wb.ensureCols(sid, col + width);
      lines.forEach((parts, i) => parts.forEach((t, j) => {
        const p = t === '' ? { v: undefined } : this.inputToValue(sid, t.trim(), 'de');
        this.writeCell(sid, n.r0 + i, col + j, p.v, (p as { fmt?: string }).fmt);
      }));
    });
    return width;
  }

  /**
   * Fills a range with a series from its first cell (Excel "Reihe"):
   * linear (+step), growth (×step) or date (step in days, months or years).
   */
  fillSeries(sid: string, r: RangePos, opts: { direction?: 'down' | 'right'; type?: 'linear' | 'growth' | 'date'; step?: number; stop?: number; unit?: 'day' | 'weekday' | 'month' | 'year'; start?: number }, origin: unknown): number {
    const n = normRange(r);
    const down = (opts.direction ?? (n.r1 > n.r0 ? 'down' : 'right')) === 'down';
    const step = opts.step ?? 1;
    const lines = down ? n.c1 - n.c0 + 1 : n.r1 - n.r0 + 1;
    const len = down ? n.r1 - n.r0 + 1 : n.c1 - n.c0 + 1;
    let written = 0;
    this.tx(origin, () => {
      this.wb.ensureRows(sid, n.r1 + 1);
      this.wb.ensureCols(sid, n.c1 + 1);
      if (opts.start !== undefined) this.writeCell(sid, n.r0, n.c0, opts.start);
      for (let li = 0; li < lines; li++) {
        const [r0, c0] = down ? [n.r0, n.c0 + li] : [n.r0 + li, n.c0];
        const first = this.engine.raw(sid, r0, c0) ?? (li === 0 && opts.start !== undefined ? opts.start : null);
        const start = typeof first === 'number' ? first : typeof this.wb.getCell(sid, r0, c0) === 'number' ? (this.wb.getCell(sid, r0, c0) as number) : null;
        if (start === null) continue;
        let v = start;
        for (let k = 1; k < len; k++) {
          if (opts.type === 'growth') v = v * step;
          else if (opts.type === 'date' && opts.unit && opts.unit !== 'day') {
            const d = new Date(Date.UTC(1899, 11, 30) + Math.round(start * 86400000));
            if (opts.unit === 'month') d.setUTCMonth(d.getUTCMonth() + step * k);
            else if (opts.unit === 'year') d.setUTCFullYear(d.getUTCFullYear() + step * k);
            else { // weekday
              d.setTime(Date.UTC(1899, 11, 30) + Math.round(v * 86400000));
              do d.setUTCDate(d.getUTCDate() + Math.sign(step || 1)); while (d.getUTCDay() === 0 || d.getUTCDay() === 6);
            }
            v = Math.round((d.getTime() - Date.UTC(1899, 11, 30)) / 86400000);
          } else v = v + step;
          v = +v.toPrecision(15);
          if (opts.stop !== undefined && (step >= 0 ? v > opts.stop : v < opts.stop)) break;
          const [row, col] = down ? [r0 + k, c0] : [r0, c0 + k];
          this.writeCell(sid, row, col, v);
          const st = this.wb.getStyleId(sid, r0, c0);
          const key = this.keyAt(sid, row, col)!;
          if (st) this.wb.fmt(sid).set(key, st);
          written++;
        }
      }
    });
    return written;
  }

  /** Applies a built-in cell style (Gut, Schlecht, Überschrift 1 …). */
  applyCellStyle(sid: string, r: RangePos, name: string, origin: unknown): void {
    const st = CELL_STYLES[name];
    if (!st) throw new Error(`Unbekannte Zellenformatvorlage: ${name}`);
    const range = this.clipToUsed(sid, normRange(r));
    this.tx(origin, () => {
      this.wb.ensureRows(sid, range.r1 + 1);
      this.wb.ensureCols(sid, range.c1 + 1);
      for (let row = range.r0; row <= range.r1; row++) for (let col = range.c0; col <= range.c1; col++) {
        const cur = this.wb.getStyle(sid, row, col);
        // Keep the number format, replace the look (Excel).
        this.setStyleAt(sid, row, col, name === 'Standard' ? { numFmt: cur.numFmt } : { numFmt: cur.numFmt, ...structuredClone(st) });
      }
    });
  }

  /** Copies the look of src onto target (format painter, paste formats). */
  pasteFormats(sid: string, clip: Clip, row: number, col: number, origin: unknown, target?: RangePos): RangePos {
    const h = clip.cells.length, w = clip.cells[0]?.length ?? 0;
    let rows = h, cols = w;
    if (target) { const t = normRange(target); const th = t.r1 - t.r0 + 1, tw = t.c1 - t.c0 + 1; if (th >= h && tw >= w) { rows = th; cols = tw; } }
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + rows);
      this.wb.ensureCols(sid, col + cols);
      const o = this.wb.order(sid);
      for (let i = 0; i < rows; i++) for (let j = 0; j < cols; j++) {
        const st = clip.cells[i % h][j % w].st;
        const key = cellKey(o.rowIds[row + i], o.colIds[col + j]);
        if (st) this.wb.fmt(sid).set(key, st); else this.wb.fmt(sid).delete(key);
      }
    });
    return { r0: row, c0: col, r1: row + rows - 1, c1: col + cols - 1 };
  }

  /** Pastes the clip rotated (rows become columns). */
  pasteTranspose(sid: string, clip: Clip, row: number, col: number, origin: unknown): RangePos {
    const h = clip.cells.length, w = clip.cells[0]?.length ?? 0;
    this.tx(origin, () => {
      this.wb.ensureRows(sid, row + w);
      this.wb.ensureCols(sid, col + h);
      const o = this.wb.order(sid);
      for (let i = 0; i < h; i++) for (let j = 0; j < w; j++) {
        const src = clip.cells[i][j];
        const dr = row + j - (clip.range.r0 + i), dc = col + i - (clip.range.c0 + j);
        this.writeCell(sid, row + j, col + i, this.moveValue(clip.sid, src.v, dr, dc, sid));
        const key = cellKey(o.rowIds[row + j], o.colIds[col + i]);
        if (src.st) this.wb.fmt(sid).set(key, src.st); else this.wb.fmt(sid).delete(key);
      }
    });
    return { r0: row, c0: col, r1: row + w - 1, c1: col + h - 1 };
  }

  /** Copies a sheet (cells, formats, sizes, rules, charts) to a new one after it. */
  duplicateSheet(sid: string, origin: unknown): string {
    const ids = this.wb.sheetIds();
    const name = this.wb.uniqueSheetName(this.wb.sheetName(sid) + ' (Kopie)'.slice(0, 31));
    const nsid = this.addSheet(name, origin, ids.indexOf(sid) + 1);
    this.tx(origin, () => {
      const o = this.wb.order(sid);
      this.wb.ensureRows(nsid, o.rowIds.length);
      this.wb.ensureCols(nsid, o.colIds.length);
      const n = this.wb.order(nsid);
      const mapKey = (key: string) => { const [r, c] = splitKey(key); const ri = o.rowIdx.get(r), ci = o.colIdx.get(c); return ri === undefined || ci === undefined ? null : cellKey(n.rowIds[ri], n.colIds[ci]); };
      const mapRange = (x: IdRange): IdRange | null => { const p = this.wb.fromIdRange(sid, x); return p ? this.wb.toIdRange(nsid, p) : null; };
      for (const [key, v] of this.wb.cells(sid)) {
        const k = mapKey(key);
        if (!k) continue;
        if (typeof v === 'object' && 'f' in v) {
          const [r, c] = splitKey(key);
          void r; void c;
          const en = decodeRefs(v.f, this.wb.idContext(sid));
          this.wb.cells(nsid).set(k, this.encodeFormula(nsid, en));
        } else this.wb.cells(nsid).set(k, v);
      }
      for (const [key, v] of this.wb.fmt(sid)) { const k = mapKey(key); if (k) this.wb.fmt(nsid).set(k, v); }
      for (const [key, v] of this.wb.notes(sid)) { const k = mapKey(key); if (k) this.wb.notes(nsid).set(k, v); }
      for (const [key, v] of this.wb.links(sid)) { const k = mapKey(key); if (k) this.wb.links(nsid).set(k, v); }
      const line = (from: Y.Map<unknown>, to: Y.Map<unknown>, idx: Map<string, number>, ids: string[]) => { for (const [id, v] of from) { const i = idx.get(id); if (i !== undefined) to.set(ids[i], v); } };
      line(this.wb.colWidths(sid) as Y.Map<unknown>, this.wb.colWidths(nsid) as Y.Map<unknown>, o.colIdx, n.colIds);
      line(this.wb.rowHeights(sid) as Y.Map<unknown>, this.wb.rowHeights(nsid) as Y.Map<unknown>, o.rowIdx, n.rowIds);
      line(this.wb.hiddenCols(sid) as Y.Map<unknown>, this.wb.hiddenCols(nsid) as Y.Map<unknown>, o.colIdx, n.colIds);
      line(this.wb.hiddenRows(sid) as Y.Map<unknown>, this.wb.hiddenRows(nsid) as Y.Map<unknown>, o.rowIdx, n.rowIds);
      for (const m of this.wb.merges(sid).values()) { const r = mapRange(m); if (r) this.wb.merges(nsid).set(newId('m'), r); }
      for (const c of this.wb.cf(sid).values()) { const r = mapRange(c.range); if (r) { const id = newId('cf'); this.wb.cf(nsid).set(id, { ...c, id, range: r }); } }
      for (const v of this.wb.validation(sid).values()) { const r = mapRange(v.range); if (r) { const id = newId('dv'); this.wb.validation(nsid).set(id, { ...v, id, range: r }); } }
      for (const b of this.wb.bands(sid).values()) { const r = mapRange(b.range); if (r) { const id = newId('b'); this.wb.bands(nsid).set(id, { ...b, id, range: r }); } }
      for (const ch of this.wb.charts(sid).values()) {
        const ri = o.rowIdx.get(ch.anchor.row), ci = o.colIdx.get(ch.anchor.col);
        const own = (ch.dataSheet ?? sid) === sid;
        const r = own ? mapRange(ch.range) : ch.range;
        if (ri === undefined || ci === undefined || !r) continue;
        const id = newId('ch');
        this.wb.charts(nsid).set(id, { ...ch, id, range: r, ...(own ? {} : { dataSheet: ch.dataSheet ?? sid }), anchor: { ...ch.anchor, row: n.rowIds[ri], col: n.colIds[ci] } });
      }
      for (const k of ['color', 'frozenRows', 'frozenCols', 'print', 'gridlines', 'headings']) { const v = this.wb.meta(sid).get(k); if (v !== undefined) this.wb.meta(nsid).set(k, v); }
    });
    return nsid;
  }

  setSheetHidden(sid: string, hidden: boolean, origin: unknown): boolean {
    if (hidden && this.wb.sheetIds().filter((s) => !this.wb.meta(s).get('hidden')).length <= 1) return false;
    this.tx(origin, () => { if (hidden) this.wb.meta(sid).set('hidden', true); else this.wb.meta(sid).delete('hidden'); });
    return true;
  }

  /** Grows the grid (Google Sheets "add rows"). */
  growGrid(sid: string, rows: number, cols: number, origin: unknown): void {
    this.tx(origin, () => {
      this.wb.ensureRows(sid, Math.min(rows, MAX_ROWS));
      this.wb.ensureCols(sid, Math.min(cols, MAX_COLS));
    });
  }
}

/** Range ends that point at deleted lines move inward; null = all deleted. */
export function adjustIdRange(r: IdRange, kind: 'row' | 'col', gone: Set<string>, list: string[]): IdRange | null {
  const [ka, kb] = kind === 'row' ? (['r0', 'r1'] as const) : (['c0', 'c1'] as const);
  if (!gone.has(r[ka]) && !gone.has(r[kb])) return r;
  const idx = new Map(list.map((id, i) => [id, i]));
  const ia = idx.get(r[ka]), ib = idx.get(r[kb]);
  if (ia === undefined || ib === undefined) return null;
  let lo = Math.min(ia, ib), hi = Math.max(ia, ib);
  const L = lo, H = hi;
  while (lo <= H && gone.has(list[lo])) lo++;
  while (hi >= L && gone.has(list[hi])) hi--;
  if (lo > hi) return null;
  return { ...r, [ka]: list[lo], [kb]: list[hi] };
}

export function compareValues(a: unknown, b: unknown, asc: boolean): number {
  const rank = (v: unknown) => (v === null || v === '' ? 4 : typeof v === 'number' ? 0 : typeof v === 'string' && v.startsWith('#') ? 3 : typeof v === 'string' ? 1 : 2);
  const ra = rank(a), rb = rank(b);
  // Blanks always last, also when sorting down.
  if (ra === 4 || rb === 4) return ra - rb;
  let c = 0;
  if (ra !== rb) c = ra - rb;
  else if (ra === 0) c = (a as number) - (b as number);
  else if (ra === 1) c = (a as string).localeCompare(b as string, 'de', { numeric: true, sensitivity: 'base' });
  else if (ra === 2) c = Number(a) - Number(b);
  return asc ? c : -c;
}

const MONTHS_DE = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];
const MONTHS_DE_SHORT = ['Jan', 'Feb', 'Mär', 'Apr', 'Mai', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dez'];
const DAYS_DE = ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'];
const DAYS_DE_SHORT = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
const MONTHS_EN = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const LISTS = [MONTHS_DE, MONTHS_DE_SHORT, DAYS_DE, DAYS_DE_SHORT, MONTHS_EN, MONTHS_EN.map((m) => m.slice(0, 3))];

/**
 * Returns a generator for the fill series of a source column, or null to
 * repeat/copy. Index k counts from the first source cell.
 */
export function seriesFor(vals: (CellValue | undefined)[], isDate = false): ((k: number) => CellValue) | null {
  if (!vals.length || vals.some((v) => v === undefined)) return null;
  if (vals.every((v) => typeof v === 'number')) {
    const nums = vals as number[];
    if (nums.length === 1) return isDate ? (k) => nums[0] + k : null; // a single number is copied, a date counts up (Excel)
    // least squares line (Excel's linear trend), exact for even steps
    const n = nums.length;
    const mx = (n - 1) / 2;
    const my = nums.reduce((a, b) => a + b, 0) / n;
    let sxy = 0, sxx = 0;
    nums.forEach((y, x) => { sxy += (x - mx) * (y - my); sxx += (x - mx) ** 2; });
    const slope = sxy / sxx;
    return (k) => +(my + slope * (k - mx)).toPrecision(15);
  }
  if (vals.every((v) => typeof v === 'string')) {
    const strs = vals as string[];
    for (const list of LISTS) {
      const low = list.map((x) => x.toLowerCase());
      const idx = strs.map((s) => low.indexOf(s.toLowerCase()));
      if (idx.every((i) => i >= 0)) {
        const step = idx.length > 1 ? idx[1] - idx[0] : 1;
        return (k) => list[(((idx[0] + step * k) % list.length) + list.length) % list.length];
      }
    }
    const m = strs.map((s) => /^(.*?)(\d+)$/.exec(s));
    if (m.every((x) => x) && m.every((x) => x![1] === m[0]![1])) {
      const nums = m.map((x) => parseInt(x![2], 10));
      const step = nums.length > 1 ? nums[1] - nums[0] : 1;
      const width = m[0]![2].length;
      return (k) => {
        const v = nums[0] + step * k;
        const s = String(Math.abs(v));
        return m[0]![1] + (v < 0 ? '-' : '') + (m[0]![2].startsWith('0') ? s.padStart(width, '0') : s);
      };
    }
  }
  return null;
}

export { colName };

/** Only safe link targets: web, mail, phone, or an internal reference (#Blatt!A1). */
export function normalizeUrl(url: string): string | null {
  const u = url.trim();
  if (!u) return null;
  if (/^#/.test(u)) return u;
  if (/^(https?:|mailto:|tel:)/i.test(u)) return u;
  if (/^[\w.-]+@[\w-]+\.[\w.-]+$/.test(u)) return 'mailto:' + u;
  if (/^(www\.)?[\w-]+(\.[\w-]+)+([/?#].*)?$/i.test(u)) return 'https://' + u;
  return null;
}

/** Splits text at a separator; quotes protect separators ("a;b";c). */
export function splitText(text: string, sep: string, mergeRuns: boolean, quotes: boolean): string[] {
  if (!text) return [''];
  const out: string[] = [];
  let cur = '';
  let q = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quotes && ch === '"') { if (q && text[i + 1] === '"') { cur += '"'; i++; } else q = !q; continue; }
    if (!q && text.startsWith(sep, i)) {
      out.push(cur);
      cur = '';
      i += sep.length - 1;
      if (mergeRuns) while (text.startsWith(sep, i + 1)) i += sep.length;
      continue;
    }
    cur += ch;
  }
  out.push(cur);
  return out;
}

function compareOk(op: string, v: number, a?: number, b?: number): boolean {
  const lo = a ?? -Infinity, hi = b ?? Infinity;
  // Single-bound comparisons take whichever bound is given.
  if (op !== 'between' && op !== 'notBetween') a = a ?? b;
  switch (op) {
    case 'between': return v >= Math.min(lo, hi) && v <= Math.max(lo, hi);
    case 'notBetween': return v < Math.min(lo, hi) || v > Math.max(lo, hi);
    case 'eq': return v === a;
    case 'ne': return v !== a;
    case 'gt': return v > (a ?? -Infinity);
    case 'lt': return v < (a ?? Infinity);
    case 'ge': return v >= (a ?? -Infinity);
    case 'le': return v <= (a ?? Infinity);
  }
  return true;
}

function opText(op: string, a: number | undefined, b: number | undefined, f: (n: number) => string): string {
  if (op !== 'between' && op !== 'notBetween') a = a ?? b;
  const A = a !== undefined ? f(a) : '?', B = b !== undefined ? f(b) : '?';
  switch (op) {
    case 'between': return a !== undefined && b !== undefined ? `zwischen ${A} und ${B}` : a !== undefined ? `mindestens ${A}` : `höchstens ${B}`;
    case 'notBetween': return `nicht zwischen ${A} und ${B}`;
    case 'eq': return `gleich ${A}`;
    case 'ne': return `ungleich ${A}`;
    case 'gt': return `größer als ${A}`;
    case 'lt': return `kleiner als ${A}`;
    case 'ge': return `mindestens ${A}`;
    case 'le': return `höchstens ${A}`;
  }
  return '';
}

/** dd.mm.yyyy for an Excel date serial. */
export function serialText(n: number): string {
  const d = new Date(Date.UTC(1899, 11, 30) + Math.round(n * 86400000));
  return `${String(d.getUTCDate()).padStart(2, '0')}.${String(d.getUTCMonth() + 1).padStart(2, '0')}.${d.getUTCFullYear()}`;
}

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
import type { CellStyle, CellValue, CfRule, ChartSpec, FilterCriteria, IdRange, ValidationRule, BorderSide } from './types';
import { cellKey, cleanStyle, newId, splitKey, Workbook, DEFAULT_ROWS, DEFAULT_COLS } from './workbook';

export interface ClipCell { v?: CellValue; st?: string }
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
};

export function mergeStyle(base: CellStyle, p: StylePatch): CellStyle {
  const out: CellStyle = { ...base };
  if (p.numFmt !== undefined) out.numFmt = p.numFmt ?? undefined;
  if (p.font) out.font = { ...base.font, ...p.font };
  if (p.fill !== undefined) out.fill = p.fill ?? undefined;
  if (p.align) out.align = { ...base.align, ...p.align };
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
      const fixMap = <T extends { range?: IdRange }>(m: Y.Map<T>, get: (v: T) => IdRange | undefined, set: (v: T, r: IdRange) => T) => {
        for (const [k, v] of m) {
          const r = get(v);
          if (!r) continue;
          const nr = adjustIdRange(r, kind, gone, list);
          if (!nr) m.delete(k);
          else if (nr !== r) m.set(k, set(v, nr));
        }
      };
      fixMap(this.wb.merges(sid) as Y.Map<IdRange & { range?: IdRange }>, (v) => v, (_v, r) => r as never);
      fixMap(this.wb.cf(sid), (v) => v.range, (v, r) => ({ ...v, range: r }));
      fixMap(this.wb.validation(sid), (v) => v.range, (v, r) => ({ ...v, range: r }));
      for (const csid of this.wb.sheetIds()) {
        fixMap(this.wb.charts(csid), (v) => ((v.dataSheet ?? csid) === sid ? v.range : undefined), (v, r) => ({ ...v, range: r }));
      }
      const fr = this.wb.filter(sid).get('range') as IdRange | undefined;
      if (fr) {
        const nr = adjustIdRange(fr, kind, gone, list);
        if (!nr) this.wb.filter(sid).clear();
        else if (nr !== fr) this.wb.filter(sid).set('range', nr);
      }
      // 3. Cells, formats, sizes of the deleted lines.
      const pos = kind === 'row' ? 0 : 1;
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
    const cells: ClipCell[][] = [];
    for (let row = n.r0; row <= n.r1; row++) {
      const line: ClipCell[] = [];
      for (let col = n.c0; col <= n.c1; col++) {
        line.push({ v: this.wb.getCell(sid, row, col), st: this.wb.getStyleId(sid, row, col) });
      }
      cells.push(line);
    }
    return { sid, range: n, cells, cut };
  }

  /** Converts a cell for another position: formulas shift relative refs. */
  private moveValue(fromSid: string, v: CellValue | undefined, dr: number, dc: number, toSid: string): CellValue | undefined {
    if (v === undefined || typeof v !== 'object' || !('f' in v)) return v;
    const en = decodeRefs(v.f, this.wb.idContext(fromSid));
    return this.encodeFormula(toSid, shiftFormula(en, 'en', dr, dc));
  }

  paste(sid: string, row: number, col: number, clip: Clip, origin: unknown, opts: { valuesOnly?: boolean; target?: RangePos } = {}): RangePos {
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
      const values: { r: number; c: number; v: CellValue | undefined; st?: string }[] = [];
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
        values.push({ r: row + i, c: col + j, v, st: src.st });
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

  /** Checks typed input against the rule of the cell. Returns a German message or null. */
  checkValidation(sid: string, row: number, col: number, text: string): string | null {
    const rule = this.validationAt(sid, row, col);
    if (!rule || !rule.strict || text === '') return null;
    if (rule.kind === 'list') {
      const items = this.validationItems(sid, rule);
      return items.includes(text) ? null : `Ungültiger Wert. Erlaubt: ${items.join(', ')}`;
    }
    const p = this.engine.parseInput(text, 'de');
    const v = p.value;
    if (typeof v !== 'number') return 'Bitte eine Zahl eingeben.';
    if (rule.min !== undefined && v < rule.min) return `Die Zahl muss mindestens ${numberToInput(rule.min)} sein.`;
    if (rule.max !== undefined && v > rule.max) return `Die Zahl darf höchstens ${numberToInput(rule.max)} sein.`;
    return null;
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

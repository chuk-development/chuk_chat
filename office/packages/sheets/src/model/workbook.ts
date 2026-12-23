/**
 * The Yjs data model of a workbook. All shared types are top-level types
 * of the Y.Doc, named by sheet id, so two clients never create the same
 * nested type twice (which would lose one of them).
 *
 * Rows and columns have stable ids. Their order lives in one Y.Array per
 * sheet; a cell is keyed by "rowId:colId". Base ids are deterministic
 * ("R12", "C3"), so two clients that grow the grid at the same time add the
 * same ids; readers drop repeated ids (first one wins).
 */
import * as Y from 'yjs';
import { colName, type RangePos } from './a1';
import type { BandSpec, CellStyle, CellValue, ChartSpec, CfRule, CommentCore, CommentReplyData, CommentStateData, FilterCriteria, GroupSpec, IdRange, ImageSpec, NoteData, PivotSpec, ProtectionRule, SparklineSpec, ValidationRule } from './types';
import type { IdContext } from './formula';

export const DEFAULT_ROWS = 1000;
export const DEFAULT_COLS = 26;
export const DEFAULT_COL_W = 100;
export const DEFAULT_ROW_H = 24;

export function cellKey(rowId: string, colId: string): string {
  return rowId + ':' + colId;
}

export function splitKey(key: string): [string, string] {
  const i = key.indexOf(':');
  return [key.slice(0, i), key.slice(i + 1)];
}

let idCounter = 0;
export function newId(prefix: string): string {
  idCounter = (idCounter + 1) % 1296;
  const rnd = Math.floor(Math.random() * 0x7fffffff).toString(36);
  return prefix + rnd + idCounter.toString(36) + Date.now().toString(36).slice(-3);
}

/** Stable JSON (sorted keys) for content-addressed style ids. */
export function stableJson(v: unknown): string {
  if (v === null || typeof v !== 'object') return JSON.stringify(v);
  if (Array.isArray(v)) return '[' + v.map(stableJson).join(',') + ']';
  const o = v as Record<string, unknown>;
  return '{' + Object.keys(o).filter((k) => o[k] !== undefined).sort().map((k) => JSON.stringify(k) + ':' + stableJson(o[k])).join(',') + '}';
}

function fnv1a(s: string): string {
  let h1 = 0x811c9dc5, h2 = 0x01000193;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    h1 = Math.imul(h1 ^ c, 16777619);
    h2 = Math.imul(h2 ^ c, 0x5bd1e995);
  }
  return (h1 >>> 0).toString(36) + (h2 >>> 0).toString(36);
}

/** Removes empty sub-objects so equal looks get equal ids. */
export function cleanStyle(s: CellStyle): CellStyle {
  const out: CellStyle = {};
  if (s.numFmt && s.numFmt !== 'general') out.numFmt = s.numFmt;
  if (s.font) {
    const f = Object.fromEntries(Object.entries(s.font).filter(([, v]) => v !== undefined && v !== false && v !== ''));
    if (Object.keys(f).length) out.font = f;
  }
  if (s.fill) out.fill = s.fill;
  if (s.align) {
    const a = Object.fromEntries(Object.entries(s.align).filter(([, v]) => v !== undefined && v !== false && v !== 0));
    if (Object.keys(a).length) out.align = a;
  }
  if (s.border) {
    const b = Object.fromEntries(Object.entries(s.border).filter(([, v]) => v));
    if (Object.keys(b).length) out.border = b;
  }
  if (s.protection && (s.protection.locked === false || s.protection.hidden)) {
    out.protection = { ...(s.protection.locked === false ? { locked: false } : {}), ...(s.protection.hidden ? { hidden: true } : {}) };
  }
  if (s.rotate) out.rotate = s.rotate;
  return out;
}

export function styleId(s: CellStyle): string {
  return 'st' + fnv1a(stableJson(s));
}

export interface SheetOrder {
  rowIds: string[];
  colIds: string[];
  rowIdx: Map<string, number>;
  colIdx: Map<string, number>;
}

function dedupe(arr: string[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const id of arr) if (!seen.has(id)) { seen.add(id); out.push(id); }
  return out;
}

export class Workbook {
  readonly doc: Y.Doc;
  readonly sheetList: Y.Array<string>;
  readonly styles: Y.Map<CellStyle>;
  readonly names: Y.Map<{ ref: string }>;
  private orderCache = new Map<string, SheetOrder>();
  private sheetIdsCache: string[] | null = null;

  constructor(doc: Y.Doc) {
    this.doc = doc;
    this.sheetList = doc.getArray<string>('sheets');
    this.styles = doc.getMap<CellStyle>('styles');
    this.names = doc.getMap<{ ref: string }>('names');
    doc.on('afterTransaction', this.onTxn);
  }

  destroy(): void {
    this.doc.off('afterTransaction', this.onTxn);
  }

  private onTxn = (tr: Y.Transaction) => {
    for (const type of tr.changed.keys()) {
      const name = this.typeName(type as Y.AbstractType<unknown>);
      if (!name) continue;
      if (name === 'sheets' || name.startsWith('meta:')) this.sheetIdsCache = null;
      if (name.startsWith('rows:') || name.startsWith('cols:')) this.orderCache.delete(name.slice(5));
    }
  };

  private typeNames = new Map<Y.AbstractType<unknown>, string>();
  typeName(t: Y.AbstractType<unknown>): string | undefined {
    let n = this.typeNames.get(t);
    if (n) return n;
    for (const [k, v] of this.doc.share) {
      if (v === t) { this.typeNames.set(t, k); return k; }
    }
    return undefined;
  }

  // ---- per-sheet shared types --------------------------------------------
  rows(sid: string) { return this.doc.getArray<string>('rows:' + sid); }
  cols(sid: string) { return this.doc.getArray<string>('cols:' + sid); }
  cells(sid: string) { return this.doc.getMap<CellValue>('cells:' + sid); }
  fmt(sid: string) { return this.doc.getMap<string>('fmt:' + sid); }
  rowHeights(sid: string) { return this.doc.getMap<number>('rowh:' + sid); }
  colWidths(sid: string) { return this.doc.getMap<number>('colw:' + sid); }
  hiddenRows(sid: string) { return this.doc.getMap<boolean>('rhide:' + sid); }
  hiddenCols(sid: string) { return this.doc.getMap<boolean>('chide:' + sid); }
  merges(sid: string) { return this.doc.getMap<IdRange>('merges:' + sid); }
  cf(sid: string) { return this.doc.getMap<CfRule>('cf:' + sid); }
  validation(sid: string) { return this.doc.getMap<ValidationRule>('dv:' + sid); }
  filter(sid: string) { return this.doc.getMap<IdRange | FilterCriteria>('filter:' + sid); }
  charts(sid: string) { return this.doc.getMap<ChartSpec>('charts:' + sid); }
  meta(sid: string) { return this.doc.getMap<unknown>('meta:' + sid); }
  // Round 2: comments (core, replies, state are separate maps so concurrent
  // replies and resolves never overwrite each other), notes, links, images,
  // pivots, protection, groups, banding, sparklines.
  comments(sid: string) { return this.doc.getMap<CommentCore>('comments:' + sid); }
  replies(sid: string) { return this.doc.getMap<CommentReplyData>('creplies:' + sid); }
  commentState(sid: string) { return this.doc.getMap<CommentStateData>('cstate:' + sid); }
  notes(sid: string) { return this.doc.getMap<NoteData>('notes:' + sid); }
  links(sid: string) { return this.doc.getMap<string>('links:' + sid); }
  images(sid: string) { return this.doc.getMap<ImageSpec>('images:' + sid); }
  pivots(sid: string) { return this.doc.getMap<PivotSpec>('pivots:' + sid); }
  protection(sid: string) { return this.doc.getMap<ProtectionRule>('protect:' + sid); }
  groups(sid: string) { return this.doc.getMap<GroupSpec>('groups:' + sid); }
  bands(sid: string) { return this.doc.getMap<BandSpec>('bands:' + sid); }
  sparklines(sid: string) { return this.doc.getMap<SparklineSpec>('sparks:' + sid); }
  /** Workbook-wide flags (structure protection). */
  get book() { return this.doc.getMap<unknown>('book'); }

  /** All shared types of a sheet (for the undo manager scope). */
  sheetTypes(sid: string): Y.AbstractType<unknown>[] {
    return [this.rows(sid), this.cols(sid), this.cells(sid), this.fmt(sid), this.rowHeights(sid), this.colWidths(sid),
      this.hiddenRows(sid), this.hiddenCols(sid), this.merges(sid), this.cf(sid), this.validation(sid), this.filter(sid),
      this.charts(sid), this.meta(sid), this.comments(sid), this.replies(sid), this.commentState(sid), this.notes(sid),
      this.links(sid), this.images(sid), this.pivots(sid), this.protection(sid), this.groups(sid), this.bands(sid),
      this.sparklines(sid)] as Y.AbstractType<unknown>[];
  }

  // ---- sheets ------------------------------------------------------------
  isEmpty(): boolean {
    return this.sheetList.length === 0;
  }

  /** Creates the first sheet when the document is new. Deterministic ids. */
  ensureInit(origin?: unknown): void {
    if (!this.isEmpty()) return;
    this.doc.transact(() => {
      if (this.sheetList.length) return;
      this.createSheetTypes('s1', 'Tabelle1', DEFAULT_ROWS, DEFAULT_COLS);
      this.sheetList.push(['s1']);
      this.sheetIdsCache = null;
    }, origin);
  }

  /** Drops cached sheet lists (call after changing the sheet list in a transaction). */
  invalidate(): void {
    this.sheetIdsCache = null;
    this.orderCache.clear();
  }

  createSheetTypes(sid: string, name: string, rows = DEFAULT_ROWS, cols = DEFAULT_COLS): void {
    this.sheetIdsCache = null;
    const meta = this.meta(sid);
    meta.set('name', name);
    meta.set('rowsAlloc', rows);
    meta.set('colsAlloc', cols);
    this.rows(sid).push(Array.from({ length: rows }, (_, i) => 'R' + i));
    this.cols(sid).push(Array.from({ length: cols }, (_, i) => 'C' + i));
  }

  sheetIds(): string[] {
    if (this.sheetIdsCache) return this.sheetIdsCache;
    const ids = dedupe(this.sheetList.toArray()).filter((sid) => !this.meta(sid).get('deleted'));
    this.sheetIdsCache = ids;
    return ids;
  }

  sheetName(sid: string): string {
    return (this.meta(sid).get('name') as string) ?? sid;
  }

  sheetIdByName(name: string): string | undefined {
    const low = name.toLowerCase();
    return this.sheetIds().find((s) => this.sheetName(s).toLowerCase() === low);
  }

  uniqueSheetName(base: string): string {
    const taken = new Set(this.sheetIds().map((s) => this.sheetName(s).toLowerCase()));
    if (!taken.has(base.toLowerCase())) return base;
    for (let i = 2; ; i++) if (!taken.has(`${base} (${i})`.toLowerCase())) return `${base} (${i})`;
  }

  nextSheetName(): string {
    const taken = new Set(this.sheetIds().map((s) => this.sheetName(s).toLowerCase()));
    for (let i = 1; ; i++) if (!taken.has('tabelle' + i)) return 'Tabelle' + i;
  }

  // ---- row / column order ------------------------------------------------
  order(sid: string): SheetOrder {
    let o = this.orderCache.get(sid);
    if (o) return o;
    const rowIds = dedupe(this.rows(sid).toArray());
    const colIds = dedupe(this.cols(sid).toArray());
    const rowIdx = new Map<string, number>();
    rowIds.forEach((id, i) => rowIdx.set(id, i));
    const colIdx = new Map<string, number>();
    colIds.forEach((id, i) => colIdx.set(id, i));
    o = { rowIds, colIds, rowIdx, colIdx };
    this.orderCache.set(sid, o);
    return o;
  }

  rowCount(sid: string): number { return this.order(sid).rowIds.length; }
  colCount(sid: string): number { return this.order(sid).colIds.length; }

  /** Grows the grid to at least n rows (deterministic ids). Call inside a transaction. */
  ensureRows(sid: string, n: number): void {
    const have = this.rowCount(sid);
    if (n <= have) return;
    const meta = this.meta(sid);
    const alloc = (meta.get('rowsAlloc') as number) ?? have;
    const add = Math.max(n - have, 0);
    this.rows(sid).push(Array.from({ length: add }, (_, i) => 'R' + (alloc + i)));
    meta.set('rowsAlloc', alloc + add);
    this.orderCache.delete(sid);
  }

  ensureCols(sid: string, n: number): void {
    const have = this.colCount(sid);
    if (n <= have) return;
    const meta = this.meta(sid);
    const alloc = (meta.get('colsAlloc') as number) ?? have;
    const add = Math.max(n - have, 0);
    this.cols(sid).push(Array.from({ length: add }, (_, i) => 'C' + (alloc + i)));
    meta.set('colsAlloc', alloc + add);
    this.orderCache.delete(sid);
  }

  /** Raw index of the first occurrence of an id (for inserts next to it). */
  private rawIndexOf(arr: Y.Array<string>, id: string): number {
    let i = 0;
    for (const v of arr) { if (v === id) return i; i++; }
    return -1;
  }

  insertIds(arr: Y.Array<string>, ids: string[], beforeIdx: number, order: string[], sid: string): void {
    if (beforeIdx <= 0) arr.insert(0, ids);
    else {
      const prev = order[Math.min(beforeIdx, order.length) - 1];
      const raw = this.rawIndexOf(arr, prev);
      arr.insert(raw + 1, ids);
    }
    this.orderCache.delete(sid);
    if (sid === '__sheets') this.sheetIdsCache = null;
  }

  deleteIds(arr: Y.Array<string>, ids: Set<string>, sid: string): void {
    const all = arr.toArray();
    // delete runs from the end so indexes stay valid
    let i = all.length - 1;
    while (i >= 0) {
      if (ids.has(all[i])) {
        let j = i;
        while (j - 1 >= 0 && ids.has(all[j - 1])) j--;
        arr.delete(j, i - j + 1);
        i = j - 1;
      } else i--;
    }
    this.orderCache.delete(sid);
    if (sid === '__sheets') this.sheetIdsCache = null;
  }

  // ---- cells -------------------------------------------------------------
  getCell(sid: string, row: number, col: number): CellValue | undefined {
    const o = this.order(sid);
    const r = o.rowIds[row], c = o.colIds[col];
    if (r === undefined || c === undefined) return undefined;
    return this.cells(sid).get(cellKey(r, c));
  }

  getStyleId(sid: string, row: number, col: number): string | undefined {
    const o = this.order(sid);
    const r = o.rowIds[row], c = o.colIds[col];
    if (r === undefined || c === undefined) return undefined;
    return this.fmt(sid).get(cellKey(r, c));
  }

  getStyle(sid: string, row: number, col: number): CellStyle {
    const id = this.getStyleId(sid, row, col);
    return (id && this.styles.get(id)) || {};
  }

  /** Stores a style in the table and returns its id ('' for the default look). */
  internStyle(s: CellStyle): string {
    const clean = cleanStyle(s);
    if (!Object.keys(clean).length) return '';
    const id = styleId(clean);
    if (!this.styles.has(id)) this.styles.set(id, clean);
    return id;
  }

  /** Used area: the last row and column that hold a value (−1 when empty). */
  usedRange(sid: string): RangePos | null {
    const o = this.order(sid);
    let r1 = -1, c1 = -1, r0 = Infinity, c0 = Infinity;
    for (const key of this.cells(sid).keys()) {
      const [r, c] = splitKey(key);
      const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
      if (ri === undefined || ci === undefined) continue;
      if (ri > r1) r1 = ri;
      if (ci > c1) c1 = ci;
      if (ri < r0) r0 = ri;
      if (ci < c0) c0 = ci;
    }
    if (r1 < 0) return null;
    return { r0, c0, r1, c1 };
  }

  // ---- id ranges ---------------------------------------------------------
  toIdRange(sid: string, r: RangePos): IdRange {
    this.ensureRows(sid, r.r1 + 1);
    this.ensureCols(sid, r.c1 + 1);
    const o = this.order(sid);
    return { r0: o.rowIds[r.r0], c0: o.colIds[r.c0], r1: o.rowIds[r.r1], c1: o.colIds[r.c1] };
  }

  fromIdRange(sid: string, r: IdRange): RangePos | null {
    const o = this.order(sid);
    const r0 = o.rowIdx.get(r.r0), r1 = o.rowIdx.get(r.r1), c0 = o.colIdx.get(r.c0), c1 = o.colIdx.get(r.c1);
    if (r0 === undefined || r1 === undefined || c0 === undefined || c1 === undefined) return null;
    return { r0: Math.min(r0, r1), r1: Math.max(r0, r1), c0: Math.min(c0, c1), c1: Math.max(c0, c1) };
  }

  /** Formula id context for cells on sheet sid. */
  idContext(sid: string): IdContext {
    return {
      sheetId: sid,
      sheetIdByName: (n) => this.sheetIdByName(n),
      sheetNameById: (id) => (this.sheetIds().includes(id) ? this.sheetName(id) : undefined),
      rowId: (s, i) => { if (i >= this.rowCount(s)) return undefined; return this.order(s).rowIds[i]; },
      colId: (s, i) => { if (i >= this.colCount(s)) return undefined; return this.order(s).colIds[i]; },
      rowIndex: (s, id) => this.order(s).rowIdx.get(id),
      colIndex: (s, id) => this.order(s).colIdx.get(id),
    };
  }

  colWidth(sid: string, col: number): number {
    const id = this.order(sid).colIds[col];
    return (id && this.colWidths(sid).get(id)) || DEFAULT_COL_W;
  }

  rowHeight(sid: string, row: number): number {
    const id = this.order(sid).rowIds[row];
    return (id && this.rowHeights(sid).get(id)) || DEFAULT_ROW_H;
  }

  describeSheet(sid: string): string {
    return `${this.sheetName(sid)} (${this.rowCount(sid)} Zeilen × ${this.colCount(sid)} Spalten bis ${colName(this.colCount(sid) - 1)})`;
  }
}

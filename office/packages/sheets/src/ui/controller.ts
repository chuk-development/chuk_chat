/**
 * SheetsController: the editor state outside React. Owns the workbook,
 * the IronCalc engine, the undo manager, the selection, cell editing,
 * presence and all commands. React components read it and call it.
 */
import * as Y from 'yjs';
import { prepareImageBytes } from '../security/image';
import { safeImageSrc } from '../security/url';
import type { Awareness } from 'y-protocols/awareness';
import { CalcEngine, CELL_BOOL, CELL_ERROR, CELL_NUMBER } from '../engine/engine';
import { DisplayEngine } from '../engine/worker-engine';
import { cellA1, colName, normRange, parseRange, rangeA1, type CellPos, type RangePos } from '../model/a1';
import { findRefs, FUNCTIONS, functionInfo, type FunctionInfo } from '../model/formula';
import { SheetOps, type Clip, type StylePatch } from '../model/ops';
import type { BlobStore, BorderSide, CellStyle, ChartSpec, ChartType, CommentAuthor, EditorApi, IdRange, OfficeToolset, OfficeUser, PaneThread, SheetCommentsApi, ValidationRule } from '../model/types';
import { CELL_STYLES, type SheetComment } from '../model/ops';
import { CATEGORY_COMMANDS } from '../engine/functions-de';
import { printHtml } from './print';
import { Workbook, splitKey } from '../model/workbook';
import { AiOrigin, createSheetsToolset, NUMBER_FORMATS } from '../ai/toolset';
import { collectWorkbookData, loadWorkbookData } from '../io/data';
import { AxisLayout } from './layout';
import { CfEvaluator } from './cf';
import { parseHtmlTable, parseTsv, toHtml, toTsv } from './clipboard';

export interface Selection { ranges: RangePos[]; active: CellPos; anchor: CellPos }

export interface EditState {
  sid: string;
  row: number;
  col: number;
  text: string;
  caret: number;
  /** enter: arrows commit (typing replaced the cell); edit: arrows move the caret (F2, double click). */
  mode: 'enter' | 'edit';
  source: 'cell' | 'bar';
  /** The reference inserted by pointing (click or arrows), replaced on the next point. */
  point?: { start: number; end: number; anchor: CellPos; cur: CellPos };
}

export interface RemotePresence { clientId: number; user: OfficeUser; ranges: RangePos[]; active: CellPos | null; editing: boolean; /** ms the name label stays (0 = hidden) */ labelMs: number }

/** How long the name label of another user shows after they move. */
export const LABEL_MS = 4000;

/** Package dialogs (drawn by Dialogs.tsx). */
export type Dialog =
  | { kind: 'function'; category?: number; query?: string }
  | { kind: 'formatCells'; tab?: 'number' | 'align' | 'font' | 'border' | 'fill' | 'protect' }
  | { kind: 'names' }
  | { kind: 'cf' }
  | { kind: 'validation'; preset?: Partial<ValidationRule> }
  | { kind: 'pivot'; id?: string }
  | { kind: 'sort' }
  | { kind: 'textToColumns' }
  | { kind: 'removeDuplicates' }
  | { kind: 'protect'; whole?: boolean }
  | { kind: 'link' }
  | { kind: 'symbol' }
  | { kind: 'chart'; id: string }
  | { kind: 'print' }
  | { kind: 'sparkline' }
  | { kind: 'cellStyles' }
  | { kind: 'note'; row: number; col: number };

export type Menu =
  | { kind: 'context'; x: number; y: number; target: 'cell' | 'row' | 'col' }
  | { kind: 'filter'; x: number; y: number; col: number }
  | { kind: 'validation'; x: number; y: number; row: number; col: number }
  | { kind: 'sheet'; x: number; y: number; sid: string };

export const REF_COLORS = ['#2563eb', '#dc2626', '#9333ea', '#ea580c', '#0891b2', '#c026d3', '#65a30d', '#ca8a04'];

export const DEFAULT_ROWS_GROW = 1000;

export interface Completion {
  kind: 'list';
  items: FunctionInfo[];
  index: number;
  replaceFrom: number;
}
export interface SignatureHelp { kind: 'sig'; fn: FunctionInfo; arg: number }

/** The local user's origin for transactions (tracked by the undo manager). */
export class UserOrigin {
  readonly kind = 'user' as const;
  constructor(readonly userId: string) {}
}

export class SheetsController {
  readonly wb: Workbook;
  readonly engine: CalcEngine;
  readonly ops: SheetOps;
  readonly cf: CfEvaluator;
  readonly undo: Y.UndoManager;
  readonly origin: UserOrigin;
  readonly toolset: OfficeToolset;
  readonly api: EditorApi;

  sid: string;
  sel: Selection = { ranges: [{ r0: 0, c0: 0, r1: 0, c1: 0 }], active: { row: 0, col: 0 }, anchor: { row: 0, col: 0 } };
  edit: EditState | null = null;
  completion: Completion | SignatureHelp | null = null;
  clip: Clip | null = null;
  marquee: { sid: string; range: RangePos } | null = null;
  menu: Menu | null = null;
  findOpen: false | 'find' | 'replace' = false;
  message: { text: string; kind: 'info' | 'error' } | null = null;
  selectedChart: string | null = null;
  scroll = new Map<string, { x: number; y: number }>();
  scrollRequest: { x?: number; y?: number } | null = null;
  viewport = { w: 800, h: 600 };
  focusRequest = 0;

  // ---- round 2 view state (local to this user, like Google Sheets) ----
  /** Comment-only (mode 'suggest'): comments yes, cell changes no. */
  commentOnly = false;
  zoom = 1;
  showFormulas = false;
  formulaBarVisible = true;
  viewMode: 'normal' | 'page' = 'normal';
  dialog: Dialog | null = null;
  /** Format painter: the copied look; sticky = stays on after one use (double click). */
  painter: { clip: Clip; sticky: boolean } | null = null;
  /** Trace arrows (precedents/dependents) on the active sheet. */
  traces: { from: { sid: string; row: number; col: number }; to: { sid: string; row: number; col: number } }[] = [];
  /** Open comment card: thread id, 'draft' for a new one, or a note. */
  card: { kind: 'thread' | 'draft' | 'note'; row: number; col: number; id?: string; sticky?: boolean } | null = null;
  activeComment: string | null = null;
  /** Last pointer was a finger (selection handles, no keyboard on tap). */
  touch = false;
  blobs?: BlobStore;
  /** Blob ref → object URL. */
  imageUrls = new Map<string, string>();
  selectedImage: string | null = null;
  /** A file input the editor opens for insert.image / data.get (set by the UI). */
  pickFile: ((accept: string, onFile: (f: File) => void) => void) | null = null;

  private version = 0;
  private listeners = new Set<() => void>();
  private layoutCache = new Map<string, { rows: AxisLayout; cols: AxisLayout }>();
  private statsCache: { key: string; out: Record<string, string | number> } | null = null;
  private emitQueued = false;
  private messageTimer: ReturnType<typeof setTimeout> | null = null;

  constructor(readonly doc: Y.Doc, readonly awareness: Awareness, readonly user: OfficeUser, public readOnly = false, opts: { worker?: boolean; commentOnly?: boolean; blobs?: BlobStore } = {}) {
    this.wb = new Workbook(doc);
    this.commentOnly = !!opts.commentOnly;
    if (this.commentOnly) this.readOnly = true;
    this.blobs = opts.blobs;
    this.origin = new UserOrigin(user.id);
    // Create the first sheet only for a new document.
    this.wb.ensureInit(this.origin);
    // Browser: formulas are calculated in a worker; Node/tests: in this thread.
    const useWorker = opts.worker ?? (typeof Worker !== 'undefined' && typeof window !== 'undefined');
    this.engine = useWorker ? new DisplayEngine(this.wb) : new CalcEngine(this.wb);
    this.ops = new SheetOps(this.wb, this.engine);
    this.cf = new CfEvaluator(this.wb, this.engine);
    this.sid = this.wb.sheetIds()[0];
    const scope: Y.AbstractType<unknown>[] = [this.wb.sheetList, this.wb.styles, this.wb.names] as Y.AbstractType<unknown>[];
    for (const sid of this.wb.sheetIds()) scope.push(...this.wb.sheetTypes(sid));
    this.undo = new Y.UndoManager(scope, { trackedOrigins: new Set<unknown>([this.origin, AiOrigin]), captureTimeout: 0 });
    this.undo.on('stack-item-added', (e: { stackItem: { meta: Map<string, unknown> } }) => {
      e.stackItem.meta.set('sel', { sid: this.sid, sel: structuredClone(this.sel) });
    });
    this.undo.on('stack-item-popped', (e: { stackItem: { meta: Map<string, unknown> } }) => {
      const s = e.stackItem.meta.get('sel') as { sid: string; sel: Selection } | undefined;
      if (s && this.wb.sheetIds().includes(s.sid)) { this.sid = s.sid; this.sel = s.sel; this.publishPresence(); }
    });
    doc.on('afterTransaction', this.onTxn);
    this.engine.onChange(() => this.invalidateFilterLayouts());
    awareness.on('change', this.onAwareness);
    if (!awareness.getLocalState()?.user) awareness.setLocalStateField('user', user);
    this.toolset = createSheetsToolset({
      wb: this.wb, engine: this.engine, ops: this.ops, activeSheet: () => this.sid,
      user: () => ({ id: 'ai', name: 'KI-Assistent', color: '#7c3aed' }),
      guard: (sid, r) => this.protectionProblem(sid, r),
      render: (sid, r) => this.renderRange(sid, r),
      known: () => this.knownPeople().map((p) => p.name),
    });
    this.api = this.makeApi();
    this.publishPresence();
  }

  private cleanups: (() => void)[] = [];

  destroy(): void {
    for (const c of this.cleanups) c();
    for (const u of this.imageUrls.values()) if (u.startsWith('blob:')) try { URL.revokeObjectURL(u); } catch { /* ignore */ }
    this.doc.off('afterTransaction', this.onTxn);
    this.awareness.off('change', this.onAwareness);
    this.awareness.setLocalStateField('sheets', null);
    this.undo.destroy();
    this.engine.destroy();
    this.wb.destroy();
  }

  // ---- change notification -------------------------------------------------
  subscribe = (fn: () => void): (() => void) => {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  };
  getVersion = (): number => this.version;

  emit(): void {
    this.version++;
    if (this.emitQueued) return;
    this.emitQueued = true;
    queueMicrotask(() => {
      this.emitQueued = false;
      for (const l of this.listeners) l();
    });
  }

  private onTxn = (tr: Y.Transaction) => {
    let sheetsChanged = false;
    for (const type of tr.changed.keys()) {
      const name = this.wb.typeName(type as Y.AbstractType<unknown>);
      if (!name) continue;
      const m = /^(rows|cols|rowh|colw|rhide|chide|filter|groups):(.+)$/.exec(name);
      if (m) this.layoutCache.delete(m[2]);
      if (name === 'sheets' || name.startsWith('meta:')) sheetsChanged = true;
    }
    if (sheetsChanged) {
      for (const sid of this.wb.sheetIds()) this.undo.addToScope(this.wb.sheetTypes(sid));
      if (!this.wb.sheetIds().includes(this.sid)) {
        this.sid = this.wb.sheetIds()[0];
        this.resetSelection();
      }
    }
    this.statsCache = null;
    this.emit();
  };

  private invalidateFilterLayouts() {
    for (const sid of this.wb.sheetIds()) {
      if ([...this.wb.filter(sid).keys()].some((k) => k.startsWith('c:'))) this.layoutCache.delete(sid);
    }
  }

  private onAwareness = (_c: unknown, origin: unknown) => {
    if (origin === 'local') return;
    this.emit();
  };

  // ---- layout ---------------------------------------------------------------
  layout(sid = this.sid): { rows: AxisLayout; cols: AxisLayout } {
    let l = this.layoutCache.get(sid);
    if (l) return l;
    const o = this.wb.order(sid);
    const rh = this.wb.rowHeights(sid), cw = this.wb.colWidths(sid);
    const hr = this.wb.hiddenRows(sid), hc = this.wb.hiddenCols(sid);
    const filtered = this.ops.filteredRows(sid);
    const cr = this.ops.collapsedLines(sid, 'row'), cc = this.ops.collapsedLines(sid, 'col');
    const z = this.zoom;
    const rows = new AxisLayout(o.rowIds.length, (i) => {
      const id = o.rowIds[i];
      if (hr.size && hr.get(id)) return 0;
      if (filtered.size && filtered.has(i)) return 0;
      if (cr.size && cr.has(i)) return 0;
      const h = (rh.size && rh.get(id)) || 24;
      return z === 1 ? h : Math.max(4, Math.round(h * z));
    });
    const cols = new AxisLayout(o.colIds.length, (i) => {
      const id = o.colIds[i];
      if (hc.size && hc.get(id)) return 0;
      if (cc.size && cc.has(i)) return 0;
      const w = (cw.size && cw.get(id)) || 100;
      return z === 1 ? w : Math.max(4, Math.round(w * z));
    });
    l = { rows, cols };
    this.layoutCache.set(sid, l);
    return l;
  }

  frozen(sid = this.sid): { rows: number; cols: number } {
    const m = this.wb.meta(sid);
    return { rows: (m.get('frozenRows') as number) || 0, cols: (m.get('frozenCols') as number) || 0 };
  }

  // ---- presence -------------------------------------------------------------
  publishPresence(): void {
    const o = this.wb.order(this.sid);
    const ranges: IdRange[] = this.sel.ranges.map((r) => ({
      r0: o.rowIds[r.r0] ?? '', c0: o.colIds[r.c0] ?? '', r1: o.rowIds[Math.min(r.r1, o.rowIds.length - 1)] ?? '', c1: o.colIds[Math.min(r.c1, o.colIds.length - 1)] ?? '',
    }));
    const a = this.sel.active;
    this.awareness.setLocalStateField('sheets', {
      sid: this.sid,
      ranges,
      active: { r: o.rowIds[a.row], c: o.colIds[a.col] },
      editing: !!this.edit,
    });
  }

  private remoteSeen = new Map<number, { key: string; t: number }>();

  remotePresence(): RemotePresence[] {
    const out: RemotePresence[] = [];
    const now = Date.now();
    const o = this.wb.order(this.sid);
    for (const [clientId, st] of this.awareness.getStates()) {
      if (clientId === this.awareness.clientID) continue;
      const s = st?.sheets as { sid: string; ranges: IdRange[]; active: { r: string; c: string }; editing?: boolean } | null | undefined;
      const user = st?.user as OfficeUser | undefined;
      if (!s || !user || s.sid !== this.sid) continue;
      const ranges = s.ranges.map((r) => this.wb.fromIdRange(this.sid, r)).filter((r): r is RangePos => !!r);
      const ar = o.rowIdx.get(s.active?.r), ac = o.colIdx.get(s.active?.c);
      const key = JSON.stringify([s.ranges, s.active, s.editing]);
      const seen = this.remoteSeen.get(clientId);
      if (!seen || seen.key !== key) this.remoteSeen.set(clientId, { key, t: now });
      const age = now - (this.remoteSeen.get(clientId)?.t ?? now);
      const labelMs = s.editing ? LABEL_MS : Math.max(0, LABEL_MS - age);
      out.push({ clientId, user, ranges, active: ar !== undefined && ac !== undefined ? { row: ar, col: ac } : null, editing: !!s.editing, labelMs });
    }
    return out;
  }

  // ---- selection ------------------------------------------------------------
  private resetSelection() {
    this.sel = { ranges: [{ r0: 0, c0: 0, r1: 0, c1: 0 }], active: { row: 0, col: 0 }, anchor: { row: 0, col: 0 } };
  }

  /** The merged area that contains a cell, if any. */
  mergeAt(row: number, col: number, sid = this.sid): RangePos | null {
    if (!this.wb.merges(sid).size) return null;
    for (const m of this.ops.mergedAreas(sid)) if (row >= m.r0 && row <= m.r1 && col >= m.c0 && col <= m.c1) return m;
    return null;
  }

  /** Grows a range so it covers every merged area it touches. */
  expandForMerges(r: RangePos): RangePos {
    if (!this.wb.merges(this.sid).size) return r;
    let out = { ...r };
    let changed = true;
    const merges = this.ops.mergedAreas(this.sid);
    while (changed) {
      changed = false;
      for (const m of merges) {
        if (m.r1 >= out.r0 && m.r0 <= out.r1 && m.c1 >= out.c0 && m.c0 <= out.c1) {
          const n = { r0: Math.min(out.r0, m.r0), c0: Math.min(out.c0, m.c0), r1: Math.max(out.r1, m.r1), c1: Math.max(out.c1, m.c1) };
          if (n.r0 !== out.r0 || n.r1 !== out.r1 || n.c0 !== out.c0 || n.c1 !== out.c1) { out = n; changed = true; }
        }
      }
    }
    return out;
  }

  selectCell(row: number, col: number, opts: { extend?: boolean; add?: boolean } = {}): void {
    row = Math.max(0, Math.min(row, this.wb.rowCount(this.sid) - 1));
    col = Math.max(0, Math.min(col, this.wb.colCount(this.sid) - 1));
    if (opts.extend) {
      const a = this.sel.anchor;
      const r = this.expandForMerges(normRange({ r0: a.row, c0: a.col, r1: row, c1: col }));
      const ranges = [...this.sel.ranges];
      ranges[ranges.length - 1] = r;
      this.sel = { ...this.sel, ranges };
    } else {
      const m = this.mergeAt(row, col);
      const r = m ?? { r0: row, c0: col, r1: row, c1: col };
      const cell = m ? { row: m.r0, col: m.c0 } : { row, col };
      this.sel = { ranges: opts.add ? [...this.sel.ranges, r] : [r], active: cell, anchor: { row, col } };
    }
    this.selectedChart = null;
    this.afterSelect();
  }

  selectRange(r: RangePos, add = false): void {
    const n = normRange(r);
    this.sel = { ranges: add ? [...this.sel.ranges, n] : [n], active: { row: n.r0, col: n.c0 }, anchor: { row: n.r0, col: n.c0 } };
    this.afterSelect();
  }

  selectRows(r0: number, r1: number, opts: { add?: boolean; extend?: boolean } = {}): void {
    const cc = this.wb.colCount(this.sid) - 1;
    if (opts.extend) r0 = this.sel.anchor.row;
    const r = normRange({ r0, r1, c0: 0, c1: cc });
    this.sel = { ranges: opts.add ? [...this.sel.ranges, r] : [r], active: { row: Math.min(r0, r1), col: 0 }, anchor: { row: r0, col: 0 } };
    if (opts.extend) this.sel.active = { row: this.sel.anchor.row, col: 0 };
    this.afterSelect();
  }

  selectCols(c0: number, c1: number, opts: { add?: boolean; extend?: boolean } = {}): void {
    const rc = this.wb.rowCount(this.sid) - 1;
    if (opts.extend) c0 = this.sel.anchor.col;
    const r = normRange({ r0: 0, r1: rc, c0, c1 });
    this.sel = { ranges: opts.add ? [...this.sel.ranges, r] : [r], active: { row: 0, col: Math.min(c0, c1) }, anchor: { row: 0, col: c0 } };
    if (opts.extend) this.sel.active = { row: 0, col: this.sel.anchor.col };
    this.afterSelect();
  }

  selectAll(): void {
    this.selectRange({ r0: 0, c0: 0, r1: this.wb.rowCount(this.sid) - 1, c1: this.wb.colCount(this.sid) - 1 });
  }

  private afterSelect() {
    this.marqueeKeepOrClear();
    this.statsCache = null;
    this.publishPresence();
    this.emit();
  }

  private marqueeKeepOrClear() { /* copy marquee stays until Esc or edit */ }

  get range(): RangePos { return this.sel.ranges[this.sel.ranges.length - 1]; }

  private isEmpty(row: number, col: number): boolean {
    const v = this.wb.getCell(this.sid, row, col);
    return v === undefined || v === '';
  }

  /** Arrow keys (with Ctrl = to the data edge, Shift = extend). */
  move(dr: number, dc: number, opts: { extend?: boolean; jump?: boolean } = {}): void {
    const { rows, cols } = this.layout();
    // Moving from a selection end when extending, from the active cell otherwise.
    let from: CellPos = this.sel.active;
    if (opts.extend) {
      const r = this.range, a = this.sel.anchor;
      from = { row: a.row === r.r0 ? r.r1 : r.r0, col: a.col === r.c0 ? r.c1 : r.c0 };
    } else {
      const m = this.mergeAt(from.row, from.col);
      if (m) from = { row: dr > 0 ? m.r1 : m.r0, col: dc > 0 ? m.c1 : m.c0 };
    }
    let row = from.row, col = from.col;
    if (opts.jump) {
      [row, col] = this.edgeFrom(row, col, dr, dc);
    } else {
      if (dr) {
        const n = rows.step(row, dr);
        if (n === row && dr > 0 && row === this.wb.rowCount(this.sid) - 1) {
          this.ops.growGrid(this.sid, this.wb.rowCount(this.sid) + DEFAULT_ROWS_GROW, 0, this.origin);
          row = row + 1;
        } else row = n;
      }
      if (dc) {
        const n = cols.step(col, dc);
        if (n === col && dc > 0 && col === this.wb.colCount(this.sid) - 1) {
          this.ops.growGrid(this.sid, 0, this.wb.colCount(this.sid) + 26, this.origin);
          col = col + 1;
        } else col = n;
      }
    }
    if (opts.extend) {
      const a = this.sel.anchor;
      const r = this.expandForMerges(normRange({ r0: a.row, c0: a.col, r1: row, c1: col }));
      const ranges = [...this.sel.ranges];
      ranges[ranges.length - 1] = r;
      this.sel = { ...this.sel, ranges };
      this.ensureVisible(row, col);
      this.afterSelect();
    } else {
      this.selectCell(row, col);
      this.ensureVisible(this.sel.active.row, this.sel.active.col);
    }
  }

  private edgeFrom(row: number, col: number, dr: number, dc: number): [number, number] {
    const maxR = this.wb.rowCount(this.sid) - 1, maxC = this.wb.colCount(this.sid) - 1;
    const inside = (r: number, c: number) => r >= 0 && c >= 0 && r <= maxR && c <= maxC;
    let r = row + dr, c = col + dc;
    if (!inside(r, c)) return [row, col];
    if (!this.isEmpty(row, col) && !this.isEmpty(r, c)) {
      while (inside(r + dr, c + dc) && !this.isEmpty(r + dr, c + dc)) { r += dr; c += dc; }
      return [r, c];
    }
    // Next filled cell (search only up to the used area, then the grid end).
    const used = this.wb.usedRange(this.sid);
    while (inside(r, c) && this.isEmpty(r, c)) {
      if (used && ((dr > 0 && r > used.r1) || (dc > 0 && c > used.c1))) return [dr ? maxR : r, dc ? maxC : c];
      r += dr; c += dc;
    }
    if (!inside(r, c)) return [dr ? (dr > 0 ? maxR : 0) : row, dc ? (dc > 0 ? maxC : 0) : col];
    return [r, c];
  }

  /** Enter/Tab: moves inside a multi-cell selection, else to the next cell. */
  advance(dr: number, dc: number): void {
    const r = this.range;
    const multi = this.sel.ranges.length === 1 && (r.r0 !== r.r1 || r.c0 !== r.c1);
    if (!multi) { this.move(dr, dc); return; }
    let { row, col } = this.sel.active;
    if (dr) {
      row += dr;
      if (row > r.r1) { row = r.r0; col = col + 1 > r.c1 ? r.c0 : col + 1; }
      if (row < r.r0) { row = r.r1; col = col - 1 < r.c0 ? r.c1 : col - 1; }
    } else {
      col += dc;
      if (col > r.c1) { col = r.c0; row = row + 1 > r.r1 ? r.r0 : row + 1; }
      if (col < r.c0) { col = r.c1; row = row - 1 < r.r0 ? r.r1 : row - 1; }
    }
    this.sel = { ...this.sel, active: { row, col } };
    this.ensureVisible(row, col);
    this.afterSelect();
  }

  ensureVisible(row: number, col: number): void {
    const { rows, cols } = this.layout();
    const fz = this.frozen();
    const s = this.scroll.get(this.sid) ?? { x: 0, y: 0 };
    const headW = this.headerWidth(), headH = this.headH();
    const fw = cols.pos(fz.cols), fh = rows.pos(fz.rows);
    const vw = this.viewport.w - headW, vh = this.viewport.h - headH;
    let { x, y } = s;
    if (row >= fz.rows) {
      const top = rows.pos(row) - fh, bottom = rows.pos(row + 1) - fh;
      if (top < y) y = top;
      else if (bottom > y + vh - fh) y = bottom - (vh - fh);
    }
    if (col >= fz.cols) {
      const left = cols.pos(col) - fw, right = cols.pos(col + 1) - fw;
      if (left < x) x = left;
      else if (right > x + vw - fw) x = Math.min(left, right - (vw - fw));
    }
    if (x !== s.x || y !== s.y) {
      this.scrollRequest = { x: Math.max(0, x), y: Math.max(0, y) };
      this.scroll.set(this.sid, { x: Math.max(0, x), y: Math.max(0, y) });
    }
  }

  /** Width of the row header (0 when headings are hidden) plus the row-group gutter. */
  headerWidth(): number {
    return this.rowHeadW() + this.gutter().x;
  }

  rowHeadW(): number {
    if (!this.ops.sheetFlag(this.sid, 'headings')) return 0;
    const n = String(this.wb.rowCount(this.sid)).length;
    return Math.max(44, n * 8 + 12);
  }

  /** Height of the column header (0 when hidden) plus the column-group gutter. */
  headH(): number {
    return (this.ops.sheetFlag(this.sid, 'headings') ? 24 : 0) + this.gutter().y;
  }

  /** Room for outline buttons: 16 px per group level (rows on the left, columns on top). */
  gutter(): { x: number; y: number } {
    if (!this.wb.groups(this.sid).size) return { x: 0, y: 0 };
    const lr = Math.max(0, ...this.ops.groupList(this.sid, 'row').map((g) => g.level));
    const lc = Math.max(0, ...this.ops.groupList(this.sid, 'col').map((g) => g.level));
    return { x: lr ? lr * 16 + 8 : 0, y: lc ? lc * 16 + 8 : 0 };
  }

  setActiveSheet(sid: string): void {
    if (sid === this.sid || !this.wb.sheetIds().includes(sid)) return;
    if (this.edit && !this.edit.text.startsWith('=')) this.commitEdit('none');
    this.sid = sid;
    this.resetSelection();
    this.selectedChart = null;
    this.menu = null;
    this.layoutCache.delete(sid);
    this.publishPresence();
    this.emit();
  }

  // ---- editing --------------------------------------------------------------
  canEdit(): boolean { return !this.readOnly; }
  canComment(): boolean { return !this.readOnly || this.commentOnly; }

  beginEdit(mode: 'enter' | 'edit', text?: string, source: 'cell' | 'bar' = 'cell'): void {
    if (!this.canEdit()) return;
    const { row, col } = this.sel.active;
    const prot = this.protectionProblem(this.sid, { r0: row, c0: col, r1: row, c1: col });
    if (prot) { this.flash(prot, 'error'); return; }
    // Spill children show the anchor's formula but are not edited (Excel).
    if (this.engine.virtualAt(this.sid, row, col) && text === undefined) {
      const sp = this.engine.spillAt(this.sid, row, col);
      if (sp && (sp.row !== row || sp.col !== col)) { this.flash('Teil eines übergelaufenen Bereichs. Bearbeite die Formel in ' + cellA1(sp.row, sp.col) + '.'); return; }
    }
    const t = text ?? this.ops.editText(this.sid, row, col);
    this.edit = { sid: this.sid, row, col, text: t, caret: t.length, mode, source };
    this.updateCompletion();
    this.publishPresence();
    this.emit();
  }

  setEditText(text: string, caret: number, source?: 'cell' | 'bar'): void {
    if (!this.edit) return;
    this.edit = { ...this.edit, text, caret, point: undefined, ...(source ? { source } : {}) };
    this.updateCompletion();
    this.emit();
  }

  setEditCaret(caret: number): void {
    if (!this.edit) return;
    this.edit = { ...this.edit, caret };
    this.updateCompletion();
    this.emit();
  }

  /** Is the caret at a place where a click or arrow inserts a reference? */
  canPoint(): boolean {
    const e = this.edit;
    if (!e || !e.text.startsWith('=')) return false;
    if (e.point && e.caret === e.point.end) return true;
    if (e.mode !== 'enter' && e.source !== 'cell' && e.source !== 'bar') return false;
    const before = e.text.slice(0, e.caret);
    return /[=(;+\-*/^&<>:]\s*$/.test(before);
  }

  /** Inserts or replaces the pointed reference (click/drag/arrows while editing a formula). */
  pointAt(anchor: CellPos, cur: CellPos, sid = this.sid): void {
    const e = this.edit;
    if (!e) return;
    const r = normRange({ r0: anchor.row, c0: anchor.col, r1: cur.row, c1: cur.col });
    let ref = rangeA1(r);
    if (sid !== e.sid) ref = quote(this.wb.sheetName(sid)) + '!' + ref;
    const start = e.point && e.caret === e.point.end ? e.point.start : e.caret;
    const end = e.point && e.caret === e.point.end ? e.point.end : e.caret;
    const text = e.text.slice(0, start) + ref + e.text.slice(end);
    this.edit = { ...e, text, caret: start + ref.length, point: { start, end: start + ref.length, anchor, cur } };
    this.updateCompletion();
    this.emit();
  }

  /** Arrow keys while pointing. Returns false when not pointing. */
  pointMove(dr: number, dc: number, extend: boolean): boolean {
    const e = this.edit;
    if (!e || e.mode !== 'enter' || !this.canPoint()) return false;
    const base = e.point ? e.point.cur : { row: e.row, col: e.col };
    const { rows, cols } = this.layout();
    const cur = { row: dr ? rows.step(base.row, dr) : base.row, col: dc ? cols.step(base.col, dc) : base.col };
    const anchor = extend && e.point ? e.point.anchor : cur;
    this.pointAt(anchor, cur);
    this.ensureVisible(cur.row, cur.col);
    return true;
  }

  commitEdit(move: 'down' | 'up' | 'right' | 'left' | 'none', opts: { all?: boolean } = {}): boolean {
    const e = this.edit;
    if (!e) return true;
    let text = e.text;
    // Close open parentheses like Excel.
    if (text.startsWith('=')) {
      const open = (text.replace(/"[^"]*"/g, '').match(/\(/g)?.length ?? 0) - (text.replace(/"[^"]*"/g, '').match(/\)/g)?.length ?? 0);
      if (open > 0) text += ')'.repeat(open);
    }
    const msg = this.ops.checkValidation(e.sid, e.row, e.col, text) ?? this.protectionProblem(e.sid, { r0: e.row, c0: e.col, r1: e.row, c1: e.col });
    if (msg) { this.flash(msg, 'error'); return false; }
    const original = this.ops.editText(e.sid, e.row, e.col);
    this.edit = null;
    this.completion = null;
    if (text !== original) {
      if (opts.all && this.sel.ranges.length) {
        this.doc.transact(() => {
          this.ops.setCellInput(e.sid, e.row, e.col, text, this.origin);
          const clip = this.ops.copy(e.sid, { r0: e.row, c0: e.col, r1: e.row, c1: e.col });
          for (const r of this.sel.ranges) this.ops.paste(e.sid, r.r0, r.c0, clip, this.origin, { target: r });
        }, this.origin);
      } else this.ops.setCellInput(e.sid, e.row, e.col, text, this.origin);
      if (this.wb.getStyle(e.sid, e.row, e.col).align?.wrap) {
        // Recalculated text can be longer; measure after the engine is done.
        void this.engine.idle().then(() => this.autoRowHeight(e.row, e.row, e.sid));
      }
    }
    if (this.sid !== e.sid) this.setActiveSheet(e.sid);
    if (move === 'down') this.advance(1, 0);
    else if (move === 'up') this.advance(-1, 0);
    else if (move === 'right') this.advance(0, 1);
    else if (move === 'left') this.advance(0, -1);
    this.marquee = null;
    this.publishPresence();
    this.focusRequest++;
    this.emit();
    return true;
  }

  cancelEdit(): void {
    if (!this.edit) return;
    const e = this.edit;
    this.edit = null;
    this.completion = null;
    if (this.sid !== e.sid) this.setActiveSheet(e.sid);
    this.publishPresence();
    this.focusRequest++;
    this.emit();
  }

  /** References of the formula being edited, with colors (for the grid). */
  editRefs(): { range: RangePos; color: string; sid: string }[] {
    const e = this.edit;
    if (!e || !e.text.startsWith('=')) return [];
    const out: { range: RangePos; color: string; sid: string }[] = [];
    findRefs(e.text, 'de').forEach((r, i) => {
      const sid = r.sheet ? this.wb.sheetIdByName(r.sheet) : e.sid;
      if (!sid) return;
      const range = normRange({ r0: r.r0.idx, c0: r.c0.idx, r1: Math.min(r.r1.idx, this.wb.rowCount(sid) - 1), c1: Math.min(r.c1.idx, this.wb.colCount(sid) - 1) });
      out.push({ range, color: REF_COLORS[i % REF_COLORS.length], sid });
    });
    return out;
  }

  private updateCompletion() {
    const e = this.edit;
    this.completion = null;
    if (!e || !e.text.startsWith('=')) return;
    const c = this.engine.completion(e.sid, e.row, e.col, e.text, e.caret);
    if (!c) return;
    for (const x of c.expecting) {
      if (typeof x === 'object' && 'FunctionName' in x) {
        const p = x.FunctionName.toUpperCase();
        if (!p) continue;
        const items = FUNCTIONS.filter((f) => f.de.startsWith(p)).sort((a, b) => a.de.length - b.de.length || a.de.localeCompare(b.de)).slice(0, 12);
        if (items.length && !(items.length === 1 && items[0].de === p && e.text[e.caret] === '(')) {
          // IronCalc counts from after the leading "=".
          this.completion = { kind: 'list', items, index: 0, replaceFrom: c.replace_from + (e.text.startsWith('=') ? 1 : 0) };
          return;
        }
      }
    }
    for (const x of c.expecting) {
      if (typeof x === 'object' && 'Argument' in x) {
        const fn = functionInfo(x.Argument[0], 'de');
        if (fn) { this.completion = { kind: 'sig', fn, arg: x.Argument[1] }; return; }
      }
    }
  }

  completionMove(d: number): void {
    if (this.completion?.kind !== 'list') return;
    const n = this.completion.items.length;
    this.completion = { ...this.completion, index: (this.completion.index + d + n) % n };
    this.emit();
  }

  acceptCompletion(i?: number): void {
    const e = this.edit, c = this.completion;
    if (!e || c?.kind !== 'list') return;
    const fn = c.items[i ?? c.index];
    const after = e.text.slice(e.caret);
    const ins = fn.de + (after.startsWith('(') ? '' : '(');
    const text = e.text.slice(0, c.replaceFrom) + ins + after;
    const caret = c.replaceFrom + ins.length + (after.startsWith('(') ? 1 : 0);
    this.edit = { ...e, text, caret, point: undefined };
    this.updateCompletion();
    this.emit();
  }

  flash(text: string, kind: 'info' | 'error' = 'info'): void {
    this.message = { text, kind };
    if (this.messageTimer) clearTimeout(this.messageTimer);
    this.messageTimer = setTimeout(() => { this.message = null; this.emit(); }, 3500);
    this.emit();
  }

  // ---- clipboard --------------------------------------------------------------
  copySelection(cut = false): { text: string; html: string } {
    const r = this.ops.clipToUsed(this.sid, this.range);
    this.clip = this.ops.copy(this.sid, r, cut);
    this.marquee = { sid: this.sid, range: r };
    const grid: string[][] = [];
    const hgrid: { text: string; style?: CellStyle; numeric?: boolean }[][] = [];
    for (let row = r.r0; row <= r.r1; row++) {
      const line: string[] = [], hline: { text: string; style?: CellStyle; numeric?: boolean }[] = [];
      for (let col = r.c0; col <= r.c1; col++) {
        const t = this.engine.formatted(this.sid, row, col);
        line.push(t);
        hline.push({ text: t, style: this.wb.getStyle(this.sid, row, col), numeric: this.engine.cellType(this.sid, row, col) === CELL_NUMBER && t !== '' });
      }
      grid.push(line);
      hgrid.push(hline);
    }
    this.emit();
    return { text: toTsv(grid), html: toHtml(hgrid) };
  }

  /** Paste: our own clip when the text matches it, else HTML, else TSV. */
  pasteData(text: string, html?: string, opts: { valuesOnly?: boolean } = {}): void {
    if (!this.canEdit()) return;
    const rows = text.replace(/\r\n?/g, '\n').replace(/\n$/, '').split('\n');
    const prot = this.protectionProblem(this.sid, { r0: this.range.r0, c0: this.range.c0, r1: Math.max(this.range.r1, this.range.r0 + rows.length - 1), c1: Math.max(this.range.c1, this.range.c0 + Math.max(...rows.map((l) => l.split('\t').length)) - 1) });
    if (prot) throw new Error(prot);
    const at = { row: this.range.r0, col: this.range.c0 };
    const own = this.clip && this.clipText(this.clip) === text.replace(/\r\n?/g, '\n').replace(/\n$/, '');
    let r: RangePos;
    if (own && this.clip) {
      const clip = this.clip;
      r = this.ops.paste(this.sid, at.row, at.col, clip, this.origin, { valuesOnly: opts.valuesOnly, target: this.range });
      if (clip.cut) { this.clip = null; this.marquee = null; }
    } else {
      const parsed = html ? parseHtmlTable(html) : null;
      if (parsed) r = this.ops.pasteText(this.sid, at.row, at.col, parsed.grid, this.origin, opts.valuesOnly ? undefined : parsed.styles);
      else r = this.ops.pasteText(this.sid, at.row, at.col, parseTsv(text), this.origin);
    }
    this.selectRange(r);
  }

  private clipText(c: Clip): string {
    const grid: string[][] = [];
    for (let row = c.range.r0; row <= c.range.r1; row++) {
      const line: string[] = [];
      for (let col = c.range.c0; col <= c.range.c1; col++) line.push(this.engine.formatted(c.sid, row, col));
      grid.push(line);
    }
    return toTsv(grid);
  }

  // ---- fill handle -----------------------------------------------------------
  fillTo(target: RangePos): void {
    if (!this.canEdit()) return;
    const src = this.range;
    const t = normRange(target);
    const prot = this.protectionProblem(this.sid, t);
    if (prot) { this.flash(prot, 'error'); return; }
    if (t.r0 === src.r0 && t.r1 === src.r1 && t.c0 === src.c0 && t.c1 === src.c1) return;
    this.ops.fill(this.sid, src, t, this.origin);
    this.selectRange(t);
  }

  // ---- status -----------------------------------------------------------------
  stats(): Record<string, string | number> {
    const key = this.sid + JSON.stringify(this.sel.ranges) + ':' + this.engine.version;
    if (this.statsCache?.key === key) return this.statsCache.out;
    let sum = 0, count = 0, nums = 0, min = Infinity, max = -Infinity;
    const seen = new Set<string>();
    const visit = (row: number, col: number) => {
      const k = row + ':' + col;
      if (seen.has(k)) return;
      seen.add(k);
      const v = this.engine.raw(this.sid, row, col);
      if (v === null || v === '') return;
      count++;
      if (typeof v === 'number') { sum += v; nums++; if (v < min) min = v; if (v > max) max = v; }
    };
    let area = 0;
    for (const r of this.sel.ranges) area += (r.r1 - r.r0 + 1) * (r.c1 - r.c0 + 1);
    if (area <= 20000) {
      for (const r of this.sel.ranges) for (let row = r.r0; row <= r.r1; row++) for (let col = r.c0; col <= r.c1; col++) visit(row, col);
    } else {
      const o = this.wb.order(this.sid);
      for (const k of this.wb.cells(this.sid).keys()) {
        const [ri, ci] = splitKey(k);
        const row = o.rowIdx.get(ri), col = o.colIdx.get(ci);
        if (row === undefined || col === undefined) continue;
        if (this.sel.ranges.some((r) => row >= r.r0 && row <= r.r1 && col >= r.c0 && col <= r.c1)) visit(row, col);
      }
    }
    const out: Record<string, string | number> = { count, numbers: nums, sum, average: nums ? sum / nums : 0, min: nums ? min : 0, max: nums ? max : 0 };
    const fmt = this.statsFormatter();
    out.text = count > 1 && nums ? `Mittelwert: ${fmt(sum / nums)} · Anzahl: ${count} · Summe: ${fmt(sum)}` : count > 1 ? `Anzahl: ${count}` : '';
    this.statsCache = { key, out };
    return out;
  }

  /** Status numbers use the format of the active cell (like Excel). */
  private statsFormatter(): (n: number) => string {
    const fmtCode = this.wb.getStyle(this.sid, this.sel.active.row, this.sel.active.col).numFmt ?? '';
    const cur = fmtCode.includes('€');
    const pct = fmtCode.includes('%');
    const nf = new Intl.NumberFormat('de-DE', { maximumFractionDigits: cur ? 0 : 2 });
    return (n: number) => (pct ? new Intl.NumberFormat('de-DE', { style: 'percent', minimumFractionDigits: 1, maximumFractionDigits: 1 }).format(n).replace(/\s?%/, ' %') : nf.format(n) + (cur ? ' €' : ''));
  }

  // ---- commands ----------------------------------------------------------------
  private styleOf(): CellStyle { return this.wb.getStyle(this.sid, this.sel.active.row, this.sel.active.col); }

  private applyAll(patch: StylePatch) {
    this.doc.transact(() => { for (const r of this.sel.ranges) this.ops.applyStyle(this.sid, r, patch, this.origin); }, this.origin);
  }

  run(command: string, args?: unknown): void {
    const a = (args ?? {}) as Record<string, unknown>;
    const sid = this.sid;
    const r = this.range;
    const mutating = !NON_MUTATING.has(command) && !(command in CATEGORY_COMMANDS);
    if (mutating && this.readOnly && !(this.commentOnly && COMMENT_COMMANDS.has(command))) {
      throw new Error(this.commentOnly ? 'Nur Kommentieren: Zellen können nicht geändert werden.' : 'Nur Lesen: Änderungen sind nicht erlaubt.');
    }
    if (mutating && !COMMENT_COMMANDS.has(command) && !SHEET_LEVEL.has(command)) {
      const prot = this.protectionProblem(sid, r, STRUCTURAL.has(command));
      if (prot) throw new Error(prot);
    }
    if (this.wb.book.get('protected') && STRUCTURE_COMMANDS.has(command) && this.wb.book.get('owner') !== this.user.id) {
      throw new Error('Die Struktur der Arbeitsmappe ist geschützt (' + String(this.wb.book.get('ownerName') ?? '') + ').');
    }
    const fmt = this.styleOf();
    switch (command) {
      case 'undo': this.undo.undo(); break;
      case 'redo': this.undo.redo(); break;
      case 'bold': this.ops.toggleFont(sid, r, 'b', this.origin); break;
      case 'italic': this.ops.toggleFont(sid, r, 'i', this.origin); break;
      case 'underline': this.ops.toggleFont(sid, r, 'u', this.origin); break;
      case 'strike': this.ops.toggleFont(sid, r, 's', this.origin); break;
      case 'fontSize': this.applyAll({ font: { sz: Number(a.size) } }); break;
      case 'fontFamily': this.applyAll({ font: { name: String(a.name) } }); break;
      case 'fontColor': this.applyAll({ font: { color: (a.color as string) || undefined } }); break;
      case 'fillColor': this.applyAll({ fill: (a.color as string) || null }); break;
      case 'align': this.applyAll({ align: { h: a.h as 'left' } }); break;
      case 'valign': this.applyAll({ align: { v: a.v as 'top' } }); break;
      case 'wrap': this.applyAll({ align: { wrap: !fmt.align?.wrap } }); this.autoRowHeight(r.r0, Math.min(r.r1, r.r0 + 500)); break;
      case 'numberFormat': this.applyAll({ numFmt: NUMBER_FORMATS[String(a.format)] ?? String(a.format) }); break;
      case 'formatCurrency': this.applyAll({ numFmt: NUMBER_FORMATS.currency }); break;
      case 'formatPercent': this.applyAll({ numFmt: NUMBER_FORMATS.percent }); break;
      case 'formatNumber': this.applyAll({ numFmt: NUMBER_FORMATS.number }); break;
      case 'formatDate': this.applyAll({ numFmt: NUMBER_FORMATS.date }); break;
      case 'formatGeneral': this.applyAll({ numFmt: null }); break;
      case 'increaseDecimals': this.applyAll({ numFmt: changeDecimals(fmt.numFmt, 1) }); break;
      case 'decreaseDecimals': this.applyAll({ numFmt: changeDecimals(fmt.numFmt, -1) }); break;
      case 'borders': {
        const side: BorderSide | null = a.kind === 'none' ? null : { style: (a.style as BorderSide['style']) ?? 'thin', color: (a.color as string) ?? '#000000' };
        this.doc.transact(() => { for (const x of this.sel.ranges) this.ops.setBorders(sid, x, (a.kind as 'all') ?? 'all', side, this.origin); }, this.origin);
        break;
      }
      case 'merge': this.ops.merge(sid, r, this.origin); this.selectCell(r.r0, r.c0); break;
      case 'mergeCenter':
        this.doc.transact(() => { this.ops.merge(sid, r, this.origin); this.ops.applyStyle(sid, { r0: r.r0, c0: r.c0, r1: r.r0, c1: r.c0 }, { align: { h: 'center' } }, this.origin); }, this.origin);
        this.selectCell(r.r0, r.c0);
        break;
      case 'unmerge': this.ops.unmerge(sid, r, this.origin); break;
      case 'toggleMerge': if (this.mergeAt(r.r0, r.c0)) this.ops.unmerge(sid, r, this.origin); else { this.ops.merge(sid, r, this.origin); this.selectCell(r.r0, r.c0); } break;
      case 'insertRowsAbove': this.ops.insertRows(sid, r.r0, Number(a.count ?? r.r1 - r.r0 + 1), this.origin); break;
      case 'insertRowsBelow': this.ops.insertRows(sid, r.r1 + 1, Number(a.count ?? r.r1 - r.r0 + 1), this.origin); break;
      case 'insertColsLeft': this.ops.insertCols(sid, r.c0, Number(a.count ?? r.c1 - r.c0 + 1), this.origin); break;
      case 'insertColsRight': this.ops.insertCols(sid, r.c1 + 1, Number(a.count ?? r.c1 - r.c0 + 1), this.origin); break;
      case 'deleteRows': this.ops.deleteRows(sid, r.r0, r.r1 - r.r0 + 1, this.origin); this.selectCell(r.r0, this.sel.active.col); break;
      case 'deleteCols': this.ops.deleteCols(sid, r.c0, r.c1 - r.c0 + 1, this.origin); this.selectCell(this.sel.active.row, r.c0); break;
      case 'hideRows': this.ops.hide(sid, 'row', r.r0, r.r1, true, this.origin); break;
      case 'hideCols': this.ops.hide(sid, 'col', r.c0, r.c1, true, this.origin); break;
      case 'unhideRows': this.ops.hide(sid, 'row', Math.max(0, r.r0 - 1), r.r1 + 1, false, this.origin); break;
      case 'unhideCols': this.ops.hide(sid, 'col', Math.max(0, r.c0 - 1), r.c1 + 1, false, this.origin); break;
      case 'freeze': this.ops.freeze(sid, Number(a.rows ?? 0), Number(a.cols ?? 0), this.origin); break;
      case 'freezeAtSelection': this.ops.freeze(sid, this.sel.active.row, this.sel.active.col, this.origin); break;
      case 'freezeFirstRow': this.ops.freeze(sid, 1, 0, this.origin); break;
      case 'unfreeze': this.ops.freeze(sid, 0, 0, this.origin); break;
      case 'setColumnWidth': this.ops.setSize(sid, 'col', r.c0, r.c1, Number(a.width), this.origin); break;
      case 'setRowHeight': this.ops.setSize(sid, 'row', r.r0, r.r1, Number(a.height), this.origin); break;
      case 'autofitColumns': this.autofit(r.c0, r.c1); break;
      case 'sortAsc': case 'sortDesc': {
        const target = this.sortTarget();
        this.ops.sort(sid, target.range, [{ col: this.sel.active.col, asc: command === 'sortAsc' }], target.header, this.origin);
        break;
      }
      case 'sort': {
        const target = a.range ? { range: parseRange(String(a.range))!, header: a.header !== false } : this.sortTarget();
        const keys = (a.keys as { col: number | string; asc?: boolean }[]) ?? [{ col: this.sel.active.col, asc: true }];
        this.ops.sort(sid, target.range, keys.map((k) => ({ col: typeof k.col === 'string' ? colIndexOf(k.col) : k.col, asc: k.asc !== false })), target.header, this.origin);
        break;
      }
      case 'toggleFilter': {
        if (this.ops.filterRange(sid)) this.ops.setFilter(sid, null, this.origin);
        else this.ops.setFilter(sid, this.currentRegion(), this.origin);
        break;
      }
      case 'setFilterCriteria': this.ops.setFilterCriteria(sid, Number(a.col), (a.criteria as never) ?? null, this.origin); break;
      case 'conditionalFormat': {
        const rule = a.rule as Parameters<SheetOps['addConditionalFormat']>[2];
        this.ops.addConditionalFormat(sid, a.range ? parseRange(String(a.range))! : r, rule ?? { kind: 'scale', min: '#F8696B', mid: '#FFEB84', max: '#63BE7B' } as never, this.origin);
        break;
      }
      case 'clearConditionalFormats': this.ops.removeConditionalFormats(sid, r, this.origin); break;
      case 'dataValidation': {
        const items = (a.items as string[] | undefined) ?? undefined;
        this.ops.addValidation(sid, r, { kind: (a.kind as 'list') ?? 'list', items, min: a.min as number | undefined, max: a.max as number | undefined, strict: a.strict !== false }, this.origin);
        break;
      }
      case 'insertChart': {
        const data = this.sel.ranges.length === 1 && (r.r1 > r.r0 || r.c1 > r.c0) ? r : this.currentRegion();
        // Right of the used area, so the chart covers no data.
        const used = this.wb.usedRange(sid);
        const col = Math.max(data.c1, used?.c1 ?? 0) + 2;
        this.ops.addChart(sid, { type: (a.type as ChartType) ?? 'column', title: a.title as string | undefined, range: data, at: { row: data.r0, col }, w: 480, h: 288 }, this.origin);
        break;
      }
      case 'deleteChart': if (this.selectedChart) { this.ops.deleteChart(sid, this.selectedChart, this.origin); this.selectedChart = null; } break;
      case 'addSheet': { const n = this.ops.addSheet(a.name as string | undefined, this.origin); this.setActiveSheet(n); break; }
      case 'renameSheet': if (!this.ops.renameSheet((a.sid as string) ?? sid, String(a.name), this.origin)) this.flash('Dieser Name ist ungültig oder schon vergeben.', 'error'); break;
      case 'deleteSheet': if (!this.ops.deleteSheet((a.sid as string) ?? sid, this.origin)) this.flash('Das letzte Blatt kann nicht gelöscht werden.', 'error'); break;
      case 'moveSheet': this.ops.moveSheet((a.sid as string) ?? sid, Number(a.to), this.origin); break;
      case 'setSheetColor': this.ops.setSheetColor((a.sid as string) ?? sid, (a.color as string) ?? null, this.origin); break;
      case 'setActiveSheet': this.setActiveSheet(String(a.sid)); break;
      case 'copy': this.copySelection(false); break;
      case 'cut': this.copySelection(true); break;
      case 'paste': if (this.clip) { const rr = this.ops.paste(sid, r.r0, r.c0, this.clip, this.origin, { target: r }); if (this.clip.cut) { this.clip = null; this.marquee = null; } this.selectRange(rr); } break;
      case 'pasteValues': if (this.clip) { const rr = this.ops.paste(sid, r.r0, r.c0, this.clip, this.origin, { valuesOnly: true, target: r }); this.selectRange(rr); } break;
      case 'clear': this.doc.transact(() => { for (const x of this.sel.ranges) this.ops.clear(sid, x, (a.what as 'all') ?? 'contents', this.origin); }, this.origin); break;
      case 'clearFormats': this.doc.transact(() => { for (const x of this.sel.ranges) this.ops.clear(sid, x, 'formats', this.origin); }, this.origin); break;
      case 'autoSum': this.autoSum(); break;
      case 'fillDown': if (r.r1 > r.r0) this.ops.fill(sid, { ...r, r1: r.r0 }, r, this.origin); break;
      case 'fillRight': if (r.c1 > r.c0) this.ops.fill(sid, { ...r, c1: r.c0 }, r, this.origin); break;
      case 'defineName': if (!this.ops.defineName(String(a.name), String(a.ref ?? rangeA1(r)), sid, this.origin)) this.flash('Ungültiger Name.', 'error'); break;
      case 'setCell': this.ops.setCellInput(sid, Number(a.row), Number(a.col), String(a.text ?? ''), this.origin); break;
      case 'select': {
        const p = parseRange(String(a.range));
        if (!p) throw new Error('Ungültiger Bereich');
        if (p.sheet) { const s2 = this.wb.sheetIdByName(p.sheet); if (s2) this.setActiveSheet(s2); }
        this.selectRange(p);
        this.ensureVisible(p.r0, p.c0);
        break;
      }
      case 'selectAll': this.selectAll(); break;
      case 'find': this.findOpen = 'find'; break;
      case 'replace': this.findOpen = 'replace'; break;
      case 'closeFind': this.findOpen = false; break;
      case 'escape': this.menu = null; this.marquee = null; this.findOpen = false; break;
      case 'addRows': this.ops.growGrid(sid, this.wb.rowCount(sid) + Number(a.count ?? DEFAULT_ROWS_GROW), 0, this.origin); break;
      case 'focus': this.focusRequest++; break;
      default: if (!this.runExtra(command, a)) throw new Error(`Unbekannter Befehl: ${command}`);
    }
    this.emit();
  }

  // ---- round 2 commands (app command ids, see README "Command map") ---------------
  private runExtra(command: string, a: Record<string, unknown>): boolean {
    const sid = this.sid;
    const r = this.range;
    const { row, col } = this.sel.active;
    const o = this.origin;
    const toggle = (cur: boolean) => (a.value === undefined ? !cur : !!a.value);
    if (command in CATEGORY_COMMANDS) {
      if (a.name) this.insertFunction(String(a.name));
      else this.dialog = { kind: 'function', category: CATEGORY_COMMANDS[command] };
      return true;
    }
    switch (command) {
      // ---- edit, clipboard, painter
      case 'format.painter':
        if (this.painter && a.value !== true) this.painter = null;
        else this.painter = { clip: this.ops.copy(sid, r), sticky: !!a.sticky };
        return true;
      case 'pasteFormats': if (this.clip) this.selectRange(this.ops.pasteFormats(sid, this.clip, r.r0, r.c0, o, r)); return true;
      case 'pasteTranspose': if (this.clip) this.selectRange(this.ops.pasteTranspose(sid, this.clip, r.r0, r.c0, o)); return true;
      // ---- insert
      case 'insert.link': {
        if (a.url === undefined) { this.dialog = { kind: 'link' }; return true; }
        this.ops.setLink(sid, r, a.url ? String(a.url) : null, o, a.text as string | undefined);
        return true;
      }
      case 'removeLink': this.ops.setLink(sid, r, null, o); return true;
      case 'insert.comment': case 'addComment': {
        if (a.text) { const id = this.addComment(String(a.text), a.cell as string | undefined); this.activeComment = id; return true; }
        this.card = { kind: 'draft', row, col, sticky: true };
        return true;
      }
      case 'replyComment': this.ops.replyComment(String(a.id), this.user, String(a.text ?? ''), o, this.knownPeople().map((p) => p.name)); return true;
      case 'resolveComment': this.ops.setCommentResolved(String(a.id), true, this.user.name, o); return true;
      case 'reopenComment': this.ops.setCommentResolved(String(a.id), false, null, o); return true;
      case 'deleteComment': case 'review.deleteComment': {
        const id = String(a.id ?? this.activeComment ?? this.ops.commentsAt(sid, row, col)[0]?.id ?? '');
        if (!id) throw new Error('Kein Kommentar ausgewählt.');
        const c = this.ops.listComments().find((t) => t.id === id);
        if (c && c.authorId !== this.user.id && this.readOnly) throw new Error('Nur eigene Kommentare können gelöscht werden.');
        this.ops.deleteComment(id, o);
        if (this.activeComment === id) this.activeComment = null;
        this.card = null;
        return true;
      }
      case 'editComment': this.ops.editComment(String(a.id), String(a.text ?? ''), o); return true;
      case 'setActiveComment': this.focusComment(a.id ? String(a.id) : null); return true;
      case 'review.prevComment': case 'review.nextComment': {
        const list = this.ops.listComments().filter((t) => !t.resolved && t.anchored);
        if (!list.length) { this.flash('Keine offenen Kommentare.'); return true; }
        const order = list.sort((x, y) => this.wb.sheetIds().indexOf(x.sid) - this.wb.sheetIds().indexOf(y.sid) || x.row - y.row || x.col - y.col);
        const cur = order.findIndex((t) => t.id === this.activeComment);
        const next = order[((cur < 0 ? (command.endsWith('next') ? -1 : 0) : cur) + (command.endsWith('nextComment') ? 1 : -1) + order.length) % order.length];
        this.focusComment(next.id);
        return true;
      }
      case 'insert.note': case 'editNote': {
        if (a.text === undefined) { this.card = { kind: 'note', row, col, sticky: true }; return true; }
        this.ops.setNote(sid, row, col, a.text ? String(a.text) : null, this.user, o);
        return true;
      }
      case 'deleteNote': this.ops.setNote(sid, row, col, null, this.user, o); return true;
      case 'insert.image': {
        if (a.src || a.data) { void this.insertImage(a); return true; }
        this.pickFile?.('image/*', (f) => void this.insertImageFile(f));
        return true;
      }
      case 'deleteImage': if (this.selectedImage) { this.ops.deleteImage(sid, this.selectedImage, o); this.selectedImage = null; } return true;
      case 'insert.shape': {
        const shape = (a.shape as 'rect' | 'ellipse' | 'triangle' | 'arrow' | 'line') ?? 'rect';
        this.ops.addImage(sid, { src: '', mime: 'image/svg+xml', shape, w: 160, h: shape === 'line' ? 24 : 100, at: { row, col: col + 1 } }, o);
        return true;
      }
      case 'insert.symbol': {
        if (!a.char) { this.dialog = { kind: 'symbol' }; return true; }
        const cur = this.edit ? this.edit.text : '';
        if (this.edit) this.setEditText(cur.slice(0, this.edit.caret) + a.char + cur.slice(this.edit.caret), this.edit.caret + String(a.char).length);
        else this.beginEdit('edit', this.ops.editText(sid, row, col) + String(a.char));
        return true;
      }
      case 'insert.table': case 'style.asTable': this.formatAsTable(a); return true;
      case 'insert.checkbox': this.ops.insertCheckboxes(sid, r, o); return true;
      case 'toggleCheckbox': this.ops.toggleCheckbox(sid, Number(a.row ?? row), Number(a.col ?? col), o); return true;
      case 'insert.dropdown': {
        if (!a.items) { this.dialog = { kind: 'validation', preset: { kind: 'list', display: 'chip' } }; return true; }
        this.ops.addValidation(sid, r, { kind: 'list', items: a.items as string[], display: 'chip', colors: a.colors as Record<string, string> | undefined, strict: a.strict !== false }, o);
        return true;
      }
      case 'insert.function': {
        if (a.name) this.insertFunction(String(a.name));
        else this.dialog = { kind: 'function' };
        return true;
      }
      case 'insert.sparkline': {
        if (!a.range) { this.dialog = { kind: 'sparkline' }; return true; }
        const p = parseRange(String(a.range));
        if (!p) throw new Error('Ungültiger Datenbereich.');
        const target = a.cell ? parseRange(String(a.cell)) : null;
        const tsid = target?.sheet ? this.wb.sheetIdByName(target.sheet) ?? sid : sid;
        this.ops.setSparkline(tsid, target?.r0 ?? row, target?.c0 ?? col, { type: (a.type as 'line') ?? 'line', sourceSid: p.sheet ? this.wb.sheetIdByName(p.sheet) ?? sid : sid, range: p, color: a.color as string | undefined }, o);
        return true;
      }
      case 'removeSparkline': this.ops.setSparkline(sid, row, col, null, o); return true;
      case 'insert.pivot': {
        if (!a.rows && !a.values) { this.dialog = { kind: 'pivot' }; return true; }
        this.createPivot(a);
        return true;
      }
      case 'editPivot': { const p = this.ops.pivotAt(sid, row, col); if (p) this.dialog = { kind: 'pivot', id: p.id }; return true; }
      case 'deletePivot': { const p = this.ops.pivotAt(sid, row, col); if (p) this.ops.deletePivot(sid, p.id, o); return true; }
      case 'insert.chart': case 'insert.chartColumn': case 'insert.chartLine': case 'insert.chartPie': case 'insert.chartBar': case 'insert.chartArea': case 'insert.chartScatter': case 'insert.chartCombo': case 'insert.chartDoughnut': {
        const type = (command === 'insert.chart' ? (a.type as ChartType) ?? 'column' : command.slice(12).toLowerCase()) as ChartType;
        const data = this.sel.ranges.length === 1 && (r.r1 > r.r0 || r.c1 > r.c0) ? r : this.currentRegion();
        const used = this.wb.usedRange(sid);
        const id = this.ops.addChart(sid, { type, title: a.title as string | undefined, range: data, at: { row: data.r0, col: Math.max(data.c1, used?.c1 ?? 0) + 2 }, w: 480, h: 288 }, o);
        const extra = JSON.parse(JSON.stringify({ axisTitles: a.axisTitles, seriesTypes: a.seriesTypes, secondary: a.secondary, stacked: a.stacked, legend: a.legend }));
        if (Object.keys(extra).length) this.ops.updateChart(sid, id, extra, o);
        this.selectedChart = id;
        return true;
      }
      case 'editChart': { const id = String(a.id ?? this.selectedChart ?? ''); if (id) { this.dialog = { kind: 'chart', id }; } return true; }
      case 'updateChart': this.ops.updateChart(sid, String(a.id ?? this.selectedChart), (a.patch ?? {}) as Partial<ChartSpec>, o); return true;
      // ---- format
      case 'cells.format': this.dialog = { kind: 'formatCells', tab: a.tab as 'number' | undefined }; return true;
      case 'style.conditional': {
        if (!a.rule) { this.dialog = { kind: 'cf' }; return true; }
        this.ops.addConditionalFormat(sid, a.range ? parseRange(String(a.range))! : r, a.rule as never, o);
        return true;
      }
      case 'deleteConditionalFormat': this.doc.transact(() => this.wb.cf(sid).delete(String(a.id)), o); return true;
      case 'style.cell': {
        if (!a.name && !a.value) { this.dialog = { kind: 'cellStyles' }; return true; }
        this.doc.transact(() => { for (const x of this.sel.ranges) this.ops.applyCellStyle(sid, x, String(a.name ?? a.value), o); }, o);
        return true;
      }
      case 'format.alternatingColors': case 'style.alternating': {
        if (a.remove) { this.ops.removeBanding(sid, r, o); return true; }
        const region = this.currentRegion();
        const c = (a.colors as { header?: string; odd: string; even: string } | undefined) ?? { header: '#DCFCE7', odd: '#FFFFFF', even: '#F0FDF4' };
        this.ops.addBanding(sid, region, c, o, a.header !== false);
        return true;
      }
      case 'setStyle': this.applyAll(a.patch as StylePatch); return true;
      // ---- data
      case 'data.sort': {
        if (!a.keys) { this.dialog = { kind: 'sort' }; return true; }
        const target = a.range ? { range: parseRange(String(a.range))!, header: a.header !== false } : { ...this.sortTarget(), ...(a.header !== undefined ? { header: !!a.header } : {}) };
        const keys = (a.keys as { col: number | string; asc?: boolean }[]).map((k) => ({ col: typeof k.col === 'string' ? colIndexOf(k.col) : k.col, asc: k.asc !== false }));
        this.ops.sort(sid, target.range, keys, target.header, o);
        return true;
      }
      case 'data.textToColumns': {
        if (a.sep === undefined) { this.dialog = { kind: 'textToColumns' }; return true; }
        const n = this.ops.textToColumns(sid, { ...r, c1: r.c0 }, String(a.sep), o);
        this.flash(`Text auf ${n} Spalte${n === 1 ? '' : 'n'} verteilt.`);
        return true;
      }
      case 'data.removeDuplicates': {
        if (a.cols === undefined && a.header === undefined) { this.dialog = { kind: 'removeDuplicates' }; return true; }
        const range = this.sel.ranges.length === 1 && (r.r1 > r.r0 || r.c1 > r.c0) ? r : this.currentRegion();
        const cols = ((a.cols as (number | string)[] | undefined) ?? []).map((c) => (typeof c === 'string' ? colIndexOf(c) : c));
        const res = this.ops.removeDuplicates(sid, range, cols, a.header !== false, o);
        this.flash(res.removed ? `${res.removed} doppelte Zeile${res.removed === 1 ? '' : 'n'} entfernt, ${res.kept} eindeutige bleiben.` : 'Keine Duplikate gefunden.');
        return true;
      }
      case 'data.validation': {
        if (!a.kind) { this.dialog = { kind: 'validation' }; return true; }
        if (a.kind === 'none') { this.ops.removeValidation(sid, r, o); return true; }
        const { kind, ...rest } = a;
        this.ops.addValidation(sid, r, { kind: kind as ValidationRule['kind'], strict: a.strict !== false, ...(JSON.parse(JSON.stringify(rest)) as object) }, o);
        return true;
      }
      case 'data.group': case 'data.ungroup': {
        const fullCols = r.r0 === 0 && r.r1 === this.wb.rowCount(sid) - 1;
        const kind = (a.kind as 'row' | 'col') ?? (fullCols ? 'col' : 'row');
        const [from, to] = kind === 'col' ? [r.c0, r.c1] : [r.r0, r.r1];
        if (command === 'data.group') this.ops.group(sid, kind, from, to, o);
        else if (!this.ops.ungroup(sid, kind, from, to, o)) this.flash('Hier ist keine Gruppe.');
        this.layoutCache.delete(sid);
        return true;
      }
      case 'toggleGroup': this.ops.setGroupCollapsed(sid, String(a.id), !!a.collapsed, o); this.layoutCache.delete(sid); return true;
      case 'data.get': {
        if (a.data) { void this.importAsSheet(a.data as ArrayBuffer, String(a.format ?? 'csv'), a.name as string | undefined); return true; }
        this.pickFile?.('.csv,.tsv,.txt,.xlsx,.ods', (f) => void f.arrayBuffer().then((buf) => this.importAsSheet(buf, f.name.split('.').pop() ?? 'csv', f.name.replace(/\.[^.]+$/, ''))));
        return true;
      }
      case 'data.refreshAll': case 'formula.calculateNow': this.engine.recalculate(); this.flash('Neu berechnet.'); return true;
      case 'formula.nameManager': this.dialog = { kind: 'names' }; return true;
      case 'deleteName': this.doc.transact(() => this.wb.names.delete(String(a.name)), o); return true;
      case 'formula.tracePrecedents': this.trace('precedents'); return true;
      case 'formula.traceDependents': this.trace('dependents'); return true;
      case 'formula.removeArrows': this.traces = []; return true;
      case 'formula.showFormulas': this.showFormulas = toggle(this.showFormulas); return true;
      // ---- page layout and print
      case 'page.margins': this.ops.setPrint(sid, { margins: (a.value as 'normal') ?? 'normal' }, o); return true;
      case 'page.orientation': this.ops.setPrint(sid, { orientation: (a.value as 'portrait') ?? 'portrait' }, o); return true;
      case 'page.size': this.ops.setPrint(sid, { size: (a.value as 'A4') ?? 'A4' }, o); return true;
      case 'page.fit': this.ops.setPrint(sid, { fit: (a.value as 'none') ?? 'width' }, o); return true;
      case 'page.printArea': {
        if (a.value === 'clear' || a.value === null) this.ops.setPrint(sid, { areaRange: null }, o);
        else this.ops.setPrint(sid, { areaRange: a.range ? parseRange(String(a.range)) : r }, o);
        return true;
      }
      case 'page.printTitles': {
        if (a.value === 'clear' || a.value === null) this.ops.setPrint(sid, { titleRange: null }, o);
        else { const p = a.rows ? parseRange(String(a.rows).includes(':') ? String(a.rows) : `${a.rows}:${a.rows}`) : r; if (p) this.ops.setPrint(sid, { titleRange: p }, o); }
        return true;
      }
      case 'page.gridlines': this.ops.setPrint(sid, { gridlines: toggle(!!this.ops.printSetup(sid).gridlines) }, o); return true;
      case 'page.headings': this.ops.setPrint(sid, { headings: toggle(!!this.ops.printSetup(sid).headings) }, o); return true;
      case 'page.setup': this.dialog = { kind: 'print' }; return true;
      case 'file.print': case 'print': this.print(); return true;
      // ---- review
      case 'review.protectSheet': {
        const mine = [...this.wb.protection(sid).values()].find((p) => !p.range);
        if (mine && a.value !== true) {
          if (mine.owner !== this.user.id) throw new Error(`Nur ${mine.ownerName} kann den Schutz aufheben.`);
          this.ops.removeProtection(sid, mine.id, o);
          return true;
        }
        if (mine) return true;
        if (a.editors === undefined) { this.dialog = { kind: 'protect', whole: true }; return true; }
        this.ops.addProtection(sid, null, { owner: this.user.id, ownerName: this.user.name, editors: a.editors as string[], editorNames: a.editorNames as Record<string, string> | undefined, description: a.description as string | undefined, warnOnly: !!a.warnOnly }, o);
        return true;
      }
      case 'review.protectRange': {
        if (a.editors === undefined) { this.dialog = { kind: 'protect' }; return true; }
        this.ops.addProtection(sid, a.range ? parseRange(String(a.range)) : r, { owner: this.user.id, ownerName: this.user.name, editors: a.editors as string[], editorNames: a.editorNames as Record<string, string> | undefined, description: a.description as string | undefined, warnOnly: !!a.warnOnly }, o);
        return true;
      }
      case 'review.unprotect': {
        const p = this.wb.protection(sid).get(String(a.id));
        if (p && p.owner !== this.user.id) throw new Error(`Nur ${p.ownerName} kann den Schutz aufheben.`);
        this.ops.removeProtection(sid, String(a.id), o);
        return true;
      }
      case 'review.protectWorkbook': {
        const on = !!this.wb.book.get('protected');
        if (on && this.wb.book.get('owner') !== this.user.id) throw new Error(`Nur ${String(this.wb.book.get('ownerName'))} kann den Schutz aufheben.`);
        this.doc.transact(() => {
          if (toggle(on)) { this.wb.book.set('protected', true); this.wb.book.set('owner', this.user.id); this.wb.book.set('ownerName', this.user.name); }
          else { this.wb.book.delete('protected'); this.wb.book.delete('owner'); this.wb.book.delete('ownerName'); }
        }, o);
        return true;
      }
      // ---- view
      case 'view.zoom': this.setZoom(Number(a.value ?? 100) / 100); return true;
      case 'view.zoomIn': case 'zoomIn': this.setZoom(ZOOMS.find((z) => z > this.zoom + 0.001) ?? 4); return true;
      case 'view.zoomOut': case 'zoomOut': this.setZoom([...ZOOMS].reverse().find((z) => z < this.zoom - 0.001) ?? 0.25); return true;
      case 'view.zoom100': this.setZoom(1); return true;
      case 'view.mode': this.viewMode = a.value === 'page' || a.value === 'pageBreak' || a.value === 'pageLayout' ? 'page' : 'normal'; return true;
      case 'view.gridlines': this.ops.setSheetFlag(sid, 'gridlines', toggle(this.ops.sheetFlag(sid, 'gridlines')), o); return true;
      case 'view.headings': this.ops.setSheetFlag(sid, 'headings', toggle(this.ops.sheetFlag(sid, 'headings')), o); this.layoutCache.delete(sid); return true;
      case 'view.formulaBar': this.formulaBarVisible = toggle(this.formulaBarVisible); return true;
      case 'view.freeze': {
        const v = String(a.value ?? 'panes');
        const fz = this.frozen();
        if (v === 'none' || (v === 'panes' && (fz.rows || fz.cols) && a.force === undefined)) this.ops.freeze(sid, 0, 0, o);
        else if (v === 'topRow') this.ops.freeze(sid, 1, 0, o);
        else if (v === 'firstColumn') this.ops.freeze(sid, 0, 1, o);
        else this.ops.freeze(sid, row, col, o);
        return true;
      }
      case 'view.split': {
        // Split = panes at the active cell that stay put (like freeze without the lock line).
        const fz = this.frozen();
        if (fz.rows || fz.cols || a.value === 'none') this.ops.freeze(sid, 0, 0, o);
        else this.ops.freeze(sid, row || Math.floor(this.visibleRows() / 2), col, o);
        return true;
      }
      case 'view.followUser': return true;
      // ---- sheets
      case 'sheet.add': this.run('addSheet', a); return true;
      case 'sheet.select': { const s2 = this.wb.sheetIds()[Number(a.value ?? 0)]; if (s2) this.setActiveSheet(s2); return true; }
      case 'sheet.duplicate': case 'duplicateSheet': { const n = this.ops.duplicateSheet((a.sid as string) ?? sid, o); this.setActiveSheet(n); return true; }
      case 'sheet.hide': case 'hideSheet': {
        const t = (a.sid as string) ?? sid;
        if (!this.ops.setSheetHidden(t, true, o)) throw new Error('Das letzte sichtbare Blatt kann nicht ausgeblendet werden.');
        if (t === this.sid) { const next = this.visibleSheets()[0]; if (next) this.setActiveSheet(next); }
        return true;
      }
      case 'sheet.unhide': case 'unhideSheet': this.ops.setSheetHidden(String(a.sid), false, o); return true;
      case 'comments.migrate': { const n = this.migrateShellComments(); if (n) this.flash(`${n} Kommentar${n === 1 ? '' : 'e'} übernommen.`); return true; }
      case 'closeDialog': this.dialog = null; this.focusRequest++; return true;
      case 'closeCard': this.card = null; return true;
    }
    return false;
  }

  visibleSheets(): string[] { return this.wb.sheetIds().filter((s) => !this.wb.meta(s).get('hidden')); }

  private visibleRows(): number { return Math.max(1, Math.floor((this.viewport.h - this.headH()) / (24 * this.zoom))); }

  setZoom(z: number): void {
    const nz = Math.max(0.25, Math.min(4, Math.round(z * 100) / 100));
    if (nz === this.zoom) return;
    const s = this.scroll.get(this.sid) ?? { x: 0, y: 0 };
    const f = nz / this.zoom;
    this.zoom = nz;
    this.layoutCache.clear();
    this.scrollRequest = { x: s.x * f, y: s.y * f };
    this.scroll.set(this.sid, this.scrollRequest as { x: number; y: number });
    this.emit();
  }

  /** People known in this document (awareness and comment authors), for mentions and protection. */
  knownPeople(): { id: string; name: string; color: string }[] {
    const map = new Map<string, { id: string; name: string; color: string }>();
    map.set(this.user.id, this.user);
    for (const st of this.awareness.getStates().values()) {
      const u = st?.user as OfficeUser | undefined;
      if (u?.id && !map.has(u.id)) map.set(u.id, u);
    }
    for (const c of this.ops.listComments()) if (!map.has(c.authorId) && c.authorId !== 'ai') map.set(c.authorId, { id: c.authorId, name: c.author, color: c.color });
    return [...map.values()];
  }

  /** A German reason when the user may not change the range (protection), else null. */
  protectionProblem(sid: string, r: RangePos, structural = false): string | null {
    const rules = [...this.wb.protection(sid).values()];
    if (!rules.length) return null;
    for (const p of rules) {
      if (p.owner === this.user.id || p.editors.includes(this.user.id) || p.warnOnly) continue;
      const who = this.ops.editorsText(p);
      if (!p.range) {
        if (structural) return `Das Blatt ist geschützt. Bearbeiten dürfen: ${who}.`;
        // Unlocked cells stay open on a protected sheet.
        const n = this.ops.clipToUsed(sid, r);
        let locked = false;
        for (let row = n.r0; row <= n.r1 && !locked; row++) for (let col = n.c0; col <= n.c1 && !locked; col++) {
          if (this.wb.getStyle(sid, row, col).protection?.locked !== false) locked = true;
          if ((row - n.r0) * (n.c1 - n.c0 + 1) > 20000) break;
        }
        if (locked) return `Das Blatt ist geschützt. Bearbeiten dürfen: ${who}.`;
        continue;
      }
      const q = this.wb.fromIdRange(sid, p.range);
      if (q && q.r1 >= r.r0 && q.r0 <= r.r1 && q.c1 >= r.c0 && q.c0 <= r.c1) return `Geschützter Bereich${p.description ? ` (${p.description})` : ''}. Bearbeiten dürfen: ${who}.`;
    }
    return null;
  }

  // ---- comments ----------------------------------------------------------------------
  addComment(text: string, cell?: string): string {
    let sid = this.sid, row = this.sel.active.row, col = this.sel.active.col;
    if (cell) {
      const p = parseRange(cell);
      if (!p) throw new Error('Ungültige Zelle für den Kommentar.');
      if (p.sheet) { const s2 = this.wb.sheetIdByName(p.sheet); if (!s2) throw new Error('Blatt nicht gefunden.'); sid = s2; }
      row = p.r0; col = p.c0;
    }
    if (!this.canComment()) throw new Error('Nur Lesen: Kommentare sind nicht erlaubt.');
    return this.ops.addComment(sid, row, col, this.user, text, this.origin, { known: this.knownPeople().map((p) => p.name) });
  }

  focusComment(id: string | null): void {
    this.activeComment = id;
    if (!id) { this.card = null; this.emit(); return; }
    const t = this.ops.listComments().find((c) => c.id === id);
    if (!t || !t.anchored) { this.emit(); return; }
    if (t.sid !== this.sid) this.setActiveSheet(t.sid);
    this.selectCell(t.row, t.col);
    this.ensureVisible(t.row, t.col);
    this.card = { kind: 'thread', row: t.row, col: t.col, id, sticky: true };
    this.emit();
  }

  /** The comments API for the app's comments pane (same shape as the app's CommentsApi). */
  commentsApi(): SheetCommentsApi {
    const toPane = (c: SheetComment): PaneThread => ({
      id: c.id, anchor: c.quote, author: { id: c.authorId, name: c.author, color: c.color, ai: c.authorId === 'ai' }, text: c.text, createdAt: c.createdAt, resolved: c.resolved,
      replies: c.replies.map((r) => ({ id: r.id, author: { id: r.authorId, name: r.author, color: r.color, ai: r.authorId === 'ai' }, text: r.text, createdAt: r.createdAt })),
    });
    let cache: PaneThread[] | null = null;
    let key = '';
    const listeners = new Set<() => void>();
    const onTxn = (tr: Y.Transaction) => {
      for (const t of tr.changed.keys()) {
        const n = this.wb.typeName(t as Y.AbstractType<unknown>) ?? '';
        if (/^(comments|creplies|cstate|rows|cols|meta):/.test(n) || n === 'sheets') { cache = null; listeners.forEach((l) => l()); return; }
      }
    };
    this.doc.on('afterTransaction', onTxn);
    this.cleanups.push(() => this.doc.off('afterTransaction', onTxn));
    const asUser = (a: CommentAuthor) => ({ id: a.id, name: a.name, color: a.color });
    return {
      list: () => {
        const k = String(this.wb.sheetIds().length);
        if (!cache || k !== key) { cache = this.ops.listComments().map(toPane); key = k; }
        return cache;
      },
      subscribe: (cb) => { listeners.add(cb); return () => listeners.delete(cb); },
      add: (anchor, text, author, createdAt) => {
        if (!this.canComment()) throw new Error('Nur Lesen: Kommentare sind nicht erlaubt.');
        let sid = this.sid, row = this.sel.active.row, col = this.sel.active.col;
        const p = anchor ? parseRange(anchor) : null;
        if (p) { sid = p.sheet ? this.wb.sheetIdByName(p.sheet) ?? sid : sid; row = p.r0; col = p.c0; }
        return this.ops.addComment(sid, row, col, asUser(author), text, this.origin, { createdAt, known: this.knownPeople().map((x) => x.name) });
      },
      reply: (id, text, author) => { this.ops.replyComment(id, asUser(author), text, this.origin, this.knownPeople().map((x) => x.name)); },
      setResolved: (id, resolved) => this.ops.setCommentResolved(id, resolved, this.user.name, this.origin),
      remove: (id) => this.ops.deleteComment(id, this.origin),
      focus: (id) => this.focusComment(id),
    };
  }

  /** Imports threads that the app stored in map "officeComments" (anchor "Blatt!B3") before the package had comments. */
  migrateShellComments(): number {
    const map = this.doc.getMap<{ id: string; anchor: string; author: CommentAuthor; text: string; createdAt: number; resolved: boolean; replies: { id: string; author: CommentAuthor; text: string; createdAt: number }[] }>('officeComments');
    if (!map.size || this.readOnly) return 0;
    let n = 0;
    this.doc.transact(() => {
      for (const [k, t] of [...map.entries()]) {
        const p = parseRange(t.anchor);
        const sid = p?.sheet ? this.wb.sheetIdByName(p.sheet) : this.wb.sheetIds()[0];
        if (!p || !sid) continue;
        if (this.wb.comments(sid).has(t.id)) { map.delete(k); continue; }
        this.ops.addComment(sid, p.r0, p.c0, t.author, t.text, this.origin, { id: t.id, createdAt: t.createdAt });
        for (const r of t.replies ?? []) this.ops.replyComment(t.id, r.author, r.text, this.origin);
        if (t.resolved) this.ops.setCommentResolved(t.id, true, null, this.origin);
        map.delete(k);
        n++;
      }
    }, this.origin);
    return n;
  }

  // ---- functions, pivots, tables, images ------------------------------------------------------
  /** Starts editing the active cell with "=NAME(" (German name). */
  insertFunction(en: string): void {
    const info = functionInfo(en, 'en') ?? functionInfo(en, 'de');
    if (!info) throw new Error(`Unbekannte Funktion: ${en}`);
    this.dialog = null;
    if (this.edit && this.edit.text.startsWith('=')) {
      const e = this.edit;
      const ins = info.de + '(';
      this.setEditText(e.text.slice(0, e.caret) + ins + e.text.slice(e.caret), e.caret + ins.length);
    } else this.beginEdit('edit', '=' + info.de + '(');
    this.focusRequest++;
  }

  private createPivot(a: Record<string, unknown>): void {
    const src = a.source ? parseRange(String(a.source)) : this.currentRegion();
    if (!src) throw new Error('Ungültige Quelle.');
    const ssid = (src as { sheet?: string }).sheet ? this.wb.sheetIdByName((src as { sheet?: string }).sheet!) ?? this.sid : this.sid;
    const col = (x: unknown) => (typeof x === 'number' ? x : colIndexOf(String(x)));
    let tsid = this.sid;
    let at = { row: 0, col: 0 };
    if (a.target && a.target !== 'new') {
      const p = parseRange(String(a.target));
      if (!p) throw new Error('Ungültiges Ziel.');
      if (p.sheet) tsid = this.wb.sheetIdByName(p.sheet) ?? tsid;
      at = { row: p.r0, col: p.c0 };
    } else tsid = this.ops.addSheet(this.wb.uniqueSheetName('Pivot'), this.origin);
    this.ops.addPivot(tsid, {
      sourceSid: ssid, range: src, at,
      rows: ((a.rows as unknown[]) ?? []).map(col), cols: ((a.cols as unknown[]) ?? []).map(col),
      values: ((a.values as { col: unknown; agg?: string }[]) ?? []).map((v) => ({ col: col(v.col), agg: (v.agg as 'sum') ?? 'sum' })),
      filters: ((a.filters as { col: unknown; hidden: string[] }[]) ?? []).map((f) => ({ col: col(f.col), hidden: f.hidden })),
    }, this.origin);
    if (tsid !== this.sid) this.setActiveSheet(tsid);
    this.dialog = null;
    this.autofitPivot(tsid);
  }

  /** Fits the pivot's columns to its text once its output is calculated (Excel does this on refresh). */
  autofitPivot(sid: string): void {
    void this.engine.idle().then(() => {
      const areas = this.engine.pivotAreas.get(sid) ?? [];
      const a = areas[areas.length - 1];
      if (!a || a.blocked || this.sid !== sid) return;
      this.autofit(a.c0, a.c1, { r0: a.r0, r1: a.r1 });
    });
  }

  /** "Als Tabelle formatieren": header bold + fill, banded rows, filter. */
  private formatAsTable(a: Record<string, unknown>): void {
    const region = this.currentRegion();
    const colors = (a.colors as { header?: string; odd: string; even: string } | undefined) ?? { header: '#16A34A', odd: '#FFFFFF', even: '#F0FDF4' };
    this.doc.transact(() => {
      this.ops.addBanding(this.sid, region, colors, this.origin, true);
      this.ops.applyStyle(this.sid, { ...region, r1: region.r0 }, { font: { b: true, color: a.colors ? undefined : '#FFFFFF' } }, this.origin);
      this.ops.setBorders(this.sid, region, 'outer', { style: 'thin', color: '#A1A1AA' }, this.origin);
      if (!this.ops.filterRange(this.sid)) this.ops.setFilter(this.sid, region, this.origin);
    }, this.origin);
  }

  private async insertImageFile(f: File): Promise<void> {
    const buf = new Uint8Array(await f.arrayBuffer());
    await this.insertImage({ data: buf, mime: f.type || 'image/png', alt: f.name });
  }

  /** Inserts an image: bytes go to the encrypted blob store when there is one, else a data URL. */
  async insertImage(a: Record<string, unknown>): Promise<string> {
    let src = String(a.src ?? '');
    let mime = String(a.mime ?? (src.startsWith('data:') ? src.slice(5, src.indexOf(';')) : 'image/png'));
    let bytes: Uint8Array | null = a.data ? (a.data instanceof Uint8Array ? a.data : new Uint8Array(a.data as ArrayBuffer)) : null;
    if (!bytes && src.startsWith('data:')) bytes = dataUrlBytes(src);
    // Header size checked (decode bombs), SVG sanitised; other sources must pass the URL check.
    if (bytes) ({ bytes, mime } = prepareImageBytes(bytes, mime));
    else if (src && !safeImageSrc(src)) throw new Error('Diese Bildquelle ist nicht erlaubt.');
    if (bytes && this.blobs) src = await this.blobs.put(bytes, mime);
    else if (bytes) src = 'data:' + mime + ';base64,' + b64(bytes);
    if (!src) throw new Error('Kein Bild.');
    const size = bytes ? await imageSize(bytes, mime) : null;
    let w = Number(a.w ?? size?.w ?? 320), h = Number(a.h ?? size?.h ?? 200);
    if (!a.w && w > 480) { h = Math.round((h * 480) / w); w = 480; }
    const at = a.cell ? parseRange(String(a.cell)) : null;
    const id = this.ops.addImage(this.sid, { src, mime, alt: a.alt as string | undefined, w, h, at: { row: at?.r0 ?? this.sel.active.row, col: at?.c0 ?? this.sel.active.col } }, this.origin);
    this.selectedImage = id;
    this.emit();
    return id;
  }

  /** URL to draw an image (blob store refs are resolved once and cached). */
  imageUrl(src: string): string | null {
    if (!src) return null;
    if (/^(data:|https?:|blob:)/.test(src)) return safeImageSrc(src, { svg: (u) => u }) ;
    const hit = this.imageUrls.get(src);
    if (hit) return hit;
    if (!this.blobs) return null;
    this.imageUrls.set(src, '');
    void this.blobs.url(src).then((u) => { this.imageUrls.set(src, u); this.emit(); }, () => { /* missing blob */ });
    return null;
  }

  private async importAsSheet(data: ArrayBuffer, format: string, name?: string): Promise<void> {
    const f = format.toLowerCase().replace(/^\./, '');
    // Limits, time budget and (for xlsx/ods) a worker: see io/importRunner.ts.
    const { runImport } = await import('../io/importRunner');
    let wd;
    try {
      wd = await runImport(data, ['xlsx', 'xlsm', 'ods'].includes(f) ? f : 'csv', { parse: (t, lang) => this.engine.parseInput(t, lang), name: name || 'Daten' });
    } catch (e) {
      this.flash((e as Error).message);
      return;
    }
    const { appendSheets } = await import('../io/data');
    const ids = appendSheets(this.wb, wd, this.origin);
    if (ids[0]) this.setActiveSheet(ids[0]);
    this.flash(`${ids.length} Blatt${ids.length === 1 ? '' : 'er'} importiert.${wd.warnings?.length ? ' ' + wd.warnings.join(' ') : ''}`);
  }

  // ---- trace arrows ----------------------------------------------------------------------
  trace(kind: 'precedents' | 'dependents'): void {
    const { row, col } = this.sel.active;
    const here = { sid: this.sid, row, col };
    const add: typeof this.traces = [];
    if (kind === 'precedents') {
      const v = this.wb.getCell(this.sid, row, col);
      if (!v || typeof v !== 'object' || !('f' in v)) { this.flash('Die Zelle enthält keine Formel.'); return; }
      const en = this.ops.formulaText(this.sid, v.f, 'en');
      for (const ref of findRefs(en, 'en')) {
        const sid = ref.sheet ? this.wb.sheetIdByName(ref.sheet) ?? this.sid : this.sid;
        add.push({ from: { sid, row: Math.min(ref.r0.idx, this.wb.rowCount(sid) - 1), col: Math.min(ref.c0.idx, this.wb.colCount(sid) - 1) }, to: here });
      }
    } else {
      for (const fsid of this.wb.sheetIds()) {
        const o = this.wb.order(fsid);
        for (const [key, v] of this.wb.cells(fsid)) {
          if (typeof v !== 'object' || !('f' in v)) continue;
          const en = this.ops.formulaText(fsid, v.f, 'en');
          const hit = findRefs(en, 'en').some((ref) => {
            const rs = ref.sheet ? this.wb.sheetIdByName(ref.sheet) : fsid;
            return rs === this.sid && row >= Math.min(ref.r0.idx, ref.r1.idx) && row <= Math.max(ref.r0.idx, ref.r1.idx) && col >= Math.min(ref.c0.idx, ref.c1.idx) && col <= Math.max(ref.c0.idx, ref.c1.idx);
          });
          if (!hit) continue;
          const [ri, ci] = splitKey(key);
          add.push({ from: here, to: { sid: fsid, row: o.rowIdx.get(ri)!, col: o.colIdx.get(ci)! } });
        }
      }
    }
    if (!add.length) { this.flash(kind === 'precedents' ? 'Keine Vorgänger gefunden.' : 'Keine Formel verwendet diese Zelle.'); return; }
    this.traces = [...this.traces, ...add];
  }

  // ---- print and render -------------------------------------------------------------------
  /** Opens the browser print dialog with the sheet's pages (print setup applies). */
  print(): void {
    if (typeof document === 'undefined') return;
    const html = printHtml(this, this.sid);
    const frame = document.createElement('iframe');
    frame.style.cssText = 'position:fixed;right:0;bottom:0;width:0;height:0;border:0';
    frame.setAttribute('aria-hidden', 'true');
    document.body.appendChild(frame);
    const d = frame.contentDocument!;
    d.open(); d.write(html); d.close();
    setTimeout(() => {
      try { frame.contentWindow?.focus(); frame.contentWindow?.print(); } catch { /* blocked */ }
      setTimeout(() => frame.remove(), 1000);
    }, 50);
  }

  /** PNG data URL of a range with its look (and charts over it); null without a canvas (Node). */
  async renderRange(sid: string, r: RangePos): Promise<string | null> {
    const { renderRangePng } = await import('./snapshot');
    return renderRangePng(this, sid, r);
  }

  /** The block of filled cells around the active cell (Excel's current region). */
  currentRegion(around = false): RangePos {
    const sel = this.range;
    if (!around && (sel.r1 > sel.r0 || sel.c1 > sel.c0)) return sel;
    const r = { r0: this.sel.active.row, r1: this.sel.active.row, c0: this.sel.active.col, c1: this.sel.active.col };
    let { r0, r1, c0, c1 } = r;
    const filled = (row: number, col: number) => row >= 0 && col >= 0 && !this.isEmpty(row, col);
    let grew = true;
    while (grew) {
      grew = false;
      for (let c = c0 - 1; c <= c1 + 1; c++) { if (filled(r0 - 1, c)) { r0--; grew = true; break; } }
      for (let c = c0 - 1; c <= c1 + 1; c++) { if (filled(r1 + 1, c)) { r1++; grew = true; break; } }
      for (let rr = r0 - 1; rr <= r1 + 1; rr++) { if (filled(rr, c0 - 1)) { c0--; grew = true; break; } }
      for (let rr = r0 - 1; rr <= r1 + 1; rr++) { if (filled(rr, c1 + 1)) { c1++; grew = true; break; } }
      r0 = Math.max(0, r0); c0 = Math.max(0, c0);
    }
    return { r0, r1, c0, c1 };
  }

  private sortTarget(): { range: RangePos; header: boolean } {
    const filt = this.ops.filterRange(this.sid);
    if (filt && this.sel.active.row >= filt.r0 && this.sel.active.row <= filt.r1) return { range: filt, header: true };
    const region = this.currentRegion();
    // Header when the first row is text over numbers.
    const firstIsText = typeof this.wb.getCell(this.sid, region.r0, this.sel.active.col) === 'string';
    const secondNotText = region.r1 > region.r0 && typeof this.wb.getCell(this.sid, region.r0 + 1, this.sel.active.col) !== 'string';
    const boldHeader = !!this.wb.getStyle(this.sid, region.r0, this.sel.active.col).font?.b;
    return { range: region, header: (firstIsText && secondNotText) || boldHeader };
  }

  private autoSum() {
    const { row, col } = this.sel.active;
    // Numbers above, else to the left.
    let r0 = row - 1;
    while (r0 >= 0 && typeof this.engine.raw(this.sid, r0, col) === 'number') r0--;
    let text: string;
    if (r0 < row - 1) text = `=SUMME(${cellA1(r0 + 1, col)}:${cellA1(row - 1, col)})`;
    else {
      let c0 = col - 1;
      while (c0 >= 0 && typeof this.engine.raw(this.sid, row, c0) === 'number') c0--;
      text = c0 < col - 1 ? `=SUMME(${cellA1(row, c0 + 1)}:${cellA1(row, col - 1)})` : '=SUMME()';
    }
    this.beginEdit('enter', text);
    if (this.edit && text.endsWith('()')) this.edit.caret = text.length - 1;
  }

  /**
   * Rows with wrapped text grow to fit it (like Excel), unless the user set
   * a height by hand that is already big enough.
   */
  autoRowHeight(r0: number, r1: number, sid = this.sid): void {
    const ctx = typeof document !== 'undefined' ? document.createElement('canvas').getContext('2d') : null;
    if (!ctx) return;
    const o = this.wb.order(sid);
    const heights: [number, number][] = [];
    // Wrapped cells of the rows, found in one pass over the formats.
    const byRow = new Map<number, number[]>();
    for (const key of this.wb.fmt(sid).keys()) {
      const i = key.indexOf(':');
      const row = o.rowIdx.get(key.slice(0, i));
      if (row === undefined || row < r0 || row > r1) continue;
      const col = o.colIdx.get(key.slice(i + 1));
      if (col === undefined) continue;
      const list = byRow.get(row) ?? [];
      list.push(col);
      byRow.set(row, list);
    }
    for (const [row, cols] of byRow) {
      let need = 0;
      for (const col of cols) {
        const st = this.wb.getStyle(sid, row, col);
        if (!st.align?.wrap) continue;
        const text = this.engine.formatted(sid, row, col);
        if (!text) continue;
        const px = Math.round(((st.font?.sz ?? 11) * 13) / 11);
        ctx.font = `${st.font?.b ? '600 ' : ''}${px}px "Geist Variable", sans-serif`;
        const max = this.wb.colWidth(sid, col) - 12;
        let lines = 0;
        for (const para of text.split('\n')) {
          let line = '';
          lines++;
          for (const word of para.split(/(\s+)/)) {
            if (line && ctx.measureText(line + word).width > max) { lines++; line = word.trimStart(); } else line += word;
          }
        }
        need = Math.max(need, lines * Math.round(px * 1.3) + 8);
      }
      if (need > this.wb.rowHeight(sid, row)) heights.push([row, need]);
    }
    if (!heights.length) return;
    this.doc.transact(() => { for (const [row, h] of heights) this.ops.setSize(sid, 'row', row, row, h, this.origin); }, this.origin);
  }

  /** Column width to fit the widest shown value. */
  autofit(c0: number, c1: number, rows?: { r0: number; r1: number }): void {
    const canvas = typeof document !== 'undefined' ? document.createElement('canvas') : null;
    const ctx = canvas?.getContext('2d');
    if (!ctx) return;
    const used = rows ? { r0: rows.r0, r1: rows.r1 } : this.wb.usedRange(this.sid);
    if (!used) return;
    this.doc.transact(() => {
      for (let col = c0; col <= c1; col++) {
        let w = 24;
        for (let row = rows ? rows.r0 : 0; row <= used.r1; row++) {
          const t = this.engine.formatted(this.sid, row, col);
          if (!t) continue;
          const st = this.wb.getStyle(this.sid, row, col);
          const bold = st.font?.b || (this.engine.virtualAt(this.sid, row, col)?.hint ?? '').match(/[ht]/);
          ctx.font = `${bold ? '600 ' : ''}${Math.round(((st.font?.sz ?? 11) * 13) / 11)}px "Geist Variable", sans-serif`;
          w = Math.max(w, ctx.measureText(t).width + 14);
        }
        this.ops.setSize(this.sid, 'col', col, col, Math.min(600, Math.ceil(w)), this.origin);
      }
    }, this.origin);
  }

  getState(): Record<string, unknown> {
    const st = this.styleOf();
    const { row, col } = this.sel.active;
    const fz = this.frozen();
    return {
      app: 'sheets',
      sheet: this.sid,
      sheetName: this.wb.sheetName(this.sid),
      sheets: this.wb.sheetIds().map((s) => ({ id: s, name: this.wb.sheetName(s), color: this.wb.meta(s).get('color') ?? null })),
      selection: this.sel.ranges.map(rangeA1).join(';'),
      activeCell: cellA1(row, col),
      cellText: this.ops.editText(this.sid, row, col),
      bold: !!st.font?.b,
      italic: !!st.font?.i,
      underline: !!st.font?.u,
      strike: !!st.font?.s,
      fontSize: st.font?.sz ?? 11,
      fontFamily: st.font?.name ?? 'Geist',
      fontColor: st.font?.color ?? null,
      fillColor: st.fill ?? null,
      align: st.align?.h ?? null,
      valign: st.align?.v ?? null,
      wrap: !!st.align?.wrap,
      numberFormat: st.numFmt ?? 'general',
      merged: !!this.mergeAt(row, col),
      canUndo: this.undo.canUndo(),
      canRedo: this.undo.canRedo(),
      filterOn: !!this.ops.filterRange(this.sid),
      frozenRows: fz.rows,
      frozenCols: fz.cols,
      editing: !!this.edit,
      readOnly: this.readOnly,
      // round 2
      mode: this.commentOnly ? 'comment' : this.readOnly ? 'view' : 'edit',
      canComment: this.canComment(),
      zoom: Math.round(this.zoom * 100),
      gridlines: this.ops.sheetFlag(this.sid, 'gridlines'),
      headings: this.ops.sheetFlag(this.sid, 'headings'),
      formulaBar: this.formulaBarVisible,
      showFormulas: this.showFormulas,
      viewMode: this.viewMode,
      painter: !!this.painter,
      printGridlines: !!this.ops.printSetup(this.sid).gridlines,
      printHeadings: !!this.ops.printSetup(this.sid).headings,
      orientation: this.ops.printSetup(this.sid).orientation,
      pageSize: this.ops.printSetup(this.sid).size,
      margins: this.ops.printSetup(this.sid).margins,
      sheetProtected: [...this.wb.protection(this.sid).values()].some((p) => !p.range),
      workbookProtected: !!this.wb.book.get('protected'),
      protectedBy: this.protectionProblem(this.sid, { r0: row, c0: col, r1: row, c1: col }),
      activeComment: this.activeComment,
      comments: this.ops.listComments().map((c) => ({ id: c.id, author: c.author, text: c.text, resolved: c.resolved, replies: c.replies.length, anchored: c.anchored, cell: c.quote })),
      cellComments: this.ops.commentsAt(this.sid, row, col).length,
      note: this.ops.noteAt(this.sid, row, col)?.text ?? null,
      link: this.ops.linkAt(this.sid, row, col) ?? null,
      spill: (() => { const sp = this.engine.spillAt(this.sid, row, col); return sp ? rangeA1({ r0: sp.row, c0: sp.col, r1: sp.row + sp.h - 1, c1: sp.col + sp.w - 1 }) : null; })(),
      pivot: this.ops.pivotAt(this.sid, row, col)?.id ?? null,
      chartSelected: this.selectedChart,
      imageSelected: this.selectedImage,
      dialog: this.dialog?.kind ?? null,
      cellStyles: Object.keys(CELL_STYLES),
    };
  }

  getStatus(): Record<string, string | number> {
    const s = this.stats();
    return { ...s, mode: this.edit ? (this.edit.mode === 'enter' ? 'Eingeben' : 'Bearbeiten') : this.commentOnly ? 'Nur Kommentieren' : this.readOnly ? 'Nur Lesen' : 'Bereit', sheet: this.wb.sheetName(this.sid), cell: cellA1(this.sel.active.row, this.sel.active.col), zoom: Math.round(this.zoom * 100) };
  }

  private makeApi(): EditorApi {
    return {
      run: (c, a) => this.run(c, a),
      getState: () => this.getState(),
      subscribe: (fn) => this.subscribe(fn),
      importFile: (data, format) => this.importFile(data, format),
      exportFile: (format) => this.exportFile(format),
      ai: this.toolset,
      getStatus: () => this.getStatus(),
      comments: this.commentsApi(),
    };
  }

  async importFile(data: ArrayBuffer, format: string): Promise<void> {
    if (this.readOnly) throw new Error('Nur Lesen');
    const f = format.toLowerCase().replace(/^\./, '');
    if (!['xlsx', 'xlsm', 'ods', 'csv', 'tsv', 'txt'].includes(f)) throw new Error(`Format nicht unterstützt: ${format}`);
    // Limits, time budget and (for xlsx/ods) a worker: see io/importRunner.ts. Errors are German ImportLimitErrors.
    const { runImport } = await import('../io/importRunner');
    const wd = await runImport(data, f, { parse: (t, lang) => this.engine.parseInput(t, lang), name: 'Tabelle1' });
    loadWorkbookData(this.wb, wd, this.origin, { user: this.user });
    if (wd.warnings?.length) this.flash(wd.warnings.join(' '));
    void this.moveImagesToStore();
    this.sid = this.visibleSheets()[0] ?? this.wb.sheetIds()[0];
    this.resetSelection();
    this.scroll.clear();
    this.layoutCache.clear();
    this.publishPresence();
    this.emit();
  }

  /** Imported pictures arrive as data URLs; with a blob store they move there (encrypted, not in the Y.Doc). */
  async moveImagesToStore(): Promise<void> {
    if (!this.blobs) return;
    for (const sid of this.wb.sheetIds()) {
      for (const im of [...this.wb.images(sid).values()]) {
        if (!im.src.startsWith('data:')) continue;
        try {
          const ref = await this.blobs.put(dataUrlBytes(im.src), im.mime);
          this.ops.updateImage(sid, im.id, { src: ref }, this.origin);
        } catch { /* keep the data URL */ }
      }
    }
  }

  /** Last row and column with content, spills and pivot output included. */
  dataExtent(sid: string): RangePos | null {
    const used = this.wb.usedRange(sid);
    let r1 = used?.r1 ?? -1, c1 = used?.c1 ?? -1;
    for (const sp of this.engine.spillList(sid)) { r1 = Math.max(r1, sp.row + sp.h - 1); c1 = Math.max(c1, sp.col + sp.w - 1); }
    for (const a of this.engine.pivotAreas.get(sid) ?? []) if (!a.blocked) { r1 = Math.max(r1, a.r1); c1 = Math.max(c1, a.c1); }
    return r1 < 0 ? null : { r0: 0, c0: 0, r1, c1 };
  }

  /**
   * CSV export for other programs: text cells that start with = + - @ get
   * a leading apostrophe (CSV injection). Off: `exportFile('csv', { csvFormulaGuard: false })`.
   */
  async exportFile(format: string, opts: { csvFormulaGuard?: boolean } = {}): Promise<Blob> {
    const f = format.toLowerCase().replace(/^\./, '');
    await this.engine.idle();
    if (f === 'html') return new Blob([printHtml(this, this.sid)], { type: 'text/html;charset=utf-8' });
    if (f === 'csv') {
      const used = this.dataExtent(this.sid);
      const grid: string[][] = [];
      if (used) for (let row = 0; row <= used.r1; row++) {
        const line: string[] = [];
        for (let col = 0; col <= used.c1; col++) line.push(this.engine.formatted(this.sid, row, col));
        grid.push(line);
      }
      const { toCsv } = await import('../io/csv-ods');
      const sid = this.sid;
      const isText = (row: number, col: number) => { const t = this.engine.cellType(sid, row, col); return t !== CELL_NUMBER && t !== CELL_BOOL; };
      return new Blob(['\uFEFF' + toCsv(grid, ';', { formulaGuard: opts.csvFormulaGuard !== false, isText })], { type: 'text/csv;charset=utf-8' });
    }
    const data = collectWorkbookData(this.wb, this.engine, this.ops);
    if (f === 'xlsx') {
      const blobs = this.blobs;
      const bytes = await (await import('../io/xlsx')).exportXlsx(data, { blob: blobs ? (ref) => blobs.get(ref) : undefined });
      return new Blob([bytes as BlobPart], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
    }
    if (f === 'ods') {
      const bytes = await (await import('../io/csv-ods')).exportOds(data);
      return new Blob([bytes as BlobPart], { type: 'application/vnd.oasis.opendocument.spreadsheet' });
    }
    throw new Error(`Format nicht unterstützt: ${format}`);
  }

  /** Cell look for drawing: shown text, alignment, colors. */
  cellType(row: number, col: number): number { return this.engine.cellType(this.sid, row, col); }
  isNumberLike(t: number): boolean { return t === CELL_NUMBER; }
  isCentered(t: number): boolean { return t === CELL_BOOL || t === CELL_ERROR; }
}

const ZOOMS = [0.25, 0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 3, 4];

/** Commands that never change the document. */
const NON_MUTATING = new Set([
  'copy', 'find', 'replace', 'closeFind', 'select', 'selectAll', 'setActiveSheet', 'escape', 'focus',
  'insert.function', 'cells.format', 'formula.nameManager', 'formula.tracePrecedents', 'formula.traceDependents', 'formula.removeArrows',
  'formula.showFormulas', 'formula.calculateNow', 'data.refreshAll', 'view.zoom', 'view.zoomIn', 'view.zoomOut', 'view.zoom100', 'zoomIn', 'zoomOut',
  'view.mode', 'view.formulaBar', 'view.followUser', 'sheet.select', 'closeDialog', 'closeCard', 'setActiveComment', 'review.prevComment',
  'review.nextComment', 'file.print', 'print', 'page.setup', 'editChart', 'editPivot', 'format.painter', 'sheet.add',
]);
/** Commands a commenter may run. */
const COMMENT_COMMANDS = new Set(['insert.comment', 'addComment', 'replyComment', 'resolveComment', 'reopenComment', 'deleteComment', 'review.deleteComment', 'editComment', 'comments.migrate']);
/** Commands not tied to the selected cells (protection of ranges does not apply). */
const SHEET_LEVEL = new Set([
  'undo', 'redo', 'addSheet', 'renameSheet', 'deleteSheet', 'moveSheet', 'setSheetColor', 'sheet.duplicate', 'duplicateSheet', 'sheet.hide', 'hideSheet',
  'sheet.unhide', 'unhideSheet', 'review.protectSheet', 'review.protectRange', 'review.unprotect', 'review.protectWorkbook', 'view.gridlines',
  'view.headings', 'view.freeze', 'view.split', 'freeze', 'freezeAtSelection', 'freezeFirstRow', 'unfreeze', 'page.margins', 'page.orientation',
  'page.size', 'page.fit', 'page.printArea', 'page.printTitles', 'page.gridlines', 'page.headings', 'insertChart', 'deleteChart', 'updateChart',
  'insert.chart', 'insert.chartColumn', 'insert.chartLine', 'insert.chartPie', 'insert.chartBar', 'insert.chartArea', 'insert.chartScatter',
  'insert.chartCombo', 'insert.chartDoughnut', 'insert.image', 'deleteImage', 'insert.shape', 'insert.pivot', 'deletePivot', 'data.get', 'addRows',
  'defineName', 'deleteName', 'toggleGroup', 'setFilterCriteria', 'toggleFilter', 'data.filter',
]);
const STRUCTURAL = new Set(['insertRowsAbove', 'insertRowsBelow', 'insertColsLeft', 'insertColsRight', 'deleteRows', 'deleteCols']);
/** Blocked while the workbook structure is protected. */
const STRUCTURE_COMMANDS = new Set(['addSheet', 'sheet.add', 'renameSheet', 'deleteSheet', 'moveSheet', 'sheet.duplicate', 'duplicateSheet', 'sheet.hide', 'hideSheet', 'sheet.unhide', 'unhideSheet', 'setSheetColor']);

function b64(bytes: Uint8Array): string {
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
}

function dataUrlBytes(url: string): Uint8Array {
  const comma = url.indexOf(',');
  const bin = atob(url.slice(comma + 1));
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function imageSize(bytes: Uint8Array, mime: string): Promise<{ w: number; h: number } | null> {
  if (typeof createImageBitmap === 'undefined') return null;
  try {
    const bmp = await createImageBitmap(new Blob([bytes as BlobPart], { type: mime }));
    const out = { w: bmp.width, h: bmp.height };
    bmp.close();
    return out;
  } catch { return null; }
}

function quote(name: string): string {
  return /^[A-Za-z_][A-Za-z0-9_.]*$/.test(name) ? name : "'" + name.replace(/'/g, "''") + "'";
}

function colIndexOf(s: string): number {
  let n = 0;
  for (const ch of s.toUpperCase()) n = n * 26 + ch.charCodeAt(0) - 64;
  return n - 1;
}

/** Adds or removes one decimal place in a number format. */
export function changeDecimals(fmt: string | undefined, d: number): string {
  let f = !fmt || fmt === 'general' ? '0' : fmt;
  const m = /0(\.0+)?/.exec(f);
  if (!m) return f;
  const dec = m[1] ? m[1].length - 1 : 0;
  const nd = Math.max(0, dec + d);
  f = f.slice(0, m.index) + '0' + (nd ? '.' + '0'.repeat(nd) : '') + f.slice(m.index + m[0].length);
  return f;
}

export { colName };

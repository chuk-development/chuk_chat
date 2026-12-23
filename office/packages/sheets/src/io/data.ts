/**
 * A plain, position-based copy of a workbook. File formats (xlsx, ods,
 * csv) convert to and from it; load/collect move it in and out of Yjs.
 */
import { normRange, type RangePos } from '../model/a1';
import { decodeRefs, encodeRefs, findRefs, refToA1 } from '../model/formula';
import type { CellStyle, CfRule, ChartType, CompareOp, FilterCriteria, ValidationKind } from '../model/types';
import { cellKey, cleanStyle, DEFAULT_COLS, DEFAULT_ROWS, newId, splitKey, type Workbook } from '../model/workbook';
import type { CalcEngine } from '../engine/engine';
import type { SheetOps } from '../model/ops';

export type DataValue = number | string | boolean | { f: string; result?: number | string | boolean | null } | { e: string };

export interface DataCell { row: number; col: number; v?: DataValue; style?: CellStyle }

export type DataCf =
  | { kind: 'scale'; range: RangePos; min: string; mid?: string; max: string }
  | { kind: 'cellIs'; range: RangePos; op: 'gt' | 'lt' | 'ge' | 'le' | 'eq' | 'ne' | 'between' | 'notBetween'; a: number; b?: number; style: CellStyle }
  | { kind: 'text'; range: RangePos; op: 'contains' | 'notContains' | 'begins' | 'ends'; value: string; style: CellStyle }
  | { kind: 'dataBar'; range: RangePos; color: string };

export interface DataValidation { range: RangePos; kind: ValidationKind; items?: string[]; sourceRef?: string; min?: number; max?: number; strict: boolean; op?: CompareOp; display?: 'arrow' | 'chip' | 'plain'; colors?: Record<string, string>; prompt?: string; errorText?: string; formula?: string }

export interface DataChart { type: ChartType; title?: string; range: RangePos; dataSheet?: string; series?: number[]; at: { row: number; col: number }; w: number; h: number }

export interface SheetData {
  name: string;
  color?: string;
  frozenRows?: number;
  frozenCols?: number;
  cells: DataCell[];
  colWidths: Map<number, number>;
  rowHeights: Map<number, number>;
  hiddenRows: number[];
  hiddenCols: number[];
  merges: RangePos[];
  cf: DataCf[];
  validations: DataValidation[];
  filter?: RangePos;
  filterCriteria?: Map<number, FilterCriteria>;
  charts: DataChart[];
  // round 2 (all optional, file formats fill what they know)
  notes?: { row: number; col: number; text: string; author?: string }[];
  comments?: { row: number; col: number; author: string; text: string; createdAt?: number; resolved?: boolean; replies: { author: string; text: string; createdAt?: number }[] }[];
  links?: { row: number; col: number; url: string }[];
  /** Images: src is a data URL (or a blob ref when exporting from the store). */
  images?: { at: { row: number; col: number }; w: number; h: number; src: string; mime: string; alt?: string }[];
  /** Whole-sheet protection flag (Excel "Blatt schützen"). */
  protectedSheet?: boolean;
  /** Spilled array formulas: anchor and the area they fill (xlsx array formula). */
  arrays?: { row: number; col: number; area: RangePos }[];
  hidden?: boolean;
}

export interface WorkbookData {
  sheets: SheetData[];
  /** English refs with sheet names, e.g. "Budget!$B$2:$B$13". */
  names: { name: string; ref: string }[];
  /** Import notes for the user (cut texts, dropped links or pictures); German. */
  warnings?: string[];
}

export function emptySheet(name: string): SheetData {
  return { name, cells: [], colWidths: new Map(), rowHeights: new Map(), hiddenRows: [], hiddenCols: [], merges: [], cf: [], validations: [], charts: [] };
}

/** Replaces the whole workbook content with the given data (one transaction). */
export function loadWorkbookData(wb: Workbook, data: WorkbookData, origin: unknown, opts: { user?: { id: string; name: string } } = {}): void {
  wb.doc.transact(() => {
    const old = wb.sheetIds();
    for (const sid of old) wb.meta(sid).set('deleted', true);
    wb.sheetList.delete(0, wb.sheetList.length);
    for (const k of [...wb.names.keys()]) wb.names.delete(k);
    wb.invalidate();
    const sids: string[] = [];
    const used = new Set<string>();
    for (const s of data.sheets) {
      let name = s.name.slice(0, 31) || 'Tabelle';
      while (used.has(name.toLowerCase())) name = name.slice(0, 27) + ' (' + used.size + ')';
      used.add(name.toLowerCase());
      let maxR = 0, maxC = 0;
      for (const c of s.cells) { if (c.row > maxR) maxR = c.row; if (c.col > maxC) maxC = c.col; }
      for (const m of s.merges) { maxR = Math.max(maxR, m.r1); maxC = Math.max(maxC, m.c1); }
      const sid = newId('s');
      wb.createSheetTypes(sid, name, Math.max(DEFAULT_ROWS, maxR + 101), Math.max(DEFAULT_COLS, maxC + 6));
      wb.sheetList.push([sid]);
      wb.invalidate();
      sids.push(sid);
    }
    data.sheets.forEach((s, i) => {
      const sid = sids[i];
      const meta = wb.meta(sid);
      if (s.color) meta.set('color', s.color);
      if (s.frozenRows) meta.set('frozenRows', s.frozenRows);
      if (s.frozenCols) meta.set('frozenCols', s.frozenCols);
      const o = wb.order(sid);
      const cells = wb.cells(sid);
      const fmt = wb.fmt(sid);
      const ctx = wb.idContext(sid);
      for (const c of s.cells) {
        const key = cellKey(o.rowIds[c.row], o.colIds[c.col]);
        if (c.v !== undefined && c.v !== '') {
          let v = c.v;
          if (typeof v === 'object' && 'f' in v) v = { f: encodeRefs(v.f, ctx) };
          cells.set(key, v as never);
        }
        if (c.style) {
          const id = wb.internStyle(c.style);
          if (id) fmt.set(key, id);
        }
      }
      for (const [col, px] of s.colWidths) if (o.colIds[col]) wb.colWidths(sid).set(o.colIds[col], Math.round(px));
      for (const [row, px] of s.rowHeights) if (o.rowIds[row]) wb.rowHeights(sid).set(o.rowIds[row], Math.round(px));
      for (const r of s.hiddenRows) if (o.rowIds[r]) wb.hiddenRows(sid).set(o.rowIds[r], true);
      for (const c of s.hiddenCols) if (o.colIds[c]) wb.hiddenCols(sid).set(o.colIds[c], true);
      for (const m of s.merges) wb.merges(sid).set(newId('m'), wb.toIdRange(sid, normRange(m)));
      s.cf.forEach((r, p) => {
        const id = newId('cf');
        wb.cf(sid).set(id, { ...(r as object), id, range: wb.toIdRange(sid, normRange(r.range)), priority: p } as CfRule);
      });
      for (const v of s.validations) {
        const id = newId('dv');
        let source: { sheet: string; range: ReturnType<Workbook['toIdRange']> } | undefined;
        if (v.sourceRef) {
          const ref = findRefs('=' + v.sourceRef, 'en')[0];
          const ssid = ref?.sheet ? sids[data.sheets.findIndex((x) => x.name.toLowerCase() === ref.sheet!.toLowerCase())] : sid;
          if (ref && ssid) source = { sheet: ssid, range: wb.toIdRange(ssid, normRange({ r0: ref.r0.idx, c0: ref.c0.idx, r1: ref.r1.idx, c1: ref.c1.idx })) };
        }
        wb.validation(sid).set(id, JSON.parse(JSON.stringify({ id, kind: v.kind, items: v.items, source, min: v.min, max: v.max, strict: v.strict, op: v.op, display: v.display, colors: v.colors, prompt: v.prompt, errorText: v.errorText, formula: v.formula, range: wb.toIdRange(sid, normRange(v.range)) })));
      }
      if (s.filter) {
        wb.filter(sid).set('range', wb.toIdRange(sid, normRange(s.filter)));
        for (const [col, crit] of s.filterCriteria ?? []) if (o.colIds[col]) wb.filter(sid).set('c:' + o.colIds[col], crit);
      }
      const key = (row: number, col: number) => (o.rowIds[row] && o.colIds[col] ? cellKey(o.rowIds[row], o.colIds[col]) : null);
      for (const n of s.notes ?? []) { const k = key(n.row, n.col); if (k) wb.notes(sid).set(k, { text: n.text, authorId: 'import', author: n.author ?? '', createdAt: Date.now() }); }
      for (const l of s.links ?? []) { const k = key(l.row, l.col); if (k) wb.links(sid).set(k, l.url); }
      for (const c of s.comments ?? []) {
        if (!o.rowIds[c.row] || !o.colIds[c.col]) continue;
        const id = newId('k');
        const t0 = c.createdAt ?? Date.now();
        wb.comments(sid).set(id, { id, row: o.rowIds[c.row], col: o.colIds[c.col], authorId: 'import:' + c.author, author: c.author, color: '#52525b', text: c.text, mentions: [], createdAt: t0 });
        c.replies.forEach((r, i) => { const rid = newId('kr'); wb.replies(sid).set(rid, { id: rid, thread: id, authorId: 'import:' + r.author, author: r.author, color: '#52525b', text: r.text, mentions: [], createdAt: r.createdAt ?? t0 + i + 1 }); });
        if (c.resolved) wb.commentState(sid).set(id, { resolved: true, resolvedBy: null, at: Date.now() });
      }
      for (const im of s.images ?? []) {
        if (!o.rowIds[im.at.row] || !o.colIds[im.at.col]) continue;
        const id = newId('im');
        wb.images(sid).set(id, JSON.parse(JSON.stringify({ id, src: im.src, mime: im.mime, alt: im.alt, w: Math.round(im.w), h: Math.round(im.h), anchor: { row: o.rowIds[im.at.row], col: o.colIds[im.at.col], dx: 0, dy: 0 } })));
      }
      if (s.protectedSheet) {
        const id = newId('pr');
        const u = opts.user ?? { id: 'import', name: 'Import' };
        wb.protection(sid).set(id, { id, owner: u.id, ownerName: u.name, editors: [], description: 'Aus der Datei' });
      }
      if (s.hidden && data.sheets.some((x) => !x.hidden)) meta.set('hidden', true);
    });
    // Charts after all sheets exist (data can sit on another sheet).
    data.sheets.forEach((s, i) => {
      const sid = sids[i];
      for (const c of s.charts) {
        const dIdx = c.dataSheet ? data.sheets.findIndex((x) => x.name.toLowerCase() === c.dataSheet!.toLowerCase()) : i;
        const dsid = sids[dIdx >= 0 ? dIdx : i];
        const o = wb.order(sid);
        wb.ensureRows(sid, c.at.row + 1);
        wb.ensureCols(sid, c.at.col + 1);
        const id = newId('ch');
        wb.charts(sid).set(id, {
          id, type: c.type, title: c.title, range: wb.toIdRange(dsid, normRange(c.range)), ...(c.series ? { series: c.series } : {}),
          ...(dsid !== sid ? { dataSheet: dsid } : {}),
          anchor: { row: wb.order(sid).rowIds[c.at.row] ?? o.rowIds[0], col: wb.order(sid).colIds[c.at.col] ?? o.colIds[0], dx: 0, dy: 0 }, w: c.w, h: c.h,
        });
      }
    });
    for (const n of data.names) {
      if (!sids.length) break;
      const en = n.ref.startsWith('=') ? n.ref : '=' + n.ref;
      if (!findRefs(en, 'en').every((r) => r.sheet)) continue;
      wb.names.set(n.name, { ref: encodeRefs(en, wb.idContext(sids[0])) });
    }
  }, origin);
}

/** Reads the workbook into plain data (values computed by IronCalc). */
export function collectWorkbookData(wb: Workbook, engine: CalcEngine, ops: SheetOps): WorkbookData {
  const sheets: SheetData[] = [];
  for (const sid of wb.sheetIds()) {
    const s = emptySheet(wb.sheetName(sid));
    const meta = wb.meta(sid);
    s.color = meta.get('color') as string | undefined;
    s.frozenRows = (meta.get('frozenRows') as number) || undefined;
    s.frozenCols = (meta.get('frozenCols') as number) || undefined;
    const o = wb.order(sid);
    const ctx = wb.idContext(sid);
    const keys = new Set([...wb.cells(sid).keys(), ...wb.fmt(sid).keys()]);
    for (const key of keys) {
      const [r, c] = splitKey(key);
      const row = o.rowIdx.get(r), col = o.colIdx.get(c);
      if (row === undefined || col === undefined) continue;
      const v = wb.cells(sid).get(key);
      const st = wb.fmt(sid).get(key);
      const style = st ? wb.styles.get(st) : undefined;
      let dv: DataValue | undefined;
      if (v !== undefined) {
        if (typeof v === 'object' && 'f' in v) dv = { f: decodeRefs(v.f, ctx), result: engine.raw(sid, row, col) };
        else dv = v as DataValue;
      }
      if (dv === undefined && !style) continue;
      s.cells.push({ row, col, v: dv, style: style ? cleanStyle(style) : undefined });
    }
    s.cells.sort((a, b) => a.row - b.row || a.col - b.col);
    for (const [id, px] of wb.colWidths(sid)) { const i = o.colIdx.get(id); if (i !== undefined) s.colWidths.set(i, px); }
    for (const [id, px] of wb.rowHeights(sid)) { const i = o.rowIdx.get(id); if (i !== undefined) s.rowHeights.set(i, px); }
    for (const id of wb.hiddenRows(sid).keys()) { const i = o.rowIdx.get(id); if (i !== undefined) s.hiddenRows.push(i); }
    for (const id of wb.hiddenCols(sid).keys()) { const i = o.colIdx.get(id); if (i !== undefined) s.hiddenCols.push(i); }
    s.merges = ops.mergedAreas(sid);
    for (const rule of [...wb.cf(sid).values()].sort((a, b) => a.priority - b.priority)) {
      const range = wb.fromIdRange(sid, rule.range);
      if (!range) continue;
      const { id: _id, priority: _p, range: _r, ...rest } = rule;
      void _id; void _p; void _r;
      s.cf.push({ ...(rest as object), range } as DataCf);
    }
    for (const v of wb.validation(sid).values()) {
      const range = wb.fromIdRange(sid, v.range);
      if (!range) continue;
      let sourceRef: string | undefined;
      if (v.source) {
        const p = wb.fromIdRange(v.source.sheet, v.source.range);
        if (p) sourceRef = refToA1({ sheet: wb.sheetName(v.source.sheet), kind: 'range', r0: { idx: p.r0, abs: true }, c0: { idx: p.c0, abs: true }, r1: { idx: p.r1, abs: true }, c1: { idx: p.c1, abs: true } });
      }
      s.validations.push({ range, kind: v.kind, items: v.items, sourceRef, min: v.min, max: v.max, strict: v.strict, op: v.op, display: v.display, colors: v.colors, prompt: v.prompt, errorText: v.errorText, formula: v.formula });
    }
    const fr = ops.filterRange(sid);
    if (fr) s.filter = fr;
    // Round 2: notes, comments, links, images, protection, spills and pivot output (as values).
    const pos = (key: string) => { const [r, c] = splitKey(key); return { row: o.rowIdx.get(r), col: o.colIdx.get(c) }; };
    s.notes = [];
    for (const [key, n] of wb.notes(sid)) { const p = pos(key); if (p.row !== undefined && p.col !== undefined) s.notes.push({ row: p.row, col: p.col, text: n.text, author: n.author }); }
    s.links = [];
    for (const [key, url] of wb.links(sid)) { const p = pos(key); if (p.row !== undefined && p.col !== undefined) s.links.push({ row: p.row, col: p.col, url }); }
    s.comments = ops.listComments(sid).filter((c) => c.anchored).map((c) => ({ row: c.row, col: c.col, author: c.author, text: c.text, createdAt: c.createdAt, resolved: c.resolved, replies: c.replies.map((r) => ({ author: r.author, text: r.text, createdAt: r.createdAt })) }));
    s.images = [];
    for (const im of wb.images(sid).values()) {
      const row = o.rowIdx.get(im.anchor.row), col = o.colIdx.get(im.anchor.col);
      if (row === undefined || col === undefined || im.shape) continue;
      s.images.push({ at: { row, col }, w: im.w, h: im.h, src: im.src, mime: im.mime, alt: im.alt });
    }
    s.protectedSheet = [...wb.protection(sid).values()].some((p) => !p.range);
    if (wb.meta(sid).get('hidden')) s.hidden = true;
    s.arrays = engine.spillList(sid).map((sp) => ({ row: sp.row, col: sp.col, area: { r0: sp.row, c0: sp.col, r1: sp.row + sp.h - 1, c1: sp.col + sp.w - 1 } }));
    const have = new Set(s.cells.map((c) => c.row + ':' + c.col));
    const virtualCells: DataCell[] = [];
    const addVirtual = (row: number, col: number) => {
      const k = row + ':' + col;
      const v = engine.raw(sid, row, col);
      if (v === null || v === '') return;
      const st = wb.getStyle(sid, row, col);
      const vc = engine.virtualAt(sid, row, col);
      const style = Object.keys(st).length ? cleanStyle(st) : vc?.fmt ? { numFmt: vc.fmt } : vc?.hint === 'h' || vc?.hint === 't' ? { font: { b: true } } : undefined;
      const dv: DataValue = typeof v === 'string' && v.startsWith('#') && engine.cellType(sid, row, col) === 16 ? { e: v } : v;
      const i = s.cells.findIndex((c) => c.row === row && c.col === col && c.v === undefined);
      if (i >= 0) s.cells[i] = { ...s.cells[i], v: dv };
      else if (!have.has(k)) virtualCells.push({ row, col, v: dv, style });
      have.add(k);
    };
    for (const sp of engine.spillList(sid)) for (let i = 0; i < sp.h; i++) for (let j = 0; j < sp.w; j++) if (i || j) addVirtual(sp.row + i, sp.col + j);
    for (const a of engine.pivotAreas.get(sid) ?? []) if (!a.blocked) for (let r = a.r0; r <= a.r1; r++) for (let c = a.c0; c <= a.c1; c++) addVirtual(r, c);
    if (virtualCells.length) { s.cells.push(...virtualCells); s.cells.sort((a, b) => a.row - b.row || a.col - b.col); }
    for (const c of wb.charts(sid).values()) {
      const dsid = c.dataSheet ?? sid;
      const range = wb.fromIdRange(dsid, c.range);
      const row = o.rowIdx.get(c.anchor.row), col = o.colIdx.get(c.anchor.col);
      if (!range || row === undefined || col === undefined) continue;
      s.charts.push({ type: c.type, title: c.title, range, series: c.series, dataSheet: dsid !== sid ? wb.sheetName(dsid) : undefined, at: { row, col }, w: c.w, h: c.h });
    }
    sheets.push(s);
  }
  const names = [...wb.names.entries()].map(([name, d]) => ({ name, ref: decodeRefs(d.ref, wb.idContext(wb.sheetIds()[0])).replace(/^=/, '') }));
  return { sheets, names };
}

/** Excel date serial (1900 system) from a JS date (UTC parts). */
export function dateToSerial(d: Date): number {
  return (d.getTime() - Date.UTC(1899, 11, 30)) / 86400000;
}

export function serialToDate(n: number): Date {
  return new Date(Date.UTC(1899, 11, 30) + Math.round(n * 86400000));
}

/** Adds the sheets of `data` after the existing ones (Daten abrufen). Returns the new sheet ids. */
export function appendSheets(wb: Workbook, data: WorkbookData, origin: unknown): string[] {
  const ids: string[] = [];
  wb.doc.transact(() => {
    for (const s of data.sheets) {
      let maxR = 0, maxC = 0;
      for (const c of s.cells) { if (c.row > maxR) maxR = c.row; if (c.col > maxC) maxC = c.col; }
      const sid = newId('s');
      wb.createSheetTypes(sid, wb.uniqueSheetName(s.name.slice(0, 31) || 'Daten'), Math.max(DEFAULT_ROWS, maxR + 101), Math.max(DEFAULT_COLS, maxC + 6));
      wb.sheetList.push([sid]);
      wb.invalidate();
      const o = wb.order(sid);
      const ctx = wb.idContext(sid);
      for (const c of s.cells) {
        const key = cellKey(o.rowIds[c.row], o.colIds[c.col]);
        if (c.v !== undefined && c.v !== '') {
          let v = c.v;
          if (typeof v === 'object' && 'f' in v) v = { f: encodeRefs(v.f, ctx) };
          wb.cells(sid).set(key, v as never);
        }
        if (c.style) { const id = wb.internStyle(c.style); if (id) wb.fmt(sid).set(key, id); }
      }
      for (const [col, px] of s.colWidths) if (o.colIds[col]) wb.colWidths(sid).set(o.colIds[col], Math.round(px));
      ids.push(sid);
    }
  }, origin);
  return ids;
}

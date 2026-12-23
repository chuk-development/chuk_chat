/**
 * A plain, position-based copy of a workbook. File formats (xlsx, ods,
 * csv) convert to and from it; load/collect move it in and out of Yjs.
 */
import { normRange, type RangePos } from '../model/a1';
import { decodeRefs, encodeRefs, findRefs, refToA1 } from '../model/formula';
import type { CellStyle, CfRule, ChartType, FilterCriteria } from '../model/types';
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

export interface DataValidation { range: RangePos; kind: 'list' | 'number'; items?: string[]; sourceRef?: string; min?: number; max?: number; strict: boolean }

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
}

export interface WorkbookData {
  sheets: SheetData[];
  /** English refs with sheet names, e.g. "Budget!$B$2:$B$13". */
  names: { name: string; ref: string }[];
}

export function emptySheet(name: string): SheetData {
  return { name, cells: [], colWidths: new Map(), rowHeights: new Map(), hiddenRows: [], hiddenCols: [], merges: [], cf: [], validations: [], charts: [] };
}

/** Replaces the whole workbook content with the given data (one transaction). */
export function loadWorkbookData(wb: Workbook, data: WorkbookData, origin: unknown): void {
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
        wb.validation(sid).set(id, { id, kind: v.kind, items: v.items, source, min: v.min, max: v.max, strict: v.strict, range: wb.toIdRange(sid, normRange(v.range)) });
      }
      if (s.filter) {
        wb.filter(sid).set('range', wb.toIdRange(sid, normRange(s.filter)));
        for (const [col, crit] of s.filterCriteria ?? []) if (o.colIds[col]) wb.filter(sid).set('c:' + o.colIds[col], crit);
      }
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
      s.validations.push({ range, kind: v.kind, items: v.items, sourceRef, min: v.min, max: v.max, strict: v.strict });
    }
    const fr = ops.filterRange(sid);
    if (fr) s.filter = fr;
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

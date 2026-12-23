/**
 * OfficeToolset for Sheets: the tools a model uses to read and change a
 * workbook. Formulas in and out are English (like Excel files), values
 * are shown as the user sees them (German formats).
 */
import { colIndex, colName, normRange, parseRange, rangeA1, type RangePos } from '../model/a1';
import { decodeRefs, findRefs, functionInfo, functionsUsed } from '../model/formula';
import type { SheetOps, StylePatch } from '../model/ops';
import type { ChartType, OfficeToolset, ToolDef, ToolResult, BorderSide } from '../model/types';
import { splitKey, type Workbook } from '../model/workbook';
import type { CalcEngine } from '../engine/engine';
import { CELL_ERROR } from '../engine/engine';

/** Origin of AI changes; the undo manager tracks this class. */
export class AiOrigin {
  readonly kind = 'ai' as const;
  /** Contract extension (@office/ai): the AI run id, when the agent loop passed it. */
  readonly run?: string;
  constructor(readonly toolCall: string, run?: string) {
    if (run) this.run = run;
  }
}

export const NUMBER_FORMATS: Record<string, string> = {
  general: 'general',
  number: '#,##0.00',
  integer: '#,##0',
  currency: '#,##0.00 "€"',
  currency0: '#,##0 "€"',
  percent: '0.0 %',
  percent0: '0 %',
  date: 'dd.mm.yyyy',
  datetime: 'dd.mm.yyyy hh:mm',
  time: 'hh:mm',
  scientific: '0.00E+00',
  text: '@',
};

const S = (props: Record<string, object>, required: string[] = []) => ({ type: 'object', properties: props, required });
const str = (description: string) => ({ type: 'string', description });
const num = (description: string) => ({ type: 'number', description });

export const SHEET_TOOLS: ToolDef[] = [
  { name: 'sheet_overview', description: 'List sheets with used ranges, header rows, frozen panes, filters, charts and named ranges.', parameters: S({}) },
  {
    name: 'sheet_read_range',
    description: 'Read cells as a table: shown value and the formula (English) of each cell. Range like "Budget!A1:F20" or "A1:F20" (active sheet).',
    parameters: S({ range: str('A1 range, optional sheet prefix') }, ['range']),
  },
  {
    name: 'sheet_set_cells',
    description: 'Write a 2D array of values into a range starting at its top-left cell. Strings starting with "=" are formulas in English notation (e.g. =SUM(B2:B13)). Numbers as JSON numbers. null clears a cell.',
    parameters: S({ range: str('Top-left cell or range, e.g. "E1" or "Budget!E1:E13"'), values: { type: 'array', items: { type: 'array', items: {} } } }, ['range', 'values']),
  },
  {
    name: 'sheet_format',
    description: 'Format a range. style: bold, italic, underline, strike (bool), fontColor, fillColor (hex), fontSize (pt), align (left|center|right), valign (top|middle|bottom), wrap (bool), numberFormat (general|number|integer|currency|percent|date|time|text or an Excel format code), borders (all|outer|inner|none).',
    parameters: S({ range: str('A1 range'), style: { type: 'object' } }, ['range', 'style']),
  },
  { name: 'sheet_insert_rows', description: 'Insert empty rows before a row number (1-based).', parameters: S({ sheet: str('sheet name (optional)'), before: num('row number'), count: num('how many, default 1') }, ['before']) },
  { name: 'sheet_insert_cols', description: 'Insert empty columns before a column letter.', parameters: S({ sheet: str('sheet name (optional)'), before: str('column letter'), count: num('how many, default 1') }, ['before']) },
  { name: 'sheet_delete_rows', description: 'Delete rows starting at a row number (1-based).', parameters: S({ sheet: str('sheet name (optional)'), from: num('first row number'), count: num('how many, default 1') }, ['from']) },
  { name: 'sheet_delete_cols', description: 'Delete columns starting at a column letter.', parameters: S({ sheet: str('sheet name (optional)'), from: str('first column letter'), count: num('how many, default 1') }, ['from']) },
  {
    name: 'sheet_sort',
    description: 'Sort the rows of a range by one or more columns.',
    parameters: S({ range: str('A1 range'), by: { type: 'array', items: S({ column: str('column letter'), order: { type: 'string', enum: ['asc', 'desc'] } }) }, header: { type: 'boolean', description: 'first row is a header (default true)' } }, ['range', 'by']),
  },
  {
    name: 'sheet_filter',
    description: 'Turn a filter on for a range (or off with range null) and optionally filter one column: hide_values (shown values to hide) or condition {op: gt|lt|eq|contains, value}.',
    parameters: S({ range: { type: ['string', 'null'] }, column: str('column letter'), hide_values: { type: 'array', items: { type: 'string' } }, condition: { type: 'object' } }, ['range']),
  },
  { name: 'sheet_add_sheet', description: 'Add a new sheet.', parameters: S({ name: str('sheet name') }, ['name']) },
  {
    name: 'sheet_create_chart',
    description: 'Create a chart from a range: first row = series names, first column = categories (x values for scatter).',
    parameters: S({ type: { type: 'string', enum: ['bar', 'column', 'line', 'pie', 'scatter'] }, range: str('A1 range'), title: str('title'), anchor: str('top-left cell for the chart, default right of the data') }, ['type', 'range']),
  },
  { name: 'sheet_explain_formula', description: 'Explain the formula in a cell: functions used, cells it reads (with values) and cells that depend on it.', parameters: S({ cell: str('cell, e.g. "D14" or "Budget!D14"') }, ['cell']) },
  { name: 'sheet_check', description: 'Find problems: error values (#REF!, #DIV/0!, #NAME?, #VALUE!, #N/A), circular references.', parameters: S({ sheet: str('sheet name (optional, default all)') }) },
];

export interface ToolsetHost {
  wb: Workbook;
  engine: CalcEngine;
  ops: SheetOps;
  activeSheet(): string;
}

let callSeq = 0;

export function createSheetsToolset(host: ToolsetHost): OfficeToolset {
  const { wb, engine, ops } = host;

  const resolveSheet = (name?: string): string => {
    if (!name) return host.activeSheet();
    const sid = wb.sheetIdByName(name);
    if (!sid) throw new Error(`Unknown sheet "${name}". Sheets: ${wb.sheetIds().map((s) => wb.sheetName(s)).join(', ')}`);
    return sid;
  };

  const resolveRange = (text: string): { sid: string; r: RangePos } => {
    const p = parseRange(text);
    if (!p) throw new Error(`Invalid range "${text}"`);
    const sid = resolveSheet(p.sheet);
    const r = ops.clipToUsed(sid, normRange(p));
    return { sid, r };
  };

  const cellText = (sid: string, row: number, col: number): string => {
    const v = wb.getCell(sid, row, col);
    if (v === undefined) return '';
    const shown = engine.formatted(sid, row, col);
    if (typeof v === 'object' && 'f' in v) return `${shown} {${decodeRefs(v.f, wb.idContext(sid))}}`;
    return shown;
  };

  const readRange = (sid: string, r: RangePos, limit = 2000): string => {
    const lines: string[] = [];
    const cols: string[] = [];
    for (let c = r.c0; c <= r.c1; c++) cols.push(colName(c));
    lines.push(`Sheet "${wb.sheetName(sid)}" ${rangeA1(r)}. Cells: shown value {formula}.`);
    lines.push('| row | ' + cols.join(' | ') + ' |');
    let n = 0;
    for (let row = r.r0; row <= r.r1; row++) {
      const vals: string[] = [];
      for (let c = r.c0; c <= r.c1; c++) { vals.push(cellText(sid, row, c).replace(/\|/g, '\\|')); n++; }
      lines.push(`| ${row + 1} | ${vals.join(' | ')} |`);
      if (n > limit) { lines.push(`… cut after ${limit} cells; read a smaller range.`); break; }
    }
    return lines.join('\n');
  };

  const overview = (): string => {
    const out: string[] = [];
    for (const sid of wb.sheetIds()) {
      const used = wb.usedRange(sid);
      const meta = wb.meta(sid);
      let line = `- Sheet "${wb.sheetName(sid)}"${sid === host.activeSheet() ? ' (active)' : ''}: `;
      if (!used) line += 'empty';
      else {
        const all = { r0: 0, c0: 0, r1: used.r1, c1: used.c1 };
        line += `used range ${rangeA1(all)}`;
        const header: string[] = [];
        for (let c = 0; c <= Math.min(used.c1, 25); c++) {
          const t = engine.formatted(sid, used.r0, c);
          if (t) header.push(`${colName(c)}=${t}`);
        }
        if (header.length) line += `; header row ${used.r0 + 1}: ${header.join(', ')}`;
      }
      const fr = meta.get('frozenRows') as number | undefined, fc = meta.get('frozenCols') as number | undefined;
      if (fr || fc) line += `; frozen ${fr ?? 0} rows, ${fc ?? 0} cols`;
      const filt = ops.filterRange(sid);
      if (filt) line += `; filter on ${rangeA1(filt)}`;
      const charts = [...wb.charts(sid).values()];
      if (charts.length) line += `; charts: ${charts.map((c) => `${c.type}${c.title ? ` "${c.title}"` : ''} (${(() => { const p = wb.fromIdRange(sid, c.range); return p ? rangeA1(p) : '?'; })()})`).join(', ')}`;
      out.push(line);
    }
    const names = [...wb.names.entries()];
    if (names.length) out.push('Named ranges: ' + names.map(([n, d]) => `${n} = ${decodeRefs(d.ref, wb.idContext(wb.sheetIds()[0])).replace(/^=/, '')}`).join(', '));
    return out.join('\n');
  };

  const stylePatch = (st: Record<string, unknown>): { patch: StylePatch; borders?: string } => {
    const patch: StylePatch = {};
    const font: NonNullable<StylePatch['font']> = {};
    if ('bold' in st) font.b = !!st.bold;
    if ('italic' in st) font.i = !!st.italic;
    if ('underline' in st) font.u = !!st.underline;
    if ('strike' in st) font.s = !!st.strike;
    if (typeof st.fontColor === 'string') font.color = st.fontColor;
    if (typeof st.fontSize === 'number') font.sz = st.fontSize;
    if (Object.keys(font).length) patch.font = font;
    if ('fillColor' in st) patch.fill = (st.fillColor as string) || null;
    const align: NonNullable<StylePatch['align']> = {};
    if (typeof st.align === 'string') align.h = st.align as 'left';
    if (typeof st.valign === 'string') align.v = st.valign as 'top';
    if ('wrap' in st) align.wrap = !!st.wrap;
    if (Object.keys(align).length) patch.align = align;
    if (typeof st.numberFormat === 'string') patch.numFmt = NUMBER_FORMATS[st.numberFormat] ?? st.numberFormat;
    return { patch, borders: typeof st.borders === 'string' ? st.borders : undefined };
  };

  const changed = (sid: string, r: RangePos) => () => `Done. ${wb.sheetName(sid)}!${rangeA1(r)}:\n` + readRange(sid, r, 200);

  type Out = string | (() => string);
  const tools: Record<string, (a: Record<string, unknown>, origin: AiOrigin) => Out> = {
    sheet_overview: () => overview(),
    sheet_read_range: (a) => {
      const { sid, r } = resolveRange(String(a.range));
      return readRange(sid, r);
    },
    sheet_set_cells: (a, origin) => {
      const p = parseRange(String(a.range));
      if (!p) throw new Error(`Invalid range "${a.range}"`);
      const sid = resolveSheet(p.sheet);
      const values = a.values as (string | number | boolean | null)[][];
      if (!Array.isArray(values) || !values.every(Array.isArray)) throw new Error('values must be a 2D array');
      ops.setCells(sid, p.r0, p.c0, values, origin, 'en');
      const w = Math.max(1, ...values.map((l) => l.length));
      return changed(sid, { r0: p.r0, c0: p.c0, r1: p.r0 + values.length - 1, c1: p.c0 + w - 1 });
    },
    sheet_format: (a, origin) => {
      const { sid, r } = resolveRange(String(a.range));
      const { patch, borders } = stylePatch((a.style ?? {}) as Record<string, unknown>);
      wb.doc.transact(() => {
        if (Object.keys(patch).length) ops.applyStyle(sid, r, patch, origin);
        if (borders) {
          const side: BorderSide | null = borders === 'none' ? null : { style: 'thin', color: '#000000' };
          ops.setBorders(sid, r, borders as 'all', side, origin);
        }
      }, origin);
      return `Formatted ${wb.sheetName(sid)}!${rangeA1(r)}.`;
    },
    sheet_insert_rows: (a, origin) => {
      const sid = resolveSheet(a.sheet as string | undefined);
      const n = Math.max(1, Number(a.count ?? 1));
      ops.insertRows(sid, Number(a.before) - 1, n, origin);
      return `Inserted ${n} row(s) before row ${a.before} in ${wb.sheetName(sid)}.`;
    },
    sheet_insert_cols: (a, origin) => {
      const sid = resolveSheet(a.sheet as string | undefined);
      const n = Math.max(1, Number(a.count ?? 1));
      ops.insertCols(sid, colIndex(String(a.before)), n, origin);
      return `Inserted ${n} column(s) before column ${a.before} in ${wb.sheetName(sid)}.`;
    },
    sheet_delete_rows: (a, origin) => {
      const sid = resolveSheet(a.sheet as string | undefined);
      const n = Math.max(1, Number(a.count ?? 1));
      ops.deleteRows(sid, Number(a.from) - 1, n, origin);
      return `Deleted ${n} row(s) from row ${a.from} in ${wb.sheetName(sid)}.`;
    },
    sheet_delete_cols: (a, origin) => {
      const sid = resolveSheet(a.sheet as string | undefined);
      const n = Math.max(1, Number(a.count ?? 1));
      ops.deleteCols(sid, colIndex(String(a.from)), n, origin);
      return `Deleted ${n} column(s) from column ${a.from} in ${wb.sheetName(sid)}.`;
    },
    sheet_sort: (a, origin) => {
      const { sid, r } = resolveRange(String(a.range));
      const by = (a.by as { column: string; order?: string }[]) ?? [];
      if (!by.length) throw new Error('by needs at least one column');
      ops.sort(sid, r, by.map((b) => ({ col: colIndex(b.column), asc: b.order !== 'desc' })), a.header !== false, origin);
      return changed(sid, r);
    },
    sheet_filter: (a, origin) => {
      if (a.range === null || a.range === undefined || a.range === '') {
        const sid = host.activeSheet();
        ops.setFilter(sid, null, origin);
        return `Filter removed on ${wb.sheetName(sid)}.`;
      }
      const { sid, r } = resolveRange(String(a.range));
      wb.doc.transact(() => {
        const cur = ops.filterRange(sid);
        if (!cur || rangeA1(cur) !== rangeA1(r)) ops.setFilter(sid, r, origin);
        if (a.column) {
          const crit: { hidden?: string[]; op?: 'gt'; value?: string | number } = {};
          if (Array.isArray(a.hide_values)) crit.hidden = a.hide_values.map(String);
          const cond = a.condition as { op?: string; value?: string | number } | undefined;
          if (cond?.op) { crit.op = cond.op as 'gt'; crit.value = cond.value; }
          ops.setFilterCriteria(sid, colIndex(String(a.column)), crit, origin);
        }
      }, origin);
      return () => { const hidden = ops.filteredRows(sid); return `Filter on ${wb.sheetName(sid)}!${rangeA1(r)}. Hidden rows: ${hidden.size ? [...hidden].map((x) => x + 1).join(', ') : 'none'}.`; };
    },
    sheet_add_sheet: (a, origin) => {
      const sid = ops.addSheet(String(a.name ?? ''), origin);
      return `Added sheet "${wb.sheetName(sid)}".`;
    },
    sheet_create_chart: (a, origin) => {
      const { sid, r } = resolveRange(String(a.range));
      const type = String(a.type) as ChartType;
      if (!['bar', 'column', 'line', 'pie', 'scatter'].includes(type)) throw new Error('type must be bar, column, line, pie or scatter');
      let at = { row: r.r0, col: r.c1 + 2 };
      if (a.anchor) {
        const p = parseRange(String(a.anchor));
        if (p) at = { row: p.r0, col: p.c0 };
      }
      ops.addChart(sid, { type, title: a.title as string | undefined, range: r, at, w: 480, h: 288 }, origin);
      return `Created ${type} chart from ${wb.sheetName(sid)}!${rangeA1(r)} at ${colName(at.col)}${at.row + 1}.`;
    },
    sheet_explain_formula: (a) => {
      const p = parseRange(String(a.cell));
      if (!p) throw new Error(`Invalid cell "${a.cell}"`);
      const sid = resolveSheet(p.sheet);
      const v = wb.getCell(sid, p.r0, p.c0);
      const here = `${wb.sheetName(sid)}!${colName(p.c0)}${p.r0 + 1}`;
      const out: string[] = [];
      out.push(`${here} shows ${JSON.stringify(engine.formatted(sid, p.r0, p.c0))}.`);
      if (!v || typeof v !== 'object' || !('f' in v)) {
        out.push('The cell holds a value, not a formula.');
      } else {
        const en = decodeRefs(v.f, wb.idContext(sid));
        out.push(`Formula: ${en}  (German: ${ops.formulaText(sid, v.f, 'de')})`);
        const fns = [...new Set(functionsUsed(en, 'en'))];
        for (const f of fns) {
          const info = functionInfo(f, 'en');
          out.push(`- ${f}${info ? `(${info.args.map((x) => x[0]).join(', ')}): ${info.desc}` : ': unknown function'}`);
        }
        const refs = findRefs(en, 'en');
        if (refs.length) out.push('Reads:');
        for (const r of refs) {
          const rsid = r.sheet ? wb.sheetIdByName(r.sheet) : sid;
          const text = en.slice(r.start, r.end);
          if (!rsid) { out.push(`- ${text}: sheet not found`); continue; }
          if (r.kind === 'cell') out.push(`- ${text} = ${JSON.stringify(engine.formatted(rsid, r.r0.idx, r.c0.idx))}`);
          else {
            const rr = ops.clipToUsed(rsid, { r0: r.r0.idx, c0: r.c0.idx, r1: r.r1.idx, c1: r.c1.idx });
            const vals: string[] = [];
            for (let row = rr.r0; row <= rr.r1 && vals.length < 20; row++) for (let c = rr.c0; c <= rr.c1 && vals.length < 20; c++) {
              const t = engine.formatted(rsid, row, c);
              if (t) vals.push(`${colName(c)}${row + 1}=${t}`);
            }
            out.push(`- ${text}: ${vals.join(', ') || 'empty'}`);
          }
        }
      }
      const deps = dependents(sid, p.r0, p.c0);
      out.push(deps.length ? `Used by: ${deps.slice(0, 30).join(', ')}` : 'No formula uses this cell.');
      if (engine.cellType(sid, p.r0, p.c0) === CELL_ERROR) out.push(`Error value: ${engine.formatted(sid, p.r0, p.c0)}.`);
      return out.join('\n');
    },
    sheet_check: (a) => {
      const sids = a.sheet ? [resolveSheet(String(a.sheet))] : wb.sheetIds();
      const problems: string[] = [];
      for (const sid of sids) {
        const o = wb.order(sid);
        for (const [key, v] of wb.cells(sid)) {
          const [rid, cid] = splitKey(key);
          const row = o.rowIdx.get(rid), col = o.colIdx.get(cid);
          if (row === undefined || col === undefined) continue;
          if (engine.cellType(sid, row, col) !== CELL_ERROR) continue;
          const shown = engine.formatted(sid, row, col);
          const raw = engine.raw(sid, row, col);
          const f = typeof v === 'object' && 'f' in v ? ` {${decodeRefs(v.f, wb.idContext(sid))}}` : '';
          const kind = raw === '#CIRC!' ? 'circular reference' : String(raw);
          problems.push(`- ${wb.sheetName(sid)}!${colName(col)}${row + 1}: ${kind} (${shown})${f}`);
        }
      }
      return problems.length ? `${problems.length} problem(s):\n${problems.join('\n')}` : 'No errors found.';
    },
  };

  /** Cells whose formula refers to (sid,row,col). */
  const dependents = (sid: string, row: number, col: number): string[] => {
    const out: string[] = [];
    for (const fsid of wb.sheetIds()) {
      const o = wb.order(fsid);
      for (const [key, v] of wb.cells(fsid)) {
        if (typeof v !== 'object' || !('f' in v)) continue;
        const en = decodeRefs(v.f, wb.idContext(fsid));
        const hit = findRefs(en, 'en').some((r) => {
          const rsid = r.sheet ? wb.sheetIdByName(r.sheet) : fsid;
          return rsid === sid && row >= Math.min(r.r0.idx, r.r1.idx) && row <= Math.max(r.r0.idx, r.r1.idx) && col >= Math.min(r.c0.idx, r.c1.idx) && col <= Math.max(r.c0.idx, r.c1.idx);
        });
        if (hit) {
          const [rid, cid] = splitKey(key);
          out.push(`${fsid === sid ? '' : wb.sheetName(fsid) + '!'}${colName(o.colIdx.get(cid)!)}${o.rowIdx.get(rid)! + 1}`);
        }
      }
    }
    return out;
  };

  return {
    app: 'sheets',
    tools: SHEET_TOOLS,
    readView(options) {
      if (options?.range) {
        try {
          const { sid, r } = resolveRange(options.range);
          return readRange(sid, r);
        } catch (e) { return String((e as Error).message); }
      }
      return overview();
    },
    async execute(name, args, ctx?: { runId: string; toolCallId: string }) {
      const fn = tools[name];
      if (!fn) return { ok: false, result: `Unknown tool ${name}. Tools: ${Object.keys(tools).join(', ')}` };
      const a = (args ?? {}) as Record<string, unknown>;
      const origin = new AiOrigin(String(ctx?.toolCallId ?? a._toolCall ?? `call-${++callSeq}`), ctx?.runId);
      try {
        await engine.idle();
        let out: Out = '';
        // One Yjs transaction per tool call (nested transactions join it).
        wb.doc.transact(() => { out = fn(a, origin); }, origin);
        // Read back after the transaction, when IronCalc has recalculated.
        if (typeof out === 'function') await engine.idle();
        const result = typeof out === 'function' ? (out as () => string)() : out;
        return { ok: true, result } satisfies ToolResult;
      } catch (e) {
        return { ok: false, result: `Error: ${(e as Error).message}` };
      }
    },
  };
}

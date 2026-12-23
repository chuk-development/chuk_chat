/**
 * OfficeToolset for Sheets: the tools a model uses to read and change a
 * workbook. Formulas in and out are English (like Excel files), values
 * are shown as the user sees them (German formats).
 */
import { colIndex, colName, normRange, parseRange, rangeA1, type RangePos } from '../model/a1';
import { decodeRefs, findRefs, functionInfo, functionsUsed, lex, translate } from '../model/formula';
import { germanHelp } from '../engine/functions-de';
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
    description: 'Create a chart from a range: first row = series names, first column = categories (x values for scatter). combo: first series columns, others lines (or series_types). Optional axis titles, secondary axis series, stacked.',
    parameters: S({
      type: { type: 'string', enum: ['bar', 'column', 'line', 'area', 'pie', 'doughnut', 'scatter', 'combo'] }, range: str('A1 range'), title: str('title'),
      anchor: str('top-left cell for the chart, default right of the data'), x_title: str('x axis title'), y_title: str('y axis title'),
      series_types: { type: 'array', items: { type: 'string', enum: ['column', 'line', 'area'] }, description: 'combo: type per series' },
      secondary: { type: 'array', items: { type: 'number' }, description: 'series indexes (0-based) on a right axis' }, stacked: { type: 'boolean' },
    }, ['type', 'range']),
  },
  { name: 'sheet_explain_formula', description: 'Explain the formula in a cell: each function (German help), the value of every sub-expression, the cells it reads (with values), the cells that depend on it, and likely mistakes.', parameters: S({ cell: str('cell, e.g. "D14" or "Budget!D14"') }, ['cell']) },
  { name: 'sheet_check', description: 'Find problems: error values (#REF!, #DIV/0!, #NAME?, #VALUE!, #N/A, #SPILL!), circular references, cells that break their data validation.', parameters: S({ sheet: str('sheet name (optional, default all)') }) },
  {
    name: 'sheet_create_pivot',
    description: 'Create a pivot table from a source range with a header row. rows/columns: header names or column letters to group by; values: [{field, agg: sum|count|average|min|max}]; filters: [{field, hide: [values]}]. target: a cell ("Pivot!A1") or "new" (new sheet, default). Recalculates when the source changes.',
    parameters: S({
      source: str('A1 range with headers, e.g. "Daten!A1:D200"'), rows: { type: 'array', items: { type: 'string' } }, columns: { type: 'array', items: { type: 'string' } },
      values: { type: 'array', items: S({ field: str('header or column letter'), agg: { type: 'string', enum: ['sum', 'count', 'average', 'min', 'max'] } }) },
      filters: { type: 'array', items: S({ field: str('header or column letter'), hide: { type: 'array', items: { type: 'string' } } }) }, target: str('cell or "new"'),
    }, ['source', 'values']),
  },
  { name: 'sheet_add_comment', description: 'Add a comment to a cell (or reply to a thread with thread_id). @Name mentions a person.', parameters: S({ cell: str('cell, e.g. "B4" or "Budget!B4"'), text: str('comment text'), thread_id: str('reply to this thread instead') }, ['text']) },
  {
    name: 'sheet_conditional_format',
    description: 'Add a conditional format to a range. rule.kind: scale {min,mid?,max colors}, dataBar {color}, cellIs {op: gt|lt|ge|le|eq|ne|between|notBetween, a, b?, fill?, color?, bold?}, text {op: contains|notContains|begins|ends, value, fill?, color?}. Or clear: true removes the rules on the range.',
    parameters: S({ range: str('A1 range'), rule: { type: 'object' }, clear: { type: 'boolean' } }, ['range']),
  },
  {
    name: 'sheet_validate',
    description: 'Data validation on a range. kind: list {items[] or source "A1:A9", chips: bool}, number|whole|date|textLength {op: between|notBetween|eq|ne|gt|lt|ge|le, min, max (dates as "TT.MM.JJJJ")}, checkbox, custom {formula English, relative to the first cell}, none (remove). strict: reject wrong input (default true); message: own error text.',
    parameters: S({ range: str('A1 range'), kind: { type: 'string', enum: ['list', 'number', 'whole', 'date', 'textLength', 'checkbox', 'custom', 'none'] }, items: { type: 'array', items: { type: 'string' } }, source: str('list source range'), op: str('comparison'), min: {}, max: {}, formula: str('custom formula'), strict: { type: 'boolean' }, chips: { type: 'boolean' }, message: str('error text') }, ['range', 'kind']),
  },
  {
    name: 'sheet_fill_series',
    description: 'Fill a range with a series from its first cell (or start): linear (+step), growth (*step), date (unit day|weekday|month|year). Optional stop value.',
    parameters: S({ range: str('A1 range, e.g. "A2:A13"'), start: {}, step: num('step, default 1'), type: { type: 'string', enum: ['linear', 'growth', 'date'] }, unit: { type: 'string', enum: ['day', 'weekday', 'month', 'year'] }, stop: num('stop value'), direction: { type: 'string', enum: ['down', 'right'] } }, ['range']),
  },
  { name: 'sheet_render', description: 'Render a range as a PNG image (cells, colours, charts and images over it) to check the layout.', parameters: S({ range: str('A1 range, e.g. "A1:H20"') }, ['range']) },
];

/** Read-only tools (contract extension ToolDef.readOnly). */
for (const t of SHEET_TOOLS) if (['sheet_overview', 'sheet_read_range', 'sheet_explain_formula', 'sheet_check', 'sheet_render'].includes(t.name)) (t as ToolDef & { readOnly?: boolean }).readOnly = true;

export interface ToolsetHost {
  wb: Workbook;
  engine: CalcEngine;
  ops: SheetOps;
  activeSheet(): string;
  /** Author of AI comments (default "KI-Assistent"). */
  user?(): { id: string; name: string; color: string };
  /** German reason when the range is protected for this user, else null. */
  guard?(sid: string, r: RangePos): string | null;
  /** PNG data URL of a range (browser only). */
  render?(sid: string, r: RangePos): Promise<string | null>;
  /** Names for @mentions. */
  known?(): string[];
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

  const guard = (sid: string, r: RangePos) => {
    const why = host.guard?.(sid, r);
    if (why) throw new Error(why);
  };
  /** Column by header name or letter inside a source range. */
  const fieldCol = (sid: string, src: RangePos, f: string): number => {
    const want = f.trim().toLowerCase();
    for (let c = src.c0; c <= src.c1; c++) if (engine.formatted(sid, src.r0, c).trim().toLowerCase() === want) return c;
    if (/^[A-Za-z]{1,3}$/.test(f)) { const c = colIndex(f); if (c >= src.c0 && c <= src.c1) return c; }
    throw new Error(`Unknown field "${f}". Headers: ${Array.from({ length: src.c1 - src.c0 + 1 }, (_, i) => engine.formatted(sid, src.r0, src.c0 + i)).join(', ')}`);
  };
  const dateOrNum = (v: unknown): number | undefined => {
    if (v === undefined || v === null || v === '') return undefined;
    if (typeof v === 'number') return v;
    const p = engine.parseInput(String(v), 'de');
    return typeof p.value === 'number' ? p.value : Number(v);
  };

  const cellText = (sid: string, row: number, col: number): string => {
    const v = wb.getCell(sid, row, col);
    if (v === undefined) {
      // Spill results and pivot output are shown but not stored.
      if (!engine.virtualAt(sid, row, col)) return '';
      const sp = engine.spillAt(sid, row, col);
      return engine.formatted(sid, row, col) + (sp ? ` {spill of ${colName(sp.col)}${sp.row + 1}}` : '');
    }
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
      guard(sid, { r0: p.r0, c0: p.c0, r1: p.r0 + values.length - 1, c1: p.c0 + Math.max(1, ...values.map((l) => l.length)) - 1 });
      ops.setCells(sid, p.r0, p.c0, values, origin, 'en');
      const w = Math.max(1, ...values.map((l) => l.length));
      return changed(sid, { r0: p.r0, c0: p.c0, r1: p.r0 + values.length - 1, c1: p.c0 + w - 1 });
    },
    sheet_format: (a, origin) => {
      const { sid, r } = resolveRange(String(a.range));
      guard(sid, r);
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
      guard(sid, r);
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
      if (!['bar', 'column', 'line', 'area', 'pie', 'doughnut', 'scatter', 'combo'].includes(type)) throw new Error('type must be bar, column, line, area, pie, doughnut, scatter or combo');
      let at = { row: r.r0, col: r.c1 + 2 };
      if (a.anchor) {
        const p = parseRange(String(a.anchor));
        if (p) at = { row: p.r0, col: p.c0 };
      }
      const id = ops.addChart(sid, { type, title: a.title as string | undefined, range: r, at, w: 480, h: 288 }, origin);
      const extra = JSON.parse(JSON.stringify({
        axisTitles: a.x_title || a.y_title ? { x: a.x_title, y: a.y_title } : undefined,
        seriesTypes: a.series_types, secondary: a.secondary, stacked: a.stacked,
      }));
      if (Object.keys(extra).length) ops.updateChart(sid, id, extra, origin);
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
        if (fns.length) out.push('Functions:');
        for (const f of fns) {
          const info = functionInfo(f, 'en');
          const de = germanHelp(f);
          if (!info) { out.push(`- ${f}: unknown function (#NAME?)`); continue; }
          out.push(`- ${f}(${info.args.map((x) => x[0]).join(', ')}): ${info.desc}${de ? ` German help: ${info.de}(${de.args.join('; ')}) – ${de.desc}` : ` (German name ${info.de})`}`);
        }
        const steps = subExpressions(en);
        if (steps.length) {
          out.push('Step by step (each function call with its value):');
          for (const st of steps.slice(0, 12)) {
            const res = engine.evaluateFormula(sid, '=' + st);
            out.push(`- ${st} = ${res.shown}  (German: ${translate('=' + st, 'en', 'de').slice(1)})`);
          }
        }
        const hints = formulaHints(en, sid);
        if (hints.length) { out.push('Possible problems:'); for (const h of hints) out.push(`- ${h}`); }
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
          const kind = raw === '#CIRC!' ? 'circular reference' : raw === '#SPILL!' ? '#SPILL! (cells in the way of an array result)' : String(raw);
          problems.push(`- ${wb.sheetName(sid)}!${colName(col)}${row + 1}: ${kind} (${shown})${f}`);
        }
        if (wb.validation(sid).size) {
          for (const key of wb.cells(sid).keys()) {
            const [rid, cid] = splitKey(key);
            const row = o.rowIdx.get(rid), col = o.colIdx.get(cid);
            if (row === undefined || col === undefined || !ops.validationAt(sid, row, col)) continue;
            if (ops.isInvalid(sid, row, col)) problems.push(`- ${wb.sheetName(sid)}!${colName(col)}${row + 1}: breaks its data validation (${engine.formatted(sid, row, col)})`);
          }
        }
      }
      return problems.length ? `${problems.length} problem(s):\n${problems.join('\n')}` : 'No errors found.';
    },
    sheet_create_pivot: (a, origin) => {
      const p = parseRange(String(a.source));
      if (!p) throw new Error(`Invalid source "${a.source}"`);
      const ssid = resolveSheet(p.sheet);
      const src = ops.clipToUsed(ssid, normRange(p));
      const cols = (x: unknown) => ((x as string[] | undefined) ?? []).map((f) => fieldCol(ssid, src, String(f)));
      const values = ((a.values as { field: string; agg?: string }[] | undefined) ?? []).map((v) => ({ col: fieldCol(ssid, src, String(v.field)), agg: (v.agg ?? 'sum') as 'sum' }));
      if (!values.length) throw new Error('values needs at least one field');
      let tsid: string, at = { row: 0, col: 0 };
      if (a.target && a.target !== 'new') {
        const t = parseRange(String(a.target));
        if (!t) throw new Error(`Invalid target "${a.target}"`);
        tsid = resolveSheet(t.sheet);
        at = { row: t.r0, col: t.c0 };
      } else tsid = ops.addSheet(wb.uniqueSheetName('Pivot'), origin);
      ops.addPivot(tsid, { sourceSid: ssid, range: src, at, rows: cols(a.rows), cols: cols(a.columns), values, filters: ((a.filters as { field: string; hide?: string[] }[] | undefined) ?? []).map((f) => ({ col: fieldCol(ssid, src, f.field), hidden: (f.hide ?? []).map(String) })) }, origin);
      return () => {
        const area = (engine.pivotAreas.get(tsid) ?? []).slice(-1)[0];
        if (!area) return 'Pivot table created.';
        if (area.blocked) return `Pivot table created at ${wb.sheetName(tsid)}!${colName(at.col)}${at.row + 1}, but cells are in the way (#SPILL!). Clear them or choose another target.`;
        return `Pivot table at ${wb.sheetName(tsid)}!${rangeA1({ r0: area.r0, c0: area.c0, r1: area.r1, c1: area.c1 })}:\n` + readRange(tsid, { r0: area.r0, c0: area.c0, r1: area.r1, c1: area.c1 }, 400);
      };
    },
    sheet_add_comment: (a, origin) => {
      const user = host.user?.() ?? { id: 'ai', name: 'KI-Assistent', color: '#7c3aed' };
      if (a.thread_id) {
        ops.replyComment(String(a.thread_id), user, String(a.text ?? ''), origin, host.known?.());
        return `Replied to thread ${a.thread_id}.`;
      }
      const p = parseRange(String(a.cell ?? ''));
      if (!p) throw new Error('cell is required for a new comment');
      const sid = resolveSheet(p.sheet);
      const id = ops.addComment(sid, p.r0, p.c0, user, String(a.text ?? ''), origin, { known: host.known?.() });
      return `Comment ${id} added to ${wb.sheetName(sid)}!${colName(p.c0)}${p.r0 + 1}.`;
    },
    sheet_conditional_format: (a, origin) => {
      const { sid, r } = resolveRange(String(a.range));
      guard(sid, r);
      if (a.clear) { ops.removeConditionalFormats(sid, r, origin); return `Removed conditional formats on ${wb.sheetName(sid)}!${rangeA1(r)}.`; }
      const rule = (a.rule ?? {}) as Record<string, unknown>;
      const style = { ...(rule.fill ? { fill: String(rule.fill) } : {}), ...(rule.color || rule.bold ? { font: { ...(rule.color ? { color: String(rule.color) } : {}), ...(rule.bold ? { b: true } : {}) } } : {}) };
      const kind = String(rule.kind ?? 'scale');
      let r2: Record<string, unknown>;
      if (kind === 'scale') r2 = { kind, min: rule.min ?? '#F8696B', ...(rule.mid !== undefined || rule.min === undefined ? { mid: rule.mid ?? '#FFEB84' } : {}), max: rule.max ?? '#63BE7B' };
      else if (kind === 'dataBar') r2 = { kind, color: rule.color ?? '#638EC6' };
      else if (kind === 'cellIs') r2 = { kind, op: rule.op ?? 'gt', a: Number(rule.a ?? 0), ...(rule.b !== undefined ? { b: Number(rule.b) } : {}), style: Object.keys(style).length ? style : { fill: '#FFC7CE', font: { color: '#9C0006' } } };
      else if (kind === 'text') r2 = { kind, op: rule.op ?? 'contains', value: String(rule.value ?? ''), style: Object.keys(style).length ? style : { fill: '#FFEB9C', font: { color: '#9C5700' } } };
      else throw new Error('rule.kind must be scale, dataBar, cellIs or text');
      ops.addConditionalFormat(sid, r, r2 as never, origin);
      return `Conditional format (${kind}) on ${wb.sheetName(sid)}!${rangeA1(r)}.`;
    },
    sheet_validate: (a, origin) => {
      const p = parseRange(String(a.range));
      if (!p) throw new Error(`Invalid range "${a.range}"`);
      const sid = resolveSheet(p.sheet);
      const r = normRange(p);
      guard(sid, r);
      const kind = String(a.kind);
      if (kind === 'none') { ops.removeValidation(sid, r, origin); return `Removed validation on ${wb.sheetName(sid)}!${rangeA1(r)}.`; }
      if (kind === 'checkbox') { ops.insertCheckboxes(sid, r, origin); return `Checkboxes in ${wb.sheetName(sid)}!${rangeA1(r)}.`; }
      let source: { sheet: string; range: ReturnType<Workbook['toIdRange']> } | undefined;
      if (kind === 'list' && a.source) {
        const q = parseRange(String(a.source));
        if (!q) throw new Error(`Invalid source "${a.source}"`);
        const qs = resolveSheet(q.sheet);
        source = { sheet: qs, range: wb.toIdRange(qs, normRange(q)) };
      }
      const rule = JSON.parse(JSON.stringify({
        kind, items: a.items, source, op: a.op, min: dateOrNum(a.min), max: dateOrNum(a.max), formula: a.formula ? String(a.formula) : undefined,
        strict: a.strict !== false, display: kind === 'list' ? (a.chips ? 'chip' : 'arrow') : undefined, errorText: a.message,
      }));
      if (kind === 'list' && !rule.items && !rule.source) throw new Error('list needs items or source');
      ops.addValidation(sid, r, rule, origin);
      return `Validation (${kind}) on ${wb.sheetName(sid)}!${rangeA1(r)}.`;
    },
    sheet_fill_series: (a, origin) => {
      const p = parseRange(String(a.range));
      if (!p) throw new Error(`Invalid range "${a.range}"`);
      const sid = resolveSheet(p.sheet);
      const r = normRange(p);
      guard(sid, r);
      const n = ops.fillSeries(sid, r, { direction: a.direction as 'down' | undefined, type: a.type as 'linear' | undefined, step: a.step === undefined ? undefined : Number(a.step), stop: a.stop === undefined ? undefined : Number(a.stop), unit: a.unit as 'day' | undefined, start: dateOrNum(a.start) }, origin);
      return changed(sid, r).call(null).replace('Done.', `Filled ${n} cell(s).`);
    },
    sheet_render: () => 'render',
  };

  /** Function calls of a formula, innermost first (text of each call). */
  const subExpressions = (en: string): string[] => {
    const body = en.replace(/^=/, '');
    const toks = lex(body, 'en');
    const calls: { start: number; end: number; depth: number }[] = [];
    const stack: { start: number; depth: number }[] = [];
    let depth = 0;
    for (let i = 0; i < toks.length; i++) {
      const t = toks[i];
      if (t.kind === 'func' && toks[i + 1]?.kind === 'lparen') { stack.push({ start: t.start, depth }); }
      if (t.kind === 'lparen') depth++;
      if (t.kind === 'rparen') {
        depth--;
        const top = stack[stack.length - 1];
        if (top && top.depth === depth) { stack.pop(); calls.push({ start: top.start, end: t.end, depth }); }
      }
    }
    // Arguments that are expressions themselves (C2/F1, A1*2) are steps too.
    const args: string[] = [];
    for (const c of calls) {
      const text = body.slice(c.start, c.end);
      const open = text.indexOf('(');
      let depth2 = 0, from = open + 1, q = false;
      for (let i = open + 1; i < text.length; i++) {
        const ch = text[i];
        if (ch === '"') q = !q;
        if (q) continue;
        if (ch === '(') depth2++;
        else if (ch === ')') { if (depth2 === 0) { args.push(text.slice(from, i).trim()); break; } depth2--; }
        else if (ch === ',' && depth2 === 0) { args.push(text.slice(from, i).trim()); from = i + 1; }
      }
    }
    const isAtom = (x: string) => !x || /^("[^"]*"|-?[\d.]+|TRUE|FALSE|\$?[A-Z]{1,3}\$?\d+(:\$?[A-Z]{1,3}\$?\d+)?|'?[^'!]+'?!\$?[A-Z]{1,3}\$?\d+(:\$?[A-Z]{1,3}\$?\d+)?)$/i.test(x) || /^[A-Z][\w.]*\(.*\)$/i.test(x);
    const out = [...args.filter((x) => !isAtom(x)), ...calls.sort((x, y) => y.depth - x.depth || x.start - y.start).map((c) => body.slice(c.start, c.end))];
    return [...new Set(out)];
  };

  /** Common mistakes (English, for the model). */
  const formulaHints = (en: string, sid: string): string[] => {
    const out: string[] = [];
    const up = en.toUpperCase();
    if (/VLOOKUP\([^)]*\)/.test(up) && !/VLOOKUP\([^,]*,[^,]*,[^,]*,\s*(FALSE|0)\s*\)/.test(up)) out.push('VLOOKUP without FALSE as 4th argument does an approximate match; the first column must then be sorted. Use FALSE (or XLOOKUP) for exact matches.');
    if (/\/\s*[A-Z]+\d+/.test(up)) {
      for (const r of findRefs(en, 'en')) {
        const before = en.slice(0, r.start).trimEnd();
        if (!before.endsWith('/') || r.kind !== 'cell') continue;
        const rsid = r.sheet ? wb.sheetIdByName(r.sheet) : sid;
        if (rsid && (engine.raw(rsid, r.r0.idx, r.c0.idx) === 0 || engine.raw(rsid, r.r0.idx, r.c0.idx) === null)) out.push(`Division by ${en.slice(r.start, r.end)}, which is empty or 0 (#DIV/0!). Wrap with IFERROR or check the divisor.`);
      }
    }
    const refs = findRefs(en, 'en').filter((r) => r.kind === 'range');
    const sizes = refs.map((r) => (r.r1.idx - r.r0.idx + 1) + 'x' + (r.c1.idx - r.c0.idx + 1));
    if (/SUMIFS?\(|COUNTIFS\(|AVERAGEIFS?\(|SUMPRODUCT\(/.test(up) && new Set(sizes).size > 1) out.push(`Ranges of different size (${sizes.join(', ')}) in a criteria or product function give wrong results or #VALUE!.`);
    for (const r of findRefs(en, 'en')) {
      const rsid = r.sheet ? wb.sheetIdByName(r.sheet) : sid;
      if (!rsid || r.kind !== 'cell') continue;
      const raw = engine.raw(rsid, r.r0.idx, r.c0.idx);
      if (typeof raw === 'string' && /^-?[\d.,]+$/.test(raw.trim())) out.push(`${en.slice(r.start, r.end)} holds the text "${raw}", not a number; calculations may skip it.`);
    }
    if (up.includes('#REF!')) out.push('The formula contains #REF!: a referenced row, column or sheet was deleted.');
    return out;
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
        if (name === 'sheet_render') {
          const { sid, r } = resolveRange(String(a.range ?? ''));
          const image = (await host.render?.(sid, r)) ?? undefined;
          const text = readRange(sid, r, 300);
          return { ok: true, result: image ? `Rendered ${wb.sheetName(sid)}!${rangeA1(r)} (image attached).\n${text}` : `No image (no canvas here). Cells:\n${text}`, ...(image ? { image } : {}) } satisfies ToolResult;
        }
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

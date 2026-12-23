/**
 * xlsx import and export with ExcelJS (MIT) plus our own chart part
 * (charts-xml.ts). Loaded on demand: ExcelJS is large.
 */
import type ExcelJSType from 'exceljs';
import type JSZipType from 'jszip';
import { colIndex, parseRange, type RangePos } from '../model/a1';
import { fromFileFormula, toFileFormula } from '../model/formula';
import type { BorderSide, BorderStyle, CellStyle, CompareOp } from '../model/types';
import { addChartsToXlsx, readChartsFromXlsx, readImagesFromXlsx, type FileChart, type FileImage } from './charts-xml';
import { dateToSerial, emptySheet, type DataCf, type DataValue, type SheetData, type WorkbookData } from './data';
import { guardWorkbookData } from './guard';
import { DEFAULT_LIMITS, Deadline, ImportLimitError, LIMIT_MESSAGES, type ImportLimits } from '../security/limits';
import { checkOfficeZip } from '../security/zip';
import { safeLinkUrl } from '../security/url';

type ExcelJS = typeof ExcelJSType;

let libs: Promise<{ ExcelJS: ExcelJS; JSZip: typeof JSZipType }> | null = null;
export function loadLibs() {
  libs ??= (async () => {
    // A Web Worker has no window either, but needs the browser build.
    const isNode = typeof window === 'undefined' && typeof (globalThis as { WorkerGlobalScope?: unknown }).WorkerGlobalScope === 'undefined';
    const ex = isNode ? await import('exceljs') : await import('exceljs/dist/exceljs.min.js' as string);
    const jz = await import('jszip');
    const ExcelJS = ((ex as { default?: ExcelJS }).default ?? ex) as ExcelJS;
    const JSZip = ((jz as { default?: typeof JSZipType }).default ?? jz) as typeof JSZipType;
    return { ExcelJS, JSZip };
  })();
  return libs;
}

// Office 2013+ default theme colors (theme index order as in files).
const THEME = ['FFFFFF', '000000', 'E7E6E6', '44546A', '4472C4', 'ED7D31', 'A5A5A5', 'FFC000', '5B9BD5', '70AD47'];

function tint(hex: string, t: number): string {
  const n = parseInt(hex, 16);
  let r = (n >> 16) & 255, g = (n >> 8) & 255, b = n & 255;
  const f = (c: number) => (t < 0 ? c * (1 + t) : c + (255 - c) * t);
  r = Math.round(f(r)); g = Math.round(f(g)); b = Math.round(f(b));
  return ((1 << 24) + (r << 16) + (g << 8) + b).toString(16).slice(1).toUpperCase();
}

function colorFrom(c?: Partial<ExcelJSType.Color> & { indexed?: number }): string | undefined {
  if (!c) return undefined;
  if (c.argb) return '#' + c.argb.slice(-6).toUpperCase();
  if (c.theme !== undefined) {
    const base = THEME[c.theme] ?? '000000';
    return '#' + ((c as { tint?: number }).tint ? tint(base, (c as { tint?: number }).tint!) : base);
  }
  if (c.indexed === 64) return undefined;
  return undefined;
}

const argb = (hex?: string) => (hex ? 'FF' + hex.replace('#', '').toUpperCase() : undefined);

const BORDER_IN: Record<string, BorderStyle> = {
  thin: 'thin', hair: 'thin', medium: 'medium', thick: 'thick', double: 'double', dotted: 'dotted', dashed: 'dashed',
  mediumDashed: 'dashed', dashDot: 'dashed', mediumDashDot: 'dashed', dashDotDot: 'dotted', mediumDashDotDot: 'dotted', slantDashDot: 'dashed',
};

function styleFromExcel(cell: ExcelJSType.Cell): CellStyle | undefined {
  const s: CellStyle = {};
  if (cell.numFmt && cell.numFmt !== 'General') s.numFmt = cell.numFmt;
  const f = cell.font;
  if (f) {
    const font: NonNullable<CellStyle['font']> = {};
    if (f.bold) font.b = true;
    if (f.italic) font.i = true;
    if (f.underline) font.u = true;
    if (f.strike) font.s = true;
    if (f.size && f.size !== 11) font.sz = f.size;
    const col = colorFrom(f.color as ExcelJSType.Color);
    if (col && col !== '#000000') font.color = col;
    if (f.name && !/^(Calibri|Arial|Liberation Sans|Geist|Aptos Narrow|Aptos)$/i.test(f.name)) font.name = f.name;
    if (Object.keys(font).length) s.font = font;
  }
  const fill = cell.fill as ExcelJSType.FillPattern | undefined;
  if (fill?.type === 'pattern' && fill.pattern && fill.pattern !== 'none') {
    const col = colorFrom(fill.fgColor as ExcelJSType.Color);
    if (col) s.fill = col;
  }
  const a = cell.alignment;
  if (a) {
    const al: NonNullable<CellStyle['align']> = {};
    if (a.horizontal === 'left' || a.horizontal === 'center' || a.horizontal === 'right') al.h = a.horizontal;
    if (a.horizontal === 'centerContinuous') al.h = 'center';
    if (a.vertical === 'top') al.v = 'top';
    else if (a.vertical === 'middle') al.v = 'middle';
    if (a.wrapText) al.wrap = true;
    if (a.indent) al.indent = a.indent;
    if (Object.keys(al).length) s.align = al;
  }
  const b = cell.border;
  if (b) {
    const side = (x?: Partial<ExcelJSType.Border>): BorderSide | undefined => (x?.style ? { style: BORDER_IN[x.style] ?? 'thin', color: colorFrom(x.color as ExcelJSType.Color) ?? '#000000' } : undefined);
    const bd = { t: side(b.top), r: side(b.right), b: side(b.bottom), l: side(b.left) };
    if (bd.t || bd.r || bd.b || bd.l) s.border = Object.fromEntries(Object.entries(bd).filter(([, v]) => v));
  }
  const prot = cell.protection as { locked?: boolean; hidden?: boolean } | undefined;
  if (prot && (prot.locked === false || prot.hidden)) s.protection = { ...(prot.locked === false ? { locked: false } : {}), ...(prot.hidden ? { hidden: true } : {}) };
  if (a?.textRotation && typeof a.textRotation === 'number' && a.textRotation <= 90) s.rotate = a.textRotation;
  return Object.keys(s).length ? s : undefined;
}

/** Our export writes comment threads as notes with this shape; import turns them back into threads. */
const THREAD_RE = /^Kommentar von ([^:\n]+):\n([\s\S]*?)(?:\n\nAntwort von [\s\S]*)?(?:\n\n\[erledigt\])?$/;

export function threadToNote(c: { author: string; text: string; resolved?: boolean; replies: { author: string; text: string }[] }): string {
  return [`Kommentar von ${c.author}:\n${c.text}`, ...c.replies.map((r) => `Antwort von ${r.author}:\n${r.text}`), ...(c.resolved ? ['[erledigt]'] : [])].join('\n\n');
}

export function noteToThread(text: string): { author: string; text: string; resolved: boolean; replies: { author: string; text: string }[] } | null {
  if (!THREAD_RE.test(text)) return null;
  const resolved = /\n\n\[erledigt\]$/.test(text);
  const parts = text.replace(/\n\n\[erledigt\]$/, '').split(/\n\n(?=(?:Kommentar|Antwort) von [^:\n]+:\n)/);
  const parsed = parts.map((p) => { const m = /^(?:Kommentar|Antwort) von ([^:\n]+):\n([\s\S]*)$/.exec(p); return m ? { author: m[1], text: m[2] } : null; });
  if (!parsed[0] || parsed.some((x) => !x)) return null;
  return { ...parsed[0]!, resolved, replies: parsed.slice(1) as { author: string; text: string }[] };
}

function rangeOf(ref: string): RangePos | null {
  const p = parseRange(ref.replace(/\$/g, ''));
  return p ? { r0: p.r0, c0: p.c0, r1: p.r1, c1: p.c1 } : null;
}

const CELLIS_OPS: Record<string, 'gt' | 'lt' | 'ge' | 'le' | 'eq' | 'ne' | 'between' | 'notBetween'> = {
  greaterThan: 'gt', lessThan: 'lt', greaterThanOrEqual: 'ge', lessThanOrEqual: 'le', equal: 'eq', notEqual: 'ne', between: 'between', notBetween: 'notBetween',
};

function dxfStyle(st?: Partial<ExcelJSType.Style>): CellStyle {
  const s: CellStyle = {};
  if (st?.font) {
    const c = colorFrom(st.font.color as ExcelJSType.Color);
    s.font = { ...(st.font.bold ? { b: true } : {}), ...(c ? { color: c } : {}) };
  }
  const fill = st?.fill as ExcelJSType.FillPattern | undefined;
  if (fill) {
    const c = colorFrom((fill.bgColor ?? fill.fgColor) as ExcelJSType.Color);
    if (c) s.fill = c;
  }
  return s;
}

export interface XlsxImportOptions { limits?: ImportLimits; deadline?: Deadline }

export async function importXlsx(buf: ArrayBuffer, opts: XlsxImportOptions = {}): Promise<WorkbookData> {
  const { ExcelJS, JSZip } = await loadLibs();
  const L = opts.limits ?? DEFAULT_LIMITS;
  const deadline = opts.deadline ?? new Deadline(L.timeBudgetMs);
  // Zip bomb, DTD and nesting checks, and a cell count, before ExcelJS sees the file (SEC-16).
  const chk = await checkOfficeZip(buf, JSZip, L, { deadline, countElements: { entry: /^xl\/worksheets\/[^/]+\.xml$/, name: 'c' } });
  const sheetParts = chk.entries.filter((e) => /^xl\/worksheets\/[^/]+\.xml$/.test(e.name)).length;
  if (sheetParts > L.sheetsMax) throw new ImportLimitError('sheets', LIMIT_MESSAGES.sheets(sheetParts, L.sheetsMax));
  const cellCount = [...chk.counts.values()].reduce((a, b) => a + b, 0);
  if (cellCount > L.cellsMax) throw new ImportLimitError('cells', LIMIT_MESSAGES.cells(cellCount, L.cellsMax));
  const book = new ExcelJS.Workbook();
  // ExcelJS fails on some drawing parts (openpyxl writes absolute paths);
  // charts are read separately, so drop drawings before ExcelJS sees them.
  await book.xlsx.load(await stripDrawings(buf, JSZip));
  const sheets: SheetData[] = [];
  book.eachSheet((ws) => {
    const s = emptySheet(ws.name);
    const tab = (ws.properties as { tabColor?: ExcelJSType.Color }).tabColor;
    if (tab) s.color = colorFrom(tab);
    const view = ws.views?.[0] as { state?: string; xSplit?: number; ySplit?: number } | undefined;
    if (view?.state === 'frozen') { s.frozenRows = view.ySplit || undefined; s.frozenCols = view.xSplit || undefined; }
    (ws.columns ?? []).forEach((col, i) => {
      if (!col) return;
      if (col.width) s.colWidths.set(i, Math.round(col.width * 7 + 5));
      if (col.hidden) s.hiddenCols.push(i);
    });
    s.notes = []; s.links = []; s.comments = []; s.arrays = [];
    const arrayAreas: RangePos[] = [];
    ws.eachRow({ includeEmpty: true }, (row, rn) => {
      deadline.check();
      if (rn > L.rowsMax) return;
      if (row.height) s.rowHeights.set(rn - 1, Math.round(row.height * 4 / 3));
      if (row.hidden) s.hiddenRows.push(rn - 1);
      row.eachCell({ includeEmpty: true }, (cell, cn) => {
        deadline.check();
        if (cn > L.colsMax) return;
        let v: DataValue | undefined;
        const val = cell.value as unknown;
        const t = cell.type;
        // Notes (and our own comment threads written as notes).
        const note = (cell as unknown as { note?: string | { texts?: { text: string }[] } }).note;
        const noteText = typeof note === 'string' ? note : note?.texts?.map((x) => x.text).join('') ?? '';
        if (noteText.trim()) {
          const th = noteToThread(noteText.replace(/\r\n/g, '\n'));
          if (th) s.comments!.push({ row: rn - 1, col: cn - 1, ...th });
          else s.notes!.push({ row: rn - 1, col: cn - 1, text: noteText });
        }
        if (val && typeof val === 'object' && 'hyperlink' in (val as object)) {
          const url = safeLinkUrl(String((val as { hyperlink: string }).hyperlink));
          if (url) s.links!.push({ row: rn - 1, col: cn - 1, url });
        }
        const model = (cell as unknown as { model?: { shareType?: string; ref?: string } }).model;
        if (model?.shareType === 'array' && model.ref) {
          const area = rangeOf(model.ref);
          if (area && (area.r1 > area.r0 || area.c1 > area.c0)) arrayAreas.push(area);
        }
        // Cells inside an array area (not its anchor) are results: the spill recreates them.
        if (arrayAreas.some((a) => rn - 1 >= a.r0 && rn - 1 <= a.r1 && cn - 1 >= a.c0 && cn - 1 <= a.c1 && !(rn - 1 === a.r0 && cn - 1 === a.c0))) {
          const style = styleFromExcel(cell);
          if (style) s.cells.push({ row: rn - 1, col: cn - 1, style });
          return;
        }
        if (t === ExcelJS.ValueType.Merge) v = undefined;
        else if (t === ExcelJS.ValueType.Formula) {
          const f = cell.formula;
          const res = (cell.result as unknown);
          const result = res instanceof Date ? dateToSerial(res) : typeof res === 'object' && res && 'error' in (res as object) ? (res as { error: string }).error : (res as number | string | boolean | undefined) ?? null;
          if (f) v = { f: fromFileFormula(f), result };
          else if (result !== null) v = result as DataValue;
        } else if (val instanceof Date) v = dateToSerial(val);
        else if (typeof val === 'number' || typeof val === 'boolean') v = val;
        else if (typeof val === 'string') v = val;
        else if (val && typeof val === 'object') {
          if ('richText' in val) v = (val as { richText: { text: string }[] }).richText.map((x) => x.text).join('');
          else if ('error' in val) v = { e: (val as { error: string }).error };
          else if ('text' in val) v = String((val as { text: unknown }).text);
        }
        const style = styleFromExcel(cell);
        if (v === undefined && !style) return;
        s.cells.push({ row: rn - 1, col: cn - 1, v, style });
      });
    });
    const merges = ((ws.model as unknown as { merges?: string[] }).merges) ?? [];
    for (const m of merges) { const r = rangeOf(m); if (r) s.merges.push(r); }
    // Data validation
    const dvs = (ws as unknown as { dataValidations?: { model: Record<string, { type: string; formulae?: unknown[]; allowBlank?: boolean; showErrorMessage?: boolean; operator?: string }> } }).dataValidations?.model ?? {};
    for (const [addr, dv] of Object.entries(dvs)) {
      const ranges = addr.split(/\s+/).map(rangeOf).filter(Boolean) as RangePos[];
      for (const range of ranges) {
        if (dv.type === 'list') {
          const f = String(dv.formulae?.[0] ?? '');
          if (f.startsWith('"')) s.validations.push({ range, kind: 'list', items: f.slice(1, -1).split(',').map((x) => x.trim()), strict: dv.showErrorMessage !== false });
          else s.validations.push({ range, kind: 'list', sourceRef: f.replace(/^=/, ''), strict: dv.showErrorMessage !== false });
        } else if (dv.type === 'decimal' || dv.type === 'whole' || dv.type === 'date' || dv.type === 'textLength') {
          const f = (dv.formulae ?? []).map((x) => (x instanceof Date ? dateToSerial(x) : Number(x)));
          const op = (({ between: 'between', notBetween: 'notBetween', equal: 'eq', notEqual: 'ne', greaterThan: 'gt', lessThan: 'lt', greaterThanOrEqual: 'ge', lessThanOrEqual: 'le' }) as Record<string, CompareOp>)[dv.operator ?? 'between'] ?? 'between';
          const kind = dv.type === 'decimal' ? 'number' : (dv.type as 'whole');
          const errorText = (dv as { error?: string }).error;
          s.validations.push({ range, kind, op, min: f[0], max: op === 'between' || op === 'notBetween' ? f[1] : undefined, strict: dv.showErrorMessage !== false && (dv as { errorStyle?: string }).errorStyle !== 'warning', ...(errorText ? { errorText } : {}) });
        } else if (dv.type === 'custom') {
          const f = String(dv.formulae?.[0] ?? '');
          if (f) s.validations.push({ range, kind: 'custom', formula: fromFileFormula(f.replace(/^=/, '')), strict: dv.showErrorMessage !== false });
        }
      }
    }
    // Conditional formatting
    const cfs = (ws as unknown as { conditionalFormattings?: { ref: string; rules: Record<string, unknown>[] }[] }).conditionalFormattings ?? [];
    for (const cf of cfs) {
      for (const ref of cf.ref.split(/\s+/)) {
        const range = rangeOf(ref);
        if (!range) continue;
        for (const rule of cf.rules) {
          const conv = cfFromExcel(rule, range);
          if (conv) s.cf.push(conv);
        }
      }
    }
    const af = (ws as unknown as { autoFilter?: string | { from: string; to: string } }).autoFilter;
    if (af) s.filter = rangeOf(typeof af === 'string' ? af : `${af.from}:${af.to}`) ?? undefined;
    if ((ws as unknown as { sheetProtection?: { sheet?: boolean } | null }).sheetProtection?.sheet) s.protectedSheet = true;
    if ((ws as unknown as { state?: string }).state === 'hidden') s.hidden = true;
    sheets.push(s);
  });
  const names: { name: string; ref: string }[] = [];
  const dn = (book.definedNames as unknown as { model: { name: string; ranges: string[] }[] }).model ?? [];
  for (const n of dn) if (n.ranges?.length === 1 && !n.name.startsWith('_xlnm')) names.push({ name: n.name, ref: n.ranges[0] });
  // Pictures (as data URLs; the editor moves them into the encrypted blob store)
  for (const im of await readImagesFromXlsx(buf, JSZip)) {
    const s = sheets.find((x) => x.name === im.sheet);
    if (!s) continue;
    let bin = '';
    for (let i = 0; i < im.bytes.length; i += 0x8000) bin += String.fromCharCode(...im.bytes.subarray(i, i + 0x8000));
    const mime = im.ext === 'jpeg' ? 'image/jpeg' : 'image/' + im.ext;
    (s.images ??= []).push({ at: im.from, w: im.w, h: im.h, src: `data:${mime};base64,${btoa(bin)}`, mime, alt: im.alt });
  }
  // Charts
  const charts: FileChart[] = await readChartsFromXlsx(buf, JSZip);
  for (const c of charts) {
    const s = sheets.find((x) => x.name === c.sheet);
    if (!s) continue;
    const w = colSpan(s, c.from.col, c.to.col);
    const h = rowSpan(s, c.from.row, c.to.row);
    s.charts.push({ type: c.type, title: c.title, range: c.range, series: c.series, dataSheet: c.dataSheet && c.dataSheet !== c.sheet ? c.dataSheet : undefined, at: c.from, w: Math.max(200, w), h: Math.max(140, h) });
  }
  return guardWorkbookData({ sheets, names }, { limits: L, deadline });
}

async function stripDrawings(buf: ArrayBuffer, JSZip: typeof JSZipType): Promise<ArrayBuffer> {
  const zip = await JSZip.loadAsync(buf);
  let changed = false;
  for (const path of Object.keys(zip.files)) {
    // Keep the VML parts of notes (xl/drawings/vmlDrawing*.vml): ExcelJS needs them.
    if (/^xl\/charts\//.test(path) || /^xl\/drawings\/(_rels\/)?drawing\d+\.xml(\.rels)?$/.test(path)) { zip.remove(path); changed = true; continue; }
    if (/^xl\/worksheets\/_rels\/.*\.rels$/.test(path)) {
      const x = await zip.file(path)!.async('string');
      const y = x.replace(/<Relationship\b[^>]*\/drawing"[^>]*\/>/g, '');
      if (x !== y) { zip.file(path, y); changed = true; }
    } else if (/^xl\/worksheets\/[^/]+\.xml$/.test(path)) {
      const x = await zip.file(path)!.async('string');
      const y = x.replace(/<drawing\b[^>]*\/>/g, '');
      if (x !== y) { zip.file(path, y); changed = true; }
    }
  }
  if (!changed) return buf;
  const out = await zip.generateAsync({ type: 'uint8array' });
  return out.buffer.slice(out.byteOffset, out.byteOffset + out.byteLength) as ArrayBuffer;
}

function colSpan(s: SheetData, c0: number, c1: number): number {
  let w = 0;
  for (let c = c0; c < c1; c++) w += s.colWidths.get(c) ?? 100;
  return w || 480;
}
function rowSpan(s: SheetData, r0: number, r1: number): number {
  let h = 0;
  for (let r = r0; r < r1; r++) h += s.rowHeights.get(r) ?? 24;
  return h || 288;
}

function cfFromExcel(rule: Record<string, unknown>, range: RangePos): DataCf | null {
  const type = rule.type as string;
  if (type === 'colorScale') {
    const colors = (rule.color as ExcelJSType.Color[] | undefined)?.map((c) => colorFrom(c) ?? '#FFFFFF') ?? [];
    if (colors.length === 2) return { kind: 'scale', range, min: colors[0], max: colors[1] };
    if (colors.length >= 3) return { kind: 'scale', range, min: colors[0], mid: colors[1], max: colors[2] };
    return null;
  }
  if (type === 'cellIs') {
    const op = CELLIS_OPS[rule.operator as string];
    const f = (rule.formulae as unknown[] | undefined) ?? [];
    if (!op) return null;
    return { kind: 'cellIs', range, op, a: Number(f[0]), b: f[1] !== undefined ? Number(f[1]) : undefined, style: dxfStyle(rule.style as Partial<ExcelJSType.Style>) };
  }
  if (type === 'containsText') {
    const op = ({ containsText: 'contains', notContains: 'notContains', beginsWith: 'begins', endsWith: 'ends' } as const)[rule.operator as 'containsText'] ?? 'contains';
    return { kind: 'text', range, op, value: String(rule.text ?? ''), style: dxfStyle(rule.style as Partial<ExcelJSType.Style>) };
  }
  if (type === 'dataBar') {
    const c = colorFrom((rule.color as ExcelJSType.Color | undefined)) ?? '#638EC6';
    return { kind: 'dataBar', range, color: c };
  }
  return null;
}

const BORDER_OUT: Record<BorderStyle, ExcelJSType.BorderStyle> = { thin: 'thin', medium: 'medium', thick: 'thick', dashed: 'dashed', dotted: 'dotted', double: 'double' };

export async function exportXlsx(data: WorkbookData, opts: { blob?: (ref: string) => Promise<Uint8Array | null> } = {}): Promise<Uint8Array> {
  const { ExcelJS, JSZip } = await loadLibs();
  const book = new ExcelJS.Workbook();
  book.creator = 'Chuk Office';
  const fileCharts: FileChart[] = [];
  const fileImages: FileImage[] = [];
  for (const s of data.sheets) {
    const views: Partial<ExcelJSType.WorksheetView>[] = s.frozenRows || s.frozenCols
      ? [{ state: 'frozen', xSplit: s.frozenCols ?? 0, ySplit: s.frozenRows ?? 0 } as Partial<ExcelJSType.WorksheetViewFrozen>]
      : [];
    const ws = book.addWorksheet(s.name, { properties: s.color ? { tabColor: { argb: argb(s.color)! } } as Partial<ExcelJSType.WorksheetProperties> : {}, views });
    for (const [c, px] of s.colWidths) ws.getColumn(c + 1).width = Math.max(1, (px - 5) / 7);
    for (const c of s.hiddenCols) ws.getColumn(c + 1).hidden = true;
    for (const [r, px] of s.rowHeights) ws.getRow(r + 1).height = px * 3 / 4;
    for (const r of s.hiddenRows) ws.getRow(r + 1).hidden = true;
    const arrays = new Map((s.arrays ?? []).map((a) => [a.row + ':' + a.col, a.area]));
    // Only links that pass the URL check go into the file (SEC-12).
    const links = new Map((s.links ?? []).flatMap((l) => { const u = safeLinkUrl(l.url); return u ? [[l.row + ':' + l.col, u] as [string, string]] : []; }));
    for (const c of s.cells) {
      const cell = ws.getCell(c.row + 1, c.col + 1);
      const v = c.v;
      if (v !== undefined) {
        if (typeof v === 'object' && 'f' in v) {
          const r = v.result;
          const area = arrays.get(c.row + ':' + c.col);
          // A spilled formula is written as an array formula over its area (Excel shows the same values).
          cell.value = { formula: toFileFormula(v.f), result: typeof r === 'string' && r.startsWith('#') ? { error: r } : r ?? undefined, ...(area ? { shareType: 'array', ref: `${colLetter(area.c0)}${area.r0 + 1}:${colLetter(area.c1)}${area.r1 + 1}` } : {}) } as ExcelJSType.CellFormulaValue;
        } else if (typeof v === 'object' && 'e' in v) cell.value = { error: v.e } as ExcelJSType.CellErrorValue;
        else if (links.has(c.row + ':' + c.col) && typeof v !== 'boolean') cell.value = { text: String(v), hyperlink: links.get(c.row + ':' + c.col)! } as ExcelJSType.CellHyperlinkValue;
        else cell.value = v as number | string | boolean;
      }
      const st = c.style;
      if (st) {
        if (st.numFmt) cell.numFmt = st.numFmt;
        if (st.font) cell.font = { bold: st.font.b, italic: st.font.i, underline: st.font.u, strike: st.font.s, size: st.font.sz ?? 11, name: st.font.name ?? 'Calibri', color: st.font.color ? { argb: argb(st.font.color)! } : undefined };
        if (st.fill) cell.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: argb(st.fill)! } };
        if (st.align) cell.alignment = { horizontal: st.align.h, vertical: st.align.v, wrapText: st.align.wrap, indent: st.align.indent };
        if (st.border) {
          const side = (b?: BorderSide) => (b ? { style: BORDER_OUT[b.style], color: { argb: argb(b.color ?? '#000000')! } } : undefined);
          cell.border = { top: side(st.border.t), right: side(st.border.r), bottom: side(st.border.b), left: side(st.border.l) } as Partial<ExcelJSType.Borders>;
        }
        if (st.protection) cell.protection = { locked: st.protection.locked !== false, ...(st.protection.hidden ? { hidden: true } : {}) };
        if (st.rotate) cell.alignment = { ...cell.alignment, textRotation: st.rotate };
      }
    }
    // Notes; comment threads become notes ("Kommentar von …") that our import turns back into threads.
    const noteText = new Map<string, string>();
    for (const n of s.notes ?? []) noteText.set(n.row + ':' + n.col, n.text);
    for (const c of s.comments ?? []) {
      const k = c.row + ':' + c.col;
      const t = threadToNote(c);
      noteText.set(k, noteText.has(k) ? noteText.get(k) + '\n\n' + t : t);
    }
    for (const [k, text] of noteText) {
      const [r, c] = k.split(':').map(Number);
      ws.getCell(r + 1, c + 1).note = text;
    }
    // Links on cells without a value of their own.
    for (const [k, url] of links) {
      const [r, c] = k.split(':').map(Number);
      const cell = ws.getCell(r + 1, c + 1);
      if (cell.value === null || cell.value === undefined) cell.value = { text: url.replace(/^mailto:|^tel:/, ''), hyperlink: url } as ExcelJSType.CellHyperlinkValue;
    }
    if (s.protectedSheet) await ws.protect('', { selectLockedCells: true, selectUnlockedCells: true });
    if (s.hidden) ws.state = 'hidden';
    for (const im of s.images ?? []) {
      let bytes: Uint8Array | null = null;
      if (im.src.startsWith('data:')) {
        const bin = atob(im.src.slice(im.src.indexOf(',') + 1));
        bytes = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      } else if (opts.blob) bytes = await opts.blob(im.src).catch(() => null);
      const ext = im.mime === 'image/jpeg' ? 'jpeg' : im.mime === 'image/gif' ? 'gif' : im.mime === 'image/png' ? 'png' : null;
      if (!bytes || !ext) continue; // SVG and others are not written (Excel needs a PNG copy)
      fileImages.push({ sheet: s.name, from: im.at, w: im.w, h: im.h, bytes, ext, alt: im.alt });
    }
    for (const m of s.merges) ws.mergeCells(m.r0 + 1, m.c0 + 1, m.r1 + 1, m.c1 + 1);
    for (const v of s.validations) {
      for (let r = v.range.r0; r <= Math.min(v.range.r1, v.range.r0 + 2000); r++) for (let c = v.range.c0; c <= v.range.c1; c++) {
        const cell = ws.getCell(r + 1, c + 1);
        const OPS: Record<string, string> = { between: 'between', notBetween: 'notBetween', eq: 'equal', ne: 'notEqual', gt: 'greaterThan', lt: 'lessThan', ge: 'greaterThanOrEqual', le: 'lessThanOrEqual' };
        const common = { allowBlank: true, showErrorMessage: true, errorStyle: v.strict ? 'stop' : 'warning', ...(v.errorText ? { error: v.errorText } : {}) } as const;
        if (v.kind === 'list') {
          cell.dataValidation = { type: 'list', ...common, formulae: [v.items ? `"${v.items.join(',')}"` : v.sourceRef ?? '""'] } as ExcelJSType.DataValidation;
        } else if (v.kind === 'checkbox') {
          cell.dataValidation = { type: 'list', ...common, formulae: ['"TRUE,FALSE"'] } as ExcelJSType.DataValidation;
        } else if (v.kind === 'custom') {
          cell.dataValidation = { type: 'custom', ...common, formulae: [toFileFormula(v.formula ?? '=TRUE')] } as ExcelJSType.DataValidation;
        } else {
          const op = v.op ?? (v.min !== undefined && v.max !== undefined ? 'between' : v.min !== undefined ? 'ge' : 'le');
          const one = op !== 'between' && op !== 'notBetween';
          const type = v.kind === 'number' ? 'decimal' : v.kind;
          // ExcelJS writes date rules from Date objects.
          const val = (n: number) => (v.kind === 'date' ? new Date(Date.UTC(1899, 11, 30) + Math.round(n * 86400000)) : n);
          cell.dataValidation = { type, operator: OPS[op], ...common, formulae: one ? [val(v.min ?? v.max ?? 0)] : [val(v.min ?? (v.kind === 'date' ? 1 : -1e307)), val(v.max ?? (v.kind === 'date' ? 2958465 : 1e307))] } as ExcelJSType.DataValidation;
        }
      }
    }
    const a1 = (r: RangePos) => `${colLetter(r.c0)}${r.r0 + 1}:${colLetter(r.c1)}${r.r1 + 1}`;
    for (const rule of s.cf) {
      const ref = a1(rule.range);
      let rules: ExcelJSType.ConditionalFormattingRule[] = [];
      if (rule.kind === 'scale') {
        const cfvo = rule.mid ? [{ type: 'min' }, { type: 'percentile', value: 50 }, { type: 'max' }] : [{ type: 'min' }, { type: 'max' }];
        const color = (rule.mid ? [rule.min, rule.mid, rule.max] : [rule.min, rule.max]).map((c) => ({ argb: argb(c)! }));
        rules = [{ type: 'colorScale', priority: 1, cfvo, color } as unknown as ExcelJSType.ConditionalFormattingRule];
      } else if (rule.kind === 'cellIs') {
        const op = Object.entries(CELLIS_OPS).find(([, v]) => v === rule.op)![0];
        rules = [{ type: 'cellIs', priority: 1, operator: op, formulae: rule.b !== undefined ? [rule.a, rule.b] : [rule.a], style: dxfOut(rule.style) } as unknown as ExcelJSType.ConditionalFormattingRule];
      } else if (rule.kind === 'text') {
        const op = ({ contains: 'containsText', notContains: 'notContains', begins: 'beginsWith', ends: 'endsWith' } as const)[rule.op];
        rules = [{ type: 'containsText', priority: 1, operator: op, text: rule.value, style: dxfOut(rule.style) } as unknown as ExcelJSType.ConditionalFormattingRule];
      } else if (rule.kind === 'dataBar') {
        rules = [{ type: 'dataBar', priority: 1, color: { argb: argb(rule.color)! }, cfvo: [{ type: 'min' }, { type: 'max' }] } as unknown as ExcelJSType.ConditionalFormattingRule];
      }
      ws.addConditionalFormatting({ ref, rules });
    }
    if (s.filter) ws.autoFilter = a1(s.filter);
    for (const c of s.charts) {
      // Anchor end from the pixel size and the column widths.
      let col = c.at.col, w = c.w;
      while (w > 0) { w -= s.colWidths.get(col) ?? 100; col++; }
      let row = c.at.row, h = c.h;
      while (h > 0) { h -= s.rowHeights.get(row) ?? 24; row++; }
      fileCharts.push({ sheet: s.name, dataSheet: c.dataSheet, series: c.series, type: c.type, title: c.title, range: c.range, from: c.at, to: { row, col } });
    }
  }
  for (const n of data.names) book.definedNames.add(n.ref, n.name);
  const buf = await book.xlsx.writeBuffer();
  return addChartsToXlsx(buf as ArrayBuffer, fileCharts, JSZip, fileImages);
}

function dxfOut(s: CellStyle): Partial<ExcelJSType.Style> {
  const out: Partial<ExcelJSType.Style> = {};
  if (s.font) out.font = { bold: s.font.b, color: s.font.color ? { argb: argb(s.font.color)! } : undefined };
  if (s.fill) out.fill = { type: 'pattern', pattern: 'solid', bgColor: { argb: argb(s.fill)! } };
  return out;
}

function colLetter(c: number): string {
  let n = c + 1, s = '';
  while (n > 0) { const m = (n - 1) % 26; s = String.fromCharCode(65 + m) + s; n = Math.floor((n - 1) / 26); }
  return s;
}

export { colIndex };

/**
 * CSV (own code) and ODS (SheetJS Community Edition, Apache-2.0).
 */
import { fromFileFormula, toFileFormula } from '../model/formula';
import { emptySheet, type DataValue, type SheetData, type WorkbookData } from './data';
import type { ParsedInput } from '../engine/engine';
import { guardWorkbookData, isDangerousFormula } from './guard';
import { DEFAULT_LIMITS, Deadline, ImportLimitError, LIMIT_MESSAGES, checkTextSize, type ImportLimits } from '../security/limits';
import { checkOfficeZip, looksLikeZip } from '../security/zip';

// ---- CSV -------------------------------------------------------------------

export function parseCsv(text: string, sep?: string): string[][] {
  const t = text.replace(/^\uFEFF/, '');
  if (!sep) {
    const first = t.split(/\r?\n/, 1)[0] ?? '';
    const count = (c: string) => first.split(c).length - 1;
    sep = [';', '\t', ','].sort((a, b) => count(b) - count(a))[0];
    if (!count(sep)) sep = ';';
  }
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = '';
  let q = false;
  for (let i = 0; i < t.length; i++) {
    const c = t[i];
    if (q) {
      if (c === '"') { if (t[i + 1] === '"') { cell += '"'; i++; } else q = false; }
      else cell += c;
    } else if (c === '"' && cell === '') q = true;
    else if (c === sep) { row.push(cell); cell = ''; }
    else if (c === '\n' || c === '\r') {
      if (c === '\r' && t[i + 1] === '\n') i++;
      row.push(cell); rows.push(row); row = []; cell = '';
    } else cell += c;
  }
  if (cell !== '' || row.length) { row.push(cell); rows.push(row); }
  return rows;
}

/**
 * A text field that Excel, LibreOffice or Google Sheets would run as a
 * formula when the CSV is opened there (CSV injection): it starts with
 * = + - @, a tab or a carriage return. Returns it with a leading apostrophe.
 */
export function guardCsvField(s: string): string {
  return /^[=+\-@\t\r]/.test(s) ? "'" + s : s;
}

export interface CsvOptions {
  /**
   * Formula guard for other programs (default on): text cells that start
   * with = + - @ get a leading apostrophe. `isText(row, col)` says which
   * cells are text (numbers like -5 stay as they are); without it every
   * field is treated as text.
   */
  formulaGuard?: boolean;
  isText?: (row: number, col: number) => boolean;
}

export function toCsv(grid: string[][], sep = ';', opts: CsvOptions = {}): string {
  const guard = opts.formulaGuard !== false;
  const esc = (s: string) => (/["\n\r]/.test(s) || s.includes(sep) ? '"' + s.replace(/"/g, '""') + '"' : s);
  return grid.map((r, ri) => r.map((v, ci) => esc(guard && (!opts.isText || opts.isText(ri, ci)) ? guardCsvField(v) : v)).join(sep)).join('\r\n') + '\r\n';
}

/**
 * Text of a CSV file: BOM (UTF-8, UTF-16), else valid UTF-8, else
 * Windows-1252 (German Excel saves "CSV (Trennzeichen-getrennt)" like that).
 */
export function decodeCsv(data: ArrayBuffer | Uint8Array): { text: string; encoding: 'utf-8' | 'utf-16le' | 'utf-16be' | 'windows-1252' } {
  const b = data instanceof Uint8Array ? data : new Uint8Array(data);
  if (b[0] === 0xef && b[1] === 0xbb && b[2] === 0xbf) return { text: new TextDecoder('utf-8').decode(b.subarray(3)), encoding: 'utf-8' };
  if (b[0] === 0xff && b[1] === 0xfe) return { text: new TextDecoder('utf-16le').decode(b.subarray(2)), encoding: 'utf-16le' };
  if (b[0] === 0xfe && b[1] === 0xff) return { text: new TextDecoder('utf-16be').decode(b.subarray(2)), encoding: 'utf-16be' };
  try {
    return { text: new TextDecoder('utf-8', { fatal: true }).decode(b), encoding: 'utf-8' };
  } catch {
    return { text: new TextDecoder('windows-1252').decode(b), encoding: 'windows-1252' };
  }
}

/** Separator of a CSV text: the one (; , tab |) with the most stable count per line outside quotes. */
export function detectSeparator(text: string): string {
  const lines: string[] = [];
  let cur = '', q = false;
  for (let i = 0; i < text.length && lines.length < 30; i++) {
    const c = text[i];
    if (c === '"') q = !q;
    if (!q && (c === '\n' || c === '\r')) { if (cur) lines.push(cur); cur = ''; if (c === '\r' && text[i + 1] === '\n') i++; continue; }
    cur += c;
  }
  if (cur && lines.length < 30) lines.push(cur);
  let best = ';', bestScore = -1;
  for (const sep of [';', '\t', ',', '|']) {
    const counts = lines.map((l) => { let n = 0, inQ = false; for (const ch of l) { if (ch === '"') inQ = !inQ; else if (!inQ && ch === sep) n++; } return n; });
    const nonzero = counts.filter((n) => n > 0);
    if (!nonzero.length) continue;
    const mode = [...new Set(nonzero)].sort((a, b) => nonzero.filter((x) => x === b).length - nonzero.filter((x) => x === a).length)[0];
    const same = counts.filter((n) => n === mode).length;
    // Lines that agree count most, then the number of fields.
    const score = same * 1000 + mode;
    if (score > bestScore) { bestScore = score; best = sep; }
  }
  return best;
}

/** CSV (text or file bytes) to workbook data; each field is parsed like typed input. */
export function importCsv(input: string | ArrayBuffer | Uint8Array, parse: (t: string, lang: 'de' | 'en') => ParsedInput, name = 'Tabelle1', opts: { sep?: string; limits?: ImportLimits; deadline?: Deadline } = {}): WorkbookData {
  const L = opts.limits ?? DEFAULT_LIMITS;
  const deadline = opts.deadline ?? new Deadline(L.timeBudgetMs);
  checkTextSize(typeof input === 'string' ? input.length : input.byteLength, L);
  const text = typeof input === 'string' ? input.replace(/^\uFEFF/, '') : decodeCsv(input).text;
  const sep = opts.sep ?? detectSeparator(text);
  // A comma file uses English numbers (1234.5); semicolon and tab files German ones.
  const lang = sep === ',' ? 'en' : 'de';
  const grid = parseCsv(text, sep);
  const count = grid.reduce((n, line) => n + line.length, 0);
  if (count > L.cellsMax) throw new ImportLimitError('cells', LIMIT_MESSAGES.cells(count, L.cellsMax));
  const s = emptySheet(name);
  let dde = false;
  grid.forEach((line, r) => line.forEach((t, c) => {
    deadline.check();
    if (t === '') return;
    // DDE and external calls (=cmd|' /C calc'!A0, =WEBSERVICE(…)) stay text.
    if (/^[=+\-@]/.test(t) && isDangerousFormula(t)) {
      s.cells.push({ row: r, col: c, v: t });
      dde = true;
      return;
    }
    const p = parse(t.length > L.stringMaxLength ? t.slice(0, L.stringMaxLength) : t, lang);
    let v: DataValue | undefined = p.value as DataValue | undefined;
    if (p.formula) v = { f: p.formula };
    s.cells.push({ row: r, col: c, v, style: p.numFmt ? { numFmt: p.numFmt } : undefined });
  }));
  const wd: WorkbookData = { sheets: [s], names: [], ...(dde ? { warnings: ['Formeln mit DDE- oder externen Aufrufen wurden als Text übernommen.'] } : {}) };
  return guardWorkbookData(wd, { limits: L, deadline });
}

// ---- ODS -------------------------------------------------------------------

type XLSXLib = typeof import('xlsx');
let xlsxLib: Promise<XLSXLib> | null = null;
const loadXlsx = () => (xlsxLib ??= import('xlsx') as Promise<XLSXLib>);

/** SheetJS leaves some ODF references ([.A1], ['Sheet 1'.A1:.B2]) in formulas. */
export function odfToA1(f: string): string {
  return f.replace(/\[([^\]]+)\]/g, (m, body: string) => {
    const parts = body.split(':').map((p) => {
      const dot = p.lastIndexOf('.');
      if (dot < 0) return { sheet: '', ref: p };
      return { sheet: p.slice(0, dot).replace(/^\$/, ''), ref: p.slice(dot + 1) };
    });
    if (!parts.every((p) => /^\$?[A-Z]{1,3}\$?\d+$/i.test(p.ref))) return m;
    const sheet = parts[0].sheet;
    return (sheet ? sheet + '!' : '') + parts.map((p) => p.ref).join(':');
  });
}

/** Number formats from ODS: a quoted " %" is a real percent sign. */
function fixOdsFormat(z: string): string {
  return z.replace(/"\s?%"/g, ' %').replace(/"\s?€"/g, ' "€"').replace(/"\."/g, '.');
}

export async function importOds(buf: ArrayBuffer, opts: { limits?: ImportLimits; deadline?: Deadline } = {}): Promise<WorkbookData> {
  const L = opts.limits ?? DEFAULT_LIMITS;
  const deadline = opts.deadline ?? new Deadline(L.timeBudgetMs);
  const bytes = new Uint8Array(buf);
  // Only real ODS packages: SheetJS would also guess CSV, HTML or XML from other bytes.
  if (!looksLikeZip(bytes)) throw new ImportLimitError('format', LIMIT_MESSAGES.format('ods'));
  const jz = await import('jszip');
  await checkOfficeZip(bytes, (jz as { default?: typeof import('jszip') }).default ?? (jz as unknown as typeof import('jszip')), L, { deadline });
  const XLSX = await loadXlsx();
  // sheetRows caps rows that ODS "repeat" attributes would expand.
  const book = XLSX.read(bytes, { type: 'array', cellFormula: true, cellNF: true, cellDates: false, sheetRows: L.rowsMax });
  if (book.SheetNames.length > L.sheetsMax) throw new ImportLimitError('sheets', LIMIT_MESSAGES.sheets(book.SheetNames.length, L.sheetsMax));
  const sheets: SheetData[] = [];
  for (const name of book.SheetNames) {
    const ws = book.Sheets[name];
    const s = emptySheet(name);
    for (const addr of Object.keys(ws)) {
      deadline.check();
      if (addr.startsWith('!')) continue;
      const cell = ws[addr] as { t: string; v?: unknown; f?: string; z?: string | number };
      const pos = XLSX.utils.decode_cell(addr);
      let v: DataValue | undefined;
      if (cell.f) v = { f: fromFileFormula(odfToA1(cell.f)), result: (cell.v as number | string | boolean) ?? null };
      else if (cell.t === 'n' || cell.t === 'b' || cell.t === 's') v = cell.v as number | string | boolean;
      else if (cell.t === 'e') v = { e: String((cell as { w?: string }).w ?? '#N/A') };
      else if (cell.t === 'd') v = Number(cell.v);
      const z = typeof cell.z === 'string' && cell.z !== 'General' ? fixOdsFormat(cell.z) : undefined;
      if (v === undefined && !z) continue;
      s.cells.push({ row: pos.r, col: pos.c, v, style: z ? { numFmt: z } : undefined });
    }
    for (const m of (ws['!merges'] ?? []) as { s: { r: number; c: number }; e: { r: number; c: number } }[]) s.merges.push({ r0: m.s.r, c0: m.s.c, r1: m.e.r, c1: m.e.c });
    ((ws['!cols'] ?? []) as ({ wpx?: number; wch?: number; hidden?: boolean } | undefined)[]).forEach((c, i) => {
      if (!c) return;
      if (c.wpx) s.colWidths.set(i, c.wpx); else if (c.wch) s.colWidths.set(i, Math.round(c.wch * 7 + 5));
      if (c.hidden) s.hiddenCols.push(i);
    });
    ((ws['!rows'] ?? []) as ({ hpx?: number; hidden?: boolean } | undefined)[]).forEach((r, i) => {
      if (!r) return;
      if (r.hpx) s.rowHeights.set(i, r.hpx);
      if (r.hidden) s.hiddenRows.push(i);
    });
    sheets.push(s);
  }
  const names: { name: string; ref: string }[] = [];
  for (const n of (book.Workbook?.Names ?? []) as { Name: string; Ref: string; Sheet?: number }[]) {
    const ref = odfToA1(n.Ref.replace(/&apos;/g, "'").replace(/&quot;/g, '"').replace(/&amp;/g, '&'));
    if (n.Sheet === undefined && ref.includes('!')) names.push({ name: n.Name, ref });
  }
  return guardWorkbookData({ sheets, names }, { limits: L, deadline });
}

export async function exportOds(data: WorkbookData): Promise<Uint8Array> {
  const XLSX = await loadXlsx();
  const book = XLSX.utils.book_new();
  for (const s of data.sheets) {
    const ws: Record<string, unknown> = {};
    let maxR = 0, maxC = 0;
    for (const c of s.cells) {
      if (c.v === undefined) continue;
      maxR = Math.max(maxR, c.row); maxC = Math.max(maxC, c.col);
      const addr = XLSX.utils.encode_cell({ r: c.row, c: c.col });
      const v = c.v;
      let cell: Record<string, unknown>;
      if (typeof v === 'object' && 'f' in v) {
        const r = v.result;
        cell = { t: typeof r === 'number' ? 'n' : typeof r === 'boolean' ? 'b' : 's', v: r ?? '', f: toFileFormula(v.f) };
      } else if (typeof v === 'object' && 'e' in v) cell = { t: 'e', v: 0x2a, w: v.e };
      else cell = { t: typeof v === 'number' ? 'n' : typeof v === 'boolean' ? 'b' : 's', v };
      if (c.style?.numFmt) cell.z = c.style.numFmt;
      ws[addr] = cell;
    }
    ws['!ref'] = XLSX.utils.encode_range({ s: { r: 0, c: 0 }, e: { r: maxR, c: maxC } });
    if (s.merges.length) ws['!merges'] = s.merges.map((m) => ({ s: { r: m.r0, c: m.c0 }, e: { r: m.r1, c: m.c1 } }));
    const cols: { wpx: number }[] = [];
    for (const [c, px] of s.colWidths) cols[c] = { wpx: px };
    if (cols.length) ws['!cols'] = Array.from(cols, (c) => c ?? { wpx: 100 });
    XLSX.utils.book_append_sheet(book, ws as never, s.name);
  }
  if (data.names.length) (book as { Workbook?: { Names: { Name: string; Ref: string }[] } }).Workbook = { Names: data.names.map((n) => ({ Name: n.name, Ref: n.ref })) };
  const out = XLSX.write(book, { bookType: 'ods', type: 'array' }) as ArrayBuffer;
  return new Uint8Array(out);
}

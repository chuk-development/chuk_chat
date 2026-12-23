/** A1 helpers. Rows and columns are 0-based in code, 1-based in A1 text. */

export const MAX_ROWS = 1_048_576;
export const MAX_COLS = 16_384;

export function colName(col: number): string {
  let n = col + 1;
  let s = '';
  while (n > 0) {
    const m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = Math.floor((n - 1) / 26);
  }
  return s;
}

export function colIndex(name: string): number {
  let n = 0;
  const up = name.toUpperCase();
  for (let i = 0; i < up.length; i++) n = n * 26 + (up.charCodeAt(i) - 64);
  return n - 1;
}

export interface CellPos { row: number; col: number }
export interface RangePos { r0: number; c0: number; r1: number; c1: number }

export function cellA1(row: number, col: number): string {
  return colName(col) + (row + 1);
}

export function rangeA1(r: RangePos): string {
  const a = cellA1(r.r0, r.c0);
  if (r.r0 === r.r1 && r.c0 === r.c1) return a;
  return a + ':' + cellA1(r.r1, r.c1);
}

/** Normalizes so that r0 <= r1 and c0 <= c1. */
export function normRange(r: RangePos): RangePos {
  return {
    r0: Math.min(r.r0, r.r1), r1: Math.max(r.r0, r.r1),
    c0: Math.min(r.c0, r.c1), c1: Math.max(r.c0, r.c1),
  };
}

const CELL_RE = /^\$?([A-Za-z]{1,3})\$?(\d+)$/;

export function parseCell(a1: string): CellPos | null {
  const m = CELL_RE.exec(a1.trim());
  if (!m) return null;
  const row = parseInt(m[2], 10) - 1;
  const col = colIndex(m[1]);
  if (row < 0 || row >= MAX_ROWS || col < 0 || col >= MAX_COLS) return null;
  return { row, col };
}

export interface ParsedRange extends RangePos { sheet?: string }

/**
 * Parses "A1", "A1:C5", "Blatt 1!A1:B2", "'Blatt 1'!A:A", "3:5".
 * Whole columns and rows are clamped to the given grid size.
 */
export function parseRange(text: string, maxRows = MAX_ROWS, maxCols = MAX_COLS): ParsedRange | null {
  let t = text.trim();
  let sheet: string | undefined;
  const bang = t.lastIndexOf('!');
  if (bang >= 0) {
    sheet = t.slice(0, bang);
    if (sheet.startsWith("'") && sheet.endsWith("'")) sheet = sheet.slice(1, -1).replace(/''/g, "'");
    t = t.slice(bang + 1);
  }
  const parts = t.split(':');
  if (parts.length > 2) return null;
  const [a, b = parts[0]] = parts;
  const ca = parseCell(a);
  const cb = parseCell(b);
  if (ca && cb) return { sheet, ...normRange({ r0: ca.row, c0: ca.col, r1: cb.row, c1: cb.col }) };
  const colRe = /^\$?([A-Za-z]{1,3})$/;
  const rowRe = /^\$?(\d+)$/;
  const ma = colRe.exec(a), mb = colRe.exec(b);
  if (ma && mb) {
    return { sheet, ...normRange({ r0: 0, r1: maxRows - 1, c0: colIndex(ma[1]), c1: colIndex(mb[1]) }) };
  }
  const ra = rowRe.exec(a), rb = rowRe.exec(b);
  if (ra && rb && parts.length === 2) {
    return { sheet, ...normRange({ r0: parseInt(ra[1], 10) - 1, r1: parseInt(rb[1], 10) - 1, c0: 0, c1: maxCols - 1 }) };
  }
  return null;
}

export function quoteSheet(name: string): string {
  if (/^[A-Za-z_\u00C0-\u024F][A-Za-z0-9_.\u00C0-\u024F]*$/.test(name) && !CELL_RE.test(name) && !/^[A-Za-z]{1,3}\d+$/.test(name)) return name;
  return "'" + name.replace(/'/g, "''") + "'";
}

export function inRange(r: RangePos, row: number, col: number): boolean {
  return row >= r.r0 && row <= r.r1 && col >= r.c0 && col <= r.c1;
}

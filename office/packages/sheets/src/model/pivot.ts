/**
 * Pivot tables, computed on the client from the source range every time
 * the workbook is calculated (like Google Sheets, unlike Excel's manual
 * refresh). The spec lives in the Y.Doc (map "pivots:<sid>"); the output
 * cells are virtual: the engine shows them and formulas can read them, but
 * they are never stored, so two clients never fight over them.
 */
import type { PivotAgg, PivotSpec } from './types';

export const AGG_LABEL: Record<PivotAgg, string> = {
  sum: 'Summe von',
  count: 'Anzahl von',
  average: 'Mittelwert von',
  min: 'Minimum von',
  max: 'Maximum von',
};
export const TOTAL_LABEL = 'Gesamtergebnis';
export const EMPTY_LABEL = '(Leer)';

/** One output cell. hint: h = header, l = row label, t = total, v = value. */
export interface PivotCell { r: number; c: number; v: number | string | null; hint: 'h' | 'l' | 't' | 'v' }

export interface PivotSource {
  /** Header text per source column id. */
  headers: Map<string, string>;
  /** One record per data row: shown text and raw value per column id. */
  records: { shown: Map<string, string>; raw: Map<string, unknown> }[];
}

interface Acc { sum: number; n: number; count: number; min: number; max: number }
const acc = (): Acc => ({ sum: 0, n: 0, count: 0, min: Infinity, max: -Infinity });

function add(a: Acc, v: unknown) {
  if (v === null || v === undefined || v === '') return;
  a.count++;
  if (typeof v === 'number' && isFinite(v)) {
    a.sum += v; a.n++;
    if (v < a.min) a.min = v;
    if (v > a.max) a.max = v;
  }
}

function result(a: Acc | undefined, agg: PivotAgg): number | null {
  if (!a) return null;
  switch (agg) {
    case 'sum': return a.n ? +a.sum.toPrecision(15) : 0;
    case 'count': return a.count;
    case 'average': return a.n ? +(a.sum / a.n).toPrecision(15) : null;
    case 'min': return a.n ? a.min : null;
    case 'max': return a.n ? a.max : null;
  }
}

const SEP = '\u0001';
const cmp = (a: string, b: string) => {
  if (a === b) return 0;
  if (a === EMPTY_LABEL) return 1;
  if (b === EMPTY_LABEL) return -1;
  const na = Number(a.replace(/\./g, '').replace(',', '.')), nb = Number(b.replace(/\./g, '').replace(',', '.'));
  if (!isNaN(na) && !isNaN(nb) && a.trim() !== '' && b.trim() !== '') return na - nb;
  return a.localeCompare(b, 'de', { numeric: true, sensitivity: 'base' });
};

/**
 * Builds the output grid. Layout (Excel "tabular" form): one column per row
 * field, then one column per column-key and value, then the row total;
 * the last row holds the column totals.
 */
export function computePivot(spec: PivotSpec, src: PivotSource): { cells: PivotCell[]; h: number; w: number } {
  const name = (col: string) => src.headers.get(col) || 'Spalte';
  const filters = spec.filters.filter((f) => f.hidden.length);
  const recs = src.records.filter((r) => filters.every((f) => !f.hidden.includes(r.shown.get(f.col) || EMPTY_LABEL)));
  const label = (r: (typeof recs)[number], col: string) => r.shown.get(col) || EMPTY_LABEL;
  const values = spec.values.length ? spec.values : [];
  const totals = spec.totals !== false;
  const rowKeys = new Map<string, string[]>();
  const colKeys = new Map<string, string[]>();
  const cellAcc = new Map<string, Acc[]>();
  const rowAcc = new Map<string, Acc[]>();
  const colAcc = new Map<string, Acc[]>();
  const all = values.map(acc);
  const get = (m: Map<string, Acc[]>, k: string) => {
    let a = m.get(k);
    if (!a) { a = values.map(acc); m.set(k, a); }
    return a;
  };
  for (const r of recs) {
    const rk = spec.rows.map((c) => label(r, c));
    const ck = spec.cols.map((c) => label(r, c));
    const rks = rk.join(SEP), cks = ck.join(SEP);
    rowKeys.set(rks, rk);
    colKeys.set(cks, ck);
    values.forEach((v, i) => {
      const raw = r.raw.get(v.col);
      add(get(cellAcc, rks + SEP + SEP + cks)[i], raw);
      add(get(rowAcc, rks)[i], raw);
      add(get(colAcc, cks)[i], raw);
      add(all[i], raw);
    });
  }
  const sortKeys = (m: Map<string, string[]>) => [...m.entries()].sort((a, b) => {
    for (let i = 0; i < a[1].length; i++) { const c = cmp(a[1][i], b[1][i]); if (c) return c; }
    return 0;
  });
  const rows = spec.rows.length ? sortKeys(rowKeys) : [['', []] as [string, string[]]];
  const cols = spec.cols.length ? sortKeys(colKeys) : [['', []] as [string, string[]]];
  const cells: PivotCell[] = [];
  const nr = spec.rows.length;
  const multiV = values.length > 1;
  const valueName = (i: number) => `${AGG_LABEL[values[i].agg]} ${name(values[i].col)}`;
  // Header row.
  spec.rows.forEach((c, i) => cells.push({ r: 0, c: i, v: name(c), hint: 'h' }));
  if (!nr) cells.push({ r: 0, c: 0, v: values.length ? '' : TOTAL_LABEL, hint: 'h' });
  const lead = Math.max(1, nr);
  let c = lead;
  const colStart = new Map<string, number>();
  for (const [ck, parts] of cols) {
    colStart.set(ck, c);
    values.forEach((_, i) => {
      const head = spec.cols.length ? parts.join(' / ') + (multiV ? ' · ' + valueName(i) : '') : valueName(i);
      cells.push({ r: 0, c: c + i, v: head, hint: 'h' });
    });
    c += Math.max(1, values.length);
  }
  const totalCol = c;
  if (spec.cols.length && totals) values.forEach((_, i) => cells.push({ r: 0, c: totalCol + i, v: TOTAL_LABEL + (multiV ? ' · ' + valueName(i) : ''), hint: 'h' }));
  const w = spec.cols.length && totals ? totalCol + values.length : totalCol;
  // Body.
  let r = 1;
  for (const [rk, parts] of rows) {
    if (nr) parts.forEach((p, i) => cells.push({ r, c: i, v: p, hint: 'l' }));
    for (const [ck] of cols) {
      const a = cellAcc.get(rk + SEP + SEP + ck);
      values.forEach((v, i) => cells.push({ r, c: colStart.get(ck)! + i, v: a ? result(a[i], v.agg) : null, hint: 'v' }));
    }
    if (spec.cols.length && totals) values.forEach((v, i) => cells.push({ r, c: totalCol + i, v: result(rowAcc.get(rk)?.[i], v.agg), hint: 't' }));
    r++;
  }
  if (nr && totals) {
    cells.push({ r, c: 0, v: TOTAL_LABEL, hint: 't' });
    for (let k = 1; k < nr; k++) cells.push({ r, c: k, v: '', hint: 't' });
    for (const [ck] of cols) values.forEach((v, i) => cells.push({ r, c: colStart.get(ck)! + i, v: result(colAcc.get(ck)?.[i], v.agg), hint: 't' }));
    if (spec.cols.length) values.forEach((v, i) => cells.push({ r, c: totalCol + i, v: result(all[i], v.agg), hint: 't' }));
    r++;
  }
  return { cells: cells.filter((x) => x.v !== null || x.hint === 'v'), h: r, w };
}

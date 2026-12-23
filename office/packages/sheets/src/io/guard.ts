/*
 * Limits and clean-up for workbook data from a file (xlsx, ods, csv) before
 * it goes into the Y.Doc: sheet and cell counts, the used area, string and
 * formula length, DDE and other external formulas (kept as text), links
 * (one URL check), pictures (decode bombs, SVG).
 */
import { DEFAULT_LIMITS, ImportLimitError, LIMIT_MESSAGES, type Deadline, type ImportLimits } from '../security/limits';
import { cleanPictureDataUrl } from '../security/image';
import { isSvgDataUrl, isStoreRef, safeLinkUrl } from '../security/url';
import type { DataValue, WorkbookData } from './data';

/** Functions that reach outside the workbook (DDE, code, network). A formula with one is imported as text. */
const EXTERNAL_FUNCS = /(^|[^A-Za-z0-9_.])(DDE|DDEAUTO|CALL|REGISTER|REGISTER\.ID|EXEC|EXECUTE|WEBSERVICE|IMPORTXML|IMPORTDATA|IMPORTHTML|IMPORTFEED|IMPORTRANGE|IMAGE|RTD|SQL\.REQUEST)\s*\(/i;

/** Formula text without string literals (so a "|" inside quotes does not count). */
function withoutStrings(f: string): string {
  return f.replace(/"(?:[^"]|"")*"/g, '""');
}

/**
 * True for a formula that runs something outside the sheet: a DDE link
 * (`cmd|' /C calc'!A0`, `=MSEXCEL|...`), or a function like DDE, CALL,
 * WEBSERVICE or IMPORTXML. Such formulas are shown as text.
 */
export function isDangerousFormula(f: string): boolean {
  const body = withoutStrings(f.replace(/^\s*[=+@-]+/, ''));
  if (body.includes('|')) return true;
  return EXTERNAL_FUNCS.test(body);
}

export interface GuardOptions {
  limits?: ImportLimits;
  deadline?: Deadline;
}

/**
 * Checks and cleans imported data in place and returns it. Throws an
 * ImportLimitError for too many sheets or cells; cuts what can be cut
 * (long strings, cells outside the area) and says so in `data.warnings`.
 */
export function guardWorkbookData(data: WorkbookData, opts: GuardOptions = {}): WorkbookData {
  const L = opts.limits ?? DEFAULT_LIMITS;
  const warn = new Set<string>(data.warnings ?? []);
  if (data.sheets.length > L.sheetsMax) throw new ImportLimitError('sheets', LIMIT_MESSAGES.sheets(data.sheets.length, L.sheetsMax));
  const total = data.sheets.reduce((n, s) => n + s.cells.length, 0);
  if (total > L.cellsMax) throw new ImportLimitError('cells', LIMIT_MESSAGES.cells(total, L.cellsMax));
  const cut = (s: string) => {
    if (s.length <= L.stringMaxLength) return s;
    warn.add(`Texte über ${L.stringMaxLength.toLocaleString('de-DE')} Zeichen wurden gekürzt.`);
    return s.slice(0, L.stringMaxLength);
  };
  const inside = (r: number, c: number) => r >= 0 && c >= 0 && r < L.rowsMax && c < L.colsMax;
  for (const s of data.sheets) {
    s.name = cut(String(s.name ?? '')).slice(0, 100);
    const before = s.cells.length;
    s.cells = s.cells.filter((c) => inside(c.row, c.col));
    if (s.cells.length < before) warn.add(`Zellen außerhalb von ${L.rowsMax.toLocaleString('de-DE')} Zeilen × ${L.colsMax.toLocaleString('de-DE')} Spalten wurden nicht übernommen.`);
    for (const c of s.cells) {
      opts.deadline?.check();
      const v = c.v;
      if (typeof v === 'string') c.v = cut(v);
      else if (v && typeof v === 'object' && 'f' in v) {
        const f = String(v.f ?? '');
        const asText = f.startsWith('=') ? f : '=' + f;
        if (f.length > L.formulaMaxLength) {
          c.v = cut(asText) as DataValue;
          warn.add(`Formeln über ${L.formulaMaxLength.toLocaleString('de-DE')} Zeichen wurden als Text übernommen.`);
        } else if (isDangerousFormula(f)) {
          c.v = cut(asText) as DataValue;
          warn.add('Formeln mit DDE- oder externen Aufrufen wurden als Text übernommen.');
        } else if (typeof v.result === 'string') v.result = cut(v.result);
      } else if (v && typeof v === 'object' && 'e' in v) c.v = { e: String(v.e).slice(0, 32) };
    }
    const inRange = (r: { r0: number; c0: number; r1: number; c1: number }) => inside(r.r0, r.c0) && inside(r.r1, r.c1);
    s.merges = s.merges.filter(inRange);
    s.cf = s.cf.filter((x) => inRange(x.range));
    s.validations = s.validations.filter((x) => inRange(x.range));
    if (s.filter && !inRange(s.filter)) s.filter = undefined;
    s.charts = s.charts.filter((x) => inRange(x.range) && inside(x.at.row, x.at.col));
    s.hiddenRows = s.hiddenRows.filter((r) => r >= 0 && r < L.rowsMax);
    s.hiddenCols = s.hiddenCols.filter((c) => c >= 0 && c < L.colsMax);
    for (const k of [...s.rowHeights.keys()]) if (k >= L.rowsMax) s.rowHeights.delete(k);
    for (const k of [...s.colWidths.keys()]) if (k >= L.colsMax) s.colWidths.delete(k);
    if (s.arrays) s.arrays = s.arrays.filter((a) => inside(a.row, a.col) && inRange(a.area));
    if (s.notes) s.notes = s.notes.filter((n) => inside(n.row, n.col)).map((n) => ({ ...n, text: cut(n.text) }));
    if (s.comments) s.comments = s.comments.filter((n) => inside(n.row, n.col)).map((n) => ({ ...n, text: cut(n.text), replies: n.replies.map((r) => ({ ...r, text: cut(r.text) })) }));
    if (s.links) {
      const n0 = s.links.length;
      s.links = s.links.flatMap((l) => {
        const url = safeLinkUrl(l.url);
        return url && inside(l.row, l.col) ? [{ ...l, url }] : [];
      });
      if (s.links.length < n0) warn.add('Links mit nicht erlaubtem Ziel (z. B. javascript:) wurden entfernt.');
    }
    if (s.images) {
      const n0 = s.images.length;
      s.images = s.images.flatMap((im) => {
        if (isStoreRef(im.src)) return [im];
        // The bytes decide, not the label: an "image/png" that is SVG is sanitised as SVG.
        const src = cleanPictureDataUrl(im.src, L);
        return src && inside(im.at.row, im.at.col) ? [{ ...im, src, mime: isSvgDataUrl(src) ? 'image/svg+xml' : im.mime }] : [];
      });
      if (s.images.length < n0) warn.add('Bilder, die zu groß oder ungültig waren, wurden nicht übernommen.');
    }
  }
  if (warn.size) data.warnings = [...warn];
  return data;
}

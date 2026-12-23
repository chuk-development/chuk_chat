/**
 * Print layout: page breaks from the print setup (paper, orientation,
 * margins, fit, print area, title rows) and an HTML document with one
 * table per page for the browser's print dialog. Used by the page-break
 * view too. Column widths and row heights are the stored ones (zoom does
 * not change printing).
 */
import { colName, type RangePos } from '../model/a1';
import { MARGINS, PAPER } from '../model/ops';
import type { CellStyle } from '../model/types';
import { CELL_BOOL, CELL_ERROR, CELL_NUMBER } from '../engine/engine';
import type { SheetsController } from './controller';
import { escapeAttr, safeCssColor, safeCssFont } from '../security/url';

const PX_PER_MM = 96 / 25.4;

export interface PrintPage { rows: [number, number]; cols: [number, number] }
export interface PrintLayout { area: RangePos; pages: PrintPage[]; scale: number; titleRows: [number, number] | null; pageW: number; pageH: number; colBreaks: number[]; rowBreaks: number[] }

/** The area to print: the print area, else every cell with a value or a look. */
export function printArea(ctl: SheetsController, sid: string): RangePos | null {
  const set = ctl.ops.printSetup(sid);
  if (set.area) { const p = ctl.wb.fromIdRange(sid, set.area); if (p) return p; }
  const o = ctl.wb.order(sid);
  let r1 = -1, c1 = -1;
  for (const m of [ctl.wb.cells(sid), ctl.wb.fmt(sid)]) for (const key of m.keys()) {
    const i = key.indexOf(':');
    const r = o.rowIdx.get(key.slice(0, i)), c = o.colIdx.get(key.slice(i + 1));
    if (r === undefined || c === undefined) continue;
    if (r > r1) r1 = r;
    if (c > c1) c1 = c;
  }
  for (const v of ctl.engine.spillList(sid)) { r1 = Math.max(r1, v.row + v.h - 1); c1 = Math.max(c1, v.col + v.w - 1); }
  for (const a of ctl.engine.pivotAreas.get(sid) ?? []) if (!a.blocked) { r1 = Math.max(r1, a.r1); c1 = Math.max(c1, a.c1); }
  if (r1 < 0) return null;
  return { r0: 0, c0: 0, r1, c1 };
}

/** Page breaks (pages go down first, then across, like Excel). */
export function printLayout(ctl: SheetsController, sid: string): PrintLayout | null {
  const area = printArea(ctl, sid);
  if (!area) return null;
  const set = ctl.ops.printSetup(sid);
  const [pw, ph] = PAPER[set.size ?? 'A4'] ?? PAPER.A4;
  const land = set.orientation === 'landscape';
  const margin = MARGINS[set.margins ?? 'normal'] ?? MARGINS.normal;
  const pageW = ((land ? ph : pw) - 2 * margin) * PX_PER_MM;
  const pageH = ((land ? pw : ph) - 2 * margin - 10) * PX_PER_MM;
  const wb = ctl.wb;
  const hidden = (kind: 'row' | 'col', i: number) => {
    const o = wb.order(sid);
    return kind === 'row' ? !!wb.hiddenRows(sid).get(o.rowIds[i]) : !!wb.hiddenCols(sid).get(o.colIds[i]);
  };
  const cw = (c: number) => (hidden('col', c) ? 0 : wb.colWidth(sid, c));
  const rh = (r: number) => (hidden('row', r) ? 0 : wb.rowHeight(sid, r));
  const headW = set.headings ? 36 : 0, headH = set.headings ? 20 : 0;
  let totalW = headW, totalH = headH;
  for (let c = area.c0; c <= area.c1; c++) totalW += cw(c);
  for (let r = area.r0; r <= area.r1; r++) totalH += rh(r);
  let titleRows: [number, number] | null = null;
  let titleH = 0;
  if (set.titleRows) {
    const o = wb.order(sid);
    const a = o.rowIdx.get(set.titleRows.r0), b = o.rowIdx.get(set.titleRows.r1);
    if (a !== undefined && b !== undefined) { titleRows = [Math.min(a, b), Math.max(a, b)]; for (let r = titleRows[0]; r <= titleRows[1]; r++) titleH += rh(r); }
  }
  let scale = set.scale ?? 1;
  if (set.fit === 'width') scale = Math.min(1, pageW / totalW);
  if (set.fit === 'page') scale = Math.min(1, pageW / totalW, pageH / totalH);
  const breaks = (from: number, to: number, size: (i: number) => number, room: number, extra: number) => {
    const out = [from];
    let acc = extra;
    for (let i = from; i <= to; i++) {
      const s = size(i) * scale;
      if (acc + s > room && i > out[out.length - 1]) { out.push(i); acc = extra; }
      acc += s;
    }
    return out;
  };
  const colBreaks = set.fit === 'width' || set.fit === 'page' ? [area.c0] : breaks(area.c0, area.c1, cw, pageW, headW * scale);
  const rowBreaks = set.fit === 'page' ? [area.r0] : breaks(area.r0, area.r1, rh, pageH, (headH + titleH) * scale);
  const pages: PrintPage[] = [];
  for (let ci = 0; ci < colBreaks.length; ci++) {
    const c0 = colBreaks[ci], c1 = (colBreaks[ci + 1] ?? area.c1 + 1) - 1;
    for (let ri = 0; ri < rowBreaks.length; ri++) {
      const r0 = rowBreaks[ri], r1 = (rowBreaks[ri + 1] ?? area.r1 + 1) - 1;
      pages.push({ rows: [r0, r1], cols: [c0, c1] });
    }
  }
  return { area, pages, scale, titleRows, pageW, pageH, colBreaks, rowBreaks };
}

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function borderCss(b?: { style: string; color?: string }): string {
  if (!b) return '';
  const w = b.style === 'medium' ? 2 : b.style === 'thick' || b.style === 'double' ? 3 : 1;
  const st = b.style === 'dashed' ? 'dashed' : b.style === 'dotted' ? 'dotted' : b.style === 'double' ? 'double' : 'solid';
  return `${w}px ${st} ${safeCssColor(b.color) ?? '#000'}`;
}

function cellCss(st: CellStyle, type: number, grid: boolean, fill?: string): string {
  const css: string[] = [];
  const h = st.align?.h ?? (type === CELL_NUMBER ? 'right' : type === CELL_BOOL || type === CELL_ERROR ? 'center' : 'left');
  css.push(`text-align:${h}`);
  css.push(`vertical-align:${st.align?.v === 'top' ? 'top' : st.align?.v === 'middle' ? 'middle' : 'bottom'}`);
  if (st.font?.b) css.push('font-weight:600');
  if (st.font?.i) css.push('font-style:italic');
  const dec = [st.font?.u ? 'underline' : '', st.font?.s ? 'line-through' : ''].filter(Boolean).join(' ');
  if (dec) css.push(`text-decoration:${dec}`);
  if (st.font?.sz) css.push(`font-size:${Math.round((st.font.sz * 4) / 3)}px`);
  // Values from the Y.Doc (any collaborator): only plain colours and font names (SEC-12).
  const color = safeCssColor(st.font?.color);
  if (color) css.push(`color:${color}`);
  const font = safeCssFont(st.font?.name);
  if (font) css.push(`font-family:"${font}",sans-serif`);
  const bg = safeCssColor(fill ?? st.fill);
  if (bg) css.push(`background:${bg}`);
  css.push(st.align?.wrap ? 'white-space:pre-wrap' : 'white-space:nowrap');
  const g = grid ? '1px solid #d4d4d8' : '';
  const b = st.border;
  css.push(`border-top:${borderCss(b?.t) || g || 'none'}`, `border-bottom:${borderCss(b?.b) || g || 'none'}`, `border-left:${borderCss(b?.l) || g || 'none'}`, `border-right:${borderCss(b?.r) || g || 'none'}`);
  return escapeAttr(css.join(';'));
}

const CHECK_ON = '<svg width="12" height="12" viewBox="0 0 16 16" style="vertical-align:middle"><rect x="1" y="1" width="14" height="14" rx="3" fill="#16a34a"/><path d="M4.5 8.5l2.5 2.5 4.5-5" stroke="#fff" stroke-width="2" fill="none"/></svg>';
const CHECK_OFF = '<svg width="12" height="12" viewBox="0 0 16 16" style="vertical-align:middle"><rect x="1.5" y="1.5" width="13" height="13" rx="3" fill="#fff" stroke="#71717a"/></svg>';

/** The print document: one table per page, @page rules from the setup. */
export function printHtml(ctl: SheetsController, sid: string): string {
  const L = printLayout(ctl, sid);
  const set = ctl.ops.printSetup(sid);
  const name = esc(ctl.wb.sheetName(sid));
  const land = set.orientation === 'landscape';
  // Print setup comes from the Y.Doc: only known paper sizes and margins reach the <style> block.
  const margin = MARGINS[set.margins ?? 'normal'] ?? MARGINS.normal;
  const paper = set.size && Object.prototype.hasOwnProperty.call(PAPER, set.size) ? set.size : 'A4';
  const head = `<!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><title>${name}</title><style>
@page { size: ${paper} ${land ? 'landscape' : 'portrait'}; margin: ${margin}mm; }
body { margin: 0; font-family: "Geist Variable", Geist, Arial, sans-serif; font-size: 13px; color: #09090b; }
.page { break-after: page; page-break-after: always; }
.page:last-child { break-after: auto; page-break-after: auto; }
table { border-collapse: collapse; table-layout: fixed; }
td, th { padding: 1px 4px; overflow: hidden; line-height: 1.25; }
th { background: #f4f4f5; color: #71717a; font-weight: 500; font-size: 11px; border: 1px solid #d4d4d8; }
.foot { font-size: 10px; color: #71717a; margin-top: 4px; }
</style></head><body>`;
  if (!L) return head + '<p>Das Blatt ist leer.</p></body></html>';
  const wb = ctl.wb, eng = ctl.engine;
  const merges = ctl.ops.mergedAreas(sid);
  const bands = ctl.ops.bandAreas(sid);
  const o = wb.order(sid);
  const isHiddenR = (r: number) => !!wb.hiddenRows(sid).get(o.rowIds[r]);
  const isHiddenC = (c: number) => !!wb.hiddenCols(sid).get(o.colIds[c]);
  const pagesHtml = L.pages.map((pg, i) => {
    const cols: number[] = [];
    for (let c = pg.cols[0]; c <= pg.cols[1]; c++) if (!isHiddenC(c)) cols.push(c);
    const rows: number[] = [];
    if (L.titleRows && pg.rows[0] > L.titleRows[1]) for (let r = L.titleRows[0]; r <= L.titleRows[1]; r++) if (!isHiddenR(r)) rows.push(r);
    for (let r = pg.rows[0]; r <= pg.rows[1]; r++) if (!isHiddenR(r)) rows.push(r);
    const s = L.scale;
    let html = `<div class="page"><table style="zoom:${s.toFixed(3)}"><colgroup>${set.headings ? '<col style="width:36px">' : ''}${cols.map((c) => `<col style="width:${wb.colWidth(sid, c)}px">`).join('')}</colgroup>`;
    if (set.headings) html += `<tr><th></th>${cols.map((c) => `<th>${colName(c)}</th>`).join('')}</tr>`;
    const covered = new Set<string>();
    for (const r of rows) {
      html += `<tr style="height:${wb.rowHeight(sid, r)}px">${set.headings ? `<th>${r + 1}</th>` : ''}`;
      for (const c of cols) {
        if (covered.has(r + ':' + c)) continue;
        const m = merges.find((x) => x.r0 === r && x.c0 === c);
        let span = '';
        if (m) {
          const cs = cols.filter((x) => x >= m.c0 && x <= m.c1).length, rs = rows.filter((x) => x >= m.r0 && x <= m.r1).length;
          for (const rr of rows) for (const cc of cols) if (rr >= m.r0 && rr <= m.r1 && cc >= m.c0 && cc <= m.c1 && !(rr === r && cc === c)) covered.add(rr + ':' + cc);
          span = `${cs > 1 ? ` colspan="${cs}"` : ''}${rs > 1 ? ` rowspan="${rs}"` : ''}`;
        }
        const st = wb.getStyle(sid, r, c);
        const type = eng.cellType(sid, r, c);
        let text = esc(eng.formatted(sid, r, c));
        if (ctl.ops.isCheckbox(sid, r, c)) text = eng.raw(sid, r, c) === true ? CHECK_ON : CHECK_OFF;
        const link = ctl.ops.linkAt(sid, r, c);
        if (link && text) text = `<span style="color:#2563eb;text-decoration:underline">${text}</span>`;
        const fill = ctl.cf.effect(sid, r, c)?.fill ?? (st.fill ? undefined : ctl.ops.bandFill(sid, r, c, bands));
        html += `<td${span} style="${cellCss(st, type, !!set.gridlines, fill)}">${text}</td>`;
      }
      html += '</tr>';
    }
    html += `</table><div class="foot">${name} · Seite ${i + 1} von ${L.pages.length}</div></div>`;
    return html;
  });
  return head + pagesHtml.join('') + '</body></html>';
}

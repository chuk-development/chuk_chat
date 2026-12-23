/** Clipboard formats: TSV and HTML tables (Excel, Google Sheets, LibreOffice). */
import type { CellStyle } from '../model/types';

export function toTsv(grid: string[][]): string {
  return grid.map((r) => r.map((c) => (/[\t\n"]/.test(c) ? '"' + c.replace(/"/g, '""') + '"' : c)).join('\t')).join('\n');
}

export function parseTsv(text: string): string[][] {
  const t = text.replace(/\r\n?/g, '\n').replace(/\n$/, '');
  const rows: string[][] = [];
  let row: string[] = [], cell = '', q = false;
  for (let i = 0; i < t.length; i++) {
    const c = t[i];
    if (q) {
      if (c === '"') { if (t[i + 1] === '"') { cell += '"'; i++; } else q = false; } else cell += c;
    } else if (c === '"' && cell === '') q = true;
    else if (c === '\t') { row.push(cell); cell = ''; }
    else if (c === '\n') { row.push(cell); rows.push(row); row = []; cell = ''; }
    else cell += c;
  }
  row.push(cell);
  rows.push(row);
  return rows;
}

const escHtml = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

export function toHtml(grid: { text: string; style?: CellStyle; numeric?: boolean }[][]): string {
  const rows = grid.map((r) => '<tr>' + r.map((c) => {
    const st: string[] = [];
    const s = c.style;
    if (s?.font?.b) st.push('font-weight:bold');
    if (s?.font?.i) st.push('font-style:italic');
    if (s?.font?.u) st.push('text-decoration:underline');
    if (s?.font?.color) st.push(`color:${s.font.color}`);
    if (s?.fill) st.push(`background-color:${s.fill}`);
    const h = s?.align?.h ?? (c.numeric ? 'right' : undefined);
    if (h) st.push(`text-align:${h}`);
    return `<td${st.length ? ` style="${st.join(';')}"` : ''}>${escHtml(c.text)}</td>`;
  }).join('') + '</tr>').join('');
  return `<meta charset="utf-8"><table>${rows}</table>`;
}

function decodeEntities(s: string): string {
  return s.replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'")
    .replace(/&#(\d+);/g, (_m, n) => String.fromCharCode(+n)).replace(/&amp;/g, '&');
}

function parseCss(style: string): CellStyle | undefined {
  const s: CellStyle = {};
  const get = (k: string) => new RegExp(`(?:^|;)\\s*${k}\\s*:\\s*([^;]+)`, 'i').exec(style)?.[1]?.trim();
  const fw = get('font-weight');
  const font: NonNullable<CellStyle['font']> = {};
  if (fw && (fw === 'bold' || +fw >= 600)) font.b = true;
  if (get('font-style') === 'italic') font.i = true;
  if (/underline/.test(get('text-decoration') ?? '')) font.u = true;
  const col = cssColor(get('color'));
  if (col && col !== '#000000') font.color = col;
  if (Object.keys(font).length) s.font = font;
  const bg = cssColor(get('background-color') ?? get('background'));
  if (bg && bg !== '#FFFFFF') s.fill = bg;
  const ta = get('text-align');
  if (ta === 'center' || ta === 'right' || ta === 'left') s.align = { h: ta };
  return Object.keys(s).length ? s : undefined;
}

function cssColor(v?: string): string | undefined {
  if (!v) return undefined;
  const m = /#([0-9a-f]{6}|[0-9a-f]{3})\b/i.exec(v);
  if (m) {
    const h = m[1].length === 3 ? m[1].split('').map((x) => x + x).join('') : m[1];
    return '#' + h.toUpperCase();
  }
  const r = /rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)/.exec(v);
  if (r) {
    if (r[4] !== undefined && +r[4] === 0) return undefined;
    return '#' + [r[1], r[2], r[3]].map((x) => (+x).toString(16).padStart(2, '0')).join('').toUpperCase();
  }
  return undefined;
}

/** Parses the first table of an HTML clipboard (colspan/rowspan expand to blanks). */
export function parseHtmlTable(html: string): { grid: string[][]; styles: (CellStyle | undefined)[][] } | null {
  const table = /<table\b[\s\S]*?<\/table>/i.exec(html)?.[0];
  if (!table) return null;
  // Excel puts styles in a <style> block with class names.
  const classes = new Map<string, string>();
  for (const m of html.matchAll(/\.(\w+)\s*\{([^}]*)\}/g)) classes.set(m[1], m[2]);
  const grid: string[][] = [];
  const styles: (CellStyle | undefined)[][] = [];
  const spans: Map<string, true> = new Map();
  let r = 0;
  for (const tr of table.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)) {
    const row: string[] = [];
    const srow: (CellStyle | undefined)[] = [];
    let c = 0;
    for (const td of tr[1].matchAll(/<t([dh])\b([^>]*)>([\s\S]*?)<\/t[dh]>/gi)) {
      while (spans.has(`${r}:${c}`)) { row[c] = ''; c++; }
      const attrs = td[2];
      let text = td[3].replace(/<br\s*\/?>/gi, '\n').replace(/<[^>]+>/g, '');
      text = decodeEntities(text).replace(/\n+$/, '');
      if (!/<br/i.test(td[3])) text = text.replace(/\s*\n\s*/g, ' ').trim();
      const cls = /class="?([\w-]+)/.exec(attrs)?.[1];
      const inline = /style="([^"]*)"/.exec(attrs)?.[1] ?? '';
      let style = parseCss((cls ? classes.get(cls) ?? '' : '') + ';' + inline);
      if (td[1].toLowerCase() === 'h') style = { ...style, font: { ...style?.font, b: true } };
      // Google Sheets: <td><b>..</b></td>
      if (/<b>|<strong>|font-weight:\s*(bold|[6-9]00)/i.test(td[3])) style = { ...style, font: { ...style?.font, b: true } };
      row[c] = text;
      srow[c] = style;
      // Spans from the clipboard are capped: colspan=999999999 must not build a billion blanks.
      const cs = Math.min(1000, Math.max(1, +(/colspan="?(\d+)/.exec(attrs)?.[1] ?? 1) || 1));
      const rs0 = Math.min(1000, Math.max(1, +(/rowspan="?(\d+)/.exec(attrs)?.[1] ?? 1) || 1));
      const rs = cs * rs0 > 10_000 ? Math.max(1, Math.floor(10_000 / cs)) : rs0;
      for (let i = 0; i < rs; i++) for (let j = 0; j < cs; j++) if (i || j) spans.set(`${r + i}:${c + j}`, true);
      c++;
    }
    while (spans.has(`${r}:${c}`)) { row[c] = ''; c++; }
    grid.push(Array.from(row, (x) => x ?? ''));
    styles.push(srow);
    r++;
  }
  return grid.length ? { grid, styles } : null;
}

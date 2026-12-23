/**
 * Canvas drawing of the grid. Only visible cells are drawn, so the cost
 * per frame does not depend on the sheet size (100k rows x 1k columns).
 * Four panes: frozen corner, frozen rows, frozen columns, scrolled area.
 */
import type { RangePos } from '../model/a1';
import { colName } from '../model/a1';
import type { CellStyle } from '../model/types';
import type { SheetsController } from './controller';
import { CELL_BOOL, CELL_ERROR, CELL_NUMBER } from '../engine/engine';
import { printLayout } from './print';

/** Default chip colours (Google style), by item index. */
export const CHIP_COLORS = ['#DCFCE7', '#DBEAFE', '#FEF3C7', '#FCE7F3', '#E0E7FF', '#FFEDD5', '#CFFAFE', '#F4F4F5'];
export const COMMENT_MARK = '#F59E0B';
export const NOTE_MARK = '#DC2626';

export interface Theme {
  accent: string;
  accentTint: string;
  accentSoft: string;
  grid: string;
  headerBg: string;
  headerText: string;
  headerBorder: string;
  cell: string;
  text: string;
  frozenLine: string;
  font: string;
}

export interface DrawView {
  w: number;
  h: number;
  dpr: number;
  scrollX: number;
  scrollY: number;
  theme: Theme;
  fillPreview?: RangePos | null;
  resizeGuide?: { kind: 'col' | 'row'; pos: number } | null;
}

export const HEAD_H = 24;

/** Shortest time until a remote name label must disappear (for a redraw timer). */
export const labelTimer = { next: Infinity };

const measureCache = new Map<string, number>();
function measure(ctx: CanvasRenderingContext2D, font: string, text: string): number {
  const k = font + '\u0000' + text;
  let w = measureCache.get(k);
  if (w === undefined) {
    if (measureCache.size > 20000) measureCache.clear();
    w = ctx.measureText(text).width;
    measureCache.set(k, w);
  }
  return w;
}

function fontFor(st: CellStyle, base: string, bold?: boolean, zoom = 1): string {
  const px = Math.round((((st.font?.sz ?? 11) * 13) / 11) * zoom);
  const weight = st.font?.b || bold ? '600 ' : '';
  const italic = st.font?.i ? 'italic ' : '';
  const fam = st.font?.name ? `"${st.font.name}", ${base}` : base;
  return `${italic}${weight}${px}px ${fam}`;
}

/** Color from a number format section like [Red] for negative numbers. */
function formatColor(fmt: string | undefined, negative: boolean): string | undefined {
  if (!fmt || !fmt.includes('[')) return undefined;
  const parts = fmt.split(';');
  const sec = negative && parts.length > 1 ? parts[1] : parts[0];
  const m = /\[(Red|Rot|Blue|Blau|Green|Grün|Magenta|Cyan|Yellow|Gelb)\]/i.exec(sec);
  if (!m) return undefined;
  const map: Record<string, string> = { red: '#dc2626', rot: '#dc2626', blue: '#2563eb', blau: '#2563eb', green: '#16a34a', 'grün': '#16a34a', magenta: '#c026d3', cyan: '#0891b2', yellow: '#ca8a04', gelb: '#ca8a04' };
  return map[m[1].toLowerCase()];
}

interface Pane { x0: number; y0: number; x1: number; y1: number; offX: number; offY: number; r0: number; r1: number; c0: number; c1: number }

export function drawGrid(ctx: CanvasRenderingContext2D, ctl: SheetsController, v: DrawView): number {
  const t0 = performance.now();
  labelTimer.next = Infinity;
  const { rows, cols } = ctl.layout();
  const fz = ctl.frozen();
  const headW = ctl.headerWidth();
  const HEAD_H = ctl.headH();
  const th = v.theme;
  ctx.setTransform(v.dpr, 0, 0, v.dpr, 0, 0);
  ctx.fillStyle = th.cell;
  ctx.fillRect(0, 0, v.w, v.h);

  const fr = Math.min(fz.rows, rows.count), fc = Math.min(fz.cols, cols.count);
  const fw = cols.pos(fc), fh = rows.pos(fr);
  const panes: Pane[] = [];
  const mainX0 = headW + fw, mainY0 = HEAD_H + fh;
  const visCols = (offX: number, x0: number, x1: number, lo: number, hi: number) => {
    const a = Math.max(lo, cols.indexAt(x0 - headW + offX));
    const b = Math.min(hi, cols.indexAt(x1 - headW + offX));
    return [a, b];
  };
  const visRows = (offY: number, y0: number, y1: number, lo: number, hi: number) => {
    const a = Math.max(lo, rows.indexAt(y0 - HEAD_H + offY));
    const b = Math.min(hi, rows.indexAt(y1 - HEAD_H + offY));
    return [a, b];
  };
  const addPane = (x0: number, y0: number, x1: number, y1: number, offX: number, offY: number, rlo: number, rhi: number, clo: number, chi: number) => {
    if (x1 <= x0 || y1 <= y0 || rhi < rlo || chi < clo) return;
    const [c0, c1] = visCols(offX, x0, x1, clo, chi);
    const [r0, r1] = visRows(offY, y0, y1, rlo, rhi);
    panes.push({ x0, y0, x1, y1, offX, offY, r0, r1, c0, c1 });
  };
  const lastR = rows.count - 1, lastC = cols.count - 1;
  addPane(mainX0, mainY0, v.w, v.h, v.scrollX, v.scrollY, fr, lastR, fc, lastC);
  if (fr) addPane(mainX0, HEAD_H, v.w, mainY0, v.scrollX, 0, 0, fr - 1, fc, lastC);
  if (fc) addPane(headW, mainY0, mainX0, v.h, 0, v.scrollY, fr, lastR, 0, fc - 1);
  if (fr && fc) addPane(headW, HEAD_H, mainX0, mainY0, 0, 0, 0, fr - 1, 0, fc - 1);

  for (const p of panes) drawPane(ctx, ctl, v, p, headW, HEAD_H);

  // Frozen lines
  if (fr) { ctx.fillStyle = th.frozenLine; ctx.fillRect(headW, mainY0 - 1, v.w - headW, 2); }
  if (fc) { ctx.fillStyle = th.frozenLine; ctx.fillRect(mainX0 - 1, HEAD_H, 2, v.h - HEAD_H); }

  drawHeaders(ctx, ctl, v, panes, headW, HEAD_H);
  drawGutters(ctx, ctl, v, panes, headW, HEAD_H);

  if (v.resizeGuide) {
    ctx.fillStyle = th.accent;
    if (v.resizeGuide.kind === 'col') ctx.fillRect(v.resizeGuide.pos - 1, 0, 2, v.h);
    else ctx.fillRect(0, v.resizeGuide.pos - 1, v.w, 2);
  }
  return performance.now() - t0;
}

function drawPane(ctx: CanvasRenderingContext2D, ctl: SheetsController, v: DrawView, p: Pane, headW: number, HEAD_H: number) {
  const { rows, cols } = ctl.layout();
  const zoom = ctl.zoom;
  const th = v.theme;
  const sid = ctl.sid;
  const wb = ctl.wb, engine = ctl.engine;
  const X = (c: number) => headW + cols.pos(c) - p.offX;
  const Y = (r: number) => HEAD_H + rows.pos(r) - p.offY;
  ctx.save();
  ctx.beginPath();
  ctx.rect(p.x0, p.y0, p.x1 - p.x0, p.y1 - p.y0);
  ctx.clip();

  // Grid lines (can be hidden per sheet)
  const gridOn = ctl.ops.sheetFlag(sid, 'gridlines');
  ctx.fillStyle = th.grid;
  if (gridOn) {
    for (let c = p.c0; c <= p.c1 + 1; c++) {
      if (c <= p.c1 && cols.size(c) === 0) continue;
      const x = Math.round(X(c)) - 1;
      ctx.fillRect(x, p.y0, 1, p.y1 - p.y0);
    }
    for (let r = p.r0; r <= p.r1 + 1; r++) {
      if (r <= p.r1 && rows.size(r) === 0) continue;
      const y = Math.round(Y(r)) - 1;
      ctx.fillRect(p.x0, y, p.x1 - p.x0, 1);
    }
  }
  const bands = wb.bands(sid).size ? ctl.ops.bandAreas(sid) : null;
  const hasVirtual = engine.spillList(sid).length > 0 || wb.pivots(sid).size > 0;
  const notes = wb.notes(sid), links = wb.links(sid), sparks = wb.sparklines(sid);
  const commentKeys = new Set<string>();
  for (const c of wb.comments(sid).values()) if (!wb.commentState(sid).get(c.id)?.resolved) commentKeys.add(c.row + ':' + c.col);
  const hasDv = wb.validation(sid).size > 0;
  const marks: { x: number; y: number; w: number; h: number; kind: 'comment' | 'note' | 'invalid' }[] = [];
  const checks: { x: number; y: number; w: number; h: number; on: boolean }[] = [];
  const chips: { x: number; y: number; w: number; h: number; text: string; color: string }[] = [];
  const sparkJobs: { x: number; y: number; w: number; h: number; key: string }[] = [];

  const merges = ctl.wb.merges(sid).size ? ctl.ops.mergedAreas(sid).filter((m) => m.r1 >= p.r0 && m.r0 <= p.r1 && m.c1 >= p.c0 && m.c0 <= p.c1) : [];
  const inMerge = (r: number, c: number) => merges.find((m) => r >= m.r0 && r <= m.r1 && c >= m.c0 && c <= m.c1);
  const hasCf = ctl.cf.has(sid);
  const order = wb.order(sid);
  const cellsMap = wb.cells(sid), fmtMap = wb.fmt(sid);
  const baseFont = th.font;

  interface TextJob { x: number; y: number; w: number; h: number; text: string; st: CellStyle; type: number; color?: string; bold?: boolean; row: number; col: number }
  const jobs: TextJob[] = [];
  const borders: { x: number; y: number; w: number; h: number; st: CellStyle }[] = [];

  const cellJob = (r: number, c: number, x: number, y: number, w: number, h: number) => {
    const key = order.rowIds[r] + ':' + order.colIds[c];
    const stId = fmtMap.get(key);
    let st: CellStyle = (stId && wb.styles.get(stId)) || {};
    const val = cellsMap.get(key);
    const virt = (val === undefined || val === '') && hasVirtual ? engine.virtualAt(sid, r, c) : undefined;
    if (virt?.hint === 'h' || virt?.hint === 't') st = { ...st, font: { ...st.font, b: true } };
    const eff = hasCf ? ctl.cf.effect(sid, r, c) : null;
    const fill = eff?.fill ?? st.fill ?? (virt?.hint === 'h' ? th.accentTint : undefined) ?? (bands ? ctl.ops.bandFill(sid, r, c, bands) : undefined);
    if (fill) { ctx.fillStyle = fill; ctx.fillRect(x - 1, y - 1, w + 1, h + 1); }
    if (virt?.hint === 't') { ctx.fillStyle = th.text; ctx.fillRect(x - 1, y - 1, w + 1, 1); }
    if (eff?.bar) {
      ctx.fillStyle = eff.bar.color + '99';
      ctx.fillRect(x + 2, y + 3, Math.max(0, (w - 4) * eff.bar.frac), h - 7);
    }
    if (st.border) borders.push({ x, y, w, h, st });
    if (commentKeys.size && commentKeys.has(key)) marks.push({ x, y, w, h, kind: 'comment' });
    else if (notes.size && notes.has(key)) marks.push({ x, y, w, h, kind: 'note' });
    if (sparks.size && sparks.has(key)) sparkJobs.push({ x, y, w, h, key });
    const dv = hasDv && (val !== undefined || virt) ? ctl.ops.validationAt(sid, r, c) : undefined;
    if (dv?.kind === 'checkbox' && !ctl.showFormulas) { checks.push({ x, y, w, h, on: engine.raw(sid, r, c) === true }); return; }
    if ((val === undefined || val === '') && !virt) return;
    let text = engine.formatted(sid, r, c);
    let type = engine.cellType(sid, r, c);
    if (ctl.showFormulas && typeof val === 'object' && val && 'f' in val) { text = ctl.ops.editText(sid, r, c); type = 2; }
    if (!text) return;
    if (dv && !dv.strict && ctl.ops.isInvalid(sid, r, c)) marks.push({ x, y, w, h, kind: 'invalid' });
    if (dv?.kind === 'list' && dv.display === 'chip') {
      const items = ctl.ops.validationItems(sid, dv);
      const i = items.findIndex((it) => it.toLowerCase() === text.toLowerCase());
      chips.push({ x, y, w, h, text, color: dv.colors?.[text] ?? (i >= 0 ? CHIP_COLORS[i % CHIP_COLORS.length] : '#F4F4F5') });
      return;
    }
    const link = links.size ? links.get(key) : undefined;
    jobs.push({ x, y, w, h, text, st: link ? { ...st, font: { ...st.font, u: true, color: st.font?.color ?? '#2563eb' } } : st, type, color: eff?.color, bold: eff?.bold, row: r, col: c });
  };

  for (let r = p.r0; r <= p.r1; r++) {
    const h = rows.size(r);
    if (!h) continue;
    const y = Y(r);
    for (let c = p.c0; c <= p.c1; c++) {
      const w = cols.size(c);
      if (!w) continue;
      if (merges.length && inMerge(r, c)) continue;
      cellJob(r, c, X(c), y, w - 1, h - 1);
    }
  }
  for (const m of merges) {
    const x = X(m.c0), y = Y(m.r0);
    const w = cols.pos(m.c1 + 1) - cols.pos(m.c0) - 1, h = rows.pos(m.r1 + 1) - rows.pos(m.r0) - 1;
    ctx.fillStyle = th.cell;
    ctx.fillRect(x - 1, y - 1, w + 1, h + 1);
    ctx.fillStyle = th.grid;
    ctx.fillRect(x - 1, y - 1, w + 2, 1); ctx.fillRect(x - 1, y + h, w + 2, 1);
    ctx.fillRect(x - 1, y - 1, 1, h + 2); ctx.fillRect(x + w, y - 1, 1, h + 2);
    cellJob(m.r0, m.c0, x, y, w, h);
  }

  // Text
  ctx.textBaseline = 'middle';
  for (const j of jobs) {
    const font = fontFor(j.st, baseFont, j.bold, zoom);
    ctx.font = font;
    const isNum = j.type === CELL_NUMBER;
    let align = j.st.align?.h ?? (isNum ? 'right' : j.type === CELL_BOOL || j.type === CELL_ERROR ? 'center' : 'left');
    const pad = (6 + (j.st.align?.indent ?? 0) * 9) * zoom;
    let text = j.text;
    let tw = measure(ctx, font, text);
    const vAlign = j.st.align?.v ?? 'middle';
    const raw = isNum && j.st.numFmt?.includes('[') ? engine.raw(sid, j.row, j.col) : null;
    ctx.fillStyle = j.color ?? formatColor(j.st.numFmt, typeof raw === 'number' && raw < 0) ?? j.st.font?.color ?? th.text;
    const fontPx = Math.round((((j.st.font?.sz ?? 11) * 13) / 11) * zoom);
    if (j.st.rotate && !j.st.align?.wrap) {
      ctx.save();
      ctx.beginPath(); ctx.rect(j.x, j.y, j.w, j.h); ctx.clip();
      ctx.translate(j.x + j.w / 2, j.y + j.h / 2);
      ctx.rotate((-j.st.rotate * Math.PI) / 180);
      ctx.textAlign = 'center';
      ctx.fillText(text, 0, 0.5);
      ctx.restore();
      continue;
    }
    if (j.st.align?.wrap && !isNum) {
      const lines = wrapText(ctx, font, text, j.w - pad * 2);
      const lh = Math.round(fontPx * 1.3);
      const total = lines.length * lh;
      let y = vAlign === 'top' ? j.y + 4 + lh / 2 : vAlign === 'bottom' ? j.y + j.h - total - 2 + lh / 2 : j.y + (j.h - total) / 2 + lh / 2;
      ctx.save();
      ctx.beginPath(); ctx.rect(j.x, j.y, j.w, j.h); ctx.clip();
      for (const line of lines) {
        const lw = measure(ctx, font, line);
        const x = align === 'right' ? j.x + j.w - pad - lw : align === 'center' ? j.x + (j.w - lw) / 2 : j.x + pad;
        ctx.fillText(line, x, y);
        decorate(ctx, j.st, x, y, lw, fontPx);
        y += lh;
      }
      ctx.restore();
      continue;
    }
    // Numbers that do not fit show #### (Excel).
    if (isNum && tw > j.w - 4 && !/E[+-]/.test(text)) {
      const hw = measure(ctx, font, '#');
      text = '#'.repeat(Math.max(1, Math.floor((j.w - 4) / hw)));
      tw = measure(ctx, font, text);
      align = 'center';
    }
    const y = vAlign === 'top' ? j.y + 4 + fontPx / 2 : vAlign === 'bottom' ? j.y + j.h - 4 - fontPx / 2 : j.y + j.h / 2 + 0.5;
    // Text overflows into empty neighbors to the right (left aligned).
    let clipW = j.w;
    if (!isNum && align === 'left' && tw + pad > j.w) {
      let c = j.col + 1;
      while (c <= cols.count - 1 && clipW < tw + pad + 2) {
        const v2 = wb.getCell(sid, j.row, c);
        if ((v2 !== undefined && v2 !== '') || ctl.mergeAt(j.row, c) || (hasVirtual && engine.virtualAt(sid, j.row, c))) break;
        clipW += cols.size(c);
        c++;
      }
      if (clipW > j.w) {
        // cover the grid lines under the overflow
        ctx.fillStyle = th.cell;
        ctx.fillRect(j.x + j.w - 1, j.y, Math.min(clipW - j.w, tw + pad - j.w + 2), j.h);
        ctx.fillStyle = j.color ?? j.st.font?.color ?? th.text;
      }
    }
    const x = align === 'right' ? j.x + j.w - pad - tw : align === 'center' ? j.x + (j.w - tw) / 2 : j.x + pad;
    const needClip = tw + pad * (align === 'center' ? 0 : 1) > clipW || align === 'center' && tw > j.w;
    if (needClip) { ctx.save(); ctx.beginPath(); ctx.rect(j.x, j.y, clipW, j.h); ctx.clip(); }
    ctx.fillText(text, x, y);
    decorate(ctx, j.st, x, y, tw, fontPx);
    if (needClip) ctx.restore();
  }

  // Cell borders (from styles)
  for (const b of borders) {
    const bd = b.st.border!;
    const side = (s: NonNullable<CellStyle['border']>['t'], x: number, y: number, w: number, h: number, horiz: boolean) => {
      if (!s) return;
      const wpx = s.style === 'medium' ? 2 : s.style === 'thick' ? 3 : s.style === 'double' ? 3 : 1;
      ctx.fillStyle = s.color ?? '#000000';
      if (s.style === 'dashed' || s.style === 'dotted') {
        const dash = s.style === 'dashed' ? 4 : 1;
        for (let k = 0; k < (horiz ? w : h); k += dash * 2) {
          if (horiz) ctx.fillRect(x + k, y, Math.min(dash, w - k), 1); else ctx.fillRect(x, y + k, 1, Math.min(dash, h - k));
        }
        return;
      }
      if (horiz) ctx.fillRect(x, y - (wpx >> 1), w, wpx); else ctx.fillRect(x - (wpx >> 1), y, wpx, h);
    };
    side(bd.t, b.x - 1, b.y - 1, b.w + 2, 0, true);
    side(bd.b, b.x - 1, b.y + b.h, b.w + 2, 0, true);
    side(bd.l, b.x - 1, b.y - 1, 0, b.h + 2, false);
    side(bd.r, b.x + b.w, b.y - 1, 0, b.h + 2, false);
  }

  // Checkboxes (data validation kind checkbox), drawn as boxes, not glyphs.
  for (const b of checks) {
    const sz = Math.round(14 * zoom);
    const bx = Math.round(b.x + (b.w - sz) / 2) + 0.5, by = Math.round(b.y + (b.h - sz) / 2) + 0.5;
    ctx.lineWidth = 1;
    ctx.fillStyle = b.on ? th.accent : th.cell;
    ctx.strokeStyle = b.on ? th.accent : '#71717a';
    roundRect(ctx, bx, by, sz - 1, sz - 1, 3 * zoom);
    ctx.fill(); ctx.stroke();
    if (b.on) {
      ctx.strokeStyle = '#ffffff'; ctx.lineWidth = 2 * zoom;
      ctx.beginPath(); ctx.moveTo(bx + sz * 0.24, by + sz * 0.52); ctx.lineTo(bx + sz * 0.42, by + sz * 0.7); ctx.lineTo(bx + sz * 0.76, by + sz * 0.3); ctx.stroke();
      ctx.lineWidth = 1;
    }
  }
  // Dropdown chips (Google style): rounded pill, text, chevron drawn as a path.
  for (const c of chips) {
    ctx.font = `500 ${Math.round(12 * zoom)}px ${baseFont}`;
    const tw = measure(ctx, ctx.font, c.text);
    const ph = Math.min(c.h - 6, Math.round(20 * zoom));
    const pw = Math.min(c.w - 8, tw + 26 * zoom);
    const px = c.x + 4, py = c.y + (c.h - ph) / 2;
    ctx.fillStyle = c.color;
    roundRect(ctx, px, py, pw, ph, ph / 2);
    ctx.fill();
    ctx.save();
    ctx.beginPath(); ctx.rect(px, py, pw - 16 * zoom, ph); ctx.clip();
    ctx.fillStyle = '#27272a'; ctx.textBaseline = 'middle';
    ctx.fillText(c.text, px + 8 * zoom, py + ph / 2 + 0.5);
    ctx.restore();
    ctx.strokeStyle = '#52525b'; ctx.lineWidth = 1.25;
    const cx = px + pw - 10 * zoom, cy = py + ph / 2;
    ctx.beginPath(); ctx.moveTo(cx - 3 * zoom, cy - 1.5 * zoom); ctx.lineTo(cx, cy + 1.5 * zoom); ctx.lineTo(cx + 3 * zoom, cy - 1.5 * zoom); ctx.stroke();
    ctx.lineWidth = 1;
  }
  // Sparklines
  for (const sj of sparkJobs) {
    const spec = sparks.get(sj.key);
    if (!spec) continue;
    const vals = ctl.ops.sparklineValues(spec);
    const nums = vals.filter((x): x is number => x !== null);
    if (!nums.length) continue;
    const pad = 3 * zoom;
    const x0 = sj.x + pad, y0 = sj.y + pad, w = sj.w - 2 * pad, h = sj.h - 2 * pad;
    const min = Math.min(0, ...nums), max = Math.max(0, ...nums);
    const color = spec.color ?? th.accent;
    const yOf = (v: number) => y0 + h - ((v - min) / (max - min || 1)) * h;
    if (spec.type === 'line') {
      const lo = Math.min(...nums), hi = Math.max(...nums);
      const yl = (v: number) => y0 + h - ((v - lo) / (hi - lo || 1)) * h;
      ctx.strokeStyle = color; ctx.lineWidth = 1.5;
      ctx.beginPath();
      let first = true;
      vals.forEach((v, i) => { if (v === null) return; const x = x0 + (vals.length > 1 ? (i / (vals.length - 1)) * w : w / 2); if (first) { ctx.moveTo(x, yl(v)); first = false; } else ctx.lineTo(x, yl(v)); });
      ctx.stroke();
      ctx.lineWidth = 1;
    } else {
      const bw = w / vals.length;
      vals.forEach((v, i) => {
        if (v === null) return;
        ctx.fillStyle = v < 0 ? '#dc2626' : color;
        if (spec.type === 'winloss') { const mid = y0 + h / 2; ctx.fillRect(x0 + i * bw + 1, v >= 0 ? y0 + 1 : mid + 1, Math.max(1, bw - 2), h / 2 - 2); }
        else { const yz = yOf(0), yv = yOf(v); ctx.fillRect(x0 + i * bw + 1, Math.min(yz, yv), Math.max(1, bw - 2), Math.max(1, Math.abs(yz - yv))); }
      });
    }
  }
  // Corner marks: comment (amber), note (red), invalid value (red, left).
  for (const m of marks) {
    const s2 = Math.round(7 * Math.max(0.8, zoom));
    ctx.fillStyle = m.kind === 'comment' ? COMMENT_MARK : NOTE_MARK;
    ctx.beginPath();
    if (m.kind === 'invalid') { ctx.moveTo(m.x, m.y); ctx.lineTo(m.x + s2, m.y); ctx.lineTo(m.x, m.y + s2); }
    else { ctx.moveTo(m.x + m.w - s2, m.y); ctx.lineTo(m.x + m.w, m.y); ctx.lineTo(m.x + m.w, m.y + s2); }
    ctx.closePath(); ctx.fill();
  }

  drawOverlays(ctx, ctl, v, X, Y, p);
  ctx.restore();
}

function decorate(ctx: CanvasRenderingContext2D, st: CellStyle, x: number, y: number, w: number, px: number) {
  if (st.font?.u) ctx.fillRect(x, Math.round(y + px / 2), w, 1);
  if (st.font?.s) ctx.fillRect(x, Math.round(y), w, 1);
}

function wrapText(ctx: CanvasRenderingContext2D, font: string, text: string, max: number): string[] {
  const out: string[] = [];
  for (const para of text.split('\n')) {
    let line = '';
    for (const word of para.split(/(\s+)/)) {
      const test = line + word;
      if (line && measure(ctx, font, test) > max) { out.push(line.trimEnd()); line = word.trimStart(); }
      else line = test;
    }
    out.push(line);
  }
  return out;
}

function rectOf(r: RangePos, X: (c: number) => number, Y: (r: number) => number) {
  const x = X(r.c0) - 1, y = Y(r.r0) - 1;
  return { x, y, w: X(r.c1 + 1) - 1 - x, h: Y(r.r1 + 1) - 1 - y };
}

function strokeRect(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, color: string, lw: number, dash?: number[]) {
  ctx.save();
  ctx.strokeStyle = color;
  ctx.lineWidth = lw;
  if (dash) ctx.setLineDash(dash);
  ctx.strokeRect(x + lw / 2 - (lw > 1 ? 0.5 : 0), y + lw / 2 - (lw > 1 ? 0.5 : 0), w - lw + (lw > 1 ? 1 : 0), h - lw + (lw > 1 ? 1 : 0));
  ctx.restore();
}

function drawOverlays(ctx: CanvasRenderingContext2D, ctl: SheetsController, v: DrawView, X: (c: number) => number, Y: (r: number) => number, p: Pane) {
  const th = v.theme;
  const visible = (r: RangePos) => r.r1 >= p.r0 && r.r0 <= p.r1 && r.c1 >= p.c0 && r.c0 <= p.c1;
  const HEAD_H = ctl.headH();
  const sid0 = ctl.sid;

  // Ranges this user may not change: light hatch (Google "geschützte Bereiche").
  if (ctl.wb.protection(sid0).size) {
    for (const pr of ctl.wb.protection(sid0).values()) {
      if (!pr.range || pr.owner === ctl.user.id || pr.editors.includes(ctl.user.id)) continue;
      const q0 = ctl.wb.fromIdRange(sid0, pr.range);
      if (!q0 || !visible(q0)) continue;
      const q = rectOf(q0, X, Y);
      ctx.save();
      ctx.beginPath(); ctx.rect(q.x, q.y, q.w, q.h); ctx.clip();
      ctx.strokeStyle = '#a1a1aa55'; ctx.lineWidth = 1;
      for (let k = -q.h; k < q.w; k += 8) { ctx.beginPath(); ctx.moveTo(q.x + k, q.y + q.h); ctx.lineTo(q.x + k + q.h, q.y); ctx.stroke(); }
      ctx.restore();
    }
  }

  // Page breaks (view mode "Seitenlayout"): dashed lines and page numbers.
  if (ctl.viewMode === 'page') {
    const L = printLayout(ctl, sid0);
    if (L) {
      ctx.save();
      ctx.strokeStyle = '#2563eb'; ctx.lineWidth = 1.5; ctx.setLineDash([6, 4]);
      const a = L.area;
      const q = rectOf(a, X, Y);
      ctx.strokeRect(q.x + 0.5, q.y + 0.5, q.w, q.h);
      for (const c of L.colBreaks.slice(1)) { const x = X(c) - 1; ctx.beginPath(); ctx.moveTo(x, q.y); ctx.lineTo(x, q.y + q.h); ctx.stroke(); }
      for (const r of L.rowBreaks.slice(1)) { const y = Y(r) - 1; ctx.beginPath(); ctx.moveTo(q.x, y); ctx.lineTo(q.x + q.w, y); ctx.stroke(); }
      ctx.setLineDash([]);
      ctx.font = `600 ${Math.round(28 * ctl.zoom)}px ${th.font}`;
      ctx.fillStyle = '#a1a1aa66'; ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
      L.pages.forEach((pg, i) => {
        const pr = rectOf({ r0: pg.rows[0], c0: pg.cols[0], r1: pg.rows[1], c1: pg.cols[1] }, X, Y);
        ctx.fillText(`Seite ${i + 1}`, pr.x + pr.w / 2, pr.y + Math.min(pr.h / 2, 120));
      });
      ctx.textAlign = 'left';
      ctx.restore();
    }
  }

  // Spill range and pivot table of the active cell: thin blue frame (Excel).
  {
    const a = ctl.sel.active;
    const sp = ctl.engine.spillAt(sid0, a.row, a.col);
    const pv = (ctl.engine.pivotAreas.get(sid0) ?? []).find((x) => a.row >= x.r0 && a.row <= x.r1 && a.col >= x.c0 && a.col <= x.c1);
    const area = sp ? { r0: sp.row, c0: sp.col, r1: sp.row + sp.h - 1, c1: sp.col + sp.w - 1 } : pv ? { r0: pv.r0, c0: pv.c0, r1: pv.r1, c1: pv.c1 } : null;
    if (area && visible(area)) { const q = rectOf(area, X, Y); strokeRect(ctx, q.x, q.y, q.w + 1, q.h + 1, '#2563eb', 1); }
  }

  // Filter buttons and validation arrows
  const filt = ctl.ops.filterRange(ctl.sid);
  if (filt && filt.r0 >= p.r0 && filt.r0 <= p.r1) {
    const fmap = ctl.wb.filter(ctl.sid);
    const o = ctl.wb.order(ctl.sid);
    for (let c = Math.max(filt.c0, p.c0); c <= Math.min(filt.c1, p.c1); c++) {
      const x = X(c + 1) - 20, y = Y(filt.r0) + (ctl.layout().rows.size(filt.r0) - 18) / 2;
      const active = fmap.has('c:' + o.colIds[c]);
      ctx.fillStyle = active ? th.accentSoft : '#ffffff';
      ctx.fillRect(x, y, 16, 16);
      ctx.strokeStyle = active ? th.accent : th.grid; ctx.lineWidth = 1;
      ctx.strokeRect(x + 0.5, y + 0.5, 15, 15);
      ctx.strokeStyle = active ? th.accent : '#52525b';
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      if (active) { // funnel
        ctx.moveTo(x + 4, y + 5); ctx.lineTo(x + 12, y + 5); ctx.lineTo(x + 9, y + 9); ctx.lineTo(x + 9, y + 12); ctx.lineTo(x + 7, y + 11); ctx.lineTo(x + 7, y + 9); ctx.closePath();
      } else { ctx.moveTo(x + 5, y + 7); ctx.lineTo(x + 8, y + 10); ctx.lineTo(x + 11, y + 7); }
      ctx.stroke();
    }
  }

  // Formula references while editing
  for (const ref of ctl.editRefs()) {
    if (ref.sid !== ctl.sid || !visible(ref.range)) continue;
    const q = rectOf(ref.range, X, Y);
    ctx.fillStyle = ref.color + '14';
    ctx.fillRect(q.x, q.y, q.w, q.h);
    strokeRect(ctx, q.x, q.y, q.w + 1, q.h + 1, ref.color, 2);
  }

  // Remote users
  for (const rp of ctl.remotePresence()) {
    for (const r of rp.ranges) {
      if (!visible(r)) continue;
      const q = rectOf(r, X, Y);
      if (r.r1 > r.r0 || r.c1 > r.c0) { ctx.fillStyle = rp.user.color + '14'; ctx.fillRect(q.x, q.y, q.w, q.h); }
      strokeRect(ctx, q.x, q.y, q.w + 1, q.h + 1, rp.user.color, 2);
    }
    if (rp.active && visible({ r0: rp.active.row, r1: rp.active.row, c0: rp.active.col, c1: rp.active.col })) {
      const m = ctl.mergeAt(rp.active.row, rp.active.col) ?? { r0: rp.active.row, c0: rp.active.col, r1: rp.active.row, c1: rp.active.col };
      const q = rectOf(m, X, Y);
      strokeRect(ctx, q.x, q.y, q.w + 1, q.h + 1, rp.user.color, 2);
      // Name label: shown for a few seconds after the user moves (like Google Sheets).
      if (rp.labelMs <= 0) continue;
      labelTimer.next = Math.min(labelTimer.next, rp.labelMs);
      ctx.font = `500 11px ${th.font}`;
      const label = rp.user.name + (rp.editing ? ' (bearbeitet)' : '');
      const lw = ctx.measureText(label).width + 10;
      // Above the cell, or below it when there is no room (first row).
      const lx = Math.max(p.x0, q.x + q.w + 1 - lw);
      const ly = q.y - 17 >= p.y0 ? q.y - 17 : q.y + q.h + 1;
      ctx.fillStyle = rp.user.color;
      roundRect(ctx, lx, ly, lw, 17, 3);
      ctx.fill();
      ctx.fillStyle = '#ffffff';
      ctx.textBaseline = 'middle';
      ctx.fillText(label, lx + 5, ly + 9);
    }
  }

  // Own selection
  const sel = ctl.sel;
  const editing = !!ctl.edit;
  const last = sel.ranges.length - 1;
  sel.ranges.forEach((r, i) => {
    if (!visible(r)) return;
    const q = rectOf(r, X, Y);
    const multi = r.r1 > r.r0 || r.c1 > r.c0;
    if (multi || sel.ranges.length > 1) {
      ctx.fillStyle = th.accentTint;
      ctx.fillRect(q.x, q.y, q.w, q.h);
      const dvAct = ctl.ops.validationAt(ctl.sid, sel.active.row, sel.active.col);
      if (i === last && dvAct?.kind !== 'checkbox' && dvAct?.display !== 'chip') {
        // the active cell stays white
        const am = ctl.mergeAt(sel.active.row, sel.active.col) ?? { r0: sel.active.row, c0: sel.active.col, r1: sel.active.row, c1: sel.active.col };
        const a = rectOf(am, X, Y);
        ctx.fillStyle = th.cell;
        ctx.fillRect(a.x + 1, a.y + 1, a.w - 1, a.h - 1);
        // redraw its text is not needed: the tint is light; we keep the cell look by drawing again below
      }
    }
    if (i === last || !multi) strokeRect(ctx, q.x, q.y, q.w + 1, q.h + 1, th.accent, i === last ? 2 : 1);
  });
  // Re-draw the active cell's text over the white box (multi selection).
  if (sel.ranges.length > 1 || sel.ranges[last].r1 > sel.ranges[last].r0 || sel.ranges[last].c1 > sel.ranges[last].c0) {
    const a = sel.active;
    if (a.row >= p.r0 && a.row <= p.r1 && a.col >= p.c0 && a.col <= p.c1) {
      const am = ctl.mergeAt(a.row, a.col) ?? { r0: a.row, c0: a.col, r1: a.row, c1: a.col };
      const q = rectOf(am, X, Y);
      const dvA = ctl.ops.validationAt(ctl.sid, a.row, a.col);
      const text = dvA?.kind === 'checkbox' || dvA?.display === 'chip' ? '' : ctl.engine.formatted(ctl.sid, a.row, a.col);
      if (text) {
        const st = ctl.wb.getStyle(ctl.sid, a.row, a.col);
        ctx.save();
        ctx.beginPath(); ctx.rect(q.x + 1, q.y + 1, q.w - 1, q.h - 1); ctx.clip();
        if (st.fill) { ctx.fillStyle = st.fill; ctx.fillRect(q.x + 1, q.y + 1, q.w - 1, q.h - 1); }
        const font = fontFor(st, th.font, false, ctl.zoom);
        ctx.font = font;
        ctx.textBaseline = 'middle';
        ctx.fillStyle = st.font?.color ?? th.text;
        const type = ctl.engine.cellType(ctl.sid, a.row, a.col);
        const align = st.align?.h ?? (type === CELL_NUMBER ? 'right' : type === CELL_BOOL || type === CELL_ERROR ? 'center' : 'left');
        const tw = measure(ctx, font, text);
        const x = align === 'right' ? q.x + q.w - 6 - tw : align === 'center' ? q.x + (q.w - tw) / 2 : q.x + 7;
        ctx.fillText(text, x, q.y + 1 + (q.h - 1) / 2 + 0.5);
        ctx.restore();
      }
    }
  }
  if (!editing && sel.ranges.length === 1 && visible(sel.ranges[0])) {
    // fill handle
    const q = rectOf(sel.ranges[0], X, Y);
    const hx = q.x + q.w - 3, hy = q.y + q.h - 3;
    ctx.fillStyle = th.cell;
    ctx.fillRect(hx - 1, hy - 1, 8, 8);
    ctx.fillStyle = th.accent;
    ctx.fillRect(hx, hy, 6, 6);
  }
  // Validation dropdown arrow on the active cell
  const dv = ctl.ops.validationAt(ctl.sid, sel.active.row, sel.active.col);
  if (dv?.kind === 'list' && !editing) {
    const a = sel.active;
    if (a.row >= p.r0 && a.row <= p.r1 && a.col >= p.c0 && a.col <= p.c1) {
      const q = rectOf({ r0: a.row, c0: a.col, r1: a.row, c1: a.col }, X, Y);
      const x = q.x + q.w + 3, y = q.y + 1;
      ctx.fillStyle = '#ffffff'; ctx.fillRect(x, y, 16, q.h - 1);
      ctx.strokeStyle = th.grid; ctx.lineWidth = 1; ctx.strokeRect(x + 0.5, y + 0.5, 15, q.h - 2);
      ctx.strokeStyle = '#52525b'; ctx.lineWidth = 1.5;
      ctx.beginPath(); const cy = y + q.h / 2 - 1; ctx.moveTo(x + 5, cy - 1); ctx.lineTo(x + 8, cy + 2); ctx.lineTo(x + 11, cy - 1); ctx.stroke();
    }
  }
  // Copy marquee
  if (ctl.marquee && ctl.marquee.sid === ctl.sid && visible(ctl.marquee.range)) {
    const q = rectOf(ctl.marquee.range, X, Y);
    strokeRect(ctx, q.x, q.y, q.w + 1, q.h + 1, th.accent, 2, [5, 3]);
  }
  if (v.fillPreview && visible(v.fillPreview)) {
    const q = rectOf(v.fillPreview, X, Y);
    strokeRect(ctx, q.x, q.y, q.w + 1, q.h + 1, '#71717a', 1, [4, 3]);
  }
  // Trace arrows (precedents / dependents), blue like Excel.
  for (const t of ctl.traces) {
    const fromHere = t.from.sid === sid0, toHere = t.to.sid === sid0;
    if (!fromHere && !toHere) continue;
    const center = (c: { row: number; col: number }) => ({ x: X(c.col) + ctl.layout().cols.size(c.col) / 2, y: Y(c.row) + ctl.layout().rows.size(c.row) / 2 });
    const b = toHere ? center(t.to) : { x: center(t.from).x + 60, y: center(t.from).y - 30 };
    const a0 = fromHere ? center(t.from) : { x: b.x - 60, y: b.y - 30 };
    ctx.save();
    ctx.strokeStyle = '#2563eb'; ctx.fillStyle = '#2563eb'; ctx.lineWidth = 1.5;
    if (!fromHere || !toHere) ctx.setLineDash([5, 3]);
    ctx.beginPath(); ctx.moveTo(a0.x, a0.y); ctx.lineTo(b.x, b.y); ctx.stroke();
    ctx.setLineDash([]);
    ctx.beginPath(); ctx.arc(a0.x, a0.y, 3, 0, Math.PI * 2); ctx.fill();
    const ang = Math.atan2(b.y - a0.y, b.x - a0.x);
    ctx.beginPath(); ctx.moveTo(b.x, b.y); ctx.lineTo(b.x - 9 * Math.cos(ang - 0.4), b.y - 9 * Math.sin(ang - 0.4)); ctx.lineTo(b.x - 9 * Math.cos(ang + 0.4), b.y - 9 * Math.sin(ang + 0.4)); ctx.closePath(); ctx.fill();
    ctx.restore();
  }
  void HEAD_H;
}

function roundRect(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) {
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

function drawHeaders(ctx: CanvasRenderingContext2D, ctl: SheetsController, v: DrawView, panes: Pane[], headW: number, HEAD_H: number) {
  if (!ctl.ops.sheetFlag(ctl.sid, 'headings')) return;
  const { rows, cols } = ctl.layout();
  const th = v.theme;
  const gx = ctl.gutter().x, gy = ctl.gutter().y;
  const sel = ctl.sel.ranges;
  const colSel = (c: number) => sel.some((r) => c >= r.c0 && c <= r.c1);
  const rowSel = (r: number) => sel.some((x) => r >= x.r0 && r <= x.r1);
  const fullCol = (c: number) => sel.some((r) => c >= r.c0 && c <= r.c1 && r.r0 === 0 && r.r1 === rows.count - 1);
  const fullRow = (rr: number) => sel.some((r) => rr >= r.r0 && rr <= r.r1 && r.c0 === 0 && r.c1 === cols.count - 1);
  // Column header strip
  ctx.fillStyle = th.headerBg;
  ctx.fillRect(0, gy, v.w, HEAD_H - gy);
  ctx.fillRect(gx, 0, headW - gx, v.h);
  ctx.textBaseline = 'middle';
  ctx.textAlign = 'center';
  const seenCols = new Set<number>();
  const seenRows = new Set<number>();
  for (const p of panes) {
    // columns of this pane (only panes touching the top strip area by x)
    ctx.save();
    ctx.beginPath(); ctx.rect(p.x0, gy, p.x1 - p.x0, HEAD_H - gy); ctx.clip();
    for (let c = p.c0; c <= p.c1; c++) {
      if (seenCols.has(c) && p.y0 > HEAD_H) continue;
      seenCols.add(c);
      const w = cols.size(c);
      if (!w) continue;
      const x = headW + cols.pos(c) - p.offX;
      const on = colSel(c);
      if (on) { ctx.fillStyle = fullCol(c) ? th.accentSoft : th.accentTint; ctx.fillRect(x, gy, w, HEAD_H - gy); }
      ctx.fillStyle = th.headerBorder;
      ctx.fillRect(x + w - 1, gy, 1, HEAD_H - gy);
      ctx.font = `${on ? '500 ' : ''}${Math.max(8, Math.min(12, Math.round(12 * ctl.zoom)))}px ${th.font}`;
      ctx.fillStyle = on ? th.accent : th.headerText;
      ctx.fillText(colName(c), x + w / 2, gy + (HEAD_H - gy) / 2 + 0.5);
    }
    ctx.restore();
    ctx.save();
    ctx.beginPath(); ctx.rect(gx, p.y0, headW - gx, p.y1 - p.y0); ctx.clip();
    for (let r = p.r0; r <= p.r1; r++) {
      if (seenRows.has(r) && p.x0 > headW) continue;
      seenRows.add(r);
      const h = rows.size(r);
      if (!h) continue;
      const y = HEAD_H + rows.pos(r) - p.offY;
      const on = rowSel(r);
      if (on) { ctx.fillStyle = fullRow(r) ? th.accentSoft : th.accentTint; ctx.fillRect(gx, y, headW - gx, h); }
      ctx.fillStyle = th.headerBorder;
      ctx.fillRect(gx, y + h - 1, headW - gx, 1);
      ctx.font = `${on ? '500 ' : ''}${Math.max(7, Math.min(12, Math.round(12 * ctl.zoom)))}px ${th.font}`;
      ctx.fillStyle = on ? th.accent : th.headerText;
      ctx.fillText(String(r + 1), gx + (headW - gx) / 2, y + h / 2 + 0.5);
    }
    ctx.restore();
  }
  ctx.textAlign = 'left';
  // Borders of the header strips and the corner
  ctx.fillStyle = th.headerBorder;
  ctx.fillRect(gx, HEAD_H - 1, v.w - gx, 1);
  ctx.fillRect(headW - 1, gy, 1, v.h - gy);
  ctx.fillStyle = th.headerBg;
  ctx.fillRect(gx, gy, headW - 1 - gx, HEAD_H - 1 - gy);
}

/** Outline gutters: one line per group with a +/- button after its end (Excel). */
export const GUTTER_BTN = 12;
function drawGutters(ctx: CanvasRenderingContext2D, ctl: SheetsController, v: DrawView, panes: Pane[], headW: number, HEAD_H: number) {
  const g = ctl.gutter();
  if (!g.x && !g.y) return;
  const th = v.theme;
  const { rows, cols } = ctl.layout();
  ctx.fillStyle = th.headerBg;
  if (g.x) ctx.fillRect(0, 0, g.x, v.h);
  if (g.y) ctx.fillRect(0, 0, v.w, g.y);
  ctx.fillStyle = th.headerBorder;
  if (g.x) ctx.fillRect(g.x - 1, 0, 1, v.h);
  if (g.y) ctx.fillRect(0, g.y - 1, v.w, 1);
  const main = panes[0];
  const btn = (x: number, y: number, collapsed: boolean) => {
    ctx.fillStyle = th.cell; ctx.strokeStyle = th.headerText; ctx.lineWidth = 1;
    ctx.fillRect(x, y, GUTTER_BTN, GUTTER_BTN); ctx.strokeRect(x + 0.5, y + 0.5, GUTTER_BTN - 1, GUTTER_BTN - 1);
    ctx.fillStyle = th.text;
    ctx.fillRect(x + 3, y + 5.5, GUTTER_BTN - 6, 1);
    if (collapsed) ctx.fillRect(x + 5.5, y + 3, 1, GUTTER_BTN - 6);
  };
  ctx.save();
  ctx.beginPath(); ctx.rect(0, HEAD_H, g.x, v.h - HEAD_H); ctx.clip();
  for (const grp of ctl.ops.groupList(ctl.sid, 'row')) {
    const Yp = (r: number) => HEAD_H + rows.pos(r) - (r < ctl.frozen().rows ? 0 : main?.offY ?? 0);
    const x = 4 + (grp.level - 1) * 16;
    const y0 = Yp(grp.r0), y1 = Yp(grp.r1 + 1);
    if (!grp.collapsed) { ctx.fillStyle = th.headerText; ctx.fillRect(x + GUTTER_BTN / 2, y0 + 2, 1, Math.max(0, y1 - y0 - 2)); ctx.fillRect(x + GUTTER_BTN / 2, y0 + 2, 4, 1); }
    btn(x, y1 + (rows.size(grp.r1 + 1) - GUTTER_BTN) / 2, grp.collapsed);
  }
  ctx.restore();
  ctx.save();
  ctx.beginPath(); ctx.rect(headW, 0, v.w - headW, g.y); ctx.clip();
  for (const grp of ctl.ops.groupList(ctl.sid, 'col')) {
    const Xp = (c: number) => headW + cols.pos(c) - (c < ctl.frozen().cols ? 0 : main?.offX ?? 0);
    const y = 4 + (grp.level - 1) * 16;
    const x0 = Xp(grp.r0), x1 = Xp(grp.r1 + 1);
    if (!grp.collapsed) { ctx.fillStyle = th.headerText; ctx.fillRect(x0 + 2, y + GUTTER_BTN / 2, Math.max(0, x1 - x0 - 2), 1); ctx.fillRect(x0 + 2, y + GUTTER_BTN / 2, 1, 4); }
    btn(x1 + (cols.size(grp.r1 + 1) - GUTTER_BTN) / 2, y, grp.collapsed);
  }
  ctx.restore();
}

/** Reads theme colors from CSS variables (tokens of DESIGN.md). */
export function readTheme(el: HTMLElement): Theme {
  const cs = getComputedStyle(el);
  const get = (n: string, d: string) => cs.getPropertyValue(n).trim() || d;
  const accent = get('--type', '#16a34a');
  return {
    accent,
    accentTint: hexA(accent, 0.12),
    accentSoft: hexA(accent, 0.18),
    grid: get('--page-border', '#e4e4e7'),
    headerBg: get('--muted', '#f4f4f5'),
    headerText: get('--muted-foreground', '#71717a'),
    headerBorder: get('--border', '#e4e4e7'),
    cell: get('--page', '#ffffff'),
    text: get('--page-foreground', '#09090b'),
    frozenLine: '#a1a1aa',
    font: '"Geist Variable", "Geist", ui-sans-serif, system-ui, sans-serif',
  };
}

function hexA(hex: string, a: number): string {
  const h = hex.replace('#', '');
  if (h.length !== 6) return hex;
  return '#' + h + Math.round(a * 255).toString(16).padStart(2, '0');
}

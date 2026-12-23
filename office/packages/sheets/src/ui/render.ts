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

function fontFor(st: CellStyle, base: string, bold?: boolean): string {
  const px = Math.round(((st.font?.sz ?? 11) * 13) / 11);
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

  for (const p of panes) drawPane(ctx, ctl, v, p, headW);

  // Frozen lines
  if (fr) { ctx.fillStyle = th.frozenLine; ctx.fillRect(headW, mainY0 - 1, v.w - headW, 2); }
  if (fc) { ctx.fillStyle = th.frozenLine; ctx.fillRect(mainX0 - 1, HEAD_H, 2, v.h - HEAD_H); }

  drawHeaders(ctx, ctl, v, panes, headW);

  if (v.resizeGuide) {
    ctx.fillStyle = th.accent;
    if (v.resizeGuide.kind === 'col') ctx.fillRect(v.resizeGuide.pos - 1, 0, 2, v.h);
    else ctx.fillRect(0, v.resizeGuide.pos - 1, v.w, 2);
  }
  return performance.now() - t0;
}

function drawPane(ctx: CanvasRenderingContext2D, ctl: SheetsController, v: DrawView, p: Pane, headW: number) {
  const { rows, cols } = ctl.layout();
  const th = v.theme;
  const sid = ctl.sid;
  const wb = ctl.wb, engine = ctl.engine;
  const X = (c: number) => headW + cols.pos(c) - p.offX;
  const Y = (r: number) => HEAD_H + rows.pos(r) - p.offY;
  ctx.save();
  ctx.beginPath();
  ctx.rect(p.x0, p.y0, p.x1 - p.x0, p.y1 - p.y0);
  ctx.clip();

  // Grid lines
  ctx.fillStyle = th.grid;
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
    const st: CellStyle = (stId && wb.styles.get(stId)) || {};
    const val = cellsMap.get(key);
    const eff = hasCf ? ctl.cf.effect(sid, r, c) : null;
    const fill = eff?.fill ?? st.fill;
    if (fill) { ctx.fillStyle = fill; ctx.fillRect(x - 1, y - 1, w + 1, h + 1); }
    if (eff?.bar) {
      ctx.fillStyle = eff.bar.color + '99';
      ctx.fillRect(x + 2, y + 3, Math.max(0, (w - 4) * eff.bar.frac), h - 7);
    }
    if (st.border) borders.push({ x, y, w, h, st });
    if (val === undefined || val === '') return;
    const text = engine.formatted(sid, r, c);
    if (!text) return;
    const type = engine.cellType(sid, r, c);
    jobs.push({ x, y, w, h, text, st, type, color: eff?.color, bold: eff?.bold, row: r, col: c });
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
    const font = fontFor(j.st, baseFont, j.bold);
    ctx.font = font;
    const isNum = j.type === CELL_NUMBER;
    let align = j.st.align?.h ?? (isNum ? 'right' : j.type === CELL_BOOL || j.type === CELL_ERROR ? 'center' : 'left');
    const pad = 6 + (j.st.align?.indent ?? 0) * 9;
    let text = j.text;
    let tw = measure(ctx, font, text);
    const vAlign = j.st.align?.v ?? 'middle';
    const raw = isNum && j.st.numFmt?.includes('[') ? engine.raw(sid, j.row, j.col) : null;
    ctx.fillStyle = j.color ?? formatColor(j.st.numFmt, typeof raw === 'number' && raw < 0) ?? j.st.font?.color ?? th.text;
    const fontPx = Math.round(((j.st.font?.sz ?? 11) * 13) / 11);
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
        if ((v2 !== undefined && v2 !== '') || ctl.mergeAt(j.row, c)) break;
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
      if (i === last) {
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
      const text = ctl.engine.formatted(ctl.sid, a.row, a.col);
      if (text) {
        const st = ctl.wb.getStyle(ctl.sid, a.row, a.col);
        ctx.save();
        ctx.beginPath(); ctx.rect(q.x + 1, q.y + 1, q.w - 1, q.h - 1); ctx.clip();
        if (st.fill) { ctx.fillStyle = st.fill; ctx.fillRect(q.x + 1, q.y + 1, q.w - 1, q.h - 1); }
        const font = fontFor(st, th.font);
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

function drawHeaders(ctx: CanvasRenderingContext2D, ctl: SheetsController, v: DrawView, panes: Pane[], headW: number) {
  const { rows, cols } = ctl.layout();
  const th = v.theme;
  const sel = ctl.sel.ranges;
  const colSel = (c: number) => sel.some((r) => c >= r.c0 && c <= r.c1);
  const rowSel = (r: number) => sel.some((x) => r >= x.r0 && r <= x.r1);
  const fullCol = (c: number) => sel.some((r) => c >= r.c0 && c <= r.c1 && r.r0 === 0 && r.r1 === rows.count - 1);
  const fullRow = (rr: number) => sel.some((r) => rr >= r.r0 && rr <= r.r1 && r.c0 === 0 && r.c1 === cols.count - 1);
  // Column header strip
  ctx.fillStyle = th.headerBg;
  ctx.fillRect(0, 0, v.w, HEAD_H);
  ctx.fillRect(0, 0, headW, v.h);
  ctx.textBaseline = 'middle';
  ctx.textAlign = 'center';
  const seenCols = new Set<number>();
  const seenRows = new Set<number>();
  for (const p of panes) {
    // columns of this pane (only panes touching the top strip area by x)
    ctx.save();
    ctx.beginPath(); ctx.rect(p.x0, 0, p.x1 - p.x0, HEAD_H); ctx.clip();
    for (let c = p.c0; c <= p.c1; c++) {
      if (seenCols.has(c) && p.y0 > HEAD_H) continue;
      seenCols.add(c);
      const w = cols.size(c);
      if (!w) continue;
      const x = headW + cols.pos(c) - p.offX;
      const on = colSel(c);
      if (on) { ctx.fillStyle = fullCol(c) ? th.accentSoft : th.accentTint; ctx.fillRect(x, 0, w, HEAD_H); }
      ctx.fillStyle = th.headerBorder;
      ctx.fillRect(x + w - 1, 0, 1, HEAD_H);
      ctx.font = `${on ? '500 ' : ''}12px ${th.font}`;
      ctx.fillStyle = on ? th.accent : th.headerText;
      ctx.fillText(colName(c), x + w / 2, HEAD_H / 2 + 0.5);
    }
    ctx.restore();
    ctx.save();
    ctx.beginPath(); ctx.rect(0, p.y0, headW, p.y1 - p.y0); ctx.clip();
    for (let r = p.r0; r <= p.r1; r++) {
      if (seenRows.has(r) && p.x0 > headW) continue;
      seenRows.add(r);
      const h = rows.size(r);
      if (!h) continue;
      const y = HEAD_H + rows.pos(r) - p.offY;
      const on = rowSel(r);
      if (on) { ctx.fillStyle = fullRow(r) ? th.accentSoft : th.accentTint; ctx.fillRect(0, y, headW, h); }
      ctx.fillStyle = th.headerBorder;
      ctx.fillRect(0, y + h - 1, headW, 1);
      ctx.font = `${on ? '500 ' : ''}12px ${th.font}`;
      ctx.fillStyle = on ? th.accent : th.headerText;
      ctx.fillText(String(r + 1), headW / 2, y + h / 2 + 0.5);
    }
    ctx.restore();
  }
  ctx.textAlign = 'left';
  // Borders of the header strips and the corner
  ctx.fillStyle = th.headerBorder;
  ctx.fillRect(0, HEAD_H - 1, v.w, 1);
  ctx.fillRect(headW - 1, 0, 1, v.h);
  ctx.fillStyle = th.headerBg;
  ctx.fillRect(0, 0, headW - 1, HEAD_H - 1);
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

/**
 * Renders a range to a PNG (the AI's sheet_render tool): cells with their
 * look, conditional colours, banding, checkboxes, and the charts and
 * images that lie over the range. Browser only (needs a canvas).
 */
import type { RangePos } from '../model/a1';
import type { CellStyle } from '../model/types';
import { CELL_BOOL, CELL_ERROR, CELL_NUMBER } from '../engine/engine';
import type { SheetsController } from './controller';

const MAX = 2400;

export async function renderRangePng(ctl: SheetsController, sid: string, range: RangePos): Promise<string | null> {
  if (typeof document === 'undefined') return null;
  const wb = ctl.wb, eng = ctl.engine;
  await eng.idle();
  const r = ctl.ops.clipToUsed(sid, range);
  const xs: number[] = [0], ys: number[] = [0];
  for (let c = r.c0; c <= r.c1 && xs[xs.length - 1] < MAX; c++) xs.push(xs[xs.length - 1] + wb.colWidth(sid, c));
  for (let row = r.r0; row <= r.r1 && ys[ys.length - 1] < MAX; row++) ys.push(ys[ys.length - 1] + wb.rowHeight(sid, row));
  const W = xs[xs.length - 1], H = ys[ys.length - 1];
  const canvas = document.createElement('canvas');
  canvas.width = Math.max(1, W);
  canvas.height = Math.max(1, H);
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  ctx.fillStyle = '#ffffff';
  ctx.fillRect(0, 0, W, H);
  const showGrid = ctl.ops.sheetFlag(sid, 'gridlines');
  const bands = ctl.ops.bandAreas(sid);
  const font = (st: CellStyle) => `${st.font?.i ? 'italic ' : ''}${st.font?.b ? '600 ' : ''}${Math.round(((st.font?.sz ?? 11) * 13) / 11)}px "Geist Variable", Geist, Arial, sans-serif`;
  for (let i = 0; i < ys.length - 1; i++) for (let j = 0; j < xs.length - 1; j++) {
    const row = r.r0 + i, col = r.c0 + j;
    const x = xs[j], y = ys[i], w = xs[j + 1] - x, h = ys[i + 1] - y;
    const st = wb.getStyle(sid, row, col);
    const eff = ctl.cf.effect(sid, row, col);
    const fill = eff?.fill ?? st.fill ?? ctl.ops.bandFill(sid, row, col, bands);
    if (fill) { ctx.fillStyle = fill; ctx.fillRect(x, y, w, h); }
    if (showGrid) { ctx.fillStyle = '#e4e4e7'; ctx.fillRect(x + w - 1, y, 1, h); ctx.fillRect(x, y + h - 1, w, 1); }
    const b = st.border;
    const side = (s: NonNullable<CellStyle['border']>['t'], bx: number, by: number, bw: number, bh: number) => { if (!s) return; ctx.fillStyle = s.color ?? '#000'; ctx.fillRect(bx, by, bw, bh); };
    if (b) { side(b.t, x, y, w, 1); side(b.b, x, y + h - 1, w, 1); side(b.l, x, y, 1, h); side(b.r, x + w - 1, y, 1, h); }
    if (ctl.ops.isCheckbox(sid, row, col)) {
      const on = eng.raw(sid, row, col) === true;
      const cx = x + w / 2 - 7, cy = y + h / 2 - 7;
      ctx.fillStyle = on ? '#16a34a' : '#ffffff'; ctx.strokeStyle = on ? '#16a34a' : '#71717a';
      ctx.beginPath(); ctx.roundRect(cx + 0.5, cy + 0.5, 13, 13, 3); ctx.fill(); ctx.stroke();
      if (on) { ctx.strokeStyle = '#fff'; ctx.lineWidth = 2; ctx.beginPath(); ctx.moveTo(cx + 3.5, cy + 7.5); ctx.lineTo(cx + 6, cy + 10); ctx.lineTo(cx + 10.5, cy + 4.5); ctx.stroke(); ctx.lineWidth = 1; }
      continue;
    }
    const text = eng.formatted(sid, row, col);
    if (!text) continue;
    const type = eng.cellType(sid, row, col);
    ctx.font = font(st);
    ctx.fillStyle = eff?.color ?? st.font?.color ?? (ctl.ops.linkAt(sid, row, col) ? '#2563eb' : '#09090b');
    ctx.textBaseline = 'middle';
    const tw = ctx.measureText(text).width;
    const align = st.align?.h ?? (type === CELL_NUMBER ? 'right' : type === CELL_BOOL || type === CELL_ERROR ? 'center' : 'left');
    const tx = align === 'right' ? x + w - 6 - tw : align === 'center' ? x + (w - tw) / 2 : x + 6;
    ctx.save();
    ctx.beginPath(); ctx.rect(x, y, align === 'left' ? W - x : w, h); ctx.clip();
    ctx.fillText(text, tx, y + h / 2 + 0.5);
    ctx.restore();
  }
  // Charts and images whose anchor lies in the range.
  const o = wb.order(sid);
  const pos = (a: { row: string; col: string; dx: number; dy: number }) => {
    const ri = o.rowIdx.get(a.row), ci = o.colIdx.get(a.col);
    if (ri === undefined || ci === undefined || ri < r.r0 || ci < r.c0 || ri > r.r1 || ci > r.c1) return null;
    return { x: xs[ci - r.c0] + a.dx, y: ys[ri - r.r0] + a.dy };
  };
  for (const spec of wb.charts(sid).values()) {
    const p = pos(spec.anchor);
    if (!p) continue;
    try {
      const { Chart } = await import('chart.js');
      const { chartConfig } = await import('./Charts');
      const c = document.createElement('canvas');
      c.width = spec.w; c.height = spec.h;
      const cfg = chartConfig(ctl, sid, spec) as { options: Record<string, unknown> };
      const chart = new Chart(c, { ...(cfg as object), options: { ...cfg.options, responsive: false, animation: false, devicePixelRatio: 1 } } as never);
      ctx.fillStyle = '#ffffff'; ctx.fillRect(p.x, p.y, spec.w, spec.h);
      ctx.strokeStyle = '#e4e4e7'; ctx.strokeRect(p.x + 0.5, p.y + 0.5, spec.w - 1, spec.h - 1);
      ctx.drawImage(c, p.x, p.y);
      chart.destroy();
    } catch { /* chart could not be drawn */ }
  }
  for (const img of wb.images(sid).values()) {
    const p = pos(img.anchor);
    if (!p) continue;
    const url = img.shape ? 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(shapeSvg(img.shape, img.w, img.h)) : ctl.imageUrl(img.src) ?? (ctl.blobs ? await ctl.blobs.url(img.src).catch(() => null) : null);
    if (!url) continue;
    await new Promise<void>((res) => {
      const el = new Image();
      el.onload = () => { ctx.drawImage(el, p.x, p.y, img.w, img.h); res(); };
      el.onerror = () => res();
      el.src = url;
    });
  }
  return canvas.toDataURL('image/png');
}

/** SVG of a drawn shape (insert.shape). */
export function shapeSvg(shape: string, w: number, h: number, stroke = '#16a34a', fill = '#dcfce7'): string {
  const s = `stroke="${stroke}" stroke-width="2" fill="${fill}"`;
  let body = '';
  if (shape === 'ellipse') body = `<ellipse cx="${w / 2}" cy="${h / 2}" rx="${w / 2 - 2}" ry="${h / 2 - 2}" ${s}/>`;
  else if (shape === 'triangle') body = `<polygon points="${w / 2},2 ${w - 2},${h - 2} 2,${h - 2}" ${s}/>`;
  else if (shape === 'arrow') body = `<polygon points="2,${h * 0.3} ${w * 0.65},${h * 0.3} ${w * 0.65},2 ${w - 2},${h / 2} ${w * 0.65},${h - 2} ${w * 0.65},${h * 0.7} 2,${h * 0.7}" ${s}/>`;
  else if (shape === 'line') body = `<line x1="2" y1="${h / 2}" x2="${w - 2}" y2="${h / 2}" stroke="${stroke}" stroke-width="2"/>`;
  else body = `<rect x="1" y="1" width="${w - 2}" height="${h - 2}" rx="4" ${s}/>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">${body}</svg>`;
}

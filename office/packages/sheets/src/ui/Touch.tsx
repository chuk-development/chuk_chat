/**
 * Selection handles for touch (Google Sheets on phones): a round handle at
 * the top-left and bottom-right corner of the selection; dragging one
 * extends the range while one finger on the grid still scrolls.
 */
import { useRef } from 'react';
import { normRange } from '../model/a1';
import type { SheetsController } from './controller';
import type { AxisLayout } from './layout';

interface Geo { rows: AxisLayout; cols: AxisLayout; X: (c: number) => number; Y: (r: number) => number; rowAt: (y: number) => number; colAt: (x: number) => number; headW: number; headH: number }

export function TouchHandles({ ctl, geo }: { ctl: SheetsController; geo: Geo }) {
  const ref = useRef<HTMLDivElement>(null);
  if (ctl.sel.ranges.length !== 1) return null;
  const r = ctl.range;
  const x0 = geo.X(r.c0), y0 = geo.Y(r.r0), x1 = geo.X(r.c1 + 1), y1 = geo.Y(r.r1 + 1);
  const start = (corner: 'start' | 'end') => (e: React.PointerEvent) => {
    e.preventDefault();
    e.stopPropagation();
    try { (e.target as HTMLElement).setPointerCapture?.(e.pointerId); } catch { /* not an active pointer */ }
    const fixed = corner === 'end' ? { row: r.r0, col: r.c0 } : { row: r.r1, col: r.c1 };
    const box = ref.current?.parentElement?.querySelector('[data-grid]')?.getBoundingClientRect() ?? ref.current?.parentElement?.getBoundingClientRect();
    const move = (ev: PointerEvent) => {
      if (!box) return;
      const lx = ev.clientX - box.left, ly = ev.clientY - box.top;
      const row = geo.rowAt(Math.max(geo.headH, ly)), col = geo.colAt(Math.max(geo.headW, lx));
      const n = normRange({ r0: fixed.row, c0: fixed.col, r1: row, c1: col });
      ctl.sel = { ranges: [n], active: { row: n.r0, col: n.c0 }, anchor: fixed };
      ctl.publishPresence();
      ctl.emit();
    };
    const up = () => { window.removeEventListener('pointermove', move); };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up, { once: true });
  };
  const H = 22;
  const handle = (x: number, y: number, corner: 'start' | 'end') => (
    <div
      role="slider"
      aria-label={corner === 'start' ? 'Auswahlanfang ziehen' : 'Auswahlende ziehen'}
      aria-valuetext={corner}
      data-touch-handle={corner}
      onPointerDown={start(corner)}
      className="pointer-events-auto absolute z-20 flex touch-none items-center justify-center"
      style={{ left: x - H / 2, top: y - H / 2, width: H, height: H }}
    >
      <span className="block size-3.5 rounded-full border-2 border-type bg-page" />
    </div>
  );
  return (
    <div ref={ref} className="pointer-events-none absolute inset-0 z-20 overflow-hidden" style={{ left: geo.headW - 12, top: geo.headH - 12 }}>
      <div className="absolute" style={{ left: -geo.headW + 12, top: -geo.headH + 12 }}>
        {handle(x0 - 1, y0 - 1, 'start')}
        {handle(x1 - 1, y1 - 1, 'end')}
      </div>
    </div>
  );
}

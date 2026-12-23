/** Charts drawn over the grid with Chart.js (MIT). The spec lives in the Y.Doc. */
import { useEffect, useRef, useState } from 'react';
import {
  ArcElement, BarController, BarElement, CategoryScale, Chart, Legend, LinearScale, LineController, LineElement,
  PieController, PointElement, ScatterController, Title, Tooltip,
} from 'chart.js';
import type { ChartSpec } from '../model/types';
import type { SheetsController } from './controller';
import type { AxisLayout } from './layout';
import { cn } from './primitives';

Chart.register(ArcElement, BarController, BarElement, CategoryScale, Legend, LinearScale, LineController, LineElement, PieController, PointElement, ScatterController, Title, Tooltip);

export const CHART_COLORS = ['#16a34a', '#2563eb', '#ea580c', '#0891b2', '#ca8a04', '#71717a', '#dc2626', '#0f766e'];

interface Geo { rows: AxisLayout; cols: AxisLayout; headW: number; s: { x: number; y: number } }

/** Labels and numbers of a chart's range (first row names, first column categories). */
export function chartData(ctl: SheetsController, sid: string, spec: ChartSpec) {
  const dsid = spec.dataSheet ?? sid;
  const r = ctl.wb.fromIdRange(dsid, spec.range);
  if (!r) return null;
  const e = ctl.engine;
  const firstIsHeader = typeof e.raw(dsid, r.r0, r.c0 + 1) !== 'number';
  const r0 = firstIsHeader ? r.r0 + 1 : r.r0;
  const labels: (string | number)[] = [];
  for (let row = r0; row <= r.r1; row++) labels.push(spec.type === 'scatter' ? Number(e.raw(dsid, row, r.c0)) : e.formatted(dsid, row, r.c0));
  const cols = spec.series ? spec.series.map((o) => r.c0 + o) : Array.from({ length: r.c1 - r.c0 }, (_, i) => r.c0 + 1 + i);
  const series = cols.map((col, i) => {
    const name = firstIsHeader ? e.formatted(dsid, r.r0, col) || `Reihe ${i + 1}` : `Reihe ${i + 1}`;
    const values: (number | null)[] = [];
    for (let row = r0; row <= r.r1; row++) { const v = e.raw(dsid, row, col); values.push(typeof v === 'number' ? v : null); }
    return { name, values };
  });
  return { labels, series };
}

function config(ctl: SheetsController, sid: string, spec: ChartSpec) {
  const d = chartData(ctl, sid, spec) ?? { labels: [], series: [] };
  const font = { family: '"Geist Variable", sans-serif', size: 12 };
  const nf = new Intl.NumberFormat('de-DE', { maximumFractionDigits: 2 });
  const base = {
    responsive: true, maintainAspectRatio: false, animation: false as const,
    plugins: {
      title: { display: !!spec.title, text: spec.title ?? '', font: { ...font, size: 14, weight: 600 as const }, color: '#09090b', padding: { bottom: 8 } },
      legend: { display: spec.type === 'pie' || d.series.length > 1, position: (spec.type === 'pie' ? 'right' : 'bottom') as 'right', labels: { font, color: '#3f3f46', boxWidth: 12, boxHeight: 12 } },
      tooltip: { callbacks: { label: (c: { dataset: { label?: string }; parsed: { y?: number; x?: number } | number }) => `${c.dataset.label ?? ''}: ${nf.format(typeof c.parsed === 'number' ? c.parsed : (c.parsed.y ?? c.parsed.x ?? 0))}` } },
    },
  };
  const axis = { ticks: { font, color: '#71717a', callback: (v: number | string) => (typeof v === 'number' ? nf.format(v) : v) }, grid: { color: '#f4f4f5' }, border: { color: '#e4e4e7' } };
  const catAxis = { ticks: { font, color: '#71717a' }, grid: { color: '#f4f4f5', display: false }, border: { color: '#e4e4e7' } };
  if (spec.type === 'pie') {
    const s = d.series[0] ?? { name: '', values: [] };
    return { type: 'pie' as const, data: { labels: d.labels, datasets: [{ label: s.name, data: s.values, backgroundColor: d.labels.map((_, i) => CHART_COLORS[i % CHART_COLORS.length]), borderColor: '#ffffff', borderWidth: 1 }] }, options: base };
  }
  if (spec.type === 'scatter') {
    return {
      type: 'scatter' as const,
      data: { datasets: d.series.map((s, i) => ({ label: s.name, data: s.values.map((y, k) => ({ x: d.labels[k] as number, y: y ?? NaN })), backgroundColor: CHART_COLORS[i % CHART_COLORS.length], pointRadius: 4 })) },
      options: { ...base, scales: { x: { ...axis, type: 'linear' as const }, y: axis } },
    };
  }
  const isBar = spec.type === 'bar' || spec.type === 'column';
  return {
    type: (isBar ? 'bar' : 'line') as 'bar',
    data: {
      labels: d.labels,
      datasets: d.series.map((s, i) => ({
        label: s.name, data: s.values,
        backgroundColor: CHART_COLORS[i % CHART_COLORS.length], borderColor: CHART_COLORS[i % CHART_COLORS.length],
        borderWidth: isBar ? 0 : 2, pointRadius: isBar ? 0 : 3, borderRadius: isBar ? 2 : 0, tension: 0,
      })),
    },
    options: { ...base, indexAxis: (spec.type === 'bar' ? 'y' : 'x') as 'x', scales: spec.type === 'bar' ? { x: axis, y: catAxis } : { x: catAxis, y: axis } },
  };
}

function ChartView({ ctl, sid, spec, x, y, selected }: { ctl: SheetsController; sid: string; spec: ChartSpec; x: number; y: number; selected: boolean }) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const chartRef = useRef<Chart | null>(null);
  const [drag, setDrag] = useState<{ dx: number; dy: number; dw: number; dh: number } | null>(null);
  const key = JSON.stringify(spec) + ':' + ctl.engine.version;

  useEffect(() => {
    const c = canvasRef.current;
    if (!c) return;
    const cfg = config(ctl, sid, spec);
    if (chartRef.current && (chartRef.current.config as { type?: string }).type === cfg.type) {
      chartRef.current.data = cfg.data as never;
      chartRef.current.options = cfg.options as never;
      chartRef.current.update('none');
    } else {
      chartRef.current?.destroy();
      chartRef.current = new Chart(c, cfg as never);
    }
  }, [key, ctl, sid, spec]);
  useEffect(() => () => { chartRef.current?.destroy(); chartRef.current = null; }, []);
  useEffect(() => { chartRef.current?.resize(); }, [spec.w, spec.h]);

  const startDrag = (e: React.MouseEvent, mode: 'move' | 'resize') => {
    e.preventDefault();
    e.stopPropagation();
    ctl.selectedChart = spec.id;
    ctl.focusRequest++;
    ctl.emit();
    if (ctl.readOnly) return;
    const sx = e.clientX, sy = e.clientY;
    let cur = { dx: 0, dy: 0, dw: 0, dh: 0 };
    const move = (ev: MouseEvent) => {
      const ddx = ev.clientX - sx, ddy = ev.clientY - sy;
      cur = mode === 'move' ? { dx: ddx, dy: ddy, dw: 0, dh: 0 } : { dx: 0, dy: 0, dw: ddx, dh: ddy };
      setDrag(cur);
    };
    const up = () => {
      window.removeEventListener('mousemove', move);
      setDrag(null);
      if (!cur.dx && !cur.dy && !cur.dw && !cur.dh) return;
      const { rows, cols } = ctl.layout(sid);
      if (mode === 'move') {
        const nx = Math.max(0, x + cur.dx), ny = Math.max(0, y + cur.dy);
        const col = cols.indexAt(nx), row = rows.indexAt(ny);
        const o = ctl.wb.order(sid);
        ctl.ops.updateChart(sid, spec.id, { anchor: { row: o.rowIds[row], col: o.colIds[col], dx: Math.round(nx - cols.pos(col)), dy: Math.round(ny - rows.pos(row)) } }, ctl.origin);
      } else {
        ctl.ops.updateChart(sid, spec.id, { w: Math.max(160, Math.round(spec.w + cur.dw)), h: Math.max(120, Math.round(spec.h + cur.dh)) }, ctl.origin);
      }
    };
    window.addEventListener('mousemove', move);
    window.addEventListener('mouseup', up, { once: true });
  };

  return (
    <div
      className={cn('pointer-events-auto absolute rounded-md border bg-page p-3', selected && 'outline-2 outline-type')}
      style={{ left: x + (drag?.dx ?? 0), top: y + (drag?.dy ?? 0), width: spec.w + (drag?.dw ?? 0), height: spec.h + (drag?.dh ?? 0), cursor: 'move' }}
      onMouseDown={(e) => startDrag(e, 'move')}
      data-chart={spec.type}
      data-chart-id={spec.id}
    >
      <canvas ref={canvasRef} aria-label={spec.title ?? 'Diagramm'} role="img" />
      {selected && (
        <span
          className="absolute -right-1 -bottom-1 size-2.5 cursor-nwse-resize border border-type bg-page"
          onMouseDown={(e) => startDrag(e, 'resize')}
          data-chart-resize=""
        />
      )}
    </div>
  );
}

export function ChartLayer({ ctl, geo, innerRef }: { ctl: SheetsController; geo: Geo; innerRef?: React.Ref<HTMLDivElement> }) {
  const sid = ctl.sid;
  const charts = [...ctl.wb.charts(sid).values()];
  if (!charts.length) return null;
  const o = ctl.wb.order(sid);
  return (
    <div className="pointer-events-none absolute right-0 bottom-0 z-10 overflow-hidden" style={{ left: geo.headW, top: 24 }}>
      <div ref={innerRef} className="absolute top-0 left-0" style={{ transform: `translate(${-geo.s.x}px, ${-geo.s.y}px)` }}>
        {charts.map((c) => {
          const ri = o.rowIdx.get(c.anchor.row), ci = o.colIdx.get(c.anchor.col);
          if (ri === undefined || ci === undefined) return null;
          return <ChartView key={c.id} ctl={ctl} sid={sid} spec={c} x={geo.cols.pos(ci) + c.anchor.dx} y={geo.rows.pos(ri) + c.anchor.dy} selected={ctl.selectedChart === c.id} />;
        })}
      </div>
    </div>
  );
}

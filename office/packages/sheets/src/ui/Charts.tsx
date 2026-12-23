/** Charts and images drawn over the grid. Chart specs and image specs live in the Y.Doc. */
import { useEffect, useRef, useState } from 'react';
import {
  ArcElement, BarController, BarElement, CategoryScale, Chart, DoughnutController, Filler, Legend, LinearScale, LineController, LineElement,
  PieController, PointElement, ScatterController, Title, Tooltip,
} from 'chart.js';
import type { ChartSpec, ImageSpec } from '../model/types';
import type { SheetsController } from './controller';
import type { AxisLayout } from './layout';
import { cn } from './primitives';
import { shapeSvg } from './snapshot';

Chart.register(ArcElement, BarController, BarElement, CategoryScale, DoughnutController, Filler, Legend, LinearScale, LineController, LineElement, PieController, PointElement, ScatterController, Title, Tooltip);

export const CHART_COLORS = ['#16a34a', '#2563eb', '#ea580c', '#0891b2', '#ca8a04', '#71717a', '#dc2626', '#0f766e'];

interface Geo { rows: AxisLayout; cols: AxisLayout; headW: number; headH?: number; s: { x: number; y: number } }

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

const alpha = (hex: string, a: number) => hex + Math.round(a * 255).toString(16).padStart(2, '0');

/** Chart.js configuration for a spec (also used by the PNG renderer). */
export function chartConfig(ctl: SheetsController, sid: string, spec: ChartSpec) {
  const d = chartData(ctl, sid, spec) ?? { labels: [], series: [] };
  const font = { family: '"Geist Variable", sans-serif', size: 12 };
  const nf = new Intl.NumberFormat('de-DE', { maximumFractionDigits: 2 });
  const round = spec.type === 'pie' || spec.type === 'doughnut';
  const legendPos = spec.legend ?? (round ? 'right' : 'bottom');
  const base = {
    responsive: true, maintainAspectRatio: false, animation: false as const,
    plugins: {
      title: { display: !!spec.title, text: spec.title ?? '', font: { ...font, size: 14, weight: 600 as const }, color: '#09090b', padding: { bottom: 8 } },
      legend: { display: legendPos !== 'none' && (round || d.series.length > 1), position: (legendPos === 'none' ? 'bottom' : legendPos) as 'right', labels: { font, color: '#3f3f46', boxWidth: 12, boxHeight: 12, sort: (a: { datasetIndex?: number; index?: number }, b: { datasetIndex?: number; index?: number }) => (a.datasetIndex ?? a.index ?? 0) - (b.datasetIndex ?? b.index ?? 0) } },
      tooltip: { callbacks: { label: (c: { dataset: { label?: string }; parsed: { y?: number; x?: number } | number }) => `${c.dataset.label ?? ''}: ${nf.format(typeof c.parsed === 'number' ? c.parsed : (c.parsed.y ?? c.parsed.x ?? 0))}` } },
    },
  };
  const title = (text?: string) => (text ? { display: true, text, font: { ...font, size: 12, weight: 500 as const }, color: '#52525b' } : { display: false });
  const axis = (t?: string) => ({ title: title(t), ticks: { font, color: '#71717a', callback: (v: number | string) => (typeof v === 'number' ? nf.format(v) : v) }, grid: { color: '#f4f4f5' }, border: { color: '#e4e4e7' } });
  const catAxis = (t?: string) => ({ title: title(t), ticks: { font, color: '#71717a' }, grid: { color: '#f4f4f5', display: false }, border: { color: '#e4e4e7' } });
  if (round) {
    const s = d.series[0] ?? { name: '', values: [] };
    return { type: spec.type as 'pie', data: { labels: d.labels, datasets: [{ label: s.name, data: s.values, backgroundColor: d.labels.map((_, i) => CHART_COLORS[i % CHART_COLORS.length]), borderColor: '#ffffff', borderWidth: 1 }] }, options: { ...base, ...(spec.type === 'doughnut' ? { cutout: '55%' } : {}) } };
  }
  if (spec.type === 'scatter') {
    return {
      type: 'scatter' as const,
      data: { datasets: d.series.map((s, i) => ({ label: s.name, data: s.values.map((y, k) => ({ x: d.labels[k] as number, y: y ?? NaN })), backgroundColor: CHART_COLORS[i % CHART_COLORS.length], pointRadius: 4 })) },
      options: { ...base, scales: { x: { ...axis(spec.axisTitles?.x), type: 'linear' as const }, y: axis(spec.axisTitles?.y) } },
    };
  }
  const secondary = new Set(spec.secondary ?? []);
  const kindOf = (i: number): 'column' | 'line' | 'area' => {
    if (spec.type === 'combo') return spec.seriesTypes?.[i] ?? (i === 0 ? 'column' : 'line');
    if (spec.type === 'area') return 'area';
    if (spec.type === 'line') return 'line';
    return 'column';
  };
  const horizontal = spec.type === 'bar';
  const stacked = !!spec.stacked;
  const scales: Record<string, unknown> = horizontal
    ? { x: { ...axis(spec.axisTitles?.y), stacked }, y: { ...catAxis(spec.axisTitles?.x), stacked } }
    : { x: { ...catAxis(spec.axisTitles?.x), stacked }, y: { ...axis(spec.axisTitles?.y), stacked, beginAtZero: true } };
  if (secondary.size && !horizontal) scales.y2 = { ...axis(spec.axisTitles?.y2), position: 'right', grid: { display: false }, beginAtZero: true };
  return {
    type: (horizontal || kindOf(0) === 'column' ? 'bar' : 'line') as 'bar',
    data: {
      labels: d.labels,
      datasets: d.series.map((s, i) => {
        const k = horizontal ? 'column' : kindOf(i);
        const color = CHART_COLORS[i % CHART_COLORS.length];
        return {
          type: k === 'column' ? ('bar' as const) : ('line' as const),
          label: s.name, data: s.values,
          backgroundColor: k === 'area' ? alpha(color, 0.25) : color, borderColor: color,
          borderWidth: k === 'column' ? 0 : 2, pointRadius: k === 'column' ? 0 : k === 'area' ? 0 : 3, borderRadius: k === 'column' ? 2 : 0, tension: 0,
          fill: k === 'area' ? (stacked && i > 0 ? '-1' : 'origin') : false,
          order: k === 'column' ? 2 : 1,
          ...(secondary.has(i) && !horizontal ? { yAxisID: 'y2' } : {}),
        };
      }),
    },
    options: { ...base, indexAxis: (horizontal ? 'y' : 'x') as 'x', scales },
  };
}

function useObjectDrag(ctl: SheetsController, sid: string, x: number, y: number, w: number, h: number, apply: (p: { anchor?: { row: string; col: string; dx: number; dy: number }; w?: number; h?: number }) => void, select: () => void) {
  const [drag, setDrag] = useState<{ dx: number; dy: number; dw: number; dh: number } | null>(null);
  const start = (e: React.PointerEvent, mode: 'move' | 'resize') => {
    if (e.button !== 0) return;
    e.preventDefault();
    e.stopPropagation();
    select();
    ctl.focusRequest++;
    ctl.emit();
    if (ctl.readOnly) return;
    const sx = e.clientX, sy = e.clientY;
    let cur = { dx: 0, dy: 0, dw: 0, dh: 0 };
    const ratio = w / Math.max(1, h);
    const move = (ev: PointerEvent) => {
      const ddx = ev.clientX - sx, ddy = ev.clientY - sy;
      cur = mode === 'move' ? { dx: ddx, dy: ddy, dw: 0, dh: 0 } : ev.shiftKey ? { dx: 0, dy: 0, dw: ddx, dh: ddx / ratio } : { dx: 0, dy: 0, dw: ddx, dh: ddy };
      setDrag(cur);
    };
    const up = () => {
      window.removeEventListener('pointermove', move);
      setDrag(null);
      if (!cur.dx && !cur.dy && !cur.dw && !cur.dh) return;
      const { rows, cols } = ctl.layout(sid);
      const z = ctl.zoom;
      if (mode === 'move') {
        const nx = Math.max(0, x + cur.dx), ny = Math.max(0, y + cur.dy);
        const col = cols.indexAt(nx), row = rows.indexAt(ny);
        const o = ctl.wb.order(sid);
        apply({ anchor: { row: o.rowIds[row], col: o.colIds[col], dx: Math.round((nx - cols.pos(col)) / z), dy: Math.round((ny - rows.pos(row)) / z) } });
      } else apply({ w: Math.max(40, Math.round((w + cur.dw) / z)), h: Math.max(20, Math.round((h + cur.dh) / z)) });
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up, { once: true });
  };
  return { drag, start };
}

function ChartView({ ctl, sid, spec, x, y, selected }: { ctl: SheetsController; sid: string; spec: ChartSpec; x: number; y: number; selected: boolean }) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const chartRef = useRef<Chart | null>(null);
  const key = JSON.stringify(spec) + ':' + ctl.engine.version;
  const w = spec.w * ctl.zoom, h = spec.h * ctl.zoom;
  const { drag, start } = useObjectDrag(ctl, sid, x, y, w, h, (p) => ctl.ops.updateChart(sid, spec.id, p, ctl.origin), () => { ctl.selectedChart = spec.id; ctl.selectedImage = null; });

  useEffect(() => {
    const c = canvasRef.current;
    if (!c) return;
    const cfg = chartConfig(ctl, sid, spec);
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
  useEffect(() => { chartRef.current?.resize(); }, [w, h]);

  return (
    <div
      className={cn('pointer-events-auto absolute touch-none rounded-md border bg-page p-3', selected && 'outline-2 outline-type')}
      style={{ left: x + (drag?.dx ?? 0), top: y + (drag?.dy ?? 0), width: w + (drag?.dw ?? 0), height: h + (drag?.dh ?? 0), cursor: 'move' }}
      onPointerDown={(e) => start(e, 'move')}
      onDoubleClick={() => { if (!ctl.readOnly) { ctl.dialog = { kind: 'chart', id: spec.id }; ctl.emit(); } }}
      data-chart={spec.type}
      data-chart-id={spec.id}
    >
      <canvas ref={canvasRef} aria-label={spec.title ?? 'Diagramm'} role="img" />
      {selected && (
        <span className="absolute -right-1.5 -bottom-1.5 size-3 cursor-nwse-resize rounded-[2px] border border-type bg-page" onPointerDown={(e) => start(e, 'resize')} data-chart-resize="" />
      )}
    </div>
  );
}

function ImageView({ ctl, sid, spec, x, y, selected }: { ctl: SheetsController; sid: string; spec: ImageSpec; x: number; y: number; selected: boolean }) {
  const w = spec.w * ctl.zoom, h = spec.h * ctl.zoom;
  const { drag, start } = useObjectDrag(ctl, sid, x, y, w, h, (p) => ctl.ops.updateImage(sid, spec.id, p, ctl.origin), () => { ctl.selectedImage = spec.id; ctl.selectedChart = null; });
  const url = spec.shape ? 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(shapeSvg(spec.shape, Math.max(4, spec.w), Math.max(4, spec.h))) : ctl.imageUrl(spec.src);
  return (
    <div
      className={cn('pointer-events-auto absolute touch-none', selected && 'outline-2 outline-type')}
      style={{ left: x + (drag?.dx ?? 0), top: y + (drag?.dy ?? 0), width: w + (drag?.dw ?? 0), height: h + (drag?.dh ?? 0), cursor: 'move' }}
      onPointerDown={(e) => start(e, 'move')}
      data-image={spec.shape ?? 'image'}
      data-image-id={spec.id}
    >
      {url ? <img src={url} alt={spec.alt ?? ''} draggable={false} className="pointer-events-none size-full select-none object-fill" /> : <div className="flex size-full items-center justify-center bg-muted text-xs text-muted-foreground">Bild wird geladen …</div>}
      {selected && <span className="absolute -right-1.5 -bottom-1.5 size-3 cursor-nwse-resize rounded-[2px] border border-type bg-page" onPointerDown={(e) => start(e, 'resize')} data-image-resize="" />}
    </div>
  );
}

export function ChartLayer({ ctl, geo, innerRef }: { ctl: SheetsController; geo: Geo; innerRef?: React.Ref<HTMLDivElement> }) {
  const sid = ctl.sid;
  const charts = [...ctl.wb.charts(sid).values()];
  const images = [...ctl.wb.images(sid).values()];
  if (!charts.length && !images.length) return null;
  const o = ctl.wb.order(sid);
  const z = ctl.zoom;
  const at = (a: { row: string; col: string; dx: number; dy: number }) => {
    const ri = o.rowIdx.get(a.row), ci = o.colIdx.get(a.col);
    return ri === undefined || ci === undefined ? null : { x: geo.cols.pos(ci) + a.dx * z, y: geo.rows.pos(ri) + a.dy * z };
  };
  return (
    <div className="pointer-events-none absolute right-0 bottom-0 z-10 overflow-hidden" style={{ left: geo.headW, top: geo.headH ?? 24 }}>
      <div ref={innerRef} className="absolute top-0 left-0" style={{ transform: `translate(${-geo.s.x}px, ${-geo.s.y}px)` }}>
        {images.map((im) => { const p = at(im.anchor); return p && <ImageView key={im.id} ctl={ctl} sid={sid} spec={im} x={p.x} y={p.y} selected={ctl.selectedImage === im.id} />; })}
        {charts.map((c) => { const p = at(c.anchor); return p && <ChartView key={c.id} ctl={ctl} sid={sid} spec={c} x={p.x} y={p.y} selected={ctl.selectedChart === c.id} />; })}
      </div>
    </div>
  );
}

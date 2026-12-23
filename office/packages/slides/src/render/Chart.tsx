import type { ChartData, Theme } from '../model/schema'
import { CHART_COLORS, resolveFont } from './shapes'

/** Flat SVG chart: bar (grouped columns), line, pie. Drawn in the element box. */
export function ChartSvg({ chart, w, h, theme }: { chart: ChartData; w: number; h: number; theme: Theme }) {
  const colors = CHART_COLORS(theme)
  const font = resolveFont(undefined, theme)
  const fs = Math.max(9, Math.min(14, h / 22))
  const legendH = chart.series.length > 1 || chart.kind === 'pie' || chart.kind === 'doughnut' ? fs * 2 : 0
  const titleH = chart.title ? fs * 2 : 0

  if (chart.kind === 'pie' || chart.kind === 'doughnut') {
    const values = chart.series[0]?.values ?? []
    const total = values.reduce((a, b) => a + Math.max(0, b), 0) || 1
    const r = Math.max(4, Math.min(w, h - legendH - titleH) / 2 - 4)
    const cx = w / 2
    const cy = titleH + (h - legendH - titleH) / 2
    const hole = chart.kind === 'doughnut' ? r * 0.55 : 0
    let a0 = -Math.PI / 2
    return (
      <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} style={{ display: 'block', overflow: 'visible' }}>
        {chart.title && (
          <text x={w / 2} y={fs * 1.3} textAnchor="middle" fontSize={fs * 1.15} fontWeight={600} fill={theme.text} fontFamily={font}>
            {chart.title}
          </text>
        )}
        {values.map((v, i) => {
          const a1 = a0 + (Math.max(0, v) / total) * Math.PI * 2
          const large = a1 - a0 > Math.PI ? 1 : 0
          const d =
            values.length === 1
              ? `M${cx - r} ${cy}A${r} ${r} 0 1 1 ${cx + r} ${cy}A${r} ${r} 0 1 1 ${cx - r} ${cy}Z`
              : `M${cx} ${cy}L${cx + r * Math.cos(a0)} ${cy + r * Math.sin(a0)}A${r} ${r} 0 ${large} 1 ${cx + r * Math.cos(a1)} ${cy + r * Math.sin(a1)}Z`
          a0 = a1
          return <path key={i} d={d} fill={colors[i % colors.length]} stroke="#ffffff" strokeWidth={1.5} />
        })}
        {hole > 0 && <circle cx={cx} cy={cy} r={hole} fill={theme.background} />}
        <Legend items={chart.labels} colors={colors} w={w} y={h - fs * 0.6} fs={fs} font={font} theme={theme} />
      </svg>
    )
  }

  if (chart.kind === 'barH') return <BarH chart={chart} w={w} h={h} theme={theme} fs={fs} legendH={legendH} titleH={titleH} colors={colors} font={font} />
  if (chart.kind === 'scatter') return <Scatter chart={chart} w={w} h={h} theme={theme} fs={fs} legendH={legendH} titleH={titleH} colors={colors} font={font} />

  const left = fs * 3.2
  const top = titleH + fs * 0.6
  const bottom = h - legendH - fs * 1.8
  const right = w - fs * 0.5
  const stacked = chart.kind === 'stacked'
  const sums = chart.labels.map((_, i) => chart.series.reduce((a, s) => a + Math.max(0, s.values[i] ?? 0), 0))
  const all = stacked ? [...sums, ...chart.series.flatMap((s) => s.values.map((v) => Math.min(0, v)))] : chart.series.flatMap((s) => s.values)
  const ticks = 4
  const step = niceStep((Math.max(1, ...all) - Math.min(0, ...all)) / ticks)
  const max = Math.ceil(Math.max(1, ...all) / step) * step
  const min = Math.floor(Math.min(0, ...all) / step) * step
  const span = max - min || 1
  const yOf = (v: number) => bottom - ((v - min) / span) * (bottom - top)
  const n = Math.max(1, chart.labels.length)
  const band = (right - left) / n
  const fmt = (v: number) => (Math.abs(v) >= 1000 ? `${Math.round(v / 100) / 10}k` : `${Math.round(v * 10) / 10}`).replace('.', ',')

  return (
    <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} style={{ display: 'block', overflow: 'visible' }}>
      {chart.title && (
        <text x={w / 2} y={fs * 1.3} textAnchor="middle" fontSize={fs * 1.15} fontWeight={600} fill={theme.text} fontFamily={font}>
          {chart.title}
        </text>
      )}
      {Array.from({ length: Math.round(span / step) + 1 }, (_, i) => {
        const v = min + step * i
        const y = yOf(v)
        return (
          <g key={i}>
            <line x1={left} x2={right} y1={y} y2={y} stroke="#e4e4e7" strokeWidth={1} />
            <text x={left - fs * 0.4} y={y + fs * 0.35} textAnchor="end" fontSize={fs} fill={theme.muted} fontFamily={font}>
              {fmt(v)}
            </text>
          </g>
        )
      })}
      {chart.labels.map((l, i) => (
        <text key={i} x={left + band * (i + 0.5)} y={bottom + fs * 1.3} textAnchor="middle" fontSize={fs} fill={theme.muted} fontFamily={font}>
          {l}
        </text>
      ))}
      {stacked
        ? chart.labels.map((_, i) => {
            const gw = band * 0.6
            const x = left + band * i + (band - gw) / 2
            let acc = 0
            return chart.series.map((s, si) => {
              const v = Math.max(0, s.values[i] ?? 0)
              const y0 = yOf(acc + v)
              const y1 = yOf(acc)
              acc += v
              return <rect key={`${si}-${i}`} x={x} y={y0} width={gw} height={Math.max(0, y1 - y0)} fill={colors[si % colors.length]} stroke="#ffffff" strokeWidth={0.75} />
            })
          })
        : chart.kind === 'bar'
        ? chart.series.map((s, si) => {
            const gw = band * 0.7
            const bw = gw / chart.series.length
            return s.values.map((v, i) => {
              const x = left + band * i + (band - gw) / 2 + si * bw
              const y0 = yOf(Math.max(0, v))
              const y1 = yOf(Math.min(0, v))
              return <rect key={`${si}-${i}`} x={x + 1} y={y0} width={Math.max(1, bw - 2)} height={Math.max(0, y1 - y0)} fill={colors[si % colors.length]} />
            })
          })
        : chart.series.map((s, si) => (
            <g key={si}>
              {chart.kind === 'area' && (
                <polygon
                  points={`${left + band * 0.5},${yOf(Math.max(min, 0))} ${s.values.map((v, i) => `${left + band * (i + 0.5)},${yOf(v)}`).join(' ')} ${left + band * (s.values.length - 0.5)},${yOf(Math.max(min, 0))}`}
                  fill={colors[si % colors.length]}
                  fillOpacity={0.25}
                  stroke="none"
                />
              )}
              <polyline
                points={s.values.map((v, i) => `${left + band * (i + 0.5)},${yOf(v)}`).join(' ')}
                fill="none"
                stroke={colors[si % colors.length]}
                strokeWidth={Math.max(2, fs / 5)}
                strokeLinejoin="round"
              />
              {s.values.map((v, i) => (
                <circle key={i} cx={left + band * (i + 0.5)} cy={yOf(v)} r={Math.max(2.5, fs / 4)} fill={colors[si % colors.length]} />
              ))}
            </g>
          ))}
      {legendH > 0 && <Legend items={chart.series.map((s) => s.name)} colors={colors} w={w} y={h - fs * 0.6} fs={fs} font={font} theme={theme} />}
    </svg>
  )
}

function Legend({ items, colors, w, y, fs, font, theme }: { items: string[]; colors: string[]; w: number; y: number; fs: number; font: string; theme: Theme }) {
  const widths = items.map((t) => fs * 1.4 + t.length * fs * 0.55 + fs)
  const total = widths.reduce((a, b) => a + b, 0)
  let x = Math.max(0, (w - total) / 2)
  return (
    <g>
      {items.map((t, i) => {
        const x0 = x
        x += widths[i]
        return (
          <g key={i}>
            <rect x={x0} y={y - fs * 0.8} width={fs * 0.8} height={fs * 0.8} rx={2} fill={colors[i % colors.length]} />
            <text x={x0 + fs * 1.2} y={y} fontSize={fs} fill={theme.text} fontFamily={font}>
              {t}
            </text>
          </g>
        )
      })}
    </g>
  )
}

interface PartProps {
  chart: ChartData
  w: number
  h: number
  theme: Theme
  fs: number
  legendH: number
  titleH: number
  colors: string[]
  font: string
}

const fmtNum = (v: number) => (Math.abs(v) >= 1000 ? `${Math.round(v / 100) / 10}k` : `${Math.round(v * 10) / 10}`).replace('.', ',')

function Title({ chart, w, fs, theme, font }: { chart: ChartData; w: number; fs: number; theme: Theme; font: string }) {
  return chart.title ? (
    <text x={w / 2} y={fs * 1.3} textAnchor="middle" fontSize={fs * 1.15} fontWeight={600} fill={theme.text} fontFamily={font}>
      {chart.title}
    </text>
  ) : null
}

/** Horizontal bars: categories down the left, values to the right. */
function BarH({ chart, w, h, theme, fs, legendH, titleH, colors, font }: PartProps) {
  const longest = Math.max(1, ...chart.labels.map((l) => l.length))
  const left = Math.min(w * 0.35, fs * 0.6 * longest + fs)
  const top = titleH + fs * 0.4
  const bottom = h - legendH - fs * 1.6
  const right = w - fs
  const all = chart.series.flatMap((s) => s.values)
  const step = niceStep((Math.max(1, ...all) - Math.min(0, ...all)) / 4)
  const max = Math.ceil(Math.max(1, ...all) / step) * step
  const min = Math.floor(Math.min(0, ...all) / step) * step
  const span = max - min || 1
  const xOf = (v: number) => left + ((v - min) / span) * (right - left)
  const n = Math.max(1, chart.labels.length)
  const band = (bottom - top) / n
  return (
    <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} style={{ display: 'block', overflow: 'visible' }}>
      <Title chart={chart} w={w} fs={fs} theme={theme} font={font} />
      {Array.from({ length: Math.round(span / step) + 1 }, (_, i) => {
        const v = min + step * i
        const x = xOf(v)
        return (
          <g key={i}>
            <line x1={x} x2={x} y1={top} y2={bottom} stroke="#e4e4e7" strokeWidth={1} />
            <text x={x} y={bottom + fs * 1.2} textAnchor="middle" fontSize={fs} fill={theme.muted} fontFamily={font}>
              {fmtNum(v)}
            </text>
          </g>
        )
      })}
      {chart.labels.map((l, i) => (
        <text key={i} x={left - fs * 0.4} y={top + band * (i + 0.5) + fs * 0.35} textAnchor="end" fontSize={fs} fill={theme.muted} fontFamily={font}>
          {l}
        </text>
      ))}
      {chart.series.map((s, si) => {
        const gh = band * 0.7
        const bh = gh / chart.series.length
        return s.values.map((v, i) => {
          const y = top + band * i + (band - gh) / 2 + si * bh
          const x0 = xOf(Math.min(0, v))
          const x1 = xOf(Math.max(0, v))
          return <rect key={`${si}-${i}`} x={x0} y={y + 1} width={Math.max(0, x1 - x0)} height={Math.max(1, bh - 2)} fill={colors[si % colors.length]} />
        })
      })}
      {legendH > 0 && <Legend items={chart.series.map((s) => s.name)} colors={colors} w={w} y={h - fs * 0.6} fs={fs} font={font} theme={theme} />}
    </svg>
  )
}

/** Scatter: labels are the x values (numbers), each series a set of points. */
function Scatter({ chart, w, h, theme, fs, legendH, titleH, colors, font }: PartProps) {
  const xs = chart.labels.map((l) => Number(String(l).replace(',', '.')) || 0)
  const left = fs * 3.2
  const top = titleH + fs * 0.6
  const bottom = h - legendH - fs * 1.8
  const right = w - fs
  const ys = chart.series.flatMap((s) => s.values)
  const ystep = niceStep((Math.max(1, ...ys) - Math.min(0, ...ys)) / 4)
  const ymax = Math.ceil(Math.max(1, ...ys) / ystep) * ystep
  const ymin = Math.floor(Math.min(0, ...ys) / ystep) * ystep
  const xstep = niceStep((Math.max(1, ...xs) - Math.min(0, ...xs)) / 5)
  const xmax = Math.ceil(Math.max(1, ...xs) / xstep) * xstep
  const xmin = Math.floor(Math.min(0, ...xs) / xstep) * xstep
  const xOf = (v: number) => left + ((v - xmin) / (xmax - xmin || 1)) * (right - left)
  const yOf = (v: number) => bottom - ((v - ymin) / (ymax - ymin || 1)) * (bottom - top)
  return (
    <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} style={{ display: 'block', overflow: 'visible' }}>
      <Title chart={chart} w={w} fs={fs} theme={theme} font={font} />
      {Array.from({ length: Math.round((ymax - ymin) / ystep) + 1 }, (_, i) => {
        const v = ymin + ystep * i
        return (
          <g key={`y${i}`}>
            <line x1={left} x2={right} y1={yOf(v)} y2={yOf(v)} stroke="#e4e4e7" strokeWidth={1} />
            <text x={left - fs * 0.4} y={yOf(v) + fs * 0.35} textAnchor="end" fontSize={fs} fill={theme.muted} fontFamily={font}>
              {fmtNum(v)}
            </text>
          </g>
        )
      })}
      {Array.from({ length: Math.round((xmax - xmin) / xstep) + 1 }, (_, i) => {
        const v = xmin + xstep * i
        return (
          <text key={`x${i}`} x={xOf(v)} y={bottom + fs * 1.3} textAnchor="middle" fontSize={fs} fill={theme.muted} fontFamily={font}>
            {fmtNum(v)}
          </text>
        )
      })}
      {chart.series.map((s, si) =>
        s.values.map((v, i) => <circle key={`${si}-${i}`} cx={xOf(xs[i] ?? 0)} cy={yOf(v)} r={Math.max(3, fs / 3.2)} fill={colors[si % colors.length]} />),
      )}
      {legendH > 0 && <Legend items={chart.series.map((s) => s.name)} colors={colors} w={w} y={h - fs * 0.6} fs={fs} font={font} theme={theme} />}
    </svg>
  )
}

/** 1, 2, 2.5 or 5 times a power of ten, at least `rough`. */
export function niceStep(rough: number): number {
  if (!(rough > 0)) return 1
  const mag = 10 ** Math.floor(Math.log10(rough))
  for (const f of [1, 2, 2.5, 5, 10]) if (f * mag >= rough) return f * mag
  return 10 * mag
}

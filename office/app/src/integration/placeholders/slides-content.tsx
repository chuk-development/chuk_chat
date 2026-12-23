import type { ReactNode } from 'react'

/*
 * Slide content, drawn on a fixed 960 x 540 stage and scaled to fit.
 * Colors are fixed (the slide stays white in dark mode).
 */

export const STAGE_W = 960
export const STAGE_H = 540
const ACCENT = '#ea580c'
const INK = '#09090b'
const MUTED = '#71717a'
const LINE = '#e4e4e7'

function Title({ children, selected }: { children: ReactNode; selected?: boolean }) {
  return (
    <div className="absolute" style={{ left: 64, top: 64, width: 832, height: 76 }}>
      <div className="flex h-full items-center px-3 text-[44px] font-semibold tracking-tight" style={{ color: INK }}>
        {children}
      </div>
      {selected && <SelectionFrame />}
    </div>
  )
}

/** 1px accent border with 8 square 8x8 handles (white fill, accent border). */
function SelectionFrame() {
  const pos = [
    [0, 0],
    [50, 0],
    [100, 0],
    [0, 50],
    [100, 50],
    [0, 100],
    [50, 100],
    [100, 100],
  ]
  return (
    <div className="pointer-events-none absolute inset-0" style={{ border: `1px solid ${ACCENT}` }}>
      {pos.map(([x, y]) => (
        <span
          key={`${x}-${y}`}
          className="absolute"
          style={{
            left: `${x}%`,
            top: `${y}%`,
            width: 8,
            height: 8,
            transform: 'translate(-50%, -50%)',
            background: '#fff',
            border: `1px solid ${ACCENT}`,
          }}
        />
      ))}
    </div>
  )
}

function Kicker({ children }: { children: ReactNode }) {
  return (
    <div className="absolute text-[15px] font-medium" style={{ left: 76, top: 30, color: MUTED }}>
      {children}
    </div>
  )
}

function Roadmap({ selected }: { selected?: boolean }) {
  const cols: { q: string; lines: string[] }[] = [
    { q: 'Q1', lines: ['Neue Website live', 'Kundenportal Beta', 'Team auf 12 Personen'] },
    { q: 'Q2', lines: ['App für iOS und Android', 'Zahlung per Rechnung'] },
    { q: 'Q3/Q4', lines: ['Ausbau Österreich', 'Partnerprogramm', 'Version 2.0'] },
  ]
  return (
    <>
      <Kicker>Chuk Development · 2027</Kicker>
      <Title selected={selected}>Roadmap 2027</Title>
      {/* Timeline */}
      <div className="absolute" style={{ left: 76, top: 184, width: 808, height: 2, background: LINE }} />
      {cols.map((c, i) => {
        const left = 76 + i * 280
        return (
          <div key={c.q} className="absolute" style={{ left, top: 176, width: 248 }}>
            <span className="block rounded-full" style={{ width: 18, height: 18, background: ACCENT }} />
            <div className="mt-6 text-[28px] font-semibold" style={{ color: INK }}>
              {c.q}
            </div>
            <div className="mt-3" style={{ width: 40, height: 3, background: ACCENT }} />
            <ul className="mt-5 space-y-3">
              {c.lines.map((l) => (
                <li key={l} className="flex items-center gap-3 text-[19px]" style={{ color: INK }}>
                  <span className="shrink-0 rounded-full" style={{ width: 6, height: 6, background: MUTED }} />
                  {l}
                </li>
              ))}
            </ul>
          </div>
        )
      })}
      <div className="absolute text-[13px]" style={{ left: 76, bottom: 28, color: MUTED }}>
        Stand Dezember 2026
      </div>
    </>
  )
}

function Cover() {
  return (
    <>
      <div className="absolute" style={{ left: 76, top: 76, width: 56, height: 6, background: ACCENT }} />
      <div className="absolute text-[64px] leading-[1.05] font-semibold tracking-tight" style={{ left: 72, top: 200, color: INK }}>
        Roadmap 2027
      </div>
      <div className="absolute text-[24px]" style={{ left: 76, top: 290, color: MUTED }}>
        Was wir im nächsten Jahr bauen
      </div>
      <div className="absolute text-[15px]" style={{ left: 76, bottom: 56, color: MUTED }}>
        Chuk Development · Dezember 2026
      </div>
      <div className="absolute rounded-full" style={{ right: -120, top: 120, width: 420, height: 420, border: `2px solid ${LINE}` }} />
      <div className="absolute rounded-full" style={{ right: 60, top: 300, width: 28, height: 28, background: ACCENT }} />
    </>
  )
}

function Goals() {
  const goals = [
    ['3', 'neue Produkte'],
    ['40 %', 'mehr Umsatz'],
    ['12', 'Personen im Team'],
  ]
  return (
    <>
      <Title>Ziele</Title>
      {goals.map(([n, l], i) => (
        <div key={l} className="absolute" style={{ left: 76 + i * 280, top: 210, width: 240 }}>
          <div className="text-[72px] leading-none font-semibold tracking-tight" style={{ color: i === 1 ? ACCENT : INK }}>
            {n}
          </div>
          <div className="mt-4 text-[22px]" style={{ color: MUTED }}>
            {l}
          </div>
        </div>
      ))}
    </>
  )
}

function Team() {
  return (
    <>
      <Title>Team</Title>
      {[0, 1, 2, 3].map((i) => (
        <div key={i} className="absolute flex flex-col items-center" style={{ left: 96 + i * 200, top: 200, width: 160 }}>
          <span className="rounded-full" style={{ width: 96, height: 96, background: '#f4f4f5', border: `2px solid ${LINE}` }} />
          <span className="mt-4 rounded-full" style={{ width: 110, height: 12, background: '#d4d4d8' }} />
          <span className="mt-2 rounded-full" style={{ width: 80, height: 10, background: LINE }} />
        </div>
      ))}
    </>
  )
}

function Budget() {
  const bars = [140, 180, 220, 260]
  return (
    <>
      <Title>Budget</Title>
      <div className="absolute" style={{ left: 96, top: 440, width: 560, height: 2, background: LINE }} />
      {bars.map((h, i) => (
        <div
          key={i}
          className="absolute"
          style={{ left: 128 + i * 130, top: 440 - h, width: 72, height: h, background: i === 3 ? ACCENT : '#d4d4d8' }}
        />
      ))}
      <div className="absolute text-[20px]" style={{ left: 720, top: 220, width: 200, color: INK }}>
        412.300 €
        <div className="mt-2 text-[15px]" style={{ color: MUTED }}>
          Umsatzziel 2027
        </div>
      </div>
    </>
  )
}

function NextSteps() {
  return (
    <>
      <Title>Nächste Schritte</Title>
      {['Budget freigeben', 'Team einstellen', 'Kick-off im Januar'].map((t, i) => (
        <div key={t} className="absolute flex items-center gap-5 text-[26px]" style={{ left: 88, top: 200 + i * 80, color: INK }}>
          <span
            className="flex items-center justify-center rounded-full text-[18px] font-semibold text-white"
            style={{ width: 40, height: 40, background: i === 0 ? ACCENT : INK }}
          >
            {i + 1}
          </span>
          {t}
        </div>
      ))}
    </>
  )
}

export const SLIDES: ((p: { selected?: boolean }) => ReactNode)[] = [Cover, Roadmap, Goals, Team, Budget, NextSteps]

/** A slide rendered at the given width (16:9). */
export function SlideRender({
  index,
  width,
  selected,
  className,
}: {
  index: number
  width: number
  selected?: boolean
  className?: string
}) {
  const scale = width / STAGE_W
  const Content = SLIDES[index]
  return (
    <div className={className} style={{ width, height: (width * 9) / 16, position: 'relative', overflow: 'hidden', background: '#fff' }}>
      <div
        className="font-sans"
        style={{
          position: 'absolute',
          left: 0,
          top: 0,
          width: STAGE_W,
          height: STAGE_H,
          transform: `scale(${scale})`,
          transformOrigin: '0 0',
        }}
      >
        <Content selected={selected} />
      </div>
    </div>
  )
}

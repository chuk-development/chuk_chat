import { memo } from 'react'
import type { PageLayout } from '../extensions/pagination'

const PX_PER_CM = 794 / 21

/** Ruler like Word: cm ticks from the left text margin, grey margins. Scaled with the zoom. */
export const Ruler = memo(function Ruler({ layout, zoom, left, indentPx }: { layout: PageLayout; zoom: number; left: number; indentPx: number }) {
  const { pageW, margin } = layout
  const items = []
  const startCm = -Math.floor(margin.left / PX_PER_CM)
  const endCm = Math.floor((pageW - margin.left) / PX_PER_CM)
  for (let cm = startCm; cm <= endCm; cm++) {
    const x = margin.left + cm * PX_PER_CM
    if (x < 2 || x > pageW - 2) continue
    const showNumber = cm !== 0 && cm % 2 === 0
    if (showNumber) {
      items.push(
        <span key={cm} className="od-ruler-num" style={{ left: x * zoom }}>
          {Math.abs(cm)}
        </span>,
      )
    } else items.push(<span key={cm} className="od-ruler-tick" style={{ left: x * zoom, height: 6 }} />)
    const hx = x + PX_PER_CM / 2
    if (hx < pageW - 2) items.push(<span key={`h${cm}`} className="od-ruler-tick half" style={{ left: hx * zoom, height: 4 }} />)
  }
  return (
    <div className="od-ruler" aria-label="Lineal">
      <div className="od-ruler-inner" style={{ left, width: pageW * zoom }}>
        <div className="od-ruler-margin" style={{ left: 0, width: margin.left * zoom }} />
        <div className="od-ruler-margin" style={{ right: 0, width: margin.right * zoom }} />
        {items}
        <span className="od-ruler-indent" style={{ left: (margin.left + indentPx) * zoom }} title="Einzug" />
      </div>
    </div>
  )
})

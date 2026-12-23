import { useLayoutEffect, useRef, useState, type ReactNode } from 'react'

import { BlankSlide, SlideContent, SlideStage } from '@/components/preview/Previews'
import { findTemplate } from '@/lib/templates'
import { cn } from '@/lib/utils'

import { SLIDES, SlideRender } from './slides-content'
import type { PlaceholderViewProps } from './types'

const NOTES_H = 96
const GAP = 32

type SlideFn = (p: { selected?: boolean; width: number; className?: string }) => ReactNode

/** Slides of the placeholder deck for a template. */
export function slidesFor(template: string): SlideFn[] {
  if (template === 'slides-roadmap') {
    return SLIDES.map((_, i) => (p) => <SlideRender index={i} width={p.width} selected={p.selected} className={p.className} />)
  }
  const t = findTemplate(template)?.slide
  if (t) {
    const s = t
    return [
      (p) => (
        <SlideStage width={p.width} className={p.className} background={s.dark ? '#18181b' : '#fff'}>
          <SlideContent s={s} />
        </SlideStage>
      ),
      (p) => (
        <SlideStage width={p.width} className={p.className}>
          <SlideContent s={{ layout: 'columns', title: 'Überblick', items: ['Ziel', 'Weg', 'Ergebnis'] }} />
        </SlideStage>
      ),
    ]
  }
  return [
    (p) => (
      <SlideStage width={p.width} className={p.className}>
        <BlankSlide hints={p.width > 400} />
      </SlideStage>
    ),
  ]
}

export function SlidesPlaceholder({ template, state, run }: PlaceholderViewProps) {
  const stageRef = useRef<HTMLDivElement>(null)
  const [slideW, setSlideW] = useState(800)
  const deck = slidesFor(template)
  const current = Math.min(Math.max(1, Number(state.slide ?? (template === 'slides-roadmap' ? 2 : 1))), deck.length) - 1
  const showNotes = state.notes !== false
  const zoom = Number(state.zoom ?? 100) / 100
  const sorter = state.viewMode === 'sorter'

  useLayoutEffect(() => {
    const el = stageRef.current
    if (!el) return
    const update = () => {
      const r = el.getBoundingClientRect()
      const availW = r.width - GAP * 2
      const availH = r.height - GAP * 2
      setSlideW(Math.max(160, Math.floor(Math.min(availW, (availH * 16) / 9) * zoom)))
    }
    update()
    const ro = new ResizeObserver(update)
    ro.observe(el)
    return () => ro.disconnect()
  }, [zoom, sorter])

  if (sorter) {
    return (
      <div className="min-w-0 flex-1 overflow-auto bg-canvas p-8" data-editor-placeholder="slides">
        <ol className="grid grid-cols-[repeat(auto-fill,minmax(240px,1fr))] gap-6">
          {deck.map((S, i) => (
            <li key={i} className="flex flex-col gap-2">
              <button type="button" aria-label={`Folie ${i + 1}`} onClick={() => run?.('slide.select', { value: i + 1 })} className={cn('overflow-hidden rounded-[4px] border bg-white', i === current ? 'border-type ring-2 ring-type' : 'hover:border-ring')}>
                <S width={240} />
              </button>
              <span className="text-xs text-muted-foreground tabular-nums">{i + 1}</span>
            </li>
          ))}
        </ol>
      </div>
    )
  }

  const Current = deck[current]
  return (
    <div className="flex min-w-0 flex-1 bg-canvas" data-editor-placeholder="slides">
      <div className="w-[200px] shrink-0 overflow-y-auto border-r bg-background max-md:hidden">
        <ol className="flex flex-col gap-3 py-3 pr-1 pl-1.5" aria-label="Folien">
          {deck.map((S, i) => (
            <li key={i} className="flex items-start gap-1.5">
              <span className={cn('w-3 pt-0.5 text-right text-xs tabular-nums', i === current ? 'font-medium text-foreground' : 'text-muted-foreground')}>{i + 1}</span>
              <button
                type="button"
                aria-label={`Folie ${i + 1}`}
                aria-current={i === current ? 'true' : undefined}
                onClick={() => run?.('slide.select', { value: i + 1 })}
                className={cn('overflow-hidden rounded-[4px] border', i === current ? 'border-type ring-2 ring-type' : 'border-border hover:border-ring')}
              >
                <S width={166} />
              </button>
            </li>
          ))}
        </ol>
      </div>
      <div className="flex min-w-0 flex-1 flex-col">
        <div ref={stageRef} className="flex min-h-0 flex-1 items-center justify-center overflow-auto">
          <Current width={slideW} selected={template === 'slides-roadmap' && current === 1} className="shadow-sm ring-1 ring-black/5" />
        </div>
        {showNotes && (
          <div className="shrink-0 px-8 pb-4 max-md:px-3">
            <div className="flex items-start rounded-md border bg-background px-3 py-2.5 text-[13px] text-muted-foreground" style={{ height: NOTES_H }}>
              Klicken Sie, um Notizen hinzuzufügen
            </div>
          </div>
        )}
      </div>
    </div>
  )
}

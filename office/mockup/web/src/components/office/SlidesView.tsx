import { useLayoutEffect, useRef, useState } from 'react'

import { ScrollArea } from '@/components/ui/scroll-area'
import { cn } from '@/lib/utils'

import { SLIDES, SlideRender } from './slides-content'

const NOTES_H = 96
const GAP = 32

export function SlidesView() {
  const stageRef = useRef<HTMLDivElement>(null)
  const [slideW, setSlideW] = useState(800)

  useLayoutEffect(() => {
    const el = stageRef.current
    if (!el) return
    const update = () => {
      const r = el.getBoundingClientRect()
      const availW = r.width - GAP * 2
      const availH = r.height - GAP * 2
      setSlideW(Math.floor(Math.min(availW, (availH * 16) / 9)))
    }
    update()
    const ro = new ResizeObserver(update)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  return (
    <div className="flex min-w-0 flex-1 bg-canvas">
      {/* Thumbnail rail */}
      <ScrollArea className="w-[200px] shrink-0 border-r bg-background">
        <ol className="flex flex-col gap-3 py-3 pr-1 pl-1.5">
          {SLIDES.map((_, i) => (
            <li key={i} className="flex items-start gap-1.5">
              <span
                className={cn(
                  'w-3 pt-0.5 text-right text-xs tabular-nums',
                  i === 1 ? 'font-medium text-foreground' : 'text-muted-foreground',
                )}
              >
                {i + 1}
              </span>
              <button
                type="button"
                aria-label={`Folie ${i + 1}`}
                className={cn(
                  'overflow-hidden rounded-[4px] border',
                  i === 1 ? 'border-type ring-2 ring-type' : 'border-border hover:border-ring',
                )}
              >
                <SlideRender index={i} width={166} />
              </button>
            </li>
          ))}
        </ol>
      </ScrollArea>

      {/* Stage + notes */}
      <div className="flex min-w-0 flex-1 flex-col">
        <div ref={stageRef} className="flex min-h-0 flex-1 items-center justify-center">
          <SlideRender index={1} width={slideW} selected className="shadow-sm ring-1 ring-black/5" />
        </div>
        <div className="shrink-0 px-8 pb-4">
          <div
            className="flex items-start rounded-md border bg-background px-3 py-2.5 text-[13px] text-muted-foreground"
            style={{ height: NOTES_H }}
          >
            Klicken Sie, um Notizen hinzuzufügen
          </div>
        </div>
      </div>
    </div>
  )
}

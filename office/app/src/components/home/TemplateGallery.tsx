import { Plus } from 'lucide-react'
import { useLayoutEffect, useRef, useState } from 'react'

import { TemplateThumb } from '@/components/preview/Previews'
import { APP_ORDER, APPS } from '@/lib/apps'
import { templatesFor, type Template } from '@/lib/templates'
import { cn } from '@/lib/utils'
import type { AppId } from '@/integration/types'

function Card({ app, template, label, sub, onClick, width }: { app: AppId; template?: Template; label: string; sub?: string; onClick: () => void; width: number }) {
  return (
    <button
      type="button"
      onClick={onClick}
      data-template={template?.id ?? `${app}-blank`}
      className="group flex shrink-0 flex-col gap-2 rounded-lg text-left outline-none focus-visible:ring-2 focus-visible:ring-ring"
      style={{ width }}
    >
      <span className="relative block overflow-hidden rounded-lg border bg-canvas transition-colors group-hover:border-ring">
        {template ? (
          <TemplateThumb app={app} template={template} width={width - 2} />
        ) : (
          <span className="flex items-center justify-center bg-page" style={{ width: width - 2, height: Math.round(((width - 2) * 3) / 4) }}>
            <span className="flex size-10 items-center justify-center rounded-full border border-page-border bg-page text-page-foreground transition-colors group-hover:bg-page-subtle">
              <Plus className="size-5" strokeWidth={1.75} />
            </span>
          </span>
        )}
      </span>
      <span className="flex min-w-0 flex-col gap-0.5 px-0.5">
        <span className="truncate text-[13px] leading-5 font-medium">{label}</span>
        {sub && <span className="truncate text-xs leading-4 text-muted-foreground">{sub}</span>}
      </span>
    </button>
  )
}

/** Blank + 6 templates for the chosen type, with a type switch. */
export function TemplateGallery({ onCreate, initialApp = 'docs', fixedApp, cardWidth = 146, wrap }: { onCreate: (app: AppId, template?: string) => void; initialApp?: AppId; fixedApp?: AppId; cardWidth?: number; wrap?: boolean }) {
  const [app, setApp] = useState<AppId>(fixedApp ?? initialApp)
  const list = templatesFor(app)
  const rowRef = useRef<HTMLDivElement>(null)
  const [w, setW] = useState(cardWidth)
  // One row of 7 cards that fills the width (min cardWidth, then scroll).
  useLayoutEffect(() => {
    const el = rowRef.current
    if (!el || wrap) return
    const update = () => setW(Math.max(cardWidth, Math.floor((el.clientWidth - 6 * 16) / 7)))
    update()
    const ro = new ResizeObserver(update)
    ro.observe(el)
    return () => ro.disconnect()
  }, [cardWidth, wrap])
  return (
    <div className="flex flex-col gap-4">
      {!fixedApp && (
        <div role="tablist" aria-label="Dateityp" className="flex w-fit items-center gap-1 rounded-lg bg-muted p-1">
          {APP_ORDER.map((a) => {
            const Icon = APPS[a].icon
            const active = a === app
            return (
              <button
                key={a}
                type="button"
                role="tab"
                aria-selected={active}
                onClick={() => setApp(a)}
                className={cn(
                  'flex h-7 items-center gap-1.5 rounded-md px-2.5 text-[13px] transition-colors outline-none focus-visible:ring-2 focus-visible:ring-ring',
                  active ? 'bg-background font-medium text-foreground shadow-xs' : 'text-muted-foreground hover:text-foreground',
                )}
              >
                <span className="flex size-4 items-center justify-center" style={{ color: active ? `var(--accent-${a})` : undefined }}>
                  <Icon className="size-4" strokeWidth={1.75} />
                </span>
                {APPS[a].label}
              </button>
            )
          })}
        </div>
      )}
      <div ref={rowRef} className={cn('flex gap-4', wrap ? 'flex-wrap' : 'overflow-x-auto pb-1 [scrollbar-width:none]')} data-gallery={app}>
        <Card app={app} label={APPS[app].label === 'Dokument' ? 'Leeres Dokument' : APPS[app].label === 'Tabelle' ? 'Leere Tabelle' : 'Leere Präsentation'} sub="Ohne Vorlage" onClick={() => onCreate(app)} width={w} />
        {list.map((t) => (
          <Card key={t.id} app={app} template={t} label={t.name} sub={t.description} onClick={() => onCreate(app, t.id)} width={w} />
        ))}
      </div>
    </div>
  )
}

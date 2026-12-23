import { Plus } from 'lucide-react'
import { useLayoutEffect, useRef, useState } from 'react'

import { TemplateThumb } from '@/components/preview/Previews'
import type { AppId } from '@/integration/types'
import { APP_ORDER, APPS, appLabel } from '@/lib/apps'
import { useLang, useT, type I18nKey } from '@/lib/i18n'
import { TEMPLATE_CATEGORIES, templatesFor, templateText, type Template, type TemplateCategory } from '@/lib/templates'
import { cn } from '@/lib/utils'

const BLANK_KEY: Record<AppId, I18nKey> = { docs: 'templates.blankDocs', sheets: 'templates.blankSheets', slides: 'templates.blankSlides' }
export const CATEGORY_KEY: Record<TemplateCategory, I18nKey> = {
  business: 'templates.catBusiness',
  finance: 'templates.catFinance',
  projects: 'templates.catProjects',
  personal: 'templates.catPersonal',
  education: 'templates.catEducation',
}

/** Thumbnail that scales to the card width (used in the wrapping grid). */
function FluidThumb({ app, template }: { app: AppId; template?: Template }) {
  const ref = useRef<HTMLSpanElement>(null)
  const [w, setW] = useState(0)
  useLayoutEffect(() => {
    const el = ref.current
    if (!el) return
    const update = () => setW(el.clientWidth)
    update()
    const ro = new ResizeObserver(update)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  return (
    <span ref={ref} className="relative block aspect-[4/3] w-full overflow-hidden">
      {w > 0 &&
        (template ? (
          <TemplateThumb app={app} template={template} width={w} />
        ) : (
          <span className="flex h-full w-full items-center justify-center bg-page">
            <span className="flex size-10 items-center justify-center rounded-full border border-page-border bg-page text-page-foreground transition-colors group-hover:bg-page-subtle">
              <Plus className="size-5" strokeWidth={1.75} />
            </span>
          </span>
        ))}
    </span>
  )
}

function Card({ app, template, label, sub, onClick, width }: { app: AppId; template?: Template; label: string; sub?: string; onClick: () => void; width?: number }) {
  return (
    <button
      type="button"
      onClick={onClick}
      data-template={template?.id ?? `${app}-blank`}
      className={cn('group flex min-w-0 flex-col gap-2 rounded-lg text-left outline-none focus-visible:ring-2 focus-visible:ring-ring', width !== undefined && 'shrink-0')}
      style={width !== undefined ? { width } : undefined}
      title={sub ? `${label}: ${sub}` : label}
    >
      <span className="relative block overflow-hidden rounded-lg border bg-canvas transition-colors group-hover:border-ring">
        {width !== undefined ? (
          template ? (
            <TemplateThumb app={app} template={template} width={width - 2} />
          ) : (
            <span className="flex items-center justify-center bg-page" style={{ width: width - 2, height: Math.round(((width - 2) * 3) / 4) }}>
              <span className="flex size-10 items-center justify-center rounded-full border border-page-border bg-page text-page-foreground transition-colors group-hover:bg-page-subtle">
                <Plus className="size-5" strokeWidth={1.75} />
              </span>
            </span>
          )
        ) : (
          <FluidThumb app={app} template={template} />
        )}
      </span>
      <span className="flex w-full min-w-0 flex-col gap-0.5 px-0.5">
        <span className="truncate text-[13px] leading-5 font-medium">{label}</span>
        {/* Two lines: on a phone the description of a narrow card was cut after a few words. */}
        {sub && <span className="line-clamp-2 min-h-8 text-xs leading-4 break-words text-muted-foreground">{sub}</span>}
      </span>
    </button>
  )
}

function TypeTabs({ app, setApp }: { app: AppId; setApp: (a: AppId) => void }) {
  const t = useT()
  const lang = useLang()
  return (
    <div role="tablist" aria-label={t('templates.type')} className="flex w-fit max-w-full items-center gap-1 overflow-x-auto rounded-lg bg-muted p-1 [scrollbar-width:none]">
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
            className={cn('flex h-7 shrink-0 items-center gap-1.5 rounded-md px-2.5 text-[13px] transition-colors outline-none focus-visible:ring-2 focus-visible:ring-ring', active ? 'bg-background font-medium text-foreground shadow-xs' : 'text-muted-foreground hover:text-foreground')}
          >
            <span className="flex size-4 items-center justify-center" style={{ color: active ? `var(--accent-${a})` : undefined }}>
              <Icon className="size-4" strokeWidth={1.75} />
            </span>
            {appLabel(a, lang)}
          </button>
        )
      })}
    </div>
  )
}

/**
 * Blank + templates for the chosen type, with a type switch. One scrolling
 * row (home), or a wrapping grid whose cards share the width (backstage,
 * gallery page, phone).
 */
export function TemplateGallery({
  onCreate,
  initialApp = 'docs',
  fixedApp,
  cardWidth = 146,
  wrap,
  category,
}: {
  onCreate: (app: AppId, template?: string) => void
  initialApp?: AppId
  fixedApp?: AppId
  cardWidth?: number
  wrap?: boolean
  category?: TemplateCategory | 'all'
}) {
  const t = useT()
  const lang = useLang()
  const [app, setApp] = useState<AppId>(fixedApp ?? initialApp)
  const list = templatesFor(app).filter((x) => !category || category === 'all' || x.category === category)
  const rowRef = useRef<HTMLDivElement>(null)
  const [w, setW] = useState(cardWidth)
  // One row that fills the width with whole cards (min cardWidth, then scroll).
  useLayoutEffect(() => {
    const el = rowRef.current
    if (!el || wrap) return
    const update = () => {
      const n = Math.max(1, Math.floor((el.clientWidth + 16) / (cardWidth + 16)))
      setW(Math.max(cardWidth, Math.floor((el.clientWidth - (n - 1) * 16) / n)))
    }
    update()
    const ro = new ResizeObserver(update)
    ro.observe(el)
    return () => ro.disconnect()
  }, [cardWidth, wrap])
  const blank = !category || category === 'all'
  return (
    <div className="flex flex-col gap-4">
      {!fixedApp && <TypeTabs app={app} setApp={setApp} />}
      <div
        ref={rowRef}
        className={cn(wrap ? 'grid gap-4' : 'flex gap-4 overflow-x-auto pb-1 [scrollbar-width:none]')}
        style={wrap ? { gridTemplateColumns: `repeat(auto-fill, minmax(${cardWidth}px, 1fr))` } : undefined}
        data-gallery={app}
      >
        {blank && <Card app={app} label={t(BLANK_KEY[app])} sub={t('templates.noTemplate')} onClick={() => onCreate(app)} width={wrap ? undefined : w} />}
        {list.map((x) => {
          const tx = templateText(x, lang)
          return <Card key={x.id} app={app} template={x} label={tx.name} sub={tx.description} onClick={() => onCreate(app, x.id)} width={wrap ? undefined : w} />
        })}
      </div>
    </div>
  )
}

/** Category chips of the gallery page. */
export function CategoryChips({ value, onChange }: { value: TemplateCategory | 'all'; onChange: (c: TemplateCategory | 'all') => void }) {
  const t = useT()
  return (
    <div role="radiogroup" aria-label={t('templates.category')} className="flex flex-wrap gap-1.5">
      {(['all', ...TEMPLATE_CATEGORIES] as const).map((c) => (
        <button
          key={c}
          type="button"
          role="radio"
          aria-checked={value === c}
          onClick={() => onChange(c)}
          data-category={c}
          className={cn('h-7 rounded-full border px-3 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring', value === c ? 'border-foreground bg-foreground text-background' : 'text-muted-foreground hover:text-foreground')}
        >
          {c === 'all' ? t('templates.catAll') : t(CATEGORY_KEY[c])}
        </button>
      ))}
    </div>
  )
}

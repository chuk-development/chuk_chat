import { ChevronDown, ChevronUp, Sparkles } from 'lucide-react'
import { useRef, type KeyboardEvent } from 'react'

import { useT, useTr } from '@/lib/i18n'
import { cn } from '@/lib/utils'

import { IconButton } from './common'

interface RibbonTabsProps {
  tabs: string[]
  active: string
  onSelect: (tab: string) => void
  collapsed: boolean
  onToggleCollapsed: () => void
  showCollapse?: boolean
}

/** Office-style tab strip. Arrow keys move between tabs (and select them), "Datei" opens on Enter. */
export function RibbonTabs({ tabs, active, onSelect, collapsed, onToggleCollapsed, showCollapse = true }: RibbonTabsProps) {
  const ref = useRef<HTMLDivElement>(null)
  const t = useT()
  const tr = useTr()
  const onKeyDown = (e: KeyboardEvent) => {
    if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(e.key)) return
    const items = [...(ref.current?.querySelectorAll<HTMLButtonElement>('[role=tab]') ?? [])]
    const i = items.indexOf(document.activeElement as HTMLButtonElement)
    if (i < 0) return
    e.preventDefault()
    const n = e.key === 'Home' ? 0 : e.key === 'End' ? items.length - 1 : (i + (e.key === 'ArrowRight' ? 1 : -1) + items.length) % items.length
    items[n].focus()
    const tab = tabs[n]
    if (tab !== 'Datei') onSelect(tab)
  }
  return (
    <nav className="flex h-9 shrink-0 items-stretch border-b px-2" aria-label={t('ribbon.label')} data-print-hide="">
      <div ref={ref} role="tablist" aria-label={t('ribbon.tabs')} className="flex min-w-0 items-stretch overflow-x-auto [scrollbar-width:none]" onKeyDown={onKeyDown}>
        {tabs.map((tab) => {
          const isActive = tab === active
          return (
            <button
              key={tab}
              role="tab"
              type="button"
              id={`tab-${tab}`}
              aria-selected={isActive}
              aria-haspopup={tab === 'Datei' ? 'dialog' : undefined}
              tabIndex={isActive ? 0 : -1}
              data-tab={tab}
              onClick={() => onSelect(tab)}
              className={cn(
                'relative flex shrink-0 items-center gap-1.5 px-2.5 text-[13px] whitespace-nowrap transition-colors outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset',
                isActive ? 'font-medium text-foreground' : 'text-muted-foreground hover:text-foreground',
              )}
            >
              {tab === 'KI' && <Sparkles className="size-3.5" strokeWidth={1.75} aria-hidden />}
              {tr(tab)}
              {isActive && <span className="absolute inset-x-2.5 bottom-0 h-0.5 rounded-full bg-type" aria-hidden />}
            </button>
          )
        })}
      </div>
      {showCollapse && (
        <div className="ml-auto flex items-center pl-2">
          <IconButton icon={collapsed ? ChevronDown : ChevronUp} label={collapsed ? t('ribbon.show') : t('ribbon.collapse')} size={28} onClick={onToggleCollapsed} aria-expanded={!collapsed} />
        </div>
      )}
    </nav>
  )
}

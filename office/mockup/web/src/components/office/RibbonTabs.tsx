import { ChevronDown, ChevronUp, Sparkles } from 'lucide-react'

import { cn } from '@/lib/utils'

import { IconButton } from './common'

interface RibbonTabsProps {
  tabs: string[]
  active: string
  onSelect: (tab: string) => void
  collapsed: boolean
  onToggleCollapsed: () => void
}

export function RibbonTabs({ tabs, active, onSelect, collapsed, onToggleCollapsed }: RibbonTabsProps) {
  return (
    <nav className="flex h-9 shrink-0 items-stretch border-b px-2" aria-label="Menüband">
      <div role="tablist" className="flex items-stretch">
        {tabs.map((tab) => {
          const isActive = tab === active
          return (
            <button
              key={tab}
              role="tab"
              type="button"
              aria-selected={isActive}
              onClick={() => onSelect(tab)}
              className={cn(
                'relative flex items-center gap-1.5 px-2.5 text-[13px] whitespace-nowrap transition-colors outline-none',
                isActive ? 'font-medium text-foreground' : 'text-muted-foreground hover:text-foreground',
              )}
            >
              {tab === 'KI' && <Sparkles className="size-3.5" strokeWidth={1.75} />}
              {tab}
              {isActive && <span className="absolute inset-x-2.5 bottom-0 h-0.5 rounded-full bg-type" />}
            </button>
          )
        })}
      </div>
      <div className="ml-auto flex items-center">
        <IconButton
          icon={collapsed ? ChevronDown : ChevronUp}
          label={collapsed ? 'Menüband anzeigen' : 'Menüband reduzieren'}
          size={28}
          onClick={onToggleCollapsed}
        />
      </div>
    </nav>
  )
}

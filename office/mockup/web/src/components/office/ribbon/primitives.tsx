import type { LucideIcon } from 'lucide-react'
import { Fragment, type ReactNode } from 'react'

import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { ToggleGroup, ToggleGroupItem } from '@/components/ui/toggle-group'
import { cn } from '@/lib/utils'

import { IconButton, Tip } from '../common'

/*
 * Ribbon body: 92px high, padding 6px 8px, so each group is 80px:
 * a 64px control area, a 2px gap and a 14px group label.
 */

export function RibbonBody({ groups }: { groups: ReactNode[] }) {
  return (
    <div className="flex h-[92px] shrink-0 items-stretch overflow-hidden border-b px-2 py-1.5" role="toolbar">
      {groups.map((g, i) => (
        <Fragment key={i}>
          {i > 0 && <div className="mx-1.5 h-16 w-px shrink-0 self-start bg-border" aria-hidden />}
          {g}
        </Fragment>
      ))}
    </div>
  )
}

export function RibbonGroup({ label, children, className }: { label: string; children: ReactNode; className?: string }) {
  return (
    <section className="flex shrink-0 flex-col items-center gap-0.5 px-1" aria-label={label}>
      <div className={cn('flex h-16 items-center gap-1', className)}>{children}</div>
      <div className="h-3.5 text-center text-[11px] leading-[14px] whitespace-nowrap text-muted-foreground">{label}</div>
    </section>
  )
}

/** Two stacked rows of 28px controls (60px incl. 4px gap). */
export function Rows({ children, className }: { children: ReactNode; className?: string }) {
  return <div className={cn('flex flex-col justify-center gap-1', className)}>{children}</div>
}

export function Row({ children, className }: { children: ReactNode; className?: string }) {
  return <div className={cn('flex items-center gap-0.5', className)}>{children}</div>
}

/** Three stacked compact rows (3 x 20px + 2 x 2px gaps = 64px). */
export function Stack3({ children, className }: { children: ReactNode; className?: string }) {
  return <div className={cn('flex flex-col justify-center gap-0.5', className)}>{children}</div>
}

/** Large button: icon 20px above, 12px label below (max 2 lines). */
export function LargeButton({
  icon: Icon,
  label,
  tooltip,
  active,
}: {
  icon: LucideIcon
  label: string
  tooltip?: string
  active?: boolean
}) {
  return (
    <Tip label={tooltip ?? label.replace('\n', ' ')}>
      <button
        type="button"
        data-large-button=""
        className={cn(
          'flex h-[60px] min-w-14 shrink-0 flex-col items-center justify-start gap-1 rounded-md px-1.5 pt-2 text-xs leading-[14px] text-foreground transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring/50',
          active && 'bg-accent',
        )}
      >
        <span className="flex size-5 items-center justify-center">
          <Icon className="size-5" strokeWidth={1.6} />
        </span>
        <span className="text-center whitespace-pre-line">{label}</span>
      </button>
    </Tip>
  )
}

/** Small icon button, 28x28 (or 28x20 when compact, for 3-row stacks). */
export function SmallIcon({ icon, label, active, compact }: { icon: LucideIcon; label: string; active?: boolean; compact?: boolean }) {
  if (compact) {
    return (
      <Tip label={label}>
        <button
          type="button"
          aria-label={label}
          data-icon-button=""
          className="inline-flex h-5 w-7 items-center justify-center rounded-sm text-foreground transition-colors hover:bg-accent"
        >
          <IconGlyph icon={icon} />
        </button>
      </Tip>
    )
  }
  return <IconButton icon={icon} label={label} active={active} />
}

function IconGlyph({ icon: Icon }: { icon: LucideIcon }) {
  return <Icon className="size-4" strokeWidth={1.75} />
}

/** Small labeled button: 28px high (20px when compact), icon 16px + 12px label. */
export function SmallLabeled({
  icon: Icon,
  label,
  compact,
  chevron,
}: {
  icon: LucideIcon
  label: string
  compact?: boolean
  chevron?: boolean
}) {
  return (
    <button
      type="button"
      className={cn(
        'inline-flex items-center gap-1.5 rounded-sm px-1.5 text-xs whitespace-nowrap text-foreground transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring/50',
        compact ? 'h-5' : 'h-7',
      )}
    >
      <span className="flex size-4 items-center justify-center">
        <Icon className="size-4" strokeWidth={1.75} />
      </span>
      {label}
      {chevron && <ChevronTiny />}
    </button>
  )
}

function ChevronTiny() {
  return (
    <svg viewBox="0 0 10 10" className="size-2.5 text-muted-foreground" aria-hidden>
      <path d="M2.5 4 5 6.5 7.5 4" fill="none" stroke="currentColor" strokeWidth="1.25" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  )
}

/** Icon with a 3px color bar under it (font color, highlight). */
export function ColorIcon({ icon: Icon, label, color }: { icon: LucideIcon; label: string; color: string }) {
  return (
    <Tip label={label}>
      <button
        type="button"
        aria-label={label}
        className="inline-flex size-7 flex-col items-center justify-center gap-px rounded-sm text-foreground transition-colors hover:bg-accent"
      >
        <Icon className="size-4" strokeWidth={1.75} />
        <span className="h-[3px] w-4 rounded-[1px]" style={{ background: color }} />
      </button>
    </Tip>
  )
}

export function RibbonSelect({
  value,
  options,
  width,
  mono,
  label,
}: {
  value: string
  options: string[]
  width: number
  mono?: boolean
  label: string
}) {
  return (
    <Select defaultValue={value}>
      <SelectTrigger
        size="sm"
        aria-label={label}
        className={cn('px-2 text-xs shadow-none data-[size=sm]:h-7 [&_svg]:size-3.5', mono && 'font-mono')}
        style={{ width }}
      >
        <SelectValue />
      </SelectTrigger>
      <SelectContent className="text-xs">
        {options.map((o) => (
          <SelectItem key={o} value={o} className="text-xs">
            {o}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}

/** Toggle group of icon buttons (single choice), 28x28 each. */
export function IconToggleGroup({ items, value }: { items: { icon: LucideIcon; label: string; value: string }[]; value: string }) {
  return (
    <ToggleGroup type="single" defaultValue={value} spacing={0.5}>
      {items.map(({ icon: Icon, label, value: v }) => (
        <Tip key={v} label={label}>
          <ToggleGroupItem
            value={v}
            aria-label={label}
            data-icon-button=""
            className="size-7 min-w-7 rounded-sm p-0 text-foreground hover:bg-accent hover:text-foreground data-[state=on]:bg-accent"
          >
            <Icon className="size-4" strokeWidth={1.75} />
          </ToggleGroupItem>
        </Tip>
      ))}
    </ToggleGroup>
  )
}

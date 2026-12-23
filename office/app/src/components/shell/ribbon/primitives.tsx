import type { LucideIcon } from 'lucide-react'
import { Fragment, type ReactNode } from 'react'

import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { cn } from '@/lib/utils'

import { Tip } from '../common'

/*
 * Ribbon body: 92px high, padding 6px 8px, so each group is 80px:
 * a 64px control area, a 2px gap and a 14px group label.
 * Every control carries data-ribbon-item (roving focus) and data-cmd (tests).
 */

export interface ControlProps {
  cmd: string
  label: string
  icon: LucideIcon
  active?: boolean
  disabled?: boolean
  /** Not available (e.g. "Folgt"): looks disabled, keeps the tooltip. */
  soft?: boolean
  tooltip?: string
  onClick: () => void
}

export function RibbonBody({ groups, label }: { groups: ReactNode[]; label: string }) {
  return (
    <div className="flex h-[92px] shrink-0 items-stretch overflow-x-auto overflow-y-hidden border-b px-2 py-1.5 [scrollbar-width:none]" role="toolbar" aria-label={label} data-ribbon="full">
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
    <section className="flex shrink-0 flex-col items-center gap-0.5 px-1" aria-label={label} role="group">
      <div className={cn('flex h-16 items-center gap-1', className)}>{children}</div>
      <div className="h-3.5 text-center text-[11px] leading-[14px] whitespace-nowrap text-muted-foreground" aria-hidden>
        {label}
      </div>
    </section>
  )
}

export function Rows({ children, className }: { children: ReactNode; className?: string }) {
  return <div className={cn('flex flex-col justify-center gap-1', className)}>{children}</div>
}

export function Row({ children, className }: { children: ReactNode; className?: string }) {
  return <div className={cn('flex items-center gap-0.5', className)}>{children}</div>
}

export function Stack3({ children, className }: { children: ReactNode; className?: string }) {
  return <div className={cn('flex flex-col items-start justify-center gap-0.5', className)}>{children}</div>
}

const itemCls = 'outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:pointer-events-none disabled:opacity-40 aria-disabled:cursor-default aria-disabled:opacity-40 aria-disabled:hover:bg-transparent'

/** Large button: icon 20px above, 12px label below (max 2 lines). */
export function LargeButton({ cmd, icon: Icon, label, tooltip, active, disabled, onClick , soft}: ControlProps) {
  return (
    <Tip label={tooltip ?? label.replace('\n', ' ')}>
      <button
        type="button"
        data-ribbon-item=""
        data-cmd={cmd}
        data-large-button=""
        aria-pressed={active === undefined ? undefined : active}
        aria-label={label.replace('-\n', '').replace('\n', ' ')}
        disabled={disabled && !soft}
        aria-disabled={soft || undefined}
        data-unavailable={soft ? '' : undefined}
        onClick={soft ? undefined : onClick}
        tabIndex={-1}
        className={cn(
          'flex h-[60px] min-w-14 shrink-0 flex-col items-center justify-start gap-1 rounded-md px-1.5 pt-2 text-xs leading-[14px] text-foreground transition-colors hover:bg-accent',
          itemCls,
          active && 'bg-accent',
        )}
      >
        <span className="flex size-5 items-center justify-center">
          <Icon className="size-5" strokeWidth={1.6} aria-hidden />
        </span>
        <span className="text-center whitespace-pre-line">{label}</span>
      </button>
    </Tip>
  )
}

/** Small icon button, 28x28 (or 28x20 when compact, for 3-row stacks). */
export function SmallIcon({ cmd, icon: Icon, label, tooltip, active, disabled, onClick, compact , soft}: ControlProps & { compact?: boolean }) {
  return (
    <Tip label={tooltip ?? label}>
      <button
        type="button"
        aria-label={label}
        aria-pressed={active === undefined ? undefined : active}
        data-icon-button=""
        data-ribbon-item=""
        data-cmd={cmd}
        disabled={disabled && !soft}
        aria-disabled={soft || undefined}
        data-unavailable={soft ? '' : undefined}
        onClick={soft ? undefined : onClick}
        tabIndex={-1}
        className={cn('inline-flex shrink-0 items-center justify-center rounded-sm text-foreground transition-colors hover:bg-accent', itemCls, compact ? 'h-5 w-7' : 'size-7', active && 'bg-accent')}
      >
        <Icon className="size-4" strokeWidth={1.75} aria-hidden />
      </button>
    </Tip>
  )
}

/** Small labeled button: 28px high (20px when compact), icon 16px + 12px label. */
export function SmallLabeled({ cmd, icon: Icon, label, tooltip, active, disabled, onClick, compact, chevron , soft}: ControlProps & { compact?: boolean; chevron?: boolean }) {
  return (
    <Tip label={tooltip}>
      <button
        type="button"
        data-ribbon-item=""
        data-cmd={cmd}
        aria-pressed={active === undefined ? undefined : active}
        disabled={disabled && !soft}
        aria-disabled={soft || undefined}
        data-unavailable={soft ? '' : undefined}
        onClick={soft ? undefined : onClick}
        tabIndex={-1}
        className={cn('inline-flex items-center gap-1.5 rounded-sm px-1.5 text-xs whitespace-nowrap text-foreground transition-colors hover:bg-accent', itemCls, compact ? 'h-5' : 'h-7', active && 'bg-accent')}
      >
        <span className="flex size-4 items-center justify-center">
          <Icon className="size-4" strokeWidth={1.75} aria-hidden />
        </span>
        {label}
        {chevron && <ChevronTiny />}
      </button>
    </Tip>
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
export function ColorIcon({ cmd, icon: Icon, label, tooltip, color, disabled, onClick , soft}: ControlProps & { color: string }) {
  return (
    <Tip label={tooltip ?? label}>
      <button
        type="button"
        aria-label={label}
        data-ribbon-item=""
        data-cmd={cmd}
        disabled={disabled && !soft}
        aria-disabled={soft || undefined}
        data-unavailable={soft ? '' : undefined}
        onClick={soft ? undefined : onClick}
        tabIndex={-1}
        className={cn('inline-flex size-7 flex-col items-center justify-center gap-px rounded-sm text-foreground transition-colors hover:bg-accent', itemCls)}
      >
        <Icon className="size-4" strokeWidth={1.75} aria-hidden />
        <span className="h-[3px] w-4 rounded-[1px]" style={{ background: color }} />
      </button>
    </Tip>
  )
}

export function RibbonSelect({
  cmd,
  value,
  options,
  width,
  label,
  disabled,
  onChange,
  className,
}: {
  cmd: string
  value: string
  options: { value: string | number; label: string }[]
  width: number
  label: string
  disabled?: boolean
  onChange: (v: string) => void
  className?: string
}) {
  const known = options.some((o) => String(o.value) === value)
  return (
    <Select value={value} onValueChange={onChange} disabled={disabled}>
      <SelectTrigger
        size="sm"
        aria-label={label}
        data-ribbon-item=""
        data-cmd={cmd}
        tabIndex={-1}
        className={cn('shrink-0 px-2 text-xs shadow-none data-[size=sm]:h-7 [&_svg]:size-3.5', className)}
        style={{ width }}
      >
        <SelectValue />
      </SelectTrigger>
      <SelectContent className="text-xs">
        {!known && value !== '' && (
          <SelectItem value={value} className="text-xs">
            {value}
          </SelectItem>
        )}
        {options.map((o) => (
          <SelectItem key={String(o.value)} value={String(o.value)} className="text-xs">
            {o.label}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}

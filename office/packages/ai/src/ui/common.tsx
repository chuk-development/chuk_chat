import type { LucideIcon } from 'lucide-react'
import { Sparkles } from 'lucide-react'
import type { ComponentProps, ReactNode } from 'react'

import { Tooltip, TooltipContent, TooltipTrigger } from './components/ui/tooltip'
import { cn } from './lib/utils'

/** Wraps a control in a shadcn tooltip (from the mockup). */
export function Tip({ label, children, side = 'bottom' }: { label?: string; children: ReactNode; side?: 'top' | 'bottom' | 'left' | 'right' }) {
  if (!label) return <>{children}</>
  return (
    <Tooltip>
      <TooltipTrigger asChild>{children}</TooltipTrigger>
      <TooltipContent side={side}>{label}</TooltipContent>
    </Tooltip>
  )
}

interface IconButtonProps extends Omit<ComponentProps<'button'>, 'children'> {
  icon: LucideIcon
  label: string
  size?: number
  iconSize?: number
  active?: boolean
  tooltipSide?: 'top' | 'bottom' | 'left' | 'right'
}

/** Ghost icon button: the icon sits centered in a flex box (from the mockup). */
export function IconButton({ icon: Icon, label, size = 28, iconSize = 16, active, className, tooltipSide, ...rest }: IconButtonProps) {
  return (
    <Tip label={label} side={tooltipSide}>
      <button
        type="button"
        aria-label={label}
        aria-pressed={active}
        data-icon-button=""
        className={cn(
          'inline-flex shrink-0 items-center justify-center rounded-sm text-foreground transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring/50 disabled:pointer-events-none disabled:opacity-50',
          active && 'bg-accent',
          className,
        )}
        style={{ width: size, height: size }}
        {...rest}
      >
        <Icon style={{ width: iconSize, height: iconSize }} strokeWidth={1.75} />
      </button>
    </Tip>
  )
}

/** The AI has no own color: muted background, foreground Sparkles. */
export function AiAvatar({ size = 28, iconSize = 14, className }: { size?: number; iconSize?: number; className?: string }) {
  return (
    <span
      className={cn('inline-flex shrink-0 items-center justify-center rounded-full border border-border bg-muted text-foreground', className)}
      style={{ width: size, height: size }}
    >
      <Sparkles style={{ width: iconSize, height: iconSize }} strokeWidth={1.75} />
    </span>
  )
}

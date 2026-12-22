import type { LucideIcon } from 'lucide-react'
import { Sparkles } from 'lucide-react'
import type { ComponentProps, ReactNode } from 'react'

import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { cn } from '@/lib/utils'

/** Wraps a control in a shadcn tooltip. */
export function Tip({
  label,
  children,
  side = 'bottom',
}: {
  label?: string
  children: ReactNode
  side?: 'top' | 'bottom' | 'left' | 'right'
}) {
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
  /** Box size in px (square). */
  size?: number
  iconSize?: number
  active?: boolean
  tooltipSide?: 'top' | 'bottom' | 'left' | 'right'
}

/** Ghost icon button: the icon sits centered in a flex box. */
export function IconButton({ icon: Icon, label, size = 28, iconSize = 16, active, className, tooltipSide, ...rest }: IconButtonProps) {
  return (
    <Tip label={label} side={tooltipSide}>
      <button
        type="button"
        aria-label={label}
        aria-pressed={active}
        data-icon-button=""
        className={cn(
          'inline-flex shrink-0 items-center justify-center rounded-sm text-foreground transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring/50',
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

const PERSON_COLORS: Record<string, string> = {
  AB: '#0f766e',
  JK: '#57534e',
  DU: '#3f3f46',
}

/** Round avatar with initials (neutral, non-AI). */
export function PersonAvatar({
  initials,
  size = 28,
  ring,
  className,
}: {
  initials: string
  size?: number
  ring?: boolean
  className?: string
}) {
  return (
    <span
      className={cn(
        'inline-flex shrink-0 items-center justify-center rounded-full font-medium text-white select-none',
        ring && 'ring-2 ring-background',
        className,
      )}
      style={{ width: size, height: size, fontSize: Math.round(size * 0.39), background: PERSON_COLORS[initials] ?? '#52525b' }}
    >
      {initials}
    </span>
  )
}

/** The AI has no own color: muted background, foreground Sparkles. */
export function AiAvatar({
  size = 28,
  iconSize = 14,
  ring,
  className,
}: {
  size?: number
  iconSize?: number
  ring?: boolean
  className?: string
}) {
  return (
    <span
      className={cn(
        'inline-flex shrink-0 items-center justify-center rounded-full border border-border bg-muted text-foreground',
        ring && 'ring-2 ring-background',
        className,
      )}
      style={{ width: size, height: size }}
    >
      <Sparkles style={{ width: iconSize, height: iconSize }} strokeWidth={1.75} />
    </span>
  )
}

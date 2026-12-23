import type { LucideIcon } from 'lucide-react'
import { Sparkles } from 'lucide-react'
import type { ComponentProps, ReactNode } from 'react'

import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { cn } from '@/lib/utils'

/** Wraps a control in a shadcn tooltip. */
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
  /** Tooltip text if it differs from the aria label (e.g. with shortcut). */
  tooltip?: string
  noTooltip?: boolean
}

/** Ghost icon button: the icon sits centered in a flex box. */
export function IconButton({ icon: Icon, label, size = 28, iconSize = 16, active, className, tooltipSide, tooltip, noTooltip, ...rest }: IconButtonProps) {
  const btn = (
    <button
      type="button"
      aria-label={label}
      aria-pressed={active === undefined ? undefined : active}
      data-icon-button=""
      className={cn(
        'inline-flex shrink-0 items-center justify-center rounded-sm text-foreground transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring disabled:pointer-events-none disabled:opacity-40',
        active && 'bg-accent',
        className,
      )}
      style={{ width: size, height: size }}
      {...rest}
    >
      <Icon style={{ width: iconSize, height: iconSize }} strokeWidth={1.75} aria-hidden />
    </button>
  )
  if (noTooltip) return btn
  return (
    <Tip label={tooltip ?? label} side={tooltipSide}>
      {btn}
    </Tip>
  )
}

export function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean)
  if (parts.length === 0) return '?'
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase()
  return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase()
}

/** Round avatar with initials (neutral person colors, never an "AI" color). */
export function PersonAvatar({
  name,
  color = '#52525b',
  size = 28,
  ring,
  className,
}: {
  name: string
  color?: string
  size?: number
  ring?: boolean
  className?: string
}) {
  return (
    <span
      aria-hidden
      className={cn('inline-flex shrink-0 items-center justify-center rounded-full font-medium text-white select-none', ring && 'ring-2 ring-background', className)}
      style={{ width: size, height: size, fontSize: Math.max(8, Math.round(size * 0.39)), background: color }}
    >
      {initials(name)}
    </span>
  )
}

/** The AI has no own color: muted background, foreground Sparkles. */
export function AiAvatar({ size = 28, iconSize = 14, ring, className }: { size?: number; iconSize?: number; ring?: boolean; className?: string }) {
  return (
    <span
      aria-hidden
      className={cn('inline-flex shrink-0 items-center justify-center rounded-full border border-border bg-muted text-foreground', ring && 'ring-2 ring-background', className)}
      style={{ width: size, height: size }}
    >
      <Sparkles style={{ width: iconSize, height: iconSize }} strokeWidth={1.75} />
    </span>
  )
}

/** App tile: type accent square with the app icon (the only colored UI element). */
export function AppTile({ icon: Icon, app, size = 28, iconSize = 16, className }: { icon: LucideIcon; app: string; size?: number; iconSize?: number; className?: string }) {
  return (
    <span
      aria-hidden
      className={cn('inline-flex shrink-0 items-center justify-center rounded-sm text-white', className)}
      style={{ width: size, height: size, background: `var(--tile-${app}, var(--accent-${app}))` }}
    >
      <Icon style={{ width: iconSize, height: iconSize }} strokeWidth={2} />
    </span>
  )
}

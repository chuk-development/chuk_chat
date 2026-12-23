import { ChevronDown } from 'lucide-react'
import { useCallback, useEffect, useRef, type KeyboardEvent, type ReactNode } from 'react'

import { findCommand, type CommandDef } from '@/commands/maps'
import { RIBBONS, flattenGroup, type RGroup, type RItem, type RLayout } from '@/commands/ribbon'
import { shortcutLabel } from '@/commands/shortcuts'
import type { AppId } from '@/integration/types'
import { t, trLabel } from '@/lib/i18n'
import { cn } from '@/lib/utils'

import { IconButton } from '../common'
import { ColorIcon, LargeButton, RibbonBody, RibbonGroup, RibbonSelect, Row, Rows, SmallIcon, SmallLabeled, Stack3 } from './primitives'
import { countRender } from '@/lib/renderCount'

export interface RibbonCtx {
  app: AppId
  state: Record<string, unknown>
  exec: (cmd: string, args?: unknown) => void
  /** Commands that may run now (read-only documents disable the rest). */
  enabled: (cmd: string) => boolean
  /** Why a command is not available at all (tooltip, e.g. "Folgt"); null = available. */
  reason?: (cmd: string) => string | null
}

export function isItemActive(def: CommandDef | undefined, args: unknown, state: Record<string, unknown>): boolean | undefined {
  if (!def?.state) return undefined
  if (def.kind === 'toggle') return !!state[def.state]
  if (def.kind === 'value') {
    const v = (args as { value?: unknown } | undefined)?.value
    if (v === undefined) return undefined
    return state[def.state] === v
  }
  return undefined
}

function tooltipFor(def: CommandDef, label: string) {
  return def.shortcut ? `${label.replace('-\n', '').replace('\n', ' ')} (${shortcutLabel(def.shortcut)})` : undefined
}

export function renderItem(item: RItem, ctx: RibbonCtx, key: string | number, simplified = false): ReactNode {
  const def = findCommand(ctx.app, item.cmd)
  if (!def) throw new Error(`ribbon: unknown command ${item.cmd} (${ctx.app})`)
  const why = ctx.reason?.(item.cmd) ?? null
  const disabled = !ctx.enabled(item.cmd)

  if (item.k === 'select') {
    const v = def.state ? ctx.state[def.state] : undefined
    return (
      <RibbonSelect
        key={key}
        cmd={item.cmd}
        label={trLabel(item.label ?? def.label)}
        value={v === undefined || v === null ? '' : String(v)}
        options={item.options.map((o) => ({ ...o, label: trLabel(o.label) }))}
        width={simplified ? Math.min(item.width, 112) : item.width}
        disabled={disabled}
        onChange={(val) => {
          const num = typeof item.options[0]?.value === 'number'
          ctx.exec(item.cmd, { value: num ? Number(val) : val })
        }}
      />
    )
  }
  if (item.k === 'align') {
    return (
      <div key={key} role="radiogroup" aria-label={trLabel(def.label)} className="flex items-center gap-0.5">
        {item.options.map((o) => {
          const on = def.state ? ctx.state[def.state] === o.value : false
          return <SmallIcon key={o.value} cmd={item.cmd} icon={o.icon} label={trLabel(o.label)} active={on} disabled={disabled} onClick={() => ctx.exec(item.cmd, { value: o.value })} />
        })}
      </div>
    )
  }
  if (item.k === 'styles') {
    const current = def.state ? ctx.state[def.state] : undefined
    if (simplified) {
      return (
        <RibbonSelect
          key={key}
          cmd={item.cmd}
          label={trLabel(def.label)}
          value={String(current ?? 'normal')}
          options={item.styles.map((s) => ({ value: s.value, label: trLabel(s.name) }))}
          width={128}
          disabled={disabled}
          onChange={(val) => ctx.exec(item.cmd, { value: val })}
        />
      )
    }
    return (
      <div key={key} className="flex items-center gap-1.5" role="radiogroup" aria-label={trLabel(def.label)}>
        {item.styles.map((s) => {
          const on = current === s.value
          return (
            <button
              key={s.value}
              type="button"
              role="radio"
              aria-checked={on}
              data-ribbon-item=""
              data-cmd={item.cmd}
              data-style={s.value}
              tabIndex={-1}
              disabled={disabled}
              onClick={() => ctx.exec(item.cmd, { value: s.value })}
              className={cn(
                'flex h-14 w-[76px] flex-col items-center justify-center gap-1 rounded-sm border bg-background transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-40',
                on && 'border-type ring-1 ring-type',
              )}
            >
              <span className="flex h-6 items-center leading-none text-foreground">
                {s.sample === 'h1' ? (
                  <span className="text-[15px] font-semibold">AaBbCc</span>
                ) : s.sample === 'h2' ? (
                  <span className="text-[13px] font-semibold">AaBbCc</span>
                ) : s.sample === 'title' ? (
                  <span className="text-[17px] font-medium tracking-tight">AaBb</span>
                ) : (
                  <span className="text-[13px]">AaBbCc</span>
                )}
              </span>
              <span className="text-[11px] leading-none text-muted-foreground">{trLabel(s.name)}</span>
            </button>
          )
        })}
        {item.more && (
          <IconButton icon={ChevronDown} label={t('ribbon.moreStyles')} size={28} data-ribbon-item="" data-cmd={item.more} tabIndex={-1} disabled={disabled} onClick={() => ctx.exec(item.more!)} />
        )}
      </div>
    )
  }

  const icon = ('icon' in item && item.icon) || def.icon!
  const label = trLabel(('label' in item && item.label) || def.label)
  const active = isItemActive(def, 'args' in item ? item.args : undefined, ctx.state)
  const onClick = () => ctx.exec(item.cmd, 'args' in item ? item.args : undefined)
  const plain = label.replace('-\n', '').replace('\n', ' ')
  const tooltip = why ? `${plain}: ${why}` : tooltipFor(def, label)
  const common = { cmd: item.cmd, icon, label, active, disabled, onClick, tooltip, soft: !!why }

  if (simplified) {
    if (item.k === 'color') return <ColorIcon key={key} {...common} label={trLabel(def.label)} color={item.color} />
    return <SmallIcon key={key} {...common} label={label.replace('-\n', '').replace('\n', ' ')} />
  }
  switch (item.k) {
    case 'large':
      return <LargeButton key={key} {...common} />
    case 'icon':
      return <SmallIcon key={key} {...common} label={label} />
    case 'compact':
      return <SmallIcon key={key} {...common} compact />
    case 'labeled':
      return <SmallLabeled key={key} {...common} compact={item.compact} chevron={item.chevron} />
    case 'color':
      return <ColorIcon key={key} {...common} label={trLabel(def.label)} color={item.color} />
  }
}

function renderLayout(l: RLayout, ctx: RibbonCtx, key: number): ReactNode {
  if (l.k === 'rows')
    return (
      <Rows key={key}>
        {l.rows.map((r, i) => (
          <Row key={i}>{r.map((it, j) => renderItem(it, ctx, j))}</Row>
        ))}
      </Rows>
    )
  if (l.k === 'stack') return <Stack3 key={key}>{l.items.map((it, j) => renderItem(it, ctx, j))}</Stack3>
  return renderItem(l, ctx, key)
}

/** Arrow keys move focus between ribbon controls (one tab stop for the whole toolbar). */
export function useRovingFocus(dep: unknown) {
  const ref = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const items = ref.current?.querySelectorAll<HTMLElement>('[data-ribbon-item]:not([disabled])')
    if (!items || items.length === 0) return
    items.forEach((el, i) => el.setAttribute('tabindex', i === 0 ? '0' : '-1'))
  }, [dep])
  const onKeyDown = useCallback((e: KeyboardEvent<HTMLDivElement>) => {
    if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(e.key)) return
    const items = [...(ref.current?.querySelectorAll<HTMLElement>('[data-ribbon-item]:not([disabled])') ?? [])]
    const i = items.indexOf(document.activeElement as HTMLElement)
    if (i < 0) return
    e.preventDefault()
    const n = e.key === 'Home' ? 0 : e.key === 'End' ? items.length - 1 : (i + (e.key === 'ArrowRight' ? 1 : -1) + items.length) % items.length
    items[i].setAttribute('tabindex', '-1')
    items[n].setAttribute('tabindex', '0')
    items[n].focus()
  }, [])
  return { ref, onKeyDown }
}

export function Ribbon({ tab, ctx, variant = 'full' }: { tab: string; ctx: RibbonCtx; variant?: 'full' | 'simplified' | 'wrap' }) {
  countRender('Ribbon')
  const groups: RGroup[] = RIBBONS[ctx.app][tab] ?? []
  const { ref, onKeyDown } = useRovingFocus(`${ctx.app}:${tab}:${variant}`)
  if (variant === 'full') {
    return (
      <div ref={ref} onKeyDown={onKeyDown}>
        <RibbonBody label={t('ribbon.named', { tab: trLabel(tab) })} groups={groups.map((g, i) => <RibbonGroup key={i} label={trLabel(g.label)}>{g.items.map((l, j) => renderLayout(l, ctx, j))}</RibbonGroup>)} />
      </div>
    )
  }
  // Simplified: one row of icons per group (tablet), or wrapped rows (phone sheet).
  return (
    <div
      ref={ref}
      onKeyDown={onKeyDown}
      role="toolbar"
      aria-label={t('ribbon.named', { tab: trLabel(tab) })}
      data-ribbon={variant}
      className={cn(variant === 'wrap' ? 'flex flex-wrap items-center gap-x-1 gap-y-2' : 'flex h-11 shrink-0 items-center overflow-x-auto border-b px-2 [scrollbar-width:none]')}
    >
      {groups.map((g, i) => (
        <div key={i} role="group" aria-label={trLabel(g.label)} className={cn('flex shrink-0 items-center gap-0.5', variant === 'wrap' && 'mr-3')}>
          {i > 0 && variant !== 'wrap' && <span className="mx-1.5 h-5 w-px bg-border" aria-hidden />}
          {flattenGroup(g).map((it, j) => renderItem(it, ctx, j, true))}
        </div>
      ))}
    </div>
  )
}

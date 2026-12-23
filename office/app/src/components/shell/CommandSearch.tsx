/*
 * Title bar search ("Suchen", like Microsoft Search in Office) and the
 * command palette (Alt+Q): find a command by name and run it, or search the
 * document. Commands that are not there yet ("Folgt") stay listed, disabled.
 */
import { CornerDownLeft, Search } from 'lucide-react'
import { forwardRef, useEffect, useId, useMemo, useRef, useState, type KeyboardEvent, type ReactNode } from 'react'

import { paletteEntries, searchEntries, type PaletteEntry } from '@/commands/palette'
import { shortcutLabel } from '@/commands/shortcuts'
import { Dialog, DialogContent, DialogDescription, DialogTitle } from '@/components/ui/dialog'
import { Kbd } from '@/components/ui/kbd'
import type { AppId } from '@/integration/types'
import { useLang, useT } from '@/lib/i18n'
import { cn } from '@/lib/utils'
import { countRender } from '@/lib/renderCount'

export interface CommandSearchProps {
  app: AppId
  /** Run a command (the shell's exec). */
  onRun: (cmd: string, args?: unknown) => void
  /** Search the document for a text. */
  onFind: (query: string) => void
  /** Why a command cannot run now (tooltip and disabled row), or null. */
  why: (cmd: string) => string | null
}

type Row = { kind: 'find'; query: string } | { kind: 'cmd'; entry: PaletteEntry; disabled: string | null }

function useRows(app: AppId, query: string, why: (cmd: string) => string | null, opts: { findFirst: boolean; limit: number }) {
  const lang = useLang()
  const entries = useMemo(() => paletteEntries(app, lang), [app, lang])
  return useMemo(() => {
    const commandsOnly = query.startsWith('>')
    const q = commandsOnly ? query.slice(1) : query
    const cmds: Row[] = searchEntries(entries, q, opts.limit).map((entry) => ({ kind: 'cmd', entry, disabled: why(entry.cmd) }))
    // Available commands first, "Folgt" ones after.
    cmds.sort((a, b) => Number(!!(a as { disabled: string | null }).disabled) - Number(!!(b as { disabled: string | null }).disabled))
    const find: Row[] = q.trim() && !commandsOnly ? [{ kind: 'find', query: q.trim() }] : []
    return opts.findFirst ? [...find, ...cmds] : [...cmds, ...find]
  }, [entries, query, why, opts.findFirst, opts.limit])
}

function RowView({ row, active, onPick, onHover, id }: { row: Row; active: boolean; onPick: () => void; onHover: () => void; id: string }) {
  const t = useT()
  if (row.kind === 'find')
    return (
      <li id={id} role="option" aria-selected={active} onMouseDown={(e) => e.preventDefault()} onClick={onPick} onMouseEnter={onHover} data-palette-find="" className={cn('flex h-9 cursor-default items-center gap-2.5 rounded-sm px-2 text-[13px]', active && 'bg-accent')}>
        <span className="flex size-4 items-center justify-center">
          <Search className="size-4" strokeWidth={1.75} />
        </span>
        <span className="min-w-0 flex-1 truncate">{t('palette.findIn', { q: row.query })}</span>
        {active && <CornerDownLeft className="size-3.5 text-muted-foreground" strokeWidth={1.75} />}
      </li>
    )
  const { entry, disabled } = row
  const Icon = entry.icon
  return (
    <li
      id={id}
      role="option"
      aria-selected={active}
      aria-disabled={disabled ? true : undefined}
      title={disabled ? `${entry.label}: ${disabled}` : undefined}
      onMouseDown={(e) => e.preventDefault()}
      onClick={() => !disabled && onPick()}
      onMouseEnter={onHover}
      data-palette-cmd={entry.cmd}
      className={cn('flex h-9 cursor-default items-center gap-2.5 rounded-sm px-2 text-[13px]', active && 'bg-accent', disabled && 'text-muted-foreground')}
    >
      <span className="flex size-4 shrink-0 items-center justify-center">{Icon && <Icon className="size-4" strokeWidth={1.75} />}</span>
      <span className="flex min-w-0 flex-1 items-baseline gap-2">
        <span className="truncate">{entry.label}</span>
        <span className="truncate text-xs text-muted-foreground">{disabled ? t('common.soon') : entry.path}</span>
      </span>
      {entry.shortcut && <Kbd className="h-5 shrink-0 border bg-muted px-1.5 font-sans text-[11px]">{shortcutLabel(entry.shortcut)}</Kbd>}
    </li>
  )
}

function useListKeys(rows: Row[], onPick: (r: Row) => void, reset: unknown) {
  const [active, setActive] = useState(0)
  useEffect(() => setActive(0), [reset])
  const onKeyDown = (e: KeyboardEvent) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault()
      if (rows.length) setActive((a) => (a + (e.key === 'ArrowDown' ? 1 : -1) + rows.length) % rows.length)
    } else if (e.key === 'Enter') {
      const r = rows[active]
      if (!r) return
      e.preventDefault()
      if (r.kind === 'cmd' && r.disabled) return
      onPick(r)
    }
  }
  return { active, setActive, onKeyDown }
}

function Results({ rows, active, setActive, pick, listId, header }: { rows: Row[]; active: number; setActive: (n: number) => void; pick: (r: Row) => void; listId: string; header?: ReactNode }) {
  countRender('CommandResults')
  const t = useT()
  const ref = useRef<HTMLUListElement>(null)
  useEffect(() => {
    ref.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: 'nearest' })
  }, [active])
  return (
    <>
      {header}
      {rows.length === 0 ? (
        <p className="px-3 py-6 text-center text-xs text-muted-foreground">{t('palette.none')}</p>
      ) : (
        <ul ref={ref} id={listId} role="listbox" aria-label={t('palette.results')} className="max-h-[min(420px,60dvh)] overflow-y-auto p-1" data-palette-list="">
          {rows.map((r, i) => (
            <RowView key={r.kind === 'find' ? 'find' : r.entry.key} id={`${listId}-${i}`} row={r} active={i === active} onPick={() => pick(r)} onHover={() => setActive(i)} />
          ))}
        </ul>
      )}
    </>
  )
}

/** The search field in the title bar: document search plus commands. */
export const TitleSearch = forwardRef<HTMLInputElement, CommandSearchProps & { className?: string }>(function TitleSearch({ app, onRun, onFind, why, className }, ref) {
  const t = useT()
  const [q, setQ] = useState('')
  const [open, setOpen] = useState(false)
  const rows = useRows(app, q, why, { findFirst: true, limit: 8 })
  const listId = useId()
  const inputRef = useRef<HTMLInputElement | null>(null)
  // Closing on blur waits a moment (a click on a row must land first). That
  // timer must die when the field is used again: a timer left over from the
  // last pick closed the next results right after they opened, so the rows
  // were removed under the pointer ("element was detached" in r3-commands).
  const closeTimer = useRef<ReturnType<typeof setTimeout> | null>(null)
  const cancelClose = () => {
    if (closeTimer.current) clearTimeout(closeTimer.current)
    closeTimer.current = null
  }
  useEffect(() => cancelClose, [])
  const pick = (r: Row) => {
    cancelClose()
    setOpen(false)
    if (r.kind === 'find') onFind(r.query)
    else {
      setQ('')
      inputRef.current?.blur()
      cancelClose()
      onRun(r.entry.cmd, r.entry.args)
    }
  }
  const { active, setActive, onKeyDown } = useListKeys(rows, pick, q)
  return (
    <div className={cn('relative', className)}>
      <form
        role="search"
        onSubmit={(e) => e.preventDefault()}
        className="flex h-8 items-center gap-2 rounded-md border bg-background pr-1.5 pl-2.5 text-muted-foreground shadow-xs focus-within:border-ring dark:bg-input/30"
      >
        <Search className="size-4 shrink-0" strokeWidth={1.75} aria-hidden />
        <input
          ref={(el) => {
            inputRef.current = el
            if (typeof ref === 'function') ref(el)
            else if (ref) ref.current = el
          }}
          value={q}
          onChange={(e) => {
            cancelClose()
            setQ(e.target.value)
            setOpen(true)
          }}
          onFocus={() => {
            cancelClose()
            if (q) setOpen(true)
          }}
          onBlur={() => {
            cancelClose()
            closeTimer.current = setTimeout(() => {
              closeTimer.current = null
              setOpen(false)
            }, 120)
          }}
          onKeyDown={(e) => {
            if (e.key === 'Escape') {
              setQ('')
              setOpen(false)
              ;(e.target as HTMLInputElement).blur()
              return
            }
            onKeyDown(e)
          }}
          role="combobox"
          aria-expanded={open && !!q}
          aria-controls={listId}
          aria-activedescendant={open && q ? `${listId}-${active}` : undefined}
          aria-label={t('palette.searchLabel')}
          placeholder={t('title.search')}
          data-doc-search=""
          className="h-full min-w-0 flex-1 bg-transparent text-[13px] text-foreground outline-none placeholder:text-muted-foreground"
        />
        <Kbd className="h-5 border bg-muted px-1.5 font-sans text-[11px]">{shortcutLabel('Alt+Q')}</Kbd>
      </form>
      {open && q && (
        <div className="absolute inset-x-0 top-full z-50 mt-1 overflow-hidden rounded-md border bg-popover text-popover-foreground shadow-md" data-title-results="">
          <Results rows={rows} active={active} setActive={setActive} pick={pick} listId={listId} header={<div className="border-b px-3 py-1.5 text-[11px] text-muted-foreground">{t('palette.hint')}</div>} />
        </div>
      )}
    </div>
  )
})

/** Command palette dialog (Alt+Q, phone menu "Befehle suchen"). */
export function CommandPalette({ open, onOpenChange, ...p }: CommandSearchProps & { open: boolean; onOpenChange: (o: boolean) => void }) {
  const t = useT()
  const [q, setQ] = useState('')
  const rows = useRows(p.app, q, p.why, { findFirst: false, limit: 60 })
  const listId = useId()
  const pick = (r: Row) => {
    onOpenChange(false)
    setQ('')
    // Let the dialog close (and give focus back) before the command opens its own UI.
    setTimeout(() => (r.kind === 'find' ? p.onFind(r.query) : p.onRun(r.entry.cmd, r.entry.args)), 0)
  }
  const { active, setActive, onKeyDown } = useListKeys(rows, pick, q)
  return (
    <Dialog
      open={open}
      onOpenChange={(o) => {
        onOpenChange(o)
        if (!o) setQ('')
      }}
    >
      <DialogContent className="top-[18%] translate-y-0 gap-0 overflow-hidden rounded-xl p-0 shadow-sm sm:max-w-[560px] [&>button.absolute]:hidden" data-dialog="palette">
        <DialogTitle className="sr-only">{t('palette.title')}</DialogTitle>
        <DialogDescription className="sr-only">{t('palette.hint')}</DialogDescription>
        <div className="flex h-12 items-center gap-2.5 border-b px-4">
          <Search className="size-4 shrink-0 text-muted-foreground" strokeWidth={1.75} aria-hidden />
          <input
            autoFocus
            value={q}
            onChange={(e) => setQ(e.target.value)}
            onKeyDown={onKeyDown}
            role="combobox"
            aria-expanded
            aria-controls={listId}
            aria-activedescendant={rows.length ? `${listId}-${active}` : undefined}
            aria-label={t('palette.title')}
            placeholder={t('palette.placeholder')}
            className="h-full min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-muted-foreground"
            data-palette-input=""
          />
        </div>
        <Results rows={rows} active={active} setActive={setActive} pick={pick} listId={listId} />
      </DialogContent>
    </Dialog>
  )
}

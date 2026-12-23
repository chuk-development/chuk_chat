/*
 * Small input dialogs for commands that need a value (link address, header
 * text, footnote, a choice from a list). Adapters call askText / askChoice;
 * <AskHost/> (mounted once in App) draws the dialog.
 */
import { useState, useSyncExternalStore } from 'react'

import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'
import { cn } from '@/lib/utils'

interface TextRequest {
  kind: 'text'
  title: string
  label: string
  initial?: string
  placeholder?: string
  description?: string
  submit?: string
  resolve: (v: string | null) => void
}

interface ChoiceRequest {
  kind: 'choice'
  title: string
  description?: string
  options: { value: string; label: string; sample?: string }[]
  /** Show options as a grid of single characters. */
  grid?: boolean
  resolve: (v: string | null) => void
}

type Request = TextRequest | ChoiceRequest

let current: Request | null = null
const listeners = new Set<() => void>()
const emit = () => listeners.forEach((l) => l())

function open(r: Request) {
  current?.resolve(null)
  current = r
  emit()
}

function close(value: string | null) {
  const r = current
  current = null
  emit()
  r?.resolve(value)
}

export function askText(opts: Omit<TextRequest, 'kind' | 'resolve'>): Promise<string | null> {
  return new Promise((resolve) => open({ kind: 'text', ...opts, resolve }))
}

export function askChoice(opts: Omit<ChoiceRequest, 'kind' | 'resolve'>): Promise<string | null> {
  return new Promise((resolve) => open({ kind: 'choice', ...opts, resolve }))
}

export function AskHost() {
  const req = useSyncExternalStore(
    (cb) => {
      listeners.add(cb)
      return () => listeners.delete(cb)
    },
    () => current,
  )
  return (
    <Dialog open={!!req} onOpenChange={(o) => !o && close(null)}>
      {req && (
        <DialogContent className="gap-4 rounded-xl p-6 shadow-sm sm:max-w-[420px]" data-dialog="ask">
          <DialogHeader className="gap-1.5">
            <DialogTitle className="text-base font-semibold">{req.title}</DialogTitle>
            <DialogDescription className={cn('text-[13px] leading-5', !req.description && 'sr-only')}>{req.description ?? req.title}</DialogDescription>
          </DialogHeader>
          {req.kind === 'text' ? <TextBody req={req} /> : <ChoiceBody req={req} />}
        </DialogContent>
      )}
    </Dialog>
  )
}

function TextBody({ req }: { req: TextRequest }) {
  const [v, setV] = useState(req.initial ?? '')
  return (
    <form
      className="flex flex-col gap-4"
      onSubmit={(e) => {
        e.preventDefault()
        close(v)
      }}
    >
      <Input autoFocus value={v} onChange={(e) => setV(e.target.value)} aria-label={req.label} placeholder={req.placeholder} className="h-9 text-[13px] md:text-[13px]" />
      <div className="flex justify-end gap-2">
        <Button type="button" variant="ghost" className="h-9 px-3 text-[13px]" onClick={() => close(null)}>
          Abbrechen
        </Button>
        <Button type="submit" className="h-9 px-4 text-[13px]">
          {req.submit ?? 'Übernehmen'}
        </Button>
      </div>
    </form>
  )
}

function ChoiceBody({ req }: { req: ChoiceRequest }) {
  return (
    <div className={cn(req.grid ? 'grid grid-cols-8 gap-1' : 'flex flex-col gap-1')} role="listbox" aria-label={req.title}>
      {req.options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="option"
          aria-selected={false}
          aria-label={o.label}
          data-choice={o.value}
          onClick={() => close(o.value)}
          className={cn(
            'flex items-center rounded-md border bg-background text-[13px] transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring',
            req.grid ? 'h-9 justify-center font-mono text-base' : 'h-9 justify-between gap-3 px-3',
          )}
        >
          {req.grid ? (
            o.sample ?? o.label
          ) : (
            <>
              <span>{o.label}</span>
              {o.sample && <span className="text-xs text-muted-foreground">{o.sample}</span>}
            </>
          )}
        </button>
      ))}
    </div>
  )
}

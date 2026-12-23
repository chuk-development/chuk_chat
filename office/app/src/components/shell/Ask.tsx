/*
 * Small input dialogs for commands that need a value (link address, header
 * text, footnote, a choice from a list). Adapters call askText / askChoice;
 * <AskHost/> (mounted once in App) draws the dialog.
 */
import { Check } from 'lucide-react'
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
  /** The value in use now (marked). */
  current?: string
  resolve: (v: string | null) => void
}

export interface FormField {
  name: string
  label: string
  initial?: string
  placeholder?: string
  /** Leave empty allowed. */
  optional?: boolean
}

interface FormRequest {
  kind: 'form'
  title: string
  description?: string
  fields: FormField[]
  submit?: string
  resolve: (v: Record<string, string> | null) => void
}

type Request = TextRequest | ChoiceRequest | FormRequest

let current: Request | null = null
const listeners = new Set<() => void>()
const emit = () => listeners.forEach((l) => l())

function open(r: Request) {
  current?.resolve(null)
  current = r
  emit()
}

function close(value: string | null | Record<string, string>) {
  const r = current
  current = null
  emit()
  ;(r?.resolve as ((v: unknown) => void) | undefined)?.(value)
}

export function askText(opts: Omit<TextRequest, 'kind' | 'resolve'>): Promise<string | null> {
  return new Promise((resolve) => open({ kind: 'text', ...opts, resolve }))
}

export function askChoice(opts: Omit<ChoiceRequest, 'kind' | 'resolve'>): Promise<string | null> {
  return new Promise((resolve) => open({ kind: 'choice', ...opts, resolve }))
}

/** Several text fields in one dialog (e.g. a citation source). Null = cancelled. */
export function askForm(opts: Omit<FormRequest, 'kind' | 'resolve'>): Promise<Record<string, string> | null> {
  return new Promise((resolve) => open({ kind: 'form', ...opts, resolve }))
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
          {req.kind === 'text' ? <TextBody req={req} /> : req.kind === 'form' ? <FormBody req={req} /> : <ChoiceBody req={req} />}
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

function FormBody({ req }: { req: FormRequest }) {
  const [v, setV] = useState<Record<string, string>>(() => Object.fromEntries(req.fields.map((f) => [f.name, f.initial ?? ''])))
  const missing = req.fields.some((f) => !f.optional && !v[f.name]?.trim())
  return (
    <form
      className="flex flex-col gap-4"
      onSubmit={(e) => {
        e.preventDefault()
        if (!missing) close(v)
      }}
    >
      <div className="flex flex-col gap-3">
        {req.fields.map((f, i) => (
          <label key={f.name} className="flex flex-col gap-1.5 text-[13px]">
            <span className="text-muted-foreground">{f.label}</span>
            <Input autoFocus={i === 0} value={v[f.name]} onChange={(e) => setV((cur) => ({ ...cur, [f.name]: e.target.value }))} placeholder={f.placeholder} data-field={f.name} className="h-9 text-[13px] md:text-[13px]" />
          </label>
        ))}
      </div>
      <div className="flex justify-end gap-2">
        <Button type="button" variant="ghost" className="h-9 px-3 text-[13px]" onClick={() => close(null)}>
          Abbrechen
        </Button>
        <Button type="submit" className="h-9 px-4 text-[13px]" disabled={missing}>
          {req.submit ?? 'Übernehmen'}
        </Button>
      </div>
    </form>
  )
}

function ChoiceBody({ req }: { req: ChoiceRequest }) {
  return (
    <div className={cn(req.grid ? 'grid grid-cols-8 gap-1' : 'flex max-h-[60dvh] flex-col gap-1 overflow-y-auto')} role="listbox" aria-label={req.title}>
      {req.options.map((o) => {
        const on = req.current !== undefined && o.value === req.current
        return (
          <button
            key={o.value}
            type="button"
            role="option"
            aria-selected={on}
            aria-label={o.label}
            data-choice={o.value}
            onClick={() => close(o.value)}
            className={cn(
              'flex shrink-0 items-center rounded-md border bg-background text-[13px] transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring',
              req.grid ? 'h-9 justify-center font-mono text-base' : 'h-9 justify-between gap-3 px-3',
              on && 'border-type ring-1 ring-type',
            )}
          >
            {req.grid ? (
              o.sample ?? o.label
            ) : (
              <>
                <span className="flex items-center gap-2">
                  <span className="flex size-4 items-center justify-center">{on && <Check className="size-4" strokeWidth={1.75} />}</span>
                  {o.label}
                </span>
                {o.sample && <span className="text-xs text-muted-foreground">{o.sample}</span>}
              </>
            )}
          </button>
        )
      })}
    </div>
  )
}

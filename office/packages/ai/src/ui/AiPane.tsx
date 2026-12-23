import { Ellipsis, Loader2, Sparkles, Trash2, X } from 'lucide-react'
import { useEffect, useRef, type KeyboardEvent } from 'react'

import type { OfficeApp, OfficeToolset } from '../types'
import type { ReviewHooks } from '../review/changes'
import { ChangeCard } from './ChangeCard'
import { AiAvatar, IconButton } from './common'
import { Composer, type ComposerHandle } from './Composer'
import { Button } from './components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from './components/ui/dropdown-menu'
import { ScrollArea } from './components/ui/scroll-area'
import { TooltipProvider } from './components/ui/tooltip'
import { cn } from './lib/utils'
import { Markdown } from './Markdown'
import { SUGGESTIONS } from './suggestions'
import { useAgentChat, type AgentChat, type AssistantUiMessage, type ModelOption } from './useAgentChat'

export function formatTime(at: Date, now = new Date()): string {
  const hm = at.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })
  const sameDay = at.toDateString() === now.toDateString()
  return sameDay ? `Heute, ${hm}` : `${at.toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit' })}, ${hm}`
}

const END_NOTE: Partial<Record<AssistantUiMessage['status'], string>> = {
  cancelled: 'Abgebrochen.',
  max_steps: 'Schrittgrenze erreicht. Schreib „weiter“, um fortzufahren.',
  budget: 'Das Token-Budget dieser Anfrage ist aufgebraucht.',
}

function AssistantMessage({ m, onRetry }: { m: AssistantUiMessage; onRetry: () => void }) {
  const running = m.status === 'running'
  return (
    <div className="flex items-start gap-2.5" data-testid="ai-answer" data-status={m.status}>
      <AiAvatar size={24} iconSize={12} />
      <div className="flex min-w-0 flex-1 flex-col gap-3">
        {m.text && <Markdown text={m.text} className="pt-0.5" />}
        {running && m.thinking && (
          <p className="flex h-6 items-center gap-1.5 text-[13px] text-muted-foreground" data-testid="ai-thinking">
            <span className="flex size-4 items-center justify-center">
              <Loader2 className="size-3.5 animate-spin" strokeWidth={2} />
            </span>
            Denkt nach …
          </p>
        )}
        <ChangeCard tools={m.tools} running={running} review={m.review} />
        {m.status === 'error' && (
          <div className="flex flex-col gap-2 rounded-md border border-destructive/30 px-3 py-2.5" role="alert" data-testid="ai-error">
            <p className="text-[13px] leading-5">
              <span className="font-medium">Die Anfrage ist fehlgeschlagen.</span>{' '}
              <span className="text-muted-foreground">{m.error}</span>
            </p>
            <Button size="sm" variant="outline" className="h-8 w-fit px-3 text-[13px]" onClick={onRetry}>
              Erneut versuchen
            </Button>
          </div>
        )}
        {END_NOTE[m.status] && <p className="flex min-h-6 items-center text-xs text-muted-foreground">{END_NOTE[m.status]}</p>}
      </div>
    </div>
  )
}

function EmptyState({ app, onPick }: { app: OfficeApp; onPick: (s: string) => void }) {
  return (
    <div className="flex flex-col items-center gap-3 px-6 pt-16 text-center" data-testid="ai-empty">
      <AiAvatar size={36} iconSize={16} />
      <div className="flex flex-col gap-1">
        <h3 className="text-[13px] font-semibold">Was soll ich tun?</h3>
        <p className="text-xs leading-4 text-muted-foreground">Die KI ändert das Dokument über Werkzeuge. Du prüfst jede Änderung, bevor sie bleibt.</p>
      </div>
      <div className="flex w-full flex-col gap-1.5 pt-2">
        {SUGGESTIONS[app].map((s) => (
          <Button
            key={s}
            variant="outline"
            size="sm"
            className="h-auto min-h-8 justify-start px-3 py-1.5 text-left text-[13px] font-normal whitespace-normal"
            onClick={() => onPick(s)}
          >
            {s}
          </Button>
        ))}
      </div>
    </div>
  )
}

export function PaneHeader({ title, onClose, onClear, canClear }: { title: string; onClose?: () => void; onClear?: () => void; canClear?: boolean }) {
  return (
    <div className="flex h-11 shrink-0 items-center gap-2 border-b pr-2 pl-4">
      <Sparkles className="size-4" strokeWidth={1.75} />
      <h2 className="text-[13px] font-semibold">{title}</h2>
      <div className="ml-auto flex items-center gap-0.5">
        <DropdownMenu>
          <DropdownMenuTrigger asChild>
            <button
              type="button"
              aria-label="Weitere Optionen"
              data-icon-button=""
              className="inline-flex size-7 shrink-0 items-center justify-center rounded-sm text-foreground transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring/50"
            >
              <Ellipsis className="size-4" strokeWidth={1.75} />
            </button>
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end" className="min-w-44">
            <DropdownMenuItem disabled={!canClear} onSelect={onClear} className="text-[13px]">
              <Trash2 strokeWidth={1.75} />
              Verlauf leeren
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>
        {onClose && <IconButton icon={X} label="Schließen" size={28} onClick={onClose} />}
      </div>
    </div>
  )
}

export interface AiPaneProps {
  toolset: OfficeToolset
  models: ModelOption[]
  defaultModelId?: string
  /** Undo and suggestion hooks of the editor (see README). */
  hooks?: ReviewHooks
  onClose?: () => void
  maxSteps?: number
  tokenBudget?: number
  systemExtra?: string
  className?: string
  /** Use an outside controller (tests, app state); default: an own `useAgentChat`. */
  chat?: AgentChat
}

function PaneBody({ chat, models, app, onClose, className }: { chat: AgentChat; models: ModelOption[]; app: OfficeApp; onClose?: () => void; className?: string }) {
  const composer = useRef<ComposerHandle>(null)
  const end = useRef<HTMLDivElement>(null)
  const last = chat.messages.at(-1)
  const lastLen = last?.role === 'assistant' ? last.text.length + last.tools.length * 1000 + (last.review ? 1 : 0) : 0

  useEffect(() => {
    end.current?.scrollIntoView({ block: 'end' })
  }, [chat.messages.length, lastLen])

  const onKeyDown = (e: KeyboardEvent) => {
    if (e.key === 'Escape' && chat.running) {
      e.preventDefault()
      chat.stop()
    }
  }

  return (
    <aside
      className={cn('flex h-full w-[360px] shrink-0 flex-col border-l bg-background', className)}
      aria-label="KI-Assistent"
      onKeyDown={onKeyDown}
      data-testid="ai-pane"
    >
      <PaneHeader title="KI-Assistent" onClose={onClose} onClear={chat.clear} canClear={chat.messages.length > 0} />
      <ScrollArea className="min-h-0 flex-1">
        {chat.messages.length === 0 ? (
          <EmptyState app={app} onPick={(s) => chat.send(s)} />
        ) : (
          <div className="flex flex-col gap-3 p-4" aria-live="polite">
            <div className="text-center text-[11px] text-muted-foreground">{formatTime(chat.messages[0].at)}</div>
            {chat.messages.map((m) =>
              m.role === 'user' ? (
                <div key={m.id} className="ml-auto flex max-w-[85%] flex-col items-end gap-1" data-testid="ai-user-message">
                  <div className="rounded-xl bg-muted px-3 py-2 text-[13px] leading-5 whitespace-pre-wrap">{m.text}</div>
                  {m.attachments.length > 0 && (
                    <div className="text-[11px] text-muted-foreground">{m.attachments.map((a) => a.name).join(', ')}</div>
                  )}
                </div>
              ) : (
                <AssistantMessage key={m.id} m={m} onRetry={() => chat.retry(m.id)} />
              ),
            )}
            <div ref={end} />
          </div>
        )}
      </ScrollArea>
      <Composer
        ref={composer}
        running={chat.running}
        models={models}
        modelId={chat.modelId}
        onModelChange={chat.setModelId}
        onSend={(t, a) => chat.send(t, a)}
        onStop={chat.stop}
      />
    </aside>
  )
}

function OwnChat(props: AiPaneProps) {
  const chat = useAgentChat(props)
  return <PaneBody chat={chat} models={props.models} app={props.toolset.app} onClose={props.onClose} className={props.className} />
}

/** The AI pane (right side, 360 px), as in the mockup. */
export function AiPane(props: AiPaneProps) {
  return (
    <TooltipProvider delayDuration={300}>
      {props.chat ? (
        <PaneBody chat={props.chat} models={props.models} app={props.toolset.app} onClose={props.onClose} className={props.className} />
      ) : (
        <OwnChat {...props} />
      )}
    </TooltipProvider>
  )
}

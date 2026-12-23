import { Check, Loader2, X } from 'lucide-react'

import type { ToolCallRecord } from '../agent/loop'
import { targetOf } from '../review/classify'
import type { ChangeReview, ReviewChange } from '../review/changes'
import { IconButton } from './common'
import { Button } from './components/ui/button'
import { cn } from './lib/utils'

function plural(n: number, one: string, many: string) {
  return `${n} ${n === 1 ? one : many}`
}

function headerText(running: boolean, review: ChangeReview | undefined, tools: ToolCallRecord[]): string {
  if (running) return 'Arbeitet …'
  if (!review) return tools.some((t) => t.status === 'error') ? 'Keine Änderungen (Fehler)' : 'Keine Änderungen'
  const n = review.changes.length
  switch (review.state) {
    case 'accepted':
      return plural(n, 'Änderung übernommen', 'Änderungen übernommen')
    case 'rejected':
      return n === 1 ? 'Änderung abgelehnt' : 'Änderungen abgelehnt'
    case 'partial':
      return 'Änderungen entschieden'
    default:
      return plural(n, 'Änderung vorgeschlagen', 'Änderungen vorgeschlagen')
  }
}

function StatusIcon({ status }: { status: ToolCallRecord['status'] }) {
  return (
    <span className="flex size-4 shrink-0 items-center justify-center" data-status={status}>
      {status === 'running' ? (
        <Loader2 className="size-3.5 animate-spin text-muted-foreground" strokeWidth={2.25} aria-label="läuft" />
      ) : status === 'done' ? (
        <Check className="size-3.5 text-[#16a34a]" strokeWidth={2.25} aria-label="fertig" />
      ) : (
        <X className="size-3.5 text-destructive" strokeWidth={2.25} aria-label="Fehler" />
      )}
    </span>
  )
}

function ToolRow({ call, change, review }: { call: ToolCallRecord; change?: ReviewChange; review?: ChangeReview }) {
  const target = targetOf(call.args, call.result?.change?.target)
  const decidable = change && review?.canDecideEach(change) && change.status === 'pending'
  return (
    <li className="flex flex-col" data-testid="ai-tool-row" data-tool={call.name} data-status={call.status}>
      <div className="flex min-h-4 items-center gap-2">
        <StatusIcon status={call.status} />
        <span className={cn('font-mono text-xs text-foreground', change?.status === 'rejected' && 'text-muted-foreground line-through')}>
          {call.name}
        </span>
        {target && <span className="truncate font-mono text-xs text-muted-foreground">{target}</span>}
        {decidable && (
          <span className="ml-auto flex items-center gap-0.5">
            <IconButton icon={Check} label="Übernehmen" size={22} iconSize={14} tooltipSide="top" onClick={() => review!.accept(change.toolCallId)} />
            <IconButton icon={X} label="Ablehnen" size={22} iconSize={14} tooltipSide="top" onClick={() => review!.reject(change.toolCallId)} />
          </span>
        )}
        {change && change.status !== 'pending' && review?.state !== change.status && (
          <span className="ml-auto text-[11px] text-muted-foreground">{change.status === 'accepted' ? 'übernommen' : 'abgelehnt'}</span>
        )}
      </div>
      {call.status === 'error' && call.result && (
        <p className="line-clamp-2 pl-6 text-[11px] leading-4 text-destructive">{call.result.result}</p>
      )}
    </li>
  )
}

/** The card under an AI answer: tool-call rows, render thumbnail, accept/reject. */
export function ChangeCard({ tools, running, review }: { tools: ToolCallRecord[]; running: boolean; review?: ChangeReview }) {
  if (tools.length === 0) return null
  const image = [...tools].reverse().find((t) => t.result?.image)?.result?.image
  const byId = new Map(review?.changes.map((c) => [c.toolCallId, c]))
  const showButtons = !running && review && review.state === 'pending'
  return (
    <div className="overflow-hidden rounded-md border bg-background" data-testid="ai-change-card">
      <div className="flex h-9 items-center border-b px-3 text-[13px] font-medium" data-testid="ai-change-header">
        {headerText(running, review, tools)}
      </div>
      <ul className="flex flex-col gap-1.5 px-3 py-2.5">
        {tools.map((t) => (
          <ToolRow key={t.id} call={t} change={byId.get(t.id)} review={review} />
        ))}
      </ul>
      {image && (
        <div className="px-3 pb-3">
          <div className="w-fit overflow-hidden rounded-[4px] border">
            <img src={image} alt="Gerenderte Ansicht" width={120} className="block h-auto w-[120px]" data-testid="ai-render-thumb" />
          </div>
        </div>
      )}
      {review?.error && <p className="border-t px-3 py-2 text-xs text-destructive">{review.error}</p>}
      {showButtons && (
        <div className="flex items-center gap-2 border-t px-3 py-2.5">
          <Button size="sm" className="h-8 px-3 text-[13px]" onClick={() => review.acceptAll()}>
            Alle übernehmen
          </Button>
          <Button
            size="sm"
            variant="outline"
            className="h-8 px-3 text-[13px]"
            disabled={!review.canReject}
            title={review.canReject ? undefined : 'Der Editor bietet hier kein Rückgängig.'}
            onClick={() => review.rejectAll()}
          >
            Ablehnen
          </Button>
        </div>
      )}
    </div>
  )
}

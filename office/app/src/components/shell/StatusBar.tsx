import { CloudCheck, CloudOff, Lock, Minus, Plus } from 'lucide-react'

import { VIEW_MODES } from '@/commands/maps'
import { Slider } from '@/components/ui/slider'
import type { AppId, SyncStatus } from '@/integration/types'
import { formatNumber, t, trLabel, useT } from '@/lib/i18n'

import { IconButton } from './common'
import { countRender } from '@/lib/renderCount'

/** Left status texts from EditorApi.getStatus(), per app. */
export function statusTexts(app: AppId, s: Record<string, string | number>): string[] {
  const out: string[] = []
  if (app === 'docs') {
    if (s.page !== undefined) out.push(t('status.page', { n: s.page, m: s.pages ?? s.page }))
    if (s.words !== undefined) out.push(t(s.words === 1 ? 'status.word' : 'status.words', { n: formatNumber(Number(s.words)) }))
  } else if (app === 'sheets') {
    if (s.mode !== undefined) out.push(trLabel(String(s.mode)))
  } else if (s.slide !== undefined) out.push(t('status.slide', { n: s.slide, m: s.slides ?? s.slide }))
  if (s.language) out.push(String(s.language) === 'Deutsch (Deutschland)' ? t('status.languageDe') : String(s.language))
  return out
}

export function selectionText(app: AppId, s: Record<string, string | number>): string | null {
  if (app !== 'sheets') return null
  if (typeof s.text === 'string') return s.text || null
  if (s.sum === undefined) return null
  return t('status.selection', { avg: s.average, count: s.count, sum: s.sum })
}

export function StatusBar({ app, status, sync, viewMode, zoom, zoomEnabled = true, onExec, compact }: { app: AppId; status: Record<string, string | number>; sync: SyncStatus; viewMode: string; zoom: number; zoomEnabled?: boolean; onExec: (cmd: string, args?: unknown) => void; compact?: boolean }) {
  countRender('StatusBar')
  const tt = useT()
  const texts = statusTexts(app, status)
  const sel = selectionText(app, status)
  return (
    <footer className="flex h-7 shrink-0 items-center border-t px-3 text-xs text-muted-foreground" data-print-hide="" data-statusbar="" aria-label={tt('status.bar')}>
      <div className="flex min-w-0 items-center gap-4 overflow-hidden whitespace-nowrap">
        {texts.map((t) => (
          <span key={t}>{t}</span>
        ))}
        {sel && <span data-selection-summary="">{sel}</span>}
        {!compact && (
          <span className="flex items-center gap-1.5">
            <Lock className="size-3" strokeWidth={2} aria-hidden />
            {tt('common.e2eLong')}
          </span>
        )}
        {!compact && (
          <span className="flex items-center gap-1.5">
            {sync === 'offline' ? <CloudOff className="size-3" strokeWidth={2} aria-hidden /> : <CloudCheck className="size-3" strokeWidth={2} aria-hidden />}
            {sync === 'offline' ? tt('status.offline') : sync === 'synced' ? tt('status.synced') : tt('title.saving')}
          </span>
        )}
      </div>
      <div className="ml-auto flex shrink-0 items-center pl-3">
        <div className="flex items-center gap-0.5" role="radiogroup" aria-label={tt('status.view')}>
          {VIEW_MODES[app].map((m) => (
            <IconButton key={m.value} icon={m.icon} label={trLabel(m.label)} size={24} iconSize={14} active={viewMode === m.value} role="radio" aria-checked={viewMode === m.value} tooltipSide="top" onClick={() => onExec('view.mode', { value: m.value })} />
          ))}
        </div>
        {zoomEnabled && (
          <>
        <div className="mx-3 h-4 w-px bg-border" />
        <IconButton icon={Minus} label={tt('status.zoomOut')} size={24} iconSize={14} tooltipSide="top" onClick={() => onExec('view.zoomOut')} />
        {!compact && (
          <Slider
            aria-label={tt('status.zoom')}
            className="mx-1.5 w-[120px] [&_[data-slot=slider-thumb]]:size-3 [&_[data-slot=slider-track]]:h-1"
            min={10}
            max={200}
            step={10}
            value={[zoom]}
            onValueChange={([v]) => onExec('view.zoom', { value: v })}
          />
        )}
        <IconButton icon={Plus} label={tt('status.zoomIn')} size={24} iconSize={14} tooltipSide="top" onClick={() => onExec('view.zoomIn')} />
        <button type="button" onClick={() => onExec('view.zoom100')} className="w-11 rounded-sm text-right tabular-nums outline-none hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring" aria-label={tt('status.zoomReset', { n: zoom })}>
          {zoom} %
        </button>
          </>
        )}
      </div>
    </footer>
  )
}

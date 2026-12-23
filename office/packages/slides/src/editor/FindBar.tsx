import { ChevronDown, ChevronUp, X } from 'lucide-react'
import { useEffect, useRef } from 'react'

import type { SlidesController } from './controller'

export function FindBar({ ctl }: { ctl: SlidesController }) {
  const f = ctl.find!
  const input = useRef<HTMLInputElement>(null)
  const matches = ctl.findMatches()
  useEffect(() => {
    input.current?.focus()
    input.current?.select()
  }, [])
  const keys = (e: React.KeyboardEvent) => {
    e.stopPropagation()
    if (e.key === 'Escape') ctl.run('find.close')
    if (e.key === 'Enter') ctl.run(e.shiftKey ? 'find.prev' : 'find.next')
  }
  return (
    <div className="os-findbar" data-testid="findbar" onPointerDown={(e) => e.stopPropagation()}>
      <div className="os-findbar-row">
        <input
          ref={input}
          className="os-input"
          placeholder="Suchen"
          aria-label="Suchen"
          value={f.query}
          onChange={(e) => ctl.run('find.set', { query: e.target.value })}
          onKeyDown={keys}
        />
        <span className="os-count" data-testid="find-count">
          {f.query ? (matches.length ? `${Math.min(f.current + 1, matches.length)} von ${matches.length}` : 'Keine Treffer') : ''}
        </span>
        <button type="button" className="os-btn os-icon-btn" aria-label="Vorheriger Treffer" onClick={() => ctl.run('find.prev')}>
          <ChevronUp size={16} />
        </button>
        <button type="button" className="os-btn os-icon-btn" aria-label="Nächster Treffer" onClick={() => ctl.run('find.next')}>
          <ChevronDown size={16} />
        </button>
        <button type="button" className="os-btn os-icon-btn" aria-label="Schließen" onClick={() => ctl.run('find.close')}>
          <X size={16} />
        </button>
      </div>
      {!ctl.readOnly && (
        <div className="os-findbar-row">
          <input className="os-input" placeholder="Ersetzen durch" aria-label="Ersetzen durch" value={f.replace} onChange={(e) => ctl.run('find.set', { replace: e.target.value })} onKeyDown={keys} />
          <button type="button" className="os-btn" onClick={() => ctl.run('find.replace')}>
            Ersetzen
          </button>
          <button type="button" className="os-btn" onClick={() => ctl.run('find.replaceAll')}>
            Alle
          </button>
        </div>
      )}
    </div>
  )
}

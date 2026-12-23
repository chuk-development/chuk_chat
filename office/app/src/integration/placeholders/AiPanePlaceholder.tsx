import { ArrowUp, Check, Paperclip, Sparkles } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'

import { AiAvatar, IconButton } from '@/components/shell/common'
import { PaneHeader } from '@/components/shell/panes/PaneHeader'
import { Button } from '@/components/ui/button'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import type { AppId } from '@/integration/types'

import type { AiPaneProps } from '../ai'
import { SlideRender } from './slides-content'

interface Script {
  user: string
  answer: string
  tools: [string, string][]
  renderSlide?: boolean
}

const SCRIPTS: Record<AppId, Script> = {
  docs: {
    user: 'Kürze den Preisteil und füge eine Zahlungsbedingung hinzu.',
    answer:
      'Ich habe den Abschnitt „Preise“ gestrafft und eine klare Zahlungsbedingung ergänzt: 50 % bei Auftrag, 50 % nach Abnahme. Die Änderungen sind im Dokument markiert.',
    tools: [
      ['doc_replace_block', 'b12'],
      ['doc_insert_after', 'b14'],
      ['doc_replace_block', 'b15'],
    ],
  },
  sheets: {
    user: 'Füge eine Spalte mit der Marge in Prozent hinzu.',
    answer: 'Spalte E zeigt jetzt die Marge je Monat als Gewinn geteilt durch Umsatz. Zeile 14 enthält die Marge für das ganze Jahr.',
    tools: [
      ['sheet_set_cells', 'E1:E13'],
      ['sheet_format', 'E2:E13'],
      ['sheet_set_cells', 'E14'],
    ],
  },
  slides: {
    user: 'Mach aus Folie 2 eine Roadmap mit drei Spalten.',
    answer: 'Folie 2 hat jetzt einen neuen Titel und drei Spalten für Q1, Q2 und Q3/Q4 auf einer Zeitleiste.',
    tools: [
      ['slide_set_element', 'title'],
      ['slide_add_element', 'col-1..3'],
      ['slide_render', '2'],
    ],
    renderSlide: true,
  },
}

const SUGGESTIONS: Record<AppId, string[]> = {
  docs: ['Fasse das Dokument in fünf Sätzen zusammen', 'Formuliere den Text freundlicher', 'Prüfe Rechtschreibung und Stil'],
  sheets: ['Erkläre die Formeln in dieser Tabelle', 'Erstelle ein Diagramm aus den Daten', 'Finde Ausreißer in den Werten'],
  slides: ['Erstelle eine Folie mit den Kernaussagen', 'Kürze die Texte auf allen Folien', 'Schlage ein ruhigeres Design vor'],
}

type Msg = { role: 'user' | 'ai'; text: string; script?: Script }

function ChangeCard({ script, decided, onDecide }: { script: Script; decided?: 'ok' | 'no'; onDecide: (d: 'ok' | 'no') => void }) {
  return (
    <div className="overflow-hidden rounded-md border bg-background">
      <div className="flex h-9 items-center border-b px-3 text-[13px] font-medium">{script.tools.length} Änderungen vorgeschlagen</div>
      <ul className="flex flex-col gap-1.5 px-3 py-2.5">
        {script.tools.map(([tool, target]) => (
          <li key={tool + target} className="flex items-center gap-2">
            <span className="flex size-4 items-center justify-center">
              <Check className="size-3.5 text-[#16a34a]" strokeWidth={2.25} />
            </span>
            <span className="font-mono text-xs text-foreground">{tool}</span>
            <span className="font-mono text-xs text-muted-foreground">{target}</span>
          </li>
        ))}
      </ul>
      {script.renderSlide && (
        <div className="px-3 pb-3">
          <div className="w-fit overflow-hidden rounded-[4px] border">
            <SlideRender index={1} width={120} />
          </div>
        </div>
      )}
      <div className="flex items-center gap-2 border-t px-3 py-2.5">
        {decided ? (
          <span className="text-[13px] text-muted-foreground">{decided === 'ok' ? 'Übernommen' : 'Abgelehnt'}</span>
        ) : (
          <>
            <Button size="sm" className="h-8 px-3 text-[13px]" onClick={() => onDecide('ok')}>
              Alle übernehmen
            </Button>
            <Button size="sm" variant="outline" className="h-8 px-3 text-[13px]" onClick={() => onDecide('no')}>
              Ablehnen
            </Button>
          </>
        )}
      </div>
    </div>
  )
}

export function AiPanePlaceholder({ app, model, models, onModelChange, prompt, onClose, demo }: AiPaneProps) {
  const [msgs, setMsgs] = useState<Msg[]>(() => (demo ? [{ role: 'user', text: SCRIPTS[app].user }, { role: 'ai', text: SCRIPTS[app].answer, script: SCRIPTS[app] }] : []))
  const [decided, setDecided] = useState<Record<number, 'ok' | 'no'>>({})
  const [text, setText] = useState('')
  const inputRef = useRef<HTMLTextAreaElement>(null)
  const endRef = useRef<HTMLDivElement>(null)
  const modelLabel = models.find((m) => m.id === model)?.label ?? model

  useEffect(() => {
    if (prompt) {
      setText(prompt.text)
      inputRef.current?.focus()
    }
  }, [prompt])

  useEffect(() => {
    endRef.current?.scrollIntoView?.({ block: 'end' })
  }, [msgs])

  const send = (t = text) => {
    const v = t.trim()
    if (!v) return
    setMsgs((m) => [
      ...m,
      { role: 'user', text: v },
      { role: 'ai', text: `Der KI-Assistent ist in dieser Vorschau noch nicht angebunden. Sobald er verbunden ist, bearbeitet ${modelLabel} das Dokument direkt mit Werkzeugen, und jede Änderung landet als eigener Schritt im Versionsverlauf.` },
    ])
    setText('')
  }

  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-pane="ai">
      <PaneHeader icon={Sparkles} title="KI-Assistent" onClose={onClose} />
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="flex flex-col gap-3 p-4">
          {msgs.length === 0 ? (
            <div className="flex flex-col items-center gap-3 px-2 pt-10 text-center">
              <AiAvatar size={40} iconSize={18} />
              <div className="text-[13px] font-medium">Was soll die KI tun?</div>
              <p className="text-xs leading-5 text-muted-foreground">Die KI liest das Dokument verschlüsselt mit und schlägt Änderungen vor. Du entscheidest, was übernommen wird.</p>
              <div className="mt-2 flex w-full flex-col gap-1.5">
                {SUGGESTIONS[app].map((s) => (
                  <button key={s} type="button" onClick={() => send(s)} className="rounded-md border px-3 py-2 text-left text-[13px] transition-colors hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none">
                    {s}
                  </button>
                ))}
              </div>
            </div>
          ) : (
            <div className="text-center text-[11px] text-muted-foreground">Heute</div>
          )}
          {msgs.map((m, i) =>
            m.role === 'user' ? (
              <div key={i} className="ml-auto max-w-[85%] rounded-xl bg-muted px-3 py-2 text-[13px] leading-5">
                {m.text}
              </div>
            ) : (
              <div key={i} className="flex items-start gap-2.5">
                <AiAvatar size={24} iconSize={12} />
                <div className="flex min-w-0 flex-1 flex-col gap-3">
                  <p className="pt-0.5 text-[13px] leading-5">{m.text}</p>
                  {m.script && <ChangeCard script={m.script} decided={decided[i]} onDecide={(d) => setDecided((x) => ({ ...x, [i]: d }))} />}
                </div>
              </div>
            ),
          )}
          <div ref={endRef} />
        </div>
      </div>
      <div className="shrink-0 p-3">
        <div className="rounded-xl border bg-background shadow-xs focus-within:border-ring dark:bg-input/30">
          <textarea
            ref={inputRef}
            rows={2}
            value={text}
            aria-label="Nachricht an die KI"
            onChange={(e) => setText(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.shiftKey) {
                e.preventDefault()
                send()
              }
            }}
            placeholder="Frag die KI oder beschreibe eine Änderung …"
            className="block w-full resize-none bg-transparent px-3 pt-2.5 text-[13px] leading-5 outline-none placeholder:text-muted-foreground"
          />
          <div className="flex items-center gap-1 px-1.5 pt-1 pb-1.5">
            <IconButton icon={Paperclip} label="Datei anhängen" size={28} tooltipSide="top" />
            <Select value={model} onValueChange={onModelChange}>
              <SelectTrigger size="sm" aria-label="Modell" className="gap-1 border-0 px-2 text-xs shadow-none hover:bg-accent data-[size=sm]:h-7 dark:bg-transparent [&_svg]:size-3.5">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {models.map((m) => (
                  <SelectItem key={m.id} value={m.id} className="text-xs">
                    {m.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
            <button
              type="button"
              aria-label="Senden"
              data-icon-button=""
              onClick={() => send()}
              disabled={!text.trim()}
              className="ml-auto inline-flex size-7 items-center justify-center rounded-md bg-primary text-primary-foreground transition-opacity hover:bg-primary/90 disabled:opacity-40"
            >
              <ArrowUp className="size-4" strokeWidth={2} />
            </button>
          </div>
        </div>
      </div>
    </div>
  )
}

import { ArrowUp, Check, Ellipsis, Paperclip, Sparkles, X } from 'lucide-react'

import { Button } from '@/components/ui/button'
import { ScrollArea } from '@/components/ui/scroll-area'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import type { AppId } from '@/lib/apps'

import { AiAvatar, IconButton } from './common'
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

export function PaneHeader({
  icon: Icon,
  title,
  onClose,
  extra,
}: {
  icon: typeof Sparkles
  title: string
  onClose?: () => void
  extra?: boolean
}) {
  return (
    <div className="flex h-11 shrink-0 items-center gap-2 border-b pr-2 pl-4">
      <Icon className="size-4" strokeWidth={1.75} />
      <h2 className="text-[13px] font-semibold">{title}</h2>
      <div className="ml-auto flex items-center gap-0.5">
        {extra && <IconButton icon={Ellipsis} label="Weitere Optionen" size={28} />}
        <IconButton icon={X} label="Schließen" size={28} onClick={onClose} />
      </div>
    </div>
  )
}

function ChangeCard({ script }: { script: Script }) {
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
        <Button size="sm" className="h-8 px-3 text-[13px]">
          Alle übernehmen
        </Button>
        <Button size="sm" variant="outline" className="h-8 px-3 text-[13px]">
          Ablehnen
        </Button>
      </div>
    </div>
  )
}

function Composer() {
  return (
    <div className="shrink-0 p-3">
      <div className="rounded-xl border bg-background shadow-xs focus-within:border-ring dark:bg-input/30">
        <textarea
          rows={2}
          placeholder="Frag die KI oder beschreibe eine Änderung …"
          className="block w-full resize-none bg-transparent px-3 pt-2.5 text-[13px] leading-5 outline-none placeholder:text-muted-foreground"
        />
        <div className="flex items-center gap-1 px-1.5 pt-1 pb-1.5">
          <IconButton icon={Paperclip} label="Datei anhängen" size={28} tooltipSide="top" />
          <Select defaultValue="glm">
            <SelectTrigger
              size="sm"
              aria-label="Modell"
              className="gap-1 border-0 px-2 text-xs shadow-none hover:bg-accent data-[size=sm]:h-7 dark:bg-transparent [&_svg]:size-3.5"
            >
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="glm" className="text-xs">
                GLM 5.3 Flash
              </SelectItem>
              <SelectItem value="ds" className="text-xs">
                DeepSeek V4.1 Flash
              </SelectItem>
            </SelectContent>
          </Select>
          <button
            type="button"
            aria-label="Senden"
            data-icon-button=""
            className="ml-auto inline-flex size-7 items-center justify-center rounded-md bg-primary text-primary-foreground hover:bg-primary/90"
          >
            <ArrowUp className="size-4" strokeWidth={2} />
          </button>
        </div>
      </div>
    </div>
  )
}

export function AiPane({ app, onClose }: { app: AppId; onClose: () => void }) {
  const s = SCRIPTS[app]
  return (
    <aside className="flex w-[360px] shrink-0 flex-col border-l bg-background" aria-label="KI-Assistent">
      <PaneHeader icon={Sparkles} title="KI-Assistent" onClose={onClose} extra />
      <ScrollArea className="min-h-0 flex-1">
        <div className="flex flex-col gap-3 p-4">
          <div className="text-center text-[11px] text-muted-foreground">Heute, 18:41</div>
          <div className="ml-auto max-w-[85%] rounded-xl bg-muted px-3 py-2 text-[13px] leading-5">{s.user}</div>
          <div className="flex items-start gap-2.5">
            <AiAvatar size={24} iconSize={12} />
            <div className="flex min-w-0 flex-1 flex-col gap-3">
              <p className="pt-0.5 text-[13px] leading-5">{s.answer}</p>
              <ChangeCard script={s} />
            </div>
          </div>
        </div>
      </ScrollArea>
      <Composer />
    </aside>
  )
}

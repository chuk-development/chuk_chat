import { History } from 'lucide-react'

import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { ScrollArea } from '@/components/ui/scroll-area'
import { cn } from '@/lib/utils'

import { PaneHeader } from './AiPane'
import { AiAvatar, PersonAvatar } from './common'

interface Entry {
  who: string
  initials?: string
  ai?: boolean
  time: string
  summary: string
  selected?: boolean
}

const GROUPS: { label: string; entries: Entry[] }[] = [
  {
    label: 'Heute',
    entries: [
      { who: 'KI', ai: true, time: '18:42', summary: 'Preisteil gekürzt (3 Änderungen)', selected: true },
      { who: 'Du', initials: 'DU', time: '18:30', summary: 'Abschnitt Leistungen ergänzt' },
      { who: 'Anna Berg', initials: 'AB', time: '16:05', summary: 'Kommentar zu den Preisen' },
    ],
  },
  {
    label: 'Gestern',
    entries: [{ who: 'Jonas Keller', initials: 'JK', time: '14:12', summary: 'Dokument aus Word importiert' }],
  },
]

export function HistoryPane({ onClose }: { onClose: () => void }) {
  return (
    <aside className="flex w-[360px] shrink-0 flex-col border-l bg-background" aria-label="Versionsverlauf">
      <PaneHeader icon={History} title="Versionsverlauf" onClose={onClose} />
      <ScrollArea className="min-h-0 flex-1">
        <div className="flex flex-col gap-4 px-2 py-3">
          {GROUPS.map((g) => (
            <section key={g.label} className="flex flex-col gap-0.5">
              <h3 className="px-2 pb-1 text-[11px] text-muted-foreground">{g.label}</h3>
              {g.entries.map((e) => (
                <button
                  key={e.time}
                  type="button"
                  className={cn(
                    'flex h-14 items-center gap-3 rounded-md px-2 text-left transition-colors hover:bg-accent',
                    e.selected && 'bg-accent',
                  )}
                >
                  {e.ai ? <AiAvatar size={24} iconSize={12} /> : <PersonAvatar initials={e.initials!} size={24} />}
                  <div className="flex min-w-0 flex-1 flex-col gap-0.5">
                    <div className="flex items-center gap-2">
                      <span className="text-[13px] leading-5 font-medium">{e.who}</span>
                      {e.ai && (
                        <Badge variant="outline" className="h-4 rounded-sm bg-background px-1 text-[10px] leading-none font-medium">
                          KI
                        </Badge>
                      )}
                      <span className="ml-auto text-xs text-muted-foreground tabular-nums">{e.time}</span>
                    </div>
                    <span className="truncate text-xs leading-4 text-muted-foreground">{e.summary}</span>
                  </div>
                </button>
              ))}
            </section>
          ))}
        </div>
      </ScrollArea>
      <div className="flex shrink-0 items-center gap-2 border-t p-3">
        <Button size="sm" className="h-8 flex-1 px-3 text-[13px]">
          Diese Version wiederherstellen
        </Button>
        <Button size="sm" variant="outline" className="h-8 px-3 text-[13px]">
          Vergleichen
        </Button>
      </div>
    </aside>
  )
}

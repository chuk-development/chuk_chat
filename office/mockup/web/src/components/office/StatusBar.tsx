import {
  BookOpen,
  CloudCheck,
  FileText,
  Globe,
  LayoutGrid,
  Lock,
  Minus,
  Plus,
  Presentation,
  RectangleHorizontal,
  Table,
  type LucideIcon,
} from 'lucide-react'
import { useState } from 'react'

import { Slider } from '@/components/ui/slider'
import type { AppId } from '@/lib/apps'

import { IconButton } from './common'

const LEFT: Record<AppId, string[]> = {
  docs: ['Seite 1 von 3', '412 Wörter', 'Deutsch (Deutschland)'],
  sheets: ['Bereit', 'Deutsch (Deutschland)'],
  slides: ['Folie 2 von 6', 'Deutsch (Deutschland)'],
}

const VIEWS: Record<AppId, [LucideIcon, string][]> = {
  docs: [
    [BookOpen, 'Lesemodus'],
    [FileText, 'Drucklayout'],
    [Globe, 'Weblayout'],
  ],
  sheets: [
    [Table, 'Normal'],
    [FileText, 'Seitenlayout'],
  ],
  slides: [
    [RectangleHorizontal, 'Normal'],
    [LayoutGrid, 'Foliensortierung'],
    [Presentation, 'Bildschirmpräsentation'],
  ],
}

const ACTIVE_VIEW: Record<AppId, number> = { docs: 1, sheets: 0, slides: 0 }

export function StatusBar({ app }: { app: AppId }) {
  const [zoom, setZoom] = useState(100)
  return (
    <footer className="flex h-7 shrink-0 items-center border-t px-3 text-xs text-muted-foreground">
      <div className="flex items-center gap-4">
        {LEFT[app].map((t) => (
          <span key={t}>{t}</span>
        ))}
        <span className="flex items-center gap-1.5">
          <Lock className="size-3" strokeWidth={2} />
          Ende-zu-Ende verschlüsselt
        </span>
        <span className="flex items-center gap-1.5">
          <CloudCheck className="size-3" strokeWidth={2} />
          Offline verfügbar
        </span>
      </div>
      <div className="ml-auto flex items-center">
        <div className="flex items-center gap-0.5">
          {VIEWS[app].map(([icon, label], i) => (
            <IconButton key={label} icon={icon} label={label} size={24} iconSize={14} active={i === ACTIVE_VIEW[app]} tooltipSide="top" />
          ))}
        </div>
        <div className="mx-3 h-4 w-px bg-border" />
        <IconButton
          icon={Minus}
          label="Verkleinern"
          size={24}
          iconSize={14}
          tooltipSide="top"
          onClick={() => setZoom((z) => Math.max(10, z - 10))}
        />
        <Slider
          aria-label="Zoom"
          className="mx-1.5 w-[120px] [&_[data-slot=slider-thumb]]:size-3 [&_[data-slot=slider-track]]:h-1"
          min={10}
          max={190}
          step={10}
          value={[zoom]}
          onValueChange={([v]) => setZoom(v)}
        />
        <IconButton
          icon={Plus}
          label="Vergrößern"
          size={24}
          iconSize={14}
          tooltipSide="top"
          onClick={() => setZoom((z) => Math.min(190, z + 10))}
        />
        <span className="w-10 text-right tabular-nums">{zoom} %</span>
      </div>
    </footer>
  )
}

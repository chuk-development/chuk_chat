import {
  Download,
  FilePlus2,
  FolderOpen,
  Languages,
  ListChecks,
  MessageSquareText,
  PenLine,
  Printer,
  Share2,
  Sparkles,
  TextQuote,
  Wand2,
} from 'lucide-react'
import type { ReactNode } from 'react'

import type { AppId } from '@/lib/apps'

import { DocsOtherRibbon, DocsStartRibbon, LabeledGroup, LargeGroup } from './ribbon/DocsRibbon'
import { RibbonBody } from './ribbon/primitives'
import { SheetsOtherRibbon, SheetsStartRibbon } from './ribbon/SheetsRibbon'
import { SlidesOtherRibbon, SlidesStartRibbon } from './ribbon/SlidesRibbon'

function fileTab(): ReactNode[] {
  return [
    <LargeGroup
      label="Datei"
      items={[
        [FilePlus2, 'Neu'],
        [FolderOpen, 'Öffnen'],
      ]}
    />,
    <LargeGroup
      label="Freigeben"
      items={[
        [Share2, 'Teilen'],
        [Download, 'Herunter-\nladen'],
      ]}
    />,
    <LargeGroup label="Drucken" items={[[Printer, 'Drucken']]} />,
  ]
}

function aiTab(app: AppId): ReactNode[] {
  const what = app === 'docs' ? 'Text' : app === 'sheets' ? 'Daten' : 'Folien'
  return [
    <LargeGroup label="Assistent" items={[[Sparkles, 'KI-\nAssistent']]} />,
    <LabeledGroup
      label={what}
      items={[
        [TextQuote, 'Zusammenfassen'],
        [PenLine, 'Umformulieren'],
        [Languages, 'Übersetzen'],
      ]}
    />,
    <LabeledGroup
      label="Prüfen"
      items={[
        [ListChecks, 'Vorschläge'],
        [MessageSquareText, 'Kommentare beantworten'],
        [Wand2, 'Aufräumen'],
      ]}
    />,
  ]
}

export function Ribbon({ app, tab }: { app: AppId; tab: string }) {
  let groups: ReactNode[]
  if (tab === 'Datei') groups = fileTab()
  else if (tab === 'KI') groups = aiTab(app)
  else if (tab === 'Start') groups = app === 'docs' ? DocsStartRibbon() : app === 'sheets' ? SheetsStartRibbon() : SlidesStartRibbon()
  else groups = app === 'docs' ? DocsOtherRibbon(tab) : app === 'sheets' ? SheetsOtherRibbon(tab) : SlidesOtherRibbon(tab)
  return <RibbonBody groups={groups} />
}

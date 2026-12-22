import { useEffect, useState, type CSSProperties } from 'react'

import { AiPane } from '@/components/office/AiPane'
import { DocsCanvas } from '@/components/office/DocsCanvas'
import { HistoryPane } from '@/components/office/HistoryPane'
import { Ribbon } from '@/components/office/Ribbon'
import { RibbonTabs } from '@/components/office/RibbonTabs'
import { ShareDialog } from '@/components/office/ShareDialog'
import { SheetsGrid } from '@/components/office/SheetsGrid'
import { SlidesView } from '@/components/office/SlidesView'
import { StatusBar } from '@/components/office/StatusBar'
import { TitleBar } from '@/components/office/TitleBar'
import { TooltipProvider } from '@/components/ui/tooltip'
import { APPS, readStartState, type AppId, type Theme } from '@/lib/apps'

type Pane = 'ai' | 'history' | 'none'

const start = readStartState()

export default function App() {
  const [app, setApp] = useState<AppId>(start.app)
  const [theme, setTheme] = useState<Theme>(start.theme)
  const [pane, setPane] = useState<Pane>(start.overlay === 'history' ? 'history' : 'ai')
  const [shareOpen, setShareOpen] = useState(start.overlay === 'share')
  const [tab, setTab] = useState('Start')
  const [ribbonCollapsed, setRibbonCollapsed] = useState(false)

  useEffect(() => {
    document.documentElement.classList.toggle('dark', theme === 'dark')
  }, [theme])

  const info = APPS[app]
  const switchApp = (next: AppId) => {
    setApp(next)
    if (!APPS[next].tabs.includes(tab)) setTab('Start')
  }

  return (
    <TooltipProvider delayDuration={400}>
      <div className="flex h-full min-h-0 flex-col bg-background" style={{ '--type': info.accent } as CSSProperties}>
        <TitleBar
          app={app}
          onAppChange={switchApp}
          theme={theme}
          onToggleTheme={() => setTheme((t) => (t === 'dark' ? 'light' : 'dark'))}
          historyOpen={pane === 'history'}
          onToggleHistory={() => setPane((p) => (p === 'history' ? 'ai' : 'history'))}
          onShare={() => setShareOpen(true)}
        />
        <RibbonTabs
          tabs={info.tabs}
          active={tab}
          onSelect={(t) => {
            setTab(t)
            if (t === 'KI') setPane('ai')
          }}
          collapsed={ribbonCollapsed}
          onToggleCollapsed={() => setRibbonCollapsed((c) => !c)}
        />
        {!ribbonCollapsed && <Ribbon app={app} tab={tab} />}
        <main className="flex min-h-0 flex-1">
          {app === 'docs' && <DocsCanvas />}
          {app === 'sheets' && <SheetsGrid />}
          {app === 'slides' && <SlidesView />}
          {pane === 'ai' && <AiPane app={app} onClose={() => setPane('none')} />}
          {pane === 'history' && <HistoryPane onClose={() => setPane('ai')} />}
        </main>
        <StatusBar app={app} />
        <ShareDialog open={shareOpen} onOpenChange={setShareOpen} docName={info.docName} />
      </div>
    </TooltipProvider>
  )
}

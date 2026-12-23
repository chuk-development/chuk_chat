import { useEffect } from 'react'
import { BrowserRouter, Navigate, Route, Routes, useLocation, useNavigate } from 'react-router'

import { AskHost } from '@/components/shell/Ask'
import { Toaster } from '@/components/ui/sonner'
import { setAccessToken } from '@/integration/auth'
import { TooltipProvider } from '@/components/ui/tooltip'
import { EditorPage } from '@/pages/EditorPage'
import { HomePage } from '@/pages/HomePage'
import { NewDocPage } from '@/pages/NewDocPage'
import { SettingsPage } from '@/pages/SettingsPage'
import { bridge } from '@/bridge/bridge'
import { isThemeId, THEMES, resolveTheme } from '@/themes/themes'
import { registerDefaultContactSources, setHostContacts } from '@/stores/contacts'
import { loadIndex, upsertSharedDoc } from '@/stores/documents'
import { settingsStore, updateSettings } from '@/stores/settings'

registerDefaultContactSources()

/** Connects the Flutter host bridge to the router and the stores. */
function BridgeConnector() {
  const navigate = useNavigate()
  const location = useLocation()

  useEffect(() => {
    const b = bridge()
    const off = b.on({
      async openDocument(d) {
        await loadIndex()
        await upsertSharedDoc({ id: d.docId, app: d.app, title: d.title, keys: d.keys })
        navigate(`/d/${d.docId}`)
      },
      setTheme(d) {
        if (d.theme !== 'system' && !isThemeId(d.theme)) throw new Error(`unknown theme ${d.theme}`)
        updateSettings({ theme: d.theme as never, ...(d.darkPaper !== undefined ? { darkPaper: d.darkPaper } : {}) })
      },
      setUser(d) {
        updateSettings({ user: { id: d.id, name: d.name, color: d.color ?? settingsStore.get().user.color } })
      },
      navigate(d) {
        navigate(d.path)
      },
      setAccessToken(d) {
        setAccessToken(d.token)
      },
    })
    // Contacts for the share dialog (when the host protocol has the command; INTEGRATION_REQUESTS.md item 8).
    const offContacts = b.on({
      setContacts(d: { contacts: Parameters<typeof setHostContacts>[0] }) {
        setHostContacts(Array.isArray(d?.contacts) ? d.contacts : [])
      },
    } as never)
    b.emit('ready', { version: 1, app: 'chuk-office', route: window.location.pathname })
    const offTheme = settingsStore.subscribe(() => {
      const id = resolveTheme(settingsStore.get().theme)
      b.emit('theme', { theme: id, dark: THEMES[id].dark })
    })
    return () => {
      off()
      offContacts()
      offTheme()
    }
  }, [navigate])

  useEffect(() => {
    const m = /^\/d\/([^/]+)/.exec(location.pathname)
    bridge().emit('route', { path: location.pathname, docId: m?.[1] ?? null })
  }, [location.pathname])

  return null
}

export default function App() {
  return (
    <BrowserRouter basename={import.meta.env.BASE_URL.replace(/\/$/, '') || undefined}>
      <TooltipProvider delayDuration={400}>
        <BridgeConnector />
        <Routes>
          <Route path="/" element={<HomePage view="home" />} />
          <Route path="/recent" element={<HomePage view="recent" />} />
          <Route path="/templates" element={<HomePage view="templates" />} />
          <Route path="/starred" element={<HomePage view="starred" />} />
          <Route path="/shared" element={<HomePage view="shared" />} />
          <Route path="/trash" element={<HomePage view="trash" />} />
          <Route path="/folder/:folderId" element={<HomePage view="folder" />} />
          <Route path="/new/:app" element={<NewDocPage />} />
          <Route path="/d/:docId" element={<EditorPage />} />
          <Route path="/settings" element={<SettingsPage />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
        <Toaster />
        <AskHost />
      </TooltipProvider>
    </BrowserRouter>
  )
}

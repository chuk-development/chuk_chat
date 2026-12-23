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
import { secretBytes } from '@/bridge/protocol'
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
      // Invites by account and the account index: the account secret from the host (memory only).
      async setAccount(d) {
        const cur = settingsStore.get().user
        if (d.secret !== null && (d.userId !== cur.id || (d.name && d.name !== cur.name))) updateSettings({ user: { id: d.userId, name: d.name ?? cur.name, color: cur.color } })
        const { configureAccount } = await import('@/integration/sync')
        configureAccount(d.secret === null ? null : { secret: secretBytes(d.secret) })
      },
      // People for the share dialog.
      setContacts(d) {
        setHostContacts(d.contacts)
      },
    })
    b.emit('ready', { version: 1, app: 'chuk-office', route: window.location.pathname })
    const offTheme = settingsStore.subscribe(() => {
      const id = resolveTheme(settingsStore.get().theme)
      b.emit('theme', { theme: id, dark: THEMES[id].dark })
    })
    return () => {
      off()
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

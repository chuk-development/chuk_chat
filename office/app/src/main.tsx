import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'

import './index.css'
import App from './App'
import { SHELL_COMMANDS } from './commands/maps'
import { indexStore, loadIndex, patchDoc } from './stores/documents'
import { addNotifications, loadNotifications, notificationsStore } from './stores/notifications'
import { settingsStore, startThemeSync, updateSettings } from './stores/settings'
import { isThemeId } from './themes/themes'
import { installConfigRegistry } from './integration/config'

// Deep link: ?theme=<id>|system and ?paper=dark|white (screenshots, host apps).
const q = new URLSearchParams(window.location.search)
const qt = q.get('theme')
if (qt && (qt === 'system' || isThemeId(qt))) updateSettings({ theme: qt })
if (q.get('paper')) updateSettings({ darkPaper: q.get('paper') === 'dark' })

startThemeSync()
// setConfig of the host: sync URL and module base URL (window.__officeConfig).
installConfigRegistry()
void loadIndex()
// Notifications of the person on this device (again when the host app sets another person).
loadNotifications(settingsStore.get().user.id)
settingsStore.subscribe(() => loadNotifications(settingsStore.get().user.id))

// Test hooks (dev server and e2e builds only).
if (import.meta.env.DEV || import.meta.env.MODE === 'e2e') {
  const w = window as unknown as { __chukOffice?: Record<string, unknown> }
  w.__chukOffice = { ...w.__chukOffice, shellCommands: Object.keys(SHELL_COMMANDS), index: { get: () => indexStore.get(), patchDoc }, notifications: { get: () => notificationsStore.get(), add: addNotifications } }
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)

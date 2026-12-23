import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'

import './index.css'
import App from './App'
import { SHELL_COMMANDS } from './commands/maps'
import { loadIndex } from './stores/documents'
import { startThemeSync, updateSettings } from './stores/settings'
import { isThemeId } from './themes/themes'

// Deep link: ?theme=<id>|system and ?paper=dark|white (screenshots, host apps).
const q = new URLSearchParams(window.location.search)
const qt = q.get('theme')
if (qt && (qt === 'system' || isThemeId(qt))) updateSettings({ theme: qt })
if (q.get('paper')) updateSettings({ darkPaper: q.get('paper') === 'dark' })

startThemeSync()
void loadIndex()

// Test hooks (dev server only): the command log lives in integration/placeholders/api.ts.
if (import.meta.env.DEV || import.meta.env.MODE === 'e2e') {
  const w = window as unknown as { __chukOffice?: Record<string, unknown> }
  w.__chukOffice = { ...w.__chukOffice, shellCommands: Object.keys(SHELL_COMMANDS) }
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)

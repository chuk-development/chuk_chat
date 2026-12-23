import { defineConfig } from '@playwright/test'

// Headless, system Chrome only (no downloaded browsers).
export default defineConfig({
  testDir: 'e2e',
  timeout: 30_000,
  use: {
    channel: 'chrome',
    headless: true,
    baseURL: 'http://127.0.0.1:5184',
    viewport: { width: 1440, height: 900 },
  },
  webServer: {
    command: 'npx vite --port 5184 --strictPort --host 127.0.0.1',
    url: 'http://127.0.0.1:5184',
    reuseExistingServer: true,
    timeout: 60_000,
  },
})

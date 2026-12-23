import { defineConfig } from '@playwright/test'

// Headless system Chrome only (no downloaded browsers, no window on screen).
// A real office server runs on a random port for the whole run (e2e/global-setup.ts).
// The app is a production build in "e2e" mode (test hooks on), served by
// vite preview on port 5190, so a dev server on 5180 can keep running.
// OFFICE_E2E_PORT: another port for the preview server (two runs at once).
const port = Number(process.env.OFFICE_E2E_PORT ?? 5190)

export default defineConfig({
  testDir: './e2e',
  globalSetup: './e2e/global-setup.ts',
  timeout: 180_000,
  expect: { timeout: 15_000 },
  fullyParallel: true,
  workers: 3,
  reporter: [['list']],
  use: {
    baseURL: `http://127.0.0.1:${port}`,
    channel: 'chrome',
    headless: true,
    viewport: { width: 1440, height: 900 },
    deviceScaleFactor: 1,
    locale: 'de-DE',
    timezoneId: 'Europe/Berlin',
    permissions: ['clipboard-read', 'clipboard-write'],
  },
  webServer: {
    command: `npx vite build --mode e2e --outDir dist-e2e-${port} --emptyOutDir --bypass-lock && npx vite preview --outDir dist-e2e-${port} --host 127.0.0.1 --port ${port} --strictPort --bypass-lock`,
    url: `http://127.0.0.1:${port}`,
    reuseExistingServer: false,
    timeout: 300_000,
  },
})

import { defineConfig } from '@playwright/test'

// Headless system Chrome only (no downloaded browsers, no window on screen).
// A real office server runs on a random port for the whole run (e2e/global-setup.ts).
// The app is a production build in "e2e" mode (test hooks on), served by
// vite preview on port 5190, so a dev server on 5180 can keep running.
// OFFICE_E2E_PORT: another port for the preview server (two runs at once).
const port = Number(process.env.OFFICE_E2E_PORT ?? 5190)
// OFFICE_E2E_SLOW=<factor>: a machine under heavy load (other builds, renders)
// times out in steps that are fine otherwise; this stretches the test and
// expect timeouts (e.g. OFFICE_E2E_SLOW=4 with --workers=1).
const slow = Math.max(1, Number(process.env.OFFICE_E2E_SLOW ?? 1) || 1)

export default defineConfig({
  testDir: './e2e',
  globalSetup: './e2e/global-setup.ts',
  timeout: 180_000 * slow,
  expect: { timeout: 15_000 * slow },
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
    timeout: 900_000,
  },
})

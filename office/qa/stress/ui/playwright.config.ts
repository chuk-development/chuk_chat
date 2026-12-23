import path from 'node:path'
import { defineConfig } from '@playwright/test'

// Headless system Chrome only. The app is a production build in "e2e" mode
// (test hooks on) written to our scratch folder, served by vite preview.
const port = Number(process.env.STRESS_UI_PORT ?? 5297)
const app = path.resolve(import.meta.dirname, '../../../app')
const out = path.resolve(import.meta.dirname, '../../../../_scratch/office/qa/stress/app-e2e')

export default defineConfig({
  testDir: '.',
  testMatch: /.*\.spec\.ts/,
  globalSetup: './global-setup.ts',
  timeout: 900_000,
  expect: { timeout: 20_000 },
  fullyParallel: false,
  workers: 1,
  reporter: [['list']],
  outputDir: path.resolve(import.meta.dirname, '../../../../_scratch/office/qa/stress/ui/test-results'),
  use: { baseURL: `http://127.0.0.1:${port}`, channel: 'chrome', headless: true, viewport: { width: 1440, height: 900 }, locale: 'de-DE', timezoneId: 'Europe/Berlin', permissions: ['clipboard-read', 'clipboard-write'] },
  webServer: {
    command: `cd ${app} && ${process.env.STRESS_UI_NOBUILD ? 'true' : `npx vite build --mode e2e --outDir ${out} --emptyOutDir --bypass-lock`} && npx vite preview --outDir ${out} --host 127.0.0.1 --port ${port} --strictPort --bypass-lock`,
    url: `http://127.0.0.1:${port}`,
    reuseExistingServer: false,
    timeout: 1_800_000,
  },
})

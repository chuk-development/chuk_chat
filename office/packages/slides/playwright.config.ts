import { defineConfig } from '@playwright/test'

// Headless system Chrome only (office/ARCHITECTURE.md). No browser downloads.
export default defineConfig({
  testDir: 'e2e',
  timeout: 60_000,
  fullyParallel: false,
  workers: 2,
  reporter: [['list']],
  outputDir: '../../../_scratch/office/slides/test-results',
  use: {
    channel: 'chrome',
    headless: true,
    viewport: { width: 1440, height: 900 },
    baseURL: 'http://127.0.0.1:5183/',
    acceptDownloads: true,
  },
  webServer: {
    command: 'npx vite --port 5183 --strictPort',
    url: 'http://127.0.0.1:5183/',
    reuseExistingServer: true,
    timeout: 60_000,
  },
})

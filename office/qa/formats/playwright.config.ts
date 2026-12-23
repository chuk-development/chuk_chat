import { defineConfig } from '@playwright/test'

// Headless system Chrome only (no browser download, never the owner's display).
export default defineConfig({
  testDir: 'e2e',
  timeout: 15 * 60 * 1000,
  workers: 1,
  reporter: [['list']],
  use: { channel: 'chrome', headless: true, baseURL: 'http://127.0.0.1:5195' },
  webServer: {
    command: 'npx vite --config harness/vite.config.ts',
    url: 'http://127.0.0.1:5195/index.html',
    reuseExistingServer: false,
    timeout: 300 * 1000,
    env: { DISPLAY: '', WAYLAND_DISPLAY: '' },
  },
})

import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: 'e2e',
  timeout: 60_000,
  fullyParallel: false,
  workers: 1, // the performance test needs the machine for itself
  reporter: [['list']],
  use: {
    channel: 'chrome',
    headless: true,
    viewport: { width: 1440, height: 900 },
    baseURL: 'http://localhost:5182',
    acceptDownloads: true,
  },
  webServer: {
    command: 'npx vite --port 5182 --strictPort',
    url: 'http://localhost:5182',
    reuseExistingServer: true,
    timeout: 60_000,
  },
});

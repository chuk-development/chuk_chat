// Checks the production build (npm run build && npx vite preview --port 5189).
import { chromium } from '@playwright/test';
const browser = await chromium.launch({ channel: 'chrome', headless: true });
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
page.on('pageerror', (e) => console.log('pageerror', e.message));
await page.goto('http://localhost:5189/?single&seed=budget');
await page.waitForFunction(() => !!window.__sheets?.a);
await page.evaluate(() => window.__sheets.a.engine.idle());
console.log('B14 =', await page.evaluate(() => window.__sheets.a.engine.formatted(window.__sheets.a.sid, 13, 1)));
const blob = await page.evaluate(async () => (await window.__sheets.a.api.exportFile('xlsx')).size);
console.log('xlsx bytes', blob);
await browser.close();

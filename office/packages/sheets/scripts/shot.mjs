// Headless screenshot of the demo: node scripts/shot.mjs <url-path> <out.png> [w] [h]
import { chromium } from '@playwright/test';
const [, , path = '/', out = '../../../_scratch/office/sheets/shot.png', w = '1440', h = '900'] = process.argv;
const browser = await chromium.launch({ channel: 'chrome', headless: true });
const page = await browser.newPage({ viewport: { width: +w, height: +h } });
page.on('console', (m) => { if (m.type() === 'error' || m.type() === 'warning') console.log('console', m.type(), m.text()); });
page.on('pageerror', (e) => console.log('pageerror', e.message));
await page.goto('http://localhost:5182' + path);
await page.waitForSelector('[data-grid-canvas]', { timeout: 20000 });
await page.waitForTimeout(800);
await page.screenshot({ path: out });
console.log('saved', out);
await browser.close();

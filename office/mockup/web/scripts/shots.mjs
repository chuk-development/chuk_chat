// Takes the 6 contract screenshots (office/mockup/DESIGN.md) with headless
// Playwright on system Chrome, and measures icon centering.
//
//   npm run build && node scripts/shots.mjs [outDir]
//
// Starts `vite preview` on a free port, shoots, and stops the server again.
import { spawn } from 'node:child_process'
import { mkdirSync } from 'node:fs'
import net from 'node:net'
import path from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

import { chromium } from 'playwright'

const root = path.resolve(import.meta.dirname, '..')
const outDir = path.resolve(process.argv[2] ?? path.join(root, '../../../_scratch/office-mockup/web'))
mkdirSync(outDir, { recursive: true })

const SHOTS = [
  ['1_docs.png', 'app=docs'],
  ['2_sheets.png', 'app=sheets'],
  ['3_slides.png', 'app=slides'],
  ['4_share.png', 'app=docs&overlay=share'],
  ['5_history.png', 'app=docs&overlay=history'],
  ['6_docs_dark.png', 'app=docs&theme=dark'],
]

function freePort() {
  return new Promise((resolve, reject) => {
    const s = net.createServer()
    s.once('error', reject)
    s.listen(0, '127.0.0.1', () => {
      const { port } = s.address()
      s.close(() => resolve(port))
    })
  })
}

async function waitFor(url, ms = 45000) {
  const end = Date.now() + ms
  while (Date.now() < end) {
    try {
      const r = await fetch(url)
      if (r.ok) return
    } catch {
      /* not up yet */
    }
    await sleep(200)
  }
  throw new Error(`server did not start: ${url}`)
}

const port = await freePort()
const server = spawn(
  path.join(root, 'node_modules/.bin/vite'),
  ['preview', '--host', '127.0.0.1', '--port', String(port), '--strictPort'],
  {
    cwd: root,
    stdio: 'ignore',
  },
)
const base = `http://127.0.0.1:${port}/`

let browser
try {
  await waitFor(base)
  // System Chrome, headless. No custom user agent.
  browser = await chromium.launch({ channel: 'chrome', headless: true })
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 })
  const page = await context.newPage()
  const errors = []
  page.on('pageerror', (e) => errors.push(String(e)))
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()))

  for (const [file, query] of SHOTS) {
    await page.goto(`${base}?${query}`, { waitUntil: 'networkidle' })
    await page.evaluate(() => document.fonts.ready)
    await page.mouse.move(1439, 899)
    await sleep(700)
    await page.screenshot({ path: path.join(outDir, file) })
    console.log('shot', path.join(outDir, file))
  }

  // Icon centering: icon box center vs button center, for every icon button.
  let worst = 0
  let count = 0
  for (const query of ['app=docs', 'app=sheets', 'app=slides', 'app=docs&overlay=history']) {
    await page.goto(`${base}?${query}`, { waitUntil: 'networkidle' })
    const res = await page.evaluate(() => {
      const out = []
      for (const b of document.querySelectorAll('[data-icon-button]')) {
        const svg = b.querySelector('svg')
        if (!svg) continue
        const br = b.getBoundingClientRect()
        const ir = svg.getBoundingClientRect()
        if (br.width === 0) continue
        out.push({
          label: b.getAttribute('aria-label'),
          dx: ir.x + ir.width / 2 - (br.x + br.width / 2),
          dy: ir.y + ir.height / 2 - (br.y + br.height / 2),
        })
      }
      return out
    })
    for (const r of res) {
      count++
      const d = Math.max(Math.abs(r.dx), Math.abs(r.dy))
      worst = Math.max(worst, d)
      if (d > 0.5) console.log(`OFF-CENTER ${query} "${r.label}" dx=${r.dx.toFixed(2)} dy=${r.dy.toFixed(2)}`)
    }
  }
  console.log(`icon centering: ${count} icon buttons, worst offset ${worst.toFixed(2)} px`)
  if (errors.length) console.log('page errors:\n' + errors.join('\n'))
} finally {
  await browser?.close()
  server.kill()
}

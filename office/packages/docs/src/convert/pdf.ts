import type { TypstSource } from './typst'

/**
 * PDF export with typst.ts (Typst compiled to WASM, Apache-2.0). Loaded on
 * first use only (the compiler is about 28 MB). Fonts: Geist and Geist Mono,
 * bundled in src/fonts (OFL); no font is fetched from a CDN.
 */

export interface TypstEnv {
  wasm: () => Promise<string | Uint8Array | ArrayBuffer>
  fonts: () => Promise<Uint8Array[]>
  /** The SVG renderer WASM (typst-ts-renderer), for page images without the editor. */
  rendererWasm?: () => Promise<string | Uint8Array | ArrayBuffer>
}

const FONT_URLS = [
  () => import('../fonts/Geist-Regular.ttf?url'),
  () => import('../fonts/Geist-Italic.ttf?url'),
  () => import('../fonts/Geist-Medium.ttf?url'),
  () => import('../fonts/Geist-SemiBold.ttf?url'),
  () => import('../fonts/Geist-SemiBoldItalic.ttf?url'),
  () => import('../fonts/Geist-Bold.ttf?url'),
  () => import('../fonts/Geist-BoldItalic.ttf?url'),
  () => import('../fonts/GeistMono-Regular.ttf?url'),
  () => import('../fonts/GeistMono-Bold.ttf?url'),
]

const browserEnv: TypstEnv = {
  wasm: async () => (await import('@myriaddreamin/typst-ts-web-compiler/wasm?url')).default as string,
  rendererWasm: async () => (await import('@myriaddreamin/typst-ts-renderer/wasm?url')).default as string,
  fonts: async () => {
    const urls = await Promise.all(FONT_URLS.map((f) => f()))
    return Promise.all(urls.map(async (u) => new Uint8Array(await (await fetch(u.default)).arrayBuffer())))
  },
}

let env: TypstEnv = browserEnv
type Compiler = Awaited<ReturnType<typeof makeCompiler>>
let compilerPromise: Promise<Compiler> | null = null

/** Tests (Node) pass their own loader for the WASM file and the fonts. */
export function setTypstEnv(e: TypstEnv) {
  env = e
  compilerPromise = null
  rendererPromise = null
}

type Renderer = { renderSvg: (o: { format: 'vector'; artifactContent: Uint8Array }) => Promise<string> }
let rendererPromise: Promise<Renderer> | null = null

/** The compiler, made once. A failed load (offline, module not fetched) is not kept: the next call tries again. */
function getCompiler(): Promise<Compiler> {
  if (!compilerPromise) {
    const p = makeCompiler()
    compilerPromise = p
    p.catch(() => {
      if (compilerPromise === p) compilerPromise = null
    })
  }
  return compilerPromise
}

function getRenderer(): Promise<Renderer> {
  if (!rendererPromise) {
    const p = makeRenderer()
    rendererPromise = p
    p.catch(() => {
      if (rendererPromise === p) rendererPromise = null
    })
  }
  return rendererPromise
}

async function makeRenderer(): Promise<Renderer> {
  const typst = await import('@myriaddreamin/typst.ts')
  if (!env.rendererWasm) throw new Error('Kein Typst-Renderer.')
  const r = typst.createTypstRenderer()
  const wasm = await env.rendererWasm()
  await r.init({ getModule: () => wasm })
  return r as unknown as Renderer
}

async function compileVector(src: TypstSource): Promise<Uint8Array> {
  const compiler = await getCompiler()
  const job = queue.then(async () => {
    compiler.resetShadow()
    compiler.addSource('/main.typ', src.source)
    for (const [name, bytes] of Object.entries(src.files)) compiler.mapShadow('/' + name, bytes)
    const res = await compiler.compile({ mainFilePath: '/main.typ', format: 0 as never, diagnostics: 'unix' })
    if (!res.result) throw new Error('Typst: ' + (res.diagnostics ?? []).join('\n'))
    return res.result
  })
  queue = job.catch(() => undefined)
  return job
}

/**
 * One page of the Typst layout as SVG (the exact PDF layout; works without
 * the editor view). Returns the SVG, the page count and the page size in pt.
 */
export async function renderTypstPage(src: TypstSource, page: number): Promise<{ svg: string; pages: number; width: number; height: number }> {
  const vector = await compileVector(src)
  const svg = await (await getRenderer()).renderSvg({ format: 'vector', artifactContent: vector })
  const groups = [...svg.matchAll(/<g[^>]*class="typst-page"[^>]*transform="translate\(([\d.]+),\s*([\d.]+)\)"[^>]*data-page-width="([\d.]+)"[^>]*data-page-height="([\d.]+)"/g)]
  if (!groups.length) throw new Error('Typst: keine Seiten.')
  if (page < 1 || page > groups.length) throw new Error(`Das Dokument hat nur ${groups.length} Seite(n).`)
  const g = groups[page - 1]
  const [x, y, w, h] = [Number(g[1]), Number(g[2]), Number(g[3]), Number(g[4])]
  // Crop the stacked pages to one page.
  const out = svg.replace(/<svg([^>]*)>/, (_m, attrs: string) => {
    const a = attrs.replace(/\s(width|height|viewBox)="[^"]*"/g, '')
    return `<svg${a} width="${w}" height="${h}" viewBox="${x} ${y} ${w} ${h}">`
  })
  return { svg: out, pages: groups.length, width: w, height: h }
}

/** SVG -> PNG data URL in a browser; SVG data URL where there is no canvas (Node). */
export async function svgToImage(svg: string, width: number, height: number, scale = 1.333): Promise<string> {
  const svgUrl = 'data:image/svg+xml;base64,' + btoa(unescape(encodeURIComponent(svg)))
  if (typeof document === 'undefined' || typeof Image === 'undefined') return svgUrl
  try {
    const img = new Image()
    await new Promise<void>((ok, bad) => {
      img.onload = () => ok()
      img.onerror = () => bad(new Error('SVG'))
      img.src = svgUrl
    })
    const c = document.createElement('canvas')
    c.width = Math.round(width * scale)
    c.height = Math.round(height * scale)
    const ctx = c.getContext('2d')
    if (!ctx) return svgUrl
    ctx.fillStyle = '#ffffff'
    ctx.fillRect(0, 0, c.width, c.height)
    ctx.drawImage(img, 0, 0, c.width, c.height)
    return c.toDataURL('image/png')
  } catch {
    return svgUrl
  }
}

async function makeCompiler() {
  const typst = await import('@myriaddreamin/typst.ts')
  const compiler = typst.createTypstCompiler()
  const [wasm, fonts] = await Promise.all([env.wasm(), env.fonts()])
  await compiler.init({
    getModule: () => wasm,
    beforeBuild: [typst.initOptions.disableDefaultFontAssets(), typst.loadFonts(fonts, { assets: false })],
  })
  return compiler
}

let queue: Promise<unknown> = Promise.resolve()

/** Compile Typst markup to PDF bytes. Throws with the Typst diagnostics on error. */
export async function compileTypstPdf(src: TypstSource): Promise<Uint8Array> {
  const compiler = await getCompiler()
  // One compile at a time: the compiler keeps one shadow file system.
  const job = queue.then(async () => {
    compiler.resetShadow()
    compiler.addSource('/main.typ', src.source)
    for (const [name, bytes] of Object.entries(src.files)) compiler.mapShadow('/' + name, bytes)
    const res = await compiler.compile({ mainFilePath: '/main.typ', format: 1 as never, diagnostics: 'unix' })
    if (!res.result) throw new Error('Typst: ' + (res.diagnostics ?? []).join('\n'))
    return res.result
  })
  queue = job.catch(() => undefined)
  return job
}

/** Number of pages in a PDF (counts page objects; works for Typst output). */
export function pdfPageCount(pdf: Uint8Array): number {
  const text = new TextDecoder('latin1').decode(pdf)
  const m = /\/Type\s*\/Pages[^>]*?\/Count\s+(\d+)/.exec(text) ?? /\/Count\s+(\d+)[^>]*?\/Type\s*\/Pages/.exec(text)
  if (m) return Number(m[1])
  return (text.match(/\/Type\s*\/Page(?!s)/g) ?? []).length
}

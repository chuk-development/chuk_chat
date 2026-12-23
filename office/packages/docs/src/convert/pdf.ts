import type { TypstSource } from './typst'

/**
 * PDF export with typst.ts (Typst compiled to WASM, Apache-2.0). Loaded on
 * first use only (the compiler is about 28 MB). Fonts: Geist and Geist Mono,
 * bundled in src/fonts (OFL); no font is fetched from a CDN.
 */

export interface TypstEnv {
  wasm: () => Promise<string | Uint8Array | ArrayBuffer>
  fonts: () => Promise<Uint8Array[]>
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
  if (!compilerPromise) compilerPromise = makeCompiler()
  const compiler = await compilerPromise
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

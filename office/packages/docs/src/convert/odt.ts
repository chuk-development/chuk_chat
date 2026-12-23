/**
 * odt via pandoc-wasm (pandoc is GPL-2.0-or-later). It runs as a separate
 * WASM program; no pandoc code is in our source. Loaded on first use only
 * (the WASM file is about 60 MB).
 *
 * Export: our docx -> pandoc -> odt. Import: odt -> pandoc -> docx -> our docx import.
 */

type ConvertFn = (options: Record<string, unknown>, stdin: string | null, files?: Record<string, string | Blob>) => Promise<{
  stdout: string
  stderr: string
  files: Record<string, string | Blob>
}>

export type PandocLoader = () => Promise<{ convert: ConvertFn }>

const browserLoader: PandocLoader = async () => {
  const [{ createPandocInstance }, wasmUrl] = await Promise.all([import('pandoc-wasm/core'), import('pandoc-wasm/pandoc.wasm?url')])
  const bytes = await (await fetch((wasmUrl as { default: string }).default)).arrayBuffer()
  return (await createPandocInstance(bytes)) as unknown as { convert: ConvertFn }
}

let loader: PandocLoader = browserLoader
let instance: Promise<{ convert: ConvertFn }> | null = null

export function setPandocLoader(l: PandocLoader) {
  loader = l
  instance = null
}

/** pandoc, loaded once. A failed load (offline, module not fetched) is not kept: the next call tries again. */
async function pandoc() {
  if (!instance) {
    const p = loader()
    instance = p
    p.catch(() => {
      if (instance === p) instance = null
    })
  }
  return instance
}

async function toBlob(v: string | Blob | undefined): Promise<Uint8Array> {
  if (!v) throw new Error('pandoc: keine Ausgabe')
  if (typeof v === 'string') return new TextEncoder().encode(v)
  return new Uint8Array(await v.arrayBuffer())
}

async function run(from: string, to: string, input: Uint8Array): Promise<Uint8Array> {
  const p = await pandoc()
  const res = await p.convert({ from, to, 'input-files': ['in.' + from], 'output-file': 'out.' + to }, null, {
    ['in.' + from]: new Blob([input as BlobPart]),
  })
  if (!res.files['out.' + to]) throw new Error('pandoc: ' + (res.stderr || 'Umwandlung fehlgeschlagen'))
  return toBlob(res.files['out.' + to])
}

export function docxToOdt(docx: Uint8Array): Promise<Uint8Array> {
  return run('docx', 'odt', docx)
}

export function odtToDocx(odt: Uint8Array): Promise<Uint8Array> {
  return run('odt', 'docx', odt)
}

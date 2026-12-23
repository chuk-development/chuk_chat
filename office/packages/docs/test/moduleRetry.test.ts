/*
 * A module that failed to load (offline, WASM not fetched yet) must not be
 * cached: the next export tries again (pdf.ts compiler, odt.ts pandoc).
 */
import { readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

import { afterAll, describe, expect, it } from 'vitest'

import { docxToOdt, setPandocLoader } from '../src/convert/odt'
import { compileTypstPdf, setTypstEnv } from '../src/convert/pdf'
import { useNodeTypst } from './helpers'

const here = import.meta.dirname
const FONTS = resolve(here, '../src/fonts')

describe('failed module loads are retried', () => {
  afterAll(() => useNodeTypst())

  it('pdf: the Typst compiler loads again after a failed first load', async () => {
    const wasm = readFileSync(resolve(here, '../node_modules/@myriaddreamin/typst-ts-web-compiler/pkg/typst_ts_web_compiler_bg.wasm'))
    const fonts = ['Geist-Regular', 'Geist-Bold'].map((f) => new Uint8Array(readFileSync(join(FONTS, f + '.ttf'))))
    let calls = 0
    setTypstEnv({
      wasm: async () => {
        calls++
        if (calls === 1) throw new Error('offline')
        return new Uint8Array(wasm)
      },
      fonts: async () => fonts,
    })
    const src = { source: '= Titel\n\nText.', files: {} }
    await expect(compileTypstPdf(src)).rejects.toThrow('offline')
    const pdf = await compileTypstPdf(src)
    expect(new TextDecoder().decode(pdf.slice(0, 5))).toBe('%PDF-')
    expect(calls).toBe(2)
  }, 120_000)

  it('odt: pandoc loads again after a failed first load', async () => {
    let calls = 0
    setPandocLoader(async () => {
      calls++
      if (calls === 1) throw new Error('Modul nicht geladen')
      return { convert: async () => ({ stdout: '', stderr: '', warnings: [], files: {}, mediaFiles: {}, out: 'x' }) } as never
    })
    await expect(docxToOdt(new Uint8Array([1]))).rejects.toThrow('Modul nicht geladen')
    await docxToOdt(new Uint8Array([1])).catch(() => {})
    expect(calls).toBe(2)
  })
})

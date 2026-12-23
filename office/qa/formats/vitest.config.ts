import { resolve } from 'node:path'
import { defineConfig } from 'vitest/config'

// Each office package has its own node_modules. The tests import the
// packages' source by relative path; bare imports made by the tests
// themselves (yjs, awareness, IronCalc, pandoc) are aliased to the copy of
// the package under test, so there is only one yjs per project.
const PKG = resolve(import.meta.dirname, '../../packages')
const nm = (pkg: string, p: string) => resolve(PKG, pkg, 'node_modules', p)

const common = { testTimeout: 600000, hookTimeout: 600000, pool: 'forks' as const }

export default defineConfig({
  test: {
    reporters: ['default'],
    projects: [
      {
        test: { ...common, name: 'docs', environment: 'node', include: ['tests/docs*.test.ts'], setupFiles: ['tests/docs.setup.ts'] },
        resolve: {
          alias: [
            { find: /^yjs$/, replacement: nm('docs', 'yjs/dist/yjs.mjs') },
            { find: /^pandoc-wasm\/core$/, replacement: nm('docs', 'pandoc-wasm/core.js') },
            { find: /^jszip$/, replacement: nm('docs', 'jszip/lib/index.js') },
            { find: /^@tiptap\/pm\/(\w+)$/, replacement: nm('docs', '@tiptap/pm/dist/$1/index.js') },
            { find: /^happy-dom$/, replacement: resolve(import.meta.dirname, 'node_modules/happy-dom/lib/index.js') },
          ],
        },
      },
      {
        test: { ...common, name: 'sheets', environment: 'node', include: ['tests/sheets*.test.ts'], setupFiles: ['tests/sheets.setup.ts'] },
        resolve: {
          alias: [
            { find: /^yjs$/, replacement: nm('sheets', 'yjs/dist/yjs.mjs') },
            { find: /^y-protocols\/awareness$/, replacement: nm('sheets', 'y-protocols/awareness.js') },
            { find: /^@ironcalc\/wasm$/, replacement: nm('sheets', '@ironcalc/wasm/wasm.js') },
            { find: /^jszip$/, replacement: nm('sheets', 'jszip/lib/index.js') },
          ],
        },
      },
      {
        test: { ...common, name: 'slides', environment: 'node', include: ['tests/slides*.test.ts'] },
        resolve: {
          alias: [
            { find: /^yjs$/, replacement: nm('slides', 'yjs/dist/yjs.mjs') },
            { find: /^jszip$/, replacement: nm('slides', 'jszip/lib/index.js') },
          ],
        },
      },
      {
        test: { ...common, name: 'compare', environment: 'node', include: ['tests/compare*.test.ts'] },
      },
    ],
  },
})

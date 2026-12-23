import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vitest/config'

const r = (p: string) => fileURLToPath(new URL(p, import.meta.url))
const PKG = '../../packages'

// One copy of yjs / y-protocols for every package (like the app's resolve.dedupe):
// the sync provider, the editor models and y-tiptap must share Y types.
export default defineConfig({
  resolve: {
    alias: [
      { find: /^yjs$/, replacement: r(`${PKG}/sync/node_modules/yjs/dist/yjs.mjs`) },
      { find: /^y-protocols\/awareness$/, replacement: r(`${PKG}/sync/node_modules/y-protocols/awareness.js`) },
      { find: /^y-protocols\/sync$/, replacement: r(`${PKG}/sync/node_modules/y-protocols/sync.js`) },
      { find: '@office/crypto/messages', replacement: r(`${PKG}/crypto/src/messages.ts`) },
      { find: '@office/crypto/bytes', replacement: r(`${PKG}/crypto/src/bytes.ts`) },
      { find: '@office/crypto/roster', replacement: r(`${PKG}/crypto/src/roster.ts`) },
      { find: /^@office\/crypto$/, replacement: r(`${PKG}/crypto/src/index.ts`) },
      { find: '@office/protocol', replacement: r(`${PKG}/sync/src/protocol.ts`) },
    ],
  },
  test: {
    include: ['test/**/*.test.ts'],
    testTimeout: 600_000,
    hookTimeout: 120_000,
    fileParallelism: false,
    pool: 'forks',
    reporters: ['verbose'],
    server: { deps: { inline: [/@tiptap\/y-tiptap/, /@tiptap\/extension-collaboration/, /y-protocols/, /lib0/] } },
  },
})

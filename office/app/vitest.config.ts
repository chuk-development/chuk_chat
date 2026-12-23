import path from 'node:path'
import { defineConfig } from 'vitest/config'

const src = (p: string) => path.resolve(import.meta.dirname, p)
const syncRoot = process.env.OFFICE_SYNC_ROOT ? path.resolve(process.env.OFFICE_SYNC_ROOT) : src('../packages')

export default defineConfig({
  // The packages live next to the app (their CSS is imported with ?inline by Slides).
  server: { fs: { allow: [src('..'), syncRoot] } },
  resolve: {
    alias: {
      '@': src('./src'),
      '@office/crypto': path.join(syncRoot, 'crypto/src/index.ts'),
      '@office/sync': path.join(syncRoot, 'sync/src/index.ts'),
      '@office/docs': src('../packages/docs/src/index.ts'),
      '@office/sheets': src('../packages/sheets/src/index.ts'),
      '@office/slides': src('../packages/slides/src/index.ts'),
      '@office/ai': src('../packages/ai/src/index.ts'),
    },
    dedupe: ['yjs', 'y-protocols', 'lib0', 'react', 'react-dom', 'lucide-react', 'radix-ui'],
  },
  test: {
    environment: 'jsdom',
    include: ['src/**/*.test.ts', 'src/**/*.test.tsx'],
    setupFiles: ['./src/test/setup.ts'],
    testTimeout: 30_000,
    css: false,
  },
})

import path from 'node:path'
import tailwindcss from '@tailwindcss/vite'
import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

const src = (p: string) => path.resolve(import.meta.dirname, p)

// OFFICE_SYNC_ROOT: use @office/crypto and @office/sync from another checkout
// (e.g. a known-good copy while those packages are being changed). Default: ../packages.
const syncRoot = process.env.OFFICE_SYNC_ROOT ? path.resolve(process.env.OFFICE_SYNC_ROOT) : src('../packages')

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: { port: 5180, strictPort: true, fs: { allow: [src('..'), syncRoot] } },
  preview: { port: 5180, strictPort: true },
  // Each editor, the AI pane and every WASM file are reached only through
  // dynamic imports (src/integration/editors.ts, templates.ts, ai.tsx), so the
  // bundler splits them into their own chunks; the start page loads none of them.
  build: {
    manifest: true,
    chunkSizeWarningLimit: 4000,
    target: 'es2022',
  },
  worker: { format: 'es' },
  assetsInclude: ['**/*.wasm', '**/*.ttf'],
  optimizeDeps: { exclude: ['@ironcalc/wasm', 'pandoc-wasm', '@myriaddreamin/typst-ts-web-compiler', '@myriaddreamin/typst-ts-renderer'] },
  resolve: {
    alias: {
      '@': src('./src'),
      // Real packages (TypeScript source). Only src/integration/ imports them.
      '@office/crypto': path.join(syncRoot, 'crypto/src/index.ts'),
      '@office/sync': path.join(syncRoot, 'sync/src/index.ts'),
      '@office/docs': src('../packages/docs/src/index.ts'),
      '@office/sheets': src('../packages/sheets/src/index.ts'),
      '@office/slides': src('../packages/slides/src/index.ts'),
      '@office/ai': src('../packages/ai/src/index.ts'),
    },
    // One copy of each, also when a package under ../packages has its own node_modules.
    dedupe: ['yjs', 'y-protocols', 'lib0', 'react', 'react-dom', 'lucide-react', 'radix-ui'],
  },
})

import path from 'node:path'
import tailwindcss from '@tailwindcss/vite'
import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

const src = (p: string) => path.resolve(import.meta.dirname, p)

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: { port: 5180, strictPort: true },
  preview: { port: 5180, strictPort: true },
  build: { chunkSizeWarningLimit: 1500 },
  resolve: {
    alias: {
      '@': src('./src'),
      // Real packages. Uncomment each line when its package exists, then switch
      // the matching adapter in src/integration/ to it (see README, "Integration").
      // '@office/crypto': src('../packages/crypto/src'),
      // '@office/sync': src('../packages/sync/src'),
      // '@office/docs': src('../packages/docs/src'),
      // '@office/sheets': src('../packages/sheets/src'),
      // '@office/slides': src('../packages/slides/src'),
      // '@office/ai': src('../packages/ai/src'),
    },
    // One copy of each, also when a package under ../packages has its own node_modules.
    dedupe: ['yjs', 'y-protocols', 'y-prosemirror', 'react', 'react-dom'],
  },
})

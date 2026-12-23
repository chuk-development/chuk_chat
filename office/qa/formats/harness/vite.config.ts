import { resolve } from 'node:path'
import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

const SLIDES = resolve(import.meta.dirname, '../../../packages/slides')
export default defineConfig({
  root: import.meta.dirname,
  plugins: [react()],
  resolve: {
    alias: [
      { find: /^yjs$/, replacement: resolve(SLIDES, 'node_modules/yjs/dist/yjs.mjs') },
      { find: /^@fontsource-variable\/geist$/, replacement: resolve(SLIDES, 'node_modules/@fontsource-variable/geist/index.css') },
    ],
  },
  server: { port: 5195, strictPort: true, host: '127.0.0.1', fs: { allow: [resolve(import.meta.dirname, '../../..')] } },
  logLevel: 'warn',
})

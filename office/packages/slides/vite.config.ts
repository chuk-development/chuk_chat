import react from '@vitejs/plugin-react'
import { defineConfig } from 'vitest/config'

export default defineConfig({
  root: 'demo',
  plugins: [react()],
  server: { port: 5183, strictPort: true, host: '127.0.0.1' },
  resolve: { dedupe: ['yjs', 'y-protocols', 'react', 'react-dom'] },
  build: { outDir: '../dist-demo', emptyOutDir: true, chunkSizeWarningLimit: 4000 },
  test: {
    root: '.',
    include: ['test/**/*.test.ts', 'test/**/*.test.tsx'],
    environment: 'node',
    testTimeout: 60000,
  },
})

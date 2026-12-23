/// <reference types="vitest/config" />
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  root: 'demo',
  plugins: [react(), tailwindcss()],
  resolve: { dedupe: ['yjs', 'y-protocols', 'react', 'react-dom'] },
  server: { port: 5182, strictPort: true, fs: { allow: ['..'] } },
  optimizeDeps: { exclude: ['@ironcalc/wasm'] },
  build: { outDir: '../dist', emptyOutDir: true, chunkSizeWarningLimit: 4000 },
  test: {
    root: '.',
    include: ['test/**/*.test.ts'],
    setupFiles: ['test/setup.ts'],
    testTimeout: 30000,
    pool: 'forks',
  },
});

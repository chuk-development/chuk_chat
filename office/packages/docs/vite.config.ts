import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

export default defineConfig({
  root: 'demo',
  plugins: [react()],
  resolve: { dedupe: ['yjs', 'y-protocols', '@tiptap/y-tiptap', 'react', 'react-dom'] },
  server: { port: 5181, strictPort: true, fs: { allow: ['..'] } },
  optimizeDeps: { exclude: ['pandoc-wasm', '@myriaddreamin/typst-ts-web-compiler'] },
  assetsInclude: ['**/*.wasm', '**/*.ttf'],
  build: { outDir: '../dist-demo', emptyOutDir: true, target: 'es2022' },
})

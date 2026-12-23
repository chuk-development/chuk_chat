import tailwindcss from '@tailwindcss/vite'
import react from '@vitejs/plugin-react'
import { defineConfig } from 'vitest/config'

// Demo page (npm run dev, port 5184) and Vitest config in one file.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: { port: 5184, strictPort: true, host: '127.0.0.1' },
  resolve: { dedupe: ['react', 'react-dom', 'yjs'] },
  test: {
    include: ['test/**/*.test.ts'],
    environment: 'node',
  },
})

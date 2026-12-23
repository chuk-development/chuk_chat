import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vitest/config';
const r = (p: string) => fileURLToPath(new URL(p, import.meta.url));
export default defineConfig({
  resolve: {
    alias: {
      '@office/crypto/messages': r('../crypto/src/messages.ts'),
      '@office/crypto/bytes': r('../crypto/src/bytes.ts'),
      '@office/crypto/roster': r('../crypto/src/roster.ts'),
      '@office/crypto': r('../crypto/src/index.ts'),
      '@office/protocol': r('./src/protocol.ts'),
      '@office/server': r('../../server/src/server.ts'),
    },
  },
  test: {
    include: ['test/**/*.test.ts'],
    testTimeout: 60000,
    hookTimeout: 30000,
    fileParallelism: false,
  },
});

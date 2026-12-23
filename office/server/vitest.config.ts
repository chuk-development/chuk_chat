import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vitest/config';
const r = (p: string) => fileURLToPath(new URL(p, import.meta.url));
export default defineConfig({
  resolve: {
    alias: {
      '@office/crypto/messages': r('../packages/crypto/src/messages.ts'),
      '@office/crypto/bytes': r('../packages/crypto/src/bytes.ts'),
      '@office/crypto/roster': r('../packages/crypto/src/roster.ts'),
      '@office/protocol': r('../packages/sync/src/protocol.ts'),
      '@office/crypto': r('../packages/crypto/src/index.ts'),
    },
  },
  test: { include: ['test/**/*.test.ts'], testTimeout: 30000, fileParallelism: false },
});

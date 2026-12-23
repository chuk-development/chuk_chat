// Entry point.
//   node server.mjs                 start the server
//   node server.mjs backup <file>   consistent copy of the database (VACUUM INTO), server may run
import { configFromEnv } from './config.js';
import { Store } from './db.js';
import { createLogger } from './log.js';
import { startServer } from './server.js';

const cfg = configFromEnv();
const log = createLogger(cfg.logLevel);

if (process.argv[2] === 'backup') {
  const file = process.argv[3];
  if (!file) {
    console.error('usage: server backup <file>');
    process.exit(2);
  }
  const store = new Store(cfg.dataDir);
  store.backupTo(file);
  store.db.close();
  log.info('backup_done', { file });
  process.exit(0);
}

const s = await startServer({ ...cfg, logger: log });

let closing = false;
const stop = async (sig: string) => {
  if (closing) return;
  closing = true;
  log.info('shutdown', { signal: sig });
  // hard stop if something hangs
  setTimeout(() => {
    log.error('shutdown_timeout');
    process.exit(1);
  }, 15000).unref();
  try {
    await s.close();
    process.exit(0);
  } catch (e) {
    log.error('shutdown_failed', { message: (e as Error).message });
    process.exit(1);
  }
};
process.on('SIGINT', () => void stop('SIGINT'));
process.on('SIGTERM', () => void stop('SIGTERM'));
process.on('uncaughtException', (e) => {
  log.error('uncaught', { message: e.message });
  void stop('uncaughtException');
});

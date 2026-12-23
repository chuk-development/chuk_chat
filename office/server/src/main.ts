import { configFromEnv } from './config.js';
import { startServer } from './server.js';

const cfg = configFromEnv();
const s = await startServer(cfg);
console.log(`office-server listening on ${cfg.host}:${s.port}, data in ${cfg.dataDir}`);

let closing = false;
const stop = async (sig: string) => {
  if (closing) return;
  closing = true;
  console.log(`${sig}: closing`);
  await s.close();
  process.exit(0);
};
process.on('SIGINT', () => void stop('SIGINT'));
process.on('SIGTERM', () => void stop('SIGTERM'));

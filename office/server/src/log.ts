// Structured logs: one JSON object per line on stdout (errors on stderr).
// Never log content, keys, tokens, titles or full IPs. IPs appear only as a
// short salted hash (the salt changes on every start), document ids only as
// an 8-character prefix.

import crypto from 'node:crypto';

export type Level = 'debug' | 'info' | 'warn' | 'error' | 'silent';
const ORDER: Record<Level, number> = { debug: 10, info: 20, warn: 30, error: 40, silent: 100 };
const salt = crypto.randomBytes(16);

export const ipTag = (ip: string) => crypto.createHmac('sha256', salt).update(ip).digest('base64url').slice(0, 10);
export const docTag = (id: string) => id.slice(0, 8);

export interface Logger {
  debug(event: string, fields?: Record<string, unknown>): void;
  info(event: string, fields?: Record<string, unknown>): void;
  warn(event: string, fields?: Record<string, unknown>): void;
  error(event: string, fields?: Record<string, unknown>): void;
}

export function createLogger(level: Level, out: (line: string, isErr: boolean) => void = defaultOut): Logger {
  const min = ORDER[level] ?? ORDER.info;
  const emit = (lv: Exclude<Level, 'silent'>, event: string, fields?: Record<string, unknown>) => {
    if (ORDER[lv] < min) return;
    out(JSON.stringify({ ts: new Date().toISOString(), level: lv, event, ...fields }), lv === 'error' || lv === 'warn');
  };
  return {
    debug: (e, f) => emit('debug', e, f),
    info: (e, f) => emit('info', e, f),
    warn: (e, f) => emit('warn', e, f),
    error: (e, f) => emit('error', e, f),
  };
}

function defaultOut(line: string, isErr: boolean) {
  (isErr ? process.stderr : process.stdout).write(line + '\n');
}

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startServer, type RunningServer } from '@office/server';
import type { Config } from '../../../server/src/config';
import { MemoryStore, openDocument, type DocKeys, type OpenOptions, type OpenedDocument } from '../src/index';

export const SCRATCH = path.resolve(fileURLToPath(new URL('.', import.meta.url)), '../../../../_scratch/office/sync');

let n = 0;
export function freshDataDir(name: string): string {
  const d = path.join(SCRATCH, 'data', `${name}-${process.pid}-${Date.now()}-${n++}`);
  fs.mkdirSync(d, { recursive: true });
  return d;
}

export async function testServer(name: string, cfg: Partial<Config> = {}): Promise<RunningServer> {
  return startServer({ port: 0, host: '127.0.0.1', dataDir: freshDataDir(name), pingMs: 60000, ...cfg });
}

let userN = 0;
export async function client(
  server: { url: string },
  docId: string,
  keys: DocKeys,
  extra: Partial<OpenOptions> = {},
): Promise<OpenedDocument> {
  const i = userN++;
  return openDocument({
    serverUrl: server.url,
    docId,
    keys,
    user: { id: `u${i}`, name: `User ${i}`, color: '#3366ff' },
    store: new MemoryStore(),
    ...extra,
  });
}

export async function waitFor(cond: () => boolean, timeoutMs = 10000, what = 'condition'): Promise<void> {
  const t0 = Date.now();
  while (!cond()) {
    if (Date.now() - t0 > timeoutMs) throw new Error(`timeout waiting for ${what}`);
    await new Promise((r) => setTimeout(r, 10));
  }
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** Raw file bytes of the SQLite db and its WAL, for plaintext searches. */
export function dbBytes(file: string): Buffer {
  const parts = [file, file + '-wal', file + '-shm'].filter((f) => fs.existsSync(f)).map((f) => fs.readFileSync(f));
  return Buffer.concat(parts);
}

import { deriveReadToken } from '@office/crypto';
import { decodeServer, encodeClient, type ClientMsg, type ServerMsg } from '../src/protocol';
import { wsUrlFor } from '../src/provider';

/** A bare protocol client, for checks the provider would never do. */
export async function rawClient(serverUrl: string, docId: string, docKey: string, sinceSeq = 0) {
  const ws = new WebSocket(wsUrlFor(serverUrl));
  ws.binaryType = 'arraybuffer';
  const frames: Uint8Array[] = [];
  const messages: ServerMsg[] = [];
  let closed: { code: number } | null = null;
  ws.onmessage = (ev) => {
    const b = new Uint8Array(ev.data as ArrayBuffer);
    frames.push(b);
    messages.push(decodeServer(b));
  };
  ws.onclose = (ev) => (closed = { code: ev.code });
  await new Promise<void>((resolve, reject) => {
    ws.onopen = () => resolve();
    ws.onerror = () => reject(new Error('ws error'));
  });
  const readToken = await deriveReadToken(docKey, docId);
  ws.send(encodeClient({ t: 'hello', proto: 1, docId, readToken, sinceSeq }));
  await waitFor(() => messages.some((m) => m.t === 'syncDone') || !!closed, 5000, 'raw sync');
  return {
    ws,
    frames,
    messages,
    closed: () => closed,
    send: (m: ClientMsg) => ws.send(encodeClient(m)),
    sendRaw: (b: Uint8Array<ArrayBuffer>) => ws.send(b),
    close: () => ws.close(),
  };
}

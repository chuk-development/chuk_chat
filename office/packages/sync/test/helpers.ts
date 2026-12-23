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

export async function testServer(name: string, cfg: Partial<Config> & { fetch?: typeof fetch } = {}): Promise<RunningServer> {
  return startServer({ port: 0, host: '127.0.0.1', dataDir: freshDataDir(name), pingMs: 60000, logLevel: 'silent', ...cfg });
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
import { PROTOCOL_VERSION, Reassembler, decodeServer, encodeClient, isFragment, type ClientMsg, type ServerMsg } from '../src/protocol';
import { wsUrlFor } from '../src/provider';

/** A bare protocol client, for checks the provider would never do. */
export async function rawClient(serverUrl: string, docId: string, docKey: string, sinceSeq = 0) {
  const ws = new WebSocket(wsUrlFor(serverUrl));
  ws.binaryType = 'arraybuffer';
  const frames: Uint8Array[] = [];
  const messages: ServerMsg[] = [];
  let closed: { code: number } | null = null;
  const frags = new Reassembler(1 << 30);
  ws.onmessage = (ev) => {
    let b: Uint8Array | null = new Uint8Array(ev.data as ArrayBuffer);
    frames.push(b);
    if (isFragment(b)) b = frags.push(b);
    if (b) messages.push(decodeServer(b));
  };
  ws.onclose = (ev) => (closed = { code: ev.code });
  await new Promise<void>((resolve, reject) => {
    ws.onopen = () => resolve();
    ws.onerror = () => reject(new Error('ws error'));
  });
  const readToken = await deriveReadToken(docKey, docId);
  ws.send(encodeClient({ t: 'hello', proto: PROTOCOL_VERSION, docId, readToken, sinceSeq, sinceHash: new Uint8Array(0) }));
  await waitFor(() => messages.some((m) => m.t === 'syncDone') || !!closed, 5000, 'raw sync');
  const welcome = messages.find((m) => m.t === 'welcome') as Extract<ServerMsg, { t: 'welcome' }> | undefined;
  const done = messages.find((m) => m.t === 'syncDone') as Extract<ServerMsg, { t: 'syncDone' }> | undefined;
  return {
    ws,
    frames,
    messages,
    /** Chain head the server announced at join. */
    head: { seq: done?.headSeq ?? 0, hash: done?.headHash ?? new Uint8Array(32), epoch: welcome?.epoch ?? 0 },
    closed: () => closed,
    send: (m: ClientMsg) => ws.send(encodeClient(m)),
    sendRaw: (b: Uint8Array<ArrayBuffer>) => ws.send(b),
    close: () => ws.close(),
  };
}

// ---------------------------------------------------------------------------
// A hostile server between the client and the real server: a WebSocket class
// that lets a test drop, change, reorder or add frames in both directions.

export type ServerHook = (m: ServerMsg) => ServerMsg[] | ServerMsg | null | undefined;
export type ClientHook = (m: ClientMsg) => ClientMsg[] | ClientMsg | null | undefined;

export interface Tamper {
  WebSocket: typeof WebSocket;
  /** Change what the client receives (undefined = unchanged, null = drop). */
  onServer: ServerHook | null;
  /** Change what the client sends. */
  onClient: ClientHook | null;
  /** Hand a server message to the client as if the server had sent it. */
  inject(m: ServerMsg): void;
  /** Called with every message the client sends (after onClient). */
  sent: ((m: ClientMsg) => void) | null;
}

export function tamper(): Tamper {
  const { encodeServer, decodeClient } = protocolCodec;
  const sockets = new Set<WebSocket>();
  const t: Tamper = {
    onServer: null,
    onClient: null,
    sent: null,
    inject(m: ServerMsg) {
      for (const s of sockets) {
        const h = (s as unknown as { _handler?: (ev: MessageEvent) => void })._handler;
        h?.({ data: encodeServer(m).buffer } as MessageEvent);
      }
    },
    WebSocket: class TamperWS extends WebSocket {
      _handler?: (ev: MessageEvent) => void;
      constructor(url: string | URL, protocols?: string | string[]) {
        super(url, protocols);
        sockets.add(this);
        this.addEventListener('close', () => sockets.delete(this));
      }
      set onmessage(h: ((ev: MessageEvent) => void) | null) {
        this._handler = h ?? undefined;
        super.onmessage = !h
          ? null
          : (ev: MessageEvent) => {
              const b = new Uint8Array(ev.data as ArrayBuffer);
              if (!t.onServer || isFragment(b)) return h(ev);
              const m = decodeServer(b);
              const r = t.onServer(m);
              const out = r === undefined ? [m] : r === null ? [] : Array.isArray(r) ? r : [r];
              for (const x of out) h({ data: encodeServer(x).buffer } as MessageEvent);
            };
      }
      get onmessage() {
        return super.onmessage;
      }
      send(data: never) {
        if (!((data as unknown) instanceof Uint8Array) || isFragment(data)) return super.send(data);
        const m = decodeClient(data);
        const r = t.onClient ? t.onClient(m) : undefined;
        const out = r === undefined ? [m] : r === null ? [] : Array.isArray(r) ? r : [r];
        for (const x of out) {
          t.sent?.(x);
          super.send(encodeClient(x));
        }
      }
    } as unknown as typeof WebSocket,
  };
  return t;
}

import * as protocolCodec from '../src/protocol';

// ---------------------------------------------------------------------------
// Supabase-like tokens for tests

import crypto from 'node:crypto';

export function hs256(secret: string, claims: Record<string, unknown>): string {
  const h = Buffer.from(JSON.stringify({ alg: 'HS256', typ: 'JWT' })).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const p = Buffer.from(JSON.stringify({ aud: 'authenticated', role: 'authenticated', iat: now, exp: now + 3600, ...claims })).toString('base64url');
  const s = crypto.createHmac('sha256', secret).update(`${h}.${p}`).digest('base64url');
  return `${h}.${p}.${s}`;
}

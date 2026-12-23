// Yjs provider: end-to-end encrypted sync with @office/server.

import * as Y from 'yjs';
import { Awareness, applyAwarenessUpdate, encodeAwarenessUpdate, removeAwarenessStates } from 'y-protocols/awareness';
import {
  aadFor,
  decrypt,
  deriveReadToken,
  encrypt,
  fromUtf8,
  importDocKey,
  sha256,
  signAsync,
  snapshotMessage,
  updateMessage,
  utf8,
  verifyAsync,
  verifyKeyFromSignKey,
  versionMessage,
  FRAME_OVERHEAD,
  type DocKeyInput,
} from '@office/crypto';
import { PROTOCOL_VERSION, decodeServer, encodeClient, type ClientMsg, type LogEntry, type ServerMsg } from './protocol.js';
import type { LocalStore } from './store.js';
import { docFromState, revertToVersionUpdate } from './restore.js';

export type SyncStatus = 'connecting' | 'online' | 'offline' | 'synced';

export interface OfficeUser {
  id: string;
  name: string;
  color: string;
}

export interface DocKeys {
  docKey: CryptoKey | string;
  /** Present = this client may write. */
  signKey?: string;
  verifyKey: string;
}

export interface VersionInfo {
  id: string;
  label: string;
  createdAt: number;
  author: string;
  authorId: string;
  /** Size of the encrypted state on the server, in bytes. */
  size: number;
}

export interface SyncError {
  code: string;
  message: string;
}

export interface ProviderOptions {
  serverUrl: string;
  docId: string;
  keys: DocKeys;
  user: OfficeUser;
  doc?: Y.Doc;
  /** null = no local persistence. */
  store: LocalStore | null;
  /** Client creates an encrypted snapshot when its acknowledged seq is a multiple of this. */
  compactEvery?: number;
  /** Merge local updates for this long before sending (ms). */
  sendDelay?: number;
  /** Check Ed25519 signatures of incoming entries (default true). */
  verifySignatures?: boolean;
  /** Request timeout for version calls (ms). */
  requestTimeout?: number;
  WebSocket?: typeof WebSocket;
  /** Start connected (default true). */
  connect?: boolean;
}

interface Pending {
  id: number;
  update: Uint8Array;
  inflight: number; // request id, 0 = not in flight
}

const REMOTE = Symbol('office-sync-remote');
const LOCAL_LOAD = Symbol('office-sync-local-load');
const ORIGIN_RESTORE = (versionId: string) => ({ kind: 'restore', versionId });

export function wsUrlFor(serverUrl: string): string {
  const u = new URL(serverUrl);
  if (u.protocol === 'http:') u.protocol = 'ws:';
  else if (u.protocol === 'https:') u.protocol = 'wss:';
  u.pathname = u.pathname.replace(/\/+$/, '') + '/v1/ws';
  u.search = '';
  u.hash = '';
  return u.toString();
}

export class OfficeProvider {
  readonly doc: Y.Doc;
  readonly awareness: Awareness;
  readonly docId: string;
  readonly canWrite: boolean;

  private o: Required<Omit<ProviderOptions, 'doc' | 'store' | 'WebSocket' | 'connect'>> & {
    store: LocalStore | null;
    WebSocket: typeof WebSocket;
  };
  private key!: CryptoKey;
  private readToken!: Uint8Array;
  private ws: WebSocket | null = null;
  private _status: SyncStatus = 'offline';
  private statusCbs = new Set<(s: SyncStatus) => void>();
  private errorCbs = new Set<(e: SyncError) => void>();
  private syncedCbs: Array<() => void> = [];

  private lastSeq = 0;
  private snapSeq = 0;
  private headSeq = 0;
  private synced = false;
  private maxMessage = 8 * 1024 * 1024;
  private pending: Pending[] = [];
  private nextPendingId = 1;
  private nextReq = 1;
  private requests = new Map<
    number,
    { kind: 'update' | 'snapshot' | 'version'; resolve: (m: ServerMsg) => void; reject: (e: Error) => void; timer?: ReturnType<typeof setTimeout>; uptoSeq?: number }
  >();
  private incoming: { ws: WebSocket; data: Uint8Array }[] = [];
  private draining = false;
  private sendTimer: ReturnType<typeof setTimeout> | null = null;
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  private attempt = 0;
  private wantConnected = false;
  private destroyed = false;
  private compacting = false;
  private compactedForSize = false;

  // local persistence
  private persistBuf: Uint8Array[] = [];
  private persistDirty = false;
  private persistTimer: ReturnType<typeof setTimeout> | null = null;
  private persistChain: Promise<void> = Promise.resolve();
  private storedCount = 0;

  /** Counters for tests and the load report. */
  readonly stats = { sent: 0, sentBytes: 0, received: 0, rejected: 0, snapshots: 0, rateLimited: 0 };

  private ready: Promise<void>;
  private onOnline = () => {
    if (this.wantConnected && !this.ws) this.connectNow();
  };

  constructor(opts: ProviderOptions) {
    this.docId = opts.docId;
    this.doc = opts.doc ?? new Y.Doc();
    this.awareness = new Awareness(this.doc);
    const WS = opts.WebSocket ?? globalThis.WebSocket;
    if (!WS) throw new Error('no WebSocket implementation');
    this.o = {
      serverUrl: opts.serverUrl,
      docId: opts.docId,
      keys: opts.keys,
      user: opts.user,
      store: opts.store,
      compactEvery: opts.compactEvery ?? 500,
      sendDelay: opts.sendDelay ?? 10,
      verifySignatures: opts.verifySignatures ?? true,
      requestTimeout: opts.requestTimeout ?? 20000,
      WebSocket: WS,
    };
    if (opts.keys.signKey && verifyKeyFromSignKey(opts.keys.signKey) !== opts.keys.verifyKey) {
      throw new Error('sign key does not match verify key');
    }
    this.canWrite = !!opts.keys.signKey;
    this.awareness.setLocalStateField('user', { ...opts.user });

    this.doc.on('update', this.onDocUpdate);
    this.awareness.on('update', this.onAwarenessUpdate);
    if (typeof globalThis.addEventListener === 'function') globalThis.addEventListener('online', this.onOnline);

    this.ready = this.init(opts.connect !== false, opts);
  }

  /** Resolves when keys are imported and the local copy is loaded. */
  whenLoaded(): Promise<void> {
    return this.ready;
  }

  private async init(connect: boolean, opts: ProviderOptions) {
    this.key = await importDocKey(this.o.keys.docKey as DocKeyInput);
    this.readToken = await deriveReadToken(this.o.keys.docKey as DocKeyInput, this.docId);
    const st = this.o.store ? await this.o.store.load(this.docId) : null;
    if (st) {
      this.doc.transact(() => {
        for (const u of st.updates) Y.applyUpdate(this.doc, u, LOCAL_LOAD);
        if (st.pending) Y.applyUpdate(this.doc, st.pending, LOCAL_LOAD);
      }, LOCAL_LOAD);
      this.lastSeq = st.lastSeq;
      this.storedCount = st.updates.length;
      if (st.pending && this.canWrite) this.pending.push({ id: this.nextPendingId++, update: st.pending, inflight: 0 });
    }
    if (opts.doc && this.canWrite && this.doc.store.clients.size > 0) {
      // content that was in the caller's doc before the provider was attached
      this.queueUpdate(Y.encodeStateAsUpdate(this.doc));
    }
    if (connect && !this.destroyed) this.connect();
  }

  // -------------------------------------------------------------------------
  // status

  get status(): SyncStatus {
    return this._status;
  }

  onStatus(cb: (s: SyncStatus) => void): () => void {
    this.statusCbs.add(cb);
    return () => this.statusCbs.delete(cb);
  }

  onError(cb: (e: SyncError) => void): () => void {
    this.errorCbs.add(cb);
    return () => this.errorCbs.delete(cb);
  }

  private setStatus(s: SyncStatus) {
    if (s === this._status) return;
    this._status = s;
    for (const cb of this.statusCbs) cb(s);
  }

  private emitError(code: string, message: string) {
    for (const cb of this.errorCbs) cb({ code, message });
  }

  private refreshStatus() {
    if (!this.ws || this.ws.readyState !== 1) return this.setStatus(this.wantConnected && this.ws ? 'connecting' : 'offline');
    if (!this.synced) return this.setStatus('connecting');
    const busy = this.pending.length > 0 || [...this.requests.values()].some((r) => r.kind === 'update');
    this.setStatus(busy ? 'online' : 'synced');
    if (!busy) {
      const cbs = this.syncedCbs;
      this.syncedCbs = [];
      for (const cb of cbs) cb();
    }
  }

  /** Resolves when connected, initial sync done and nothing is pending. */
  whenSynced(): Promise<void> {
    if (this._status === 'synced') return Promise.resolve();
    return new Promise((r) => this.syncedCbs.push(r));
  }

  /** Server sequence number the local state contains. */
  get seq(): number {
    return this.lastSeq;
  }

  get pendingCount(): number {
    return this.pending.length;
  }

  // -------------------------------------------------------------------------
  // connection

  connect() {
    if (this.destroyed) return;
    this.wantConnected = true;
    if (!this.ws) this.connectNow();
  }

  /** Go offline on purpose (edits keep being stored and queued). */
  disconnect() {
    this.wantConnected = false;
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    this.reconnectTimer = null;
    const ws = this.ws;
    if (ws) {
      this.onClosed(ws);
      ws.close();
    }
    this.setStatus('offline');
  }

  private connectNow() {
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    this.reconnectTimer = null;
    let ws: WebSocket;
    try {
      ws = new this.o.WebSocket(wsUrlFor(this.o.serverUrl));
    } catch (e) {
      this.emitError('connect_failed', (e as Error).message);
      this.scheduleReconnect();
      return;
    }
    ws.binaryType = 'arraybuffer';
    this.ws = ws;
    this.setStatus('connecting');
    ws.onopen = () => {
      if (this.ws !== ws) return;
      this.send({ t: 'hello', proto: PROTOCOL_VERSION, docId: this.docId, readToken: this.readToken, sinceSeq: this.lastSeq });
    };
    ws.onmessage = (ev: MessageEvent) => {
      if (this.ws !== ws) return;
      this.incoming.push({ ws, data: new Uint8Array(ev.data as ArrayBuffer) });
      if (!this.draining) void this.drain();
    };
    ws.onclose = (ev: CloseEvent) => {
      if (this.ws !== ws) return;
      this.onClosed(ws);
      if (ev.code === 4004) {
        this.wantConnected = false;
        this.emitError('not_found', 'document not found on server or wrong key');
        this.setStatus('offline');
        return;
      }
      this.scheduleReconnect();
    };
    ws.onerror = () => {
      /* onclose follows */
    };
  }

  private onClosed(ws: WebSocket) {
    if (this.ws !== ws) return;
    this.ws = null;
    this.synced = false;
    this.incoming = this.incoming.filter((f) => f.ws !== ws);
    for (const p of this.pending) p.inflight = 0;
    for (const [id, r] of this.requests) {
      if (r.timer) clearTimeout(r.timer);
      r.reject(new Error('connection closed'));
      this.requests.delete(id);
    }
    this.compacting = false;
    const others = [...this.awareness.getStates().keys()].filter((id) => id !== this.doc.clientID);
    if (others.length) removeAwarenessStates(this.awareness, others, REMOTE);
    this.setStatus('offline');
  }

  private scheduleReconnect() {
    if (!this.wantConnected || this.destroyed) {
      this.setStatus('offline');
      return;
    }
    const base = Math.min(10000, 250 * 2 ** this.attempt++);
    const delay = base / 2 + Math.random() * (base / 2);
    this.setStatus('offline');
    this.reconnectTimer = setTimeout(() => this.connectNow(), delay);
  }

  private send(m: ClientMsg): boolean {
    const ws = this.ws;
    if (!ws || ws.readyState !== 1) return false;
    const data = encodeClient(m);
    ws.send(data);
    this.stats.sent++;
    this.stats.sentBytes += data.length;
    return true;
  }

  // -------------------------------------------------------------------------
  // incoming

  private async decryptEntries(entries: LogEntry[]): Promise<Uint8Array[]> {
    const vk = this.o.keys.verifyKey;
    const out = await Promise.all(
      entries.map(async (e) => {
        try {
          if (this.o.verifySignatures && !(await verifyAsync(vk, updateMessage(this.docId, e.baseSeq, await sha256(e.ct)), e.sig))) {
            throw new Error('bad signature');
          }
          return await decrypt(this.key, e.ct, aadFor('update', this.docId));
        } catch (err) {
          this.stats.rejected++;
          this.emitError('bad_entry', `entry ${e.seq}: ${(err as Error).message}`);
          return null;
        }
      }),
    );
    return out.filter((u): u is Uint8Array => !!u);
  }

  private applyRemote(updates: Uint8Array[]) {
    if (!updates.length) return;
    const merged = updates.length === 1 ? updates[0] : Y.mergeUpdates(updates);
    Y.applyUpdate(this.doc, merged, REMOTE);
  }

  /**
   * Handles incoming frames strictly in order. Frames that queued up while an
   * earlier one was being decrypted are taken together, and runs of UPDATES
   * frames are decrypted in parallel and applied as one Yjs update.
   */
  private async drain() {
    this.draining = true;
    try {
      while (this.incoming.length) {
        const frames = this.incoming.splice(0);
        const msgs: ServerMsg[] = [];
        for (const f of frames) {
          if (f.ws !== this.ws) continue;
          try {
            msgs.push(decodeServer(f.data));
            this.stats.received++;
          } catch (e) {
            this.emitError('bad_message', (e as Error).message);
          }
        }
        for (let i = 0; i < msgs.length; i++) {
          const ws = this.ws;
          const m = msgs[i];
          if (m.t === 'updates') {
            const entries = [...m.entries];
            while (i + 1 < msgs.length && msgs[i + 1].t === 'updates') entries.push(...(msgs[++i] as { entries: LogEntry[] }).entries);
            await this.onMessage({ t: 'updates', entries });
          } else {
            await this.onMessage(m);
          }
          if (this.ws !== ws) break; // connection changed while we were busy
        }
      }
    } catch (e) {
      this.emitError('internal', (e as Error).message);
    } finally {
      this.draining = false;
    }
  }

  private async onMessage(m: ServerMsg) {
    switch (m.t) {
      case 'welcome': {
        this.maxMessage = m.maxMessage;
        this.snapSeq = m.snapSeq;
        this.headSeq = m.headSeq;
        if (this.lastSeq > m.headSeq) {
          // The server has less than we do (restored from an old backup). It
          // resends everything; we push our full state back so nothing is lost.
          this.lastSeq = 0;
          if (this.canWrite) this.queueUpdate(Y.encodeStateAsUpdate(this.doc));
        }
        return;
      }
      case 'snapshotData': {
        const ok =
          !this.o.verifySignatures ||
          (await verifyAsync(this.o.keys.verifyKey, snapshotMessage(this.docId, m.uptoSeq, await sha256(m.ct)), m.sig));
        try {
          if (!ok) throw new Error('bad snapshot signature');
          const state = await decrypt(this.key, m.ct, aadFor('snapshot', this.docId));
          Y.applyUpdate(this.doc, state, REMOTE);
        } catch (e) {
          this.stats.rejected++;
          this.emitError('bad_snapshot', (e as Error).message);
        }
        this.lastSeq = Math.max(this.lastSeq, m.uptoSeq);
        this.markPersist();
        return;
      }
      case 'updates': {
        const ups = await this.decryptEntries(m.entries);
        this.applyRemote(ups);
        const last = m.entries[m.entries.length - 1];
        if (last) {
          this.lastSeq = Math.max(this.lastSeq, last.seq);
          this.headSeq = Math.max(this.headSeq, last.seq);
        }
        this.markPersist();
        return;
      }
      case 'syncDone': {
        this.headSeq = m.headSeq;
        this.lastSeq = Math.max(this.lastSeq, m.headSeq);
        this.synced = true;
        this.attempt = 0;
        this.markPersist();
        void this.sendAwareness([this.doc.clientID]);
        this.flushPending();
        this.refreshStatus();
        return;
      }
      case 'ack': {
        const r = this.requests.get(m.req);
        if (!r) return;
        this.requests.delete(m.req);
        if (r.timer) clearTimeout(r.timer);
        if (r.kind === 'update') {
          this.pending = this.pending.filter((p) => p.inflight !== m.req);
          this.compactedForSize = false;
          this.lastSeq = Math.max(this.lastSeq, m.seq);
          this.headSeq = Math.max(this.headSeq, m.seq);
          this.markPersist();
          if (this.canWrite && this.o.compactEvery > 0 && m.seq % this.o.compactEvery === 0) void this.compact();
        } else if (r.kind === 'snapshot') {
          this.snapSeq = Math.max(this.snapSeq, m.seq);
        }
        r.resolve(m);
        this.refreshStatus();
        return;
      }
      case 'awareness': {
        try {
          const u = await decrypt(this.key, m.ct, aadFor('awareness', this.docId));
          applyAwarenessUpdate(this.awareness, u, REMOTE);
        } catch {
          this.stats.rejected++;
        }
        return;
      }
      case 'peerJoined':
        void this.sendAwareness([this.doc.clientID]);
        return;
      case 'versionCreated':
      case 'versionList':
      case 'versionData': {
        const r = this.requests.get(m.req);
        if (!r) return;
        this.requests.delete(m.req);
        if (r.timer) clearTimeout(r.timer);
        r.resolve(m);
        return;
      }
      case 'error': {
        const r = m.req ? this.requests.get(m.req) : undefined;
        if (!r) {
          this.emitError(m.code, m.message);
          return;
        }
        this.requests.delete(m.req);
        if (r.timer) clearTimeout(r.timer);
        if (r.kind === 'update') this.onUpdateError(m.req, m.code, m.message);
        r.reject(Object.assign(new Error(`${m.code}: ${m.message}`), { code: m.code }));
        this.refreshStatus();
        return;
      }
    }
  }

  private onUpdateError(req: number, code: string, message: string) {
    const mine = this.pending.filter((p) => p.inflight === req);
    if (code === 'duplicate') {
      this.pending = this.pending.filter((p) => p.inflight !== req);
      this.markPersist();
      return;
    }
    if (code === 'rate_limited') this.stats.rateLimited++;
    if (code === 'rate_limited' || code === 'internal' || code === 'not_ready') {
      for (const p of mine) p.inflight = 0;
      setTimeout(() => this.flushPending(), code === 'rate_limited' ? 500 + Math.random() * 1000 : 2000);
      return;
    }
    if (code === 'doc_too_large' && !this.compactedForSize && this.canWrite) {
      // The server log is full. A snapshot replaces the log and is usually far
      // smaller; try that once, then resend.
      this.compactedForSize = true;
      for (const p of mine) p.inflight = 0;
      void this.compact().then((ok) => {
        if (ok) this.flushPending();
        else {
          this.pending = this.pending.filter((p) => !mine.includes(p));
          this.markPersist();
          this.emitError(code, message);
        }
      });
      return;
    }
    // Permanent: bad_signature, too_large, doc_too_large, bad_message.
    this.pending = this.pending.filter((p) => p.inflight !== req);
    this.markPersist();
    this.emitError(code, message);
  }

  // -------------------------------------------------------------------------
  // outgoing document updates

  private onDocUpdate = (update: Uint8Array, origin: unknown) => {
    if (origin === LOCAL_LOAD) return;
    if (origin === REMOTE) {
      this.persistBuf.push(update);
      this.markPersist();
      return;
    }
    if (!this.canWrite) return; // view link: local edits are neither sent nor stored
    this.persistBuf.push(update);
    this.queueUpdate(update);
  };

  private queueUpdate(update: Uint8Array) {
    this.pending.push({ id: this.nextPendingId++, update, inflight: 0 });
    this.markPersist();
    if (this._status === 'synced') this.setStatus('online');
    if (!this.sendTimer) {
      this.sendTimer = setTimeout(() => {
        this.sendTimer = null;
        this.flushPending();
      }, this.o.sendDelay);
    }
  }

  private flushPending() {
    if (!this.synced || !this.ws || this.ws.readyState !== 1 || !this.canWrite) return;
    const free = this.pending.filter((p) => !p.inflight);
    if (!free.length) return;
    const limit = this.maxMessage - FRAME_OVERHEAD - 256;
    // group by size so every frame stays under the server limit
    const groups: Pending[][] = [];
    let cur: Pending[] = [];
    let size = 0;
    for (const p of free) {
      if (p.update.length > limit) {
        this.pending = this.pending.filter((x) => x !== p);
        this.emitError('too_large', `one change is ${p.update.length} bytes, the server limit is ${limit}`);
        continue;
      }
      if (cur.length && size + p.update.length > limit) {
        groups.push(cur);
        cur = [];
        size = 0;
      }
      cur.push(p);
      size += p.update.length;
    }
    if (cur.length) groups.push(cur);
    for (const g of groups) {
      const merged = g.length === 1 ? g[0].update : Y.mergeUpdates(g.map((p) => p.update));
      if (merged.length <= limit) this.sendGroup(g, merged);
      else for (const p of g) this.sendGroup([p], p.update);
    }
  }

  private sendGroup(group: Pending[], update: Uint8Array) {
    const req = this.nextReq++;
    for (const p of group) p.inflight = req;
    this.requests.set(req, { kind: 'update', resolve: () => {}, reject: () => {} });
    void this.sendUpdate(req, update);
  }

  private async sendUpdate(req: number, update: Uint8Array) {
    const baseSeq = this.lastSeq;
    const ct = await encrypt(this.key, update, aadFor('update', this.docId));
    const sig = await signAsync(this.o.keys.signKey!, updateMessage(this.docId, baseSeq, await sha256(ct)));
    if (!this.requests.has(req)) return; // connection dropped meanwhile
    if (!this.send({ t: 'update', req, baseSeq, ct, sig })) {
      this.requests.delete(req);
      for (const p of this.pending) if (p.inflight === req) p.inflight = 0;
    }
  }

  // -------------------------------------------------------------------------
  // awareness

  private onAwarenessUpdate = (
    { added, updated, removed }: { added: number[]; updated: number[]; removed: number[] },
    origin: unknown,
  ) => {
    if (origin === REMOTE) return;
    void this.sendAwareness([...added, ...updated, ...removed]);
  };

  private async sendAwareness(clients: number[]) {
    if (!this.synced || !this.ws || !clients.length) return;
    const u = encodeAwarenessUpdate(this.awareness, clients);
    const ct = await encrypt(this.key, u, aadFor('awareness', this.docId));
    this.send({ t: 'awareness', ct });
  }

  // -------------------------------------------------------------------------
  // snapshots (compaction)

  /** Uploads an encrypted snapshot that replaces the server log up to the current seq. */
  async compact(): Promise<boolean> {
    if (!this.canWrite || this.compacting || !this.synced) return false;
    const uptoSeq = this.lastSeq;
    if (uptoSeq <= this.snapSeq) return false;
    this.compacting = true;
    try {
      const state = Y.encodeStateAsUpdate(this.doc);
      const ct = await encrypt(this.key, state, aadFor('snapshot', this.docId));
      if (ct.length > this.maxMessage - 256) {
        this.emitError('too_large', 'snapshot larger than the server message limit');
        return false;
      }
      const sig = await signAsync(this.o.keys.signKey!, snapshotMessage(this.docId, uptoSeq, await sha256(ct)));
      await this.request('snapshot', (req) => ({ t: 'snapshot', req, uptoSeq, ct, sig }));
      this.stats.snapshots++;
      return true;
    } catch (e) {
      if ((e as { code?: string }).code !== 'conflict') this.emitError('snapshot_failed', (e as Error).message);
      return false;
    } finally {
      this.compacting = false;
    }
  }

  private request(kind: 'snapshot' | 'version', make: (req: number) => ClientMsg): Promise<ServerMsg> {
    return new Promise((resolve, reject) => {
      if (!this.synced) return reject(Object.assign(new Error('offline'), { code: 'offline' }));
      const req = this.nextReq++;
      const timer = setTimeout(() => {
        this.requests.delete(req);
        reject(Object.assign(new Error('timeout'), { code: 'timeout' }));
      }, this.o.requestTimeout);
      this.requests.set(req, { kind, resolve, reject, timer });
      if (!this.send(make(req))) {
        clearTimeout(timer);
        this.requests.delete(req);
        reject(Object.assign(new Error('offline'), { code: 'offline' }));
      }
    });
  }

  // -------------------------------------------------------------------------
  // versions

  readonly versions = {
    list: async (): Promise<VersionInfo[]> => {
      const m = await this.request('version', (req) => ({ t: 'versionList', req }));
      if (m.t !== 'versionList') throw new Error('unexpected reply');
      const out: VersionInfo[] = [];
      for (const v of m.versions) {
        try {
          const meta = JSON.parse(fromUtf8(await decrypt(this.key, v.meta, aadFor('version-meta', this.docId))));
          out.push({
            id: v.id,
            label: String(meta.label ?? ''),
            createdAt: Number(meta.createdAt ?? v.createdAt),
            author: String(meta.author ?? ''),
            authorId: String(meta.authorId ?? ''),
            size: v.size,
          });
        } catch {
          this.stats.rejected++;
        }
      }
      return out.sort((a, b) => b.createdAt - a.createdAt);
    },

    create: async (label = ''): Promise<VersionInfo> => {
      if (!this.canWrite) throw new Error('read-only: no sign key');
      const createdAt = Date.now();
      const metaObj = { label, createdAt, author: this.o.user.name, authorId: this.o.user.id };
      const meta = await encrypt(this.key, utf8(JSON.stringify(metaObj)), aadFor('version-meta', this.docId));
      const state = await encrypt(this.key, Y.encodeStateAsUpdate(this.doc), aadFor('version-state', this.docId));
      const sig = await signAsync(this.o.keys.signKey!, versionMessage(this.docId, await sha256(meta), await sha256(state)));
      const m = await this.request('version', (req) => ({ t: 'versionCreate', req, meta, state, sig }));
      if (m.t !== 'versionCreated') throw new Error('unexpected reply');
      return { id: m.id, label, createdAt, author: metaObj.author, authorId: metaObj.authorId, size: state.length };
    },

    /** The Yjs state of a version (plaintext, verified). */
    loadState: async (id: string): Promise<Uint8Array> => {
      const m = await this.request('version', (req) => ({ t: 'versionGet', req, id }));
      if (m.t !== 'versionData') throw new Error('unexpected reply');
      if (
        this.o.verifySignatures &&
        !(await verifyAsync(this.o.keys.verifyKey, versionMessage(this.docId, await sha256(m.meta), await sha256(m.state)), m.sig))
      ) {
        throw new Error('bad version signature');
      }
      return decrypt(this.key, m.state, aadFor('version-state', this.docId));
    },

    /** A standalone Y.Doc with the content of the version (read-only preview). */
    load: async (id: string): Promise<Y.Doc> => docFromState(await this.versions.loadState(id)),

    /** Makes the document look like the version again, as a new change. History stays. */
    restore: async (id: string): Promise<void> => {
      if (!this.canWrite) throw new Error('read-only: no sign key');
      const state = await this.versions.loadState(id);
      const revert = revertToVersionUpdate(this.doc, state);
      Y.applyUpdate(this.doc, revert, ORIGIN_RESTORE(id));
    },
  };

  // -------------------------------------------------------------------------
  // local persistence

  private markPersist() {
    if (!this.o.store) return;
    this.persistDirty = true;
    if (!this.persistTimer) this.persistTimer = setTimeout(() => void this.persistNow(), 100);
  }

  /** Writes buffered changes to the local store. */
  persistNow(): Promise<void> {
    if (this.persistTimer) clearTimeout(this.persistTimer);
    this.persistTimer = null;
    const store = this.o.store;
    if (!store || !this.persistDirty) return this.persistChain;
    this.persistDirty = false;
    const updates = this.persistBuf.length > 1 ? [Y.mergeUpdates(this.persistBuf)] : this.persistBuf;
    this.persistBuf = [];
    const lastSeq = this.lastSeq;
    const pendingList = this.pending.map((p) => p.update);
    const pending = pendingList.length ? (pendingList.length === 1 ? pendingList[0] : Y.mergeUpdates(pendingList)) : null;
    const compactLocal = this.storedCount + updates.length > 200;
    const state = compactLocal ? Y.encodeStateAsUpdate(this.doc) : null;
    this.persistChain = this.persistChain
      .then(async () => {
        if (state) {
          await store.replace(this.docId, { state, lastSeq, pending });
          this.storedCount = 1;
        } else {
          this.storedCount = await store.append(this.docId, { updates, lastSeq, pending });
        }
      })
      .catch((e) => this.emitError('store_failed', (e as Error).message));
    return this.persistChain;
  }

  // -------------------------------------------------------------------------
  // teardown

  /** Leaves presence, writes the local store and closes the connection. */
  async close(): Promise<void> {
    if (this.destroyed) return;
    this.destroyed = true;
    if (typeof globalThis.removeEventListener === 'function') globalThis.removeEventListener('online', this.onOnline);
    if (this.sendTimer) clearTimeout(this.sendTimer);
    try {
      await this.ready;
    } catch {
      /* ignore */
    }
    this.awareness.off('update', this.onAwarenessUpdate);
    if (this.synced && this.ws) {
      try {
        this.awareness.setLocalState(null);
        await this.sendAwareness([this.doc.clientID]);
      } catch {
        /* ignore */
      }
    }
    this.doc.off('update', this.onDocUpdate);
    this.markPersist();
    await this.persistNow();
    this.disconnect();
    this.awareness.destroy();
  }

  destroy(): void {
    void this.close();
  }
}

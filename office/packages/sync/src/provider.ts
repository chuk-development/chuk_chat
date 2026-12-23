// Yjs provider: end-to-end encrypted sync with @office/server.
//
// Protocol 2 adds history integrity: every log entry is signed together with
// the chain hash of the entry its writer had seen last, and every client
// recomputes the hash chain over everything the server sends. A server that
// drops, reorders, replays, forks or rewrites history breaks the chain (see
// README "Threat model").

import * as Y from 'yjs';
import { Awareness, applyAwarenessUpdate, encodeAwarenessUpdate, removeAwarenessStates } from 'y-protocols/awareness';
import {
  ENTRY_KIND,
  ZERO32,
  aadFor,
  chainEpochStart,
  chainFingerprint,
  chainGenesis,
  chainLink,
  checkpointMessage,
  decodeBlobRef,
  decodeVersionRecord,
  decrypt,
  deriveReadToken,
  encrypt,
  entryMessage,
  equalBytes,
  exportDocKey,
  fromB64u,
  fromUtf8,
  generateDocKey,
  generateSigningKeys,
  importDocKey,
  metaMessage,
  openKeyHistory,
  readTokenHash,
  rotateMessage,
  sealKeyHistory,
  sha256,
  signAsync,
  snapshotMessageV2,
  toB64u,
  utf8,
  verifyAsync,
  verifyKeyFromSignKey,
  versionRecord,
  FRAME_OVERHEAD,
  type DocKeyInput,
  type KeyEpoch,
} from '@office/crypto';
import {
  PROTOCOL_VERSION,
  Reassembler,
  decodeServer,
  encodeClient,
  fragment,
  isFragment,
  type ClientMsg,
  type EpochInfo,
  type LogEntry,
  type ServerMsg,
} from './protocol.js';
import type { LocalStore } from './store.js';
import { docFromState, revertToVersionUpdate } from './restore.js';
import { stateDigest } from './digest.js';
import { BlobClient, collectBlobRefs } from './blobs.js';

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
  /** Log position of the version (protocol 2). */
  seq?: number;
  /** Key epoch the version was made in. */
  epoch?: number;
}

export interface SyncError {
  code: string;
  message: string;
}

/** Encrypted document metadata (one signed record per document). */
export interface DocMeta {
  title: string;
  /** 'docs' | 'sheets' | 'slides' or anything the app uses. */
  type: string;
  createdAt: number;
  updatedAt: number;
  /** Display name of the owner. */
  ownerName: string;
  [extra: string]: unknown;
}

export type IntegrityKind =
  | 'gap' // an entry is missing in the stream
  | 'reorder' // entries out of order or repeated positions
  | 'chain_break' // an entry's signed base hash is not our chain (fork, drop or rewrite)
  | 'fork' // the server's chain at a position we know differs, or a signed peer checkpoint differs
  | 'fork_reported' // an unsigned peer checkpoint differs (a view-link holder can send those)
  | 'replay' // the same entry appears twice
  | 'head_mismatch' // the server's claimed head is not what it sent
  | 'snapshot_chain' // a snapshot names a chain position that is not ours
  | 'snapshot_digest' // a snapshot's content does not match its signed digest
  | 'squash' // a snapshot's digest does not match the history we saw (history rewriting by a member)
  | 'version_chain' // the version list is incomplete, reordered or changed
  | 'epoch' // a key epoch record does not verify or does not link
  | 'rollback' // the server has less history than we do (restored backup or rollback attack)
  | 'forged_entry' // an entry without a valid signature (dropped, not applied)
  | 'unlinked' // a snapshot could not be linked to our chain (headers pruned on the server)
  | 'meta_rollback'; // an older metadata record than the one we have

export interface IntegrityEvent {
  kind: IntegrityKind;
  severity: 'violation' | 'warning';
  seq?: number;
  message: string;
  at: number;
}

export interface IntegrityState {
  /** No violation seen. */
  ok: boolean;
  /** Sync stopped because of a violation (integrity: 'halt'). */
  halted: boolean;
  epoch: number;
  seq: number;
  /** Chain hash at seq, base64url ('' before the first sync). */
  head: string;
  /** Short form of the head for people to compare, e.g. on two screens. */
  fingerprint: string;
  events: IntegrityEvent[];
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
  /** What to do on a history violation: 'halt' (default) stops syncing, 'warn' only reports. */
  integrity?: 'halt' | 'warn';
  /** Put a signed chain checkpoint into awareness so peers can spot a fork (default true). */
  checkpoints?: boolean;
  /** Memory for checking snapshots against the history we saw (bytes, default 32 MiB). */
  verifyBudget?: number;
}

interface Pending {
  id: number;
  update: Uint8Array;
  inflight: number; // request id, 0 = not in flight
}

interface Chain {
  seq: number;
  hash: Uint8Array;
}

interface EpochRec {
  epoch: number;
  startSeq: number;
  verifyKey: string;
  prevHead: Uint8Array;
  hash: Uint8Array;
}

interface OwnEntry {
  kind: number;
  baseSeq: number;
  baseHash: Uint8Array;
  bodyHash: Uint8Array;
  sig: Uint8Array;
  update?: Uint8Array;
}

type Req = {
  kind: 'update' | 'snapshot' | 'version' | 'meta' | 'rotate';
  resolve: (m: ServerMsg) => void;
  reject: (e: Error) => void;
  timer?: ReturnType<typeof setTimeout>;
  entry?: OwnEntry;
  snapshot?: { uptoSeq: number; state: Uint8Array };
};

const REMOTE = Symbol('office-sync-remote');
const LOCAL_LOAD = Symbol('office-sync-local-load');
const ORIGIN_RESTORE = (versionId: string) => ({ kind: 'restore', versionId });
const RECENT_MAX = 20000;
const SEEN_MAX = 200000;
const CHECKPOINT_FIELD = '__chain';

export function wsUrlFor(serverUrl: string): string {
  const u = new URL(serverUrl);
  if (u.protocol === 'http:') u.protocol = 'ws:';
  else if (u.protocol === 'https:') u.protocol = 'wss:';
  u.pathname = u.pathname.replace(/\/+$/, '') + '/v1/ws';
  u.search = '';
  u.hash = '';
  return u.toString();
}

const metaAad = (docId: string, epoch: number) => `${aadFor('doc-meta', docId)}|${epoch}`;
const errWith = (code: string, message = code) => Object.assign(new Error(message), { code });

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
  private integrityCbs = new Set<(e: IntegrityEvent) => void>();
  private metaCbs = new Set<(m: DocMeta) => void>();
  private syncedCbs: Array<() => void> = [];

  // chain state
  private chain: Chain | null = null;
  private chainEpoch = 0;
  private lastSeq = 0;
  private epoch = 0;
  private epochs = new Map<number, EpochRec>();
  private epochStarts = new Map<number, EpochRec>();
  private epochBuffer: EpochInfo[] = [];
  private keyHistory: KeyEpoch[] = [];
  private oldKeys = new Map<number, Promise<CryptoKey>>();
  private recent = new Map<number, { hash: Uint8Array; vh: Uint8Array }>();
  private seen = new Map<string, number>();
  private versionHead: Uint8Array = ZERO32;
  private peerCheckpoints = new Map<number, { e: number; s: number; h: string; g?: string }>();
  private checkpointTimer: ReturnType<typeof setTimeout> | null = null;
  private halted = false;
  private events: IntegrityEvent[] = [];
  private forceFull = false;
  /** Base for checking snapshots: a verified state at `seq` plus the plaintext entries after it. */
  private vbase: { seq: number; state: Uint8Array; entries: { seq: number; update: Uint8Array | null }[]; bytes: number } | null = null;
  private localDirty = false;

  private snapSeq = 0;
  private headSeq = 0;
  private synced = false;
  private maxMessage = 8 * 1024 * 1024;
  private maxEntry = 8 * 1024 * 1024;
  private maxSnapshot = 64 * 1024 * 1024;
  private fragSize = 1024 * 1024;
  private fragId = 1;
  private frags = new Reassembler(512 * 1024 * 1024);
  private pending: Pending[] = [];
  private nextPendingId = 1;
  private nextReq = 1;
  private requests = new Map<number, Req>();
  private incoming: { ws: WebSocket; data: Uint8Array }[] = [];
  private draining = false;
  private sendTimer: ReturnType<typeof setTimeout> | null = null;
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  private attempt = 0;
  private wantConnected = false;
  private destroyed = false;
  private compacting = false;
  private wantCompact = false;
  private compactedForSize = false;
  private rotated = false;

  // metadata record
  private metaRev = 0;
  private metaValue: DocMeta | null = null;

  // local persistence
  private persistBuf: Uint8Array[] = [];
  private persistDirty = false;
  private persistTimer: ReturnType<typeof setTimeout> | null = null;
  private persistChain: Promise<void> = Promise.resolve();
  private storedCount = 0;

  private _blobs: BlobClient | null = null;

  /** Counters for tests and the load report. */
  readonly stats = {
    sent: 0,
    sentBytes: 0,
    received: 0,
    rejected: 0,
    snapshots: 0,
    rateLimited: 0,
    unanchored: 0,
    snapshotsVerified: 0,
    snapshotsUnverified: 0,
    checkpointsVerified: 0,
  };

  private ready: Promise<void>;
  private onOnline = () => {
    if (this.wantConnected && !this.ws) this.connectNow();
  };
  /** Browser says the network is gone: drop the socket now (it would only time out after 30 s). */
  private onOffline = () => {
    const ws = this.ws;
    if (!ws || this.destroyed) return;
    this.onClosed(ws);
    ws.close();
    this.scheduleReconnect();
  };
  /** Page goes away (tab closed, navigation, bfcache): remove our presence at once. */
  private onPageHide = () => {
    if (this.destroyed || !this.awareness.getLocalState()) return;
    this.hiddenState = this.awareness.getLocalState();
    this.awareness.setLocalState(null);
  };
  private onPageShow = () => {
    if (this.destroyed || !this.hiddenState || this.awareness.getLocalState()) return;
    this.awareness.setLocalState(this.hiddenState);
    this.hiddenState = null;
  };
  private hiddenState: Record<string, unknown> | null = null;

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
      requestTimeout: opts.requestTimeout ?? 30000,
      WebSocket: WS,
      integrity: opts.integrity ?? 'halt',
      checkpoints: opts.checkpoints ?? true,
      verifyBudget: opts.verifyBudget ?? 32 * 1024 * 1024,
    };
    if (opts.keys.signKey && verifyKeyFromSignKey(opts.keys.signKey) !== opts.keys.verifyKey) {
      throw new Error('sign key does not match verify key');
    }
    this.canWrite = !!opts.keys.signKey;
    this.awareness.setLocalStateField('user', { ...opts.user });

    this.doc.on('update', this.onDocUpdate);
    this.awareness.on('update', this.onAwarenessUpdate);
    if (typeof globalThis.addEventListener === 'function') {
      globalThis.addEventListener('online', this.onOnline);
      globalThis.addEventListener('offline', this.onOffline);
      globalThis.addEventListener('pagehide', this.onPageHide);
      globalThis.addEventListener('pageshow', this.onPageShow);
    }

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
      if (st.chain) {
        try {
          const c = JSON.parse(fromUtf8(st.chain));
          if (c.v === 1 && c.seq === st.lastSeq) {
            this.chain = { seq: c.seq, hash: fromB64u(c.hash) };
            this.chainEpoch = c.epoch ?? 0;
            this.versionHead = c.vh ? fromB64u(c.vh) : ZERO32;
            this.metaRev = c.metaRev ?? 0;
            this.remember(c.seq, this.chain.hash);
          }
        } catch {
          /* ignore a broken record: the server anchors us again */
        }
      }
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

  /** History integrity events (violations and warnings). */
  onIntegrity(cb: (e: IntegrityEvent) => void): () => void {
    this.integrityCbs.add(cb);
    return () => this.integrityCbs.delete(cb);
  }

  integrity(): IntegrityState {
    return {
      ok: !this.events.some((e) => e.severity === 'violation'),
      halted: this.halted,
      epoch: this.epoch,
      seq: this.chain?.seq ?? this.lastSeq,
      head: this.chain ? toB64u(this.chain.hash) : '',
      fingerprint: this.chain ? chainFingerprint(this.chain.hash) : '',
      events: [...this.events],
    };
  }

  private setStatus(s: SyncStatus) {
    if (s === this._status) return;
    this._status = s;
    for (const cb of this.statusCbs) cb(s);
  }

  private emitError(code: string, message: string) {
    for (const cb of this.errorCbs) cb({ code, message });
  }

  /** Records an integrity event. Returns true when sync must stop now. */
  private problem(kind: IntegrityKind, message: string, seq?: number, severity: 'violation' | 'warning' = 'violation'): boolean {
    const e: IntegrityEvent = { kind, severity, seq, message, at: Date.now() };
    this.events.push(e);
    if (this.events.length > 200) this.events.splice(0, this.events.length - 200);
    for (const cb of this.integrityCbs) cb(e);
    if (severity === 'violation') {
      this.emitError('integrity', `${kind}: ${message}`);
      if (this.o.integrity === 'halt') {
        this.halt();
        return true;
      }
    }
    return false;
  }

  private halt() {
    if (this.halted) return;
    this.halted = true;
    this.wantConnected = false;
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    const ws = this.ws;
    if (ws) {
      this.onClosed(ws);
      ws.close();
    }
    this.markPersist();
    this.setStatus('offline');
  }

  private refreshStatus() {
    if (!this.ws || this.ws.readyState !== 1) return this.setStatus(this.wantConnected && this.ws ? 'connecting' : 'offline');
    if (!this.synced) return this.setStatus('connecting');
    const busy = this.pending.length > 0 || [...this.requests.values()].some((r) => r.kind === 'update');
    this.setStatus(busy ? 'online' : 'synced');
    if (!busy) {
      if (this.wantCompact && !this.compacting) {
        this.wantCompact = false;
        void this.compact();
      }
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
    return this.chain?.seq ?? this.lastSeq;
  }

  get pendingCount(): number {
    return this.pending.length;
  }

  /** Key epoch (0 until the first key rotation). */
  get keyEpoch(): number {
    return this.epoch;
  }

  // -------------------------------------------------------------------------
  // connection

  connect() {
    if (this.destroyed || this.halted || this.rotated) return;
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
    if (this.halted || this.rotated) return;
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
      const full = this.forceFull;
      this.forceFull = false;
      if (full) {
        this.chain = null;
        this.lastSeq = 0;
      }
      this.send({
        t: 'hello',
        proto: PROTOCOL_VERSION,
        docId: this.docId,
        readToken: this.readToken,
        sinceSeq: this.chain?.seq ?? this.lastSeq,
        sinceHash: this.chain?.hash ?? new Uint8Array(0),
      });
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
      if (ev.code === 4010 || ev.code === 4011) {
        this.wantConnected = false;
        this.rotated = ev.code === 4010;
        this.emitError(ev.code === 4010 ? 'rotated' : 'deleted', ev.code === 4010 ? 'the document keys were changed' : 'the document was deleted');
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
    this.frags.reset();
    this.incoming = this.incoming.filter((f) => f.ws !== ws);
    for (const p of this.pending) p.inflight = 0;
    for (const [id, r] of this.requests) {
      if (r.timer) clearTimeout(r.timer);
      r.reject(errWith('offline', 'connection closed'));
      this.requests.delete(id);
    }
    this.compacting = false;
    this.epochBuffer = [];
    const others = [...this.awareness.getStates().keys()].filter((id) => id !== this.doc.clientID);
    if (others.length) removeAwarenessStates(this.awareness, others, REMOTE);
    this.setStatus('offline');
  }

  private scheduleReconnect() {
    if (!this.wantConnected || this.destroyed || this.halted) {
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
    for (const part of fragment(data, this.fragId++, this.fragSize)) {
      ws.send(part);
      this.stats.sent++;
      this.stats.sentBytes += part.length;
    }
    return true;
  }

  // -------------------------------------------------------------------------
  // chain helpers

  private remember(seq: number, hash: Uint8Array) {
    this.recent.set(seq, { hash, vh: this.versionHead });
    if (this.recent.size > RECENT_MAX) {
      const first = this.recent.keys().next().value as number;
      this.recent.delete(first);
    }
  }

  private hashAt(seq: number): Uint8Array | undefined {
    if (this.chain && seq === this.chain.seq) return this.chain.hash;
    return this.recent.get(seq)?.hash;
  }

  private markSeen(bodyHash: Uint8Array): boolean {
    const k = toB64u(bodyHash);
    if (this.seen.has(k)) return false;
    this.seen.set(k, 1);
    if (this.seen.size > SEEN_MAX) this.seen.delete(this.seen.keys().next().value as string);
    return true;
  }

  private verifyKeyFor(epoch: number): string | undefined {
    if (epoch === this.epoch) return this.o.keys.verifyKey;
    return this.epochs.get(epoch)?.verifyKey ?? this.keyHistory.find((k) => k.epoch === epoch)?.verifyKey;
  }

  private docKeyFor(epoch: number): Promise<CryptoKey> {
    if (epoch === this.epoch) return Promise.resolve(this.key);
    let p = this.oldKeys.get(epoch);
    if (!p) {
      const k = this.keyHistory.find((x) => x.epoch === epoch);
      if (!k) return Promise.reject(new Error(`no key for epoch ${epoch}`));
      p = importDocKey(k.docKey);
      this.oldKeys.set(epoch, p);
    }
    return p;
  }

  private epochStartSeq(epoch: number): number {
    if (epoch === 0) return 0;
    return this.epochs.get(epoch)?.startSeq ?? 0;
  }

  /** Moves the chain into the next key epoch when it stands at the epoch's start. False = violation. */
  private transition(): boolean {
    while (this.chain) {
      const rec = this.epochStarts.get(this.chain.seq);
      if (!rec || rec.epoch <= this.chainEpoch) return true;
      if (!equalBytes(this.chain.hash, rec.prevHead)) {
        this.problem('epoch', `epoch ${rec.epoch} does not start from our chain`, this.chain.seq);
        return false;
      }
      this.chain = { seq: this.chain.seq, hash: rec.hash };
      this.chainEpoch = rec.epoch;
      this.remember(this.chain.seq, this.chain.hash);
    }
    return true;
  }

  /**
   * Links one entry header into the chain. Returns 'ok', 'forged' (linked, but
   * the signature is bad: do not apply), 'skip' (not linked, warn mode only)
   * or 'stop' (violation).
   */
  private async link(
    e: { seq: number; kind: number; baseSeq: number; baseHash: Uint8Array; bodyHash: Uint8Array; sig: Uint8Array },
    sigOk?: boolean,
  ): Promise<'ok' | 'forged' | 'skip' | 'stop'> {
    if (!this.transition()) return 'stop';
    if (!this.chain) {
      return this.problem('gap', 'entry without a known chain position', e.seq) ? 'stop' : 'skip';
    }
    if (e.seq !== this.chain.seq + 1) {
      const kind = e.seq <= this.chain.seq ? 'reorder' : 'gap';
      if (this.problem(kind, `expected seq ${this.chain.seq + 1}, got ${e.seq}`, e.seq)) return 'stop';
      if (e.seq <= this.chain.seq) return 'skip'; // warn mode: skip a repeated position
    }
    let result: 'ok' | 'forged' = 'ok';
    if (this.o.verifySignatures) {
      if (sigOk === undefined || this.chainEpoch !== this.epoch) {
        const vk = this.verifyKeyFor(this.chainEpoch);
        sigOk = !!vk && (await verifyAsync(vk, entryMessage(e.kind, this.docId, this.chainEpoch, e.baseSeq, e.baseHash, e.bodyHash), e.sig));
      }
      if (!sigOk) {
        result = 'forged';
        this.stats.rejected++;
        this.emitError('bad_entry', `entry ${e.seq}: bad signature`);
        this.problem('forged_entry', 'entry with a bad signature was dropped', e.seq, 'warning');
      }
    }
    if (result === 'ok') {
      if (e.baseSeq > this.chain.seq || e.baseSeq < this.epochStartSeq(this.chainEpoch)) {
        if (this.problem('chain_break', `base ${e.baseSeq} outside the chain`, e.seq)) return 'stop';
      } else {
        const known = this.hashAt(e.baseSeq);
        if (known) {
          if (!equalBytes(known, e.baseHash)) {
            if (this.problem('chain_break', `entry ${e.seq} was written on a different history at ${e.baseSeq}`, e.seq)) return 'stop';
          }
        } else this.stats.unanchored++;
      }
      if (!this.markSeen(e.bodyHash)) {
        if (this.problem('replay', `entry ${e.seq} repeats an earlier entry`, e.seq)) return 'stop';
      }
    }
    const hash = chainLink(this.chain.hash, e);
    this.chain = { seq: e.seq, hash };
    this.lastSeq = e.seq;
    return result;
  }

  private afterLink(seq: number) {
    this.remember(seq, this.chain!.hash);
    this.headSeq = Math.max(this.headSeq, seq);
  }

  // -------------------------------------------------------------------------
  // incoming

  /**
   * Handles incoming frames strictly in order. Frames that queued up while an
   * earlier one was being processed are taken together, and runs of UPDATES
   * frames are checked and applied as one Yjs update.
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
            let data = f.data;
            if (isFragment(data)) {
              const whole = this.frags.push(data);
              if (!whole) continue;
              data = whole;
            }
            msgs.push(decodeServer(data));
            this.stats.received++;
          } catch (e) {
            this.emitError('bad_message', (e as Error).message);
          }
        }
        for (let i = 0; i < msgs.length; i++) {
          const ws = this.ws;
          if (!ws || this.halted) break;
          const m = msgs[i];
          if (m.t === 'updates') {
            const entries = [...m.entries];
            while (i + 1 < msgs.length && msgs[i + 1].t === 'updates') entries.push(...(msgs[++i] as { entries: LogEntry[] }).entries);
            await this.onUpdates(entries);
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

  private async onUpdates(entries: LogEntry[]) {
    const vk = this.verifyKeyFor(this.epoch)!;
    const pre = await Promise.all(
      entries.map(async (e) => {
        const bodyHash = await sha256(e.body);
        const sigOk = this.o.verifySignatures
          ? await verifyAsync(vk, entryMessage(e.kind, this.docId, this.epoch, e.baseSeq, e.baseHash, bodyHash), e.sig)
          : true;
        return { bodyHash, sigOk };
      }),
    );
    const apply: { seq: number; ct: Uint8Array }[] = [];
    for (let i = 0; i < entries.length; i++) {
      const e = entries[i];
      const r = await this.link({ ...e, bodyHash: pre[i].bodyHash }, pre[i].sigOk);
      if (r === 'stop') break;
      if (r === 'skip') continue;
      this.vbasePush(e.seq, null);
      if (r === 'ok') {
        if (e.kind === ENTRY_KIND.update) apply.push({ seq: e.seq, ct: e.body });
        else if (e.kind === ENTRY_KIND.version) {
          try {
            const rec = decodeVersionRecord(e.body);
            if (!equalBytes(rec.prev, this.versionHead)) {
              if (this.problem('version_chain', `version entry ${e.seq} does not follow the last version`, e.seq)) break;
            }
            this.versionHead = pre[i].bodyHash;
          } catch {
            if (this.problem('version_chain', `bad version record at ${e.seq}`, e.seq)) break;
          }
        }
      }
      this.afterLink(e.seq);
    }
    const ups = await Promise.all(
      apply.map(async (a) => {
        try {
          return { seq: a.seq, u: await decrypt(this.key, a.ct, aadFor('update', this.docId)) };
        } catch (err) {
          this.stats.rejected++;
          this.emitError('bad_entry', `entry ${a.seq}: ${(err as Error).message}`);
          return { seq: a.seq, u: null };
        }
      }),
    );
    for (const x of ups) this.vbasePush(x.seq, x.u);
    const good = ups.filter((x) => x.u).map((x) => x.u!);
    if (good.length) Y.applyUpdate(this.doc, good.length === 1 ? good[0] : Y.mergeUpdates(good), REMOTE);
    this.markPersist();
    this.checkPeerCheckpoints();
    this.scheduleCheckpoint();
  }

  private vbasePush(seq: number, update: Uint8Array | null) {
    const b = this.vbase;
    if (!b) return;
    const last = b.entries.length ? b.entries[b.entries.length - 1].seq : b.seq;
    if (seq <= last) {
      // an entry we already counted (the plaintext arrives after the header); entries are contiguous
      const ent = b.entries[seq - b.seq - 1];
      if (ent && update && !ent.update) {
        ent.update = update;
        b.bytes += update.length;
      }
    } else if (seq === last + 1) {
      b.entries.push({ seq, update });
      if (update) b.bytes += update.length;
    } else {
      this.vbase = null;
      return;
    }
    if (b.bytes > this.o.verifyBudget) this.vbase = null;
  }

  /**
   * The verified state at `seq`, built from the base (in a scratch doc, so
   * deleted content is collected like in a live doc), and its digest.
   */
  private stateFromBase(seq: number): { state: Uint8Array; digest: Uint8Array } | null {
    const b = this.vbase;
    if (!b || b.seq > seq) return null;
    const parts = [b.state];
    let at = b.seq;
    for (const e of b.entries) {
      if (e.seq > seq) break;
      if (e.seq !== at + 1) return null;
      at = e.seq;
      if (e.update) parts.push(e.update);
    }
    if (at !== seq) return null;
    const d = new Y.Doc();
    try {
      d.transact(() => {
        for (const p of parts) Y.applyUpdate(d, p);
      });
      return { state: Y.encodeStateAsUpdate(d), digest: stateDigest(d) };
    } finally {
      d.destroy();
    }
  }

  private rebase(seq: number, state: Uint8Array) {
    const entries = this.vbase ? this.vbase.entries.filter((e) => e.seq > seq) : [];
    const bytes = state.length + entries.reduce((n, e) => n + (e.update?.length ?? 0), 0);
    this.vbase = bytes <= this.o.verifyBudget ? { seq, state, entries, bytes } : null;
  }

  private idleLocal(): boolean {
    return !this.localDirty && this.pending.length === 0 && ![...this.requests.values()].some((r) => r.kind === 'update' || r.kind === 'version');
  }

  private async onEpochs(): Promise<boolean> {
    const recs = this.epochBuffer.sort((a, b) => a.epoch - b.epoch);
    this.epochBuffer = [];
    const cur = recs.find((r) => r.epoch === this.epoch);
    if (!cur) return !this.problem('epoch', 'no record for the current key epoch');
    try {
      for (const r of recs) {
        const msg = rotateMessage({
          docId: this.docId,
          oldEpoch: r.epoch - 1,
          newEpoch: r.epoch,
          startSeq: r.startSeq,
          prevHead: r.prevHead,
          newVerifyKey: r.verifyKey,
          newReadHash: r.readHash,
          keyHistoryHash: await sha256(r.keyHistory),
        });
        if (!(await verifyAsync(toB64u(r.verifyKey), msg, r.sigNew)) || !(await verifyAsync(toB64u(r.prevVerifyKey), msg, r.sigOld))) {
          throw new Error(`epoch ${r.epoch}: bad signature`);
        }
      }
      if (toB64u(cur.verifyKey) !== this.o.keys.verifyKey) throw new Error('current epoch has another verify key');
      if (!equalBytes(cur.readHash, await readTokenHash(this.readToken))) throw new Error('current epoch has another read key');
      this.keyHistory = await openKeyHistory(this.key, this.docId, cur.epoch, cur.keyHistory);
      for (const r of recs) {
        const prev = this.keyHistory.find((k) => k.epoch === r.epoch - 1);
        if (!prev || prev.verifyKey !== toB64u(r.prevVerifyKey)) throw new Error(`epoch ${r.epoch} does not follow epoch ${r.epoch - 1}`);
        if (r.epoch !== this.epoch) {
          const k = this.keyHistory.find((x) => x.epoch === r.epoch);
          if (!k || k.verifyKey !== toB64u(r.verifyKey)) throw new Error(`epoch ${r.epoch} not in the key history`);
        }
        const rec: EpochRec = {
          epoch: r.epoch,
          startSeq: r.startSeq,
          verifyKey: toB64u(r.verifyKey),
          prevHead: r.prevHead,
          hash: chainEpochStart(this.docId, r.epoch, r.verifyKey, r.prevHead, r.startSeq),
        };
        this.epochs.set(r.epoch, rec);
        this.epochStarts.set(r.startSeq, rec);
      }
    } catch (e) {
      return !this.problem('epoch', (e as Error).message);
    }
    return this.transition();
  }

  private async onMessage(m: ServerMsg) {
    if (m.t !== 'epoch' && this.epochBuffer.length) {
      if (!(await this.onEpochs())) return;
    }
    switch (m.t) {
      case 'welcome': {
        this.maxMessage = m.maxMessage;
        this.maxEntry = m.maxEntry;
        this.maxSnapshot = m.maxSnapshot;
        this.fragSize = Math.max(16 * 1024, Math.min(m.fragSize, m.maxMessage - 1024));
        this.snapSeq = m.snapSeq;
        this.headSeq = m.headSeq;
        this.epoch = m.epoch;
        this.epochs.set(m.epoch, {
          epoch: m.epoch,
          startSeq: m.epochSeq,
          verifyKey: this.o.keys.verifyKey,
          prevHead: new Uint8Array(0),
          hash: new Uint8Array(0),
        });
        const mySeq = this.chain?.seq ?? this.lastSeq;
        if (mySeq > m.headSeq) {
          // The server has less than we do: a restored backup or a rollback.
          // It resends everything; we push our full state back so nothing is lost.
          this.problem('rollback', `server head ${m.headSeq} is behind our ${mySeq}`, m.headSeq, 'warning');
          this.chain = null;
          this.chainEpoch = 0;
          this.lastSeq = 0;
          this.recent.clear();
          this.seen.clear();
          this.versionHead = ZERO32;
          if (this.canWrite) this.queueUpdate(Y.encodeStateAsUpdate(this.doc));
        } else if (this.chain) {
          const crossesEpoch = m.epoch > this.chainEpoch && m.epochSeq === this.chain.seq;
          if (m.sinceHash.length && !crossesEpoch && !equalBytes(m.sinceHash, this.chain.hash)) {
            if (this.problem('fork', `the server's history at ${this.chain.seq} is not ours`, this.chain.seq)) return;
          }
        } else if (this.lastSeq > 0) {
          if (m.sinceHash.length === 32) {
            // no stored chain (custom store): trust the server's hash once, later entries are still checked
            this.chain = { seq: this.lastSeq, hash: m.sinceHash };
            this.chainEpoch = m.epoch;
            this.remember(this.lastSeq, m.sinceHash);
            this.stats.unanchored++;
          } else {
            this.forceFull = true;
            this.ws?.close();
            return;
          }
        }
        if (!this.chain && m.snapSeq === 0 && m.epoch === 0) {
          this.chain = { seq: 0, hash: chainGenesis(this.docId, this.o.keys.verifyKey) };
          this.chainEpoch = 0;
          this.remember(0, this.chain.hash);
          this.vbase = { seq: 0, state: Y.encodeStateAsUpdate(new Y.Doc()), entries: [], bytes: 0 };
        }
        return;
      }
      case 'epoch': {
        this.epochBuffer.push(m);
        return;
      }
      case 'chainProof': {
        for (const h of m.headers) {
          const r = await this.link(h);
          if (r === 'stop') return;
          if (r === 'skip') continue;
          if (h.kind === ENTRY_KIND.version && r === 'ok') this.versionHead = h.bodyHash;
          this.afterLink(h.seq);
        }
        this.vbase = null;
        return;
      }
      case 'snapshotData': {
        try {
          const vk = this.verifyKeyFor(m.epoch);
          const ctHash = await sha256(m.ct);
          const ok =
            !this.o.verifySignatures ||
            (!!vk && (await verifyAsync(vk, snapshotMessageV2(this.docId, m.epoch, m.uptoSeq, m.chainHash, m.versionHead, m.digest, ctHash), m.sig)));
          if (!ok) throw new Error('bad snapshot signature');
          if (!this.transition()) return;
          if (this.chain && this.chain.seq === m.uptoSeq) {
            if (!equalBytes(this.chain.hash, m.chainHash)) {
              if (this.problem('snapshot_chain', `snapshot at ${m.uptoSeq} names another history`, m.uptoSeq)) return;
            }
          } else if (this.chain && this.chain.seq < m.uptoSeq) {
            this.problem('unlinked', `snapshot at ${m.uptoSeq} could not be linked to our chain at ${this.chain.seq}`, m.uptoSeq, 'warning');
          } else if (this.chain && this.chain.seq > m.uptoSeq) {
            return; // we have more than the snapshot
          }
          const key = await this.docKeyFor(m.epoch);
          const state = await decrypt(key, m.ct, aadFor('snapshot', this.docId));
          if (this.o.verifySignatures && !equalBytes(stateDigest(state), m.digest)) {
            if (this.problem('snapshot_digest', `snapshot at ${m.uptoSeq} does not match its signed digest`, m.uptoSeq)) return;
          }
          Y.applyUpdate(this.doc, state, REMOTE);
          this.chain = { seq: m.uptoSeq, hash: m.chainHash };
          this.chainEpoch = m.epoch;
          this.lastSeq = m.uptoSeq;
          this.versionHead = m.versionHead;
          this.remember(m.uptoSeq, m.chainHash);
          this.rebase(m.uptoSeq, state);
          this.snapSeq = Math.max(this.snapSeq, m.uptoSeq);
        } catch (e) {
          this.stats.rejected++;
          this.emitError('bad_snapshot', (e as Error).message);
        }
        this.markPersist();
        return;
      }
      case 'snapshotNotice': {
        await this.onSnapshotNotice(m);
        return;
      }
      case 'syncDone': {
        if (!this.transition()) return;
        if (!this.chain || this.chain.seq !== m.headSeq || !equalBytes(this.chain.hash, m.headHash)) {
          if (this.problem('head_mismatch', `server head ${m.headSeq} does not match what it sent (${this.chain?.seq ?? '-'})`, m.headSeq)) return;
        }
        this.headSeq = m.headSeq;
        this.synced = true;
        this.attempt = 0;
        this.markPersist();
        void this.sendAwareness([this.doc.clientID]);
        this.flushPending();
        this.refreshStatus();
        this.scheduleCheckpoint(0);
        return;
      }
      case 'ack': {
        const r = this.requests.get(m.req);
        if (!r) return;
        this.requests.delete(m.req);
        if (r.timer) clearTimeout(r.timer);
        if (r.kind === 'update') {
          if (r.entry) {
            const res = await this.link({ seq: m.seq, ...r.entry }, true);
            if (res === 'stop') return;
            if (res !== 'skip') this.vbasePush(m.seq, r.entry.update ?? null);
            this.afterLink(m.seq);
          }
          this.pending = this.pending.filter((p) => p.inflight !== m.req);
          this.compactedForSize = false;
          this.markPersist();
          if (this.canWrite && this.o.compactEvery > 0 && m.seq % this.o.compactEvery === 0) void this.compact();
          this.scheduleCheckpoint();
        } else if (r.kind === 'snapshot') {
          this.snapSeq = Math.max(this.snapSeq, m.seq);
          if (r.snapshot) this.rebase(r.snapshot.uptoSeq, r.snapshot.state);
        } else if (r.kind === 'meta') {
          this.metaRev = Math.max(this.metaRev, m.seq);
          this.markPersist();
        }
        r.resolve(m);
        this.refreshStatus();
        return;
      }
      case 'awareness': {
        try {
          const u = await decrypt(this.key, m.ct, aadFor('awareness', this.docId));
          applyAwarenessUpdate(this.awareness, u, REMOTE);
          this.collectCheckpoints();
        } catch {
          this.stats.rejected++;
        }
        return;
      }
      case 'peerJoined':
        void this.sendAwareness([this.doc.clientID]);
        return;
      case 'meta': {
        await this.onMeta(m);
        return;
      }
      case 'versionCreated': {
        const r = this.requests.get(m.req);
        if (!r) return;
        this.requests.delete(m.req);
        if (r.timer) clearTimeout(r.timer);
        if (r.entry) {
          const res = await this.link({ seq: m.seq, ...r.entry }, true);
          if (res === 'stop') return r.reject(errWith('integrity'));
          this.versionHead = r.entry.bodyHash;
          this.vbasePush(m.seq, null);
          this.afterLink(m.seq);
          this.markPersist();
        }
        r.resolve(m);
        this.refreshStatus();
        return;
      }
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
          if (m.code === 'rotated') this.rotated = true;
          this.emitError(m.code, m.message);
          return;
        }
        this.requests.delete(m.req);
        if (r.timer) clearTimeout(r.timer);
        if (r.kind === 'update') this.onUpdateError(m.req, m.code, m.message);
        r.reject(errWith(m.code, `${m.code}: ${m.message}`));
        this.refreshStatus();
        return;
      }
    }
  }

  private async onSnapshotNotice(m: Extract<ServerMsg, { t: 'snapshotNotice' }>) {
    if (m.epoch !== this.epoch) return;
    const ok = await verifyAsync(
      this.o.keys.verifyKey,
      snapshotMessageV2(this.docId, m.epoch, m.uptoSeq, m.chainHash, m.versionHead, m.digest, m.ctHash),
      m.sig,
    );
    if (!ok) {
      this.problem('forged_entry', `snapshot notice at ${m.uptoSeq} has a bad signature`, m.uptoSeq, 'warning');
      return;
    }
    const known = this.hashAt(m.uptoSeq);
    if (known && !equalBytes(known, m.chainHash)) {
      this.problem('snapshot_chain', `a snapshot at ${m.uptoSeq} names another history`, m.uptoSeq);
      return;
    }
    const vh = this.chain?.seq === m.uptoSeq ? this.versionHead : this.recent.get(m.uptoSeq)?.vh;
    if (vh && !equalBytes(vh, m.versionHead)) {
      this.problem('squash', `a snapshot at ${m.uptoSeq} names another version history`, m.uptoSeq);
      return;
    }
    // compare the signed digest with the state we saw at uptoSeq
    let mine: Uint8Array | null = null;
    let state: Uint8Array | null = null;
    if (this.chain?.seq === m.uptoSeq && this.idleLocal()) {
      mine = stateDigest(this.doc);
      if (this.vbase === null || this.vbase.seq < m.uptoSeq) state = Y.encodeStateAsUpdate(this.doc);
    } else {
      const r = this.stateFromBase(m.uptoSeq);
      if (r) {
        state = r.state;
        mine = r.digest;
      }
    }
    if (!mine) {
      this.stats.snapshotsUnverified++;
      this.snapSeq = Math.max(this.snapSeq, m.uptoSeq);
      return;
    }
    if (!equalBytes(mine, m.digest)) {
      this.problem('squash', `a member uploaded a snapshot at ${m.uptoSeq} that does not match the history`, m.uptoSeq);
      return;
    }
    this.stats.snapshotsVerified++;
    this.snapSeq = Math.max(this.snapSeq, m.uptoSeq);
    if (state) this.rebase(m.uptoSeq, state);
  }

  private onUpdateError(req: number, code: string, message: string) {
    const mine = this.pending.filter((p) => p.inflight === req);
    if (code === 'duplicate') {
      this.pending = this.pending.filter((p) => p.inflight !== req);
      this.markPersist();
      return;
    }
    if (code === 'rate_limited') this.stats.rateLimited++;
    if (code === 'rate_limited' || code === 'internal' || code === 'not_ready' || code === 'stale_base') {
      for (const p of mine) p.inflight = 0;
      setTimeout(() => this.flushPending(), code === 'rate_limited' ? 500 + Math.random() * 1000 : code === 'stale_base' ? 50 : 2000);
      return;
    }
    if (code === 'chain_mismatch') {
      // our view of the chain differs from the server's: sync again from scratch of this connection
      for (const p of mine) p.inflight = 0;
      this.problem('fork', `the server refused our base: ${message}`, undefined, 'warning');
      this.ws?.close();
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
    // Permanent: bad_signature, too_large, doc_too_large, quota_exceeded, bad_message.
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
    if (!this.canWrite) {
      this.localDirty = true;
      return; // view link: local edits are neither sent nor stored
    }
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
    if (!this.synced || !this.ws || this.ws.readyState !== 1 || !this.canWrite || this.halted) return;
    const free = this.pending.filter((p) => !p.inflight);
    if (!free.length) return;
    const limit = this.maxEntry - FRAME_OVERHEAD - 256;
    // group by size so every entry stays under the server limit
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
    this.refreshStatus();
  }

  private sendGroup(group: Pending[], update: Uint8Array) {
    const req = this.nextReq++;
    for (const p of group) p.inflight = req;
    this.requests.set(req, { kind: 'update', resolve: () => {}, reject: () => {} });
    void this.sendUpdate(req, update);
  }

  private async sendUpdate(req: number, update: Uint8Array) {
    if (!this.chain) return;
    const baseSeq = this.chain.seq;
    const baseHash = this.chain.hash;
    const epoch = this.epoch;
    const ct = await encrypt(this.key, update, aadFor('update', this.docId));
    const bodyHash = await sha256(ct);
    const sig = await signAsync(this.o.keys.signKey!, entryMessage(ENTRY_KIND.update, this.docId, epoch, baseSeq, baseHash, bodyHash));
    const r = this.requests.get(req);
    if (!r) return; // connection dropped meanwhile
    r.entry = { kind: ENTRY_KIND.update, baseSeq, baseHash, bodyHash, sig, update };
    if (!this.send({ t: 'update', req, baseSeq, baseHash, ct, sig })) {
      this.requests.delete(req);
      for (const p of this.pending) if (p.inflight === req) p.inflight = 0;
    }
  }

  // -------------------------------------------------------------------------
  // awareness and checkpoints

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

  private scheduleCheckpoint(delay = 3000) {
    if (!this.o.checkpoints || this.checkpointTimer || !this.synced) return;
    this.checkpointTimer = setTimeout(() => {
      this.checkpointTimer = null;
      void this.publishCheckpoint();
    }, delay);
  }

  /** Puts `{ e, s, h, g }` (epoch, seq, chain hash, signature) into our awareness state. */
  private async publishCheckpoint(force = false) {
    if (!this.chain || !this.synced || this.destroyed) return;
    const cur = this.awareness.getLocalState()?.[CHECKPOINT_FIELD] as { s?: number } | undefined;
    if (cur?.s === this.chain.seq && !force) return;
    const { seq, hash } = this.chain;
    const cp: { e: number; s: number; h: string; g?: string } = { e: this.chainEpoch, s: seq, h: toB64u(hash) };
    if (this.canWrite) cp.g = toB64u(await signAsync(this.o.keys.signKey!, checkpointMessage(this.docId, cp.e, seq, hash)));
    if (this.destroyed || !this.awareness.getLocalState()) return;
    this.awareness.setLocalStateField(CHECKPOINT_FIELD, cp);
    if (force) await this.sendAwareness([this.doc.clientID]);
  }

  private collectCheckpoints() {
    for (const [id, st] of this.awareness.getStates()) {
      if (id === this.doc.clientID) continue;
      const cp = st?.[CHECKPOINT_FIELD] as { e: number; s: number; h: string; g?: string } | undefined;
      if (cp && typeof cp.s === 'number' && typeof cp.h === 'string') this.peerCheckpoints.set(id, cp);
    }
    this.checkPeerCheckpoints();
  }

  private checkPeerCheckpoints() {
    for (const [id, cp] of this.peerCheckpoints) {
      if (cp.e !== this.chainEpoch) {
        this.peerCheckpoints.delete(id);
        continue;
      }
      const mine = this.hashAt(cp.s);
      if (!mine) {
        if (this.chain && cp.s < this.chain.seq) this.peerCheckpoints.delete(id); // too old to compare
        continue;
      }
      this.peerCheckpoints.delete(id);
      let theirs: Uint8Array;
      try {
        theirs = fromB64u(cp.h);
      } catch {
        continue;
      }
      if (equalBytes(mine, theirs)) {
        this.stats.checkpointsVerified++;
        continue;
      }
      const seq = cp.s;
      const sig = cp.g;
      void (async () => {
        const signed =
          !!sig && (await verifyAsync(this.o.keys.verifyKey, checkpointMessage(this.docId, cp.e, seq, theirs), fromB64u(sig)).catch(() => false));
        if (signed) {
          // tell the other side too before we stop: it sees our signed checkpoint at the same seq
          if (this.chain?.seq === seq) await this.publishCheckpoint(true).catch(() => {});
          this.problem('fork', `a peer has another history at ${seq}`, seq);
        }
        else this.problem('fork_reported', `an unsigned peer checkpoint differs at ${seq}`, seq, 'warning');
      })();
    }
  }

  // -------------------------------------------------------------------------
  // snapshots (compaction)

  /**
   * Uploads an encrypted snapshot that replaces the server log up to the
   * current chain position. Uses the live document when nothing local is
   * pending, else the verified base; otherwise it waits until idle.
   */
  async compact(): Promise<boolean> {
    if (!this.canWrite || this.compacting || !this.synced || this.halted || !this.chain) return false;
    const uptoSeq = this.chain.seq;
    const chainHash = this.chain.hash;
    if (uptoSeq <= this.snapSeq) return false;
    let state: Uint8Array;
    let digest: Uint8Array;
    if (this.idleLocal()) {
      state = Y.encodeStateAsUpdate(this.doc);
      digest = stateDigest(this.doc);
    } else {
      const r = this.stateFromBase(uptoSeq);
      if (!r) {
        this.wantCompact = true;
        return false;
      }
      state = r.state;
      digest = r.digest;
    }
    this.compacting = true;
    try {
      const ct = await encrypt(this.key, state, aadFor('snapshot', this.docId));
      if (ct.length > this.maxSnapshot) {
        this.emitError('too_large', 'snapshot larger than the server limit');
        return false;
      }
      const sig = await signAsync(
        this.o.keys.signKey!,
        snapshotMessageV2(this.docId, this.epoch, uptoSeq, chainHash, this.versionHead, digest, await sha256(ct)),
      );
      const st = state;
      await this.request(
        'snapshot',
        (req) => ({ t: 'snapshot', req, uptoSeq, chainHash, versionHead: this.versionHead, digest, ct, sig }),
        (r) => (r.snapshot = { uptoSeq, state: st }),
      );
      this.stats.snapshots++;
      return true;
    } catch (e) {
      if ((e as { code?: string }).code !== 'conflict') this.emitError('snapshot_failed', (e as Error).message);
      return false;
    } finally {
      this.compacting = false;
    }
  }

  private request(kind: Req['kind'], make: (req: number) => ClientMsg, prep?: (r: Req) => void): Promise<ServerMsg> {
    return new Promise((resolve, reject) => {
      if (!this.synced || this.halted) return reject(errWith(this.halted ? 'integrity' : 'offline'));
      const req = this.nextReq++;
      const timer = setTimeout(() => {
        this.requests.delete(req);
        reject(errWith('timeout'));
      }, this.o.requestTimeout);
      const r: Req = { kind, resolve, reject, timer };
      prep?.(r);
      this.requests.set(req, r);
      if (!this.send(make(req))) {
        clearTimeout(timer);
        this.requests.delete(req);
        reject(errWith('offline'));
      }
    });
  }

  // -------------------------------------------------------------------------
  // versions

  private async verifyVersion(v: { id: string; epoch: number; baseSeq: number; baseHash: Uint8Array; record: Uint8Array; sig: Uint8Array }) {
    const rec = decodeVersionRecord(v.record);
    if (rec.id !== v.id) throw new Error('version id mismatch');
    if (this.o.verifySignatures) {
      const vk = this.verifyKeyFor(v.epoch);
      const ok =
        !!vk && (await verifyAsync(vk, entryMessage(ENTRY_KIND.version, this.docId, v.epoch, v.baseSeq, v.baseHash, await sha256(v.record)), v.sig));
      if (!ok) throw new Error('bad version signature');
    }
    return rec;
  }

  readonly versions = {
    list: async (): Promise<VersionInfo[]> => {
      const m = await this.request('version', (req) => ({ t: 'versionList', req }));
      if (m.t !== 'versionList') throw new Error('unexpected reply');
      const out: VersionInfo[] = [];
      let prev: Uint8Array = ZERO32;
      let broken = '';
      for (const v of [...m.versions].sort((a, b) => a.seq - b.seq)) {
        try {
          const rec = await this.verifyVersion(v);
          if (!equalBytes(rec.prev, prev)) broken ||= `version ${v.id} does not follow the one before it`;
          prev = await sha256(v.record);
          if (!equalBytes(await sha256(v.meta), rec.metaHash)) throw new Error('meta hash');
          const key = await this.docKeyFor(v.epoch);
          const meta = JSON.parse(fromUtf8(await decrypt(key, v.meta, aadFor('version-meta', this.docId))));
          out.push({
            id: v.id,
            label: String(meta.label ?? ''),
            createdAt: Number(meta.createdAt ?? v.createdAt),
            author: String(meta.author ?? ''),
            authorId: String(meta.authorId ?? ''),
            size: v.size,
            seq: v.seq,
            epoch: v.epoch,
          });
        } catch (e) {
          this.stats.rejected++;
          broken ||= `version ${v.id}: ${(e as Error).message}`;
        }
      }
      if (!broken && this.chain && !equalBytes(prev, this.versionHead)) broken = 'the newest versions are missing from the list';
      if (broken) this.problem('version_chain', broken);
      const names = (this.metaValue?.versionLabels as Record<string, string> | undefined) ?? {};
      for (const v of out) if (typeof names[v.id] === 'string') v.label = names[v.id];
      return out.sort((a, b) => b.createdAt - a.createdAt);
    },

    create: async (label = ''): Promise<VersionInfo> => {
      if (!this.canWrite) throw new Error('read-only: no sign key');
      for (let attempt = 0; ; attempt++) {
        if (!this.chain) throw errWith('offline');
        const id = toB64u(globalThis.crypto.getRandomValues(new Uint8Array(16)));
        const createdAt = Date.now();
        const metaObj = { v: 1, label, createdAt, author: this.o.user.name, authorId: this.o.user.id };
        const meta = await encrypt(this.key, utf8(JSON.stringify(metaObj)), aadFor('version-meta', this.docId));
        const state = await encrypt(this.key, Y.encodeStateAsUpdate(this.doc), aadFor('version-state', this.docId));
        const record = versionRecord(id, this.versionHead, await sha256(meta), await sha256(state));
        const bodyHash = await sha256(record);
        const baseSeq = this.chain.seq;
        const baseHash = this.chain.hash;
        const sig = await signAsync(this.o.keys.signKey!, entryMessage(ENTRY_KIND.version, this.docId, this.epoch, baseSeq, baseHash, bodyHash));
        const blobs = [...collectBlobRefs(this.doc)].map((r) => decodeBlobRef(r).id);
        try {
          const m = await this.request(
            'version',
            (req) => ({ t: 'versionCreate', req, baseSeq, baseHash, record, meta, state, sig, blobs }),
            (r) => (r.entry = { kind: ENTRY_KIND.version, baseSeq, baseHash, bodyHash, sig }),
          );
          if (m.t !== 'versionCreated') throw new Error('unexpected reply');
          return { id: m.id, label, createdAt, author: metaObj.author, authorId: metaObj.authorId, size: state.length, seq: m.seq, epoch: this.epoch };
        } catch (e) {
          const code = (e as { code?: string }).code;
          if ((code === 'conflict' || code === 'stale_base' || code === 'chain_mismatch') && attempt < 3) {
            await new Promise((r) => setTimeout(r, 100 + attempt * 200));
            continue;
          }
          throw e;
        }
      }
    },

    /** The Yjs state of a version (plaintext, verified). */
    loadState: async (id: string): Promise<Uint8Array> => {
      const m = await this.request('version', (req) => ({ t: 'versionGet', req, id }));
      if (m.t !== 'versionData') throw new Error('unexpected reply');
      const rec = await this.verifyVersion(m);
      if (!equalBytes(await sha256(m.state), rec.stateHash)) throw new Error('version state does not match its record');
      return decrypt(await this.docKeyFor(m.epoch), m.state, aadFor('version-state', this.docId));
    },

    /** A standalone Y.Doc with the content of the version (read-only preview). */
    load: async (id: string): Promise<Y.Doc> => docFromState(await this.versions.loadState(id)),

    /**
     * Gives a version a new name. The version itself is part of the signed
     * history and never changes; the new name lives in the encrypted metadata
     * record (`versionLabels`), which list() applies.
     */
    rename: async (id: string, label: string): Promise<void> => {
      if (!this.canWrite) throw new Error('read-only: no sign key');
      const labels = { ...((this.metaValue?.versionLabels as Record<string, string> | undefined) ?? {}), [id]: label };
      await this.meta.set({ versionLabels: labels });
    },

    /** Makes the document look like the version again, as a new change. History stays. */
    restore: async (id: string): Promise<void> => {
      if (!this.canWrite) throw new Error('read-only: no sign key');
      const state = await this.versions.loadState(id);
      const revert = revertToVersionUpdate(this.doc, state);
      Y.applyUpdate(this.doc, revert, ORIGIN_RESTORE(id));
    },
  };

  // -------------------------------------------------------------------------
  // encrypted metadata (title, type, times, owner name)

  private async onMeta(m: Extract<ServerMsg, { t: 'meta' }>) {
    if (m.epoch !== this.epoch) return; // encrypted with an old key
    try {
      if (!(await verifyAsync(this.o.keys.verifyKey, metaMessage(this.docId, m.epoch, m.rev, await sha256(m.ct)), m.sig))) {
        throw new Error('bad signature');
      }
      if (m.rev < this.metaRev) {
        this.problem('meta_rollback', `metadata rev ${m.rev} is older than ${this.metaRev}`, undefined, 'warning');
        return;
      }
      const meta = JSON.parse(fromUtf8(await decrypt(this.key, m.ct, metaAad(this.docId, m.epoch)))) as DocMeta & { v?: number };
      if (meta.v !== 1) throw new Error('unknown metadata version');
      delete meta.v;
      this.metaRev = m.rev;
      this.metaValue = meta;
      this.markPersist();
      for (const cb of this.metaCbs) cb(meta);
    } catch (e) {
      this.stats.rejected++;
      this.emitError('bad_meta', (e as Error).message);
    }
  }

  private async sealMeta(meta: DocMeta, rev: number, key: CryptoKey, signKey: string, epoch: number) {
    const ct = await encrypt(key, utf8(JSON.stringify({ v: 1, ...meta })), metaAad(this.docId, epoch));
    const sig = await signAsync(signKey, metaMessage(this.docId, epoch, rev, await sha256(ct)));
    return { ct, sig };
  }

  readonly meta = {
    /** The latest verified metadata record, or null. */
    get: (): DocMeta | null => (this.metaValue ? { ...this.metaValue } : null),
    /** Writes a new record (merged with the current one). Needs the sign key and a connection. */
    set: async (patch: Partial<DocMeta>): Promise<DocMeta> => {
      if (!this.canWrite) throw new Error('read-only: no sign key');
      for (let attempt = 0; ; attempt++) {
        const now = Date.now();
        const base: DocMeta = this.metaValue ?? { title: '', type: '', createdAt: now, updatedAt: now, ownerName: '' };
        const next: DocMeta = { ...base, ...patch, updatedAt: patch.updatedAt ?? now };
        const rev = this.metaRev + 1;
        const { ct, sig } = await this.sealMeta(next, rev, this.key, this.o.keys.signKey!, this.epoch);
        try {
          await this.request('meta', (req) => ({ t: 'metaSet', req, rev, ct, sig }));
          this.metaRev = rev;
          this.metaValue = next;
          for (const cb of this.metaCbs) cb(next);
          return { ...next };
        } catch (e) {
          if ((e as { code?: string }).code === 'conflict' && attempt < 3) {
            const cur = Number(String((e as Error).message).split(': ')[1]);
            if (Number.isSafeInteger(cur)) this.metaRev = Math.max(this.metaRev, cur);
            await new Promise((r) => setTimeout(r, 50));
            continue;
          }
          throw e;
        }
      }
    },
    onChange: (cb: (m: DocMeta) => void): (() => void) => {
      this.metaCbs.add(cb);
      return () => this.metaCbs.delete(cb);
    },
  };

  // -------------------------------------------------------------------------
  // blobs

  /** Encrypted blob store of this document (images, attachments). */
  get blobs(): BlobClient {
    if (!this._blobs) this._blobs = new BlobClient({ serverUrl: this.o.serverUrl, docId: this.docId, keys: this.o.keys });
    return this._blobs;
  }

  // -------------------------------------------------------------------------
  // key rotation

  /**
   * Revokes access by key rotation, without a new document id: a new doc key
   * and a new sign key, the current state re-encrypted as the first snapshot
   * of the new epoch, password links removed, the metadata record re-encrypted.
   * Old links stop working at once (the server closes all sockets of the
   * document). Returns the new keys; this provider is closed afterwards —
   * open the document again with the new keys.
   */
  async rotate(): Promise<{ keys: DocKeys & { signKey: string; docKey: string }; epoch: number; rotation: RotationProof }> {
    if (!this.canWrite) throw new Error('read-only: no sign key');
    for (let attempt = 0; ; attempt++) {
      await this.whenSynced();
      if (!this.chain || this.halted) throw errWith(this.halted ? 'integrity' : 'offline');
      const newKey = await generateDocKey();
      const docKey = await exportDocKey(newKey);
      const { signKey, verifyKey } = generateSigningKeys();
      const newEpoch = this.epoch + 1;
      const startSeq = this.chain.seq;
      const prevHead = this.chain.hash;
      const newReadHash = await readTokenHash(await deriveReadToken(docKey, this.docId));
      const curDocKey = typeof this.o.keys.docKey === 'string' ? this.o.keys.docKey : await exportDocKey(this.o.keys.docKey);
      const history: KeyEpoch[] = [...this.keyHistory.filter((k) => k.epoch < this.epoch), { epoch: this.epoch, docKey: curDocKey, verifyKey: this.o.keys.verifyKey }];
      const keyHistory = await sealKeyHistory(newKey, this.docId, newEpoch, history);
      const fields = { docId: this.docId, oldEpoch: this.epoch, newEpoch, startSeq, prevHead, newVerifyKey: fromB64u(verifyKey), newReadHash, keyHistoryHash: await sha256(keyHistory) };
      const rmsg = rotateMessage(fields);
      const sigOld = await signAsync(this.o.keys.signKey!, rmsg);
      const sigNew = await signAsync(signKey, rmsg);
      const epochHash = chainEpochStart(this.docId, newEpoch, verifyKey, prevHead, startSeq);
      const state = Y.encodeStateAsUpdate(this.doc);
      const digest = stateDigest(this.doc);
      const snapshot = await encrypt(newKey, state, aadFor('snapshot', this.docId));
      const snapshotSig = await signAsync(signKey, snapshotMessageV2(this.docId, newEpoch, startSeq, epochHash, this.versionHead, digest, await sha256(snapshot)));
      let metaRev = 0;
      let metaCt: Uint8Array = new Uint8Array(0);
      let metaSig: Uint8Array = new Uint8Array(0);
      if (this.metaValue) {
        metaRev = this.metaRev + 1;
        const s = await this.sealMeta({ ...this.metaValue, updatedAt: Date.now() }, metaRev, newKey, signKey, newEpoch);
        metaCt = s.ct;
        metaSig = s.sig;
      }
      try {
        await this.request('rotate', (req) => ({
          t: 'rotate',
          req,
          newEpoch,
          startSeq,
          prevHead,
          newVerifyKey: fields.newVerifyKey,
          newReadHash,
          keyHistory,
          sigOld,
          sigNew,
          versionHead: this.versionHead,
          digest,
          snapshot,
          snapshotSig,
          metaRev,
          metaCt,
          metaSig,
        }));
      } catch (e) {
        const code = (e as { code?: string }).code;
        if ((code === 'conflict' || code === 'chain_mismatch') && attempt < 5) {
          await new Promise((r) => setTimeout(r, 100));
          continue;
        }
        throw e;
      }
      this.rotated = true;
      return {
        keys: { docKey, signKey, verifyKey },
        epoch: newEpoch,
        rotation: {
          docId: this.docId,
          oldEpoch: this.epoch,
          newEpoch,
          startSeq,
          prevHead: toB64u(prevHead),
          newReadHash: toB64u(newReadHash),
          keyHistoryHash: toB64u(fields.keyHistoryHash),
          sigOld: toB64u(sigOld),
          oldVerifyKey: this.o.keys.verifyKey,
        },
      };
    }
  }

  // -------------------------------------------------------------------------
  // local persistence

  private markPersist() {
    if (!this.o.store) return;
    this.persistDirty = true;
    if (!this.persistTimer) this.persistTimer = setTimeout(() => void this.persistNow(), 100);
  }

  private chainRecord(): Uint8Array | null {
    if (!this.chain) return null;
    return utf8(
      JSON.stringify({ v: 1, seq: this.chain.seq, hash: toB64u(this.chain.hash), epoch: this.chainEpoch, vh: toB64u(this.versionHead), metaRev: this.metaRev }),
    );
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
    const lastSeq = this.chain?.seq ?? this.lastSeq;
    const chain = this.chainRecord();
    const pendingList = this.pending.map((p) => p.update);
    const pending = pendingList.length ? (pendingList.length === 1 ? pendingList[0] : Y.mergeUpdates(pendingList)) : null;
    const compactLocal = this.storedCount + updates.length > 200;
    const state = compactLocal ? Y.encodeStateAsUpdate(this.doc) : null;
    this.persistChain = this.persistChain
      .then(async () => {
        if (state) {
          await store.replace(this.docId, { state, lastSeq, pending, chain });
          this.storedCount = 1;
        } else {
          this.storedCount = await store.append(this.docId, { updates, lastSeq, pending, chain });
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
    if (typeof globalThis.removeEventListener === 'function') {
      globalThis.removeEventListener('online', this.onOnline);
      globalThis.removeEventListener('offline', this.onOffline);
      globalThis.removeEventListener('pagehide', this.onPageHide);
      globalThis.removeEventListener('pageshow', this.onPageShow);
    }
    if (this.sendTimer) clearTimeout(this.sendTimer);
    if (this.checkpointTimer) clearTimeout(this.checkpointTimer);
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
    this._blobs?.dispose();
    this.awareness.destroy();
  }

  destroy(): void {
    void this.close();
  }
}

/** What other members need to check a new key after a rotation (signed by the old sign key). */
export interface RotationProof {
  docId: string;
  oldEpoch: number;
  newEpoch: number;
  startSeq: number;
  prevHead: string;
  newReadHash: string;
  keyHistoryHash: string;
  sigOld: string;
  oldVerifyKey: string;
}

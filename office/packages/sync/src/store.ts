// Local offline store. Holds the plaintext Yjs state of a document on this
// device (the device is trusted, like the chat cache), the last server
// sequence number that state contains, and the local updates the server has
// not confirmed yet.

export interface LocalState {
  /** Yjs updates; apply all of them to get the stored state. */
  updates: Uint8Array[];
  /** The state contains every server log entry up to this sequence number. */
  lastSeq: number;
  /** Merged local changes not yet confirmed by the server (null = none). */
  pending: Uint8Array | null;
  /**
   * Chain position of the state (protocol 2): opaque bytes from the provider.
   * Optional: a store that does not keep it still works; the client then
   * trusts the server's hash at `lastSeq` once.
   */
  chain?: Uint8Array | null;
}

export interface StoreRecord {
  lastSeq: number;
  pending: Uint8Array | null;
  chain?: Uint8Array | null;
}

export interface LocalStore {
  load(docId: string): Promise<LocalState | null>;
  /** Adds updates and replaces lastSeq / pending, in one atomic step. */
  append(docId: string, rec: StoreRecord & { updates: Uint8Array[] }): Promise<number>;
  /** Replaces everything by one merged state (local compaction). */
  replace(docId: string, rec: StoreRecord & { state: Uint8Array }): Promise<void>;
  clear(docId: string): Promise<void>;
  // Small key-value records (protocol 3): documents waiting for registration,
  // metadata changes made offline. Optional: a store without them still works,
  // but then documents made offline live only in memory until registered.
  kvGet?(key: string): Promise<unknown>;
  kvPut?(key: string, value: unknown): Promise<void>;
  kvDelete?(key: string): Promise<void>;
  /** Keys that start with `prefix`. */
  kvKeys?(prefix: string): Promise<string[]>;
}

/** In-memory store. Used in Node and when IndexedDB is missing; survives reopen in the same process. */
export class MemoryStore implements LocalStore {
  private m = new Map<string, LocalState>();
  async load(docId: string) {
    const s = this.m.get(docId);
    return s ? { updates: [...s.updates], lastSeq: s.lastSeq, pending: s.pending, chain: s.chain ?? null } : null;
  }
  async append(docId: string, rec: StoreRecord & { updates: Uint8Array[] }) {
    const s = this.m.get(docId) ?? { updates: [], lastSeq: 0, pending: null, chain: null };
    s.updates.push(...rec.updates);
    s.lastSeq = rec.lastSeq;
    s.pending = rec.pending;
    s.chain = rec.chain ?? null;
    this.m.set(docId, s);
    return s.updates.length;
  }
  async replace(docId: string, rec: StoreRecord & { state: Uint8Array }) {
    this.m.set(docId, { updates: [rec.state], lastSeq: rec.lastSeq, pending: rec.pending, chain: rec.chain ?? null });
  }
  async clear(docId: string) {
    this.m.delete(docId);
  }
  private kv = new Map<string, unknown>();
  async kvGet(key: string) {
    const v = this.kv.get(key);
    return v === undefined ? undefined : structuredClone(v);
  }
  async kvPut(key: string, value: unknown) {
    this.kv.set(key, structuredClone(value));
  }
  async kvDelete(key: string) {
    this.kv.delete(key);
  }
  async kvKeys(prefix: string) {
    return [...this.kv.keys()].filter((k) => k.startsWith(prefix));
  }
}

const req = <T>(r: IDBRequest<T>) =>
  new Promise<T>((resolve, reject) => {
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
const done = (tx: IDBTransaction) =>
  new Promise<void>((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error ?? new Error('transaction aborted'));
  });

interface MetaRow {
  docId: string;
  lastSeq: number;
  pending: Uint8Array | null;
  chain?: Uint8Array | null;
  next: number;
  count: number;
}

/** IndexedDB store: database `office-sync`, stores `updates` ([docId, n]), `meta` (docId) and `kv` (string keys, version 2). */
export class IndexedDbStore implements LocalStore {
  private dbp: Promise<IDBDatabase>;
  constructor(
    private idb: IDBFactory = globalThis.indexedDB,
    name = 'office-sync',
  ) {
    const open = this.idb.open(name, 2);
    open.onupgradeneeded = () => {
      const db = open.result;
      if (!db.objectStoreNames.contains('updates')) db.createObjectStore('updates');
      if (!db.objectStoreNames.contains('meta')) db.createObjectStore('meta', { keyPath: 'docId' });
      if (!db.objectStoreNames.contains('kv')) db.createObjectStore('kv');
    };
    this.dbp = req(open);
  }

  private range(docId: string) {
    return IDBKeyRange.bound([docId, 0], [docId, Number.MAX_SAFE_INTEGER]);
  }

  async load(docId: string): Promise<LocalState | null> {
    const db = await this.dbp;
    const tx = db.transaction(['updates', 'meta'], 'readonly');
    const [meta, updates] = await Promise.all([
      req(tx.objectStore('meta').get(docId)) as Promise<MetaRow | undefined>,
      req(tx.objectStore('updates').getAll(this.range(docId))) as Promise<Uint8Array[]>,
    ]);
    if (!meta) return null;
    return {
      updates: updates.map((u) => new Uint8Array(u)),
      lastSeq: meta.lastSeq,
      pending: meta.pending,
      chain: meta.chain ? new Uint8Array(meta.chain) : null,
    };
  }

  async append(docId: string, rec: StoreRecord & { updates: Uint8Array[] }) {
    const db = await this.dbp;
    const tx = db.transaction(['updates', 'meta'], 'readwrite');
    const meta = tx.objectStore('meta');
    const ups = tx.objectStore('updates');
    let count = 0;
    const r = meta.get(docId);
    r.onsuccess = () => {
      const m: MetaRow = (r.result as MetaRow | undefined) ?? { docId, lastSeq: 0, pending: null, next: 0, count: 0 };
      for (const u of rec.updates) {
        ups.put(u, [docId, m.next++]);
        m.count++;
      }
      m.lastSeq = rec.lastSeq;
      m.pending = rec.pending;
      m.chain = rec.chain ?? null;
      count = m.count;
      meta.put(m);
    };
    await done(tx);
    return count;
  }

  async replace(docId: string, rec: StoreRecord & { state: Uint8Array }) {
    const db = await this.dbp;
    const tx = db.transaction(['updates', 'meta'], 'readwrite');
    tx.objectStore('updates').delete(this.range(docId));
    tx.objectStore('updates').put(rec.state, [docId, 0]);
    tx.objectStore('meta').put({ docId, lastSeq: rec.lastSeq, pending: rec.pending, chain: rec.chain ?? null, next: 1, count: 1 } satisfies MetaRow);
    await done(tx);
  }

  async clear(docId: string) {
    const db = await this.dbp;
    const tx = db.transaction(['updates', 'meta'], 'readwrite');
    tx.objectStore('updates').delete(this.range(docId));
    tx.objectStore('meta').delete(docId);
    await done(tx);
  }

  async kvGet(key: string): Promise<unknown> {
    const db = await this.dbp;
    return req(db.transaction('kv', 'readonly').objectStore('kv').get(key));
  }

  async kvPut(key: string, value: unknown) {
    const db = await this.dbp;
    const tx = db.transaction('kv', 'readwrite');
    tx.objectStore('kv').put(value, key);
    await done(tx);
  }

  async kvDelete(key: string) {
    const db = await this.dbp;
    const tx = db.transaction('kv', 'readwrite');
    tx.objectStore('kv').delete(key);
    await done(tx);
  }

  async kvKeys(prefix: string): Promise<string[]> {
    const db = await this.dbp;
    const keys = (await req(db.transaction('kv', 'readonly').objectStore('kv').getAllKeys(IDBKeyRange.bound(prefix, prefix + '\uffff')))) as string[];
    return keys.map(String);
  }

  async close() {
    (await this.dbp).close();
  }
}

let shared: LocalStore | null = null;
/** IndexedDB when the platform has it, otherwise one shared in-memory store. */
export function defaultStore(): LocalStore {
  if (!shared) shared = typeof globalThis.indexedDB !== 'undefined' ? new IndexedDbStore() : new MemoryStore();
  return shared;
}

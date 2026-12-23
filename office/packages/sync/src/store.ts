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
}

export interface LocalStore {
  load(docId: string): Promise<LocalState | null>;
  /** Adds updates and replaces lastSeq / pending, in one atomic step. */
  append(docId: string, rec: { updates: Uint8Array[]; lastSeq: number; pending: Uint8Array | null }): Promise<number>;
  /** Replaces everything by one merged state (local compaction). */
  replace(docId: string, rec: { state: Uint8Array; lastSeq: number; pending: Uint8Array | null }): Promise<void>;
  clear(docId: string): Promise<void>;
}

/** In-memory store. Used in Node and when IndexedDB is missing; survives reopen in the same process. */
export class MemoryStore implements LocalStore {
  private m = new Map<string, LocalState>();
  async load(docId: string) {
    const s = this.m.get(docId);
    return s ? { updates: [...s.updates], lastSeq: s.lastSeq, pending: s.pending } : null;
  }
  async append(docId: string, rec: { updates: Uint8Array[]; lastSeq: number; pending: Uint8Array | null }) {
    const s = this.m.get(docId) ?? { updates: [], lastSeq: 0, pending: null };
    s.updates.push(...rec.updates);
    s.lastSeq = rec.lastSeq;
    s.pending = rec.pending;
    this.m.set(docId, s);
    return s.updates.length;
  }
  async replace(docId: string, rec: { state: Uint8Array; lastSeq: number; pending: Uint8Array | null }) {
    this.m.set(docId, { updates: [rec.state], lastSeq: rec.lastSeq, pending: rec.pending });
  }
  async clear(docId: string) {
    this.m.delete(docId);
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
  next: number;
  count: number;
}

/** IndexedDB store: database `office-sync`, stores `updates` ([docId, n]) and `meta` (docId). */
export class IndexedDbStore implements LocalStore {
  private dbp: Promise<IDBDatabase>;
  constructor(
    private idb: IDBFactory = globalThis.indexedDB,
    name = 'office-sync',
  ) {
    const open = this.idb.open(name, 1);
    open.onupgradeneeded = () => {
      const db = open.result;
      db.createObjectStore('updates');
      db.createObjectStore('meta', { keyPath: 'docId' });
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
    return { updates: updates.map((u) => new Uint8Array(u)), lastSeq: meta.lastSeq, pending: meta.pending };
  }

  async append(docId: string, rec: { updates: Uint8Array[]; lastSeq: number; pending: Uint8Array | null }) {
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
      count = m.count;
      meta.put(m);
    };
    await done(tx);
    return count;
  }

  async replace(docId: string, rec: { state: Uint8Array; lastSeq: number; pending: Uint8Array | null }) {
    const db = await this.dbp;
    const tx = db.transaction(['updates', 'meta'], 'readwrite');
    tx.objectStore('updates').delete(this.range(docId));
    tx.objectStore('updates').put(rec.state, [docId, 0]);
    tx.objectStore('meta').put({ docId, lastSeq: rec.lastSeq, pending: rec.pending, next: 1, count: 1 } satisfies MetaRow);
    await done(tx);
  }

  async clear(docId: string) {
    const db = await this.dbp;
    const tx = db.transaction(['updates', 'meta'], 'readwrite');
    tx.objectStore('updates').delete(this.range(docId));
    tx.objectStore('meta').delete(docId);
    await done(tx);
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

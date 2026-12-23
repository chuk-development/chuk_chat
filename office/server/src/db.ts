// SQLite store (node:sqlite). Holds only ciphertext, signatures, hashes,
// public keys and counters. Never plaintext, never a document key.
//
// Schema version 2 (PRAGMA user_version). A data dir from version 1 (the
// first prototype, never deployed) is moved aside as
// `office.sqlite.v1-<time>.bak` and a fresh database is created.

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync, type StatementSync } from 'node:sqlite';
import { chainLinkInput } from '@office/crypto/messages';

export const SCHEMA_VERSION = 4;

export interface DocRow {
  id: string;
  owner: string | null;
  verify_key: Uint8Array;
  read_hash: Uint8Array;
  created_at: number;
  epoch: number;
  /** Seq where the current key epoch starts; chain hash there = epoch_hash. */
  epoch_seq: number;
  epoch_hash: Uint8Array;
  head_seq: number;
  head_hash: Uint8Array;
  snap_seq: number;
  snap_epoch: number;
  snap_chain: Uint8Array | null;
  snap_vhead: Uint8Array | null;
  snap_digest: Uint8Array | null;
  snap_sig: Uint8Array | null;
  snap_hash: Uint8Array | null;
  snap_size: number;
  snap_gen: string | null;
  version_head: Uint8Array;
  version_count: number;
  version_bytes: number;
  /** Snapshot + log bodies. */
  bytes: number;
  blob_bytes: number;
  blob_count: number;
  meta_rev: number;
  meta_epoch: number;
  meta_ct: Uint8Array | null;
  meta_sig: Uint8Array | null;
  // protocol 3
  /** Signer of the metadata record and of the snapshot (empty = doc sign key). */
  meta_signer: Uint8Array;
  snap_signer: Uint8Array;
  /** Owner key from the first member list (null = no member list yet). */
  owner_key: Uint8Array | null;
  roster_rev: number;
  /** 'open' = the read token is enough to join, 'strict' = a link or member credential is needed. */
  link_policy: string;
}

export interface LinkRow {
  id: string;
  secret_hash: Uint8Array;
  role: string;
  expires_at: number;
  revoked: number;
  created_at: number;
}

export interface RosterRow {
  seq: number;
  epoch: number;
  baseSeq: number;
  baseHash: Uint8Array;
  body: Uint8Array;
  sig: Uint8Array;
  signer: Uint8Array;
}

export interface WrapRow {
  doc_id: string;
  slot: string;
  salt: Uint8Array;
  params: string;
  auth_hash: Uint8Array;
  wrapped: Uint8Array;
}

export interface LogRow {
  seq: number;
  kind: number;
  baseSeq: number;
  baseHash: Uint8Array;
  bodyHash: Uint8Array;
  sig: Uint8Array;
  hash: Uint8Array;
}

export interface EpochRow {
  epoch: number;
  startSeq: number;
  prevHead: Uint8Array;
  verifyKey: Uint8Array;
  prevVerifyKey: Uint8Array;
  readHash: Uint8Array;
  keyHistory: Uint8Array;
  sigOld: Uint8Array;
  sigNew: Uint8Array;
  /** Protocol 4: owner key and its signature over rotateMessage (empty = document without member list). */
  authSigner: Uint8Array;
  authSig: Uint8Array;
}

export interface VersionRow {
  id: string;
  createdAt: number;
  size: number;
  seq: number;
  epoch: number;
  baseSeq: number;
  baseHash: Uint8Array;
  record: Uint8Array;
  meta: Uint8Array;
  sig: Uint8Array;
  signer: Uint8Array;
}

const SCHEMA = `
CREATE TABLE IF NOT EXISTS docs (
  id TEXT PRIMARY KEY,
  owner TEXT,
  verify_key BLOB NOT NULL,
  read_hash BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  epoch INTEGER NOT NULL DEFAULT 0,
  epoch_seq INTEGER NOT NULL DEFAULT 0,
  epoch_hash BLOB NOT NULL,
  head_seq INTEGER NOT NULL DEFAULT 0,
  head_hash BLOB NOT NULL,
  snap_seq INTEGER NOT NULL DEFAULT 0,
  snap_epoch INTEGER NOT NULL DEFAULT 0,
  snap_chain BLOB,
  snap_vhead BLOB,
  snap_digest BLOB,
  snap_sig BLOB,
  snap_hash BLOB,
  snap_size INTEGER NOT NULL DEFAULT 0,
  snap_gen TEXT,
  version_head BLOB NOT NULL,
  version_count INTEGER NOT NULL DEFAULT 0,
  version_bytes INTEGER NOT NULL DEFAULT 0,
  bytes INTEGER NOT NULL DEFAULT 0,
  blob_bytes INTEGER NOT NULL DEFAULT 0,
  blob_count INTEGER NOT NULL DEFAULT 0,
  meta_rev INTEGER NOT NULL DEFAULT 0,
  meta_epoch INTEGER NOT NULL DEFAULT 0,
  meta_ct BLOB,
  meta_sig BLOB,
  meta_signer BLOB NOT NULL DEFAULT x'',
  snap_signer BLOB NOT NULL DEFAULT x'',
  owner_key BLOB,
  roster_rev INTEGER NOT NULL DEFAULT 0,
  link_policy TEXT NOT NULL DEFAULT 'open'
);
CREATE INDEX IF NOT EXISTS docs_owner ON docs(owner);
-- One row per log entry. The body is dropped (NULL) by compaction; the
-- header (hashes, signature) stays so clients can check the chain later.
CREATE TABLE IF NOT EXISTS log (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  seq INTEGER NOT NULL,
  kind INTEGER NOT NULL,
  base_seq INTEGER NOT NULL,
  base_hash BLOB NOT NULL,
  body_hash BLOB NOT NULL,
  sig BLOB NOT NULL,
  hash BLOB NOT NULL,
  body BLOB,
  signer BLOB NOT NULL DEFAULT x'',
  PRIMARY KEY (doc_id, seq)
);
CREATE UNIQUE INDEX IF NOT EXISTS log_body ON log(doc_id, body_hash);
CREATE TABLE IF NOT EXISTS snap_chunks (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  gen TEXT NOT NULL,
  idx INTEGER NOT NULL,
  data BLOB NOT NULL,
  PRIMARY KEY (doc_id, gen, idx)
);
CREATE TABLE IF NOT EXISTS epochs (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  epoch INTEGER NOT NULL,
  start_seq INTEGER NOT NULL,
  prev_head BLOB NOT NULL,
  verify_key BLOB NOT NULL,
  prev_verify_key BLOB NOT NULL,
  read_hash BLOB NOT NULL,
  key_history BLOB NOT NULL,
  sig_old BLOB NOT NULL,
  sig_new BLOB NOT NULL,
  auth_signer BLOB NOT NULL DEFAULT x'',
  auth_sig BLOB NOT NULL DEFAULT x'',
  PRIMARY KEY (doc_id, epoch)
);
CREATE TABLE IF NOT EXISTS versions (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  epoch INTEGER NOT NULL,
  base_seq INTEGER NOT NULL,
  base_hash BLOB NOT NULL,
  record BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  meta_ct BLOB NOT NULL,
  state_ct BLOB NOT NULL,
  sig BLOB NOT NULL,
  signer BLOB NOT NULL DEFAULT x'',
  PRIMARY KEY (doc_id, id)
);
CREATE INDEX IF NOT EXISTS versions_seq ON versions(doc_id, seq);
CREATE TABLE IF NOT EXISTS version_blobs (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  blob_id TEXT NOT NULL,
  PRIMARY KEY (doc_id, blob_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS wraps (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  slot TEXT NOT NULL,
  salt BLOB NOT NULL,
  params TEXT NOT NULL,
  auth_hash BLOB NOT NULL,
  wrapped BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (doc_id, slot)
);
CREATE TABLE IF NOT EXISTS blobs (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  size INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (doc_id, id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS accounts (
  sub TEXT PRIMARY KEY,
  docs INTEGER NOT NULL DEFAULT 0,
  bytes INTEGER NOT NULL DEFAULT 0,
  box_key BLOB,
  index_rev INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS index_entries (
  sub TEXT NOT NULL,
  entry_id TEXT NOT NULL,
  rev INTEGER NOT NULL,
  ct BLOB,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (sub, entry_id)
);
CREATE INDEX IF NOT EXISTS index_rev ON index_entries(sub, rev);
CREATE TABLE IF NOT EXISTS inbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  sub TEXT NOT NULL,
  sender TEXT NOT NULL,
  ct BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  doc_id TEXT NOT NULL DEFAULT '',
  from_key BLOB NOT NULL DEFAULT x''
);
CREATE INDEX IF NOT EXISTS inbox_sub ON inbox(sub, id);
CREATE INDEX IF NOT EXISTS inbox_sender ON inbox(sub, sender);
-- protocol 4: a receiver blocks a sender account
CREATE TABLE IF NOT EXISTS blocks (
  sub TEXT NOT NULL,
  blocked TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (sub, blocked)
) WITHOUT ROWID;
-- protocol 3: member list (current state + every change), link records
CREATE TABLE IF NOT EXISTS members (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  key BLOB NOT NULL,
  role TEXT NOT NULL,
  PRIMARY KEY (doc_id, key)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS rosters (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  rev INTEGER NOT NULL,
  seq INTEGER NOT NULL,
  epoch INTEGER NOT NULL,
  base_seq INTEGER NOT NULL,
  base_hash BLOB NOT NULL,
  body BLOB NOT NULL,
  sig BLOB NOT NULL,
  signer BLOB NOT NULL,
  PRIMARY KEY (doc_id, rev)
);
CREATE TABLE IF NOT EXISTS links (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  secret_hash BLOB NOT NULL,
  role TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  revoked INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (doc_id, id)
);
CREATE TABLE IF NOT EXISTS limits (
  name TEXT NOT NULL,
  key TEXT NOT NULL,
  a REAL NOT NULL,
  b REAL NOT NULL,
  PRIMARY KEY (name, key)
) WITHOUT ROWID;
`;

const u8 = (v: unknown) => (v instanceof Uint8Array ? new Uint8Array(v.buffer, v.byteOffset, v.byteLength) : (v as null));
const EMPTY = new Uint8Array(0);
const b64u = (b: Uint8Array) => Buffer.from(b).toString('base64url');
const SNAP_CHUNK = 1024 * 1024;

export class Store {
  readonly db: DatabaseSync;
  readonly file: string;
  readonly blobDir: string;
  private st: Record<string, StatementSync>;
  private txDepth = 0;

  constructor(dataDir: string, onWarn: (msg: string) => void = () => {}) {
    fs.mkdirSync(dataDir, { recursive: true });
    this.file = path.join(dataDir, 'office.sqlite');
    this.blobDir = path.join(dataDir, 'blobs');
    fs.mkdirSync(this.blobDir, { recursive: true });
    let db = new DatabaseSync(this.file);
    const ver = (db.prepare('PRAGMA user_version').get() as { user_version: number }).user_version;
    const hasOld = !!db.prepare("SELECT name FROM sqlite_master WHERE type='table' AND name='updates'").get();
    if (ver < SCHEMA_VERSION && hasOld) {
      db.close();
      const bak = `${this.file}.v1-${Date.now()}.bak`;
      for (const ext of ['', '-wal', '-shm']) if (fs.existsSync(this.file + ext)) fs.renameSync(this.file + ext, bak + ext);
      onWarn(`old schema moved to ${path.basename(bak)}`);
      db = new DatabaseSync(this.file);
    }
    this.db = db;
    const av = (db.prepare('PRAGMA auto_vacuum').get() as { auto_vacuum: number }).auto_vacuum;
    if (av !== 2) {
      // INCREMENTAL auto-vacuum: freed pages can be given back to the file
      // system with `PRAGMA incremental_vacuum`. On an existing file the mode
      // only applies after one VACUUM.
      db.exec('PRAGMA auto_vacuum = INCREMENTAL');
      const tables = (db.prepare("SELECT COUNT(*) AS n FROM sqlite_master WHERE type='table'").get() as { n: number }).n;
      if (tables > 0) db.exec('VACUUM');
    }
    db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;');
    const hasDocs = !!db.prepare("SELECT name FROM sqlite_master WHERE type='table' AND name='docs'").get();
    if (hasDocs && ver === 2) {
      // schema 2 -> 3: new columns; the new tables come from SCHEMA below
      const cols = (t: string) => new Set((db.prepare(`PRAGMA table_info(${t})`).all() as { name: string }[]).map((c) => c.name));
      const add = (t: string, col: string, def: string) => {
        if (!cols(t).has(col)) db.exec(`ALTER TABLE ${t} ADD COLUMN ${col} ${def}`);
      };
      add('docs', 'meta_signer', "BLOB NOT NULL DEFAULT x''");
      add('docs', 'snap_signer', "BLOB NOT NULL DEFAULT x''");
      add('docs', 'owner_key', 'BLOB');
      add('docs', 'roster_rev', 'INTEGER NOT NULL DEFAULT 0');
      add('docs', 'link_policy', "TEXT NOT NULL DEFAULT 'open'");
      add('log', 'signer', "BLOB NOT NULL DEFAULT x''");
      add('versions', 'signer', "BLOB NOT NULL DEFAULT x''");
      onWarn('schema 2 migrated to 3');
    }
    if (hasDocs && (ver === 2 || ver === 3)) {
      // schema 3 -> 4 (security fixes): owner signature of a rotation, inbox sender proof
      const cols = (t: string) => new Set((db.prepare(`PRAGMA table_info(${t})`).all() as { name: string }[]).map((c) => c.name));
      const add = (t: string, col: string, def: string) => {
        const c = cols(t);
        if (c.size && !c.has(col)) db.exec(`ALTER TABLE ${t} ADD COLUMN ${col} ${def}`);
      };
      add('epochs', 'auth_signer', "BLOB NOT NULL DEFAULT x''");
      add('epochs', 'auth_sig', "BLOB NOT NULL DEFAULT x''");
      add('inbox', 'doc_id', "TEXT NOT NULL DEFAULT ''");
      add('inbox', 'from_key', "BLOB NOT NULL DEFAULT x''");
      onWarn('schema 3 migrated to 4');
    }
    db.exec(SCHEMA);
    db.exec(`PRAGMA user_version = ${SCHEMA_VERSION}`);
    const p = (sql: string) => db.prepare(sql);
    this.st = {
      begin: p('BEGIN IMMEDIATE'),
      commit: p('COMMIT'),
      rollback: p('ROLLBACK'),
      getDoc: p('SELECT * FROM docs WHERE id = ?'),
      insertDoc: p(
        'INSERT INTO docs (id, owner, verify_key, read_hash, created_at, epoch_hash, head_hash, version_head) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      ),
      deleteDoc: p('DELETE FROM docs WHERE id = ?'),
      countDocs: p('SELECT COUNT(*) AS n FROM docs'),
      insertLog: p('INSERT INTO log (doc_id, seq, kind, base_seq, base_hash, body_hash, sig, hash, body, signer) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'),
      bumpHead: p('UPDATE docs SET head_seq = ?, head_hash = ?, bytes = bytes + ? WHERE id = ?'),
      hasBody: p('SELECT seq FROM log WHERE doc_id = ? AND body_hash = ?'),
      chainAt: p('SELECT hash FROM log WHERE doc_id = ? AND seq = ?'),
      entriesAfter: p('SELECT seq, kind, base_seq, base_hash, body, sig, signer FROM log WHERE doc_id = ? AND seq > ? AND body IS NOT NULL ORDER BY seq'),
      headersBetween: p('SELECT seq, kind, base_seq, base_hash, body_hash, sig, signer FROM log WHERE doc_id = ? AND seq > ? AND seq <= ? ORDER BY seq LIMIT ?'),
      dropBodies: p('UPDATE log SET body = NULL WHERE doc_id = ? AND seq <= ? AND body IS NOT NULL'),
      pruneHeaders: p('DELETE FROM log WHERE doc_id = ? AND seq < ? AND body IS NULL'),
      logBytes: p('SELECT COALESCE(SUM(LENGTH(body)), 0) AS n FROM log WHERE doc_id = ? AND body IS NOT NULL'),
      logCount: p('SELECT COUNT(*) AS n FROM log WHERE doc_id = ? AND body IS NOT NULL'),
      setSnap: p(`UPDATE docs SET snap_seq = ?, snap_epoch = ?, snap_chain = ?, snap_vhead = ?, snap_digest = ?, snap_sig = ?,
        snap_hash = ?, snap_size = ?, snap_gen = ?, bytes = ?, snap_signer = ? WHERE id = ?`),
      putChunk: p('INSERT INTO snap_chunks (doc_id, gen, idx, data) VALUES (?, ?, ?, ?)'),
      getChunks: p('SELECT data FROM snap_chunks WHERE doc_id = ? AND gen = ? ORDER BY idx'),
      dropOtherChunks: p('DELETE FROM snap_chunks WHERE doc_id = ? AND gen != ?'),
      insertVersion: p(`INSERT INTO versions (doc_id, id, seq, epoch, base_seq, base_hash, record, created_at, meta_ct, state_ct, sig, signer)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
      bumpVersions: p('UPDATE docs SET version_count = version_count + 1, version_bytes = version_bytes + ?, version_head = ? WHERE id = ?'),
      listVersions: p(`SELECT id, created_at, LENGTH(state_ct) AS size, seq, epoch, base_seq, base_hash, record, meta_ct, sig, signer
        FROM versions WHERE doc_id = ? ORDER BY seq`),
      getVersion: p('SELECT id, created_at, LENGTH(state_ct) AS size, seq, epoch, base_seq, base_hash, record, meta_ct, sig, signer, state_ct FROM versions WHERE doc_id = ? AND id = ?'),
      hasVersion: p('SELECT 1 AS x FROM versions WHERE doc_id = ? AND id = ?'),
      versionHeadAt: p('SELECT record FROM versions WHERE doc_id = ? AND seq <= ? ORDER BY seq DESC LIMIT 1'),
      addVersionBlob: p('INSERT OR IGNORE INTO version_blobs (doc_id, blob_id) VALUES (?, ?)'),
      versionBlobs: p('SELECT blob_id FROM version_blobs WHERE doc_id = ?'),
      getWrap: p('SELECT * FROM wraps WHERE doc_id = ? AND slot = ?'),
      countWraps: p('SELECT COUNT(*) AS n FROM wraps WHERE doc_id = ?'),
      putWrap: p(`INSERT INTO wraps (doc_id, slot, salt, params, auth_hash, wrapped, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(doc_id, slot) DO UPDATE SET salt = excluded.salt, params = excluded.params,
        auth_hash = excluded.auth_hash, wrapped = excluded.wrapped, created_at = excluded.created_at`),
      deleteWrap: p('DELETE FROM wraps WHERE doc_id = ? AND slot = ?'),
      deleteWraps: p('DELETE FROM wraps WHERE doc_id = ?'),
      setMeta: p('UPDATE docs SET meta_rev = ?, meta_epoch = ?, meta_ct = ?, meta_sig = ?, meta_signer = ? WHERE id = ?'),
      // members and links (protocol 3)
      membersOf: p('SELECT key, role FROM members WHERE doc_id = ?'),
      clearMembers: p('DELETE FROM members WHERE doc_id = ?'),
      insertMember: p('INSERT INTO members (doc_id, key, role) VALUES (?, ?, ?)'),
      insertRoster: p(`INSERT INTO rosters (doc_id, rev, seq, epoch, base_seq, base_hash, body, sig, signer) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`),
      rostersOf: p('SELECT seq, epoch, base_seq, base_hash, body, sig, signer FROM rosters WHERE doc_id = ? ORDER BY rev'),
      setRosterHead: p('UPDATE docs SET owner_key = ?, roster_rev = ? WHERE id = ?'),
      getLink: p('SELECT id, secret_hash, role, expires_at, revoked, created_at FROM links WHERE doc_id = ? AND id = ?'),
      listLinks: p('SELECT id, secret_hash, role, expires_at, revoked, created_at FROM links WHERE doc_id = ? ORDER BY created_at'),
      countLinks: p('SELECT COUNT(*) AS n FROM links WHERE doc_id = ?'),
      putLink: p(`INSERT INTO links (doc_id, id, secret_hash, role, expires_at, revoked, created_at) VALUES (?, ?, ?, ?, ?, 0, ?)
        ON CONFLICT(doc_id, id) DO UPDATE SET secret_hash = excluded.secret_hash, role = excluded.role, expires_at = excluded.expires_at`),
      revokeLink: p('UPDATE links SET revoked = 1 WHERE doc_id = ? AND id = ?'),
      setPolicy: p('UPDATE docs SET link_policy = ? WHERE id = ?'),
      insertEpoch: p(`INSERT INTO epochs (doc_id, epoch, start_seq, prev_head, verify_key, prev_verify_key, read_hash, key_history, sig_old, sig_new, auth_signer, auth_sig)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`),
      epochsFrom: p('SELECT * FROM epochs WHERE doc_id = ? AND (start_seq > ? OR epoch = ?) ORDER BY epoch'),
      setEpoch: p('UPDATE docs SET epoch = ?, epoch_seq = ?, epoch_hash = ?, head_hash = ?, verify_key = ?, read_hash = ? WHERE id = ?'),
      // blobs
      getBlob: p('SELECT size, created_at FROM blobs WHERE doc_id = ? AND id = ?'),
      insertBlob: p('INSERT INTO blobs (doc_id, id, size, created_at) VALUES (?, ?, ?, ?)'),
      listBlobs: p('SELECT id, size, created_at FROM blobs WHERE doc_id = ?'),
      deleteBlob: p('DELETE FROM blobs WHERE doc_id = ? AND id = ?'),
      bumpBlobs: p('UPDATE docs SET blob_bytes = blob_bytes + ?, blob_count = blob_count + ? WHERE id = ?'),
      // accounts
      getAccount: p('SELECT * FROM accounts WHERE sub = ?'),
      ensureAccount: p('INSERT OR IGNORE INTO accounts (sub, created_at) VALUES (?, ?)'),
      accountUsage: p('UPDATE accounts SET docs = docs + ?, bytes = bytes + ? WHERE sub = ?'),
      setBoxKey: p('UPDATE accounts SET box_key = ? WHERE sub = ?'),
      bumpIndexRev: p('UPDATE accounts SET index_rev = index_rev + 1 WHERE sub = ? RETURNING index_rev'),
      getEntry: p('SELECT rev, ct FROM index_entries WHERE sub = ? AND entry_id = ?'),
      putEntry: p(`INSERT INTO index_entries (sub, entry_id, rev, ct, updated_at) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(sub, entry_id) DO UPDATE SET rev = excluded.rev, ct = excluded.ct, updated_at = excluded.updated_at`),
      entriesSince: p('SELECT entry_id, rev, ct FROM index_entries WHERE sub = ? AND rev > ? ORDER BY rev'),
      countEntries: p('SELECT COUNT(*) AS n FROM index_entries WHERE sub = ? AND ct IS NOT NULL'),
      inboxPut: p('INSERT INTO inbox (sub, sender, ct, created_at, doc_id, from_key) VALUES (?, ?, ?, ?, ?, ?) RETURNING id'),
      inboxList: p('SELECT id, sender, ct, created_at, doc_id, from_key FROM inbox WHERE sub = ? ORDER BY id LIMIT 500'),
      inboxCount: p('SELECT COUNT(*) AS n FROM inbox WHERE sub = ?'),
      inboxCountFrom: p('SELECT COUNT(*) AS n FROM inbox WHERE sub = ? AND sender = ?'),
      inboxDelete: p('DELETE FROM inbox WHERE sub = ? AND id = ?'),
      inboxDeleteFrom: p('DELETE FROM inbox WHERE sub = ? AND sender = ?'),
      blockPut: p('INSERT OR IGNORE INTO blocks (sub, blocked, created_at) VALUES (?, ?, ?)'),
      blockDel: p('DELETE FROM blocks WHERE sub = ? AND blocked = ?'),
      blockHas: p('SELECT 1 AS x FROM blocks WHERE sub = ? AND blocked = ?'),
      blockList: p('SELECT blocked, created_at FROM blocks WHERE sub = ? ORDER BY created_at LIMIT 1000'),
      // limits
      limitPut: p('INSERT INTO limits (name, key, a, b) VALUES (?, ?, ?, ?) ON CONFLICT(name, key) DO UPDATE SET a = excluded.a, b = excluded.b'),
      limitDel: p('DELETE FROM limits WHERE name = ? AND key = ?'),
      limitAll: p('SELECT key, a, b FROM limits WHERE name = ?'),
      limitClear: p('DELETE FROM limits WHERE name = ?'),
      totals: p(`SELECT COUNT(*) AS docs, COALESCE(SUM(bytes), 0) AS bytes, COALESCE(SUM(version_count), 0) AS versions,
        COALESCE(SUM(version_bytes), 0) AS version_bytes, COALESCE(SUM(blob_count), 0) AS blobs, COALESCE(SUM(blob_bytes), 0) AS blob_bytes FROM docs`),
    };
  }

  /** Runs fn in one transaction (nested calls join the outer one). */
  tx<T>(fn: () => T): T {
    if (this.txDepth > 0) return fn();
    this.st.begin.run();
    this.txDepth++;
    try {
      const r = fn();
      this.txDepth--;
      this.st.commit.run();
      return r;
    } catch (e) {
      this.txDepth--;
      this.st.rollback.run();
      throw e;
    }
  }

  getDoc(id: string): DocRow | undefined {
    const r = this.st.getDoc.get(id) as Record<string, unknown> | undefined;
    if (!r) return undefined;
    const o = { ...r } as Record<string, unknown>;
    for (const k of Object.keys(o)) if (o[k] instanceof Uint8Array) o[k] = u8(o[k]);
    return o as unknown as DocRow;
  }

  createDoc(id: string, owner: string | null, verifyKey: Uint8Array, readHash: Uint8Array, genesis: Uint8Array, zero: Uint8Array): boolean {
    try {
      this.tx(() => {
        this.st.insertDoc.run(id, owner, verifyKey, readHash, Date.now(), genesis, genesis, zero);
        if (owner) this.usage(owner, 1, 0);
      });
      return true;
    } catch (e) {
      if (String((e as Error).message).includes('UNIQUE')) return false;
      throw e;
    }
  }

  deleteDoc(doc: DocRow) {
    this.tx(() => {
      this.st.deleteDoc.run(doc.id);
      if (doc.owner) this.usage(doc.owner, -1, -(doc.bytes + doc.version_bytes + doc.blob_bytes));
    });
    fs.rmSync(path.join(this.blobDir, doc.id), { recursive: true, force: true });
  }

  countDocs(): number {
    return (this.st.countDocs.get() as { n: number }).n;
  }

  /** Account usage: +docs, +bytes. */
  usage(owner: string, docs: number, bytes: number) {
    this.st.ensureAccount.run(owner, Date.now());
    this.st.accountUsage.run(docs, bytes, owner);
  }

  hasBody(docId: string, bodyHash: Uint8Array): number | undefined {
    return (this.st.hasBody.get(docId, bodyHash) as { seq: number } | undefined)?.seq;
  }

  /** Chain hash at `seq` (undefined when not known any more). */
  chainAt(doc: DocRow, seq: number): Uint8Array | undefined {
    if (seq === doc.head_seq) return doc.head_hash;
    if (seq === doc.epoch_seq) return doc.epoch_hash;
    if (seq < doc.epoch_seq || seq > doc.head_seq) return undefined;
    return u8((this.st.chainAt.get(doc.id, seq) as { hash: Uint8Array } | undefined)?.hash) ?? undefined;
  }

  /** Appends one entry with its chain hash. Returns its sequence number. */
  appendEntry(
    doc: DocRow,
    e: { kind: number; baseSeq: number; baseHash: Uint8Array; bodyHash: Uint8Array; sig: Uint8Array; body: Uint8Array; signer?: Uint8Array },
    hash: Uint8Array,
    extra?: () => void,
  ): number {
    const seq = doc.head_seq + 1;
    this.tx(() => {
      this.st.insertLog.run(doc.id, seq, e.kind, e.baseSeq, e.baseHash, e.bodyHash, e.sig, hash, e.body, e.signer ?? EMPTY);
      this.st.bumpHead.run(seq, hash, e.body.length, doc.id);
      if (doc.owner) this.usage(doc.owner, 0, e.body.length);
      extra?.();
    });
    doc.head_seq = seq;
    doc.head_hash = hash;
    doc.bytes += e.body.length;
    return seq;
  }

  *entriesAfter(
    docId: string,
    seq: number,
  ): Generator<{ seq: number; kind: number; baseSeq: number; baseHash: Uint8Array; body: Uint8Array; sig: Uint8Array; signer: Uint8Array }> {
    for (const r of this.st.entriesAfter.iterate(docId, seq) as Iterable<Record<string, unknown>>) {
      yield {
        seq: r.seq as number,
        kind: r.kind as number,
        baseSeq: r.base_seq as number,
        baseHash: u8(r.base_hash)!,
        body: u8(r.body)!,
        sig: u8(r.sig)!,
        signer: u8(r.signer) ?? EMPTY,
      };
    }
  }

  /** Old name of entriesAfter (only entries that still have a body). */
  updatesAfter(docId: string, seq: number) {
    return this.entriesAfter(docId, seq);
  }

  /**
   * Appends an entry the way the relay does, without any check. For tests
   * that play a hostile or broken server (forged entries).
   */
  appendUpdate(doc: DocRow, baseSeq: number, ct: Uint8Array, sig: Uint8Array, bodyHash: Uint8Array, kind = 0): number {
    const sha = (b: Uint8Array) => new Uint8Array(crypto.createHash('sha256').update(b).digest());
    const baseHash = this.chainAt(doc, baseSeq) ?? new Uint8Array(32);
    const seq = doc.head_seq + 1;
    const hash = sha(chainLinkInput(doc.head_hash, seq, kind, baseSeq, baseHash, bodyHash, sig));
    return this.appendEntry(doc, { kind, baseSeq, baseHash, bodyHash, sig, body: ct }, hash);
  }

  /** Entry headers with from < seq <= to (bodies may be gone). */
  headersBetween(docId: string, from: number, to: number, limit = 1_000_000_000) {
    return (this.st.headersBetween.all(docId, from, to, limit) as Record<string, unknown>[]).map((r) => ({
      seq: r.seq as number,
      kind: r.kind as number,
      baseSeq: r.base_seq as number,
      baseHash: u8(r.base_hash)!,
      bodyHash: u8(r.body_hash)!,
      sig: u8(r.sig)!,
      signer: u8(r.signer) ?? EMPTY,
    }));
  }

  logEntries(docId: string): number {
    return (this.st.logCount.get(docId) as { n: number }).n;
  }

  /** Stores a snapshot in chunks and drops the bodies of log entries it covers. */
  compact(
    doc: DocRow,
    s: {
      epoch: number;
      uptoSeq: number;
      chainHash: Uint8Array;
      versionHead: Uint8Array;
      digest: Uint8Array;
      ct: Uint8Array;
      sig: Uint8Array;
      ctHash: Uint8Array;
      signer?: Uint8Array;
    },
    keepHeaders = 0,
  ): number {
    const gen = crypto.randomBytes(9).toString('base64url');
    return this.tx(() => {
      for (let i = 0, k = 0; i < s.ct.length || k === 0; i += SNAP_CHUNK, k++) {
        this.st.putChunk.run(doc.id, gen, k, s.ct.subarray(i, Math.min(s.ct.length, i + SNAP_CHUNK)));
      }
      this.st.dropOtherChunks.run(doc.id, gen);
      this.st.dropBodies.run(doc.id, s.uptoSeq);
      if (keepHeaders > 0) this.st.pruneHeaders.run(doc.id, s.uptoSeq - keepHeaders);
      const log = (this.st.logBytes.get(doc.id) as { n: number }).n;
      const bytes = log + s.ct.length;
      this.st.setSnap.run(s.uptoSeq, s.epoch, s.chainHash, s.versionHead, s.digest, s.sig, s.ctHash, s.ct.length, gen, bytes, s.signer ?? EMPTY, doc.id);
      if (doc.owner) this.usage(doc.owner, 0, bytes - doc.bytes);
      Object.assign(doc, {
        snap_seq: s.uptoSeq,
        snap_epoch: s.epoch,
        snap_chain: s.chainHash,
        snap_vhead: s.versionHead,
        snap_digest: s.digest,
        snap_sig: s.sig,
        snap_hash: s.ctHash,
        snap_size: s.ct.length,
        snap_gen: gen,
        snap_signer: s.signer ?? EMPTY,
        bytes,
      });
      return bytes;
    });
  }

  snapshotCt(doc: DocRow): Uint8Array | null {
    if (!doc.snap_gen) return null;
    const parts = (this.st.getChunks.all(doc.id, doc.snap_gen) as { data: Uint8Array }[]).map((r) => u8(r.data)!);
    const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let o = 0;
    for (const p of parts) {
      out.set(p, o);
      o += p.length;
    }
    return out;
  }

  versionHeadAt(docId: string, seq: number): Uint8Array | null {
    const r = this.st.versionHeadAt.get(docId, seq) as { record: Uint8Array } | undefined;
    return r ? u8(r.record) : null;
  }

  hasVersion(docId: string, id: string): boolean {
    return !!this.st.hasVersion.get(docId, id);
  }

  addVersion(
    doc: DocRow,
    v: {
      id: string;
      seq: number;
      baseSeq: number;
      baseHash: Uint8Array;
      record: Uint8Array;
      meta: Uint8Array;
      state: Uint8Array;
      sig: Uint8Array;
      versionHash: Uint8Array;
      blobs: string[];
      signer?: Uint8Array;
    },
  ): number {
    const createdAt = Date.now();
    this.st.insertVersion.run(doc.id, v.id, v.seq, doc.epoch, v.baseSeq, v.baseHash, v.record, createdAt, v.meta, v.state, v.sig, v.signer ?? EMPTY);
    this.st.bumpVersions.run(v.meta.length + v.state.length, v.versionHash, doc.id);
    for (const b of v.blobs) this.st.addVersionBlob.run(doc.id, b);
    if (doc.owner) this.usage(doc.owner, 0, v.meta.length + v.state.length);
    doc.version_count++;
    doc.version_bytes += v.meta.length + v.state.length;
    doc.version_head = v.versionHash;
    return createdAt;
  }

  private versionRow(r: Record<string, unknown>): VersionRow {
    return {
      id: r.id as string,
      createdAt: r.created_at as number,
      size: r.size as number,
      seq: r.seq as number,
      epoch: r.epoch as number,
      baseSeq: r.base_seq as number,
      baseHash: u8(r.base_hash)!,
      record: u8(r.record)!,
      meta: u8(r.meta_ct)!,
      sig: u8(r.sig)!,
      signer: u8(r.signer) ?? EMPTY,
    };
  }

  listVersions(docId: string): VersionRow[] {
    return (this.st.listVersions.all(docId) as Record<string, unknown>[]).map((r) => this.versionRow(r));
  }

  getVersion(docId: string, id: string): (VersionRow & { state: Uint8Array }) | undefined {
    const r = this.st.getVersion.get(docId, id) as Record<string, unknown> | undefined;
    if (!r) return undefined;
    return { ...this.versionRow(r), state: u8(r.state_ct)! };
  }

  versionBlobIds(docId: string): Set<string> {
    return new Set((this.st.versionBlobs.all(docId) as { blob_id: string }[]).map((r) => r.blob_id));
  }

  getWrap(docId: string, slot: string): WrapRow | undefined {
    const r = this.st.getWrap.get(docId, slot) as Record<string, unknown> | undefined;
    if (!r) return undefined;
    return {
      doc_id: r.doc_id as string,
      slot: r.slot as string,
      salt: u8(r.salt)!,
      params: r.params as string,
      auth_hash: u8(r.auth_hash)!,
      wrapped: u8(r.wrapped)!,
    };
  }

  countWraps(docId: string): number {
    return (this.st.countWraps.get(docId) as { n: number }).n;
  }

  putWrap(w: WrapRow) {
    this.st.putWrap.run(w.doc_id, w.slot, w.salt, w.params, w.auth_hash, w.wrapped, Date.now());
  }

  deleteWrap(docId: string, slot: string): boolean {
    return Number(this.st.deleteWrap.run(docId, slot).changes) > 0;
  }

  setMeta(doc: DocRow, rev: number, ct: Uint8Array, sig: Uint8Array, signer: Uint8Array = EMPTY) {
    this.st.setMeta.run(rev, doc.epoch, ct, sig, signer, doc.id);
    doc.meta_rev = rev;
    doc.meta_epoch = doc.epoch;
    doc.meta_ct = ct;
    doc.meta_sig = sig;
    doc.meta_signer = signer;
  }

  // -------------------------------------------------------------------------
  // members, member list changes, link records (protocol 3)

  /** Current members: base64url key -> role. */
  members(docId: string): Map<string, string> {
    const m = new Map<string, string>();
    for (const r of this.st.membersOf.all(docId) as { key: Uint8Array; role: string }[]) m.set(b64u(u8(r.key)!), r.role);
    return m;
  }

  /** Stores a member list change (the log entry itself goes through appendEntry). */
  saveRoster(doc: DocRow, rev: number, row: RosterRow, owner: Uint8Array, members: [Uint8Array, string][]) {
    this.tx(() => {
      this.st.insertRoster.run(doc.id, rev, row.seq, row.epoch, row.baseSeq, row.baseHash, row.body, row.sig, row.signer);
      this.st.clearMembers.run(doc.id);
      for (const [k, r] of members) this.st.insertMember.run(doc.id, k, r);
      this.st.setRosterHead.run(owner, rev, doc.id);
    });
    doc.owner_key = owner;
    doc.roster_rev = rev;
  }

  rosterEntries(docId: string): RosterRow[] {
    return (this.st.rostersOf.all(docId) as Record<string, unknown>[]).map((r) => ({
      seq: r.seq as number,
      epoch: r.epoch as number,
      baseSeq: r.base_seq as number,
      baseHash: u8(r.base_hash)!,
      body: u8(r.body)!,
      sig: u8(r.sig)!,
      signer: u8(r.signer) ?? EMPTY,
    }));
  }

  getLink(docId: string, id: string): LinkRow | undefined {
    const r = this.st.getLink.get(docId, id) as Record<string, unknown> | undefined;
    return r ? ({ ...r, secret_hash: u8(r.secret_hash)! } as unknown as LinkRow) : undefined;
  }

  listLinks(docId: string): LinkRow[] {
    return (this.st.listLinks.all(docId) as Record<string, unknown>[]).map((r) => ({ ...r, secret_hash: u8(r.secret_hash)! }) as unknown as LinkRow);
  }

  countLinks(docId: string): number {
    return (this.st.countLinks.get(docId) as { n: number }).n;
  }

  putLink(docId: string, id: string, secretHash: Uint8Array, role: string, expiresAt: number) {
    this.st.putLink.run(docId, id, secretHash, role, expiresAt, Date.now());
  }

  revokeLink(docId: string, id: string): boolean {
    return Number(this.st.revokeLink.run(docId, id).changes) > 0;
  }

  setPolicy(doc: DocRow, policy: string) {
    this.st.setPolicy.run(policy, doc.id);
    doc.link_policy = policy;
  }

  epochsAfter(doc: DocRow, seq: number): EpochRow[] {
    return (this.st.epochsFrom.all(doc.id, seq, doc.epoch) as Record<string, unknown>[]).map((r) => ({
      epoch: r.epoch as number,
      startSeq: r.start_seq as number,
      prevHead: u8(r.prev_head)!,
      verifyKey: u8(r.verify_key)!,
      prevVerifyKey: u8(r.prev_verify_key)!,
      readHash: u8(r.read_hash)!,
      keyHistory: u8(r.key_history)!,
      sigOld: u8(r.sig_old)!,
      sigNew: u8(r.sig_new)!,
      authSigner: u8(r.auth_signer) ?? EMPTY,
      authSig: u8(r.auth_sig) ?? EMPTY,
    }));
  }

  /** Starts a new key epoch: new keys, the snapshot at startSeq, no password links, new meta. */
  rotate(
    doc: DocRow,
    e: EpochRow & { epochHash: Uint8Array },
    snap: Parameters<Store['compact']>[1],
    meta: { rev: number; ct: Uint8Array; sig: Uint8Array } | null,
  ) {
    this.tx(() => {
      this.st.insertEpoch.run(doc.id, e.epoch, e.startSeq, e.prevHead, e.verifyKey, e.prevVerifyKey, e.readHash, e.keyHistory, e.sigOld, e.sigNew, e.authSigner, e.authSig);
      this.st.setEpoch.run(e.epoch, e.startSeq, e.epochHash, e.epochHash, e.verifyKey, e.readHash, doc.id);
      Object.assign(doc, {
        epoch: e.epoch,
        epoch_seq: e.startSeq,
        epoch_hash: e.epochHash,
        head_hash: e.epochHash,
        verify_key: e.verifyKey,
        read_hash: e.readHash,
      });
      this.compact(doc, snap);
      this.st.deleteWraps.run(doc.id);
      if (meta) this.setMeta(doc, meta.rev, meta.ct, meta.sig);
      else {
        // the old record is encrypted with the old key: drop it, keep rev so it can only grow
        this.st.setMeta.run(doc.meta_rev, e.epoch, null, null, EMPTY, doc.id);
        doc.meta_ct = null;
        doc.meta_sig = null;
      }
    });
  }

  // -------------------------------------------------------------------------
  // blobs (metadata here, bytes in files under blobDir)

  blobPath(docId: string, id: string) {
    return path.join(this.blobDir, docId, id);
  }

  getBlob(docId: string, id: string): { size: number; created_at: number } | undefined {
    return this.st.getBlob.get(docId, id) as { size: number; created_at: number } | undefined;
  }

  addBlob(doc: DocRow, id: string, size: number) {
    this.tx(() => {
      this.st.insertBlob.run(doc.id, id, size, Date.now());
      this.st.bumpBlobs.run(size, 1, doc.id);
      if (doc.owner) this.usage(doc.owner, 0, size);
    });
    doc.blob_bytes += size;
    doc.blob_count++;
  }

  listBlobs(docId: string): { id: string; size: number; created_at: number }[] {
    return this.st.listBlobs.all(docId) as { id: string; size: number; created_at: number }[];
  }

  deleteBlob(doc: DocRow, id: string, size: number) {
    this.tx(() => {
      this.st.deleteBlob.run(doc.id, id);
      this.st.bumpBlobs.run(-size, -1, doc.id);
      if (doc.owner) this.usage(doc.owner, 0, -size);
    });
    doc.blob_bytes -= size;
    doc.blob_count--;
    fs.rmSync(this.blobPath(doc.id, id), { force: true });
  }

  // -------------------------------------------------------------------------
  // accounts

  account(sub: string): { sub: string; docs: number; bytes: number; box_key: Uint8Array | null; index_rev: number } {
    this.st.ensureAccount.run(sub, Date.now());
    const r = this.st.getAccount.get(sub) as Record<string, unknown>;
    return { sub, docs: r.docs as number, bytes: r.bytes as number, box_key: u8(r.box_key), index_rev: r.index_rev as number };
  }

  setBoxKey(sub: string, key: Uint8Array) {
    this.st.ensureAccount.run(sub, Date.now());
    this.st.setBoxKey.run(key, sub);
  }

  getEntry(sub: string, entryId: string): { rev: number; ct: Uint8Array | null } | undefined {
    const r = this.st.getEntry.get(sub, entryId) as { rev: number; ct: Uint8Array | null } | undefined;
    return r ? { rev: r.rev, ct: u8(r.ct) } : undefined;
  }

  /** Writes (ct) or deletes (null) an index entry; returns its new rev. */
  putEntry(sub: string, entryId: string, ct: Uint8Array | null): number {
    return this.tx(() => {
      this.st.ensureAccount.run(sub, Date.now());
      const rev = (this.st.bumpIndexRev.get(sub) as { index_rev: number }).index_rev;
      this.st.putEntry.run(sub, entryId, rev, ct, Date.now());
      return rev;
    });
  }

  entriesSince(sub: string, rev: number) {
    return (this.st.entriesSince.all(sub, rev) as Record<string, unknown>[]).map((r) => ({
      id: r.entry_id as string,
      rev: r.rev as number,
      ct: u8(r.ct),
    }));
  }

  countEntries(sub: string): number {
    return (this.st.countEntries.get(sub) as { n: number }).n;
  }

  /** The account row if it exists (never creates one: lookups of unknown ids must not fill the table). */
  accountIfExists(sub: string): { sub: string; box_key: Uint8Array | null } | null {
    const r = this.st.getAccount.get(sub) as Record<string, unknown> | undefined;
    return r ? { sub, box_key: u8(r.box_key) } : null;
  }

  inboxPut(sub: string, sender: string, ct: Uint8Array, docId = '', fromKey: Uint8Array = EMPTY): number {
    return (this.st.inboxPut.get(sub, sender, ct, Date.now(), docId, fromKey) as { id: number }).id;
  }

  inboxList(sub: string) {
    return (this.st.inboxList.all(sub) as Record<string, unknown>[]).map((r) => ({
      id: r.id as number,
      from: r.sender as string,
      ct: u8(r.ct)!,
      createdAt: r.created_at as number,
      docId: (r.doc_id as string) || '',
      fromKey: u8(r.from_key) ?? EMPTY,
    }));
  }

  inboxCount(sub: string): number {
    return (this.st.inboxCount.get(sub) as { n: number }).n;
  }

  inboxCountFrom(sub: string, sender: string): number {
    return (this.st.inboxCountFrom.get(sub, sender) as { n: number }).n;
  }

  /** `sub` blocks `blocked`: no new messages from it, the waiting ones are deleted. */
  block(sub: string, blocked: string) {
    this.tx(() => {
      this.st.blockPut.run(sub, blocked, Date.now());
      this.st.inboxDeleteFrom.run(sub, blocked);
    });
  }

  unblock(sub: string, blocked: string): boolean {
    return Number(this.st.blockDel.run(sub, blocked).changes) > 0;
  }

  isBlocked(sub: string, sender: string): boolean {
    return !!this.st.blockHas.get(sub, sender);
  }

  blocks(sub: string): { sub: string; createdAt: number }[] {
    return (this.st.blockList.all(sub) as Record<string, unknown>[]).map((r) => ({ sub: r.blocked as string, createdAt: r.created_at as number }));
  }

  inboxDelete(sub: string, id: number): boolean {
    return Number(this.st.inboxDelete.run(sub, id).changes) > 0;
  }

  // -------------------------------------------------------------------------
  // persistent rate limits

  limitPut(name: string, key: string, a: number, b: number) {
    this.st.limitPut.run(name, key, a, b);
  }

  limitDel(name: string, key: string) {
    this.st.limitDel.run(name, key);
  }

  limitAll(name: string): { key: string; a: number; b: number }[] {
    return this.st.limitAll.all(name) as { key: string; a: number; b: number }[];
  }

  limitReplace(name: string, rows: Iterable<[string, number, number]>) {
    this.tx(() => {
      this.st.limitClear.run(name);
      for (const [k, a, b] of rows) this.st.limitPut.run(name, k, a, b);
    });
  }

  totals() {
    return this.st.totals.get() as { docs: number; bytes: number; versions: number; version_bytes: number; blobs: number; blob_bytes: number };
  }

  checkpoint() {
    this.db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  /** Gives free pages back to the file system (auto_vacuum = INCREMENTAL). */
  vacuum(pages = 0) {
    this.db.exec(`PRAGMA incremental_vacuum${pages > 0 ? `(${pages})` : ''}`);
  }

  freePages(): number {
    return (this.db.prepare('PRAGMA freelist_count').get() as { freelist_count: number }).freelist_count;
  }

  /** Online backup to a single file (consistent copy while the server runs). */
  backupTo(file: string) {
    if (fs.existsSync(file)) throw new Error('backup file exists');
    this.db.prepare('VACUUM INTO ?').run(file);
  }

  ping(): boolean {
    return (this.db.prepare('SELECT 1 AS x').get() as { x: number }).x === 1;
  }

  close() {
    try {
      this.checkpoint();
    } catch {
      /* ignore */
    }
    this.db.close();
  }
}

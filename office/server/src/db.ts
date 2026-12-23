// SQLite store (node:sqlite). Holds only ciphertext, signatures, hashes and
// public keys. Never plaintext, never a document key.

import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync, type StatementSync } from 'node:sqlite';

export interface DocRow {
  id: string;
  verify_key: Uint8Array;
  read_hash: Uint8Array;
  created_at: number;
  head_seq: number;
  snap_seq: number;
  snap_ct: Uint8Array | null;
  snap_sig: Uint8Array | null;
  bytes: number;
  version_bytes: number;
  version_count: number;
}

export interface WrapRow {
  doc_id: string;
  slot: string;
  salt: Uint8Array;
  params: string;
  auth_hash: Uint8Array;
  wrapped: Uint8Array;
}

const SCHEMA = `
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA foreign_keys = ON;
CREATE TABLE IF NOT EXISTS docs (
  id TEXT PRIMARY KEY,
  verify_key BLOB NOT NULL,
  read_hash BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  head_seq INTEGER NOT NULL DEFAULT 0,
  snap_seq INTEGER NOT NULL DEFAULT 0,
  snap_ct BLOB,
  snap_sig BLOB,
  bytes INTEGER NOT NULL DEFAULT 0,
  version_bytes INTEGER NOT NULL DEFAULT 0,
  version_count INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS updates (
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  seq INTEGER NOT NULL,
  base_seq INTEGER NOT NULL,
  ct BLOB NOT NULL,
  sig BLOB NOT NULL,
  hash BLOB NOT NULL,
  PRIMARY KEY (doc_id, seq)
) WITHOUT ROWID;
CREATE UNIQUE INDEX IF NOT EXISTS updates_hash ON updates(doc_id, hash);
CREATE TABLE IF NOT EXISTS versions (
  id TEXT PRIMARY KEY,
  doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  meta_ct BLOB NOT NULL,
  state_ct BLOB NOT NULL,
  sig BLOB NOT NULL
);
CREATE INDEX IF NOT EXISTS versions_doc ON versions(doc_id, created_at);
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
`;

const u8 = (v: unknown) => (v instanceof Uint8Array ? new Uint8Array(v.buffer, v.byteOffset, v.byteLength) : (v as null));

export class Store {
  readonly db: DatabaseSync;
  readonly file: string;
  private st: Record<string, StatementSync>;

  constructor(dataDir: string) {
    fs.mkdirSync(dataDir, { recursive: true });
    this.file = path.join(dataDir, 'office.sqlite');
    this.db = new DatabaseSync(this.file);
    this.db.exec(SCHEMA);
    const p = (sql: string) => this.db.prepare(sql);
    this.st = {
      getDoc: p('SELECT * FROM docs WHERE id = ?'),
      insertDoc: p('INSERT INTO docs (id, verify_key, read_hash, created_at) VALUES (?, ?, ?, ?)'),
      insertUpdate: p('INSERT INTO updates (doc_id, seq, base_seq, ct, sig, hash) VALUES (?, ?, ?, ?, ?, ?)'),
      bumpHead: p('UPDATE docs SET head_seq = ?, bytes = bytes + ? WHERE id = ?'),
      hasHash: p('SELECT seq FROM updates WHERE doc_id = ? AND hash = ?'),
      updatesAfter: p('SELECT seq, base_seq, ct, sig FROM updates WHERE doc_id = ? AND seq > ? ORDER BY seq'),
      deleteUpTo: p('DELETE FROM updates WHERE doc_id = ? AND seq <= ?'),
      logBytes: p('SELECT COALESCE(SUM(LENGTH(ct)), 0) AS n FROM updates WHERE doc_id = ?'),
      setSnap: p('UPDATE docs SET snap_seq = ?, snap_ct = ?, snap_sig = ?, bytes = ? WHERE id = ?'),
      insertVersion: p('INSERT INTO versions (id, doc_id, created_at, meta_ct, state_ct, sig) VALUES (?, ?, ?, ?, ?, ?)'),
      bumpVersions: p('UPDATE docs SET version_count = version_count + 1, version_bytes = version_bytes + ? WHERE id = ?'),
      listVersions: p('SELECT id, created_at, LENGTH(state_ct) AS size, meta_ct FROM versions WHERE doc_id = ? ORDER BY created_at, id'),
      getVersion: p('SELECT id, meta_ct, state_ct, sig FROM versions WHERE doc_id = ? AND id = ?'),
      getWrap: p('SELECT * FROM wraps WHERE doc_id = ? AND slot = ?'),
      countWraps: p('SELECT COUNT(*) AS n FROM wraps WHERE doc_id = ?'),
      putWrap: p(`INSERT INTO wraps (doc_id, slot, salt, params, auth_hash, wrapped, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(doc_id, slot) DO UPDATE SET salt = excluded.salt, params = excluded.params,
        auth_hash = excluded.auth_hash, wrapped = excluded.wrapped, created_at = excluded.created_at`),
      deleteWrap: p('DELETE FROM wraps WHERE doc_id = ? AND slot = ?'),
    };
  }

  getDoc(id: string): DocRow | undefined {
    const r = this.st.getDoc.get(id) as Record<string, unknown> | undefined;
    if (!r) return undefined;
    return {
      ...(r as unknown as DocRow),
      verify_key: u8(r.verify_key)!,
      read_hash: u8(r.read_hash)!,
      snap_ct: u8(r.snap_ct),
      snap_sig: u8(r.snap_sig),
    };
  }

  createDoc(id: string, verifyKey: Uint8Array, readHash: Uint8Array): boolean {
    try {
      this.st.insertDoc.run(id, verifyKey, readHash, Date.now());
      return true;
    } catch (e) {
      if (String((e as Error).message).includes('UNIQUE')) return false;
      throw e;
    }
  }

  hasHash(docId: string, hash: Uint8Array): number | undefined {
    const r = this.st.hasHash.get(docId, hash) as { seq: number } | undefined;
    return r?.seq;
  }

  /** Appends one entry. Returns its sequence number. */
  appendUpdate(doc: DocRow, baseSeq: number, ct: Uint8Array, sig: Uint8Array, hash: Uint8Array): number {
    const seq = doc.head_seq + 1;
    this.db.exec('BEGIN IMMEDIATE');
    try {
      this.st.insertUpdate.run(doc.id, seq, baseSeq, ct, sig, hash);
      this.st.bumpHead.run(seq, ct.length, doc.id);
      this.db.exec('COMMIT');
    } catch (e) {
      this.db.exec('ROLLBACK');
      throw e;
    }
    doc.head_seq = seq;
    doc.bytes += ct.length;
    return seq;
  }

  *updatesAfter(docId: string, seq: number): Generator<{ seq: number; baseSeq: number; ct: Uint8Array; sig: Uint8Array }> {
    for (const r of this.st.updatesAfter.iterate(docId, seq) as Iterable<Record<string, unknown>>) {
      yield { seq: r.seq as number, baseSeq: r.base_seq as number, ct: u8(r.ct)!, sig: u8(r.sig)! };
    }
  }

  /** Replaces log entries with seq <= uptoSeq by the snapshot. Returns new doc bytes. */
  compact(doc: DocRow, uptoSeq: number, ct: Uint8Array, sig: Uint8Array): number {
    this.db.exec('BEGIN IMMEDIATE');
    try {
      this.st.deleteUpTo.run(doc.id, uptoSeq);
      const log = (this.st.logBytes.get(doc.id) as { n: number }).n;
      const bytes = log + ct.length;
      this.st.setSnap.run(uptoSeq, ct, sig, bytes, doc.id);
      this.db.exec('COMMIT');
      doc.snap_seq = uptoSeq;
      doc.snap_ct = ct;
      doc.snap_sig = sig;
      doc.bytes = bytes;
      return bytes;
    } catch (e) {
      this.db.exec('ROLLBACK');
      throw e;
    }
  }

  addVersion(doc: DocRow, id: string, meta: Uint8Array, state: Uint8Array, sig: Uint8Array): number {
    const createdAt = Date.now();
    this.db.exec('BEGIN IMMEDIATE');
    try {
      this.st.insertVersion.run(id, doc.id, createdAt, meta, state, sig);
      this.st.bumpVersions.run(meta.length + state.length, doc.id);
      this.db.exec('COMMIT');
    } catch (e) {
      this.db.exec('ROLLBACK');
      throw e;
    }
    doc.version_count++;
    doc.version_bytes += meta.length + state.length;
    return createdAt;
  }

  listVersions(docId: string) {
    return (this.st.listVersions.all(docId) as Record<string, unknown>[]).map((r) => ({
      id: r.id as string,
      createdAt: r.created_at as number,
      size: r.size as number,
      meta: u8(r.meta_ct)!,
    }));
  }

  getVersion(docId: string, id: string) {
    const r = this.st.getVersion.get(docId, id) as Record<string, unknown> | undefined;
    if (!r) return undefined;
    return { id: r.id as string, meta: u8(r.meta_ct)!, state: u8(r.state_ct)!, sig: u8(r.sig)! };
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

  checkpoint() {
    this.db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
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

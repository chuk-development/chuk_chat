// Wire protocol between @office/sync and @office/server.
// One WebSocket per document, binary frames only. No dependencies: the server
// imports this file too.
//
// Frame = [type: u8] then fields. Field encodings:
//   uint  = unsigned LEB128 varint (up to 2^53 - 1)
//   bytes = uint length, then raw bytes
//   str   = bytes of UTF-8
//   bool  = one byte 0/1

export const PROTOCOL_VERSION = 4;
/**
 * Protocol versions this code speaks (both ends refuse others with `bad_proto`).
 * 4 (2026-12-23, security fixes): ROTATE and EPOCH carry the owner's
 * signature (authSigner, authSig); awareness frames are signed inside the
 * ciphertext. Stored documents of protocol 3 stay readable.
 */
export const SUPPORTED_PROTOCOLS: readonly number[] = [4];

export const C = {
  HELLO: 0x01, // proto:uint, docId:str, readToken:bytes, sinceSeq:uint, sinceHash:bytes (empty = unknown), auth:bytes (credential, empty = none)
  UPDATE: 0x02, // req:uint, baseSeq:uint, baseHash:bytes, ct:bytes, sig:bytes, signer:bytes (empty = doc sign key)
  AWARENESS: 0x03, // ct:bytes
  SNAPSHOT: 0x04, // req, uptoSeq, chainHash, versionHead, digest, ct, sig (fragmented when large)
  VERSION_CREATE: 0x05, // req, baseSeq, baseHash, record, meta, state, sig, n * blobId:str
  VERSION_LIST: 0x06, // req:uint
  VERSION_GET: 0x07, // req:uint, id:str
  META_SET: 0x08, // req:uint, rev:uint, ct:bytes, sig:bytes
  ROTATE: 0x09, // key rotation: see ClientMsg 'rotate' (fragmented when large)
  ROSTER: 0x0a, // req, baseSeq, baseHash, body, sig, signer: a member list change (log entry kind 2)
  HEADERS_GET: 0x0b, // req, from, to: entry headers (who wrote what) in (from, to]
} as const;

export const S = {
  WELCOME: 0x41, // see ServerMsg 'welcome'
  SNAPSHOT_DATA: 0x42, // epoch, uptoSeq, chainHash, versionHead, digest, ct, sig (fragmented when large)
  UPDATES: 0x43, // n * (seq, kind, baseSeq, baseHash, body, sig) — history batches and live relay
  SYNC_DONE: 0x44, // headSeq:uint, headHash:bytes
  ACK: 0x45, // req:uint, seq:uint
  AWARENESS: 0x46, // ct:bytes
  PEER_JOINED: 0x47, // (empty) ask peers to resend their awareness
  VERSION_CREATED: 0x48, // req, id, seq, createdAt
  VERSION_LIST: 0x49, // req, n * VersionEntry
  VERSION_DATA: 0x4a, // req, VersionEntry fields, state
  EPOCH: 0x4b, // key epoch record (after a rotation)
  CHAIN_PROOF: 0x4c, // n * (seq, kind, baseSeq, baseHash, bodyHash, sig): headers of compacted entries
  SNAPSHOT_NOTICE: 0x4d, // epoch, uptoSeq, chainHash, versionHead, digest, ctHash, sig
  META: 0x4e, // rev, epoch, ct, sig
  ERROR: 0x4f, // req:uint (0 = not tied to a request), code:str, message:str
  ROSTERS: 0x50, // n * (seq, epoch, baseSeq, baseHash, body, sig, signer): every member list change, sent on join
  HEADERS: 0x51, // req, n * EntryHeader
} as const;

/** Fragment of a larger frame (both directions): id:uint, index:uint, count:uint, data:bytes. */
export const FRAG = 0x7f;

export type ErrorCode =
  | 'bad_message'
  | 'bad_proto'
  | 'not_found'
  | 'forbidden'
  | 'bad_signature'
  | 'duplicate'
  | 'too_large'
  | 'doc_too_large'
  | 'quota_exceeded'
  | 'rate_limited'
  | 'not_ready'
  | 'conflict'
  | 'chain_mismatch'
  | 'stale_base'
  | 'rotated'
  | 'forbidden'
  | 'access_revoked'
  | 'link_expired'
  | 'internal';

const te = new TextEncoder();
const td = new TextDecoder();

export class Writer {
  private buf: Uint8Array<ArrayBuffer>;
  private pos = 0;
  constructor(size = 64) {
    this.buf = new Uint8Array(size);
  }
  private ensure(n: number) {
    if (this.pos + n <= this.buf.length) return;
    let s = this.buf.length * 2;
    while (s < this.pos + n) s *= 2;
    const b = new Uint8Array(s);
    b.set(this.buf.subarray(0, this.pos));
    this.buf = b;
  }
  u8(v: number) {
    this.ensure(1);
    this.buf[this.pos++] = v & 255;
    return this;
  }
  uint(v: number) {
    if (!Number.isSafeInteger(v) || v < 0) throw new Error('uint out of range');
    this.ensure(8);
    while (v >= 0x80) {
      this.buf[this.pos++] = (v % 0x80) | 0x80;
      v = Math.floor(v / 0x80);
    }
    this.buf[this.pos++] = v;
    return this;
  }
  bytes(b: Uint8Array) {
    this.uint(b.length);
    this.ensure(b.length);
    this.buf.set(b, this.pos);
    this.pos += b.length;
    return this;
  }
  str(s: string) {
    return this.bytes(te.encode(s));
  }
  bool(b: boolean) {
    return this.u8(b ? 1 : 0);
  }
  done(): Uint8Array<ArrayBuffer> {
    return this.buf.slice(0, this.pos);
  }
}

export class Reader {
  pos = 0;
  constructor(private buf: Uint8Array) {}
  u8(): number {
    if (this.pos >= this.buf.length) throw new Error('short frame');
    return this.buf[this.pos++];
  }
  uint(): number {
    let v = 0;
    let mul = 1;
    for (let i = 0; i < 8; i++) {
      const b = this.u8();
      v += (b & 0x7f) * mul;
      if (b < 0x80) {
        if (!Number.isSafeInteger(v)) throw new Error('uint out of range');
        return v;
      }
      mul *= 0x80;
    }
    throw new Error('uint too long');
  }
  bytes(): Uint8Array {
    const n = this.uint();
    if (this.pos + n > this.buf.length) throw new Error('short frame');
    const b = this.buf.subarray(this.pos, this.pos + n);
    this.pos += n;
    return b;
  }
  str(): string {
    return td.decode(this.bytes());
  }
  bool(): boolean {
    return this.u8() !== 0;
  }
  end() {
    if (this.pos !== this.buf.length) throw new Error('trailing bytes');
  }
}


// ---------------------------------------------------------------------------
// Typed messages

export type ClientMsg =
  | { t: 'hello'; proto: number; docId: string; readToken: Uint8Array; sinceSeq: number; sinceHash: Uint8Array; auth?: Uint8Array }
  | { t: 'update'; req: number; baseSeq: number; baseHash: Uint8Array; ct: Uint8Array; sig: Uint8Array; signer?: Uint8Array }
  | { t: 'awareness'; ct: Uint8Array }
  | {
      t: 'snapshot';
      req: number;
      uptoSeq: number;
      chainHash: Uint8Array;
      versionHead: Uint8Array;
      digest: Uint8Array;
      ct: Uint8Array;
      sig: Uint8Array;
      signer?: Uint8Array;
    }
  | {
      t: 'versionCreate';
      req: number;
      baseSeq: number;
      baseHash: Uint8Array;
      record: Uint8Array;
      meta: Uint8Array;
      state: Uint8Array;
      sig: Uint8Array;
      blobs: string[];
      signer?: Uint8Array;
    }
  | { t: 'versionList'; req: number }
  | { t: 'versionGet'; req: number; id: string }
  | { t: 'metaSet'; req: number; rev: number; ct: Uint8Array; sig: Uint8Array; signer?: Uint8Array }
  | ({ t: 'rotate'; req: number } & RotateFields)
  | { t: 'roster'; req: number; baseSeq: number; baseHash: Uint8Array; body: Uint8Array; sig: Uint8Array; signer: Uint8Array }
  | { t: 'headersGet'; req: number; from: number; to: number };

/** Key rotation request: new epoch record, the re-encrypted snapshot and (optional) new metadata. */
export interface RotateFields {
  newEpoch: number;
  startSeq: number;
  prevHead: Uint8Array;
  newVerifyKey: Uint8Array;
  newReadHash: Uint8Array;
  keyHistory: Uint8Array;
  sigOld: Uint8Array;
  sigNew: Uint8Array;
  versionHead: Uint8Array;
  digest: Uint8Array;
  snapshot: Uint8Array;
  snapshotSig: Uint8Array;
  /** 0 = no metadata record. */
  metaRev: number;
  metaCt: Uint8Array;
  metaSig: Uint8Array;
  /**
   * Protocol 4: the owner key (32 bytes) and its signature over the same
   * rotateMessage. Required when the document has a member list; empty
   * otherwise (the old sign key alone decides on such documents).
   */
  authSigner: Uint8Array;
  authSig: Uint8Array;
}

export interface LogEntry {
  seq: number;
  /** 0 = encrypted Yjs update, 1 = version record (see @office/crypto ENTRY_KIND). */
  kind: number;
  baseSeq: number;
  baseHash: Uint8Array;
  /** Update: the encrypted frame. Version: the version record. Roster: the member list change. */
  body: Uint8Array;
  sig: Uint8Array;
  /** Public key that signed (32 bytes), empty = the document sign key of the epoch. */
  signer: Uint8Array;
}

/** Entry header without body (for chain proofs over compacted entries). */
export interface EntryHeader {
  seq: number;
  kind: number;
  baseSeq: number;
  baseHash: Uint8Array;
  bodyHash: Uint8Array;
  sig: Uint8Array;
  signer: Uint8Array;
}

/** A member list change as the server keeps it (sent on join). */
export interface RosterEntry {
  seq: number;
  epoch: number;
  baseSeq: number;
  baseHash: Uint8Array;
  body: Uint8Array;
  sig: Uint8Array;
  signer: Uint8Array;
}

export interface VersionEntry {
  id: string;
  createdAt: number;
  size: number;
  /** Log position of the version entry. */
  seq: number;
  epoch: number;
  baseSeq: number;
  baseHash: Uint8Array;
  record: Uint8Array;
  meta: Uint8Array;
  sig: Uint8Array;
  signer: Uint8Array;
}

export interface EpochInfo {
  epoch: number;
  startSeq: number;
  prevHead: Uint8Array;
  verifyKey: Uint8Array;
  prevVerifyKey: Uint8Array;
  readHash: Uint8Array;
  keyHistory: Uint8Array;
  sigOld: Uint8Array;
  sigNew: Uint8Array;
  /** Protocol 4: owner key and its signature over rotateMessage (empty on documents without a member list). */
  authSigner: Uint8Array;
  authSig: Uint8Array;
}

export interface SnapshotHeader {
  epoch: number;
  uptoSeq: number;
  chainHash: Uint8Array;
  versionHead: Uint8Array;
  digest: Uint8Array;
}

export type ServerMsg =
  | {
      t: 'welcome';
      proto: number;
      headSeq: number;
      snapSeq: number;
      maxMessage: number;
      maxDoc: number;
      docBytes: number;
      maxEntry: number;
      maxSnapshot: number;
      fragSize: number;
      epoch: number;
      epochSeq: number;
      headHash: Uint8Array;
      /** Server chain hash at the client's sinceSeq; empty when the server has none. */
      sinceHash: Uint8Array;
      versionHead: Uint8Array;
      /** 'open' (the read token is enough) or 'strict' (a link or member credential is needed). */
      policy: string;
      /** How this connection joined: 'token', 'link:<role>', 'member:<role>'. */
      access: string;
    }
  | ({ t: 'snapshotData'; ct: Uint8Array; sig: Uint8Array; signer: Uint8Array } & SnapshotHeader)
  | { t: 'updates'; entries: LogEntry[] }
  | { t: 'syncDone'; headSeq: number; headHash: Uint8Array }
  | { t: 'ack'; req: number; seq: number }
  | { t: 'awareness'; ct: Uint8Array }
  | { t: 'peerJoined' }
  | { t: 'versionCreated'; req: number; id: string; seq: number; createdAt: number }
  | { t: 'versionList'; req: number; versions: VersionEntry[] }
  | ({ t: 'versionData'; req: number; state: Uint8Array } & VersionEntry)
  | ({ t: 'epoch' } & EpochInfo)
  | { t: 'chainProof'; headers: EntryHeader[] }
  | ({ t: 'snapshotNotice'; ctHash: Uint8Array; sig: Uint8Array; signer: Uint8Array } & SnapshotHeader)
  | { t: 'meta'; rev: number; epoch: number; ct: Uint8Array; sig: Uint8Array; signer: Uint8Array }
  | { t: 'error'; req: number; code: ErrorCode | string; message: string }
  | { t: 'rosters'; entries: RosterEntry[] }
  | { t: 'headers'; req: number; headers: EntryHeader[] };

const sizeOf = (...b: Uint8Array[]) => b.reduce((n, x) => n + x.length, 128);
const EMPTY = new Uint8Array(0);
const sg = (b: Uint8Array | undefined) => b ?? EMPTY;

export function encodeClient(m: ClientMsg): Uint8Array<ArrayBuffer> {
  switch (m.t) {
    case 'hello':
      return new Writer()
        .u8(C.HELLO)
        .uint(m.proto)
        .str(m.docId)
        .bytes(m.readToken)
        .uint(m.sinceSeq)
        .bytes(m.sinceHash)
        .bytes(sg(m.auth))
        .done();
    case 'update':
      return new Writer(sizeOf(m.ct)).u8(C.UPDATE).uint(m.req).uint(m.baseSeq).bytes(m.baseHash).bytes(m.ct).bytes(m.sig).bytes(sg(m.signer)).done();
    case 'awareness':
      return new Writer(sizeOf(m.ct)).u8(C.AWARENESS).bytes(m.ct).done();
    case 'snapshot':
      return new Writer(sizeOf(m.ct))
        .u8(C.SNAPSHOT)
        .uint(m.req)
        .uint(m.uptoSeq)
        .bytes(m.chainHash)
        .bytes(m.versionHead)
        .bytes(m.digest)
        .bytes(m.ct)
        .bytes(m.sig)
        .bytes(sg(m.signer))
        .done();
    case 'versionCreate': {
      const w = new Writer(sizeOf(m.meta, m.state, m.record))
        .u8(C.VERSION_CREATE)
        .uint(m.req)
        .uint(m.baseSeq)
        .bytes(m.baseHash)
        .bytes(m.record)
        .bytes(m.meta)
        .bytes(m.state)
        .bytes(m.sig)
        .uint(m.blobs.length);
      for (const b of m.blobs) w.str(b);
      return w.bytes(sg(m.signer)).done();
    }
    case 'versionList':
      return new Writer().u8(C.VERSION_LIST).uint(m.req).done();
    case 'versionGet':
      return new Writer().u8(C.VERSION_GET).uint(m.req).str(m.id).done();
    case 'metaSet':
      return new Writer(sizeOf(m.ct)).u8(C.META_SET).uint(m.req).uint(m.rev).bytes(m.ct).bytes(m.sig).bytes(sg(m.signer)).done();
    case 'rotate':
      return new Writer(sizeOf(m.snapshot, m.keyHistory, m.metaCt))
        .u8(C.ROTATE)
        .uint(m.req)
        .uint(m.newEpoch)
        .uint(m.startSeq)
        .bytes(m.prevHead)
        .bytes(m.newVerifyKey)
        .bytes(m.newReadHash)
        .bytes(m.keyHistory)
        .bytes(m.sigOld)
        .bytes(m.sigNew)
        .bytes(m.versionHead)
        .bytes(m.digest)
        .bytes(m.snapshot)
        .bytes(m.snapshotSig)
        .uint(m.metaRev)
        .bytes(m.metaCt)
        .bytes(m.metaSig)
        .bytes(m.authSigner)
        .bytes(m.authSig)
        .done();
    case 'roster':
      return new Writer(sizeOf(m.body)).u8(C.ROSTER).uint(m.req).uint(m.baseSeq).bytes(m.baseHash).bytes(m.body).bytes(m.sig).bytes(m.signer).done();
    case 'headersGet':
      return new Writer().u8(C.HEADERS_GET).uint(m.req).uint(m.from).uint(m.to).done();
  }
}

export function decodeClient(b: Uint8Array): ClientMsg {
  const r = new Reader(b);
  const type = r.u8();
  let m: ClientMsg;
  switch (type) {
    case C.HELLO: {
      const proto = r.uint();
      const docId = r.str();
      const readToken = r.bytes();
      const sinceSeq = r.uint();
      const sinceHash = r.bytes();
      // An older client has no auth field: decode it anyway, so the server can answer bad_proto.
      const auth = r.pos < b.length ? r.bytes() : new Uint8Array(0);
      m = { t: 'hello', proto, docId, readToken, sinceSeq, sinceHash, auth };
      break;
    }
    case C.UPDATE:
      m = { t: 'update', req: r.uint(), baseSeq: r.uint(), baseHash: r.bytes(), ct: r.bytes(), sig: r.bytes(), signer: r.bytes() };
      break;
    case C.AWARENESS:
      m = { t: 'awareness', ct: r.bytes() };
      break;
    case C.SNAPSHOT:
      m = {
        t: 'snapshot',
        req: r.uint(),
        uptoSeq: r.uint(),
        chainHash: r.bytes(),
        versionHead: r.bytes(),
        digest: r.bytes(),
        ct: r.bytes(),
        sig: r.bytes(),
        signer: r.bytes(),
      };
      break;
    case C.VERSION_CREATE: {
      const req = r.uint();
      const baseSeq = r.uint();
      const baseHash = r.bytes();
      const record = r.bytes();
      const meta = r.bytes();
      const state = r.bytes();
      const sig = r.bytes();
      const n = r.uint();
      if (n > 100000) throw new Error('too many blobs');
      const blobs: string[] = [];
      for (let i = 0; i < n; i++) blobs.push(r.str());
      m = { t: 'versionCreate', req, baseSeq, baseHash, record, meta, state, sig, blobs, signer: r.bytes() };
      break;
    }
    case C.VERSION_LIST:
      m = { t: 'versionList', req: r.uint() };
      break;
    case C.VERSION_GET:
      m = { t: 'versionGet', req: r.uint(), id: r.str() };
      break;
    case C.META_SET:
      m = { t: 'metaSet', req: r.uint(), rev: r.uint(), ct: r.bytes(), sig: r.bytes(), signer: r.bytes() };
      break;
    case C.ROTATE:
      m = {
        t: 'rotate',
        req: r.uint(),
        newEpoch: r.uint(),
        startSeq: r.uint(),
        prevHead: r.bytes(),
        newVerifyKey: r.bytes(),
        newReadHash: r.bytes(),
        keyHistory: r.bytes(),
        sigOld: r.bytes(),
        sigNew: r.bytes(),
        versionHead: r.bytes(),
        digest: r.bytes(),
        snapshot: r.bytes(),
        snapshotSig: r.bytes(),
        metaRev: r.uint(),
        metaCt: r.bytes(),
        metaSig: r.bytes(),
        authSigner: r.bytes(),
        authSig: r.bytes(),
      };
      break;
    case C.ROSTER:
      m = { t: 'roster', req: r.uint(), baseSeq: r.uint(), baseHash: r.bytes(), body: r.bytes(), sig: r.bytes(), signer: r.bytes() };
      break;
    case C.HEADERS_GET:
      m = { t: 'headersGet', req: r.uint(), from: r.uint(), to: r.uint() };
      break;
    default:
      throw new Error('unknown message type ' + type);
  }
  r.end();
  return m;
}

const writeVersion = (w: Writer, v: VersionEntry) =>
  w
    .str(v.id)
    .uint(v.createdAt)
    .uint(v.size)
    .uint(v.seq)
    .uint(v.epoch)
    .uint(v.baseSeq)
    .bytes(v.baseHash)
    .bytes(v.record)
    .bytes(v.meta)
    .bytes(v.sig)
    .bytes(v.signer);
const readVersion = (r: Reader): VersionEntry => ({
  id: r.str(),
  createdAt: r.uint(),
  size: r.uint(),
  seq: r.uint(),
  epoch: r.uint(),
  baseSeq: r.uint(),
  baseHash: r.bytes(),
  record: r.bytes(),
  meta: r.bytes(),
  sig: r.bytes(),
  signer: r.bytes(),
});
const writeSnapHeader = (w: Writer, h: SnapshotHeader) =>
  w.uint(h.epoch).uint(h.uptoSeq).bytes(h.chainHash).bytes(h.versionHead).bytes(h.digest);
const readSnapHeader = (r: Reader): SnapshotHeader => ({
  epoch: r.uint(),
  uptoSeq: r.uint(),
  chainHash: r.bytes(),
  versionHead: r.bytes(),
  digest: r.bytes(),
});
const writeHeader = (w: Writer, h: EntryHeader) =>
  w.uint(h.seq).uint(h.kind).uint(h.baseSeq).bytes(h.baseHash).bytes(h.bodyHash).bytes(h.sig).bytes(h.signer);
const readHeader = (r: Reader): EntryHeader => ({
  seq: r.uint(),
  kind: r.uint(),
  baseSeq: r.uint(),
  baseHash: r.bytes(),
  bodyHash: r.bytes(),
  sig: r.bytes(),
  signer: r.bytes(),
});

export function encodeServer(m: ServerMsg): Uint8Array<ArrayBuffer> {
  switch (m.t) {
    case 'welcome':
      return new Writer()
        .u8(S.WELCOME)
        .uint(m.proto)
        .uint(m.headSeq)
        .uint(m.snapSeq)
        .uint(m.maxMessage)
        .uint(m.maxDoc)
        .uint(m.docBytes)
        .uint(m.maxEntry)
        .uint(m.maxSnapshot)
        .uint(m.fragSize)
        .uint(m.epoch)
        .uint(m.epochSeq)
        .bytes(m.headHash)
        .bytes(m.sinceHash)
        .bytes(m.versionHead)
        .str(m.policy)
        .str(m.access)
        .done();
    case 'snapshotData':
      return writeSnapHeader(new Writer(sizeOf(m.ct)).u8(S.SNAPSHOT_DATA), m).bytes(m.ct).bytes(m.sig).bytes(m.signer).done();
    case 'updates': {
      const w = new Writer(m.entries.reduce((n, e) => n + e.body.length + ENTRY_OVERHEAD, 64)).u8(S.UPDATES).uint(m.entries.length);
      for (const e of m.entries) w.uint(e.seq).uint(e.kind).uint(e.baseSeq).bytes(e.baseHash).bytes(e.body).bytes(e.sig).bytes(e.signer);
      return w.done();
    }
    case 'syncDone':
      return new Writer().u8(S.SYNC_DONE).uint(m.headSeq).bytes(m.headHash).done();
    case 'ack':
      return new Writer().u8(S.ACK).uint(m.req).uint(m.seq).done();
    case 'awareness':
      return new Writer(sizeOf(m.ct)).u8(S.AWARENESS).bytes(m.ct).done();
    case 'peerJoined':
      return new Writer().u8(S.PEER_JOINED).done();
    case 'versionCreated':
      return new Writer().u8(S.VERSION_CREATED).uint(m.req).str(m.id).uint(m.seq).uint(m.createdAt).done();
    case 'versionList': {
      const w = new Writer(m.versions.reduce((n, v) => n + v.meta.length + 340, 64)).u8(S.VERSION_LIST).uint(m.req).uint(m.versions.length);
      for (const v of m.versions) writeVersion(w, v);
      return w.done();
    }
    case 'versionData':
      return writeVersion(new Writer(sizeOf(m.state, m.meta)).u8(S.VERSION_DATA).uint(m.req), m).bytes(m.state).done();
    case 'epoch':
      return new Writer(sizeOf(m.keyHistory))
        .u8(S.EPOCH)
        .uint(m.epoch)
        .uint(m.startSeq)
        .bytes(m.prevHead)
        .bytes(m.verifyKey)
        .bytes(m.prevVerifyKey)
        .bytes(m.readHash)
        .bytes(m.keyHistory)
        .bytes(m.sigOld)
        .bytes(m.sigNew)
        .bytes(m.authSigner)
        .bytes(m.authSig)
        .done();
    case 'chainProof': {
      const w = new Writer(64 + m.headers.length * 240).u8(S.CHAIN_PROOF).uint(m.headers.length);
      for (const h of m.headers) writeHeader(w, h);
      return w.done();
    }
    case 'snapshotNotice':
      return writeSnapHeader(new Writer().u8(S.SNAPSHOT_NOTICE), m).bytes(m.ctHash).bytes(m.sig).bytes(m.signer).done();
    case 'meta':
      return new Writer(sizeOf(m.ct)).u8(S.META).uint(m.rev).uint(m.epoch).bytes(m.ct).bytes(m.sig).bytes(m.signer).done();
    case 'error':
      return new Writer().u8(S.ERROR).uint(m.req).str(m.code).str(m.message).done();
    case 'rosters': {
      const w = new Writer(m.entries.reduce((n, e) => n + e.body.length + 200, 64)).u8(S.ROSTERS).uint(m.entries.length);
      for (const e of m.entries) w.uint(e.seq).uint(e.epoch).uint(e.baseSeq).bytes(e.baseHash).bytes(e.body).bytes(e.sig).bytes(e.signer);
      return w.done();
    }
    case 'headers': {
      const w = new Writer(64 + m.headers.length * 240).u8(S.HEADERS).uint(m.req).uint(m.headers.length);
      for (const h of m.headers) writeHeader(w, h);
      return w.done();
    }
  }
}

export function decodeServer(b: Uint8Array): ServerMsg {
  const r = new Reader(b);
  const type = r.u8();
  let m: ServerMsg;
  switch (type) {
    case S.WELCOME:
      m = {
        t: 'welcome',
        proto: r.uint(),
        headSeq: r.uint(),
        snapSeq: r.uint(),
        maxMessage: r.uint(),
        maxDoc: r.uint(),
        docBytes: r.uint(),
        maxEntry: r.uint(),
        maxSnapshot: r.uint(),
        fragSize: r.uint(),
        epoch: r.uint(),
        epochSeq: r.uint(),
        headHash: r.bytes(),
        sinceHash: r.bytes(),
        versionHead: r.bytes(),
        policy: r.str(),
        access: r.str(),
      };
      break;
    case S.SNAPSHOT_DATA: {
      const h = readSnapHeader(r);
      m = { t: 'snapshotData', ...h, ct: r.bytes(), sig: r.bytes(), signer: r.bytes() };
      break;
    }
    case S.UPDATES: {
      const n = r.uint();
      const entries: LogEntry[] = [];
      for (let i = 0; i < n; i++) {
        entries.push({ seq: r.uint(), kind: r.uint(), baseSeq: r.uint(), baseHash: r.bytes(), body: r.bytes(), sig: r.bytes(), signer: r.bytes() });
      }
      m = { t: 'updates', entries };
      break;
    }
    case S.SYNC_DONE:
      m = { t: 'syncDone', headSeq: r.uint(), headHash: r.bytes() };
      break;
    case S.ACK:
      m = { t: 'ack', req: r.uint(), seq: r.uint() };
      break;
    case S.AWARENESS:
      m = { t: 'awareness', ct: r.bytes() };
      break;
    case S.PEER_JOINED:
      m = { t: 'peerJoined' };
      break;
    case S.VERSION_CREATED:
      m = { t: 'versionCreated', req: r.uint(), id: r.str(), seq: r.uint(), createdAt: r.uint() };
      break;
    case S.VERSION_LIST: {
      const req = r.uint();
      const n = r.uint();
      const versions: VersionEntry[] = [];
      for (let i = 0; i < n; i++) versions.push(readVersion(r));
      m = { t: 'versionList', req, versions };
      break;
    }
    case S.VERSION_DATA: {
      const req = r.uint();
      const v = readVersion(r);
      m = { t: 'versionData', req, ...v, state: r.bytes() };
      break;
    }
    case S.EPOCH:
      m = {
        t: 'epoch',
        epoch: r.uint(),
        startSeq: r.uint(),
        prevHead: r.bytes(),
        verifyKey: r.bytes(),
        prevVerifyKey: r.bytes(),
        readHash: r.bytes(),
        keyHistory: r.bytes(),
        sigOld: r.bytes(),
        sigNew: r.bytes(),
        authSigner: r.bytes(),
        authSig: r.bytes(),
      };
      break;
    case S.CHAIN_PROOF: {
      const n = r.uint();
      const headers: EntryHeader[] = [];
      for (let i = 0; i < n; i++) headers.push(readHeader(r));
      m = { t: 'chainProof', headers };
      break;
    }
    case S.SNAPSHOT_NOTICE: {
      const h = readSnapHeader(r);
      m = { t: 'snapshotNotice', ...h, ctHash: r.bytes(), sig: r.bytes(), signer: r.bytes() };
      break;
    }
    case S.META:
      m = { t: 'meta', rev: r.uint(), epoch: r.uint(), ct: r.bytes(), sig: r.bytes(), signer: r.bytes() };
      break;
    case S.ERROR:
      m = { t: 'error', req: r.uint(), code: r.str(), message: r.str() };
      break;
    case S.ROSTERS: {
      const n = r.uint();
      const entries: RosterEntry[] = [];
      for (let i = 0; i < n; i++) {
        entries.push({ seq: r.uint(), epoch: r.uint(), baseSeq: r.uint(), baseHash: r.bytes(), body: r.bytes(), sig: r.bytes(), signer: r.bytes() });
      }
      m = { t: 'rosters', entries };
      break;
    }
    case S.HEADERS: {
      const req = r.uint();
      const n = r.uint();
      const headers: EntryHeader[] = [];
      for (let i = 0; i < n; i++) headers.push(readHeader(r));
      m = { t: 'headers', req, headers };
      break;
    }
    default:
      throw new Error('unknown message type ' + type);
  }
  r.end();
  return m;
}

/** Bytes a log entry adds to an UPDATES frame beyond its body (upper bound). */
export const ENTRY_OVERHEAD = 8 + 2 + 8 + 34 + 5 + 1 + 64 + 33;

// ---------------------------------------------------------------------------
// Fragmentation: a frame larger than the peer's frame limit is sent as FRAG
// frames. The receiver puts them together and decodes the original frame.

export function fragment(frame: Uint8Array, id: number, size: number): Uint8Array<ArrayBuffer>[] {
  if (frame.length <= size) return [frame instanceof Uint8Array && frame.buffer instanceof ArrayBuffer ? (frame as Uint8Array<ArrayBuffer>) : new Uint8Array(frame)];
  const count = Math.ceil(frame.length / size);
  const out: Uint8Array<ArrayBuffer>[] = [];
  for (let i = 0; i < count; i++) {
    const part = frame.subarray(i * size, Math.min(frame.length, (i + 1) * size));
    out.push(new Writer(part.length + 32).u8(FRAG).uint(id).uint(i).uint(count).bytes(part).done());
  }
  return out;
}

export function isFragment(b: Uint8Array): boolean {
  return b.length > 0 && b[0] === FRAG;
}

/**
 * A memory budget shared by many reassemblers (the server: one per socket).
 * `used` counts the bytes held in open fragment sequences.
 */
export interface FragmentBudget {
  used: number;
  max: number;
}

/** Puts fragments back together. One message at a time, fragments in order. */
export class Reassembler {
  private id = -1;
  private next = 0;
  private count = 0;
  private parts: Uint8Array[] = [];
  private size = 0;
  /** Time of the last fragment of the open sequence (ms), 0 = none open. */
  lastAt = 0;
  constructor(
    private maxBytes: number,
    private budget?: FragmentBudget,
  ) {}

  get busy(): boolean {
    return this.id >= 0;
  }

  /** Bytes held by the open sequence. */
  get held(): number {
    return this.size;
  }

  /** A new size limit (the server raises it after HELLO, by role). Resets an open sequence that is above it. */
  setMax(maxBytes: number) {
    this.maxBytes = maxBytes;
    if (this.size > maxBytes) this.reset();
  }

  /** Returns the whole frame when the last fragment arrives, otherwise null. Throws on a broken sequence. */
  push(b: Uint8Array): Uint8Array | null {
    const r = new Reader(b);
    if (r.u8() !== FRAG) throw new Error('not a fragment');
    const id = r.uint();
    const index = r.uint();
    const count = r.uint();
    const data = r.bytes();
    r.end();
    if (index === 0) {
      if (count < 2 || count > 1_000_000) throw new Error('bad fragment count');
      this.reset();
      this.id = id;
      this.count = count;
    }
    if (id !== this.id || index !== this.next || count !== this.count) {
      this.reset();
      throw new Error('fragment out of order');
    }
    if (this.size + data.length > this.maxBytes) {
      this.reset();
      throw new Error('fragmented message too large');
    }
    if (this.budget && this.budget.used + data.length > this.budget.max) {
      this.reset();
      throw new Error('server busy: fragment memory full');
    }
    this.size += data.length;
    if (this.budget) this.budget.used += data.length;
    this.parts.push(data.slice());
    this.next++;
    this.lastAt = Date.now();
    if (this.next < this.count) return null;
    const out = new Uint8Array(this.size);
    let o = 0;
    for (const p of this.parts) {
      out.set(p, o);
      o += p.length;
    }
    this.reset();
    return out;
  }

  reset() {
    if (this.budget) this.budget.used = Math.max(0, this.budget.used - this.size);
    this.id = -1;
    this.next = 0;
    this.count = 0;
    this.parts = [];
    this.size = 0;
    this.lastAt = 0;
  }
}

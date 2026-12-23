// Wire protocol between @office/sync and @office/server.
// One WebSocket per document, binary frames only. No dependencies: the server
// imports this file too.
//
// Frame = [type: u8] then fields. Field encodings:
//   uint  = unsigned LEB128 varint (up to 2^53 - 1)
//   bytes = uint length, then raw bytes
//   str   = bytes of UTF-8
//   bool  = one byte 0/1

export const PROTOCOL_VERSION = 1;

export const C = {
  HELLO: 0x01, // proto:uint, docId:str, readToken:bytes, sinceSeq:uint
  UPDATE: 0x02, // req:uint, baseSeq:uint, ct:bytes, sig:bytes
  AWARENESS: 0x03, // ct:bytes
  SNAPSHOT: 0x04, // req:uint, uptoSeq:uint, ct:bytes, sig:bytes
  VERSION_CREATE: 0x05, // req:uint, meta:bytes, state:bytes, sig:bytes
  VERSION_LIST: 0x06, // req:uint
  VERSION_GET: 0x07, // req:uint, id:str
} as const;

export const S = {
  WELCOME: 0x41, // headSeq:uint, snapSeq:uint, maxMessage:uint, maxDoc:uint, docBytes:uint
  SNAPSHOT_DATA: 0x42, // uptoSeq:uint, ct:bytes, sig:bytes
  UPDATES: 0x43, // n:uint, n * (seq:uint, baseSeq:uint, ct:bytes, sig:bytes)
  SYNC_DONE: 0x44, // headSeq:uint
  ACK: 0x45, // req:uint, seq:uint
  AWARENESS: 0x46, // ct:bytes
  PEER_JOINED: 0x47, // (empty) ask peers to resend their awareness
  VERSION_CREATED: 0x48, // req:uint, id:str, createdAt:uint
  VERSION_LIST: 0x49, // req:uint, n:uint, n * (id:str, createdAt:uint, size:uint, meta:bytes)
  VERSION_DATA: 0x4a, // req:uint, id:str, meta:bytes, state:bytes, sig:bytes
  ERROR: 0x4f, // req:uint (0 = not tied to a request), code:str, message:str
} as const;

export type ErrorCode =
  | 'bad_message'
  | 'bad_proto'
  | 'not_found'
  | 'forbidden'
  | 'bad_signature'
  | 'duplicate'
  | 'too_large'
  | 'doc_too_large'
  | 'rate_limited'
  | 'not_ready'
  | 'conflict'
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
  | { t: 'hello'; proto: number; docId: string; readToken: Uint8Array; sinceSeq: number }
  | { t: 'update'; req: number; baseSeq: number; ct: Uint8Array; sig: Uint8Array }
  | { t: 'awareness'; ct: Uint8Array }
  | { t: 'snapshot'; req: number; uptoSeq: number; ct: Uint8Array; sig: Uint8Array }
  | { t: 'versionCreate'; req: number; meta: Uint8Array; state: Uint8Array; sig: Uint8Array }
  | { t: 'versionList'; req: number }
  | { t: 'versionGet'; req: number; id: string };

export interface LogEntry {
  seq: number;
  baseSeq: number;
  ct: Uint8Array;
  sig: Uint8Array;
}

export interface VersionEntry {
  id: string;
  createdAt: number;
  size: number;
  meta: Uint8Array;
}

export type ServerMsg =
  | { t: 'welcome'; headSeq: number; snapSeq: number; maxMessage: number; maxDoc: number; docBytes: number }
  | { t: 'snapshotData'; uptoSeq: number; ct: Uint8Array; sig: Uint8Array }
  | { t: 'updates'; entries: LogEntry[] }
  | { t: 'syncDone'; headSeq: number }
  | { t: 'ack'; req: number; seq: number }
  | { t: 'awareness'; ct: Uint8Array }
  | { t: 'peerJoined' }
  | { t: 'versionCreated'; req: number; id: string; createdAt: number }
  | { t: 'versionList'; req: number; versions: VersionEntry[] }
  | { t: 'versionData'; req: number; id: string; meta: Uint8Array; state: Uint8Array; sig: Uint8Array }
  | { t: 'error'; req: number; code: ErrorCode | string; message: string };

export function encodeClient(m: ClientMsg): Uint8Array<ArrayBuffer> {
  const w = new Writer(m.t === 'update' || m.t === 'snapshot' ? 96 + m.ct.length : 128);
  switch (m.t) {
    case 'hello':
      return w.u8(C.HELLO).uint(m.proto).str(m.docId).bytes(m.readToken).uint(m.sinceSeq).done();
    case 'update':
      return w.u8(C.UPDATE).uint(m.req).uint(m.baseSeq).bytes(m.ct).bytes(m.sig).done();
    case 'awareness':
      return w.u8(C.AWARENESS).bytes(m.ct).done();
    case 'snapshot':
      return w.u8(C.SNAPSHOT).uint(m.req).uint(m.uptoSeq).bytes(m.ct).bytes(m.sig).done();
    case 'versionCreate':
      return w.u8(C.VERSION_CREATE).uint(m.req).bytes(m.meta).bytes(m.state).bytes(m.sig).done();
    case 'versionList':
      return w.u8(C.VERSION_LIST).uint(m.req).done();
    case 'versionGet':
      return w.u8(C.VERSION_GET).uint(m.req).str(m.id).done();
  }
}

export function decodeClient(b: Uint8Array): ClientMsg {
  const r = new Reader(b);
  const type = r.u8();
  let m: ClientMsg;
  switch (type) {
    case C.HELLO:
      m = { t: 'hello', proto: r.uint(), docId: r.str(), readToken: r.bytes(), sinceSeq: r.uint() };
      break;
    case C.UPDATE:
      m = { t: 'update', req: r.uint(), baseSeq: r.uint(), ct: r.bytes(), sig: r.bytes() };
      break;
    case C.AWARENESS:
      m = { t: 'awareness', ct: r.bytes() };
      break;
    case C.SNAPSHOT:
      m = { t: 'snapshot', req: r.uint(), uptoSeq: r.uint(), ct: r.bytes(), sig: r.bytes() };
      break;
    case C.VERSION_CREATE:
      m = { t: 'versionCreate', req: r.uint(), meta: r.bytes(), state: r.bytes(), sig: r.bytes() };
      break;
    case C.VERSION_LIST:
      m = { t: 'versionList', req: r.uint() };
      break;
    case C.VERSION_GET:
      m = { t: 'versionGet', req: r.uint(), id: r.str() };
      break;
    default:
      throw new Error('unknown message type ' + type);
  }
  r.end();
  return m;
}

export function encodeServer(m: ServerMsg): Uint8Array<ArrayBuffer> {
  const w = new Writer(m.t === 'updates' ? 64 + m.entries.reduce((n, e) => n + e.ct.length + 90, 0) : 128);
  switch (m.t) {
    case 'welcome':
      return w.u8(S.WELCOME).uint(m.headSeq).uint(m.snapSeq).uint(m.maxMessage).uint(m.maxDoc).uint(m.docBytes).done();
    case 'snapshotData':
      return w.u8(S.SNAPSHOT_DATA).uint(m.uptoSeq).bytes(m.ct).bytes(m.sig).done();
    case 'updates':
      w.u8(S.UPDATES).uint(m.entries.length);
      for (const e of m.entries) w.uint(e.seq).uint(e.baseSeq).bytes(e.ct).bytes(e.sig);
      return w.done();
    case 'syncDone':
      return w.u8(S.SYNC_DONE).uint(m.headSeq).done();
    case 'ack':
      return w.u8(S.ACK).uint(m.req).uint(m.seq).done();
    case 'awareness':
      return w.u8(S.AWARENESS).bytes(m.ct).done();
    case 'peerJoined':
      return w.u8(S.PEER_JOINED).done();
    case 'versionCreated':
      return w.u8(S.VERSION_CREATED).uint(m.req).str(m.id).uint(m.createdAt).done();
    case 'versionList':
      w.u8(S.VERSION_LIST).uint(m.req).uint(m.versions.length);
      for (const v of m.versions) w.str(v.id).uint(v.createdAt).uint(v.size).bytes(v.meta);
      return w.done();
    case 'versionData':
      return w.u8(S.VERSION_DATA).uint(m.req).str(m.id).bytes(m.meta).bytes(m.state).bytes(m.sig).done();
    case 'error':
      return w.u8(S.ERROR).uint(m.req).str(m.code).str(m.message).done();
  }
}

export function decodeServer(b: Uint8Array): ServerMsg {
  const r = new Reader(b);
  const type = r.u8();
  let m: ServerMsg;
  switch (type) {
    case S.WELCOME:
      m = { t: 'welcome', headSeq: r.uint(), snapSeq: r.uint(), maxMessage: r.uint(), maxDoc: r.uint(), docBytes: r.uint() };
      break;
    case S.SNAPSHOT_DATA:
      m = { t: 'snapshotData', uptoSeq: r.uint(), ct: r.bytes(), sig: r.bytes() };
      break;
    case S.UPDATES: {
      const n = r.uint();
      const entries: LogEntry[] = [];
      for (let i = 0; i < n; i++) entries.push({ seq: r.uint(), baseSeq: r.uint(), ct: r.bytes(), sig: r.bytes() });
      m = { t: 'updates', entries };
      break;
    }
    case S.SYNC_DONE:
      m = { t: 'syncDone', headSeq: r.uint() };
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
      m = { t: 'versionCreated', req: r.uint(), id: r.str(), createdAt: r.uint() };
      break;
    case S.VERSION_LIST: {
      const req = r.uint();
      const n = r.uint();
      const versions: VersionEntry[] = [];
      for (let i = 0; i < n; i++) versions.push({ id: r.str(), createdAt: r.uint(), size: r.uint(), meta: r.bytes() });
      m = { t: 'versionList', req, versions };
      break;
    }
    case S.VERSION_DATA:
      m = { t: 'versionData', req: r.uint(), id: r.str(), meta: r.bytes(), state: r.bytes(), sig: r.bytes() };
      break;
    case S.ERROR:
      m = { t: 'error', req: r.uint(), code: r.str(), message: r.str() };
      break;
    default:
      throw new Error('unknown message type ' + type);
  }
  r.end();
  return m;
}

/** Bytes a log entry adds to an UPDATES frame beyond its ciphertext (upper bound). */
export const ENTRY_OVERHEAD = 8 + 8 + 5 + 1 + 64;

// Encrypted blob store client: images and attachments live outside the Y.Doc.
//
// Editors store only the blob ref string (`office-blob:1:…`) in the document,
// never a data URL. The ref carries the blob's own key, so anyone who can read
// the document can read its blobs, and nobody else (the server stores
// ciphertext, addressed by the SHA-256 of the ciphertext).

import * as Y from 'yjs';
import {
  blobGcMessage,
  blobKeepList,
  blobPutMessage,
  decodeBlobRef,
  decryptBlob,
  deriveReadToken,
  encodeBlobRef,
  encryptBlob,
  findBlobRefs,
  sha256,
  signAsync,
  toB64u,
  type BlobRef,
  type DocKeyInput,
} from '@office/crypto';
import { SyncHttpError, httpBase } from './http.js';

export interface BlobKeys {
  docKey: CryptoKey | string;
  signKey?: string;
  verifyKey: string;
}

export interface BlobClientOptions {
  serverUrl: string;
  docId: string;
  keys: BlobKeys;
  /** Decrypted bytes kept in memory (LRU), default 64 MiB. */
  cacheBytes?: number;
  /** Protocol 3: the key that signs uploads (a member key or the doc sign key). Default: keys.signKey. */
  writer?: () => { signKey: string; signer: Uint8Array } | null;
  /**
   * Protocol 4 (SEC-13): the key that signs a garbage collection (the owner
   * key on a document with a member list, else the doc sign key). null = this
   * client may only add blobs; gc() then does nothing. Default: writer.
   */
  manager?: () => { signKey: string; signer: Uint8Array } | null;
  /** Protocol 3: join credential for documents with the 'strict' link policy (header x-office-access). */
  access?: () => Promise<Uint8Array>;
}

const toBytes = async (d: Uint8Array | ArrayBuffer | Blob): Promise<Uint8Array> =>
  d instanceof Uint8Array ? d : d instanceof ArrayBuffer ? new Uint8Array(d) : new Uint8Array(await d.arrayBuffer());

export class BlobClient {
  private cache = new Map<string, Uint8Array>();
  private cacheSize = 0;
  private urls = new Map<string, string>();
  private inflight = new Map<string, Promise<Uint8Array>>();
  private readTok: Promise<string> | null = null;
  private readonly max: number;

  constructor(private o: BlobClientOptions) {
    this.max = o.cacheBytes ?? 64 * 1024 * 1024;
  }

  /** Another server (runtime config). */
  setServerUrl(url: string) {
    this.o.serverUrl = url;
  }

  private writerNow(): { signKey: string; signer: Uint8Array } | null {
    if (this.o.writer) return this.o.writer();
    return this.o.keys.signKey ? { signKey: this.o.keys.signKey, signer: new Uint8Array(0) } : null;
  }

  /** Read token plus, when available, the join credential. */
  private async readHeaders(): Promise<Record<string, string>> {
    const h: Record<string, string> = { 'x-office-read': await this.token() };
    const a = this.o.access ? await this.o.access().catch(() => new Uint8Array(0)) : new Uint8Array(0);
    if (a.length) h['x-office-access'] = toB64u(a);
    return h;
  }

  private base(id: string) {
    return `${httpBase(this.o.serverUrl)}/v1/docs/${this.o.docId}/blobs/${id}`;
  }

  private token(): Promise<string> {
    this.readTok ??= deriveReadToken(this.o.keys.docKey as DocKeyInput, this.o.docId).then(toB64u);
    return this.readTok;
  }

  private remember(id: string, bytes: Uint8Array) {
    if (bytes.length > this.max) return;
    if (this.cache.has(id)) this.cache.delete(id);
    this.cache.set(id, bytes);
    this.cacheSize += bytes.length;
    while (this.cacheSize > this.max) {
      const [k, v] = this.cache.entries().next().value as [string, Uint8Array];
      this.cache.delete(k);
      this.cacheSize -= v.length;
    }
  }

  /** Encrypts and uploads; returns the ref string to store in the Y.Doc. Needs the sign key. */
  async put(data: Uint8Array | ArrayBuffer | Blob, mime: string): Promise<string> {
    const w = this.writerNow();
    if (!w) throw new Error('read-only: no sign key');
    const bytes = await toBytes(data);
    const { ref, ct } = await encryptBlob(this.o.keys.docKey as DocKeyInput, this.o.docId, bytes, mime);
    const sig = await signAsync(w.signKey, blobPutMessage(this.o.docId, ref.id, ct.length));
    const res = await fetch(this.base(ref.id), {
      method: 'PUT',
      headers: {
        ...(await this.readHeaders()),
        'content-type': 'application/octet-stream',
        'x-office-sig': toB64u(sig),
        ...(w.signer.length ? { 'x-office-signer': toB64u(w.signer) } : {}),
      },
      body: ct as Uint8Array<ArrayBuffer>,
    });
    if (!res.ok) {
      const j = (await res.json().catch(() => ({}))) as Record<string, unknown>;
      throw new SyncHttpError(res.status, String(j.error ?? 'error'), undefined, j);
    }
    this.remember(ref.id, bytes);
    return encodeBlobRef(ref);
  }

  /** Downloads and decrypts (cached). */
  async get(ref: string | BlobRef): Promise<Uint8Array> {
    const r = typeof ref === 'string' ? decodeBlobRef(ref) : ref;
    const hit = this.cache.get(r.id);
    if (hit) {
      this.cache.delete(r.id);
      this.cache.set(r.id, hit);
      return hit;
    }
    let p = this.inflight.get(r.id);
    if (!p) {
      p = (async () => {
        const res = await fetch(this.base(r.id), { headers: await this.readHeaders() });
        if (!res.ok) {
          const j = (await res.json().catch(() => ({}))) as Record<string, unknown>;
          throw new SyncHttpError(res.status, String(j.error ?? 'error'), undefined, j);
        }
        const ct = new Uint8Array(await res.arrayBuffer());
        const pt = await decryptBlob(r, this.o.docId, ct);
        this.remember(r.id, pt);
        return pt;
      })().finally(() => this.inflight.delete(r.id));
      this.inflight.set(r.id, p);
    }
    return p;
  }

  /** True when the server has the blob. */
  async has(ref: string | BlobRef): Promise<boolean> {
    const r = typeof ref === 'string' ? decodeBlobRef(ref) : ref;
    const res = await fetch(this.base(r.id), { method: 'HEAD', headers: await this.readHeaders() });
    return res.ok;
  }

  /** An object URL for <img src>, cached per blob until revoke()/dispose(). */
  async url(ref: string | BlobRef): Promise<string> {
    const r = typeof ref === 'string' ? decodeBlobRef(ref) : ref;
    const u = this.urls.get(r.id);
    if (u) return u;
    const bytes = await this.get(r);
    const again = this.urls.get(r.id);
    if (again) return again;
    const url = URL.createObjectURL(new Blob([bytes as Uint8Array<ArrayBuffer>], { type: r.mime }));
    this.urls.set(r.id, url);
    return url;
  }

  revoke(ref: string | BlobRef) {
    const r = typeof ref === 'string' ? decodeBlobRef(ref) : ref;
    const u = this.urls.get(r.id);
    if (u) URL.revokeObjectURL(u);
    this.urls.delete(r.id);
  }

  /**
   * Deletes blobs of this document that `keep` does not name. `keep` = blob
   * refs or ids, or a Y.Doc (all refs in it are kept). The server also keeps
   * blobs of named versions and blobs younger than its grace time.
   */
  async gc(keep: Y.Doc | Iterable<string>): Promise<{ deleted: number; kept: number; skipped?: boolean }> {
    const w = this.o.manager ? this.o.manager() : this.writerNow();
    // editors only add; deleting is for the owner (the server refuses others)
    if (!w) return { deleted: 0, kept: 0, skipped: true };
    const refs = keep instanceof Y.Doc ? collectBlobRefs(keep) : keep;
    const ids = [...new Set([...refs].map((r) => (r.startsWith('office-blob:') ? decodeBlobRef(r).id : r)))];
    const ts = Date.now();
    const sig = await signAsync(w.signKey, blobGcMessage(this.o.docId, ts, await sha256(blobKeepList(ids))));
    const res = await fetch(`${httpBase(this.o.serverUrl)}/v1/docs/${this.o.docId}/blobs/gc`, {
      method: 'POST',
      headers: { ...(await this.readHeaders()), 'content-type': 'application/json' },
      body: JSON.stringify({ ts, keep: ids, sig: toB64u(sig), ...(w.signer.length ? { signer: toB64u(w.signer) } : {}) }),
    });
    const j = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    if (!res.ok) throw new SyncHttpError(res.status, String(j.error ?? 'error'), undefined, j);
    return { deleted: Number(j.deleted), kept: Number(j.kept) };
  }

  /** Revokes all object URLs and empties the cache. */
  dispose() {
    for (const u of this.urls.values()) URL.revokeObjectURL(u);
    this.urls.clear();
    this.cache.clear();
    this.cacheSize = 0;
  }
}

function scanAny(v: unknown, out: Set<string>, depth = 0) {
  if (depth > 100) return;
  if (typeof v === 'string') {
    if (v.includes('office-blob:')) for (const r of findBlobRefs(v)) out.add(r);
  } else if (Array.isArray(v)) {
    for (const x of v) scanAny(x, out, depth + 1);
  } else if (v && typeof v === 'object' && !(v instanceof Uint8Array)) {
    for (const [k, x] of Object.entries(v)) {
      scanAny(k, out, depth + 1);
      scanAny(x, out, depth + 1);
    }
  }
}

function scanType(t: Y.AbstractType<unknown>, out: Set<string>, depth: number) {
  if (depth > 1000) return;
  const scanContent = (c: Y.Item['content'], run: { s: string }) => {
    if (c instanceof Y.ContentString) {
      run.s += c.str;
      return;
    }
    if (run.s) {
      scanAny(run.s, out);
      run.s = '';
    }
    if (c instanceof Y.ContentFormat) scanAny(c.value, out);
    else if (c instanceof Y.ContentEmbed) scanAny(c.embed, out);
    else if (c instanceof Y.ContentAny || c instanceof Y.ContentJSON) scanAny(c.getContent(), out);
    else if (c instanceof Y.ContentType) scanType(c.type as Y.AbstractType<unknown>, out, depth + 1);
  };
  for (const [k, it] of t._map) {
    if (it.deleted) continue;
    scanAny(k, out);
    const run = { s: '' };
    scanContent(it.content, run);
    if (run.s) scanAny(run.s, out);
  }
  const run = { s: '' };
  for (let it = t._start; it; it = it.right) if (!it.deleted) scanContent(it.content, run);
  if (run.s) scanAny(run.s, out);
}

/** Every blob ref in the visible content of a document (text, attributes, map values, embeds). */
export function collectBlobRefs(doc: Y.Doc): Set<string> {
  const out = new Set<string>();
  for (const t of doc.share.values()) scanType(t as Y.AbstractType<unknown>, out, 0);
  return out;
}

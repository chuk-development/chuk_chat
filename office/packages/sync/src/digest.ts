// Canonical content digest of a Yjs state.
//
// Two Yjs states with the same operations can have different bytes (struct
// merging, delete-set order, GC). The digest only depends on what matters:
// the state vector (which operations exist) and the visible content of every
// shared type (text runs, formatting marks, embeds, map entries, nested
// types with their node names). Deleted content is left out, so GC does not
// change the digest.
//
// Snapshots sign this digest. A client that saw the history computes the
// digest of the true state and compares; a client that loads a snapshot
// computes the digest of its content and compares. A member who uploads a
// snapshot that drops or changes content is caught by either check.

import * as Y from 'yjs';
import { createSha256 } from '@office/crypto';

const te = new TextEncoder();

class HashWriter {
  private h = createSha256();
  private buf = new Uint8Array(64 * 1024);
  private pos = 0;
  private dv = new DataView(this.buf.buffer);

  private room(n: number) {
    if (this.pos + n > this.buf.length) this.flush();
  }
  flush() {
    if (this.pos) this.h.update(this.buf.slice(0, this.pos));
    this.pos = 0;
  }
  tag(c: string) {
    this.room(1);
    this.buf[this.pos++] = c.charCodeAt(0);
  }
  u32(n: number) {
    this.room(4);
    this.dv.setUint32(this.pos, n >>> 0);
    this.pos += 4;
  }
  f64(n: number) {
    this.room(8);
    this.dv.setFloat64(this.pos, n);
    this.pos += 8;
  }
  bytes(b: Uint8Array) {
    this.u32(b.length);
    if (b.length > this.buf.length / 2) {
      this.flush();
      this.h.update(b);
      return;
    }
    this.room(b.length);
    this.buf.set(b, this.pos);
    this.pos += b.length;
  }
  str(s: string) {
    this.bytes(te.encode(s));
  }
  digest(): Uint8Array {
    this.flush();
    return this.h.digest();
  }
}

function writeAny(w: HashWriter, v: unknown, depth = 0): void {
  if (depth > 200) throw new Error('digest: value too deep');
  if (v === null) return w.tag('n');
  if (v === undefined) return w.tag('u');
  if (typeof v === 'boolean') {
    w.tag(v ? 'T' : 'F');
    return;
  }
  if (typeof v === 'number') {
    w.tag('f');
    w.f64(v);
    return;
  }
  if (typeof v === 'bigint') {
    w.tag('i');
    w.str(v.toString());
    return;
  }
  if (typeof v === 'string') {
    w.tag('s');
    w.str(v);
    return;
  }
  if (v instanceof Uint8Array) {
    w.tag('y');
    w.bytes(v);
    return;
  }
  if (Array.isArray(v)) {
    w.tag('A');
    w.u32(v.length);
    for (const x of v) writeAny(w, x, depth + 1);
    return;
  }
  if (typeof v === 'object') {
    const keys = Object.keys(v as object).sort();
    w.tag('O');
    w.u32(keys.length);
    for (const k of keys) {
      w.str(k);
      writeAny(w, (v as Record<string, unknown>)[k], depth + 1);
    }
    return;
  }
  w.tag('?');
}

function kindOf(t: Y.AbstractType<unknown>): string {
  if (t instanceof Y.XmlText) return 'xt';
  if (t instanceof Y.XmlHook) return 'xh:' + t.hookName;
  if (t instanceof Y.XmlElement) return 'xe:' + t.nodeName;
  if (t instanceof Y.XmlFragment) return 'xf';
  if (t instanceof Y.Text) return 't';
  if (t instanceof Y.Map) return 'm';
  if (t instanceof Y.Array) return 'a';
  return 'u';
}

function hasVisible(t: Y.AbstractType<unknown>): boolean {
  for (let it = t._start; it; it = it.right) if (!it.deleted) return true;
  for (const it of t._map.values()) if (!it.deleted) return true;
  return false;
}

function writeContent(w: HashWriter, c: Y.Item['content'], depth: number, run: { s: string }) {
  const flush = () => {
    if (run.s) {
      w.tag('S');
      w.str(run.s);
      run.s = '';
    }
  };
  if (c instanceof Y.ContentString) {
    run.s += c.str;
    return;
  }
  flush();
  if (c instanceof Y.ContentFormat) {
    w.tag('M');
    w.str(c.key);
    writeAny(w, c.value);
  } else if (c instanceof Y.ContentEmbed) {
    w.tag('E');
    writeAny(w, c.embed);
  } else if (c instanceof Y.ContentAny || c instanceof Y.ContentJSON) {
    for (const x of c.getContent()) {
      w.tag('V');
      writeAny(w, x);
    }
  } else if (c instanceof Y.ContentBinary) {
    w.tag('B');
    w.bytes(c.content);
  } else if (c instanceof Y.ContentType) {
    writeType(w, c.type as Y.AbstractType<unknown>, depth + 1);
  } else if (c instanceof Y.ContentDoc) {
    w.tag('D');
    w.str(c.doc?.guid ?? '');
  } else if (!(c instanceof Y.ContentDeleted)) {
    w.tag('?');
  }
}

function writeType(w: HashWriter, t: Y.AbstractType<unknown>, depth: number) {
  if (depth > 1000) throw new Error('digest: document too deep');
  w.tag('<');
  w.str(kindOf(t));
  const keys = [...t._map.keys()].filter((k) => !t._map.get(k)!.deleted).sort();
  w.u32(keys.length);
  for (const k of keys) {
    w.str(k);
    const run = { s: '' };
    writeContent(w, t._map.get(k)!.content, depth, run);
    if (run.s) {
      w.tag('S');
      w.str(run.s);
    }
  }
  w.tag('|');
  const run = { s: '' };
  for (let it = t._start; it; it = it.right) {
    if (it.deleted) continue;
    writeContent(w, it.content, depth, run);
  }
  if (run.s) {
    w.tag('S');
    w.str(run.s);
  }
  w.tag('>');
}

/** Digest of a document or of a Yjs state (update bytes). 32 bytes. */
export function stateDigest(input: Y.Doc | Uint8Array): Uint8Array {
  let doc: Y.Doc;
  let tmp = false;
  if (input instanceof Uint8Array) {
    doc = new Y.Doc();
    Y.applyUpdate(doc, input);
    tmp = true;
  } else doc = input;
  try {
    const w = new HashWriter();
    w.str('office/state-digest/v1');
    const sv = [...Y.decodeStateVector(Y.encodeStateVector(doc)).entries()].sort((a, b) => a[0] - b[0]);
    w.u32(sv.length);
    for (const [client, clock] of sv) {
      w.f64(client);
      w.f64(clock);
    }
    w.tag(doc.store.pendingStructs || doc.store.pendingDs ? 'P' : 'p');
    const roots = [...doc.share.entries()].filter(([, t]) => hasVisible(t as Y.AbstractType<unknown>)).sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
    w.u32(roots.length);
    for (const [name, t] of roots) {
      w.str(name);
      // roots are written without their kind: a fresh doc does not know the type a root was made with
      const tt = t as Y.AbstractType<unknown>;
      const keys = [...tt._map.keys()].filter((k) => !tt._map.get(k)!.deleted).sort();
      w.u32(keys.length);
      for (const k of keys) {
        w.str(k);
        const run = { s: '' };
        writeContent(w, tt._map.get(k)!.content, 0, run);
        if (run.s) {
          w.tag('S');
          w.str(run.s);
        }
      }
      w.tag('|');
      const run = { s: '' };
      for (let it = tt._start; it; it = it.right) if (!it.deleted) writeContent(w, it.content, 0, run);
      if (run.s) {
        w.tag('S');
        w.str(run.s);
      }
    }
    return w.digest();
  } finally {
    if (tmp) doc.destroy();
  }
}

import fs from 'node:fs';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { randomBytes } from '@office/crypto';
import { SyncHttpError, collectBlobRefs, createDocument, decodeBlobRef, getDocMeta, setDocMeta, type DocMeta, type OpenedDocument } from '../../src/index';
import { client, dbBytes, sleep, testServer, waitFor } from '../helpers';
import type { RunningServer } from '@office/server';

let servers: RunningServer[] = [];
let opened: OpenedDocument[] = [];
afterEach(async () => {
  await Promise.all(opened.map((o) => o.close()));
  opened = [];
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});
const track = <T extends OpenedDocument>(o: T) => (opened.push(o), o);

function filesUnder(d: string): Buffer {
  const out: Buffer[] = [];
  const walk = (p: string) => {
    for (const f of fs.readdirSync(p, { withFileTypes: true })) {
      const q = path.join(p, f.name);
      if (f.isDirectory()) walk(q);
      else out.push(fs.readFileSync(q));
    }
  };
  walk(d);
  return Buffer.concat(out);
}

describe('encrypted metadata', () => {
  it('title, type, times and owner name round trip, update live, and never reach the server in plaintext', async () => {
    const srv = await testServer('meta');
    servers.push(srv);
    const TITLE = 'Quartalsbericht-GEHEIM-4711';
    const OWNER = 'Erika-Musterfrau-GEHEIM';
    const { docId, keys } = await createDocument(srv.url, { meta: { title: TITLE, type: 'docs', ownerName: OWNER } });
    const m = await getDocMeta({ serverUrl: srv.url, docId, keys });
    expect(m).toMatchObject({ title: TITLE, type: 'docs', ownerName: OWNER, rev: 1, epoch: 0 });
    expect(m!.createdAt).toBeGreaterThan(0);

    const a = track(await client(srv, docId, keys));
    const viewer = track(await client(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey }));
    await Promise.all([a.whenSynced(), viewer.whenSynced()]);
    expect(a.meta.get()?.title).toBe(TITLE);
    const seen: DocMeta[] = [];
    viewer.meta.onChange((x) => seen.push(x));
    const NEW = 'Neuer-Titel-GEHEIM-0815';
    await a.meta.set({ title: NEW });
    await waitFor(() => seen.some((x) => x.title === NEW));
    expect(viewer.meta.get()).toMatchObject({ title: NEW, type: 'docs', ownerName: OWNER });
    await expect(viewer.meta.set({ title: 'x' })).rejects.toThrow(/read-only/);
    expect((await getDocMeta({ serverUrl: srv.url, docId, keys }))!.rev).toBe(2);
    // an old rev cannot be written again (no rollback through the server API)
    await expect(setDocMeta({ serverUrl: srv.url, docId, keys, meta: { ...m!, title: 'alt' }, rev: 1, epoch: 0 })).rejects.toMatchObject({ status: 409 });
    // without the read token no metadata
    expect((await fetch(`${srv.url}/v1/docs/${docId}/meta`)).status).toBe(404);

    srv.store.checkpoint();
    const raw = dbBytes(srv.store.file);
    for (const s of [TITLE, NEW, OWNER, 'Quartalsbericht', 'Musterfrau']) {
      expect(raw.includes(Buffer.from(s))).toBe(false);
      expect(raw.includes(Buffer.from(s, 'utf16le'))).toBe(false);
    }
  });

  it('a forged or rolled back record is refused by the client', async () => {
    const srv = await testServer('meta-forge');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url, { meta: { title: 'echt', type: 'sheets' } });
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    await a.meta.set({ title: 'v2' });
    const errors: string[] = [];
    const b = track(await client(srv, docId, keys));
    b.onError((e) => errors.push(e.code));
    await b.whenSynced();
    // the server swaps in garbage under a new rev
    const live = srv.liveDoc(docId)!;
    srv.store.setMeta(live, 9, new Uint8Array(40), new Uint8Array(64));
    const c = track(await client(srv, docId, keys));
    c.onError((e) => errors.push(e.code));
    await c.whenSynced();
    expect(c.meta.get()).toBeNull();
    expect(errors).toContain('bad_meta');
  });
});

describe('encrypted blob store', () => {
  it('put / get / object URL; same bytes stored once; no plaintext on disk; viewers read but do not write', async () => {
    const srv = await testServer('blobs');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    const v = track(await client(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey }));
    await Promise.all([a.whenSynced(), v.whenSynced()]);
    const MARK = Buffer.from('PNG-GEHEIM-MARKER-'.repeat(50));
    const img = new Uint8Array(Buffer.concat([MARK, Buffer.from(randomBytes(200_000))]));
    const ref = await a.putBlob(img, 'image/png');
    expect(decodeBlobRef(ref)).toMatchObject({ mime: 'image/png', size: img.length });
    expect(await a.putBlob(img, 'image/png')).toBe(ref); // dedupe
    expect(srv.store.getDoc(docId)!.blob_count).toBe(1);
    // the editor stores only the ref in the doc
    const el = new Y.XmlElement('image');
    el.setAttribute('src', ref);
    a.doc.getXmlFragment('body').insert(0, [el]);
    await a.whenSynced();
    await waitFor(() => collectBlobRefs(v.doc).has(ref));
    expect(await v.getBlob(ref)).toEqual(img);
    const u1 = await v.blobUrl(ref);
    expect(await v.blobUrl(ref)).toBe(u1);
    expect(u1.startsWith('blob:')).toBe(true);
    const back = new Uint8Array(await (await fetch(u1)).arrayBuffer());
    expect(back).toEqual(img);
    await expect(v.putBlob(img, 'image/png')).rejects.toThrow(/read-only/);

    const disk = filesUnder(path.join(srv.config.dataDir, 'blobs'));
    expect(disk.length).toBeGreaterThan(200_000);
    expect(disk.includes(MARK.subarray(0, 40))).toBe(false);
    expect(dbBytes(srv.store.file).includes(MARK.subarray(0, 40))).toBe(false);
  });

  it('size limits per blob and per document', async () => {
    const srv = await testServer('blob-limits', { maxBlob: 100_000, maxDocBlobBytes: 150_000 });
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    await expect(a.putBlob(randomBytes(120_000), 'application/octet-stream')).rejects.toMatchObject({ status: 413 });
    await a.putBlob(randomBytes(90_000), 'application/octet-stream');
    await expect(a.putBlob(randomBytes(90_000), 'application/octet-stream')).rejects.toMatchObject({ status: 413, code: 'doc_too_large' });
  });

  it('garbage collection keeps blobs the doc or a version uses, and young ones; deletes the rest', async () => {
    const srv = await testServer('blob-gc', { blobGcGraceMs: 300 });
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    const used = await a.putBlob(randomBytes(1000), 'image/jpeg');
    const inVersion = await a.putBlob(randomBytes(1000), 'image/jpeg');
    const orphan = await a.putBlob(randomBytes(1000), 'image/jpeg');
    const m = a.doc.getMap('img');
    m.set('hero', used);
    m.set('old', inVersion);
    await a.whenSynced();
    await a.versions.create('mit altem Bild');
    m.delete('old');
    await a.whenSynced();
    expect(await a.blobs.gc(a.doc)).toEqual({ deleted: 0, kept: 3 }); // all still young
    await sleep(400);
    const young = await a.putBlob(randomBytes(1000), 'image/jpeg');
    expect(await a.blobs.gc(a.doc)).toEqual({ deleted: 1, kept: 3 });
    expect(await a.blobs.has(used)).toBe(true);
    expect(await a.blobs.has(inVersion)).toBe(true); // a version still shows it
    expect(await a.blobs.has(orphan)).toBe(false);
    expect(await a.blobs.has(young)).toBe(true);
    expect(fs.existsSync(srv.store.blobPath(docId, decodeBlobRef(orphan).id))).toBe(false);
    // a forged GC request is refused
    const res = await fetch(`${srv.url}/v1/docs/${docId}/blobs/gc`, { method: 'POST', body: JSON.stringify({ ts: Date.now(), keep: [], sig: 'A'.repeat(86) }) });
    expect(res.status).toBe(403);
    a.blobs.dispose(); // empty the cache: the bytes really are gone
    await expect(a.getBlob(orphan)).rejects.toBeInstanceOf(SyncHttpError);
  });
});

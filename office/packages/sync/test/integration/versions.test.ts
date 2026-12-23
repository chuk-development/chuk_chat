import { afterEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { createDocument, type OpenedDocument } from '../../src/index';
import { client, dbBytes, testServer, waitFor } from '../helpers';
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
const text = (o: { getText: (n: string) => Y.Text }) => o.getText('t').toString();

describe('version history', () => {
  it('create, list, load and restore (restore is a new change, history stays)', async () => {
    const srv = await testServer('versions');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys, { user: { id: 'anna', name: 'Anna', color: '#e11d48' } }));
    const b = track(await client(srv, docId, keys));
    const viewer = track(await client(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey }));
    await Promise.all([a.whenSynced(), b.whenSynced(), viewer.whenSynced()]);

    a.doc.getText('t').insert(0, 'Erster Entwurf');
    a.doc.getMap('meta').set('title', 'Angebot');
    await a.whenSynced();
    const v1 = await a.versions.create('Entwurf 1');
    expect(v1).toMatchObject({ label: 'Entwurf 1', author: 'Anna', authorId: 'anna' });

    a.doc.getText('t').delete(0, 6);
    a.doc.getText('t').insert(0, 'Zweiter');
    a.doc.getMap('meta').set('title', 'Angebot v2');
    a.doc.getMap('meta').set('status', 'final');
    await a.whenSynced();
    await waitFor(() => text(b.doc) === 'Zweiter Entwurf' && b.doc.getMap('meta').get('status') === 'final');
    const v2 = await b.versions.create('Entwurf 2');

    const list = await viewer.versions.list();
    expect(list.map((v) => v.label)).toEqual(['Entwurf 2', 'Entwurf 1']);
    expect(list[0].size).toBeGreaterThan(0);

    const old = await viewer.versions.load(v1.id);
    expect(text(old)).toBe('Erster Entwurf');
    expect(old.getMap('meta').toJSON()).toEqual({ title: 'Angebot' });
    // loading does not change the live doc
    expect(text(viewer.doc)).toBe('Zweiter Entwurf');

    // view links cannot create or restore
    await expect(viewer.versions.create('x')).rejects.toThrow(/read-only/);
    await expect(viewer.versions.restore(v1.id)).rejects.toThrow(/read-only/);

    const head = srv.store.getDoc(docId)!.head_seq;
    await b.versions.restore(v1.id);
    await waitFor(() => [a, b, viewer].every((c) => text(c.doc) === 'Erster Entwurf'));
    await waitFor(() => JSON.stringify(a.doc.getMap('meta').toJSON()) === JSON.stringify({ title: 'Angebot' }));
    expect(srv.store.getDoc(docId)!.head_seq).toBeGreaterThan(head); // a new entry, nothing rewritten
    expect((await a.versions.list()).length).toBe(2);

    // and back to the newer version
    await a.versions.restore(v2.id);
    await waitFor(() => [a, b, viewer].every((c) => text(c.doc) === 'Zweiter Entwurf'));
    expect(b.doc.getMap('meta').toJSON()).toEqual({ title: 'Angebot v2', status: 'final' });
  });

  it('version calls fail fast when offline', async () => {
    const srv = await testServer('versions-off');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    a.provider.disconnect();
    await expect(a.versions.list()).rejects.toThrow(/offline/);
  });

  it('a version can be renamed; the name is encrypted in the metadata record and everyone sees it', async () => {
    const srv = await testServer('vrename');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    const b = track(await client(srv, docId, keys));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    a.doc.getText('t').insert(0, 'x');
    const v = await a.versions.create('alt');
    await a.versions.rename(v.id, 'Entwurf-GEHEIM-Name');
    await waitFor(() => (b.meta.get()?.versionLabels as Record<string, string> | undefined)?.[v.id] === 'Entwurf-GEHEIM-Name');
    expect((await b.versions.list())[0]).toMatchObject({ id: v.id, label: 'Entwurf-GEHEIM-Name' });
    expect(b.integrity().ok).toBe(true);
    srv.store.checkpoint();
    expect(dbBytes(srv.store.file).includes(Buffer.from('Entwurf-GEHEIM-Name'))).toBe(false);
  });
});

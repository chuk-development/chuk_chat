import { afterEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import {
  aadFor,
  decrypt,
  encrypt,
  generateSigningKeys,
  importDocKey,
  sha256,
  sign,
  entryMessage,
} from '@office/crypto';
import {
  SyncHttpError,
  WrongPasswordError,
  createDocument,
  keysFromFragment,
  removePasswordLink,
  setPasswordLink,
  unlockPasswordLink,
  type OpenedDocument,
} from '../../src/index';
import { client, dbBytes, rawClient, sleep, testServer, waitFor } from '../helpers';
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
const text = (o: OpenedDocument) => o.doc.getText('t').toString();
const FAST = { m: 64, t: 1, p: 1 };

describe('write access', () => {
  it('a read-only client (no sign key) cannot change the state of others', async () => {
    const srv = await testServer('readonly');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const viewKeys = { docKey: keys.docKey, verifyKey: keys.verifyKey };
    const editor = track(await client(srv, docId, keys));
    const viewer = track(await client(srv, docId, viewKeys));
    expect(viewer.readOnly).toBe(true);
    await Promise.all([editor.whenSynced(), viewer.whenSynced()]);
    editor.doc.getText('t').insert(0, 'from editor');
    await waitFor(() => text(viewer) === 'from editor');

    // the provider does not even try to send view edits
    viewer.doc.getText('t').insert(0, 'VIEWER ');
    await sleep(300);
    expect(text(editor)).toBe('from editor');
    expect(viewer.provider.stats.sent).toBeLessThan(10);

    // a hand-made update: valid encryption, but no / wrong signature -> rejected
    const head = srv.store.getDoc(docId)!.head_seq;
    const raw = await rawClient(srv.url, docId, keys.docKey);
    const baseHash = raw.head.hash;
    const updateMessage = (d: string, base: number, h: Uint8Array) => entryMessage(0, d, 0, base, baseHash, h);
    const key = await importDocKey(keys.docKey);
    const evil = new Y.Doc();
    evil.getText('t').insert(0, 'EVIL ');
    const ct = await encrypt(key, Y.encodeStateAsUpdate(evil), aadFor('update', docId));
    raw.send({ t: 'update', req: 1, baseSeq: head, baseHash, ct, sig: new Uint8Array(64) });
    const other = generateSigningKeys();
    raw.send({ t: 'update', req: 2, baseSeq: head, baseHash, ct, sig: sign(other.signKey, updateMessage(docId, head, await sha256(ct))) });
    // right key, but signature for another doc / another position: rejected too
    raw.send({ t: 'update', req: 3, baseSeq: head, baseHash, ct, sig: sign(keys.signKey, updateMessage('x' + docId, head, await sha256(ct))) });
    await waitFor(() => raw.messages.filter((m) => m.t === 'error').length === 3);
    expect(raw.messages.filter((m) => m.t === 'error').map((m) => (m as { code: string }).code)).toEqual([
      'bad_signature',
      'bad_signature',
      'bad_signature',
    ]);
    expect(srv.store.getDoc(docId)!.head_seq).toBe(head);
    await sleep(200);
    expect(text(editor)).toBe('from editor');

    // a replayed valid frame is refused as duplicate
    const sig = sign(keys.signKey, updateMessage(docId, head, await sha256(ct)));
    raw.send({ t: 'update', req: 4, baseSeq: head, baseHash, ct, sig });
    raw.send({ t: 'update', req: 5, baseSeq: head, baseHash, ct, sig });
    await waitFor(() => raw.messages.some((m) => m.t === 'error' && m.req === 5));
    expect(raw.messages.find((m) => m.t === 'error' && m.req === 5)).toMatchObject({ code: 'duplicate' });
    raw.close();
  });

  it('a wrong doc key cannot even join', async () => {
    const srv = await testServer('wrongkey');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const other = await createDocument(srv.url);
    const errors: string[] = [];
    const c = track(await client(srv, docId, { ...keys, docKey: other.keys.docKey }));
    c.onError((e) => errors.push(e.code));
    await waitFor(() => errors.includes('not_found'));
    expect(c.status()).toBe('offline');
  });

  it('a client drops entries the server forged (signature check on the client)', async () => {
    const srv = await testServer('forge');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    a.doc.getText('t').insert(0, 'real');
    await a.whenSynced();
    // the "server" (with a stolen view key) writes straight into its database
    const key = await importDocKey(keys.docKey);
    const evil = new Y.Doc();
    evil.getText('t').insert(0, 'FORGED ');
    const ct = await encrypt(key, Y.encodeStateAsUpdate(evil), aadFor('update', docId));
    srv.store.appendUpdate(srv.liveDoc(docId)!, 1, ct, new Uint8Array(64), await sha256(ct));
    const errors: string[] = [];
    const b = track(await client(srv, docId, keys));
    b.onError((e) => errors.push(e.code));
    await b.whenSynced();
    expect(text(b)).toBe('real');
    expect(errors).toContain('bad_entry');
  });
});

describe('the server never sees plaintext', () => {
  it('database has no marker string from text, map keys, awareness or version labels', async () => {
    const srv = await testServer('plaintext');
    servers.push(srv);
    const MARK = 'GEHEIM-MARKER-7f3a9';
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys, { compactEvery: 10, user: { id: MARK + '-id', name: MARK + '-name', color: '#f00' } }));
    const b = track(await client(srv, docId, keys));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    for (let i = 0; i < 25; i++) {
      a.doc.getText('t').insert(0, `${MARK} ${i} `);
      a.doc.getMap('m').set(`${MARK}-key-${i}`, `${MARK}-value`);
      a.awareness.setLocalStateField('cursor', { anchor: i, note: MARK });
      await a.whenSynced();
    }
    await a.versions.create(`${MARK} label`);
    await setPasswordLink({ serverUrl: srv.url, docId, keys, password: MARK, params: FAST, allowWeak: true, edit: true });
    await waitFor(() => text(b).includes(`${MARK} 24`));
    expect(srv.store.getDoc(docId)!.snap_seq).toBeGreaterThan(0);

    const raw = dbBytes(srv.store.file);
    srv.store.checkpoint();
    const after = dbBytes(srv.store.file);
    for (const buf of [raw, after]) {
      expect(buf.length).toBeGreaterThan(10000);
      expect(buf.includes(Buffer.from(MARK, 'utf8'))).toBe(false);
      expect(buf.includes(Buffer.from(MARK, 'utf16le'))).toBe(false);
      expect(buf.includes(Buffer.from(MARK.slice(0, 10), 'utf8'))).toBe(false);
      // nor the keys
      expect(buf.includes(Buffer.from(keys.docKey))).toBe(false);
      expect(buf.includes(Buffer.from(keys.docKey, 'base64url'))).toBe(false);
      expect(buf.includes(Buffer.from(keys.signKey, 'base64url'))).toBe(false);
    }
    // sanity: the marker search works (the plaintext Yjs state does contain it)
    expect(Buffer.from(Y.encodeStateAsUpdate(a.doc)).includes(Buffer.from(MARK))).toBe(true);
  });

  it('awareness reaches the others and is encrypted on the wire', async () => {
    const srv = await testServer('awareness');
    servers.push(srv);
    const MARK = 'CURSOR-MARKER-91b';
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys, { user: { id: 'ua', name: 'Anna ' + MARK, color: '#e11d48' } }));
    const b = track(await client(srv, docId, keys, { user: { id: 'ub', name: 'Ben', color: '#2563eb' } }));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    const sniff = await rawClient(srv.url, docId, keys.docKey);
    a.awareness.setLocalStateField('cursor', { anchor: { opaque: [1, 2, 3] }, head: 7, label: MARK });
    await waitFor(() => {
      const s = b.awareness.getStates().get(a.doc.clientID) as { user?: { name: string }; cursor?: { head: number } } | undefined;
      return s?.cursor?.head === 7;
    });
    const sa = b.awareness.getStates().get(a.doc.clientID) as Record<string, any>;
    expect(sa.user).toEqual({ id: 'ua', name: 'Anna ' + MARK, color: '#e11d48' });
    expect(sa.cursor).toEqual({ anchor: { opaque: [1, 2, 3] }, head: 7, label: MARK });
    expect((a.awareness.getStates().get(b.doc.clientID) as Record<string, any>).user.name).toBe('Ben');

    await waitFor(() => sniff.messages.some((m) => m.t === 'awareness'));
    const frames = sniff.frames.filter((f) => f[0] === 0x46);
    expect(frames.length).toBeGreaterThan(0);
    for (const f of frames) expect(Buffer.from(f).includes(Buffer.from(MARK))).toBe(false);
    // ... but whoever holds the doc key can read it
    const key = await importDocKey(keys.docKey);
    // (any frame: the last one may be Ben's answer to the sniffer's join)
    await waitFor(() => sniff.messages.filter((m) => m.t === 'awareness').length >= 1);
    let seen = false;
    for (let i = 0; i < 100 && !seen; i++) {
      for (const m of sniff.messages.filter((x) => x.t === 'awareness') as { ct: Uint8Array }[]) {
        if (Buffer.from(await decrypt(key, m.ct, aadFor('awareness', docId))).includes(Buffer.from(MARK))) seen = true;
      }
      if (!seen) await sleep(50);
    }
    expect(seen).toBe(true);
    // and awareness is never stored
    expect(dbBytes(srv.store.file).includes(Buffer.from('Anna'))).toBe(false);
    sniff.close();

    // leaving removes presence on the other side
    await a.close();
    opened = opened.filter((o) => o !== a);
    await waitFor(() => !b.awareness.getStates().has(a.doc.clientID));
  });
});

describe('password links', () => {
  it('wrong password is rejected, the right one opens the document', async () => {
    const srv = await testServer('password');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    a.doc.getText('t').insert(0, 'Vertrag');
    await a.whenSynced();
    // real Argon2id cost here
    const { slot } = await setPasswordLink({ serverUrl: srv.url, docId, keys, password: 'richtig horse 42' });
    expect(keysFromFragment('#p=1')).toEqual({ password: slot });

    await expect(unlockPasswordLink({ serverUrl: srv.url, docId, password: 'falsch' })).rejects.toBeInstanceOf(WrongPasswordError);
    const k = await unlockPasswordLink({ serverUrl: srv.url, docId, password: 'richtig horse 42' });
    expect(k.signKey).toBeUndefined(); // view link
    expect(k.docKey).toBe(keys.docKey);
    const v = track(await client(srv, docId, k));
    await v.whenSynced();
    expect(text(v)).toBe('Vertrag');
    expect(v.readOnly).toBe(true);

    // edit password in its own slot
    await setPasswordLink({ serverUrl: srv.url, docId, keys, password: 'edit pw', slot: 'team', edit: true, params: FAST, allowWeak: true });
    const ke = await unlockPasswordLink({ serverUrl: srv.url, docId, password: 'edit pw', slot: 'team' });
    expect(ke.signKey).toBe(keys.signKey);

    // only editors may set passwords: a forged PUT is refused
    const res = await fetch(`${srv.url}/v1/docs/${docId}/passwords/evil`, {
      method: 'PUT',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ salt: 'A'.repeat(22), params: 'argon2id$v=19$m=64,t=1,p=1', authHash: 'A'.repeat(43), wrapped: 'AAAA', sig: 'A'.repeat(86) }),
    });
    expect(res.status).toBe(403);

    // revoke
    expect(await removePasswordLink({ serverUrl: srv.url, docId, keys, slot: 'team' })).toBe(true);
    await expect(unlockPasswordLink({ serverUrl: srv.url, docId, password: 'edit pw', slot: 'team' })).rejects.toMatchObject({ status: 404 });
  });
});

describe('limits', () => {
  it('password tries are rate limited per doc and IP', async () => {
    const srv = await testServer('pwlimit', { pwFailPerDocIp: 3, pwFailPerDoc: 100 });
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    await setPasswordLink({ serverUrl: srv.url, docId, keys, password: 'secret', params: FAST, allowWeak: true });
    for (let i = 0; i < 3; i++) {
      await expect(unlockPasswordLink({ serverUrl: srv.url, docId, password: 'nope' + i })).rejects.toBeInstanceOf(WrongPasswordError);
    }
    const e = await unlockPasswordLink({ serverUrl: srv.url, docId, password: 'secret' }).catch((x) => x);
    expect(e).toBeInstanceOf(SyncHttpError);
    expect(e.status).toBe(429);
    expect(e.retryAfterMs).toBeGreaterThan(0);
    // another document is not affected
    const d2 = await createDocument(srv.url);
    await setPasswordLink({ serverUrl: srv.url, docId: d2.docId, keys: d2.keys, password: 'x', params: FAST, allowWeak: true });
    expect((await unlockPasswordLink({ serverUrl: srv.url, docId: d2.docId, password: 'x' })).docKey).toBe(d2.keys.docKey);
  });

  it('per-doc failures (all IPs) slow every try down but never lock the right password out (SEC-14)', async () => {
    const srv = await testServer('pwdoc', { pwFailPerDocIp: 100, pwFailPerDoc: 4, pwDocDelayMs: 300 });
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    await setPasswordLink({ serverUrl: srv.url, docId, keys, password: 'secret', params: FAST, allowWeak: true });
    for (let i = 0; i < 4; i++) await unlockPasswordLink({ serverUrl: srv.url, docId, password: 'n' + i }).catch(() => {});
    const t0 = Date.now();
    expect((await unlockPasswordLink({ serverUrl: srv.url, docId, password: 'secret' })).docKey).toBe(keys.docKey);
    expect(Date.now() - t0).toBeGreaterThanOrEqual(290);
  });

  it('message rate limit per IP: excess frames get rate_limited, edits still arrive later', async () => {
    const srv = await testServer('msglimit', { msgRate: 20, msgBurst: 30 });
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const raw = await rawClient(srv.url, docId, keys.docKey);
    for (let i = 0; i < 60; i++) raw.send({ t: 'awareness', ct: new Uint8Array(40) });
    await waitFor(() => raw.messages.filter((m) => m.t === 'error' && m.code === 'rate_limited').length >= 25);
    raw.close();
    await sleep(1500); // refill
    const a = track(await client(srv, docId, keys, { sendDelay: 0 }));
    const b = track(await client(srv, docId, keys));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    for (let i = 0; i < 80; i++) {
      a.doc.getText('t').insert(0, 'x');
      await sleep(1);
    }
    await waitFor(() => text(b).length === 80, 20000, 'all edits despite rate limit');
  });

  it('message size, document size and connections are capped', async () => {
    const srv = await testServer('sizelimit', { maxMessage: 64 * 1024, maxEntry: 64 * 1024, maxDoc: 200 * 1024, maxConnPerIp: 6 });
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const errors: string[] = [];
    const a = track(await client(srv, docId, keys));
    a.onError((e) => errors.push(e.code));
    await a.whenSynced();
    // one change over the entry limit: refused on the client before sending
    a.doc.getText('t').insert(0, 'y'.repeat(100 * 1024));
    await waitFor(() => errors.includes('too_large'));
    // many changes: the document fills up and the server says doc_too_large
    for (let i = 0; i < 8; i++) {
      a.doc.getText('t').insert(0, String(i).repeat(40 * 1024));
      await sleep(20);
    }
    await waitFor(() => errors.includes('doc_too_large'), 10000);
    expect(srv.store.getDoc(docId)!.bytes).toBeLessThanOrEqual(200 * 1024);

    // an oversized raw frame closes the socket
    const raw = await rawClient(srv.url, docId, keys.docKey);
    raw.sendRaw(new Uint8Array(70 * 1024));
    await waitFor(() => raw.closed() !== null);
    expect(raw.closed()!.code).toBe(1009);

    // connections per IP
    const socks: WebSocket[] = [];
    let refused = 0;
    for (let i = 0; i < 8; i++) {
      const ws = new WebSocket(srv.url.replace('http', 'ws') + '/v1/ws');
      socks.push(ws);
      ws.onerror = () => refused++;
    }
    await waitFor(() => refused >= 3, 5000, 'refused connections');
    for (const s of socks) s.close();
  });

  it('a full server log is freed by an automatic snapshot', async () => {
    const srv = await testServer('docfull', { maxDoc: 30 * 1024 });
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const errors: string[] = [];
    const a = track(await client(srv, docId, keys, { compactEvery: 0, sendDelay: 0 }));
    const b = track(await client(srv, docId, keys));
    a.onError((e) => errors.push(e.code));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    // the same key is overwritten again and again: the state stays tiny, the log grows
    for (let i = 0; i < 120; i++) {
      a.doc.getMap('m').set('v', `${i}:` + 'z'.repeat(300));
      await a.whenSynced();
    }
    await waitFor(() => (b.doc.getMap('m').get('v') as string)?.startsWith('119:'));
    expect(a.provider.stats.snapshots).toBeGreaterThan(0);
    expect(errors).not.toContain('doc_too_large');
    expect(srv.store.getDoc(docId)!.bytes).toBeLessThanOrEqual(30 * 1024);
  });

  it('document creation per IP is limited; health endpoint answers', async () => {
    const srv = await testServer('createlimit', { createPerHour: 3 });
    servers.push(srv);
    for (let i = 0; i < 3; i++) await createDocument(srv.url);
    await expect(createDocument(srv.url)).rejects.toMatchObject({ status: 429 });
    const h = await (await fetch(srv.url + '/health')).json();
    expect(h).toMatchObject({ ok: true, protocol: 4 });
  });
});

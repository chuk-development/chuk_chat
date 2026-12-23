import { afterEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import {
  ENTRY_KIND,
  aadFor,
  encodeRoster,
  ownerClaimMessage,
  toB64u,
  chainLinkInput,
  encrypt,
  entryMessage,
  fromB64u,
  generateSigningKeys,
  importDocKey,
  sha256,
  sign,
} from '@office/crypto';
import {
  MemoryStore,
  RemoteOrigin,
  createDocument,
  createLocalDocument,
  getDocMeta,
  openDocument,
  type DocKeys,
  type EntryAuthor,
  type OpenedDocument,
} from '../../src/index';
import { rawClient, sleep, testServer, waitFor } from '../helpers';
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
const comments = (o: OpenedDocument) => [...o.doc.getMap('comments').keys()].sort();
let n = 0;
const open = async (srv: { url: string }, docId: string, keys: DocKeys, name = `User ${n}`) =>
  track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: `u${n++}`, name, color: '#3366ff' }, store: new MemoryStore() }));

async function ownerDoc(name: string) {
  const srv = await testServer(name);
  servers.push(srv);
  const store = new MemoryStore();
  // 'open': these tests use raw protocol clients that join with the read token only (strict is the default since protocol 4)
  const { docId, keys } = await createLocalDocument({ serverUrl: srv.url, store, user: { id: 'anna', name: 'Anna' }, policy: 'open' });
  const owner = track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'anna', name: 'Anna', color: '#111111' }, store }));
  await owner.whenSynced();
  return { srv, docId, keys, owner };
}

/** A raw update (signed by any key) sent straight to the server, as a hostile member's own client would. */
async function rawUpdate(srv: { url: string }, docId: string, keys: DocKeys, signKey: string, signer: string, change: (d: Y.Doc) => void, base: OpenedDocument) {
  const d = new Y.Doc();
  Y.applyUpdate(d, Y.encodeStateAsUpdate(base.doc));
  const sv = Y.encodeStateVector(d);
  change(d);
  const update = Y.encodeStateAsUpdate(d, sv);
  const ct = await encrypt(await importDocKey(keys.docKey as string), update, aadFor('update', docId));
  const r = await rawClient(srv.url, docId, keys.docKey as string);
  const sig = sign(signKey, entryMessage(ENTRY_KIND.update, docId, 0, r.head.seq, r.head.hash, await sha256(ct)));
  r.send({ t: 'update', req: 1, baseSeq: r.head.seq, baseHash: r.head.hash, ct, sig, signer: fromB64u(signer) });
  await waitFor(() => r.messages.some((m) => (m.t === 'ack' || m.t === 'error') && (m as { req?: number }).req === 1), 5000, 'raw reply');
  const reply = r.messages.find((m) => (m.t === 'ack' || m.t === 'error') && (m as { req?: number }).req === 1)!;
  r.close();
  return reply;
}

describe('roles: commenter', () => {
  it('a commenter can comment, cannot change the text; a forged text change with the comment key is dropped by everyone', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('role-comment');
    owner.doc.getText('t').insert(0, 'Vertrag');
    await waitFor(() => owner.provider.pendingCount === 0 && owner.status() === 'synced');
    const link = await owner.links.create({ role: 'comment', label: 'Kommentar-Link' });
    expect(link.keys.role).toBe('comment');
    expect(link.keys.signKey).toBeUndefined();
    expect(link.fragment).toContain('r=comment');
    const editor = await open(srv, docId, { docKey: keys.docKey, signKey: keys.signKey, verifyKey: keys.verifyKey }, 'Link-Editor');
    const c = await open(srv, docId, link.keys, 'Kommentator');
    await c.whenSynced();
    expect(c.readOnly).toBe(true);
    expect(c.canComment).toBe(true);
    expect(c.role()).toBe('comment');

    // the commenter's own UI: a text edit stays local, a comment goes out
    const errors: string[] = [];
    c.onError((e) => errors.push(e.code));
    c.doc.getText('t').insert(0, 'BOESE ');
    expect(errors).toContain('read_only');
    c.doc.transact(() => {
      const m = new Y.Map<unknown>();
      m.set('text', 'Bitte Seite 2 prüfen');
      c.doc.getMap('comments').set('c1', m);
    });
    await waitFor(() => comments(owner).includes('c1') && comments(editor).includes('c1'), 5000, 'comment arrives');
    expect(text(owner)).toBe('Vertrag');

    // a hostile commenter signs a text change with the comment key: the server stores it (it cannot read it) ...
    const roleEvents: string[] = [];
    owner.onIntegrity((e) => roleEvents.push(e.kind));
    const reply = await rawUpdate(srv, docId, keys, link.keys.memberKey!, c.provider.memberList.find((m) => m.self)!.key, (d) => d.getText('t').insert(0, 'GEFAELSCHT '), owner);
    expect(reply.t).toBe('ack');
    // ... every client checks the changed roots and drops it
    await waitFor(() => owner.provider.seq === srv.store.getDoc(docId)!.head_seq && editor.provider.seq === owner.provider.seq, 5000);
    await sleep(100);
    expect(text(owner)).toBe('Vertrag');
    expect(text(editor)).toBe('Vertrag');
    expect(roleEvents).toContain('role');
    expect(owner.integrity().ok).toBe(true); // a warning, not a halt
    // a fresh client after that entry drops it too
    const late = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey }, 'Spaet');
    await late.whenSynced();
    expect(text(late)).toBe('Vertrag');
    expect(comments(late)).toEqual(['c1']);

    // a comment key cannot make versions or snapshots (server refuses)
    await expect(c.versions.create('nope')).rejects.toThrow(/read-only/);
  });

  it('the comment roots are a config list', async () => {
    const { srv, docId, owner } = await ownerDoc('role-comment-roots');
    const link = await owner.links.create({ role: 'comment' });
    const c = track(
      await openDocument({ serverUrl: srv.url, docId, keys: link.keys, user: { id: 'c', name: 'C', color: '#000' }, store: new MemoryStore(), commentRoots: ['notes'] }),
    );
    await c.whenSynced();
    c.doc.getMap('notes').set('n1', 'ok');
    c.doc.getMap('comments').set('x', 'not allowed by this list');
    // the owner (default list) keeps "notes"? No: it uses its own list; with the default list "notes" is not a comment root
    await sleep(300);
    expect(owner.doc.getMap('comments').has('x')).toBe(false);
  });
});

describe('members: own keys, authorship, revoke', () => {
  it('per-member keys: the history shows the real author; versions are signed by the member', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('members-author');
    const bert = generateSigningKeys();
    await owner.members.add({ key: bert.verifyKey, role: 'edit', id: 'bert', name: 'Bert' });
    expect(owner.members.list().map((m) => [m.name, m.role])).toEqual([
      ['Anna', 'owner'],
      ['Bert', 'edit'],
    ]);
    const b = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey, memberKey: bert.signKey, role: 'edit' }, 'Bert lokal');
    await b.whenSynced();
    expect(b.readOnly).toBe(false);
    expect(b.role()).toBe('edit');

    const origins: (EntryAuthor | null)[] = [];
    owner.doc.on('afterTransaction', (tr: Y.Transaction) => {
      if (tr.origin instanceof RemoteOrigin) origins.push(tr.origin.author);
    });
    owner.doc.getText('t').insert(0, 'Anna schreibt. ');
    await waitFor(() => owner.provider.pendingCount === 0 && owner.status() === 'synced');
    const v1 = await owner.versions.create('Annas Stand');
    await waitFor(() => text(b).includes('Anna'));
    b.doc.getText('t').insert(text(b).length, 'Bert ergänzt.');
    await waitFor(() => text(owner).includes('Bert ergänzt'), 5000);
    const v2 = await b.versions.create('Berts Stand');
    expect(v1.signedBy?.name).toBe('Anna');
    expect(v2.signedBy?.name).toBe('Bert');

    // remote changes carry the author in tr.origin
    expect(origins.some((a) => a?.name === 'Bert' && a.role === 'edit')).toBe(true);

    // version list: signed authors (not the self-declared name in the version meta)
    const list = await owner.versions.list();
    expect(list.find((v) => v.id === v2.id)?.signedBy).toMatchObject({ name: 'Bert', role: 'edit', key: bert.verifyKey });
    expect(list.find((v) => v.id === v2.id)?.author).toBe('Bert');
    // who changed what between the two versions
    const ch = await owner.versions.changes(v2.id);
    expect(ch.linked).toBe(true);
    expect(ch.authors.map((a) => a.name)).toContain('Bert');
    expect(ch.authors.map((a) => a.name)).not.toContain('Anna');
    const ch1 = await owner.versions.changes(v1.id);
    expect(ch1.authors.map((a) => a.name)).toContain('Anna');
    // anyone with an edit link (doc sign key) is the anonymous link member
    const anon = await open(srv, docId, { docKey: keys.docKey, signKey: keys.signKey, verifyKey: keys.verifyKey }, 'Anonym');
    await anon.whenSynced();
    anon.doc.getText('t').insert(0, '* ');
    await waitFor(() => text(owner).startsWith('* '), 5000);
    const all = await owner.authors(0, owner.provider.seq);
    expect(all.authors.map((a) => a.role).sort()).toEqual(['edit', 'link', 'owner']);
  });

  it('a removed member: its updates are refused by the server; a hostile server that relays one anyway is not believed', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('members-revoke');
    const eve = generateSigningKeys();
    await owner.members.add({ key: eve.verifyKey, role: 'edit', id: 'eve', name: 'Eve' });
    const e = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey, memberKey: eve.signKey, role: 'edit' }, 'Eve');
    await e.whenSynced();
    e.doc.getText('t').insert(0, 'vorher ');
    await waitFor(() => text(owner) === 'vorher ');
    await owner.members.remove(eve.verifyKey);
    expect(owner.members.list().map((m) => m.name)).toEqual(['Anna']);
    // Eve's client still has her key: the server refuses her next change
    const errors: string[] = [];
    e.onError((x) => errors.push(x.code));
    await waitFor(() => e.provider.memberList.length === 1, 5000, 'eve sees the new list');
    const reply = await rawUpdate(srv, docId, keys, eve.signKey, eve.verifyKey, (d) => d.getText('t').insert(0, 'danach '), owner);
    expect(reply).toMatchObject({ t: 'error', code: 'forbidden' });
    // a hostile server appends one anyway (straight into its store) and relays it
    const live = srv.liveDoc(docId)!;
    const d = new Y.Doc();
    Y.applyUpdate(d, Y.encodeStateAsUpdate(owner.doc));
    const sv = Y.encodeStateVector(d);
    d.getText('t').insert(0, 'GEFAELSCHT ');
    const ct = await encrypt(await importDocKey(keys.docKey as string), Y.encodeStateAsUpdate(d, sv), aadFor('update', docId));
    const bodyHash = await sha256(ct);
    const sig = sign(eve.signKey, entryMessage(ENTRY_KIND.update, docId, 0, live.head_seq, live.head_hash, bodyHash));
    const seq = live.head_seq + 1;
    const hash = await sha256(chainLinkInput(live.head_hash, seq, 0, live.head_seq, live.head_hash, bodyHash, sig));
    srv.store.appendEntry(live, { kind: 0, baseSeq: live.head_seq, baseHash: live.head_hash, bodyHash, sig, body: ct, signer: fromB64u(eve.verifyKey) }, hash);
    const late = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey }, 'Spaet');
    const kinds: string[] = [];
    late.onIntegrity((x) => kinds.push(x.kind));
    await late.whenSynced();
    expect(text(late)).toBe('vorher ');
    expect(kinds).toContain('role');
  });

  it('rekey: a member swaps its key; the old key can no longer write', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('members-rekey');
    const tmp = generateSigningKeys();
    await owner.members.add({ key: tmp.verifyKey, role: 'edit', id: 'carl', name: 'Carl' });
    const c = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey, memberKey: tmp.signKey, role: 'edit' }, 'Carl');
    await c.whenSynced();
    const fresh = await c.members.rekey();
    expect(fresh.memberKey).not.toBe(tmp.signKey);
    await waitFor(() => owner.members.list().some((m) => m.name === 'Carl' && m.key !== tmp.verifyKey), 5000);
    c.doc.getText('t').insert(0, 'mit neuem Schlüssel');
    await waitFor(() => text(owner) === 'mit neuem Schlüssel', 5000);
    const reply = await rawUpdate(srv, docId, keys, tmp.signKey, tmp.verifyKey, (d) => d.getText('t').insert(0, 'alt '), owner);
    expect(reply).toMatchObject({ t: 'error', code: 'forbidden' });
  });

  it('an old document without a member list: the sign key holder claims ownership', async () => {
    const srv = await testServer('members-claim');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = await open(srv, docId, keys, 'Alt');
    await a.whenSynced();
    expect(a.members.list()).toEqual([]);
    a.doc.getText('t').insert(0, 'vor dem Anspruch ');
    const k = await a.members.claim();
    expect(k.role).toBe('owner');
    expect(a.members.list()).toHaveLength(1);
    a.doc.getText('t').insert(0, 'danach ');
    await waitFor(() => a.provider.pendingCount === 0 && a.status() === 'synced');
    const b = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey }, 'Leser');
    await b.whenSynced();
    expect(b.members.list()[0].role).toBe('owner');
    const who = await b.authors(0, b.provider.seq);
    expect(who.authors.map((x) => x.role).sort()).toEqual(['link', 'owner']);
    await expect(a.members.claim()).rejects.toMatchObject({ code: 'conflict' });
  });

  it('the server checks member list changes: signer, owner claim, rev order', async () => {
    const srv = await testServer('members-server-checks');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const r = await rawClient(srv.url, docId, keys.docKey as string);
    const owner = generateSigningKeys();
    const evil = generateSigningKeys();
    const send = async (req: number, body: Uint8Array, signKey: string, signer: string) => {
      const sig = sign(signKey, entryMessage(ENTRY_KIND.roster, docId, 0, r.head.seq, r.head.hash, await sha256(body)));
      r.send({ t: 'roster', req, baseSeq: r.head.seq, baseHash: r.head.hash, body, sig, signer: fromB64u(signer) });
      await waitFor(() => r.messages.some((m) => (m.t === 'ack' || m.t === 'error') && (m as { req?: number }).req === req), 5000);
      return r.messages.find((m) => (m.t === 'ack' || m.t === 'error') && (m as { req?: number }).req === req)!;
    };
    const set = (rev: number, own: string, claim?: string) => encodeRoster({ v: 1, op: 'set', rev, owner: own, members: [{ k: own, r: 'owner' }], ...(claim ? { claim } : {}) });
    // no claim, a claim by another key than the doc key, signed by someone else than the owner
    expect(await send(1, set(1, owner.verifyKey), owner.signKey, owner.verifyKey)).toMatchObject({ code: 'forbidden' });
    const badClaim = toB64u(sign(evil.signKey, ownerClaimMessage(docId, 0, fromB64u(owner.verifyKey))));
    expect(await send(2, set(1, owner.verifyKey, badClaim), owner.signKey, owner.verifyKey)).toMatchObject({ code: 'bad_signature' });
    const claim = toB64u(sign(keys.signKey!, ownerClaimMessage(docId, 0, fromB64u(owner.verifyKey))));
    expect(await send(3, set(1, owner.verifyKey, claim), evil.signKey, evil.verifyKey)).toMatchObject({ code: 'forbidden' });
    expect(await send(4, set(1, owner.verifyKey, claim), owner.signKey, owner.verifyKey)).toMatchObject({ t: 'ack', seq: 1 });
    r.close();
    const r2 = await rawClient(srv.url, docId, keys.docKey as string);
    expect(r2.messages.some((m) => m.t === 'rosters')).toBe(true);
    const sig = sign(owner.signKey, entryMessage(ENTRY_KIND.roster, docId, 0, r2.head.seq, r2.head.hash, await sha256(set(3, owner.verifyKey))));
    r2.send({ t: 'roster', req: 9, baseSeq: r2.head.seq, baseHash: r2.head.hash, body: set(3, owner.verifyKey), sig, signer: fromB64u(owner.verifyKey) });
    await waitFor(() => r2.messages.some((m) => m.t === 'error' && m.req === 9));
    expect(r2.messages.find((m) => m.t === 'error' && m.req === 9)).toMatchObject({ code: 'conflict' });
    r2.close();
  });

  it('metadata written by a member stays readable after that member is removed', async () => {
    const { srv, docId, keys, owner } = await ownerDoc('members-meta');
    const m = generateSigningKeys();
    await owner.members.add({ key: m.verifyKey, role: 'edit', id: 'mia', name: 'Mia' });
    const c = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey, memberKey: m.signKey, role: 'edit' }, 'Mia');
    await c.whenSynced();
    await c.meta.set({ title: 'Von Mia benannt' });
    await waitFor(() => owner.meta.get()?.title === 'Von Mia benannt', 5000);
    await owner.members.remove(m.verifyKey);
    const late = await open(srv, docId, { docKey: keys.docKey, verifyKey: keys.verifyKey }, 'Spaet');
    const errs: string[] = [];
    late.onError((e) => errs.push(e.code));
    await late.whenSynced();
    expect(late.meta.get()?.title).toBe('Von Mia benannt');
    expect(errs).not.toContain('bad_meta');
    expect((await getDocMeta({ serverUrl: srv.url, docId, keys }))?.title).toBe('Von Mia benannt');
    // the removed member cannot write a new one
    await expect(c.meta.set({ title: 'nach dem Entfernen' })).rejects.toBeTruthy();
  });
});

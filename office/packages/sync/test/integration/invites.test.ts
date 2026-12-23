import crypto from 'node:crypto';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { afterAll, afterEach, beforeAll, describe, expect, it } from 'vitest';
import { randomBytes } from '@office/crypto';
import { AccountIndex, MemoryStore, acceptInvite, createLocalDocument, openDocument, type OpenedDocument } from '../../src/index';
import { testServer, waitFor } from '../helpers';
import type { RunningServer } from '@office/server';

// --- a mock of Supabase's JWKS endpoint (EdDSA keys, like a new Supabase project) ----------
const ed = crypto.generateKeyPairSync('ed25519');
let jwksServer: http.Server;
let jwksUrl = '';
beforeAll(async () => {
  jwksServer = http.createServer((_req, res) => {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ keys: [{ ...ed.publicKey.export({ format: 'jwk' }), kid: 'ed-1', alg: 'EdDSA', use: 'sig' }] }));
  });
  await new Promise<void>((r) => jwksServer.listen(0, '127.0.0.1', () => r()));
  jwksUrl = `http://127.0.0.1:${(jwksServer.address() as AddressInfo).port}/auth/v1/.well-known/jwks.json`;
});
afterAll(() => jwksServer.close());

function token(sub: string) {
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const h = b64({ alg: 'EdDSA', typ: 'JWT', kid: 'ed-1' });
  const p = b64({ sub, aud: 'authenticated', role: 'authenticated', iat: now, exp: now + 600 });
  return `${h}.${p}.${crypto.sign(null, Buffer.from(`${h}.${p}`), ed.privateKey).toString('base64url')}`;
}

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

describe('invite by account (inbox, mock JWKS)', () => {
  it('alice invites bob as editor; bob accepts, swaps the key, edits; the history names him', async () => {
    const srv = await testServer('invite', { jwksUrl });
    servers.push(srv);
    const alice = new AccountIndex({ serverUrl: srv.url, accessToken: () => token('alice'), secret: randomBytes(32) });
    const bob = new AccountIndex({ serverUrl: srv.url, accessToken: () => token('bob'), secret: randomBytes(32) });
    await alice.publishBoxKey();
    await bob.publishBoxKey();

    const store = new MemoryStore();
    const { docId, keys } = await createLocalDocument({
      serverUrl: srv.url,
      store,
      accessToken: () => token('alice'),
      policy: 'strict',
      meta: { title: 'Angebot', type: 'docs', ownerName: 'Alice' },
      user: { id: 'alice', name: 'Alice' },
    });
    const a = track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'alice', name: 'Alice', color: '#111' }, store }));
    await a.whenSynced();
    a.doc.getText('t').insert(0, 'Entwurf');
    await waitFor(() => a.provider.pendingCount === 0 && a.status() === 'synced');

    // the inviter sees the fingerprint of the box key the server hands out; bob reads his own out of band
    const box = await alice.lookup('bob');
    expect(box.fingerprint).toBe(await bob.ownFingerprint());
    const sent = await alice.invite({ source: a, to: 'bob', role: 'edit', name: 'Bob', title: 'Angebot', type: 'docs', fromName: 'Alice', expectFingerprint: box.fingerprint });
    expect(a.members.list().map((m) => [m.name, m.role])).toEqual([
      ['Alice', 'owner'],
      ['Bob', 'edit'],
    ]);

    // bob: the invitation waits in the inbox until he accepts
    await bob.sync();
    const [inv] = bob.invites();
    expect(inv).toMatchObject({ docId, role: 'edit', title: 'Angebot', from: { sub: 'alice', name: 'Alice' } });
    expect(inv.memberFingerprint).toBe(sent.fingerprint);
    expect(bob.list()).toEqual([]);
    const entry = await acceptInvite(bob, inv.id, { serverUrl: srv.url, user: { id: 'bob', name: 'Bob', color: '#222' } });
    expect(entry.keys.memberKey).toBeTruthy();
    expect(entry.keys.memberKey).not.toBe(inv.keys.memberKey); // swapped: alice no longer knows bob's signing key
    expect(bob.invites()).toEqual([]);
    // another device of bob sees the document in the index
    const bob2 = new AccountIndex({ serverUrl: srv.url, accessToken: () => token('bob'), secret: (bob as unknown as { o: { secret: Uint8Array } }).o.secret });
    expect((await bob2.sync()).map((e) => e.docId)).toEqual([docId]);

    // bob edits with his own key (strict document: he joins as a member)
    const b = track(await openDocument({ serverUrl: srv.url, docId, keys: entry.keys, user: { id: 'bob', name: 'Bob', color: '#222' }, store: new MemoryStore() }));
    await b.whenSynced();
    expect(b.provider.access.joinedAs).toBe('member:edit');
    b.doc.getText('t').insert(text(b).length, ' von Bob');
    await waitFor(() => text(a) === 'Entwurf von Bob', 5000);
    const who = await a.authors(0, a.provider.seq);
    const bobKey = b.provider.memberList.find((m) => m.self)!.key;
    expect(who.authors.some((x) => x.name === 'Bob' && x.key === bobKey && x.role === 'edit')).toBe(true);
    // the old invitation key is gone from the member list
    expect(a.members.list().map((m) => m.key)).not.toContain(sent.inviteKey);
  });

  it('decline, and a box key with another fingerprint is refused', async () => {
    const srv = await testServer('invite-decline', { jwksUrl });
    servers.push(srv);
    const alice = new AccountIndex({ serverUrl: srv.url, accessToken: () => token('alice'), secret: randomBytes(32) });
    const carol = new AccountIndex({ serverUrl: srv.url, accessToken: () => token('carol'), secret: randomBytes(32) });
    await carol.publishBoxKey();
    const store = new MemoryStore();
    const { docId, keys } = await createLocalDocument({ serverUrl: srv.url, store, accessToken: () => token('alice') });
    const a = track(await openDocument({ serverUrl: srv.url, docId, keys, user: { id: 'alice', name: 'Alice', color: '#111' }, store }));
    await a.whenSynced();
    await expect(alice.invite({ source: a, to: 'carol', role: 'view', expectFingerprint: 'AAAA-BBBB-CCCC-DDDD' })).rejects.toMatchObject({ code: 'fingerprint_mismatch' });
    await alice.invite({ source: a, to: 'carol', role: 'comment' });
    await carol.sync();
    const [inv] = carol.invites();
    expect(inv.role).toBe('comment');
    await carol.declineInvite(inv.id);
    await carol.sync();
    expect(carol.invites()).toEqual([]);
    expect(carol.list()).toEqual([]);
    // inviting an account that never published a box key fails cleanly
    await expect(alice.invite({ source: a, to: 'nobody', role: 'view' })).rejects.toMatchObject({ status: 404 });
  });
});

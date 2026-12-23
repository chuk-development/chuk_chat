import { describe, expect, it } from 'vitest';
import {
  ENTRY_KIND,
  decodeCredential,
  decodeLinkToken,
  decodeRoster,
  decodeShareFragment,
  encodeCredential,
  encodeLinkToken,
  encodeRoster,
  encodeShareFragment,
  entryMessage,
  exportDocKey,
  fromB64u,
  generateDocKey,
  generateSigningKeys,
  joinMessage,
  keyFingerprint,
  linkPolicyMessage,
  linkPutMessage,
  linkRecordBody,
  linkRevokeMessage,
  openRosterInfo,
  ownerClaimMessage,
  randomBytes,
  rekeyMessage,
  roleCan,
  rosterStep,
  sealRosterInfo,
  sign,
  toB64u,
  verify,
  type RosterRecord,
} from '../src/index';

const ctx = { docId: 'doc-roster-test-1234', epoch: 0 };

function setRecord(rev: number, owner: string, members: { k: string; r: 'owner' | 'edit' | 'comment' | 'view' }[], claim?: string): RosterRecord {
  return { v: 1, op: 'set', rev, owner, members, ...(claim ? { claim } : {}) };
}

describe('roster records', () => {
  const doc = generateSigningKeys();
  const owner = generateSigningKeys();
  const ed = generateSigningKeys();
  const com = generateSigningKeys();

  it('the first roster needs an owner claim signed by the doc key', () => {
    const claim = toB64u(sign(doc.signKey, ownerClaimMessage(ctx.docId, 0, fromB64u(owner.verifyKey))));
    const rec = setRecord(1, owner.verifyKey, [{ k: owner.verifyKey, r: 'owner' }, { k: ed.verifyKey, r: 'edit' }], claim);
    const back = decodeRoster(encodeRoster(rec));
    const step = rosterStep(null, back, ctx);
    expect(step.signer).toBe(owner.verifyKey);
    expect(step.checks).toHaveLength(1);
    expect(step.checks[0].by).toBe('doc');
    expect(verify(doc.verifyKey, step.checks[0].msg, step.checks[0].sig)).toBe(true);
    expect(step.next.members.get(ed.verifyKey)).toBe('edit');
    expect(() => rosterStep(null, setRecord(1, owner.verifyKey, [{ k: owner.verifyKey, r: 'owner' }]), ctx)).toThrow(/claim/);
  });

  it('later rosters: rev + 1, same owner, signed by the owner', () => {
    const claim = toB64u(sign(doc.signKey, ownerClaimMessage(ctx.docId, 0, fromB64u(owner.verifyKey))));
    const s1 = rosterStep(null, setRecord(1, owner.verifyKey, [{ k: owner.verifyKey, r: 'owner' }], claim), ctx).next;
    const s2 = rosterStep(s1, setRecord(2, owner.verifyKey, [{ k: owner.verifyKey, r: 'owner' }, { k: com.verifyKey, r: 'comment' }]), ctx);
    expect(s2.signer).toBe(owner.verifyKey);
    expect(s2.checks).toHaveLength(0);
    expect(s2.next.members.get(com.verifyKey)).toBe('comment');
    expect(() => rosterStep(s1, setRecord(3, owner.verifyKey, [{ k: owner.verifyKey, r: 'owner' }]), ctx)).toThrow(/rev/);
    expect(() => rosterStep(s1, setRecord(2, ed.verifyKey, [{ k: ed.verifyKey, r: 'owner' }]), ctx)).toThrow(/owner/);
  });

  it('rekey: a member swaps its own key, the new key proves possession', () => {
    const claim = toB64u(sign(doc.signKey, ownerClaimMessage(ctx.docId, 0, fromB64u(owner.verifyKey))));
    const s1 = rosterStep(null, setRecord(1, owner.verifyKey, [{ k: owner.verifyKey, r: 'owner' }, { k: ed.verifyKey, r: 'edit' }], claim), ctx).next;
    const fresh = generateSigningKeys();
    const proof = toB64u(sign(fresh.signKey, rekeyMessage(ctx.docId, 2, fromB64u(ed.verifyKey), fromB64u(fresh.verifyKey))));
    const rec: RosterRecord = { v: 1, op: 'rekey', rev: 2, from: ed.verifyKey, to: fresh.verifyKey, proof };
    const st = rosterStep(s1, decodeRoster(encodeRoster(rec)), ctx);
    expect(st.signer).toBe(ed.verifyKey);
    expect(verify(fresh.verifyKey, st.checks[0].msg, st.checks[0].sig)).toBe(true);
    expect(st.next.members.has(ed.verifyKey)).toBe(false);
    expect(st.next.members.get(fresh.verifyKey)).toBe('edit');
    // the owner cannot be rekeyed, a key cannot take another member's key
    expect(() => rosterStep(s1, { ...rec, from: owner.verifyKey }, ctx)).toThrow();
    expect(() => rosterStep(s1, { ...rec, to: owner.verifyKey }, ctx)).toThrow();
  });

  it('decodeRoster refuses broken shapes', () => {
    const k = generateSigningKeys().verifyKey;
    const bad = [
      { v: 2, op: 'set', rev: 1, owner: k, members: [{ k, r: 'owner' }] },
      { v: 1, op: 'set', rev: 0, owner: k, members: [{ k, r: 'owner' }] },
      { v: 1, op: 'set', rev: 1, owner: k, members: [] },
      { v: 1, op: 'set', rev: 1, owner: k, members: [{ k, r: 'owner' }, { k, r: 'edit' }] },
      { v: 1, op: 'set', rev: 1, owner: k, members: [{ k, r: 'admin' }] },
      { v: 1, op: 'other', rev: 1 },
    ];
    for (const b of bad) expect(() => decodeRoster(new TextEncoder().encode(JSON.stringify(b)))).toThrow();
    expect(() => decodeRoster(new TextEncoder().encode('{nope'))).toThrow();
  });

  it('roster entries have their own signed message kind', () => {
    const m = entryMessage(ENTRY_KIND.roster, 'd', 0, 1, new Uint8Array(32), new Uint8Array(32));
    const u = entryMessage(ENTRY_KIND.update, 'd', 0, 1, new Uint8Array(32), new Uint8Array(32));
    expect(new TextDecoder().decode(m)).toContain('office/entry-roster/v1');
    expect(m).not.toEqual(u);
  });

  it('roles', () => {
    expect(roleCan.update('comment')).toBe(true);
    expect(roleCan.edit('comment')).toBe(false);
    expect(roleCan.update('view')).toBe(false);
    expect(roleCan.edit('owner')).toBe(true);
  });

  it('roster info is encrypted and bound to doc, epoch and rev', async () => {
    const key = await exportDocKey(await generateDocKey());
    const ct = await sealRosterInfo(key, ctx.docId, 0, 3, { m: { abc: { id: 'u1', name: 'Anna' } } });
    expect((await openRosterInfo(key, ctx.docId, 0, 3, ct)).m.abc.name).toBe('Anna');
    await expect(openRosterInfo(key, ctx.docId, 0, 4, ct)).rejects.toThrow();
  });
});

describe('credentials and link tokens', () => {
  it('link and member credentials round-trip', () => {
    const secret = randomBytes(32);
    const c = decodeCredential(encodeCredential({ kind: 'link', id: 'abcdEFGH12', secret }));
    expect(c).toMatchObject({ kind: 'link', id: 'abcdEFGH12' });
    const m = generateSigningKeys();
    const ts = Date.now();
    const sig = sign(m.signKey, joinMessage('doc', ts));
    const d = decodeCredential(encodeCredential({ kind: 'member', key: fromB64u(m.verifyKey), ts, sig }));
    expect(d.kind === 'member' && d.ts).toBe(ts);
    expect(d.kind === 'member' && verify(d.key, joinMessage('doc', d.ts), d.sig)).toBe(true);
    expect(() => decodeCredential(new Uint8Array([3, 0]))).toThrow();
    expect(() => decodeCredential(encodeCredential({ kind: 'link', id: 'x', secret }))).toThrow();
  });

  it('link token in the share fragment', () => {
    const tokn = encodeLinkToken('linkid1234', randomBytes(32));
    expect(decodeLinkToken(tokn).id).toBe('linkid1234');
    const s = generateSigningKeys();
    const m = generateSigningKeys();
    const docKey = toB64u(randomBytes(32));
    const f = decodeShareFragment(encodeShareFragment({ kind: 'key', docKey, verifyKey: s.verifyKey, memberKey: m.signKey, role: 'comment', link: tokn }));
    expect(f).toMatchObject({ kind: 'key', memberKey: m.signKey, role: 'comment', link: tokn });
    expect(() => decodeShareFragment(`#k=${docKey}&v=${s.verifyKey}&r=admin`)).toThrow(/role/);
    expect(() => decodeShareFragment(`#k=${docKey}&v=${s.verifyKey}&l=bad`)).toThrow(/link/);
    // older links without the new fields still decode
    expect(decodeShareFragment(`#k=${docKey}&v=${s.verifyKey}`)).toEqual({ kind: 'key', docKey, verifyKey: s.verifyKey });
  });

  it('every protocol 3 message has its own domain', () => {
    const msgs = [
      ownerClaimMessage('d', 0, new Uint8Array(32)),
      rekeyMessage('d', 1, new Uint8Array(32), new Uint8Array(32)),
      joinMessage('d', 1),
      linkPutMessage('d', 'l', new Uint8Array(32)),
      linkRevokeMessage('d', 'l', 1),
      linkPolicyMessage('d', 'strict', 1),
    ].map((b) => new TextDecoder().decode(b.subarray(4, 40)));
    expect(new Set(msgs.map((m) => m.split('\u0000')[0])).size).toBe(msgs.length);
    expect(linkRecordBody({ secretHash: new Uint8Array(32), role: 'view', expiresAt: 0 }).length).toBeGreaterThan(40);
  });

  it('key fingerprints are short and stable', () => {
    const k = generateSigningKeys().verifyKey;
    expect(keyFingerprint(k)).toMatch(/^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);
    expect(keyFingerprint(k)).toBe(keyFingerprint(fromB64u(k)));
    expect(keyFingerprint(k)).not.toBe(keyFingerprint(generateSigningKeys().verifyKey));
  });
});

import { describe, expect, it } from 'vitest';
import {
  ARGON2_DEFAULT,
  DecryptError,
  aadFor,
  decodeShareFragment,
  decrypt,
  derivePasswordKeys,
  deriveReadToken,
  encodeShareFragment,
  encrypt,
  exportDocKey,
  exportKeyRecord,
  fromB64u,
  generateDocKey,
  generateSigningKeys,
  importDocKey,
  importKeyRecord,
  newDocId,
  openKeyRecord,
  parseArgon2Params,
  sealKeyRecord,
  sha256,
  shareUrl,
  sign,
  toB64u,
  unwrapWithPassword,
  updateMessage,
  utf8,
  fromUtf8,
  verify,
  verifyKeyFromSignKey,
  wrapWithPassword,
  randomBytes,
} from '../src/index.js';

const FAST = { m: 64, t: 1, p: 1 };

describe('base64url', () => {
  it('round trips every length', () => {
    for (let n = 0; n < 70; n++) {
      const b = randomBytes(n);
      expect(fromB64u(toB64u(b))).toEqual(b);
      expect(toB64u(b)).toBe(Buffer.from(b).toString('base64url'));
    }
  });
  it('rejects junk', () => {
    expect(() => fromB64u('ab+c')).toThrow();
    expect(() => fromB64u('a')).toThrow();
  });
});

describe('AES-256-GCM frames', () => {
  it('round trips with the same key and AAD', async () => {
    const key = await generateDocKey();
    const pt = utf8('Hallo Welt, geheimer Text ' + 'x'.repeat(1000));
    const ct = await encrypt(key, pt, aadFor('update', 'doc1'));
    expect(ct.length).toBe(pt.length + 29);
    expect(await decrypt(key, ct, aadFor('update', 'doc1'))).toEqual(pt);
  });

  it('uses a fresh IV every time', async () => {
    const key = await generateDocKey();
    const a = await encrypt(key, utf8('same'), 'x');
    const b = await encrypt(key, utf8('same'), 'x');
    expect(toB64u(a)).not.toBe(toB64u(b));
  });

  it('round trips through export / import', async () => {
    const key = await generateDocKey();
    const s = await exportDocKey(key);
    expect(fromB64u(s).length).toBe(32);
    const key2 = await importDocKey(s);
    const ct = await encrypt(key, utf8('abc'), 'a');
    expect(fromUtf8(await decrypt(key2, ct, 'a'))).toBe('abc');
  });

  it('fails with the wrong key', async () => {
    const ct = await encrypt(await generateDocKey(), utf8('abc'), 'a');
    await expect(decrypt(await generateDocKey(), ct, 'a')).rejects.toBeInstanceOf(DecryptError);
  });

  it('fails with the wrong AAD (other document or other kind)', async () => {
    const key = await generateDocKey();
    const ct = await encrypt(key, utf8('abc'), aadFor('update', 'doc1'));
    await expect(decrypt(key, ct, aadFor('update', 'doc2'))).rejects.toBeInstanceOf(DecryptError);
    await expect(decrypt(key, ct, aadFor('awareness', 'doc1'))).rejects.toBeInstanceOf(DecryptError);
  });

  it('fails on any tampered byte', async () => {
    const key = await generateDocKey();
    const ct = await encrypt(key, utf8('abcdefgh'), 'a');
    for (let i = 0; i < ct.length; i++) {
      const t = ct.slice();
      t[i] ^= 1;
      await expect(decrypt(key, t, 'a')).rejects.toBeInstanceOf(DecryptError);
    }
    await expect(decrypt(key, ct.subarray(0, ct.length - 1), 'a')).rejects.toBeInstanceOf(DecryptError);
    await expect(decrypt(key, new Uint8Array(5), 'a')).rejects.toBeInstanceOf(DecryptError);
  });

  it('derives a stable read token per doc', async () => {
    const key = await generateDocKey();
    const s = await exportDocKey(key);
    const a = await deriveReadToken(key, 'd1');
    expect(await deriveReadToken(s, 'd1')).toEqual(a);
    expect(await deriveReadToken(s, 'd2')).not.toEqual(a);
    expect(a.length).toBe(32);
  });
});

describe('Ed25519', () => {
  it('signs and verifies', () => {
    const { signKey, verifyKey } = generateSigningKeys();
    expect(verifyKeyFromSignKey(signKey)).toBe(verifyKey);
    const msg = updateMessage('doc', 7, new Uint8Array(32).fill(3));
    const sig = sign(signKey, msg);
    expect(sig.length).toBe(64);
    expect(verify(verifyKey, msg, sig)).toBe(true);
  });

  it('rejects other messages, other keys and bad signatures', () => {
    const a = generateSigningKeys();
    const b = generateSigningKeys();
    const msg = updateMessage('doc', 7, new Uint8Array(32));
    const sig = sign(a.signKey, msg);
    expect(verify(b.verifyKey, msg, sig)).toBe(false);
    expect(verify(a.verifyKey, updateMessage('doc', 8, new Uint8Array(32)), sig)).toBe(false);
    expect(verify(a.verifyKey, updateMessage('doc2', 7, new Uint8Array(32)), sig)).toBe(false);
    const bad = sig.slice();
    bad[10] ^= 1;
    expect(verify(a.verifyKey, msg, bad)).toBe(false);
    expect(verify(a.verifyKey, msg, new Uint8Array(3))).toBe(false);
    expect(verify('junk', msg, sig)).toBe(false);
  });

  it('matches Node WebCrypto Ed25519 (the server uses node:crypto)', async () => {
    const { signKey, verifyKey } = generateSigningKeys();
    const msg = utf8('interop');
    const sig = sign(signKey, msg);
    const nodeCrypto = await import('node:crypto');
    const pub = nodeCrypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: verifyKey }, format: 'jwk' });
    expect(nodeCrypto.verify(null, msg, pub, sig)).toBe(true);
  });
});

describe('share links', () => {
  it('encodes and decodes edit links', async () => {
    const docKey = await exportDocKey(await generateDocKey());
    const sk = generateSigningKeys();
    const frag = encodeShareFragment({ kind: 'key', docKey, signKey: sk.signKey, verifyKey: sk.verifyKey });
    expect(frag).toMatch(/^#k=[A-Za-z0-9_-]{43}&s=[A-Za-z0-9_-]{43}$/);
    expect(decodeShareFragment(frag)).toEqual({ kind: 'key', docKey, signKey: sk.signKey, verifyKey: sk.verifyKey });
  });

  it('encodes and decodes view links (no sign key)', async () => {
    const docKey = await exportDocKey(await generateDocKey());
    const sk = generateSigningKeys();
    const url = shareUrl('https://docs.chuk.chat/', 'abc', { kind: 'key', docKey, verifyKey: sk.verifyKey });
    expect(url.startsWith('https://docs.chuk.chat/d/abc#k=')).toBe(true);
    const d = decodeShareFragment(new URL(url).hash);
    expect(d).toEqual({ kind: 'key', docKey, verifyKey: sk.verifyKey });
    expect('signKey' in d && d.signKey).toBeFalsy();
  });

  it('encodes and decodes password links', () => {
    expect(encodeShareFragment({ kind: 'password', slot: 'default' })).toBe('#p=1');
    expect(decodeShareFragment('#p=1')).toEqual({ kind: 'password', slot: 'default' });
    expect(decodeShareFragment('https://x/d/1#p=1&w=team')).toEqual({ kind: 'password', slot: 'team' });
  });

  it('rejects broken links', async () => {
    const sk = generateSigningKeys();
    const other = generateSigningKeys();
    const docKey = await exportDocKey(await generateDocKey());
    expect(() => decodeShareFragment('#')).toThrow();
    expect(() => decodeShareFragment('#k=short&v=' + sk.verifyKey)).toThrow();
    expect(() => decodeShareFragment('#k=' + docKey)).toThrow();
    expect(() => decodeShareFragment(`#k=${docKey}&s=${sk.signKey}&v=${other.verifyKey}`)).toThrow();
    expect(() => decodeShareFragment('#p=1&w=../x')).toThrow();
  });
});

describe('Argon2id password wrap', () => {
  it('wraps and unwraps with the right password (default cost)', async () => {
    const docKey = await exportDocKey(await generateDocKey());
    const sk = generateSigningKeys();
    const t0 = performance.now();
    const w = await wrapWithPassword({ docId: 'd1', password: 'Sommer 2026!', payload: { docKey, ...sk } });
    const wrapMs = performance.now() - t0;
    expect(w.params).toBe('argon2id$v=19$m=65536,t=3,p=1');
    expect(w.salt.length).toBe(16);
    const k = await derivePasswordKeys('Sommer 2026!', w.salt, parseArgon2Params(w.params), 'd1', 'default');
    expect(await sha256(k.authKey)).toEqual(w.authHash);
    const p = await unwrapWithPassword({ docId: 'd1', slot: 'default', kek: k.kek, wrapped: w.wrapped });
    expect(p).toEqual({ docKey, ...sk });
    console.log(`argon2id default cost: ${wrapMs.toFixed(0)} ms per derivation (Node)`);
  });

  it('fails with the wrong password', async () => {
    const docKey = await exportDocKey(await generateDocKey());
    const sk = generateSigningKeys();
    const w = await wrapWithPassword({ docId: 'd1', password: 'right', payload: { docKey, verifyKey: sk.verifyKey }, params: FAST, allowWeak: true });
    const k = await derivePasswordKeys('wrong', w.salt, FAST, 'd1', 'default');
    expect(await sha256(k.authKey)).not.toEqual(w.authHash);
    await expect(unwrapWithPassword({ docId: 'd1', slot: 'default', kek: k.kek, wrapped: w.wrapped })).rejects.toBeInstanceOf(DecryptError);
    // right password but other slot or doc: also fails (domain separation)
    const k2 = await derivePasswordKeys('right', w.salt, FAST, 'd1', 'other');
    await expect(unwrapWithPassword({ docId: 'd1', slot: 'default', kek: k2.kek, wrapped: w.wrapped })).rejects.toThrow();
  });

  it('refuses weak cost and hostile params', async () => {
    await expect(
      wrapWithPassword({ docId: 'd', password: 'x', payload: { docKey: 'a', verifyKey: 'b' }, params: FAST }),
    ).rejects.toThrow(/cost/);
    expect(() => parseArgon2Params('argon2id$v=19$m=99999999,t=3,p=1')).toThrow();
    expect(() => parseArgon2Params('argon2i$v=19$m=65536,t=3,p=1')).toThrow();
    expect(parseArgon2Params('argon2id$v=19$m=65536,t=3,p=1')).toEqual(ARGON2_DEFAULT);
  });
});

describe('key store records', () => {
  it('exports, seals, opens and imports', async () => {
    const docKey = await generateDocKey();
    const sk = generateSigningKeys();
    const docId = newDocId();
    expect(docId).toMatch(/^[A-Za-z0-9_-]{22}$/);
    const rec = await exportKeyRecord(docId, { docKey, ...sk });
    expect(importKeyRecord(JSON.stringify(rec))).toEqual(rec);
    const master = await generateDocKey();
    const sealed = await sealKeyRecord(master, rec);
    expect(Buffer.from(sealed).toString("latin1").includes(rec.docKey)).toBe(false);
    expect(await openKeyRecord(master, docId, sealed)).toEqual(rec);
    await expect(openKeyRecord(master, 'other', sealed)).rejects.toThrow();
    await expect(openKeyRecord(await generateDocKey(), docId, sealed)).rejects.toThrow();
  });

  it('refuses a sign key that does not match', async () => {
    const a = generateSigningKeys();
    const b = generateSigningKeys();
    await expect(exportKeyRecord('d', { docKey: await generateDocKey(), signKey: a.signKey, verifyKey: b.verifyKey })).rejects.toThrow();
  });
});

describe('native WebCrypto Ed25519 paths', () => {
  it('signAsync / verifyAsync agree with the noble implementation', async () => {
    const { signAsync, verifyAsync } = await import('../src/index.js');
    const { signKey, verifyKey } = generateSigningKeys();
    const msg = utf8('async path');
    const s1 = await signAsync(signKey, msg);
    const s2 = sign(signKey, msg);
    expect(s1).toEqual(s2); // Ed25519 is deterministic
    expect(await verifyAsync(verifyKey, msg, s1)).toBe(true);
    expect(verify(verifyKey, msg, s1)).toBe(true);
    const bad = s1.slice();
    bad[0] ^= 1;
    expect(await verifyAsync(verifyKey, msg, bad)).toBe(false);
    expect(await verifyAsync(generateSigningKeys().verifyKey, msg, s1)).toBe(false);
    expect(await verifyAsync(verifyKey, msg, new Uint8Array(10))).toBe(false);
  });
});

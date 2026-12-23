import { describe, expect, it } from 'vitest';
import {
  DecryptError,
  ENTRY_KIND,
  UnsupportedVersionError,
  ZERO32,
  chainEpochStart,
  chainFingerprint,
  chainGenesis,
  chainLink,
  decodeBlobRef,
  decodeShareFragment,
  decodeVersionRecord,
  decrypt,
  decryptBlob,
  deriveAccountKeys,
  encodeBlobRef,
  encrypt,
  encryptBlob,
  entryMessage,
  envelopeVersion,
  exportDocKey,
  findBlobRefs,
  generateDocKey,
  generateSigningKeys,
  indexEntryId,
  isBlobRef,
  newDocId,
  openIndexEntry,
  openKeyHistory,
  openSealed,
  randomBytes,
  sealIndexEntry,
  sealKeyHistory,
  sealToPublicKey,
  sha256,
  sha256Sync,
  createSha256,
  snapshotMessage,
  snapshotMessageV2,
  toB64u,
  utf8,
  versionRecord,
  SUPPORTED_FRAME_VERSIONS,
} from '../src/index';

describe('envelope versions', () => {
  it('every frame starts with its version byte; unknown versions are named as such', async () => {
    const k = await generateDocKey();
    const f = await encrypt(k, utf8('x'), 'aad');
    expect(envelopeVersion(f)).toBe(1);
    expect(SUPPORTED_FRAME_VERSIONS).toContain(1);
    const future = f.slice();
    future[0] = 2;
    const err = await decrypt(k, future, 'aad').catch((e) => e);
    expect(err).toBeInstanceOf(UnsupportedVersionError);
    expect(err).toBeInstanceOf(DecryptError);
    expect(err.version).toBe(2);
    expect(await decrypt(k, f, 'aad')).toEqual(utf8('x'));
  });

  it('share links: no version or x=1 is format 1, anything else is refused', async () => {
    const k = await exportDocKey(await generateDocKey());
    const { verifyKey } = generateSigningKeys();
    expect(decodeShareFragment(`#k=${k}&v=${verifyKey}`).kind).toBe('key');
    expect(decodeShareFragment(`#x=1&k=${k}&v=${verifyKey}`).kind).toBe('key');
    expect(() => decodeShareFragment(`#x=2&k=${k}&v=${verifyKey}`)).toThrow(/version/);
  });
});

describe('hash chain', () => {
  it('genesis, links and epochs are deterministic and change with every field', () => {
    const { verifyKey } = generateSigningKeys();
    const id = newDocId();
    const g = chainGenesis(id, verifyKey);
    expect(g).toEqual(chainGenesis(id, verifyKey));
    expect(g).not.toEqual(chainGenesis(newDocId(), verifyKey));
    const e = { seq: 1, kind: 0, baseSeq: 0, baseHash: g, bodyHash: sha256Sync(utf8('a')), sig: new Uint8Array(64).fill(3) };
    const h = chainLink(g, e);
    expect(h.length).toBe(32);
    for (const change of [{ seq: 2 }, { kind: 1 }, { baseSeq: 1 }, { baseHash: ZERO32 }, { bodyHash: ZERO32 }, { sig: new Uint8Array(64) }]) {
      expect(chainLink(g, { ...e, ...change })).not.toEqual(h);
    }
    expect(chainLink(ZERO32, e)).not.toEqual(h);
    const ep = chainEpochStart(id, 1, verifyKey, h, 1);
    expect(ep).not.toEqual(h);
    expect(chainEpochStart(id, 2, verifyKey, h, 1)).not.toEqual(ep);
    expect(chainFingerprint(h)).toMatch(/^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  });

  it('signed messages of different kinds and versions never collide', () => {
    const id = newDocId();
    const h = sha256Sync(utf8('x'));
    const up = entryMessage(ENTRY_KIND.update, id, 0, 3, h, h);
    expect(up).not.toEqual(entryMessage(ENTRY_KIND.version, id, 0, 3, h, h));
    expect(up).not.toEqual(entryMessage(ENTRY_KIND.update, id, 1, 3, h, h));
    expect(snapshotMessageV2(id, 0, 3, h, ZERO32, h, h)).not.toEqual(snapshotMessage(id, 3, h));
    expect(() => entryMessage(7, id, 0, 0, h, h)).toThrow();
  });

  it('version records round trip and garbage is refused', () => {
    const r = versionRecord('abcdefghijklmnopqrstuv', ZERO32, sha256Sync(utf8('m')), sha256Sync(utf8('s')));
    const d = decodeVersionRecord(r);
    expect(d.id).toBe('abcdefghijklmnopqrstuv');
    expect(d.prev).toEqual(ZERO32);
    expect(() => decodeVersionRecord(r.subarray(0, r.length - 1))).toThrow();
    expect(() => decodeVersionRecord(utf8('nope'))).toThrow();
  });

  it('incremental SHA-256 equals one-shot', async () => {
    const h = createSha256();
    h.update(utf8('hello '));
    h.update(utf8('world'));
    expect(h.digest()).toEqual(await sha256(utf8('hello world')));
  });
});

describe('encrypted blobs', () => {
  it('round trip, same bytes give the same id in one document, other documents differ', async () => {
    const key = await exportDocKey(await generateDocKey());
    const id = newDocId();
    const data = randomBytes(100_000);
    const a = await encryptBlob(key, id, data, 'image/png');
    const b = await encryptBlob(key, id, data, 'image/png');
    expect(a.ref.id).toBe(b.ref.id);
    expect(a.ct).toEqual(b.ct);
    expect(a.ref.id).toBe(toB64u(await sha256(a.ct)));
    expect((await encryptBlob(key, newDocId(), data, 'image/png')).ref.id).not.toBe(a.ref.id);
    expect((await encryptBlob(await exportDocKey(await generateDocKey()), id, data, 'image/png')).ref.id).not.toBe(a.ref.id);
    expect(await decryptBlob(a.ref, id, a.ct)).toEqual(data);
    // the ciphertext does not contain the plaintext
    expect(Buffer.from(a.ct).includes(Buffer.from(data.subarray(1000, 1040)))).toBe(false);
  });

  it('tampering, a wrong document, a wrong mime type or a wrong size fail', async () => {
    const key = await exportDocKey(await generateDocKey());
    const id = newDocId();
    const { ref, ct } = await encryptBlob(key, id, utf8('geheim'), 'text/plain');
    const bad = ct.slice();
    bad[20] ^= 1;
    await expect(decryptBlob(ref, id, bad)).rejects.toBeInstanceOf(DecryptError);
    await expect(decryptBlob(ref, newDocId(), ct)).rejects.toBeInstanceOf(DecryptError);
    await expect(decryptBlob({ ...ref, mime: 'text/html' }, id, ct)).rejects.toBeInstanceOf(DecryptError);
    await expect(decryptBlob({ ...ref, size: 5 }, id, ct)).rejects.toBeInstanceOf(DecryptError);
    await expect(encryptBlob(key, id, utf8('x'), 'not a mime')).rejects.toThrow();
  });

  it('refs encode, decode and are found inside HTML and JSON', async () => {
    const key = await exportDocKey(await generateDocKey());
    const id = newDocId();
    const { ref } = await encryptBlob(key, id, utf8('x'), 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
    const s = encodeBlobRef(ref);
    expect(isBlobRef(s)).toBe(true);
    expect(decodeBlobRef(s)).toEqual(ref);
    const html = `<p>Bild: <img src="${s}" alt="x">. Und ${s}. Ende</p>`;
    expect(findBlobRefs(html)).toEqual([s, s]);
    expect(findBlobRefs(JSON.stringify({ src: s }))).toEqual([s]);
    expect(() => decodeBlobRef('office-blob:1:short')).toThrow();
  });
});

describe('account keys, index entries and sealed boxes', () => {
  it('one secret gives stable keys; entry ids hide the doc id', async () => {
    const secret = randomBytes(32);
    const k1 = await deriveAccountKeys(secret);
    const k2 = await deriveAccountKeys(toB64u(secret));
    const docId = newDocId();
    expect(await indexEntryId(k1, docId)).toBe(await indexEntryId(k2, docId));
    expect(await indexEntryId(k1, docId)).not.toContain(docId);
    expect(await indexEntryId(await deriveAccountKeys(randomBytes(32)), docId)).not.toBe(await indexEntryId(k1, docId));
    expect(k1.boxPublic).toBe(k2.boxPublic);
    const eid = await indexEntryId(k1, docId);
    const ct = await sealIndexEntry(k1, eid, { docId, title: 'Bilanz' });
    expect(await openIndexEntry(k2, eid, ct)).toEqual({ docId, title: 'Bilanz' });
    await expect(openIndexEntry(k2, eid.slice(0, -1) + (eid.endsWith('A') ? 'B' : 'A'), ct)).rejects.toBeInstanceOf(DecryptError);
    await expect(deriveAccountKeys(randomBytes(16))).rejects.toThrow();
  });

  it('sealed boxes open only for the recipient and the same context', async () => {
    const bob = await deriveAccountKeys(randomBytes(32));
    const eve = await deriveAccountKeys(randomBytes(32));
    const box = await sealToPublicKey(bob.boxPublic, utf8('neuer Schluessel'), 'grant|bob');
    expect(box[0]).toBe(1);
    expect(await openSealed(bob, box, 'grant|bob')).toEqual(utf8('neuer Schluessel'));
    await expect(openSealed(eve, box, 'grant|bob')).rejects.toBeInstanceOf(DecryptError);
    await expect(openSealed(bob, box, 'grant|eve')).rejects.toBeInstanceOf(DecryptError);
    const v2 = box.slice();
    v2[0] = 2;
    await expect(openSealed(bob, v2, 'grant|bob')).rejects.toBeInstanceOf(UnsupportedVersionError);
  });

  it('key history opens only with the new key and the right epoch', async () => {
    const id = newDocId();
    const k = await exportDocKey(await generateDocKey());
    const hist = [{ epoch: 0, docKey: await exportDocKey(await generateDocKey()), verifyKey: generateSigningKeys().verifyKey }];
    const ct = await sealKeyHistory(k, id, 1, hist);
    expect(await openKeyHistory(k, id, 1, ct)).toEqual(hist);
    await expect(openKeyHistory(k, id, 2, ct)).rejects.toBeInstanceOf(DecryptError);
    await expect(openKeyHistory(await exportDocKey(await generateDocKey()), id, 1, ct)).rejects.toBeInstanceOf(DecryptError);
  });
});

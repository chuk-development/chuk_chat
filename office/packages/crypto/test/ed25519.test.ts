// SEC-23: one Ed25519 behaviour everywhere. Strict RFC 8032 over prime-order
// keys: the noble path (verify), the WebCrypto path (verifyAsync) and
// node:crypto with the same pre-checks give the same answer on every vector.
import crypto from 'node:crypto';
import { ed25519 } from '@noble/curves/ed25519.js';
import { describe, expect, it } from 'vitest';
import { ed25519Precheck, generateSigningKeys, isPrimeOrderEncoding, isSmallOrderEncoding, isStrictPublicKey, sign, toB64u, verify, verifyAsync } from '../src/index';
import { SMALL_ORDER, makeVectors } from './ed25519-vectors';

/** What the server does (office/server verifyWith): pre-checks, then node:crypto. */
const nodeVerify = (pk: Uint8Array, msg: Uint8Array, sig: Uint8Array) => {
  if (!ed25519Precheck(pk, sig)) return false;
  try {
    return crypto.verify(null, msg, crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: toB64u(pk) }, format: 'jwk' }), sig);
  } catch {
    return false;
  }
};

describe('strict Ed25519 (SEC-23)', () => {
  const vectors = makeVectors();

  it('has every edge case', () => {
    const names = vectors.map((v) => v.name);
    for (const n of ['non-canonical S (S + L)', 'small-order key 0', 'small-order key 7', 'non-canonical key y = p', 'non-canonical R', 'mixed-order key (torsion part)', 'R with a torsion part']) {
      expect(names).toContain(n);
    }
  });

  for (const v of makeVectors()) {
    it(`${v.name}: noble, WebCrypto and node:crypto agree (${v.valid ? 'valid' : 'refused'})`, async () => {
      expect(verify(v.pk, v.msg, v.sig)).toBe(v.valid);
      expect(await verifyAsync(toB64u(v.pk), v.msg, v.sig)).toBe(v.valid);
      expect(nodeVerify(v.pk, v.msg, v.sig)).toBe(v.valid);
      // the vectors that need the pre-checks really are accepted by a lenient (cofactored) verifier
      if (v.lenient) {
        let lenient = false;
        try {
          lenient = ed25519.verify(v.sig, v.msg, v.pk, { zip215: true });
        } catch {
          lenient = false;
        }
        expect(lenient).toBe(true);
      }
    });
  }

  it('small-order list matches the curve, and own BigInt checks match noble', () => {
    for (const so of SMALL_ORDER) {
      expect(ed25519.Point.fromBytes(so).isSmallOrder()).toBe(true);
      expect(isSmallOrderEncoding(so)).toBe(true);
      expect(isStrictPublicKey(so)).toBe(false);
    }
    for (let i = 0; i < 5; i++) {
      const k = generateSigningKeys();
      const pk = Buffer.from(k.verifyKey, 'base64url');
      expect(isPrimeOrderEncoding(pk)).toBe(true);
      expect(isStrictPublicKey(pk)).toBe(true);
      const torsioned = ed25519.Point.fromBytes(pk).add(ed25519.Point.fromBytes(SMALL_ORDER[4])).toBytes();
      expect(ed25519.Point.fromBytes(torsioned).isTorsionFree()).toBe(false);
      expect(isPrimeOrderEncoding(torsioned)).toBe(false);
      const msg = new Uint8Array([i]);
      expect(verify(k.verifyKey, msg, sign(k.signKey, msg))).toBe(true);
    }
  });
});

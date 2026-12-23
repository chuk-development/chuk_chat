// Ed25519 edge-case vectors (SEC-23), shared by the crypto and the server tests.
// Every vector says what a strict RFC 8032 verifier over prime-order keys
// must answer. Built with @noble/curves point arithmetic at test time.
import { ed25519 } from '@noble/curves/ed25519.js';
import { sha512 } from '@noble/hashes/sha2.js';

const Point = ed25519.Point;
export const L = 2n ** 252n + 27742317777372353535851937790883648493n;
const P = 2n ** 255n - 19n;

const hex = (h: string) => Uint8Array.from(h.match(/../g)!.map((x) => parseInt(x, 16)));
const leBytes = (n: bigint, len = 32) => {
  const out = new Uint8Array(len);
  for (let i = 0; i < len; i++) {
    out[i] = Number(n & 0xffn);
    n >>= 8n;
  }
  return out;
};
const leNum = (b: Uint8Array) => b.reduceRight((n, x) => (n << 8n) | BigInt(x), 0n);
const cat = (...a: Uint8Array[]) => {
  const o = new Uint8Array(a.reduce((n, x) => n + x.length, 0));
  let i = 0;
  for (const x of a) {
    o.set(x, i);
    i += x.length;
  }
  return o;
};
const mod = (a: bigint, m: bigint) => ((a % m) + m) % m;
const hram = (R: Uint8Array, A: Uint8Array, M: Uint8Array) => mod(leNum(sha512(cat(R, A, M))), L);

/** The 8 canonical encodings of small-order points (order 1, 2, 4, 8). */
export const SMALL_ORDER = [
  '0100000000000000000000000000000000000000000000000000000000000000',
  'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
  '0000000000000000000000000000000000000000000000000000000000000000',
  '0000000000000000000000000000000000000000000000000000000000000080',
  'c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a',
  'c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac03fa',
  '26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05',
  '26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc85',
].map(hex);

export interface Vector {
  name: string;
  pk: Uint8Array;
  msg: Uint8Array;
  sig: Uint8Array;
  /** What a strict verifier answers. */
  valid: boolean;
  /** The cofactored, non-strict answer (noble without our checks), when it differs. */
  lenient?: boolean;
}

export function makeVectors(msg: Uint8Array = new TextEncoder().encode('office/strict-ed25519 test')): Vector[] {
  const out: Vector[] = [];
  const sk = hex('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60'); // RFC 8032 test 1
  const pk = ed25519.getPublicKey(sk);
  const sig = ed25519.sign(msg, sk);
  out.push({ name: 'valid signature', pk, msg, sig, valid: true });
  out.push({
    name: 'RFC 8032 test 1 (empty message)',
    pk: hex('d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a'),
    msg: new Uint8Array(0),
    sig: hex('e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b'),
    valid: true,
  });
  // S + L: same point equation, non-canonical scalar
  const s = leNum(sig.subarray(32));
  out.push({ name: 'non-canonical S (S + L)', pk, msg, sig: cat(sig.subarray(0, 32), leBytes(s + L)), valid: false });
  // flipped bit
  const bad = sig.slice();
  bad[5] ^= 1;
  out.push({ name: 'wrong signature', pk, msg, sig: bad, valid: false });
  // small-order public keys with R = identity, S = 0 (cofactored verifiers accept these for every message)
  const id = Point.ZERO.toBytes();
  for (const [i, so] of SMALL_ORDER.entries()) {
    out.push({ name: `small-order key ${i}`, pk: so, msg, sig: cat(id, new Uint8Array(32)), valid: false, lenient: true });
  }
  // non-canonical key encodings: y = p (≡ 0) and y = p + 1 (≡ 1)
  out.push({ name: 'non-canonical key y = p', pk: leBytes(P), msg, sig, valid: false });
  out.push({ name: 'non-canonical key y = p + 1', pk: leBytes(P + 1n), msg, sig, valid: false });
  // non-canonical R (identity as y = p + 1) with a small-order key
  out.push({ name: 'non-canonical R', pk: SMALL_ORDER[0], msg, sig: cat(leBytes(P + 1n), new Uint8Array(32)), valid: false });
  // mixed-order key A' = aB + T8, signature made with a: cofactored equation holds, cofactorless only if 8 | k
  const { scalar: a, point: A } = ed25519.utils.getExtendedPublicKey(sk);
  const T8 = Point.fromBytes(SMALL_ORDER[4]);
  const A2 = A.add(T8).toBytes();
  for (let i = 0; i < 64; i++) {
    const r = mod(leNum(sha512(cat(new Uint8Array([i]), msg))), L);
    const R = Point.BASE.multiply(r).toBytes();
    const k = hram(R, A2, msg);
    if (k % 8n === 0n) continue; // cofactorless would accept by chance: skip, we want a split
    out.push({ name: 'mixed-order key (torsion part)', pk: A2, msg, sig: cat(R, leBytes(mod(r + k * a, L))), valid: false, lenient: true });
    break;
  }
  // torsion in R: R' = rB + T8, S = r + k a with k over R'
  {
    const r = mod(leNum(sha512(cat(new Uint8Array([99]), msg))), L);
    const R2 = Point.BASE.multiply(r).add(T8).toBytes();
    const k = hram(R2, pk, msg);
    out.push({ name: 'R with a torsion part', pk, msg, sig: cat(R2, leBytes(mod(r + k * a, L))), valid: false, lenient: true });
  }
  return out;
}

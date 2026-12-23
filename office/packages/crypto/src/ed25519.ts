// Strict Ed25519 rules, the same on server and clients (SEC-23).
//
// Ed25519 libraries differ at the edges: node:crypto (OpenSSL) and WebCrypto
// (BoringSSL, NSS, OpenSSL) check the cofactorless equation [S]B = R + [k]A;
// @noble/curves checks the cofactored one [8][S]B = [8]R + [8][k]A. They also
// differ on non-canonical encodings. A writer could craft a signature that one
// side takes and the other refuses, so two clients (or the server and a client)
// would see different histories.
//
// The rule here, applied before any library is asked:
//   - signature 64 bytes, public key 32 bytes;
//   - S < L (canonical scalar);
//   - R has a canonical encoding (y < p, and not "x = 0 with the sign bit");
//   - A decodes canonically, is not of small order and has no torsion part
//     ([L]A = identity). Checked once per key (cached).
// With A in the prime-order subgroup, the cofactorless and the cofactored
// equation agree as soon as R is in that subgroup too. The noble fallback in
// index.ts therefore also checks R (cofactorless libraries refuse a torsion R
// by themselves). Result: every verifier accepts exactly the RFC 8032
// signatures over prime-order keys.
//
// No dependencies (BigInt only): the server imports this file.

const P = 2n ** 255n - 19n;
/** Order of the prime-order subgroup. */
export const ED25519_L = 2n ** 252n + 27742317777372353535851937790883648493n;
const D = 37095705934669439343138083508754565189542113879843219016388785533085940283555n;
const D2 = (2n * D) % P;
const SQRT_M1 = 19681161376707505956807079304988542015446066515923890162744021073123829784752n;

const mod = (a: bigint) => {
  const r = a % P;
  return r >= 0n ? r : r + P;
};
const pow = (b: bigint, e: bigint) => {
  let r = 1n;
  b = mod(b);
  while (e > 0n) {
    if (e & 1n) r = (r * b) % P;
    b = (b * b) % P;
    e >>= 1n;
  }
  return r;
};

const leToBig = (b: Uint8Array) => {
  let n = 0n;
  for (let i = b.length - 1; i >= 0; i--) n = (n << 8n) | BigInt(b[i]);
  return n;
};

/** Extended coordinates (X, Y, Z, T) with x = X/Z, y = Y/Z, xy = T/Z. */
type Pt = [bigint, bigint, bigint, bigint];
const IDENTITY: Pt = [0n, 1n, 1n, 0n];

// Complete addition for a = -1 twisted Edwards curves (add-2008-hwcd-3).
function add(p: Pt, q: Pt): Pt {
  const [X1, Y1, Z1, T1] = p;
  const [X2, Y2, Z2, T2] = q;
  const A = mod((Y1 - X1) * (Y2 - X2));
  const B = mod((Y1 + X1) * (Y2 + X2));
  const C = mod(T1 * D2 * T2);
  const Dd = mod(Z1 * 2n * Z2);
  const E = B - A;
  const F = Dd - C;
  const G = Dd + C;
  const H = B + A;
  return [mod(E * F), mod(G * H), mod(F * G), mod(E * H)];
}

function mul(p: Pt, n: bigint): Pt {
  let r = IDENTITY;
  for (let i = BigInt(n.toString(2).length - 1); i >= 0n; i--) {
    r = add(r, r);
    if ((n >> i) & 1n) r = add(r, p);
  }
  return r;
}

const isIdentity = (p: Pt) => mod(p[0]) === 0n && mod(p[1] - p[2]) === 0n;

/** y < p and not the forbidden "x = 0 with sign bit" encodings (y = 1 or y = p - 1 with the top bit). Cheap: no square root. */
export function isCanonicalEncoding(b: Uint8Array): boolean {
  if (b.length !== 32) return false;
  const sign = b[31] >> 7;
  const yb = b.slice();
  yb[31] &= 0x7f;
  const y = leToBig(yb);
  if (y >= P) return false;
  if (sign && (y === 1n || y === P - 1n)) return false;
  return true;
}

/** RFC 8032 point decoding (strict). Null = not a point or not canonical. */
export function decodePoint(b: Uint8Array): Pt | null {
  if (!isCanonicalEncoding(b)) return null;
  const sign = BigInt(b[31] >> 7);
  const yb = b.slice();
  yb[31] &= 0x7f;
  const y = leToBig(yb);
  const y2 = mod(y * y);
  const u = mod(y2 - 1n);
  const v = mod(D * y2 + 1n);
  const v3 = mod(v * v * v);
  let x = mod(u * v3 * pow(u * v3 * v3 * v, (P - 5n) / 8n));
  const vx2 = mod(v * x * x);
  if (vx2 !== u) {
    if (vx2 === mod(-u)) x = mod(x * SQRT_M1);
    else return null;
  }
  if (x === 0n && sign === 1n) return null;
  if ((x & 1n) !== sign) x = mod(-x);
  return [x, y, 1n, mod(x * y)];
}

/** True when the encoding is a point of order 1, 2, 4 or 8 (or not a point at all). */
export function isSmallOrderEncoding(b: Uint8Array): boolean {
  const p = decodePoint(b);
  return !p || isIdentity(mul(p, 8n));
}

/** True when the encoding is a point in the prime-order subgroup (no torsion part), and not the identity. */
export function isPrimeOrderEncoding(b: Uint8Array): boolean {
  const p = decodePoint(b);
  if (!p || isIdentity(p)) return false;
  if (isIdentity(mul(p, 8n))) return false;
  return isIdentity(mul(p, ED25519_L));
}

const keyCache = new Map<string, boolean>();
const hexOf = (b: Uint8Array) => {
  let s = '';
  for (const x of b) s += x.toString(16).padStart(2, '0');
  return s;
};

/** A public key every verifier treats the same: canonical, prime order (cached). */
export function isStrictPublicKey(pk: Uint8Array): boolean {
  if (pk.length !== 32) return false;
  const h = hexOf(pk);
  let ok = keyCache.get(h);
  if (ok === undefined) {
    ok = isPrimeOrderEncoding(pk);
    if (keyCache.size > 20000) keyCache.clear();
    keyCache.set(h, ok);
  }
  return ok;
}

/**
 * The checks before any Ed25519 verification (see the top of this file).
 * False = refuse the signature without asking the library.
 */
export function ed25519Precheck(pk: Uint8Array, sig: Uint8Array): boolean {
  if (pk.length !== 32 || sig.length !== 64) return false;
  if (leToBig(sig.subarray(32, 64)) >= ED25519_L) return false;
  if (!isCanonicalEncoding(sig.subarray(0, 32))) return false;
  return isStrictPublicKey(pk);
}

/** True when the R part of a signature has no torsion part (only needed for cofactored verifiers). */
export function isPrimeOrderR(sig: Uint8Array): boolean {
  if (sig.length !== 64) return false;
  const p = decodePoint(sig.subarray(0, 32));
  if (!p) return false;
  return isIdentity(mul(p, ED25519_L));
}

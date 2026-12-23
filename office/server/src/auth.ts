// Supabase access tokens (JWT). Two kinds of keys:
//  - new projects: asymmetric keys (ES256, RS256, EdDSA) from the JWKS at
//    <SUPABASE_URL>/auth/v1/.well-known/jwks.json (cached, refetched on an
//    unknown `kid`, at most every 30 s);
//  - legacy projects: one shared HS256 secret (SUPABASE_JWT_SECRET).
// The algorithm is taken from the key, never from the token alone: an HS256
// token is only accepted when a secret is configured, an asymmetric token
// only with a JWKS key of the same family (no algorithm confusion, no `none`).

import crypto from 'node:crypto';
import type { Config } from './config.js';

export interface Account {
  sub: string;
  role: string;
  exp: number;
}

export class AuthError extends Error {
  constructor(public code: string) {
    super(code);
    this.name = 'AuthError';
  }
}

interface Jwk {
  kty: string;
  kid?: string;
  alg?: string;
  use?: string;
  crv?: string;
  [k: string]: unknown;
}

const SKEW_S = 30;
const JWKS_TTL_MS = 10 * 60 * 1000;
const JWKS_MIN_REFETCH_MS = 30 * 1000;

const b64json = (s: string): Record<string, unknown> => {
  const v = JSON.parse(Buffer.from(s, 'base64url').toString('utf8'));
  if (!v || typeof v !== 'object' || Array.isArray(v)) throw new Error('not an object');
  return v as Record<string, unknown>;
};

export class JwtVerifier {
  private keys = new Map<string, { key: crypto.KeyObject; alg: string }>();
  private fetchedAt = 0;
  private failedAt = 0;
  private fetching: Promise<void> | null = null;
  private readonly jwksUrl: string;
  private readonly issuer: string;

  constructor(
    private cfg: Pick<Config, 'supabaseUrl' | 'jwtSecret' | 'jwtAudience' | 'jwtIssuer' | 'jwksUrl'>,
    private fetchImpl: typeof fetch = fetch,
  ) {
    this.jwksUrl = cfg.jwksUrl || (cfg.supabaseUrl ? `${cfg.supabaseUrl}/auth/v1/.well-known/jwks.json` : '');
    this.issuer = cfg.jwtIssuer || (cfg.supabaseUrl ? `${cfg.supabaseUrl}/auth/v1` : '');
  }

  get enabled(): boolean {
    return !!(this.cfg.jwtSecret || this.jwksUrl);
  }

  private async loadJwks(force: boolean): Promise<void> {
    if (!this.jwksUrl) return;
    const age = Date.now() - this.fetchedAt;
    if (!force && age < JWKS_TTL_MS && this.keys.size) return;
    if (force && age < JWKS_MIN_REFETCH_MS) return;
    // SEC-21: a failed fetch is not retried on every request (no amplification against Supabase)
    if (Date.now() - this.failedAt < JWKS_MIN_REFETCH_MS) throw new Error('jwks fetch failed recently');
    if (this.fetching) return this.fetching;
    this.fetching = (async () => {
      try {
        const res = await this.fetchImpl(this.jwksUrl, { headers: { accept: 'application/json' }, signal: AbortSignal.timeout(5000) });
        if (!res.ok) throw new Error(`jwks ${res.status}`);
        const j = (await res.json()) as { keys?: Jwk[] };
        const next = new Map<string, { key: crypto.KeyObject; alg: string }>();
        for (const k of j.keys ?? []) {
          if (k.use && k.use !== 'sig') continue;
          const alg = k.alg ?? (k.kty === 'EC' ? 'ES256' : k.kty === 'RSA' ? 'RS256' : k.kty === 'OKP' ? 'EdDSA' : '');
          if (!['ES256', 'RS256', 'EdDSA'].includes(alg)) continue;
          if ((alg === 'ES256' && (k.kty !== 'EC' || k.crv !== 'P-256')) || (alg === 'RS256' && k.kty !== 'RSA') || (alg === 'EdDSA' && (k.kty !== 'OKP' || k.crv !== 'Ed25519'))) continue;
          try {
            const pub: Record<string, unknown> = { kty: k.kty };
            for (const f of ['crv', 'x', 'y', 'n', 'e']) if (k[f] !== undefined) pub[f] = k[f];
            next.set(k.kid ?? '', { key: crypto.createPublicKey({ key: pub as never, format: "jwk" }), alg });
          } catch {
            /* skip bad key */
          }
        }
        this.keys = next;
        this.fetchedAt = Date.now();
        this.failedAt = 0;
      } catch (e) {
        this.failedAt = Date.now();
        throw e;
      } finally {
        this.fetching = null;
      }
    })();
    return this.fetching;
  }

  /** Checks signature, expiry, audience, issuer and subject. Throws AuthError. */
  async verify(token: string): Promise<Account> {
    if (!this.enabled) throw new AuthError('auth_disabled');
    if (typeof token !== 'string' || token.length > 8192) throw new AuthError('bad_token');
    const parts = token.split('.');
    if (parts.length !== 3) throw new AuthError('bad_token');
    let header: Record<string, unknown>;
    let payload: Record<string, unknown>;
    try {
      header = b64json(parts[0]);
      payload = b64json(parts[1]);
    } catch {
      throw new AuthError('bad_token');
    }
    const data = Buffer.from(`${parts[0]}.${parts[1]}`);
    const sig = Buffer.from(parts[2], 'base64url');
    const alg = header.alg;
    let ok = false;
    if (alg === 'HS256') {
      if (!this.cfg.jwtSecret) throw new AuthError('bad_alg');
      const mac = crypto.createHmac('sha256', this.cfg.jwtSecret).update(data).digest();
      ok = mac.length === sig.length && crypto.timingSafeEqual(mac, sig);
    } else if (alg === 'ES256' || alg === 'RS256' || alg === 'EdDSA') {
      if (!this.jwksUrl) throw new AuthError('bad_alg');
      const kid = typeof header.kid === 'string' ? header.kid : '';
      try {
        await this.loadJwks(false);
        if (!this.keys.has(kid)) await this.loadJwks(true);
      } catch {
        throw new AuthError('jwks_unavailable');
      }
      const k = this.keys.get(kid);
      if (!k || k.alg !== alg) throw new AuthError('unknown_key');
      try {
        if (alg === 'ES256') ok = crypto.verify('sha256', data, { key: k.key, dsaEncoding: 'ieee-p1363' }, sig);
        else if (alg === 'RS256') ok = crypto.verify('sha256', data, k.key, sig);
        else ok = crypto.verify(null, data, k.key, sig);
      } catch {
        ok = false;
      }
    } else {
      throw new AuthError('bad_alg');
    }
    if (!ok) throw new AuthError('bad_signature');

    const now = Math.floor(Date.now() / 1000);
    const exp = payload.exp;
    if (typeof exp !== 'number' || exp + SKEW_S < now) throw new AuthError('expired');
    if (typeof payload.nbf === 'number' && payload.nbf - SKEW_S > now) throw new AuthError('not_yet_valid');
    if (typeof payload.iat === 'number' && payload.iat - SKEW_S > now) throw new AuthError('not_yet_valid');
    if (this.cfg.jwtAudience) {
      const aud = payload.aud;
      const list = Array.isArray(aud) ? aud : [aud];
      if (!list.includes(this.cfg.jwtAudience)) throw new AuthError('bad_audience');
    }
    if (this.issuer && payload.iss !== this.issuer) throw new AuthError('bad_issuer');
    const sub = payload.sub;
    if (typeof sub !== 'string' || !sub || sub.length > 128) throw new AuthError('no_subject');
    const role = typeof payload.role === 'string' ? payload.role : '';
    if (role === 'anon' || role === 'service_role') throw new AuthError('not_a_user');
    return { sub, role, exp };
  }
}

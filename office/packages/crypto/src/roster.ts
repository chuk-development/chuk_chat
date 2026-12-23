// Member list ("roster") of a document, and join credentials.
// No dependencies besides bytes.ts and messages.ts: the server imports this
// file too, and server and clients must apply a roster change the same way.
//
// A roster change is a log entry (ENTRY_KIND.roster) whose body is one of:
//
//   set    {v:1, op:'set', rev, owner, members:[{k, r}], claim?, info?}
//          the whole list. Signed (entry signature) by the owner key. The
//          first one (rev 1) carries `claim`: the document's sign key of that
//          key epoch signs ownerClaimMessage(docId, epoch, owner).
//   rekey  {v:1, op:'rekey', rev, from, to, proof}
//          a member replaces its own key. Signed by `from`; `proof` is the
//          signature of `to` over rekeyMessage (it really holds the new key).
//
// Keys are base64url Ed25519 public keys. `info` is an AES-GCM frame (doc key
// of the entry's epoch) with display names; the server never reads it.

import { concat, fromB64u, fromUtf8, lp, toB64u, u64be, utf8 } from './bytes.js';
import { ownerClaimMessage, rekeyMessage } from './messages.js';

export type MemberRole = 'owner' | 'edit' | 'comment' | 'view';
export const MEMBER_ROLES: readonly MemberRole[] = ['owner', 'edit', 'comment', 'view'];
export const MAX_ROSTER_MEMBERS = 1000;
export const MAX_ROSTER_BYTES = 128 * 1024;

export interface RosterMember {
  /** base64url Ed25519 public key. */
  k: string;
  r: MemberRole;
}

export type RosterRecord =
  | { v: 1; op: 'set'; rev: number; owner: string; members: RosterMember[]; claim?: string; info?: string }
  | { v: 1; op: 'rekey'; rev: number; from: string; to: string; proof: string };

export interface RosterState {
  rev: number;
  owner: string;
  /** key -> role */
  members: Map<string, MemberRole>;
}

/** Which writes a role may sign. */
export const roleCan = {
  /** Any update (comment role: the clients check that only comment maps change). */
  update: (r: MemberRole | null | undefined) => r === 'owner' || r === 'edit' || r === 'comment',
  /** Versions, snapshots, metadata, blobs, links. */
  edit: (r: MemberRole | null | undefined) => r === 'owner' || r === 'edit',
  join: (r: MemberRole | null | undefined) => !!r,
  /**
   * Protocol 4 (SEC-01, SEC-07, SEC-13): key rotation, deleting the document,
   * link records, password slots, link policy and blob garbage collection.
   * Only the owner today; an admin role would be added here (and to
   * MEMBER_ROLES). On a document without a member list the document sign key
   * keeps these rights (old documents).
   */
  manage: (r: MemberRole | null | undefined) => r === 'owner',
};

const KEY_RE = /^[A-Za-z0-9_-]{43}$/;
const SIG_RE = /^[A-Za-z0-9_-]{86}$/;

export function encodeRoster(r: RosterRecord): Uint8Array {
  return utf8(JSON.stringify(r));
}

/** Parses and checks the shape of a roster body; throws on anything else. */
export function decodeRoster(b: Uint8Array): RosterRecord {
  if (b.length > MAX_ROSTER_BYTES) throw new Error('roster too large');
  let o: Record<string, unknown>;
  try {
    o = JSON.parse(fromUtf8(b));
  } catch {
    throw new Error('bad roster');
  }
  if (!o || typeof o !== 'object' || o.v !== 1 || !Number.isSafeInteger(o.rev) || (o.rev as number) < 1) throw new Error('bad roster');
  if (o.op === 'set') {
    if (typeof o.owner !== 'string' || !KEY_RE.test(o.owner) || !Array.isArray(o.members)) throw new Error('bad roster');
    if (o.members.length > MAX_ROSTER_MEMBERS) throw new Error('too many members');
    const seen = new Set<string>();
    let owners = 0;
    for (const m of o.members as RosterMember[]) {
      if (!m || typeof m.k !== 'string' || !KEY_RE.test(m.k) || !MEMBER_ROLES.includes(m.r)) throw new Error('bad roster member');
      if (seen.has(m.k)) throw new Error('duplicate member');
      seen.add(m.k);
      if (m.r === 'owner') {
        owners++;
        if (m.k !== o.owner) throw new Error('owner role for another key');
      }
    }
    if (owners !== 1) throw new Error('roster needs exactly its owner');
    if (o.claim !== undefined && (typeof o.claim !== 'string' || !SIG_RE.test(o.claim))) throw new Error('bad roster');
    if (o.info !== undefined && typeof o.info !== 'string') throw new Error('bad roster');
    return o as RosterRecord;
  }
  if (o.op === 'rekey') {
    if (typeof o.from !== 'string' || typeof o.to !== 'string' || !KEY_RE.test(o.from) || !KEY_RE.test(o.to)) throw new Error('bad roster');
    if (typeof o.proof !== 'string' || !SIG_RE.test(o.proof)) throw new Error('bad roster');
    return o as RosterRecord;
  }
  throw new Error('bad roster');
}

/** One signature the applier must check besides the entry signature. 'doc' = the document verify key of the entry's epoch. */
export interface RosterCheck {
  by: 'doc' | string;
  msg: Uint8Array;
  sig: Uint8Array;
}

/**
 * Applies a roster record to the current state (null = no roster yet).
 * Returns the key that must have signed the entry, extra signatures to check,
 * and the next state. Throws when the change is not allowed.
 */
export function rosterStep(
  state: RosterState | null,
  rec: RosterRecord,
  ctx: { docId: string; epoch: number },
): { signer: string; checks: RosterCheck[]; next: RosterState } {
  const expectRev = (state?.rev ?? 0) + 1;
  if (rec.rev !== expectRev) throw new Error(`roster rev ${rec.rev}, expected ${expectRev}`);
  if (rec.op === 'set') {
    const members = new Map<string, MemberRole>(rec.members.map((m) => [m.k, m.r]));
    if (members.get(rec.owner) !== 'owner') throw new Error('owner missing');
    const checks: RosterCheck[] = [];
    if (!state) {
      if (!rec.claim) throw new Error('first roster needs an owner claim');
      checks.push({ by: 'doc', msg: ownerClaimMessage(ctx.docId, ctx.epoch, fromB64u(rec.owner)), sig: fromB64u(rec.claim) });
    } else if (rec.owner !== state.owner) {
      throw new Error('the owner key cannot change');
    }
    return { signer: rec.owner, checks, next: { rev: rec.rev, owner: rec.owner, members } };
  }
  if (!state) throw new Error('rekey without a roster');
  const role = state.members.get(rec.from);
  if (!role) throw new Error('rekey of a key that is not a member');
  if (role === 'owner') throw new Error('the owner key cannot change');
  if (state.members.has(rec.to) || rec.to === state.owner) throw new Error('new key is already a member');
  const members = new Map(state.members);
  members.delete(rec.from);
  members.set(rec.to, role);
  return {
    signer: rec.from,
    checks: [{ by: rec.to, msg: rekeyMessage(ctx.docId, rec.rev, fromB64u(rec.from), fromB64u(rec.to)), sig: fromB64u(rec.proof) }],
    next: { rev: rec.rev, owner: state.owner, members },
  };
}

export function rosterMembers(state: RosterState): RosterMember[] {
  return [...state.members].map(([k, r]) => ({ k, r }));
}

// ---------------------------------------------------------------------------
// Join credentials (HELLO `auth` field, HTTP header `x-office-access`)
//
//   type 1 link:   lp(linkId) lp(secret 32 bytes)
//   type 2 member: lp(public key 32) u64be(ts) lp(signature 64 over joinMessage(docId, ts))

export type Credential =
  | { kind: 'link'; id: string; secret: Uint8Array }
  | { kind: 'member'; key: Uint8Array; ts: number; sig: Uint8Array };

export const LINK_ID_RE = /^[A-Za-z0-9_-]{8,32}$/;

export function encodeCredential(c: Credential): Uint8Array {
  if (c.kind === 'link') return concat(new Uint8Array([1]), lp(utf8(c.id)), lp(c.secret));
  return concat(new Uint8Array([2]), lp(c.key), u64be(c.ts), lp(c.sig));
}

export function decodeCredential(b: Uint8Array): Credential {
  const dv = new DataView(b.buffer, b.byteOffset, b.byteLength);
  let o = 1;
  const field = () => {
    if (o + 4 > b.length) throw new Error('bad credential');
    const n = dv.getUint32(o);
    o += 4;
    if (o + n > b.length) throw new Error('bad credential');
    const f = b.subarray(o, o + n);
    o += n;
    return f;
  };
  if (b[0] === 1) {
    const id = fromUtf8(field());
    const secret = field();
    if (o !== b.length || !LINK_ID_RE.test(id) || secret.length !== 32) throw new Error('bad credential');
    return { kind: 'link', id, secret };
  }
  if (b[0] === 2) {
    const key = field();
    if (o + 8 > b.length) throw new Error('bad credential');
    const ts = dv.getUint32(o) * 2 ** 32 + dv.getUint32(o + 4);
    o += 8;
    const sig = field();
    if (o !== b.length || key.length !== 32 || sig.length !== 64) throw new Error('bad credential');
    return { kind: 'member', key, ts, sig };
  }
  throw new Error('bad credential');
}

/** Link credential string as it travels in a share link: `<id>.<secret base64url>`. */
export function encodeLinkToken(id: string, secret: Uint8Array): string {
  return `${id}.${toB64u(secret)}`;
}

export function decodeLinkToken(s: string): { id: string; secret: Uint8Array } {
  const i = s.indexOf('.');
  if (i < 0) throw new Error('bad link token');
  const id = s.slice(0, i);
  const secret = fromB64u(s.slice(i + 1));
  if (!LINK_ID_RE.test(id) || secret.length !== 32) throw new Error('bad link token');
  return { id, secret };
}

// Encrypted per-account document index: the same document list on every
// device of an account. Needs the server's account mode (Supabase token).
//
// Each entry is one encrypted record (doc id, keys, title, type, role …),
// stored under an opaque id (HMAC of the doc id), so the server learns
// neither titles nor which documents an account has. All keys come from one
// account secret the app provides (for example derived from the chuk_chat
// user key); see `deriveAccountKeys` in @office/crypto.
//
// The inbox carries new document keys after a key rotation: the rotating
// member seals them to the recipient's X25519 box key, and signs the rotation
// with the old sign key, so the recipient can check that the new key comes
// from someone who had write access to the old one.

import {
  deriveAccountKeys,
  deriveReadToken,
  fromB64u,
  fromUtf8,
  indexEntryId,
  openIndexEntry,
  openSealed,
  readTokenHash,
  rotateMessage,
  sealIndexEntry,
  sealToPublicKey,
  toB64u,
  utf8,
  verifyAsync,
  verifyKeyFromSignKey,
  generateSigningKeys,
  keyFingerprint,
  type AccountKeys,
  type MemberRole,
} from '@office/crypto';
import { SyncHttpError, bearer, call, tokenOf, type TokenSource } from './http.js';
import type { RotationProof } from './provider.js';

export interface IndexKeys {
  docKey: string;
  signKey?: string;
  verifyKey: string;
  /** Protocol 3: own member key (secret) and its role. */
  memberKey?: string;
  role?: MemberRole;
  link?: string;
}

export interface IndexEntry {
  docId: string;
  keys: IndexKeys;
  title?: string;
  /** 'docs' | 'sheets' | 'slides' … */
  type?: string;
  role?: 'owner' | 'edit' | 'comment' | 'view';
  /** Key epoch of `keys` (0 before the first rotation). */
  epoch?: number;
  addedAt: number;
  updatedAt?: number;
  starred?: boolean;
  [extra: string]: unknown;
}

export interface KeyGrant {
  docId: string;
  epoch: number;
  keys: { docKey: string; signKey?: string; verifyKey: string };
  role: 'edit' | 'view';
  rotation: RotationProof;
}

export interface InboxResult {
  applied: string[];
  rejected: { docId: string; reason: string }[];
}

/** An invitation in this account's inbox (not applied until accepted). */
export interface Invite {
  /** Inbox message id: accept / decline it with this. */
  id: number;
  docId: string;
  role: 'edit' | 'comment' | 'view';
  title?: string;
  type?: string;
  /** Who sent it: the sender account (the server tells it) and the name the sender gave. */
  from: { sub: string; name?: string };
  createdAt: number;
  /** Fingerprint of the member key the sender added to the member list. */
  memberFingerprint: string;
  keys: IndexKeys;
}

/** The box key of an account as the server hands it out, with a fingerprint to compare out of band. */
export interface BoxKeyInfo {
  sub: string;
  publicKey: string;
  fingerprint: string;
}

/** What `invite` needs from an opened document (the owner's). */
export interface InviteSource {
  provider: {
    docId: string;
    keys: { docKey: CryptoKey | string; verifyKey: string; signKey?: string; memberKey?: string; role?: MemberRole };
    addMember(m: { key: string; role: 'edit' | 'comment' | 'view'; id?: string; name?: string }): Promise<void>;
  };
}

const GRANT_CONTEXT = (sub: string) => `office/key-grant/v1|${sub}`;

export class AccountIndex {
  private keysP: Promise<AccountKeys>;
  private entries = new Map<string, { rev: number; entry: IndexEntry }>();
  private rev = 0;
  private subP: Promise<string> | null = null;
  private pendingInvites = new Map<number, Invite>();

  constructor(private o: { serverUrl: string; accessToken: TokenSource; secret: Uint8Array | string }) {
    this.keysP = deriveAccountKeys(o.secret);
  }

  private async auth() {
    return bearer(await tokenOf(this.o.accessToken));
  }

  /** The server's view of the account: { sub, docs, bytes, quota, boxKey }. */
  async account(): Promise<{ sub: string; docs: number; bytes: number; indexEntries: number; quota: Record<string, number>; boxKey: string | null }> {
    return (await call(this.o.serverUrl, 'GET', '/v1/account', undefined, await this.auth())) as never;
  }

  private sub(): Promise<string> {
    this.subP ??= this.account().then((a) => a.sub);
    return this.subP;
  }

  /** Pulls changes since the last sync (and applies key grants from the inbox). Returns all entries. */
  async sync(opts: { inbox?: boolean } = {}): Promise<IndexEntry[]> {
    const keys = await this.keysP;
    const r = await call(this.o.serverUrl, 'GET', `/v1/account/index?since=${this.rev}`, undefined, await this.auth());
    for (const e of (r.entries as { id: string; rev: number; ct: string | null }[]) ?? []) {
      if (!e.ct) {
        this.entries.delete(e.id);
        continue;
      }
      try {
        const entry = await openIndexEntry<IndexEntry & { v?: number }>(keys, e.id, fromB64u(e.ct));
        if (entry.v !== 1 || (await indexEntryId(keys, entry.docId)) !== e.id) continue; // moved or foreign record
        delete entry.v;
        this.entries.set(e.id, { rev: e.rev, entry });
      } catch {
        /* not ours or broken: skip */
      }
    }
    this.rev = Math.max(this.rev, Number(r.rev ?? 0));
    if (opts.inbox !== false) {
      const res = await this.processInbox();
      if (res.applied.length) return this.sync({ inbox: false });
    }
    return this.list();
  }

  /** Entries known locally (call sync() first). */
  list(): IndexEntry[] {
    return [...this.entries.values()].map((x) => ({ ...x.entry })).sort((a, b) => (b.updatedAt ?? b.addedAt) - (a.updatedAt ?? a.addedAt));
  }

  async get(docId: string): Promise<IndexEntry | null> {
    const id = await indexEntryId(await this.keysP, docId);
    if (!this.entries.has(id)) await this.sync({ inbox: false });
    const e = this.entries.get(id);
    return e ? { ...e.entry } : null;
  }

  /** Adds or replaces the entry of a document (optimistic: retried on a concurrent change). */
  async put(entry: IndexEntry): Promise<void> {
    const keys = await this.keysP;
    const id = await indexEntryId(keys, entry.docId);
    if (entry.keys.signKey && verifyKeyFromSignKey(entry.keys.signKey) !== entry.keys.verifyKey) throw new Error('sign key does not match verify key');
    for (let attempt = 0; ; attempt++) {
      const cur = this.entries.get(id);
      const next: IndexEntry = { ...(cur?.entry ?? {}), ...entry, updatedAt: Date.now() };
      const ct = await sealIndexEntry(keys, id, { v: 1, ...next });
      try {
        const r = await call(this.o.serverUrl, 'PUT', `/v1/account/index/${id}`, { ct: toB64u(ct), ifRev: cur?.rev ?? 0 }, await this.auth());
        this.entries.set(id, { rev: Number(r.rev), entry: next });
        this.rev = Math.max(this.rev, Number(r.rev));
        return;
      } catch (e) {
        if (e instanceof SyncHttpError && e.status === 409 && attempt < 3) {
          await this.sync({ inbox: false });
          continue;
        }
        throw e;
      }
    }
  }

  async remove(docId: string): Promise<boolean> {
    const id = await indexEntryId(await this.keysP, docId);
    try {
      const r = await call(this.o.serverUrl, 'DELETE', `/v1/account/index/${id}`, {}, await this.auth());
      this.rev = Math.max(this.rev, Number(r.rev));
    } catch (e) {
      if (e instanceof SyncHttpError && e.status === 404) return false;
      throw e;
    }
    return this.entries.delete(id);
  }

  /** Publishes this account's X25519 box key (so others can send it new document keys). */
  async publishBoxKey(): Promise<string> {
    const keys = await this.keysP;
    await call(this.o.serverUrl, 'PUT', '/v1/account/box-key', { publicKey: keys.boxPublic }, await this.auth());
    return keys.boxPublic;
  }

  /** Seals new document keys to another account (after a rotation). */
  async sendKeyGrant(toSub: string, grant: KeyGrant): Promise<void> {
    const r = await call(this.o.serverUrl, 'GET', `/v1/accounts/${encodeURIComponent(toSub)}/box-key`, undefined, await this.auth());
    const ct = await sealToPublicKey(String(r.publicKey), utf8(JSON.stringify({ v: 1, kind: 'doc-key', ...grant })), GRANT_CONTEXT(toSub));
    await call(this.o.serverUrl, 'POST', `/v1/accounts/${encodeURIComponent(toSub)}/inbox`, { ct: toB64u(ct) }, await this.auth());
  }

  /**
   * The box key of another account, as the server hands it out. The server
   * could hand out its own key instead (then it could read the invitation):
   * show `fingerprint` to both people and let them compare it out of band
   * (the invitee sees its own with `ownFingerprint()`), or pass it to invite()
   * as `expectFingerprint`.
   */
  async lookup(sub: string): Promise<BoxKeyInfo> {
    const r = await call(this.o.serverUrl, 'GET', `/v1/accounts/${encodeURIComponent(sub)}/box-key`, undefined, await this.auth());
    const publicKey = String(r.publicKey);
    return { sub, publicKey, fingerprint: keyFingerprint(publicKey) };
  }

  /** Fingerprint of this account's own box key (what an inviter should see for us). */
  async ownFingerprint(): Promise<string> {
    return keyFingerprint((await this.keysP).boxPublic);
  }

  /**
   * Invites another account (by user id) to a document. The owner's opened
   * document adds a new member key with `role` to the member list; the
   * invitation (doc key, verify key, that member key) is sealed to the
   * invitee's box key and put into its inbox. The invitee accepts or
   * declines; on accept it swaps the member key for its own (rekey), so the
   * inviter no longer knows the key that signs the invitee's changes.
   */
  async invite(opts: {
    source: InviteSource;
    to: string;
    role: 'edit' | 'comment' | 'view';
    /** Name to show for the invitee in the member list (encrypted). The app resolves names later. */
    name?: string;
    title?: string;
    type?: string;
    /** Sender name shown to the invitee. */
    fromName?: string;
    /** Refuse when the box key the server hands out has another fingerprint. */
    expectFingerprint?: string;
  }): Promise<{ inviteKey: string; fingerprint: string; boxFingerprint: string }> {
    const box = await this.lookup(opts.to);
    if (opts.expectFingerprint && opts.expectFingerprint !== box.fingerprint) {
      throw Object.assign(new Error('the box key of this account has another fingerprint'), { code: 'fingerprint_mismatch' });
    }
    const p = opts.source.provider;
    const member = generateSigningKeys();
    await p.addMember({ key: member.verifyKey, role: opts.role, id: opts.to, ...(opts.name ? { name: opts.name } : {}) });
    const docKey = typeof p.keys.docKey === 'string' ? p.keys.docKey : await exportKey(p.keys.docKey);
    const msg = {
      v: 1,
      kind: 'invite',
      docId: p.docId,
      role: opts.role,
      keys: { docKey, verifyKey: p.keys.verifyKey, memberKey: member.signKey, role: opts.role },
      ...(opts.title ? { title: opts.title } : {}),
      ...(opts.type ? { type: opts.type } : {}),
      ...(opts.fromName ? { fromName: opts.fromName } : {}),
      at: Date.now(),
    };
    const ct = await sealToPublicKey(box.publicKey, utf8(JSON.stringify(msg)), GRANT_CONTEXT(opts.to));
    await call(this.o.serverUrl, 'POST', `/v1/accounts/${encodeURIComponent(opts.to)}/inbox`, { ct: toB64u(ct) }, await this.auth());
    return { inviteKey: member.verifyKey, fingerprint: keyFingerprint(member.verifyKey), boxFingerprint: box.fingerprint };
  }

  /** Invitations waiting in the inbox (call sync() first). */
  invites(): Invite[] {
    return [...this.pendingInvites.values()].sort((a, b) => b.createdAt - a.createdAt);
  }

  /**
   * Accepts an invitation: the document goes into this index with the keys.
   * `rekey` (recommended): a function that opens the document and swaps the
   * member key (opened.members.rekey()); its keys are stored instead.
   */
  async acceptInvite(id: number, opts: { rekey?: (keys: IndexKeys) => Promise<IndexKeys> } = {}): Promise<IndexEntry> {
    const inv = this.pendingInvites.get(id);
    if (!inv) throw new Error('no such invitation');
    const keys = opts.rekey ? await opts.rekey(inv.keys) : inv.keys;
    const entry: IndexEntry = {
      docId: inv.docId,
      keys,
      role: inv.role,
      addedAt: Date.now(),
      invitedBy: inv.from.sub,
      ...(inv.title ? { title: inv.title } : {}),
      ...(inv.type ? { type: inv.type } : {}),
    };
    await this.put(entry);
    await call(this.o.serverUrl, 'DELETE', `/v1/account/inbox/${id}`, undefined, await this.auth()).catch(() => {});
    this.pendingInvites.delete(id);
    return entry;
  }

  /** Declines an invitation: removes it from the inbox (the inviter can drop the member key). */
  async declineInvite(id: number): Promise<void> {
    await call(this.o.serverUrl, 'DELETE', `/v1/account/inbox/${id}`, undefined, await this.auth()).catch(() => {});
    this.pendingInvites.delete(id);
  }

  /**
   * Reads the inbox: each key grant is checked (rotation signed by the old
   * sign key of a document in this index, new read key and verify key match)
   * and applied to the index entry. Every message is removed from the inbox.
   */
  async processInbox(): Promise<InboxResult> {
    const keys = await this.keysP;
    const sub = await this.sub();
    const r = await call(this.o.serverUrl, 'GET', '/v1/account/inbox', undefined, await this.auth());
    const out: InboxResult = { applied: [], rejected: [] };
    for (const m of (r.messages as { id: number; ct: string; from?: string; createdAt?: number }[]) ?? []) {
      let docId = '';
      try {
        const g = JSON.parse(fromUtf8(await openSealed(keys, fromB64u(m.ct), GRANT_CONTEXT(sub)))) as KeyGrant & { v: number; kind: string };
        docId = String(g.docId ?? '');
        if (g.v === 1 && g.kind === 'invite') {
          // kept in the inbox until the person accepts or declines
          const inv = g as unknown as { keys: IndexKeys; role: Invite['role']; title?: string; type?: string; fromName?: string; at?: number };
          if (!inv.keys?.docKey || !inv.keys.verifyKey || !inv.keys.memberKey || !['edit', 'comment', 'view'].includes(inv.role)) throw new Error('bad invitation');
          this.pendingInvites.set(m.id, {
            id: m.id,
            docId,
            role: inv.role,
            title: inv.title,
            type: inv.type,
            from: { sub: String(m.from ?? ''), ...(inv.fromName ? { name: inv.fromName } : {}) },
            createdAt: Number(m.createdAt ?? inv.at ?? Date.now()),
            memberFingerprint: keyFingerprint(verifyKeyFromSignKey(inv.keys.memberKey)),
            keys: { docKey: inv.keys.docKey, verifyKey: inv.keys.verifyKey, memberKey: inv.keys.memberKey, role: inv.role },
          });
          continue;
        }
        if (g.v !== 1 || g.kind !== 'doc-key') throw new Error('unknown message');
        const id = await indexEntryId(keys, g.docId);
        if (!this.entries.has(id)) await this.sync({ inbox: false });
        const cur = this.entries.get(id)?.entry;
        if (!cur) throw new Error('document not in this index');
        const rot = g.rotation;
        if (rot.docId !== g.docId || rot.newEpoch !== g.epoch || rot.oldEpoch !== (cur.epoch ?? 0)) throw new Error('epoch does not follow');
        if (rot.oldVerifyKey !== cur.keys.verifyKey) throw new Error('not signed by the key we know');
        if (g.keys.signKey && verifyKeyFromSignKey(g.keys.signKey) !== g.keys.verifyKey) throw new Error('sign key mismatch');
        const readHash = await readTokenHash(await deriveReadToken(g.keys.docKey, g.docId));
        if (toB64u(readHash) !== rot.newReadHash) throw new Error('doc key does not match the rotation');
        const msg = rotateMessage({
          docId: g.docId,
          oldEpoch: rot.oldEpoch,
          newEpoch: rot.newEpoch,
          startSeq: rot.startSeq,
          prevHead: fromB64u(rot.prevHead),
          newVerifyKey: fromB64u(g.keys.verifyKey),
          newReadHash: readHash,
          keyHistoryHash: fromB64u(rot.keyHistoryHash),
        });
        if (!(await verifyAsync(cur.keys.verifyKey, msg, fromB64u(rot.sigOld)))) throw new Error('bad rotation signature');
        const role = cur.role === 'owner' ? 'owner' : g.role;
        // a member keeps its own member key (it does not change with the doc key)
        const keep = { ...(cur.keys.memberKey ? { memberKey: cur.keys.memberKey } : {}), ...(cur.keys.role ? { role: cur.keys.role } : {}) };
        await this.put({ ...cur, keys: { ...g.keys, ...keep }, epoch: g.epoch, role });
        out.applied.push(g.docId);
      } catch (e) {
        out.rejected.push({ docId, reason: (e as Error).message });
      }
      await call(this.o.serverUrl, 'DELETE', `/v1/account/inbox/${m.id}`, undefined, await this.auth()).catch(() => {});
    }
    return out;
  }
}

async function exportKey(k: CryptoKey): Promise<string> {
  return toB64u(new Uint8Array(await crypto.subtle.exportKey('raw', k)));
}

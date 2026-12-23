// Byte strings that are signed with the document's Ed25519 sign key.
// The server imports this file to check signatures, so it has no dependencies.
//
// Each message starts with a domain tag, so a signature for one purpose can
// never be used for another purpose. All fields are length-prefixed.

import { concat, lp, u64be, utf8 } from './bytes.js';

export const SIG_DOMAIN = {
  create: 'office/create/v1',
  update: 'office/update/v1',
  snapshot: 'office/snapshot/v1',
  version: 'office/version/v1',
  passwordSet: 'office/password-set/v1',
  passwordDelete: 'office/password-delete/v1',
} as const;

/** Registers a document: binds docId to the hash of its read token. */
export function createMessage(docId: string, readHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN.create)), lp(utf8(docId)), lp(readHash));
}

/**
 * One encrypted Yjs update. baseSeq = the highest server sequence number the
 * writer had seen when it signed. ctHash = SHA-256 of the ciphertext frame.
 */
export function updateMessage(docId: string, baseSeq: number, ctHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN.update)), lp(utf8(docId)), u64be(baseSeq), lp(ctHash));
}

/** Encrypted snapshot that replaces all log entries with seq <= uptoSeq. */
export function snapshotMessage(docId: string, uptoSeq: number, ctHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN.snapshot)), lp(utf8(docId)), u64be(uptoSeq), lp(ctHash));
}

/** Named version: encrypted metadata plus encrypted Yjs state. */
export function versionMessage(docId: string, metaHash: Uint8Array, stateHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN.version)), lp(utf8(docId)), lp(metaHash), lp(stateHash));
}

/** Stores a password wrap. bodyHash = SHA-256 of the canonical wrap fields. */
export function passwordSetMessage(docId: string, slot: string, bodyHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN.passwordSet)), lp(utf8(docId)), lp(utf8(slot)), lp(bodyHash));
}

/** Deletes a password wrap. ts = milliseconds since epoch (server allows +-5 min). */
export function passwordDeleteMessage(docId: string, slot: string, ts: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN.passwordDelete)), lp(utf8(docId)), lp(utf8(slot)), u64be(ts));
}

/** Canonical bytes of a password wrap, hashed for passwordSetMessage. */
export function passwordWrapBody(w: {
  salt: Uint8Array;
  params: string;
  authHash: Uint8Array;
  wrapped: Uint8Array;
}): Uint8Array {
  return concat(lp(w.salt), lp(utf8(w.params)), lp(w.authHash), lp(w.wrapped));
}

// ---------------------------------------------------------------------------
// Protocol 2: hash chain, epochs, metadata, blobs, rotation.
//
// Every message below starts with its own versioned domain tag
// (`office/<purpose>/v<N>`). The tag is the message version: a later format
// gets a new tag, and an old signature can never be read as a new one.

export const SIG_DOMAIN_V2 = {
  entryUpdate: 'office/entry-update/v2',
  entryVersion: 'office/entry-version/v2',
  snapshot: 'office/snapshot/v2',
  versionRecord: 'office/version-record/v1',
  meta: 'office/doc-meta/v1',
  blobPut: 'office/blob-put/v1',
  blobGc: 'office/blob-gc/v1',
  rotate: 'office/rotate/v1',
  checkpoint: 'office/checkpoint/v1',
  docDelete: 'office/doc-delete/v1',
} as const;

export const CHAIN_DOMAIN = {
  genesis: 'office/chain-genesis/v1',
  link: 'office/chain-link/v1',
  epoch: 'office/chain-epoch/v1',
} as const;

/** Kinds of log entries. Each kind has its own signed message. */
export const ENTRY_KIND = { update: 0, version: 1, roster: 2 } as const;
export type EntryKind = (typeof ENTRY_KIND)[keyof typeof ENTRY_KIND];

/** 32 zero bytes: "no previous version" and "no hash known". */
export const ZERO32 = new Uint8Array(32);

/**
 * One log entry, signed by the writer. `baseSeq` = the newest sequence number
 * the writer had, `baseHash` = the chain hash at `baseSeq`, `bodyHash` =
 * SHA-256 of the body (the encrypted update, or the version record).
 */
export function entryMessage(
  kind: number,
  docId: string,
  epoch: number,
  baseSeq: number,
  baseHash: Uint8Array,
  bodyHash: Uint8Array,
): Uint8Array {
  const tag =
    kind === ENTRY_KIND.version
      ? SIG_DOMAIN_V2.entryVersion
      : kind === ENTRY_KIND.update
        ? SIG_DOMAIN_V2.entryUpdate
        : kind === ENTRY_KIND.roster
          ? SIG_DOMAIN_V3.entryRoster
          : '';
  if (!tag) throw new Error('unknown entry kind');
  return concat(lp(utf8(tag)), lp(utf8(docId)), u64be(epoch), u64be(baseSeq), lp(baseHash), lp(bodyHash));
}

/** Input of the first chain hash of epoch 0: binds the document id and its first verify key. */
export function chainGenesisInput(docId: string, verifyKey: Uint8Array): Uint8Array {
  return concat(lp(utf8(CHAIN_DOMAIN.genesis)), lp(utf8(docId)), lp(verifyKey));
}

/** Input of chain hash `seq`: the previous chain hash plus the whole entry header. */
export function chainLinkInput(
  prev: Uint8Array,
  seq: number,
  kind: number,
  baseSeq: number,
  baseHash: Uint8Array,
  bodyHash: Uint8Array,
  sig: Uint8Array,
): Uint8Array {
  return concat(lp(utf8(CHAIN_DOMAIN.link)), lp(prev), u64be(seq), u64be(kind), u64be(baseSeq), lp(baseHash), lp(bodyHash), lp(sig));
}

/** Input of the chain hash that starts a new key epoch (after a key rotation) at `startSeq`. */
export function chainEpochInput(docId: string, epoch: number, verifyKey: Uint8Array, prevHead: Uint8Array, startSeq: number): Uint8Array {
  return concat(lp(utf8(CHAIN_DOMAIN.epoch)), lp(utf8(docId)), u64be(epoch), lp(verifyKey), lp(prevHead), u64be(startSeq));
}

/**
 * Snapshot (compaction) of protocol 2. It names the chain position it
 * replaces (`uptoSeq`, `chainHash`), the newest version at that point, and
 * `digest`, a canonical hash of the document content (see @office/sync
 * `stateDigest`). Clients that saw the history compare the digest with their
 * own state; clients that load the snapshot compare it with the content.
 */
export function snapshotMessageV2(
  docId: string,
  epoch: number,
  uptoSeq: number,
  chainHash: Uint8Array,
  versionHead: Uint8Array,
  digest: Uint8Array,
  ctHash: Uint8Array,
): Uint8Array {
  return concat(
    lp(utf8(SIG_DOMAIN_V2.snapshot)),
    lp(utf8(docId)),
    u64be(epoch),
    u64be(uptoSeq),
    lp(chainHash),
    lp(versionHead),
    lp(digest),
    lp(ctHash),
  );
}

/** Body of a version log entry. Versions form their own chain through `prev`. */
export function versionRecord(id: string, prev: Uint8Array, metaHash: Uint8Array, stateHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V2.versionRecord)), lp(utf8(id)), lp(prev), lp(metaHash), lp(stateHash));
}

export interface VersionRecordFields {
  id: string;
  prev: Uint8Array;
  metaHash: Uint8Array;
  stateHash: Uint8Array;
}

/** Parses a version record; throws on any other bytes. */
export function decodeVersionRecord(b: Uint8Array): VersionRecordFields {
  const fields: Uint8Array[] = [];
  let o = 0;
  const dv = new DataView(b.buffer, b.byteOffset, b.byteLength);
  while (o < b.length) {
    if (o + 4 > b.length) throw new Error('bad version record');
    const n = dv.getUint32(o);
    o += 4;
    if (o + n > b.length) throw new Error('bad version record');
    fields.push(b.subarray(o, o + n));
    o += n;
  }
  const td = new TextDecoder('utf-8', { fatal: true });
  if (fields.length !== 5 || td.decode(fields[0]) !== SIG_DOMAIN_V2.versionRecord) throw new Error('bad version record');
  const [, id, prev, metaHash, stateHash] = fields;
  if (prev.length !== 32 || metaHash.length !== 32 || stateHash.length !== 32) throw new Error('bad version record');
  return { id: td.decode(id), prev, metaHash, stateHash };
}

/** Encrypted document metadata record (title, type, times, owner name). `rev` only grows. */
export function metaMessage(docId: string, epoch: number, rev: number, ctHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V2.meta)), lp(utf8(docId)), u64be(epoch), u64be(rev), lp(ctHash));
}

/** Upload of one encrypted blob. `blobId` = base64url(SHA-256(ciphertext)). */
export function blobPutMessage(docId: string, blobId: string, size: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V2.blobPut)), lp(utf8(docId)), lp(utf8(blobId)), u64be(size));
}

/** Blob garbage collection: keep these ids, the server may delete the rest. */
export function blobGcMessage(docId: string, ts: number, keepHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V2.blobGc)), lp(utf8(docId)), u64be(ts), lp(keepHash));
}

/** Canonical bytes of a keep list (sorted, unique), hashed for blobGcMessage. */
export function blobKeepList(ids: string[]): Uint8Array {
  return concat(...[...new Set(ids)].sort().map((id) => lp(utf8(id))));
}

/**
 * Key rotation: epoch `oldEpoch` ends at `startSeq` with chain head
 * `prevHead`; epoch `newEpoch` uses the new verify key and read hash.
 * Signed by the old sign key (authority) and by the new sign key (possession).
 */
export function rotateMessage(f: {
  docId: string;
  oldEpoch: number;
  newEpoch: number;
  startSeq: number;
  prevHead: Uint8Array;
  newVerifyKey: Uint8Array;
  newReadHash: Uint8Array;
  keyHistoryHash: Uint8Array;
}): Uint8Array {
  return concat(
    lp(utf8(SIG_DOMAIN_V2.rotate)),
    lp(utf8(f.docId)),
    u64be(f.oldEpoch),
    u64be(f.newEpoch),
    u64be(f.startSeq),
    lp(f.prevHead),
    lp(f.newVerifyKey),
    lp(f.newReadHash),
    lp(f.keyHistoryHash),
  );
}

/** A client's statement "at seq, my chain hash is hash" (sent to peers in awareness). */
export function checkpointMessage(docId: string, epoch: number, seq: number, hash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V2.checkpoint)), lp(utf8(docId)), u64be(epoch), u64be(seq), lp(hash));
}

/** Deletes a document. ts = milliseconds since epoch (server allows +-5 min). */
export function docDeleteMessage(docId: string, ts: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V2.docDelete)), lp(utf8(docId)), u64be(ts));
}

// ---------------------------------------------------------------------------
// Protocol 3: members (own Ed25519 keys), roles, link records, join credentials.

export const SIG_DOMAIN_V3 = {
  entryRoster: 'office/entry-roster/v1',
  ownerClaim: 'office/owner-claim/v1',
  rekey: 'office/rekey/v1',
  join: 'office/join/v1',
  linkPut: 'office/link-put/v1',
  linkRevoke: 'office/link-revoke/v1',
  linkPolicy: 'office/link-policy/v1',
} as const;

/**
 * The first member list of a document names its owner key. The document's
 * sign key of that key epoch signs this claim, so only someone with write
 * access can name the owner.
 */
export function ownerClaimMessage(docId: string, epoch: number, ownerKey: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V3.ownerClaim)), lp(utf8(docId)), u64be(epoch), lp(ownerKey));
}

/** A member replaces its own key (`from`) with a new one (`to`); `to` signs this to prove it holds the key. */
export function rekeyMessage(docId: string, rev: number, from: Uint8Array, to: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V3.rekey)), lp(utf8(docId)), u64be(rev), lp(from), lp(to));
}

/** Join (WebSocket HELLO or HTTP request) as a member: signed by the member key. ts = ms since epoch (server allows +-5 min). */
export function joinMessage(docId: string, ts: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V3.join)), lp(utf8(docId)), u64be(ts));
}

/** Canonical bytes of a link record (hashed for linkPutMessage). expiresAt = ms since epoch, 0 = never. */
export function linkRecordBody(f: { secretHash: Uint8Array; role: string; expiresAt: number }): Uint8Array {
  return concat(lp(f.secretHash), lp(utf8(f.role)), u64be(f.expiresAt));
}

/** Creates or replaces a link record. */
export function linkPutMessage(docId: string, linkId: string, bodyHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V3.linkPut)), lp(utf8(docId)), lp(utf8(linkId)), lp(bodyHash));
}

/** Revokes one link. */
export function linkRevokeMessage(docId: string, linkId: string, ts: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V3.linkRevoke)), lp(utf8(docId)), lp(utf8(linkId)), u64be(ts));
}

/** Link policy: 'open' (the read token from the doc key is enough to join) or 'strict' (a link or member credential is needed too). */
export function linkPolicyMessage(docId: string, policy: string, ts: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V3.linkPolicy)), lp(utf8(docId)), lp(utf8(policy)), u64be(ts));
}

// ---------------------------------------------------------------------------
// Protocol 4 (security fixes 2026-12-23): presence signatures, inbox sender
// proofs, signed invitations. Key rotation and deletion reuse rotateMessage /
// docDeleteMessage, signed a second time by the owner key ("authSig").

export const SIG_DOMAIN_V4 = {
  awareness: 'office/awareness/v1',
  inboxSend: 'office/inbox-send/v1',
  invite: 'office/invite/v1',
} as const;

/**
 * One presence (awareness) frame, signed by the sender's member key or the
 * document sign key. `clients` = the Yjs client ids in the frame (sorted),
 * `ts` = ms since epoch, `updateHash` = SHA-256 of the awareness update.
 */
export function awarenessMessage(docId: string, epoch: number, ts: number, clients: number[], updateHash: Uint8Array): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V4.awareness)), lp(utf8(docId)), u64be(epoch), u64be(ts), u64be(clients.length), ...clients.map((c) => u64be(c)), lp(updateHash));
}

/**
 * Proof that the sender of an inbox message (invitation, key grant) is a
 * member of the document it is about. Signed by the sender's member key (or
 * the document sign key on a document without a member list). `to` = the
 * account id of the receiver, `ctHash` = SHA-256 of the sealed message.
 */
export function inboxSendMessage(docId: string, to: string, ctHash: Uint8Array, ts: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V4.inboxSend)), lp(utf8(docId)), lp(utf8(to)), lp(ctHash), u64be(ts));
}

/**
 * Inside a sealed invitation: the inviter's member key signs who it invites
 * (account id), into which document, with which role and which new member
 * key. The invitee checks it against the member list (SEC-22).
 */
export function inviteMessage(docId: string, to: string, role: string, memberKey: Uint8Array, at: number): Uint8Array {
  return concat(lp(utf8(SIG_DOMAIN_V4.invite)), lp(utf8(docId)), lp(utf8(to)), lp(utf8(role)), lp(memberKey), u64be(at));
}

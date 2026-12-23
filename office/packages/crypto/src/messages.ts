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

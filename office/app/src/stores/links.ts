/*
 * Share links of a document: expiry and revoke.
 *
 * Expiry: with the sync adapter's `setLinkExpiry` the server deletes the
 * wrapped key at the date. Until then the owner's client does it: whenever
 * the share dialog or the document opens, password links whose date has
 * passed are deleted on the server (the slot), so the password no longer
 * opens anything. Links that carry the key in the URL (#k=) cannot expire
 * without the server (or a key rotation).
 */
import type { ShareLinkInfo } from '@/integration/crypto'
import { backend } from '@/integration/sharing'
import { deletePasswordLink } from '@/integration/sync'

import { indexStore, setLinks, type DocEntry } from './documents'

export type LinkInfo = ShareLinkInfo & {
  /** Link id on the server (per-link key wrap, sync adapter `createKeyLink`). */
  serverId?: string
}

export function isExpired(l: { expiresAt: number | null }, now = Date.now()): boolean {
  return l.expiresAt != null && l.expiresAt <= now
}

/** End of the chosen day (local time) as epoch ms: "2027-01-31" -> 31.01.2027 23:59:59.999. */
export function endOfDay(isoDate: string): number {
  const [y, m, d] = isoDate.split('-').map(Number)
  return new Date(y, m - 1, d, 23, 59, 59, 999).getTime()
}

/** "2027-01-31" for a date input. */
export function isoDay(ms: number): string {
  const d = new Date(ms)
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

/**
 * Delete the server slot of every expired password link of a document and
 * drop expired links from the list. Returns the links that were removed.
 * Needs write keys (only someone who can share can revoke).
 */
export async function enforceLinkExpiry(docId: string, now = Date.now()): Promise<LinkInfo[]> {
  const doc = indexStore.get().docs.find((d) => d.id === docId)
  if (!doc || !doc.keys.signKey) return []
  const expired = (doc.links as LinkInfo[]).filter((l) => isExpired(l, now))
  if (expired.length === 0) return []
  const removed: LinkInfo[] = []
  for (const l of expired) {
    try {
      if (l.passwordProtected && l.slot) await deletePasswordLink({ docId, keys: doc.keys, slot: l.slot })
      else if (l.serverId && backend().revokeLink) await backend().revokeLink!({ docId, keys: doc.keys, linkId: l.serverId })
      else continue // a plain key link: the date is only a reminder until the server can enforce it
      removed.push(l)
    } catch {
      /* offline: try again next time */
    }
  }
  if (removed.length) {
    const ids = new Set(removed.map((l) => l.id))
    const cur = indexStore.get().docs.find((d) => d.id === docId)
    if (cur) await setLinks(docId, cur.links.filter((l) => !ids.has(l.id)))
  }
  return removed
}

/** Links that can expire right now (server or client enforcement). */
export function canExpire(l: Pick<LinkInfo, 'passwordProtected' | 'serverId'>, caps: { linkExpiry: boolean; keyLinkExpiry: boolean }): boolean {
  if (l.passwordProtected) return true
  return caps.keyLinkExpiry
}

export function linksOf(doc: DocEntry): LinkInfo[] {
  return doc.links as LinkInfo[]
}

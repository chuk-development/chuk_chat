/*
 * Access token of the signed-in Chuk account, for the "chuk" AI provider.
 * The Flutter host sends it through the bridge (command setAccessToken).
 * Kept in memory only: never written to storage, never put in a URL.
 */
let token: string | null = null
const waiters = new Set<(t: string) => void>()

const listeners = new Set<(t: string | null) => void>()

export function setAccessToken(t: string | null) {
  const changed = (t || null) !== token
  token = t || null
  if (token) for (const w of waiters) w(token)
  waiters.clear()
  if (changed) for (const l of listeners) l(token)
}

/** The token or null (no throw): for the sync layer (registration of documents made offline, invites). */
export function getAccessTokenOrNull(): string | null {
  return token
}

/** Called when the token changes (sign-in, refresh, sign-out). */
export function onAccessToken(cb: (t: string | null) => void): () => void {
  listeners.add(cb)
  return () => listeners.delete(cb)
}

export function hasAccessToken() {
  return !!token
}

export function getAccessToken(): string {
  if (!token) throw new Error('Nicht angemeldet: Die KI über das Chuk-Konto braucht die Anmeldung in der Chuk-App. Alternativ in den Einstellungen eine eigene API eintragen.')
  return token
}

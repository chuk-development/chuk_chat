/*
 * Access token of the signed-in Chuk account, for the "chuk" AI provider.
 * The Flutter host sends it through the bridge (command setAccessToken).
 * Kept in memory only: never written to storage, never put in a URL.
 */
let token: string | null = null
const waiters = new Set<(t: string) => void>()

export function setAccessToken(t: string | null) {
  token = t || null
  if (token) for (const w of waiters) w(token)
  waiters.clear()
}

export function hasAccessToken() {
  return !!token
}

export function getAccessToken(): string {
  if (!token) throw new Error('Nicht angemeldet: Die KI über das Chuk-Konto braucht die Anmeldung in der Chuk-App. Alternativ in den Einstellungen eine eigene API eintragen.')
  return token
}

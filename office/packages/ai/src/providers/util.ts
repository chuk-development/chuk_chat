import { ProviderError } from './types'

export function joinUrl(base: string, path: string): string {
  return base.replace(/\/+$/, '') + '/' + path.replace(/^\/+/, '')
}

export function parseArgs(raw: string): { args: unknown; argsError?: string } {
  const text = raw.trim()
  if (text === '') return { args: {} }
  try {
    return { args: JSON.parse(text) }
  } catch (e) {
    return { args: {}, argsError: `Die Argumente sind kein gültiges JSON: ${(e as Error).message}` }
  }
}

/** Turns a non-2xx response into a ProviderError with a short message (no body dump). */
export async function httpError(res: Response): Promise<ProviderError> {
  let detail = ''
  try {
    const text = await res.text()
    try {
      const j = JSON.parse(text)
      detail = String(j?.error?.message ?? j?.message ?? j?.detail ?? '')
    } catch {
      detail = text.slice(0, 200)
    }
  } catch {
    /* body unreadable */
  }
  const base =
    res.status === 401 || res.status === 403
      ? 'Anmeldung beim Modell fehlgeschlagen'
      : res.status === 402
        ? 'Guthaben aufgebraucht'
        : res.status === 429
          ? 'Zu viele Anfragen, bitte kurz warten'
          : res.status >= 500
            ? 'Der Modell-Dienst ist gerade nicht erreichbar'
            : 'Die Anfrage wurde abgelehnt'
  return new ProviderError(detail ? `${base} (${res.status}): ${detail}` : `${base} (${res.status}).`, {
    status: res.status,
  })
}

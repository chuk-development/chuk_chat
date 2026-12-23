// HTTP helpers shared by the API, the blob client and the account index.

export function httpBase(serverUrl: string): string {
  const u = new URL(serverUrl);
  if (u.protocol === 'ws:') u.protocol = 'http:';
  else if (u.protocol === 'wss:') u.protocol = 'https:';
  u.pathname = u.pathname.replace(/\/v1\/ws$/, '').replace(/\/+$/, '');
  u.search = '';
  u.hash = '';
  return u.toString().replace(/\/+$/, '');
}

export class SyncHttpError extends Error {
  constructor(
    public status: number,
    public code: string,
    public retryAfterMs?: number,
    public body: Record<string, unknown> = {},
  ) {
    super(`${status} ${code}`);
    this.name = 'SyncHttpError';
  }
}

/** A Supabase access token, or a function that returns a fresh one. */
export type TokenSource = string | (() => string | Promise<string>);

export async function tokenOf(t: TokenSource | undefined): Promise<string | undefined> {
  if (!t) return undefined;
  return typeof t === 'function' ? await t() : t;
}

export async function call(
  serverUrl: string,
  method: string,
  path: string,
  body?: unknown,
  headers: Record<string, string> = {},
): Promise<Record<string, unknown>> {
  const h: Record<string, string> = { ...headers };
  if (body !== undefined) h['content-type'] = 'application/json';
  const res = await fetch(httpBase(serverUrl) + path, {
    method,
    headers: h,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const j = (await res.json().catch(() => ({}))) as Record<string, unknown>;
  if (!res.ok) throw new SyncHttpError(res.status, String(j.error ?? 'error'), j.retryAfterMs as number | undefined, j);
  return j;
}

export function bearer(token: string | undefined): Record<string, string> {
  return token ? { authorization: `Bearer ${token}` } : {};
}

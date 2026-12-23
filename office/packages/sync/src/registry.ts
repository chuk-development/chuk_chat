// Shared state of this page: runtime config (server URL, access token),
// registration state of documents made offline, open providers.

import type { TokenSource } from './http.js';

export type RegistrationState =
  /** made on this device, the server does not know it yet (offline, or not tried) */
  | 'local'
  | 'registering'
  /** the server has it (also: every document that was never local) */
  | 'registered'
  /** the server has accounts on and needs a sign-in first */
  | 'auth_required'
  /** refused for good (for example another document with this id: practically impossible) */
  | 'failed';

export interface SyncConfig {
  serverUrl?: string;
  accessToken?: TokenSource;
}

interface LiveProvider {
  docId: string;
  followConfig: boolean;
  setServerUrl(url: string): void;
  setAccessToken(t: TokenSource | undefined): void;
  registrationDone(): void;
}

const config: SyncConfig = {};
const configCbs = new Set<(c: SyncConfig) => void>();
const states = new Map<string, { state: RegistrationState; error?: string }>();
const stateCbs = new Set<(docId: string, state: RegistrationState, error?: string) => void>();
const live = new Set<LiveProvider>();
/** Registrations of stores without key-value records (kept in memory). */
export const memoryRegistrations = new Map<string, { v: 1; docId: string; body: Record<string, unknown>; createdAt: number }>();

/**
 * Runtime configuration (the Flutter host sends it after the page loaded).
 * Open documents that follow the config (`followConfig`, the default when
 * opened without an explicit serverUrl) reconnect to the new server; a
 * registration that waited for a sign-in is tried again with the new token.
 */
export function configure(c: SyncConfig): SyncConfig {
  if ('serverUrl' in c && c.serverUrl) config.serverUrl = c.serverUrl;
  if ('accessToken' in c) config.accessToken = c.accessToken;
  for (const p of live) {
    if (!p.followConfig) continue;
    if (c.serverUrl) p.setServerUrl(c.serverUrl);
    if ('accessToken' in c) p.setAccessToken(c.accessToken);
  }
  for (const cb of configCbs) cb({ ...config });
  return { ...config };
}

export function getConfig(): SyncConfig {
  return { ...config };
}

export function onConfig(cb: (c: SyncConfig) => void): () => void {
  configCbs.add(cb);
  return () => configCbs.delete(cb);
}

export function registrationState(docId: string): RegistrationState {
  return states.get(docId)?.state ?? 'registered';
}

export function registrationError(docId: string): string | undefined {
  return states.get(docId)?.error;
}

export function setRegistrationState(docId: string, state: RegistrationState, error?: string) {
  const cur = states.get(docId);
  if (cur?.state === state && cur.error === error) return;
  if (state === 'registered') {
    states.delete(docId);
    for (const p of live) if (p.docId === docId) p.registrationDone();
  } else states.set(docId, { state, error });
  for (const cb of stateCbs) cb(docId, state, error);
}

/** Called on every registration state change (docId, state, error code). */
export function onRegistration(cb: (docId: string, state: RegistrationState, error?: string) => void): () => void {
  stateCbs.add(cb);
  return () => stateCbs.delete(cb);
}

export function trackProvider(p: LiveProvider): () => void {
  live.add(p);
  return () => live.delete(p);
}

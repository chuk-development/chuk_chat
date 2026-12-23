/*
 * Message format between the web app and a host WebView (Flutter).
 * Version 1. All messages are plain JSON objects.
 *
 * Web -> host (events):   { v: 1, type: 'event', name, data }
 * Host -> web (commands): { v: 1, type: 'command', id?, name, data }
 * Web -> host (replies):  { v: 1, type: 'result', id, ok, error? }
 */
import type { AppId } from '@/integration/types'

export const BRIDGE_VERSION = 1

export interface BridgeEvents {
  /** The app is loaded and accepts commands. */
  ready: { version: number; app: 'chuk-office'; route: string }
  /** Title of the open document changed (or a document was opened). */
  title: { docId: string; title: string; app: AppId }
  /** Unsynced local changes exist (true) or everything is saved (false). */
  dirty: { docId: string; dirty: boolean }
  /** The user pressed "Teilen"; the host may show its own share sheet. */
  shareRequested: { docId: string; title: string; url?: string }
  /** A document was opened or closed (docId null = home page). */
  route: { path: string; docId: string | null }
  /** Theme in effect after a change. */
  theme: { theme: string; dark: boolean }
  /**
   * The key set of a document the page knows (created, imported, opened).
   * Sent once per document and again when its title or keys change, so the
   * host can keep its own sealed index. Never logged on either side.
   */
  documentKeys: { docId: string; app: AppId; title: string; keys: { docKey: string; signKey?: string; verifyKey: string } }
  /**
   * An exported file for the host to save or share natively. Large files come
   * in parts: same transferId, index 0..count-1, data = base64 of the part.
   */
  saveFile: { transferId: string; name: string; mime: string; size: number; index: number; count: number; data: string }
  /** Answer to aiExecute (./ai-bridge.ts). result: text for the model; image: PNG data URL; fileTransferId: the saveFile transfer of an export. */
  aiResult: { callId: string; ok: boolean; result: string; image?: string; docId?: string; app?: AppId; title?: string; fileTransferId?: string }
}

/** Runtime settings from the host (all fields optional). */
export interface HostConfig {
  /** Sync server (wss:// or ws:// for local work). */
  syncUrl?: string
  /** Where heavy WASM modules left out of the app bundle are fetched from (ends with /). */
  assetBaseUrl?: string
  /** Feature switches by name. */
  features?: Record<string, boolean>
  /** Public origin of share links (https://office.chuk.chat); the page's own origin is the host's loopback server (SEC-02). */
  linkBase?: string
}

/** A person the share dialog can invite (host app contacts with a Chuk account). */
export interface HostContact {
  /** Chuk account id (user id); invites by account need it. */
  id: string
  name: string
  email?: string
  color?: string
  /** Account box key, when the host knows it (else looked up on the server). */
  publicKey?: string
}

export interface BridgeCommands {
  /** Open a document by id with its keys (keys never travel in the URL here). */
  openDocument: { docId: string; app: AppId; title?: string; keys: { docKey: string; signKey?: string; verifyKey: string } }
  /** Theme id ('light', 'dark', 'graphit', 'nachtblau', 'sepia', 'kontrast') or 'system'. */
  setTheme: { theme: string; darkPaper?: boolean }
  /** The signed-in user of the host app. */
  setUser: { id: string; name: string; color?: string }
  /** Navigate inside the app ('/', '/settings', '/d/<id>'). */
  navigate: { path: string }
  /** Access token of the signed-in Chuk account (AI provider "chuk"). Memory only, null = signed out. */
  setAccessToken: { token: string | null }
  /** Runtime settings: sync URL, module URL, feature switches. Merged into the current ones. */
  setConfig: HostConfig
  /**
   * What the host draws around the page. hostTitleBar: the host shows the
   * document title (the page may drop its own title row). hostBack: the host
   * has its own Back (the page may drop its back chip).
   */
  setChrome: { hostTitleBar: boolean; hostBack: boolean }
  /**
   * A file to open as a new document. Small files in one message; large ones
   * in parts (same transferId, index 0..count-1, data = base64 of the part).
   * The page creates the document when the last part is in.
   */
  importFile: { transferId: string; name: string; mime?: string; index: number; count: number; data: string }
  /**
   * The Chuk account for invites by account and the account index (the same
   * document list on every device). `secret`: base64 or base64url of >= 32
   * bytes that are the same on every device of the account (e.g. HKDF of the
   * chuk_chat user key); null = signed out. Memory only, never stored.
   * The access token comes separately (setAccessToken).
   */
  setAccount: { userId: string; secret: string | null; name?: string }
  /** People for the share dialog (replaces the list from the host). */
  setContacts: { contacts: HostContact[] }
  /** One AI step from the host's chat (./ai-bridge.ts); answered with the aiResult event. */
  aiExecute: { callId: string; op: 'create' | 'status' | 'read' | 'edit' | 'export'; docId?: string; args?: Record<string, unknown> }
}

export type EventName = keyof BridgeEvents
export type CommandName = keyof BridgeCommands

export interface EventMessage<N extends EventName = EventName> {
  v: 1
  type: 'event'
  name: N
  data: BridgeEvents[N]
}

export interface CommandMessage<N extends CommandName = CommandName> {
  v: 1
  type: 'command'
  id?: string
  name: N
  data: BridgeCommands[N]
}

export interface ResultMessage {
  v: 1
  type: 'result'
  id: string
  ok: boolean
  error?: string
}

const COMMANDS: CommandName[] = ['openDocument', 'setTheme', 'setUser', 'navigate', 'setAccessToken', 'setConfig', 'setChrome', 'importFile', 'setAccount', 'setContacts', 'aiExecute']

/** Most contacts one setContacts message may carry. */
export const MAX_CONTACTS = 5000

/** Bytes of a base64 / base64url string (null when it is not one). */
export function base64Length(s: string): number | null {
  const t = s.replace(/=+$/, '')
  if (!/^[A-Za-z0-9+/_-]*$/.test(t)) return null
  return Math.floor((t.length * 3) / 4)
}

/** Largest file the page imports through the bridge (bytes). */
export const MAX_IMPORT_BYTES = 25 * 1024 * 1024

const isOptString = (v: unknown) => v === undefined || typeof v === 'string'

/** Validate an incoming message (string or object). Returns null for anything else. */
export function parseCommand(raw: unknown): CommandMessage | null {
  let m = raw
  if (typeof m === 'string') {
    try {
      m = JSON.parse(m)
    } catch {
      return null
    }
  }
  if (!m || typeof m !== 'object') return null
  const o = m as Record<string, unknown>
  if (o.v !== 1 || o.type !== 'command' || typeof o.name !== 'string') return null
  if (!COMMANDS.includes(o.name as CommandName)) return null
  if (!o.data || typeof o.data !== 'object') return null
  if (o.id !== undefined && typeof o.id !== 'string') return null
  const d = o.data as Record<string, unknown>
  switch (o.name) {
    case 'openDocument': {
      const k = d.keys as Record<string, unknown> | undefined
      if (typeof d.docId !== 'string' || !['docs', 'sheets', 'slides'].includes(d.app as string)) return null
      if (!k || typeof k.docKey !== 'string' || typeof k.verifyKey !== 'string') return null
      break
    }
    case 'setTheme':
      if (typeof d.theme !== 'string') return null
      break
    case 'setUser':
      if (typeof d.id !== 'string' || typeof d.name !== 'string') return null
      break
    case 'navigate':
      if (typeof d.path !== 'string' || !d.path.startsWith('/')) return null
      break
    case 'setAccessToken':
      if (d.token !== null && typeof d.token !== 'string') return null
      break
    case 'setConfig': {
      if (!isOptString(d.syncUrl) || !isOptString(d.assetBaseUrl)) return null
      if (typeof d.syncUrl === 'string' && !/^wss?:\/\//.test(d.syncUrl)) return null
      if (typeof d.assetBaseUrl === 'string' && !/^https?:\/\/.+\/$/.test(d.assetBaseUrl)) return null
      if (d.linkBase !== undefined && (typeof d.linkBase !== 'string' || !/^https:\/\/[^/?#\s]+\/?$/.test(d.linkBase))) return null
      if (d.features !== undefined) {
        if (!d.features || typeof d.features !== 'object' || Array.isArray(d.features)) return null
        if (!Object.values(d.features as object).every((v) => typeof v === 'boolean')) return null
      }
      break
    }
    case 'setChrome':
      if (typeof d.hostTitleBar !== 'boolean' || typeof d.hostBack !== 'boolean') return null
      break
    case 'setAccount': {
      if (typeof d.userId !== 'string' || !d.userId || d.userId.length > 200) return null
      if (!isOptString(d.name)) return null
      if (d.secret !== null) {
        if (typeof d.secret !== 'string') return null
        const n = base64Length(d.secret)
        if (n === null || n < 32 || n > 1024) return null
      }
      break
    }
    case 'setContacts': {
      const list = d.contacts
      if (!Array.isArray(list) || list.length > MAX_CONTACTS) return null
      for (const c of list) {
        if (!c || typeof c !== 'object') return null
        const x = c as Record<string, unknown>
        if (typeof x.id !== 'string' || !x.id || typeof x.name !== 'string') return null
        if (!isOptString(x.email) || !isOptString(x.color) || !isOptString(x.publicKey)) return null
      }
      break
    }
    case 'aiExecute':
      if (typeof d.callId !== 'string' || !/^[A-Za-z0-9_-]{1,100}$/.test(d.callId)) return null
      if (!['create', 'status', 'read', 'edit', 'export'].includes(d.op as string)) return null
      if (d.docId !== undefined && typeof d.docId !== 'string') return null
      if (d.args !== undefined && (!d.args || typeof d.args !== 'object' || Array.isArray(d.args))) return null
      break
    case 'importFile': {
      if (typeof d.transferId !== 'string' || !d.transferId || typeof d.name !== 'string' || !d.name) return null
      if (!isOptString(d.mime) || typeof d.data !== 'string') return null
      if (!Number.isInteger(d.index) || !Number.isInteger(d.count)) return null
      const index = d.index as number
      const count = d.count as number
      if (count < 1 || count > 4096 || index < 0 || index >= count) return null
      break
    }
  }
  return o as unknown as CommandMessage
}

/** base64 / base64url -> bytes (the account secret of setAccount). */
export function secretBytes(s: string): Uint8Array {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '')
  const bin = atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4))
  return Uint8Array.from(bin, (c) => c.charCodeAt(0))
}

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
}

/** Runtime settings from the host (all fields optional). */
export interface HostConfig {
  /** Sync server (wss:// or ws:// for local work). */
  syncUrl?: string
  /** Where heavy WASM modules left out of the app bundle are fetched from (ends with /). */
  assetBaseUrl?: string
  /** Feature switches by name. */
  features?: Record<string, boolean>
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

const COMMANDS: CommandName[] = ['openDocument', 'setTheme', 'setUser', 'navigate', 'setAccessToken', 'setConfig', 'setChrome', 'importFile']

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
      if (d.features !== undefined) {
        if (!d.features || typeof d.features !== 'object' || Array.isArray(d.features)) return null
        if (!Object.values(d.features as object).every((v) => typeof v === 'boolean')) return null
      }
      break
    }
    case 'setChrome':
      if (typeof d.hostTitleBar !== 'boolean' || typeof d.hostBack !== 'boolean') return null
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

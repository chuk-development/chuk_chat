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

const COMMANDS: CommandName[] = ['openDocument', 'setTheme', 'setUser', 'navigate', 'setAccessToken']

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
  }
  return o as unknown as CommandMessage
}

/*
 * Host WebView bridge (Flutter). Detects the host and carries events out
 * and commands in. Without a host every call is a no-op.
 *
 * Transports, first match wins:
 *  1. flutter_inappwebview: window.flutter_inappwebview.callHandler('chukOffice', msg)
 *  2. webview_flutter JavaScriptChannel named "ChukOfficeHost": ChukOfficeHost.postMessage(json)
 *  3. iframe parent: window.parent.postMessage(msg, '*')  (only when embedded)
 * Commands come in through window.chukOffice.receive(msgOrJson) or a
 * window "message" event (postMessage from the host or the parent frame).
 */
import { installAiBridge } from './ai-bridge'
import { installHost } from './host'
import { installModuleLoader } from './modules'
import { BRIDGE_VERSION, parseCommand, type BridgeCommands, type BridgeEvents, type CommandMessage, type CommandName, type EventName, type ResultMessage } from './protocol'

export type Transport = 'inappwebview' | 'channel' | 'parent' | 'none'

interface HostWindow extends Window {
  flutter_inappwebview?: { callHandler: (name: string, ...args: unknown[]) => Promise<unknown> }
  ChukOfficeHost?: { postMessage: (msg: string) => void }
  chukOffice?: { receive: (msg: unknown) => Promise<ResultMessage | null>; version: number; transport: Transport }
}

export function detectTransport(w: Window = window): Transport {
  const h = w as HostWindow
  if (h.flutter_inappwebview && typeof h.flutter_inappwebview.callHandler === 'function') return 'inappwebview'
  if (h.ChukOfficeHost && typeof h.ChukOfficeHost.postMessage === 'function') return 'channel'
  try {
    if (w.parent && w.parent !== w) return 'parent'
  } catch {
    /* cross-origin parent: still a parent */
    return 'parent'
  }
  return 'none'
}

type Handlers = { [N in CommandName]?: (data: BridgeCommands[N]) => void | Promise<void> }

export interface Bridge {
  transport: Transport
  emit<N extends EventName>(name: N, data: BridgeEvents[N]): void
  on(handlers: Handlers): () => void
  receive(raw: unknown): Promise<ResultMessage | null>
  dispose(): void
}

export function createBridge(w: Window = window): Bridge {
  const transport = detectTransport(w)
  const h = w as HostWindow
  const handlerSets: Handlers[] = []

  const send = (msg: unknown) => {
    try {
      if (transport === 'inappwebview') void h.flutter_inappwebview!.callHandler('chukOffice', msg)
      else if (transport === 'channel') h.ChukOfficeHost!.postMessage(JSON.stringify(msg))
      else if (transport === 'parent') w.parent.postMessage(msg, '*')
    } catch {
      /* host gone: ignore */
    }
  }

  const receive = async (raw: unknown): Promise<ResultMessage | null> => {
    const cmd: CommandMessage | null = parseCommand(raw)
    if (!cmd) return null
    let error: string | undefined
    let handled = false
    for (const set of handlerSets) {
      const fn = set[cmd.name] as ((d: unknown) => void | Promise<void>) | undefined
      if (!fn) continue
      handled = true
      try {
        await fn(cmd.data)
      } catch (e) {
        error = e instanceof Error ? e.message : String(e)
      }
    }
    if (!handled) error = `no handler for ${cmd.name}`
    const res: ResultMessage = { v: 1, type: 'result', id: cmd.id ?? '', ok: !error, ...(error ? { error } : {}) }
    if (cmd.id) send(res)
    return res
  }

  const onMessage = (e: MessageEvent) => {
    // Commands only from this window (the host's evaluateJavascript/postMessage)
    // or, inside an iframe, from the parent. Another window (a page that opened
    // this one, a popup, a child frame) must not set the account, config or token.
    const src = e.source as unknown
    if (src && src !== w && !(transport === 'parent' && src === w.parent)) return
    void receive(e.data)
  }
  w.addEventListener('message', onMessage)
  h.chukOffice = { receive, version: BRIDGE_VERSION, transport }

  return {
    transport,
    emit(name, data) {
      if (transport === 'none') return
      send({ v: 1, type: 'event', name, data })
    },
    on(handlers) {
      handlerSets.push(handlers)
      return () => {
        const i = handlerSets.indexOf(handlers)
        if (i >= 0) handlerSets.splice(i, 1)
      }
    },
    receive,
    dispose() {
      w.removeEventListener('message', onMessage)
      if (h.chukOffice?.receive === receive) delete h.chukOffice
    },
  }
}

let shared: Bridge | null = null

/**
 * The app-wide bridge (created on first use). It also installs the host
 * integration (./host.ts: setConfig, setChrome, importFile, documentKeys,
 * saveFile) and the on-demand WASM loader (./modules.ts).
 */
export function bridge(): Bridge {
  if (!shared) {
    shared = createBridge()
    installModuleLoader()
    installHost(shared)
    installAiBridge(shared)
  }
  return shared
}

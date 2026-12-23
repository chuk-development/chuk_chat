/*
 * The Flutter chat's AI in the page (docs/OFFICE.md, "Office in the chat";
 * office/app/README.md, "Bridge protocol").
 *
 * Host -> page: `aiExecute { callId, op, docId?, args }`
 * Page -> host: `aiResult { callId, ok, result, image?, docId?, app?, title?, fileTransferId? }`
 *
 * ops:
 *  - create  { app, title, initial?: { name, args } }: a new document by the
 *            same path as "Neu" on the start page (stores/documents
 *            createDoc), opened at /d/<id>; `initial` is the first tool call
 *            of its toolset (the first content).
 *  - status  the open editor of docId: app and title.
 *  - read    { range?, slide?, tools? }: the toolset's read view, plus the
 *            edit tools (name, description, parameters) when tools is true.
 *  - edit    { name, args }: one toolset call. It runs in one transaction
 *            with the AI origin (ctx = { runId: callId, toolCallId: callId }),
 *            so undo removes it as one step and the user sees it live.
 *  - export  { format }: exportFile; the file goes to the host first as
 *            saveFile parts (transferId = `<callId>-file`), then aiResult
 *            names that transfer.
 *
 * The editor comes from ./ai-editors.ts (the editor page registers it).
 * Every failure is an aiResult with ok false; nothing is logged (results
 * hold document content). Installed only for the Flutter host transports
 * (flutter_inappwebview, the ChukOfficeHost channel), never for a framing
 * page.
 */
import type { AppId, ToolCallContext, ToolResult } from '@/integration/types'

import type { Bridge } from './bridge'
import { aiEditor, waitForAiEditor, type AiEditor } from './ai-editors'
import { bytesToBase64, mimeForName } from './host'
import type { BridgeCommands, BridgeEvents } from './protocol'

/** The page's document list as the AI bridge needs it (injected for tests). */
export interface AiDocs {
  loadIndex(): Promise<void>
  createDoc(opts: { app: AppId; title: string }): Promise<{ id: string; title: string }>
  find(id: string): { app: AppId; title: string } | undefined
}

export interface AiBridgeOptions {
  docs?: () => Promise<AiDocs>
  navigate?: (path: string) => void | Promise<unknown>
  /** How long an op waits for the document's editor (default 30 s). */
  editorTimeoutMs?: number
  /** Bytes per saveFile part before base64 (default 512 KB). */
  partBytes?: number
}

type Reply = Omit<BridgeEvents['aiResult'], 'callId'>

const APPS: AppId[] = ['docs', 'sheets', 'slides']

/** Longest text the read op returns (the host caps tool results too). */
const MAX_READ_CHARS = 60_000

/** A title as a file name: no path, no leading dots, short (SEC-10). */
export function safeExportName(title: string, format: string): string {
  let base = (title.split(/[/\\]/).pop() ?? '')
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f:*?"<>|]/g, '_')
    .replace(/^[.\s]+/, '')
    .replace(/[.\s]+$/, '')
  if (base.length > 100) base = base.slice(0, 100).trimEnd()
  const ext = format.toLowerCase().replace(/[^a-z0-9]/g, '')
  return `${base || 'Dokument'}.${ext}`
}

function defaultDocs(): Promise<AiDocs> {
  return import('@/stores/documents').then((m) => ({
    loadIndex: m.loadIndex,
    async createDoc(opts) {
      const e = await m.createDoc({ app: opts.app, title: opts.title })
      return { id: e.id, title: e.title }
    },
    find(id) {
      const d = m.indexStore.get().docs.find((x) => x.id === id)
      return d ? { app: d.app, title: d.title } : undefined
    },
  }))
}

/** Tool list for the model: one line each, parameters as compact JSON. */
export function describeTools(tools: { name: string; description: string; parameters: object }[]): string {
  return tools.map((t) => `- ${t.name}: ${t.description}\n  parameters: ${JSON.stringify(t.parameters)}`).join('\n')
}

/** Registers `aiExecute` on [b]. Returns the removal. */
export function installAiBridge(b: Bridge, opts: AiBridgeOptions = {}): () => void {
  // Only the app's own WebView may drive the AI: a page that frames the web
  // build (transport 'parent') must not create documents or pull exports.
  if (b.transport !== 'inappwebview' && b.transport !== 'channel') return () => {}
  const docsP = opts.docs ?? defaultDocs
  const navigate = opts.navigate ?? ((path: string) => b.receive({ v: 1, type: 'command', name: 'navigate', data: { path } }))
  const editorTimeout = opts.editorTimeoutMs ?? 30_000
  const partBytes = opts.partBytes ?? 512 * 1024

  async function editorOf(docId: string | undefined): Promise<AiEditor | Reply> {
    if (!docId) return { ok: false, result: 'Error: no document id.' }
    const ed = aiEditor(docId) ?? (await waitForAiEditor(docId, editorTimeout))
    if (!ed) return { ok: false, result: 'Error: the document did not open in Office (no editor). It may be unknown on this device.' }
    return ed
  }

  async function titleOf(docId: string): Promise<string | undefined> {
    try {
      return (await docsP()).find(docId)?.title
    } catch {
      return undefined
    }
  }

  async function sendFile(transferId: string, name: string, blob: Blob) {
    const bytes = new Uint8Array(await blob.arrayBuffer())
    const count = Math.max(1, Math.ceil(bytes.byteLength / partBytes))
    const mime = blob.type || mimeForName(name)
    for (let i = 0; i < count; i++) {
      const data = bytesToBase64(bytes.subarray(i * partBytes, (i + 1) * partBytes))
      b.emit('saveFile', { transferId, name, mime, size: bytes.byteLength, index: i, count, data })
      if (count > 1) await new Promise((r) => setTimeout(r, 0))
    }
  }

  async function run(d: BridgeCommands['aiExecute']): Promise<Reply> {
    const args = (d.args ?? {}) as Record<string, unknown>
    const ctx: ToolCallContext = { runId: d.callId, toolCallId: d.callId }
    switch (d.op) {
      case 'create': {
        const app = args.app as AppId
        if (!APPS.includes(app)) return { ok: false, result: 'Error: app must be docs, sheets or slides.' }
        const title = typeof args.title === 'string' && args.title.trim() ? args.title.trim().slice(0, 200) : ''
        const docs = await docsP()
        await docs.loadIndex()
        const entry = await docs.createDoc({ app, title })
        await navigate(`/d/${entry.id}`)
        const ed = await waitForAiEditor(entry.id, editorTimeout)
        if (!ed) return { ok: false, result: 'Error: the new document was made but its editor did not open.', docId: entry.id, app, title: entry.title }
        const initial = args.initial as { name?: unknown; args?: unknown } | undefined
        let note = ''
        if (initial && typeof initial.name === 'string') {
          const r = await ed.api.ai.execute(initial.name, initial.args ?? {}, ctx)
          note = r.ok ? 'First content written.' : `The first content failed: ${r.result}`
        }
        return { ok: true, result: note, docId: entry.id, app, title: entry.title }
      }
      case 'status': {
        const ed = await editorOf(d.docId)
        if (!('api' in ed)) return ed
        return { ok: true, result: 'open', docId: d.docId, app: ed.app, title: await titleOf(d.docId!) }
      }
      case 'read': {
        const ed = await editorOf(d.docId)
        if (!('api' in ed)) return ed
        const view = ed.api.ai.readView({
          ...(typeof args.range === 'string' ? { range: args.range } : {}),
          ...(typeof args.slide === 'number' ? { slide: args.slide } : {}),
        })
        const text = view.length > MAX_READ_CHARS ? `${view.slice(0, MAX_READ_CHARS)}\n[... cut; read a smaller range]` : view
        const title = await titleOf(d.docId!)
        const head = `${ed.app} document "${title ?? ''}"${ed.mode === 'view' || ed.mode === 'comment' ? ' (read only)' : ''}`
        const tools = args.tools === false ? '' : `\n\nEdit tools for office_edit:\n${describeTools(ed.api.ai.tools)}`
        return { ok: true, result: `${head}\n\n${text}${tools}`, docId: d.docId, app: ed.app, title }
      }
      case 'edit': {
        const ed = await editorOf(d.docId)
        if (!('api' in ed)) return ed
        const name = args.name
        if (typeof name !== 'string' || !ed.api.ai.tools.some((t) => t.name === name)) {
          return { ok: false, result: `Error: no tool "${String(name)}" in this ${ed.app} document. Tools: ${ed.api.ai.tools.map((t) => t.name).join(', ')}` }
        }
        const def = ed.api.ai.tools.find((t) => t.name === name) as { readOnly?: boolean } | undefined
        if ((ed.mode === 'view' || ed.mode === 'comment') && !def?.readOnly) {
          return { ok: false, result: 'Error: this document is open read only; it cannot be changed.' }
        }
        const r: ToolResult = await ed.api.ai.execute(name, args.args ?? {}, ctx)
        return {
          ok: r.ok,
          result: r.result,
          ...(r.image && r.image.startsWith('data:image/png;base64,') ? { image: r.image } : {}),
          docId: d.docId,
          app: ed.app,
        }
      }
      case 'export': {
        const ed = await editorOf(d.docId)
        if (!('api' in ed)) return ed
        const format = typeof args.format === 'string' ? args.format.toLowerCase() : ''
        const formats = ed.api.exportFormats
        if (!format || (formats && !formats.includes(format))) {
          return { ok: false, result: `Error: ${ed.app} exports as ${(formats ?? []).join(', ')}.` }
        }
        const blob = await ed.api.exportFile(format)
        const name = safeExportName((await titleOf(d.docId!)) ?? '', format)
        const transferId = `${d.callId}-file`
        await sendFile(transferId, name, blob)
        return { ok: true, result: `Exported ${name}.`, docId: d.docId, app: ed.app, fileTransferId: transferId }
      }
    }
    return { ok: false, result: `Error: unknown op ${String(d.op)}.` }
  }

  return b.on({
    async aiExecute(d) {
      let reply: Reply
      try {
        reply = await run(d)
      } catch (e) {
        reply = { ok: false, result: `Error: ${e instanceof Error ? e.message : String(e)}` }
      }
      b.emit('aiResult', { callId: d.callId, ...reply })
    },
  })
}

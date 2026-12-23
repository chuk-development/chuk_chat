import { afterEach, describe, expect, it, vi } from 'vitest'

import { installAiBridge, safeExportName, type AiDocs } from './ai-bridge'
import { registerAiEditor, resetAiEditorsForTests, type AiEditor } from './ai-editors'
import { createBridge } from './bridge'
import { parseCommand } from './protocol'

function hostWindow() {
  const listeners: ((e: MessageEvent) => void)[] = []
  const sent: { name: string; data: Record<string, unknown> }[] = []
  const w = {
    ChukOfficeHost: { postMessage: (json: string) => sent.push(JSON.parse(json)) },
    addEventListener: (_: string, l: (e: MessageEvent) => void) => listeners.push(l),
    removeEventListener: () => {},
  } as unknown as Window
  ;(w as unknown as { parent: unknown }).parent = w
  return { w, sent }
}

function fakeEditor(over: Partial<AiEditor> = {}): AiEditor & { calls: unknown[] } {
  const calls: unknown[] = []
  return {
    app: 'docs',
    calls,
    api: {
      ai: {
        app: 'docs',
        tools: [
          { name: 'doc_insert_after', description: 'insert', parameters: { type: 'object' } },
          { name: 'doc_render', description: 'render', parameters: { type: 'object' }, readOnly: true } as never,
        ],
        readView: () => '[b1] # Angebot',
        execute: async (name, args, ctx) => {
          calls.push({ name, args, ctx })
          return name === 'doc_render' ? { ok: true, result: 'Seite 1', image: 'data:image/png;base64,AAAA' } : { ok: true, result: 'eingefügt' }
        },
      },
      exportFile: async () => new Blob(['PK-docx'], { type: 'application/x-test' }),
      exportFormats: ['docx', 'pdf'],
    },
    ...over,
  }
}

function docsStub(): AiDocs & { made: string[] } {
  const made: string[] = []
  const titles = new Map<string, string>()
  return {
    made,
    loadIndex: async () => {},
    async createDoc({ app, title }) {
      const id = `doc${made.length + 1}`
      made.push(`${app}:${title}`)
      titles.set(id, title)
      return { id, title }
    },
    find: (id) => (titles.has(id) ? { app: 'docs', title: titles.get(id)! } : { app: 'docs', title: '../../evil/Bericht' }),
  }
}

const results = (sent: { name: string; data: Record<string, unknown> }[]) =>
  sent.filter((m) => m.name === 'aiResult').map((m) => m.data)

const cmd = (data: Record<string, unknown>) => ({ v: 1, type: 'command', name: 'aiExecute', data })

afterEach(() => resetAiEditorsForTests())

describe('aiExecute protocol', () => {
  it('validates the command', () => {
    expect(parseCommand(cmd({ callId: 'ai-1', op: 'read', docId: 'd' }))?.name).toBe('aiExecute')
    expect(parseCommand(cmd({ callId: 'ai 1', op: 'read' }))).toBeNull()
    expect(parseCommand(cmd({ callId: 'ai-1', op: 'drop' }))).toBeNull()
    expect(parseCommand(cmd({ callId: 'ai-1', op: 'edit', args: [] }))).toBeNull()
  })

  it('accepts only an https link base in setConfig', () => {
    const conf = (linkBase: unknown) => ({ v: 1, type: 'command', name: 'setConfig', data: { linkBase } })
    expect(parseCommand(conf('https://office.chuk.chat'))).not.toBeNull()
    expect(parseCommand(conf('http://127.0.0.1:47180'))).toBeNull()
    expect(parseCommand(conf('https://x/a#k='))).toBeNull()
  })
})

describe('ai bridge', () => {
  it('creates a document, opens it and writes the first content', async () => {
    const { w, sent } = hostWindow()
    const b = createBridge(w)
    const docs = docsStub()
    const paths: string[] = []
    const ed = fakeEditor()
    installAiBridge(b, {
      docs: async () => docs,
      navigate: (p) => {
        paths.push(p)
        registerAiEditor(p.slice(3), ed)
      },
    })
    await b.receive(cmd({ callId: 'ai-1', op: 'create', args: { app: 'docs', title: 'Angebot', initial: { name: 'doc_insert_after', args: { id: 'end', markdown: '# Angebot' } } } }))
    expect(docs.made).toEqual(['docs:Angebot'])
    expect(paths).toEqual(['/d/doc1'])
    expect(ed.calls).toEqual([{ name: 'doc_insert_after', args: { id: 'end', markdown: '# Angebot' }, ctx: { runId: 'ai-1', toolCallId: 'ai-1' } }])
    expect(results(sent)).toEqual([{ callId: 'ai-1', ok: true, result: 'First content written.', docId: 'doc1', app: 'docs', title: 'Angebot' }])
  })

  it('reads with the tool list and edits through the toolset', async () => {
    const { w, sent } = hostWindow()
    const b = createBridge(w)
    const ed = fakeEditor()
    registerAiEditor('d1', ed)
    installAiBridge(b, { docs: async () => docsStub() })
    await b.receive(cmd({ callId: 'ai-2', op: 'read', docId: 'd1', args: { tools: true } }))
    const read = results(sent)[0]
    expect(read.ok).toBe(true)
    expect(read.result).toContain('[b1] # Angebot')
    expect(read.result).toContain('- doc_insert_after: insert')
    await b.receive(cmd({ callId: 'ai-3', op: 'edit', docId: 'd1', args: { name: 'doc_render', args: { page: 1 } } }))
    expect(results(sent)[1]).toMatchObject({ callId: 'ai-3', ok: true, result: 'Seite 1', image: 'data:image/png;base64,AAAA' })
    await b.receive(cmd({ callId: 'ai-4', op: 'edit', docId: 'd1', args: { name: 'rm_rf', args: {} } }))
    expect(results(sent)[2]).toMatchObject({ ok: false })
    expect(String(results(sent)[2].result)).toContain('doc_insert_after')
  })

  it('refuses edits in a read-only document', async () => {
    const { w, sent } = hostWindow()
    const b = createBridge(w)
    registerAiEditor('d1', fakeEditor({ mode: 'view' }))
    installAiBridge(b, { docs: async () => docsStub() })
    await b.receive(cmd({ callId: 'ai-5', op: 'edit', docId: 'd1', args: { name: 'doc_insert_after', args: {} } }))
    expect(results(sent)[0]).toMatchObject({ ok: false })
  })

  it('exports: the file parts first, then the result naming the transfer', async () => {
    const { w, sent } = hostWindow()
    const b = createBridge(w)
    registerAiEditor('d1', fakeEditor())
    installAiBridge(b, { docs: async () => docsStub(), partBytes: 4 })
    await b.receive(cmd({ callId: 'ai-6', op: 'export', docId: 'd1', args: { format: 'docx' } }))
    const parts = sent.filter((m) => m.name === 'saveFile').map((m) => m.data)
    expect(parts).toHaveLength(2)
    expect(parts[0]).toMatchObject({ transferId: 'ai-6-file', name: 'Bericht.docx', index: 0, count: 2, size: 7 })
    const last = sent[sent.length - 1]
    expect(last.name).toBe('aiResult')
    expect(last.data).toMatchObject({ callId: 'ai-6', ok: true, fileTransferId: 'ai-6-file' })
    await b.receive(cmd({ callId: 'ai-7', op: 'export', docId: 'd1', args: { format: 'exe' } }))
    expect(results(sent)[1]).toMatchObject({ ok: false })
  })

  it('answers with an error when the editor never opens', async () => {
    const { w, sent } = hostWindow()
    const b = createBridge(w)
    installAiBridge(b, { docs: async () => docsStub(), editorTimeoutMs: 10 })
    await b.receive(cmd({ callId: 'ai-8', op: 'status', docId: 'nope' }))
    expect(results(sent)[0]).toMatchObject({ callId: 'ai-8', ok: false })
  })

  it('waits for an editor that registers later', async () => {
    const { w, sent } = hostWindow()
    const b = createBridge(w)
    installAiBridge(b, { docs: async () => docsStub() })
    const run = b.receive(cmd({ callId: 'ai-9', op: 'status', docId: 'd2' }))
    setTimeout(() => registerAiEditor('d2', fakeEditor({ app: 'sheets' })), 5)
    await run
    expect(results(sent)[0]).toMatchObject({ callId: 'ai-9', ok: true, app: 'sheets' })
  })

  it('is not installed for a framing page', async () => {
    const postMessage = vi.fn()
    const listeners: ((e: MessageEvent) => void)[] = []
    const parent = { postMessage }
    const w = { parent, addEventListener: (_: string, l: (e: MessageEvent) => void) => listeners.push(l), removeEventListener: () => {} } as unknown as Window
    const b = createBridge(w)
    expect(b.transport).toBe('parent')
    installAiBridge(b, { docs: async () => docsStub() })
    const res = await b.receive(cmd({ callId: 'ai-10', op: 'status', docId: 'd1' }))
    expect(res?.ok).toBe(false)
    expect(postMessage.mock.calls.every((c) => (c[0] as { name?: string }).name !== 'aiResult')).toBe(true)
  })
})

describe('safeExportName', () => {
  it('keeps a plain name and strips paths, dots and control characters', () => {
    expect(safeExportName('Angebot 2027', 'docx')).toBe('Angebot 2027.docx')
    expect(safeExportName('../../.local/share/x', 'md')).toBe('x.md')
    expect(safeExportName('..\\..\\Startup\\run', 'html')).toBe('run.html')
    expect(safeExportName('...', 'pdf')).toBe('Dokument.pdf')
    expect(safeExportName('a\u0000b:c', 'pdf')).toBe('a_b_c.pdf')
    expect(safeExportName('x'.repeat(300), 'pdf').length).toBe(104)
  })
})

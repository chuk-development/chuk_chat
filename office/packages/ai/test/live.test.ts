import { describe, expect, it } from 'vitest'

import { ChangeReview, createAnthropicProvider, createFakeDocToolset, createOpenAiProvider, runAgent } from '../src/core'

// One real request, only when the caller sets these variables. Never reads .env files.
const baseURL = process.env.OFFICE_AI_LIVE_BASEURL
const apiKey = process.env.OFFICE_AI_LIVE_KEY
const model = process.env.OFFICE_AI_LIVE_MODEL
const protocol = process.env.OFFICE_AI_LIVE_PROTOCOL ?? 'openai' // or "anthropic"

describe.skipIf(!baseURL || !apiKey || !model)('live model', () => {
  it('edits the fake document through tool calls', async () => {
    const provider =
      protocol === 'anthropic'
        ? createAnthropicProvider({ baseURL: baseURL!, apiKey: apiKey!, model: model!, browserAccess: false })
        : createOpenAiProvider({ baseURL: baseURL!, apiKey: apiKey!, model: model!, supportsImages: false })
    const tool = createFakeDocToolset([
      { id: 'b1', kind: 'h1', text: 'Angebot: Website-Relaunch' },
      { id: 'b2', kind: 'h2', text: '3. Preise' },
      { id: 'b3', kind: 'p', text: 'Alle Preise verstehen sich netto zuzüglich Umsatzsteuer.' },
    ])
    const res = await runAgent({
      provider,
      toolset: tool,
      userText: 'Füge nach Block b3 einen Absatz ein: "Zahlung: 50 % bei Auftrag, 50 % nach Abnahme." Prüfe danach mit doc_check.',
      maxSteps: 6,
    })
    expect(res.status, res.error).toBe('done')
    expect(res.toolCalls.some((c) => c.name === 'doc_insert_after' && c.status === 'done')).toBe(true)
    expect(tool.blocks().some((b) => b.text.includes('50 %'))).toBe(true)
    expect(new ChangeReview(res.runId, res.toolCalls, tool.hooks).changes.length).toBeGreaterThan(0)
  }, 120_000)
})

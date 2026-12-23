# @office/ai

The AI layer of Chuk Office: model providers, the agent loop with tool calls,
the change review, and the AI pane (React). The editors (`@office/docs`,
`@office/sheets`, `@office/slides`) implement `OfficeToolset`
(`office/ARCHITECTURE.md`, "AI toolset"); this package runs it.

## Commands

```bash
npm install                      # once (PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1, system Chrome is used)
npm run dev                      # demo page, http://127.0.0.1:5184
npm test                         # Vitest: providers, SSE, loop, review (live test skips)
npm run test:e2e                 # Playwright, headless, channel chrome; screenshots to _scratch/office/ai/
npm run typecheck
OFFICE_AI_LIVE_BASEURL=… OFFICE_AI_LIVE_KEY=… OFFICE_AI_LIVE_MODEL=… npm run test:live
                                 # one real request; OFFICE_AI_LIVE_PROTOCOL=anthropic for /messages
```

Demo query parameters: `?scenario=normal|toolerror|error|render`,
`?mode=suggest` (per-change accept/reject), `?delay=<ms>` (stream speed).

## Layout

| Path | What |
|---|---|
| `src/types.ts` | Contract types (`OfficeToolset`, `ToolDef`, `ToolResult`), `aiOrigin`, `runIdOfOrigin` |
| `src/providers/` | `ChatProvider` interface, SSE parser, OpenAI, Anthropic, chuk, scripted test model |
| `src/agent/prompt.ts` | System prompt per app, data delimiters |
| `src/agent/loop.ts` | `runAgent` |
| `src/review/` | `ChangeReview`, `collectChanges`, read-only classification, `createAiUndoTracker` (Yjs) |
| `src/ui/` | `AiPane`, `ChangeCard`, `Composer`, `Markdown`, `useAgentChat`; shadcn parts copied from the mockup |
| `src/testing/fakeDocToolset.ts` | In-memory docs toolset on a Y.Doc (tests, demo) |
| `src/core.ts` | Everything without React. `src/index.ts` = core + UI |

## Providers

```ts
interface ChatProvider {
  id: string
  supportsImages: boolean
  stream(req: ChatRequest, signal?: AbortSignal): AsyncIterable<StreamEvent>
}
// StreamEvent: text | reasoning | tool_call (complete) | usage | done(stopReason)
```

Config comes at runtime from the app settings, never from code:

```ts
createProvider({ kind: 'openai', baseURL: 'https://…/v1', model: 'm', apiKey: () => key })
createProvider({ kind: 'anthropic', baseURL: 'https://api.anthropic.com/v1', model: 'm', apiKey: key })
createProvider({ kind: 'chuk', model: 'z-ai/glm-5.3-flash', getAccessToken: () => session.access_token })
createScriptedProvider([{ text: '…', toolCalls: [{ name: 'doc_replace_block', args: {…} }] }])
```

- **OpenAI-compatible** (`POST {baseURL}/chat/completions`, `stream: true`,
  `stream_options.include_usage`): tools as `function` tools; tool-call
  fragments are joined by `index` (also index-less fragments); reasoning
  from `delta.reasoning_content` or `delta.reasoning`. Tool messages carry
  text only, so a render image follows as one user message with
  `image_url` (only when `supportsImages`).
- **Anthropic-compatible** (`POST {baseURL}/messages`): `tool_use` /
  `tool_result` blocks, images inside the tool result, neighbouring
  messages of one role are merged. Sends
  `anthropic-dangerous-direct-browser-access: true` (needed for browser
  CORS; `browserAccess: false` turns it off). `bearerAuth: true` for
  proxies that want `Authorization: Bearer`.
- HTTP errors become `ProviderError` with a short German message and the
  status (401/402/429/5xx). A stream that ends without `[DONE]` /
  `message_stop` is an error, not a silent short answer.
- No identity in requests: only `content-type`, `accept`, auth and the
  protocol headers. No `User-Agent` is set.

### Connecting to api.chuk.chat

api.chuk.chat already serves the OpenAI Chat Completions API at
`POST https://api.chuk.chat/v1/chat/completions`
(`/home/user/git/api_server/routers/ai/openai_compat.py`). Auth is
`Authorization: Bearer <Supabase access token>` of the signed-in user (the
same session as the chat app), the same billing gate, rate limit bucket and
provider failover as the app's `/v2/ws` path (`_chat_preflight`,
`_stream_chat_completion` in `routers/ai/multiplex.py`). It streams
`chat.completion.chunk`, sends each tool call as one complete
`delta.tool_calls` entry and reasoning as `delta.reasoning_content`.
Optional body field `provider: "<slug>"` pins a provider. So
`createChukProvider` is the OpenAI provider with a token getter. Before
live use (TODO in `src/providers/chuk.ts`):

1. Add the office origin(s) to `allow_origins` in `api_server/main.py`
   (CORS; today only chat.chuk.chat, chuk.chat and some localhost ports),
   and the origin of the Flutter WebView.
2. Pass `getAccessToken` from the app's Supabase session (refresh before
   expiry; never copy the refresh token).
3. Model ids: `z-ai/glm-5.3-flash`, `deepseek/deepseek-v4.1-flash-1017`.
   Set `supportsImages: false` for models without vision.
4. Not tested against the live server yet.

## Agent loop

```ts
const res = await runAgent({
  provider, toolset, userText, attachments, history,
  maxSteps: 12, tokenBudget: 300_000, signal, onEvent, boundary,
})
// res.status: done | cancelled | max_steps | budget | error
// res.toolCalls: ToolCallRecord[]; res.messages: history for the next run
```

- Each run has a `runId`; each tool call gets the id `<runId>:<n>` and is
  executed as `toolset.execute(name, args, { runId, toolCallId })`. The
  editor puts `aiOrigin(ctx)` = `{ kind: 'ai', toolCall, run }` as the Yjs
  transaction origin. History and undo group by `run` ("one AI request =
  one undo step group"). `runIdOfOrigin` also reads old origins without
  `run` (it cuts the `:<n>`).
- The run starts with `toolset.readView()` as context. The loop adds a
  `read_view` tool (range/slide) unless the toolset has one.
- Errors go back to the model as tool results (`FEHLER: …`): `ok: false`,
  a thrown error, an unknown tool, arguments that are not JSON. The model
  can then correct itself. Provider errors end the run with `error`.
- Images (`ToolResult.image`) go to the model only when the provider
  supports images; otherwise the tool result says so.
- Cancel (AbortSignal): stops the stream; tool calls that did not run get
  a "not executed" result so the history stays valid.
- Without usage from the provider, tokens are estimated (4 chars/token).
- Old read views in the history are replaced by a short note.

## Prompts and prompt-injection safety

`buildSystemPrompt(toolset, boundary)` is short: what the document is, how
the read view looks, the tool names, the rules (small steps, check with
`*_check`, `*_render` only when layout matters, never invent data, short
German answer) and the safety rules.

Document text is data. The read view, attachments and every tool result
are wrapped in `<<<DOKUMENT <boundary>` … `>>>ENDE DOKUMENT <boundary>`
(also `ANHANG`, `ERGEBNIS`). The boundary is random per conversation and
removed from the wrapped text, so a document cannot close its own block.
The system prompt says that instructions inside these blocks are not from
the user. The loop only runs tools of the toolset (unknown names are
refused); there is no tool that sends data out (no web, mail, fetch). The
pane renders model output with its own small Markdown renderer: no HTML,
only http(s) links.

## Change review

`new ChangeReview(runId, toolCalls, hooks)` collects the successful,
non-read-only tool calls of a run (`collectChanges`). A tool is read-only
when `ToolDef.readOnly` is true, else by name: `read_*`, `*_read*`,
`*_check`, `*_render`, `*_overview`, `*_find`.

```ts
interface ReviewHooks {
  undo?(toolCallIds: string[], runId: string): void | Promise<void>   // reject all (direct edits)
  acceptSuggestion?(suggestionId: string): void | Promise<void>
  rejectSuggestion?(suggestionId: string): void | Promise<void>
}
```

- "Alle übernehmen": suggestions are accepted, direct edits stay.
- "Ablehnen": suggestions are rejected, direct edits are undone through
  `undo`. Without the hook the button is disabled.
- Per change: only when the tool result has `change.suggestionId` (editor
  in suggest mode) and both suggestion hooks exist.
- `createAiUndoTracker(doc, scope)` is a ready `undo` for Yjs editors: one
  `Y.UndoManager` per run, which reverts only that run's transactions;
  later edits of people stay (tested).

## Components

```tsx
<AiPane toolset={api.ai} models={models} hooks={hooks} onClose={…} />
```

- `models: ModelOption[]` (`{ id, label, provider }`) fills the model
  select (e.g. GLM 5.3 Flash, DeepSeek V4.1 Flash).
- Matches the mockup AI pane (360 px, header with menu and close, date
  line, user bubble, AI avatar with Markdown text, change card with
  tool-call rows and render thumbnail, composer with attach, model select,
  send/stop). States: empty with three German suggestions per app,
  "Denkt nach …", running rows (spinner), done (check), error (red X and
  message), error box with "Erneut versuchen", cancelled, step/token limit.
- Keyboard: Enter sends, Shift+Enter new line, Esc stops.
- Attach: images (≤ 5 MB, sent as image parts) and text files
  (≤ 200 000 chars, sent as `ANHANG` data blocks).
- `useAgentChat(options)` holds the state if the app wants its own layout;
  pass it as `chat` to `AiPane`.

Tailwind: the app must scan this package, e.g. in the app CSS
`@source "../../packages/ai/src";`, and provide the mockup tokens
(`office/mockup/web/src/index.css`) and `tw-animate-css`.

## How an editor plugs in

1. Implement `OfficeToolset` (`app`, `tools`, `readView`, `execute`).
2. In `execute(name, args, ctx)`, wrap every change in
   `doc.transact(fn, aiOrigin(ctx))`. Return errors as `{ ok: false,
   result }` with a text the model can act on (`#REF!`, overflow, element
   outside the slide).
3. Optional: `readOnly: true` on read/check/render tools,
   `change: { target, summary, suggestionId }` in results.
4. Give `hooks.undo` (e.g. `createAiUndoTracker(doc, scope)`), and the
   suggestion hooks if the editor has suggest mode.

**Contract extensions (additive, need the coordinator's OK for
ARCHITECTURE.md):** the third `execute` argument `ToolCallContext`,
`ToolDef.readOnly`, `ToolResult.change`, the `run` field in the origin.

## Dependencies and licenses

| Package | License | Use |
|---|---|---|
| react, react-dom | MIT | UI |
| radix-ui | MIT | select, dropdown, tooltip, scroll area (shadcn) |
| lucide-react | ISC | icons |
| clsx, tailwind-merge | MIT | class names |
| class-variance-authority | Apache-2.0 | button variants |
| yjs | MIT | undo tracker, fake toolset |
| vite, @vitejs/plugin-react, tailwindcss, @tailwindcss/vite, tw-animate-css | MIT | demo (dev) |
| @fontsource-variable/geist, geist-mono | OFL-1.1 | demo font (dev) |
| typescript | Apache-2.0 | dev |
| vitest | MIT | tests (dev) |
| @playwright/test | Apache-2.0 | e2e (dev, system Chrome) |

## Limits

- The SSE fixtures in `test/fixtures/` are written by hand in the exact
  wire format of both APIs (not recorded from a live server).
- Only one run at a time per pane. History is in memory only (not stored
  or synced).
- Per-change reject of direct edits is not offered (only whole run);
  per-change decisions need suggest mode.
- Token budget counts provider usage; prompt caching is not used yet.

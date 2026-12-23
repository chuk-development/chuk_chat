# Chuk Office: build plan and contracts

Plane epic: CHAT-407. Spec: `docs/notes/proposed/2026-12-22-proposal-office-docs.md`.
Look: `office/mockup/DESIGN.md` and the web mockup `office/mockup/web` (the
visual reference; the real app reuses its components and tokens).

Goal: a real office suite (Docs, Sheets, Slides) like Google Docs and
Microsoft 365, end-to-end encrypted, offline-first, with live collaboration
(cursors, selections, presence), version history, share links with password,
import and export of docx/xlsx/pptx, and AI editing through tool calls.
One TypeScript code base. The web serves it directly; the Flutter app
shows the same bundle in a WebView.

## Layout

Each folder is its own npm project with its own `node_modules` (no npm
workspaces: several agents install at the same time). TypeScript source is
shared through path aliases; the app deduplicates `yjs`, `y-protocols`,
`y-prosemirror`, `react`, `react-dom` in Vite (`resolve.dedupe`).

| Folder | Package | Owns |
|---|---|---|
| `office/packages/crypto` | `@office/crypto` | Keys, AES-256-GCM, Argon2id key wrap, Ed25519 signing, share link encode/decode |
| `office/packages/sync` | `@office/sync` | Yjs provider over WebSocket: encrypted updates and awareness, offline store (IndexedDB), snapshots, version history API |
| `office/server` | `@office/server` | Blind relay and store (Node 22, `ws`, SQLite). Never sees plaintext. Checks write signatures |
| `office/packages/docs` | `@office/docs` | Docs editor (TipTap/ProseMirror + Yjs), pages, comments, suggestions, docx/odt import and export, PDF via Typst, AI toolset |
| `office/packages/sheets` | `@office/sheets` | Sheets editor (grid, formulas via IronCalc WASM), xlsx import and export, AI toolset |
| `office/packages/slides` | `@office/slides` | Slides editor (fixed canvas, elements), pptx import and export, presenter mode, AI toolset |
| `office/packages/ai` | `@office/ai` | Model provider, agent loop with tool calls, generic text views, test model |
| `office/app` | `@office/app` | The product shell: home/document list, title bar, ribbon, panes, share dialog, history, themes, routing. Uses all packages |
| `office/mockup` | frozen | Visual reference only. Do not change |

Ports for local work: server 8787, app 5180, docs demo 5181, sheets demo
5182, slides demo 5183, ai demo 5184.

## Contracts between packages

### Editor packages (`docs`, `sheets`, `slides`)

Each exports one React component and an API object. The editor package does
not draw the ribbon: the app shell owns the ribbon and calls commands.

```ts
import type * as Y from 'yjs';
import type { Awareness } from 'y-protocols/awareness';

export interface OfficeUser { id: string; name: string; color: string; }

export interface EditorProps {
  doc: Y.Doc;               // the shared document (already synced or empty)
  awareness: Awareness;     // presence: cursor, selection, user
  user: OfficeUser;
  readOnly?: boolean;       // view links
  mode?: 'edit' | 'suggest' | 'view';
  onReady?: (api: EditorApi) => void;
}

export interface EditorApi {
  /** Command names are listed in the package README. Unknown name: throw. */
  run(command: string, args?: unknown): void;
  /** Toolbar state: active marks, font, size, alignment, selection info. */
  getState(): Record<string, unknown>;
  subscribe(listener: () => void): () => void;
  importFile(data: ArrayBuffer, format: string): Promise<void>;
  exportFile(format: string): Promise<Blob>;
  ai: OfficeToolset;
  /** Status bar numbers: words, pages, selection sum, slide n of m … */
  getStatus(): Record<string, string | number>;
}
```

Each editor package also has a demo page (`npm run dev`) that shows the
editor with a small test toolbar, two side-by-side instances on one local
`Y.Doc` pair (to prove collaboration without the server), and import/export
buttons.

### AI toolset (implemented by each editor, run by `@office/ai`)

```ts
export interface ToolDef {
  name: string;               // e.g. doc_replace_block
  description: string;        // short, for the model
  parameters: object;         // JSON Schema
}

export interface ToolResult {
  ok: boolean;
  result: string;             // text for the model, also errors and checks
  image?: string;             // optional PNG data URL (render tools)
}

export interface OfficeToolset {
  app: 'docs' | 'sheets' | 'slides';
  tools: ToolDef[];
  /** Compact text view with stable ids, for the model. */
  readView(options?: { range?: string; slide?: number }): string;
  execute(name: string, args: unknown): Promise<ToolResult>;
}
```

Every `execute` that changes the document runs in one Yjs transaction with
the origin `{ kind: 'ai', toolCall: '<id>' }`. Undo can then remove one AI
step, and the history shows it as an AI change.

### Contract extensions (in use since the app integration, 2026-12-23)

All additive; a toolset or editor that ignores them still works.

- `OfficeToolset.execute(name, args, ctx?)`: `ctx = { runId, toolCallId }`
  from the `@office/ai` agent loop. Docs, Sheets and Slides use
  `ctx.toolCallId` as `AiOrigin.toolCall` and set `AiOrigin.run = ctx.runId`
  (one AI request = one run; the change review undoes a run as a whole).
  Without `ctx` they number their calls as before.
- `AiOrigin` (each editor's class) has an optional `run` field.
- `ToolResult.change?: { target?, summary?, suggestionId? }`. Docs sets
  `suggestionId` (space separated suggestion ids) when it wrote the change as
  a suggestion, so the review can accept or reject each AI change.
- `ToolDef.readOnly?` (read/check/render tools); without it the AI package
  uses the naming rule.

Package changes made by the integration (all tests of each package green):

- `docs`: `src/types.ts` (`ToolCallContext`, `ToolResult.change`,
  `execute(…, ctx?)`, `AiOrigin.run`), `src/ai/toolset.ts` (origin from `ctx`,
  `change.suggestionId`).
- `sheets`: `src/ai/toolset.ts` (`AiOrigin.run`, `execute(…, ctx?)`),
  `src/model/types.ts` (signature).
- `slides`: `src/model/deck.ts` (`AiOrigin.run`), `src/ai/toolset.ts`
  (`ctx`), `src/types.ts` (signature), `src/editor/controller.ts`
  (`getState()` no longer focuses the text box: it read Quill's format with
  `getFormat()`, which calls `getSelection(true)`).

Shell-side (office/app, not in the packages):

- The app speaks its own command ids (`office/app/src/commands/maps.ts`,
  `COMMANDS.md`); `office/app/src/integration/{docs,sheets,slides}.tsx` map
  each id to the package command or to a reason ("Folgt") that the ribbon
  shows as a disabled button with tooltip.
- The shared Y.Doc also holds `map "officeMeta"` (`app`, `title`),
  `map "officeVersions"` (names of versions) and, for Sheets and Slides,
  `map "officeComments"` (comment threads with a cell or slide anchor; Docs
  uses its own `map "comments"`). See `office/INTEGRATION_REQUESTS.md`.
- Share link fragments may carry `&a=<docs|sheets|slides>` after the keys.

### Sync (`@office/sync`)

```ts
export interface DocKeys { docKey: CryptoKey | string; signKey?: string; verifyKey: string; }
export function createDocument(serverUrl: string, opts?: {
  accessToken?: string | (() => string | Promise<string>);   // Supabase token, when the server has accounts
  meta?: Partial<DocMeta>;                                     // first encrypted metadata record
}): Promise<{ docId: string; keys: DocKeys }>;
export function openDocument(opts: {
  serverUrl: string; docId: string; keys: DocKeys; user: OfficeUser;
  offline?: boolean;          // IndexedDB persistence, default true
  integrity?: 'halt' | 'warn';// on a history violation (default halt)
}): Promise<{
  doc: Y.Doc; awareness: Awareness;
  status: () => 'connecting' | 'online' | 'offline' | 'synced';
  onStatus: (cb: (s: string) => void) => () => void;
  versions: { list(): Promise<VersionInfo[]>; create(label?: string): Promise<void>;
              restore(id: string): Promise<void>; load(id: string): Promise<Y.Doc> };
  destroy(): void;
  // additions (protocol 2)
  // versions.rename(id, label): new name, stored in the encrypted metadata record
  meta: { get(): DocMeta | null; set(patch: Partial<DocMeta>): Promise<DocMeta>; onChange(cb): () => void };
  putBlob(bytes: Uint8Array | ArrayBuffer | Blob, mime: string): Promise<string /* ref */>;
  getBlob(ref: string): Promise<Uint8Array>;
  blobUrl(ref: string): Promise<string /* blob: URL, cached */>;
  blobs: BlobClient;          // put/get/url/has/gc(doc)/dispose
  integrity(): { ok; halted; epoch; seq; head; fingerprint; events };
  onIntegrity(cb): () => void;
  rotate(opts?: { index?: AccountIndex; members?: { sub: string; role: 'edit' | 'view' }[] }):
    Promise<{ keys: DocKeys; epoch: number; delivered: string[]; failed: string[] }>;
}>;
export interface DocMeta { title: string; type: string; createdAt: number; updatedAt: number; ownerName: string; [k: string]: unknown }
export class AccountIndex {   // same document list on every device of an account
  constructor(o: { serverUrl: string; accessToken: TokenSource; secret: Uint8Array | string });
  sync(): Promise<IndexEntry[]>; list(): IndexEntry[]; get(docId): Promise<IndexEntry | null>;
  put(e: IndexEntry): Promise<void>; remove(docId): Promise<boolean>; publishBoxKey(): Promise<string>;
}
// also: getDocMeta, setDocMeta, deleteDocument, rotateDocument, collectBlobRefs, stateDigest
```

Share links: `#k=` link key in the URL fragment, or a password link (server
keeps the doc key wrapped with Argon2id(password)). View links have no sign
key; the server drops unsigned updates.

Protocol 2 (2026-12-23): every log entry is signed together with the chain
hash of the history its writer had; clients recompute the hash chain and stop
on a dropped, reordered, replayed, forked or rewritten history; snapshots sign
a canonical content digest that members check. Large messages travel as
fragments (no 8 MiB limit). Versions are part of the chain. Details, threat
model and the coverage of the CCS 2026 attacks on Proton Docs:
`office/packages/sync/README.md`.

Rules for the editors and the app:
- **Images and attachments go into the blob store**, never as data URLs into
  the Y.Doc: `ref = await opened.putBlob(file, file.type)`, store `ref` (for
  example as `<img src>`), show with `await opened.blobUrl(ref)`, export with
  `getBlob(ref)`. Call `opened.blobs.gc(opened.doc)` now and then (an editor).
- **Titles and other document info** go into `opened.meta`, not into a
  plaintext field anywhere; the document list comes from `AccountIndex`
  (encrypted, synced across devices; secret derived from the chuk_chat user key).
- **Revoking access** = `opened.rotate({ index, members })`, then open the
  document again with the returned keys; open documents of others get the
  error `rotated` and need the new keys (index or a new link).
- Awareness states carry an extra field `__chain` (signed chain checkpoint);
  editors ignore it.
- Show `opened.integrity()`: a halted document ("Verlauf wurde veraendert")
  and, on request, the `fingerprint` to compare on two devices.

## Rules for every agent

- Work only in your own folder(s). Other agents work in the same repository
  at the same time.
- No git commands that change state (no add, commit, stash, checkout,
  reset). The coordinator commits.
- Never read any `.env` file.
- Headless only. Never open a window on the owner's screen. Browser tests:
  Playwright with `channel: 'chrome'` (system Chrome), headless. Do not
  download Playwright browsers. Any X11 program: private Xvfb display and
  `env -u WAYLAND_DISPLAY GDK_BACKEND=x11`.
- No identity in outgoing requests: no custom User-Agent, no names, no mail.
- Tests are required: Vitest for logic, Playwright for UI and collaboration
  (two browser contexts = two users).
- Screenshots for every visible feature to
  `_scratch/office/<your-package>/`, look at them, fix what looks wrong.
- Licenses: MIT, Apache-2.0, BSD, ISC, MPL are fine. GPL/AGPL code only as a
  separate WASM/CLI tool, never copied into our source. Write each new
  dependency and its license in your README.
- UI text in German. Look follows `office/mockup/DESIGN.md`: shadcn, no
  glow, no gradients, no emoji, lucide icons centered.
- Write a README in your folder: what it does, commands, command names,
  limits.

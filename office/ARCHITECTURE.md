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

### Sync (`@office/sync`)

```ts
export interface DocKeys { docKey: CryptoKey | string; signKey?: string; verifyKey: string; }
export function createDocument(serverUrl: string): Promise<{ docId: string; keys: DocKeys }>;
export function openDocument(opts: {
  serverUrl: string; docId: string; keys: DocKeys; user: OfficeUser;
  offline?: boolean;          // IndexedDB persistence, default true
}): Promise<{
  doc: Y.Doc; awareness: Awareness;
  status: () => 'connecting' | 'online' | 'offline' | 'synced';
  onStatus: (cb: (s: string) => void) => () => void;
  versions: { list(): Promise<VersionInfo[]>; create(label?: string): Promise<void>;
              restore(id: string): Promise<void>; load(id: string): Promise<Y.Doc> };
  destroy(): void;
}>;
```

Share links: `#k=` link key in the URL fragment, or a password link (server
keeps the doc key wrapped with Argon2id(password)). View links have no sign
key; the server drops unsigned updates.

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

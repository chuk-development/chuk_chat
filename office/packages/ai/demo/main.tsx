import { StrictMode, useEffect, useMemo, useState, useSyncExternalStore } from 'react'
import { createRoot } from 'react-dom/client'

import { createFakeDocToolset, createScriptedProvider, type FakeBlock, type FakeDocToolset, type ScriptedTurn } from '../src/core'
import { AiPane, type ModelOption } from '../src/ui'
import './index.css'

// Demo of the AI pane with a fake document toolset and the scripted model.
// Query: ?scenario=normal|error|toolerror|render &mode=edit|suggest &delay=<ms>

const params = new URLSearchParams(location.search)
const scenario = params.get('scenario') ?? 'normal'
const mode = params.get('mode') === 'suggest' ? 'suggest' : 'edit'
const delay = Number(params.get('delay') ?? 25)

const BLOCKS: Omit<FakeBlock, 'suggestion' | 'pendingInsert'>[] = [
  { id: 'b1', kind: 'h1', text: 'Angebot: Website-Relaunch' },
  { id: 'b2', kind: 'p', text: 'Für Muster GmbH · Stand 22.12.2026 · Version 3' },
  { id: 'b3', kind: 'h2', text: '1. Ausgangslage' },
  {
    id: 'b4',
    kind: 'p',
    text: 'Die aktuelle Website der Muster GmbH ist sieben Jahre alt, lädt langsam und ist auf dem Smartphone kaum bedienbar. Anfragen kommen fast nur noch per Telefon.',
  },
  { id: 'b5', kind: 'h2', text: '2. Leistungen' },
  { id: 'b6', kind: 'li', text: 'Konzept, Seitenstruktur und Texte für alle Hauptseiten' },
  { id: 'b7', kind: 'li', text: 'Neues Design für Desktop und Smartphone' },
  { id: 'b8', kind: 'li', text: 'Umsetzung mit Redaktionssystem und Kontaktformular' },
  { id: 'b10', kind: 'h2', text: '3. Preise' },
  {
    id: 'b12',
    kind: 'p',
    text: 'Alle Preise verstehen sich netto zuzüglich Umsatzsteuer. Die Abrechnung erfolgt monatlich nach tatsächlichem Aufwand auf Basis der vereinbarten Stundensätze.',
  },
  { id: 'b14', kind: 'p', text: 'Reisekosten werden nach Aufwand abgerechnet.' },
  { id: 'b15', kind: 'p', text: 'Dieses Angebot ist bis auf Weiteres gültig.' },
]

const ANSWER =
  'Ich habe den Abschnitt „Preise“ gestrafft und eine klare Zahlungsbedingung ergänzt: 50 % bei Auftrag, 50 % nach Abnahme. Die Änderungen sind im Dokument markiert.'

const SCRIPTS: Record<string, ScriptedTurn[]> = {
  normal: [
    {
      toolCalls: [
        {
          name: 'doc_replace_block',
          args: { id: 'b12', markdown: 'Alle Preise verstehen sich netto zuzüglich Umsatzsteuer. Wir rechnen pauschal ab: 50 % bei Auftrag, 50 % nach Abnahme.' },
        },
      ],
    },
    {
      toolCalls: [
        { name: 'doc_insert_after', args: { id: 'b14', markdown: 'Zahlungsziel: 14 Tage nach Rechnungsdatum.' } },
        { name: 'doc_replace_block', args: { id: 'b15', markdown: 'Dieses Angebot gilt 30 Tage ab Datum.' } },
      ],
    },
    { text: ANSWER },
  ],
  toolerror: [
    { toolCalls: [{ name: 'doc_replace_block', args: { id: 'b99', markdown: 'Preise pauschal.' } }] },
    { toolCalls: [{ name: 'doc_replace_block', args: { id: 'b12', markdown: 'Alle Preise netto. Pauschal: 50 % bei Auftrag, 50 % nach Abnahme.' } }] },
    { toolCalls: [{ name: 'doc_check', args: {} }] },
    { text: 'Block b99 gab es nicht; ich habe stattdessen **b12** geändert. Die Prüfung fand keine Probleme.' },
  ],
  error: [{ text: 'Ich sehe mir den Preisteil an', error: 'Der Modell-Dienst ist gerade nicht erreichbar (503).' }],
  render: [
    { toolCalls: [{ name: 'doc_replace_block', args: { id: 'b1', markdown: '# Angebot: Relaunch der Website' } }] },
    { toolCalls: [{ name: 'doc_render', args: { page: 1 } }] },
    { text: 'Der Titel ist kürzer und passt jetzt auf eine Zeile. Auf der gerenderten Seite sitzt alles richtig.' },
  ],
}

/** Slow tools a little, so the running rows are visible. */
function slowTools(ts: FakeDocToolset, ms: number): FakeDocToolset {
  const exec = ts.execute
  ts.execute = async (n, a, c) => {
    await new Promise((r) => setTimeout(r, ms))
    return exec(n, a, c)
  }
  return ts
}

function DocView({ toolset }: { toolset: FakeDocToolset }) {
  const blocks = useSyncExternalStore(
    (cb) => toolset.onChange(cb),
    () => JSON.stringify(toolset.blocks()),
  )
  const list = JSON.parse(blocks) as FakeBlock[]
  return (
    <div className="min-w-0 flex-1 overflow-auto bg-canvas">
      <article className="mx-auto my-6 w-[680px] border border-page-border bg-page px-16 py-14 text-page-foreground" data-testid="doc">
        {list.map((b) => {
          const cls =
            b.kind === 'h1'
              ? 'mb-1 text-[26px] font-semibold tracking-tight'
              : b.kind === 'h2'
                ? 'mt-6 mb-2 text-lg font-semibold'
                : b.kind === 'li'
                  ? 'ml-5 list-item list-disc text-[14px] leading-6'
                  : 'mb-2 text-[14px] leading-6'
          const ins = 'text-[#16a34a] underline decoration-[#16a34a]'
          return (
            <div key={b.id} className={cls} data-block={b.id}>
              {b.suggestion !== undefined ? (
                <>
                  <span className="text-[#dc2626] line-through">{b.text}</span> <span className={ins}>{b.suggestion}</span>
                </>
              ) : (
                <span className={b.pendingInsert ? ins : undefined}>{b.text}</span>
              )}
            </div>
          )
        })}
      </article>
    </div>
  )
}

function App() {
  const toolset = useMemo(() => slowTools(createFakeDocToolset(BLOCKS, { mode }), delay * 12), [])
  const models: ModelOption[] = useMemo(() => {
    const turns = SCRIPTS[scenario] ?? SCRIPTS.normal
    return [
      { id: 'glm', label: 'GLM 5.3 Flash', provider: createScriptedProvider(turns, { delayMs: delay, chunkSize: 4, onEnd: 'repeat-last' }) },
      { id: 'ds', label: 'DeepSeek V4.1 Flash', provider: createScriptedProvider(turns, { delayMs: delay, chunkSize: 4, onEnd: 'repeat-last' }) },
    ]
  }, [])
  const [open, setOpen] = useState(true)
  useEffect(() => {
    // For Playwright: read the document state.
    ;(window as any).__demo = { blocks: () => toolset.blocks(), readView: () => toolset.readView() }
  }, [toolset])
  return (
    <div className="flex h-full flex-col">
      <header className="flex h-11 shrink-0 items-center gap-3 border-b px-4 text-[13px]">
        <span className="font-semibold">@office/ai Demo</span>
        <span className="text-muted-foreground">
          Szenario: {scenario} · Modus: {mode === 'suggest' ? 'Vorschlagen' : 'Bearbeiten'}
        </span>
        {!open && (
          <button className="ml-auto rounded-md border px-2 py-1" onClick={() => setOpen(true)}>
            KI öffnen
          </button>
        )}
      </header>
      <div className="flex min-h-0 flex-1">
        <DocView toolset={toolset} />
        {open && <AiPane toolset={toolset} models={models} hooks={toolset.hooks} onClose={() => setOpen(false)} />}
      </div>
    </div>
  )
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)

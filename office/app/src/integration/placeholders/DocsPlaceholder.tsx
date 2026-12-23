import { FileUp, Sparkles } from 'lucide-react'
import type { CSSProperties } from 'react'

import { DocBlocks as DocPageBlocks, DocPage } from '@/components/preview/Previews'
import { PersonAvatar } from '@/components/shell/common'
import { findTemplate } from '@/lib/templates'

import type { PlaceholderViewProps } from './types'

const PAGE_W = 794
const MARGIN = 96
const PX_PER_CM = PAGE_W / 21
/** Comment column right of the page; page and ruler shift left to make room, like Word's markup view. */
const COMMENT_GAP = 12
const COMMENT_W = 136
const SHEET_W = PAGE_W + COMMENT_GAP + COMMENT_W

function Ruler({ width, zoom }: { width: number; zoom: number }) {
  const ticks = []
  // Ticks every cm, measured from the left text margin (like Word).
  const startCm = -Math.floor(MARGIN / PX_PER_CM)
  const endCm = Math.floor((PAGE_W - MARGIN) / PX_PER_CM)
  for (let cm = startCm; cm <= endCm; cm++) {
    const x = MARGIN + cm * PX_PER_CM
    if (x < 2 || x > PAGE_W - 2) continue
    const showNumber = cm !== 0 && cm % 2 === 0
    ticks.push(
      showNumber ? (
        <span
          key={cm}
          className="absolute top-1/2 -translate-x-1/2 -translate-y-1/2 font-sans text-[10px] leading-none text-muted-foreground tabular-nums"
          style={{ left: x }}
        >
          {Math.abs(cm)}
        </span>
      ) : (
        <span key={cm} className="absolute top-1/2 h-1.5 w-px -translate-y-1/2 bg-muted-foreground/50" style={{ left: x }} />
      ),
    )
    // Half-cm tick.
    const hx = x + PX_PER_CM / 2
    if (hx < PAGE_W - 2)
      ticks.push(<span key={`h${cm}`} className="absolute top-1/2 h-1 w-px -translate-y-1/2 bg-muted-foreground/30" style={{ left: hx }} />)
  }
  return (
    <div className="flex h-6 shrink-0 justify-center overflow-hidden border-b bg-canvas max-md:hidden">
      <div className="h-full shrink-0 px-4" style={{ width: width + 32, zoom } as CSSProperties}>
        <div className="relative h-full overflow-hidden border-x bg-background dark:bg-muted" style={{ width: PAGE_W }} aria-label="Lineal">
          <div className="absolute inset-y-0 left-0 bg-muted dark:bg-background" style={{ width: MARGIN }} />
          <div className="absolute inset-y-0 right-0 bg-muted dark:bg-background" style={{ width: MARGIN }} />
          {ticks}
        </div>
      </div>
    </div>
  )
}

const ROWS: [string, string, string][] = [
  ['Konzept und UX', '6 Tage', '5.400 €'],
  ['Design', '8 Tage', '7.200 €'],
  ['Entwicklung', '14 Tage', '12.600 €'],
  ['Launch und Schulung', '2 Tage', '1.800 €'],
]

function OfferContent() {
  return (
    <>
            <h1 className="text-[28px] leading-9 font-semibold tracking-tight">Angebot: Website-Relaunch</h1>
            <p className="mt-1.5 text-[13px] leading-5 text-page-muted">Für Muster GmbH · Stand 22.12.2026 · Version 3</p>

            <h2 className="mt-8 text-[19px] leading-7 font-semibold">1. Ausgangslage</h2>
            <p className="mt-2">
              Die aktuelle Website der Muster GmbH ist sieben Jahre alt, lädt langsam und ist auf dem Smartphone kaum bedienbar. Anfragen
              kommen fast nur noch per Telefon. Ziel ist ein schneller, klarer Auftritt, der Anfragen direkt online möglich macht.
            </p>

            <h2 className="mt-6 text-[19px] leading-7 font-semibold">2. Leistungen</h2>
            <ul className="mt-2 list-disc space-y-0.5 pl-6 marker:text-page-muted">
              <li>Konzept, Seitenstruktur und Texte für alle Hauptseiten</li>
              <li>Neues Design für Desktop und Smartphone</li>
              <li>Umsetzung mit Redaktionssystem und Kontaktformular</li>
              <li>Launch, Weiterleitungen und eine Schulung für Ihr Team</li>
            </ul>

            <h2 className="mt-6 text-[19px] leading-7 font-semibold">3. Preise</h2>
            <div className="relative mt-2">
              <span
                className="absolute top-1 -left-8 flex size-5 items-center justify-center rounded-full border border-page-border bg-page-subtle text-page-foreground"
                title="Vorschlag der KI"
              >
                <Sparkles className="size-3" strokeWidth={1.75} />
              </span>
              <p>
                Alle Preise verstehen sich netto zuzüglich Umsatzsteuer.{' '}
                <del className="rounded-[2px] bg-[#dc2626]/10 text-[#dc2626] decoration-[#dc2626]">
                  Die Abrechnung erfolgt monatlich nach tatsächlichem Aufwand auf Basis der vereinbarten Stundensätze.
                </del>{' '}
                <ins className="rounded-[2px] bg-[#16a34a]/10 text-[#15803d] underline decoration-[#16a34a] underline-offset-[3px]">
                  Wir rechnen pauschal ab: 50 % bei Auftrag, 50 % nach Abnahme.
                </ins>
              </p>
            </div>

            <table className="mt-4 w-full border-collapse text-[14px] leading-5">
              <thead>
                <tr className="bg-page-subtle">
                  <th className="border border-page-border px-3 py-2 text-left font-medium">Leistung</th>
                  <th className="w-32 border border-page-border px-3 py-2 text-right font-medium">Aufwand</th>
                  <th className="w-32 border border-page-border px-3 py-2 text-right font-medium">Preis</th>
                </tr>
              </thead>
              <tbody>
                {ROWS.map(([a, b, c]) => (
                  <tr key={a}>
                    <td className="border border-page-border px-3 py-2">{a}</td>
                    <td className="border border-page-border px-3 py-2 text-right tabular-nums">{b}</td>
                    <td className="border border-page-border px-3 py-2 text-right tabular-nums">{c}</td>
                  </tr>
                ))}
                <tr className="font-semibold">
                  <td className="border border-page-border px-3 py-2">Summe</td>
                  <td className="border border-page-border px-3 py-2 text-right tabular-nums">30 Tage</td>
                  <td className="border border-page-border px-3 py-2 text-right tabular-nums">27.000 €</td>
                </tr>
              </tbody>
            </table>

            <h2 className="mt-8 text-[19px] leading-7 font-semibold">4. Zeitplan</h2>
            <p className="mt-2">Start im Januar 2027, Launch Ende März 2027. Die genauen Termine stimmen wir im ersten Workshop ab.</p>
          </>
  )
}

function CommentMarker() {
  return (
    <>
      {/* Comment marker in the right margin, at the height of the AI suggestion. */}
          <div className="absolute flex items-start" style={{ left: PAGE_W + COMMENT_GAP, top: 524 }}>
            <div
              style={{ width: COMMENT_W }}
              className="flex items-center gap-1.5 rounded-md border bg-background py-1.5 pr-2 pl-1.5 shadow-sm"
            >
              <PersonAvatar name="Anna Berg" color="#0f766e" size={18} />
              <span className="truncate text-xs text-foreground">Rabatt prüfen?</span>
            </div>
          </div>
    </>
  )
}

export function DocsPlaceholder({ template, state, readOnly, importInfo }: PlaceholderViewProps) {
  const zoom = Number(state.zoom ?? 100) / 100
  const showRuler = state.ruler !== false && state.viewMode !== 'read'
  const isOffer = template === 'docs-offer'
  const t = findTemplate(template)
  const narrow = typeof window !== 'undefined' && window.innerWidth < 768
  const width = isOffer && !narrow ? SHEET_W : PAGE_W
  const pageStyle: CSSProperties = { zoom } as CSSProperties
  return (
    <div className="flex min-w-0 flex-1 flex-col bg-canvas" data-editor-placeholder="docs">
      {showRuler && <Ruler width={width} zoom={zoom} />}
      <div className="min-h-0 flex-1 overflow-auto" data-scroll-area="">
        <div className="relative mx-auto my-6 w-fit px-4" style={pageStyle}>
          <div className="relative" style={{ width }}>
            <DocPage className="shadow-sm" style={{ fontFamily: state.fontFamily && state.fontFamily !== 'Geist' ? String(state.fontFamily) : undefined }}>
              {isOffer ? (
                <OfferContent />
              ) : t?.doc ? (
                <DocPageBlocks blocks={t.doc} />
              ) : importInfo ? (
                <ImportNote name={importInfo} />
              ) : (
                <p className="text-page-muted">{readOnly ? 'Dieses Dokument ist leer.' : 'Beginnen Sie mit der Eingabe …'}</p>
              )}
            </DocPage>
            {isOffer && (
              <div className="max-md:hidden">
                <CommentMarker />
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  )
}

function ImportNote({ name }: { name: string }) {
  return (
    <div className="flex items-start gap-3 rounded-md border border-page-border bg-page-subtle p-4 text-[13px] leading-5">
      <FileUp className="mt-0.5 size-4 shrink-0" strokeWidth={1.75} />
      <div>
        <div className="font-medium">{name} wurde übernommen</div>
        <div className="text-page-muted">Der Inhalt erscheint hier, sobald der Dokument-Editor angebunden ist.</div>
      </div>
    </div>
  )
}

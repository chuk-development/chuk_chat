/*
 * "Vergleichen" in the version history: two versions of the same document.
 *   Docs    inline word diff (added text underlined, removed text struck through)
 *   Sheets  the newer sheet as a grid; changed cells framed, old value in the tooltip
 *   Slides  each changed slide before and after; changed elements outlined
 * Loaded on first use (own chunk with the diff code and the slide renderer).
 */
import { Loader2 } from 'lucide-react'
import { useEffect, useMemo, useState } from 'react'
import type * as Y from 'yjs'

import { countChanges, diffDecks, diffSheets, diffText, extractDeck, extractDocsText, extractSheetCells, paragraphs, parseRef, colLetters, type Seg } from '@/integration/diff'
import { SlideThumb } from '@/integration/slideThumb'
import type { AppId } from '@/integration/types'
import { useT } from '@/lib/i18n'
import { cn } from '@/lib/utils'

export interface CompareSide {
  label: string
  doc: Y.Doc
}

/* Docs */

function DocsCompare({ older, newer }: { older: Y.Doc; newer: Y.Doc }) {
  const t = useT()
  const [segs, setSegs] = useState<Seg[] | null>(null)
  useEffect(() => {
    let alive = true
    void Promise.all([extractDocsText(older), extractDocsText(newer)]).then(([a, b]) => alive && setSegs(diffText(a, b)))
    return () => {
      alive = false
    }
  }, [older, newer])
  if (!segs) return <Busy />
  const stats = countChanges(segs)
  const paras = paragraphs(segs)
  return (
    <div className="flex flex-col items-center gap-4 py-6" data-compare-docs="">
      <Stats parts={[t(stats.ins === 1 ? 'compare.wordAdded' : 'compare.wordsAdded', { n: stats.ins }), t(stats.del === 1 ? 'compare.wordRemoved' : 'compare.wordsRemoved', { n: stats.del })]} />
      <article className="w-[min(794px,calc(100%-32px))] rounded-[2px] border border-page-border bg-page px-[72px] py-16 text-[15px] leading-7 text-page-foreground shadow-sm max-md:px-6">
        {paras.length === 0 && <p className="text-page-muted">{t('compare.emptyDoc')}</p>}
        {paras.map((p, i) => (
          <p key={i} className="min-h-7 whitespace-pre-wrap [tab-size:6]">
            {p.map((s, j) =>
              s.op === 'eq' ? (
                <span key={j}>{s.text}</span>
              ) : s.op === 'ins' ? (
                <ins key={j} className="diff-ins" data-diff="ins">
                  {s.text}
                </ins>
              ) : (
                <del key={j} className="diff-del" data-diff="del">
                  {s.text}
                </del>
              ),
            )}
          </p>
        ))}
      </article>
    </div>
  )
}

/* Sheets */

function SheetsCompare({ older, newer }: { older: Y.Doc; newer: Y.Doc }) {
  const t = useT()
  const [res, setRes] = useState<ReturnType<typeof diffSheets> | null>(null)
  const [sheet, setSheet] = useState(0)
  useEffect(() => {
    let alive = true
    void Promise.all([extractSheetCells(older), extractSheetCells(newer)]).then(([a, b]) => {
      if (!alive) return
      const d = diffSheets(a, b)
      setRes(d)
      setSheet(Math.max(0, d.findIndex((s) => s.status !== 'same')))
    })
    return () => {
      alive = false
    }
  }, [older, newer])
  if (!res) return <Busy />
  const s = res[sheet]
  const total = res.reduce((n, x) => n + x.changes.length, 0)
  const byRef = new Map(s?.changes.map((c) => [c.ref, c]))
  const refs = [...Object.keys(s?.cells ?? {}), ...Object.keys(s?.before ?? {})].map(parseRef)
  const rows = Math.min(200, Math.max(12, ...refs.map((r) => r[0] + 2)))
  const cols = Math.min(26, Math.max(6, ...refs.map((r) => r[1] + 2)))
  return (
    <div className="flex min-h-0 flex-col gap-3 p-4" data-compare-sheets="">
      <div className="flex flex-wrap items-center gap-2">
        <Stats parts={[t(total === 1 ? 'compare.cellChanged1' : 'compare.cellsChanged', { n: total })]} />
        {res.length > 1 &&
          res.map((x, i) => (
            <button key={x.name} type="button" onClick={() => setSheet(i)} aria-pressed={i === sheet} className={cn('h-7 rounded-md border px-2.5 text-xs', i === sheet ? 'bg-accent font-medium' : 'text-muted-foreground hover:text-foreground')}>
              {x.name}
              {x.changes.length > 0 && <span className="ml-1.5 tabular-nums">{x.changes.length}</span>}
            </button>
          ))}
      </div>
      {s && (
        <div className="overflow-auto rounded-md border bg-page text-page-foreground">
          <table className="border-collapse text-[12px] tabular-nums">
            <thead>
              <tr>
                <th className="sticky top-0 left-0 z-10 h-6 w-10 border border-page-border bg-page-subtle" />
                {Array.from({ length: cols }, (_, c) => (
                  <th key={c} className="sticky top-0 h-6 min-w-24 border border-page-border bg-page-subtle font-normal text-page-muted">
                    {colLetters(c)}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {Array.from({ length: rows }, (_, r) => (
                <tr key={r}>
                  <th className="sticky left-0 h-6 border border-page-border bg-page-subtle px-1.5 font-normal text-page-muted">{r + 1}</th>
                  {Array.from({ length: cols }, (_, c) => {
                    const ref = `${colLetters(c)}${r + 1}`
                    const ch = byRef.get(ref)
                    const v = s.cells[ref] ?? ''
                    return (
                      <td
                        key={c}
                        title={ch ? (ch.kind === 'added' ? t('compare.cellAdded', { v: ch.after ?? '' }) : ch.kind === 'removed' ? t('compare.cellRemoved', { v: ch.before ?? '' }) : t('compare.cellChanged', { a: ch.before ?? '', b: ch.after ?? '' })) : undefined}
                        data-cell-change={ch?.kind}
                        data-ref={ch ? ref : undefined}
                        className={cn('h-6 max-w-48 truncate border border-page-border px-1.5', ch?.kind === 'added' && 'diff-cell-ins', ch?.kind === 'changed' && 'diff-cell-chg', ch?.kind === 'removed' && 'diff-cell-del')}
                      >
                        {ch?.kind === 'removed' ? <del className="diff-del">{ch.before}</del> : v}
                      </td>
                    )
                  })}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {s && s.changes.length > 0 && (
        <ul className="flex flex-col gap-1 text-xs" aria-label={t('compare.changes')}>
          {s.changes.slice(0, 40).map((c) => (
            <li key={c.ref} className="flex gap-2">
              <span className="w-12 font-mono text-muted-foreground">{c.ref}</span>
              {c.before !== undefined && <del className="diff-del">{c.before}</del>}
              {c.after !== undefined && <ins className="diff-ins">{c.after}</ins>}
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}

/* Slides */

function SlidesCompare({ older, newer }: { older: Y.Doc; newer: Y.Doc }) {
  const t = useT()
  const [res, setRes] = useState<{ a: Awaited<ReturnType<typeof extractDeck>>; b: Awaited<ReturnType<typeof extractDeck>> } | null>(null)
  useEffect(() => {
    let alive = true
    void Promise.all([extractDeck(older), extractDeck(newer)]).then(([a, b]) => alive && setRes({ a, b }))
    return () => {
      alive = false
    }
  }, [older, newer])
  const diffs = useMemo(() => (res ? diffDecks(res.a.slides as never, res.b.slides as never) : []), [res])
  if (!res) return <Busy />
  const changed = diffs.filter((d) => d.status !== 'same')
  const W = 340
  return (
    <div className="flex flex-col gap-4 p-4" data-compare-slides="">
      <Stats parts={[t('compare.slidesChanged', { n: changed.length, m: res.b.slides.length })]} />
      {changed.length === 0 && <p className="text-[13px] text-muted-foreground">{t('compare.noChanges')}</p>}
      {changed.map((d) => {
        const before = res.a.slides.find((s) => s.id === d.id)
        const after = res.b.slides.find((s) => s.id === d.id)
        return (
          <section key={d.id} className="flex flex-col gap-2" data-slide-change={d.status}>
            <h3 className="text-xs text-muted-foreground">
              {t('compare.slideN', { n: d.index + 1 })} · {t(d.status === 'added' ? 'compare.slideAdded' : d.status === 'removed' ? 'compare.slideRemoved' : 'compare.slideChanged')}
            </h3>
            <div className="flex flex-wrap gap-4">
              {[
                ['before', before, res.a] as const,
                ['after', after, res.b] as const,
              ].map(([side, slide, deck]) => (
                <figure key={side} className="flex flex-col gap-1">
                  <figcaption className="text-[11px] text-muted-foreground">{side === 'before' ? t('compare.before') : t('compare.after')}</figcaption>
                  {slide ? (
                    <div className="relative overflow-hidden rounded-sm border" style={{ width: W }}>
                      <SlideThumb slide={slide} size={deck.size} theme={deck.theme} width={W} />
                      {d.changes
                        .filter((c) => (side === 'before' ? c.kind === 'removed' || c.kind === 'changed' : c.kind !== 'removed'))
                        .map((c) => {
                          const el = (side === 'before' ? before : after)?.elements.find((e) => e.id === c.id) ?? c.box
                          const k = W / deck.size.w
                          return (
                            <span
                              key={c.id}
                              data-element-change={c.kind}
                              className={cn('pointer-events-none absolute rounded-[2px] border-2', c.kind === 'added' ? 'diff-box-ins' : c.kind === 'removed' ? 'diff-box-del' : 'diff-box-chg')}
                              style={{ left: el.x * k - 2, top: el.y * k - 2, width: el.w * k + 4, height: el.h * k + 4 }}
                            />
                          )
                        })}
                    </div>
                  ) : (
                    <div className="flex items-center justify-center rounded-sm border border-dashed text-xs text-muted-foreground" style={{ width: W, height: (W * deck.size.h) / deck.size.w }}>
                      {side === 'before' ? t('compare.notThereBefore') : t('compare.removedAfter')}
                    </div>
                  )}
                </figure>
              ))}
            </div>
          </section>
        )
      })}
    </div>
  )
}

function Busy() {
  const t = useT()
  return (
    <div className="flex flex-1 items-center justify-center gap-2 p-10 text-[13px] text-muted-foreground" aria-busy="true">
      <Loader2 className="size-4 animate-spin" strokeWidth={1.75} /> {t('compare.loading')}
    </div>
  )
}

function Stats({ parts }: { parts: string[] }) {
  return (
    <div className="flex flex-wrap items-center gap-3 text-xs text-muted-foreground" data-compare-stats="">
      {parts.map((p) => (
        <span key={p}>{p}</span>
      ))}
    </div>
  )
}

export function CompareView({ app, older, newer }: { app: AppId; older: CompareSide; newer: CompareSide }) {
  const t = useT()
  return (
    <div className="flex min-h-0 min-w-0 flex-1 flex-col bg-canvas" data-compare="" aria-label={t('compare.title')}>
      <div className="flex shrink-0 flex-wrap items-center gap-3 border-b bg-background px-4 py-2 text-xs">
        <span className="flex items-center gap-1.5">
          <del className="diff-del">{t('compare.legendRemoved')}</del>
          <ins className="diff-ins">{t('compare.legendAdded')}</ins>
        </span>
        <span className="flex items-center gap-1.5 text-muted-foreground">
          <span className="inline-block size-3 rounded-[2px] border-2 border-dashed" style={{ borderColor: '#ca8a04' }} aria-hidden />
          {t('compare.legendChanged')}
        </span>
      </div>
      <div className="min-h-0 flex-1 overflow-auto">
        {app === 'docs' ? <DocsCompare older={older.doc} newer={newer.doc} /> : app === 'sheets' ? <SheetsCompare older={older.doc} newer={newer.doc} /> : <SlidesCompare older={older.doc} newer={newer.doc} />}
      </div>
    </div>
  )
}

export default CompareView

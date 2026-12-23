import { Fragment, type ReactNode } from 'react'

import { cn } from './lib/utils'

/**
 * Small, safe Markdown for AI answers: paragraphs, headings, lists, code
 * blocks, **bold**, *italic*, `code`, [links](https://…). No HTML is ever
 * injected (the text may come from a prompt-injected document), and only
 * http(s) links become anchors.
 */
type Block =
  | { kind: 'p'; text: string }
  | { kind: 'h'; level: number; text: string }
  | { kind: 'ul' | 'ol'; items: string[] }
  | { kind: 'code'; text: string }

export function parseBlocks(src: string): Block[] {
  const lines = src.replace(/\r\n?/g, '\n').split('\n')
  const out: Block[] = []
  let para: string[] = []
  const flush = () => {
    if (para.length) out.push({ kind: 'p', text: para.join('\n') })
    para = []
  }
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    if (/^\s*```/.test(line)) {
      flush()
      const code: string[] = []
      i++
      while (i < lines.length && !/^\s*```/.test(lines[i])) code.push(lines[i++])
      out.push({ kind: 'code', text: code.join('\n') })
      continue
    }
    const h = /^(#{1,4})\s+(.*)$/.exec(line)
    if (h) {
      flush()
      out.push({ kind: 'h', level: h[1].length, text: h[2] })
      continue
    }
    const li = /^\s*([-*•]|\d+[.)])\s+(.*)$/.exec(line)
    if (li) {
      flush()
      const kind = /\d/.test(li[1]) ? 'ol' : 'ul'
      const last = out.at(-1)
      if (last && last.kind === kind) last.items.push(li[2])
      else out.push({ kind, items: [li[2]] })
      continue
    }
    if (line.trim() === '') {
      flush()
      continue
    }
    para.push(line)
  }
  flush()
  return out
}

const INLINE = /(`[^`]+`)|(\*\*[^*]+\*\*)|(\*[^*\s][^*]*\*|_[^_\s][^_]*_)|(\[[^\]]+\]\([^)\s]+\))/g

export function renderInline(text: string): ReactNode[] {
  const out: ReactNode[] = []
  let last = 0
  let key = 0
  for (const m of text.matchAll(INLINE)) {
    if (m.index > last) out.push(text.slice(last, m.index))
    const t = m[0]
    if (m[1]) out.push(<code key={key++} className="rounded-[4px] bg-muted px-1 py-px font-mono text-[12px]">{t.slice(1, -1)}</code>)
    else if (m[2]) out.push(<strong key={key++} className="font-semibold">{t.slice(2, -2)}</strong>)
    else if (m[3]) out.push(<em key={key++}>{t.slice(1, -1)}</em>)
    else {
      const lm = /^\[([^\]]+)\]\(([^)\s]+)\)$/.exec(t)!
      const href = lm[2]
      out.push(
        /^https?:\/\//i.test(href) ? (
          <a key={key++} href={href} target="_blank" rel="noopener noreferrer nofollow" className="underline underline-offset-2">
            {lm[1]}
          </a>
        ) : (
          <span key={key++}>{lm[1]}</span>
        ),
      )
    }
    last = m.index + t.length
  }
  if (last < text.length) out.push(text.slice(last))
  return out
}

function withBreaks(text: string): ReactNode[] {
  return text.split('\n').map((l, i) => (
    <Fragment key={i}>
      {i > 0 && <br />}
      {renderInline(l)}
    </Fragment>
  ))
}

export function Markdown({ text, className }: { text: string; className?: string }) {
  const blocks = parseBlocks(text)
  return (
    <div className={cn('flex flex-col gap-2 text-[13px] leading-5', className)} data-testid="ai-markdown">
      {blocks.map((b, i) => {
        switch (b.kind) {
          case 'p':
            return <p key={i}>{withBreaks(b.text)}</p>
          case 'h':
            return (
              <p key={i} className="font-semibold">
                {renderInline(b.text)}
              </p>
            )
          case 'ul':
          case 'ol': {
            const L = b.kind === 'ul' ? 'ul' : 'ol'
            return (
              <L key={i} className={cn('flex flex-col gap-0.5 pl-4', b.kind === 'ul' ? 'list-disc' : 'list-decimal')}>
                {b.items.map((it, j) => (
                  <li key={j}>{renderInline(it)}</li>
                ))}
              </L>
            )
          }
          case 'code':
            return (
              <pre key={i} className="overflow-x-auto rounded-md border bg-muted px-2.5 py-2 font-mono text-xs leading-4">
                {b.text}
              </pre>
            )
        }
      })}
    </div>
  )
}

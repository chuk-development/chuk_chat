/*
 * @mentions in comments. Names may contain spaces ("@Anna Berg"): known
 * names win, otherwise one word after the @ counts.
 */

const WORD = /@([\p{L}\p{N}_.-]+)/gu

/** Names mentioned in a text (known full names first, else single words). */
export function parseMentions(text: string, known: string[] = []): string[] {
  const out = new Set<string>()
  const sorted = [...known].filter(Boolean).sort((a, b) => b.length - a.length)
  let m: RegExpExecArray | null
  WORD.lastIndex = 0
  while ((m = WORD.exec(text))) {
    const rest = text.slice(m.index + 1)
    const full = sorted.find((n) => rest.toLowerCase().startsWith(n.toLowerCase()) && !/[\p{L}\p{N}]/u.test(rest.charAt(n.length)))
    out.add(full ?? m[1])
  }
  return [...out]
}

/** True when `text` (or an editor's list of mentioned names) names this person. */
export function mentionsPerson(text: string, name: string, listed: string[] = []): boolean {
  const n = name.trim().toLowerCase()
  if (!n) return false
  const first = n.split(/\s+/)[0]
  if (listed.some((x) => x.trim().toLowerCase() === n)) return true
  return parseMentions(text, [name]).some((x) => {
    const v = x.toLowerCase()
    return v === n || v === first
  })
}

/** Split a text into plain parts and mention parts (for highlighting). */
export function splitMentions(text: string, known: string[] = []): { text: string; mention: boolean }[] {
  const names = parseMentions(text, known)
  if (names.length === 0) return [{ text, mention: false }]
  const esc = names.sort((a, b) => b.length - a.length).map((n) => n.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))
  const re = new RegExp(`@(?:${esc.join('|')})`, 'giu')
  const out: { text: string; mention: boolean }[] = []
  let last = 0
  let m: RegExpExecArray | null
  while ((m = re.exec(text))) {
    if (m.index > last) out.push({ text: text.slice(last, m.index), mention: false })
    out.push({ text: m[0], mention: true })
    last = m.index + m[0].length
  }
  if (last < text.length) out.push({ text: text.slice(last), mention: false })
  return out
}

/** The @query being typed at the caret, or null ("Hallo @An|" -> { query: "An", start: 6 }). */
export function mentionQuery(text: string, caret: number): { query: string; start: number } | null {
  const before = text.slice(0, caret)
  const m = /(^|\s)@([\p{L}\p{N}_.-]*(?: [\p{L}\p{N}_.-]*)?)$/u.exec(before)
  if (!m) return null
  const query = m[2]
  if (query.includes(' ') && query.endsWith(' ')) return null
  return { query, start: before.length - query.length - 1 }
}

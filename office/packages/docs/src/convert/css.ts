/** CSS values from the editor -> docx / Typst values. */

export function cssColorToHex(c: string | null | undefined): string | undefined {
  if (!c) return undefined
  const s = c.trim()
  let m = /^#([0-9a-f]{3})$/i.exec(s)
  if (m) return m[1].split('').map((x) => x + x).join('').toUpperCase()
  m = /^#([0-9a-f]{6})/i.exec(s)
  if (m) return m[1].toUpperCase()
  const r = /^rgba?\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i.exec(s)
  if (r) return [r[1], r[2], r[3]].map((x) => Number(x).toString(16).padStart(2, '0')).join('').toUpperCase()
  const named: Record<string, string> = { red: 'FF0000', yellow: 'FFFF00', green: '008000', blue: '0000FF', black: '000000', white: 'FFFFFF', orange: 'FFA500', gray: '808080' }
  return named[s.toLowerCase()]
}

export function cssSizeToPt(s: string | null | undefined): number | undefined {
  if (!s) return undefined
  const m = /^([\d.]+)\s*(pt|px)?$/.exec(String(s).trim())
  if (!m) return undefined
  const v = Number(m[1])
  return m[2] === 'px' ? v * 0.75 : v
}

export function firstFamily(f: string | null | undefined): string | undefined {
  if (!f) return undefined
  return f.split(',')[0].trim().replace(/^["']|["']$/g, '') || undefined
}

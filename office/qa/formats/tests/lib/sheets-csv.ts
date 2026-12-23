// LibreOffice csv (comma, double quotes) parser, shared by the sheets and compare tests.
export function parseCsvLo(text: string): string[][] {
  const rows: string[][] = []
  let row: string[] = [], f = '', q = false
  for (let i = 0; i < text.length; i++) {
    const ch = text[i]
    if (q) {
      if (ch === '"' && text[i + 1] === '"') (f += '"'), i++
      else if (ch === '"') q = false
      else f += ch
    } else if (ch === '"') q = true
    else if (ch === ',') row.push(f), (f = '')
    else if (ch === '\n') row.push(f), rows.push(row), (row = []), (f = '')
    else if (ch !== '\r') f += ch
  }
  if (f || row.length) row.push(f), rows.push(row)
  return rows
}

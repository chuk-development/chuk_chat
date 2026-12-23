// Page images: render, shrink, compare. Fonts differ between our exports
// (Geist) and LibreOffice (Carlito/Liberation for Calibri/Arial), so pages are
// compared blurred at a small size: the test sees layout (where blocks,
// pictures and tables sit), not glyph shapes.
import { execFileSync } from 'node:child_process'
import { mkdirSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { PNG } from 'pngjs'
import pixelmatch from 'pixelmatch'

const W = 120

function small(src: string, out: string, h: number) {
  mkdirSync(dirname(out), { recursive: true })
  execFileSync('convert', [src, '-background', 'white', '-alpha', 'remove', '-colorspace', 'Gray', '-resize', `${W}x${h}!`, '-blur', '0x1.2', out])
  return PNG.sync.read(readFileSync(out))
}

/** Share of differing pixels (0 = same) of two page images after shrinking both to the first one's aspect. */
export function pageDiff(a: string, b: string, work: string): number {
  const info = execFileSync('identify', ['-format', '%w %h', a]).toString().split(' ').map(Number)
  const h = Math.max(20, Math.round((W * info[1]) / info[0]))
  const pa = small(a, join(work, 'a.png'), h)
  const pb = small(b, join(work, 'b.png'), h)
  const diff = new PNG({ width: W, height: h })
  const n = pixelmatch(pa.data, pb.data, diff.data, W, h, { threshold: 0.25 })
  return n / (W * h)
}

/** Side-by-side image of two page sets (for people looking at a bug). */
export function sideBySide(left: string[], right: string[], out: string) {
  const n = Math.max(left.length, right.length)
  const args: string[] = []
  for (let i = 0; i < Math.min(n, 8); i++) args.push(left[i] ?? 'xc:white', right[i] ?? 'xc:white')
  if (!args.length) return
  mkdirSync(dirname(out), { recursive: true })
  try {
    execFileSync('montage', [...args, '-tile', '2x', '-geometry', '360x360+4+4', '-background', '#dddddd', out])
  } catch {
    /* montage missing or a bad image: no review picture */
  }
}

export function grade(diff: number): 'pass' | 'partial' | 'fail' {
  return diff < 0.06 ? 'pass' : diff < 0.15 ? 'partial' : 'fail'
}

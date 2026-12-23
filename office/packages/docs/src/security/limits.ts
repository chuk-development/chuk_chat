/*
 * Limits for files from outside (import, paste, AI inserts) and the error
 * the user sees when one is hit. Messages are German: they go straight to
 * the UI.
 *
 * This file is kept identical in office/packages/{docs,sheets,slides}/src/security/
 * (test/security-parity checks it). Change all three copies together.
 */

const MiB = 1024 * 1024

export interface ImportLimits {
  /** Bytes of the file itself. */
  maxFileBytes: number
  /** Entries in a zip (docx, xlsx, pptx, odt, ods). */
  zipMaxEntries: number
  /** Sum of the uncompressed sizes of all zip entries. */
  zipMaxTotalBytes: number
  /** Uncompressed size of one zip entry. */
  zipMaxEntryBytes: number
  /** Uncompressed : compressed for one entry, checked when the entry is above zipRatioMinBytes. */
  zipMaxRatio: number
  zipRatioMinBytes: number
  /** Element nesting in an XML part. */
  xmlMaxDepth: number
  /** Text formats (md, html, txt, csv). */
  maxTextBytes: number
  /** Elements in an HTML import or paste. */
  htmlMaxNodes: number
  /** Element nesting in an HTML import or paste; deeper content is kept as text. */
  htmlMaxDepth: number
  /** Width or height of a raster image, in pixels. */
  imageMaxSide: number
  /** Width × height of a raster image. */
  imageMaxPixels: number
  /** Bytes of one SVG image. */
  svgMaxBytes: number
  slidesMax: number
  slideMaxElements: number
  sheetsMax: number
  cellsMax: number
  rowsMax: number
  colsMax: number
  /** Characters of one formula (Excel: 8192). */
  formulaMaxLength: number
  /** Characters of one cell text (Excel: 32767). */
  stringMaxLength: number
  /** Wall time of one import. */
  timeBudgetMs: number
}

export const DEFAULT_LIMITS: ImportLimits = {
  maxFileBytes: 100 * MiB,
  zipMaxEntries: 10_000,
  zipMaxTotalBytes: 200 * MiB,
  zipMaxEntryBytes: 100 * MiB,
  zipMaxRatio: 200,
  zipRatioMinBytes: 1 * MiB,
  xmlMaxDepth: 256,
  maxTextBytes: 20 * MiB,
  htmlMaxNodes: 300_000,
  htmlMaxDepth: 64,
  imageMaxSide: 16_384,
  imageMaxPixels: 64_000_000,
  svgMaxBytes: 5 * MiB,
  slidesMax: 1000,
  slideMaxElements: 2000,
  sheetsMax: 200,
  cellsMax: 1_000_000,
  rowsMax: 500_000,
  colsMax: 16_384,
  formulaMaxLength: 8192,
  stringMaxLength: 32_767,
  timeBudgetMs: 60_000,
}

export function limitsWith(over?: Partial<ImportLimits>): ImportLimits {
  return over ? { ...DEFAULT_LIMITS, ...over } : DEFAULT_LIMITS
}

export type LimitCode =
  | 'file_size'
  | 'text_size'
  | 'zip_invalid'
  | 'zip_entries'
  | 'zip_total'
  | 'zip_entry'
  | 'zip_ratio'
  | 'zip_mismatch'
  | 'xml_dtd'
  | 'xml_depth'
  | 'html_nodes'
  | 'image_size'
  | 'svg_invalid'
  | 'slides'
  | 'sheets'
  | 'cells'
  | 'time'
  | 'format'

/** A file was refused (or cut) because of a limit. `message` is German and meant for the user. */
export class ImportLimitError extends Error {
  readonly code: LimitCode
  constructor(code: LimitCode, message: string) {
    super(message)
    this.name = 'ImportLimitError'
    this.code = code
  }
}

export function formatBytes(n: number): string {
  if (n >= MiB) return `${(n / MiB).toLocaleString('de-DE', { maximumFractionDigits: 1 })} MB`
  if (n >= 1024) return `${Math.round(n / 1024).toLocaleString('de-DE')} KB`
  return `${n} Byte`
}

const num = (n: number) => n.toLocaleString('de-DE')

/** German messages, one per code. */
export const LIMIT_MESSAGES = {
  fileSize: (n: number, max: number) => `Die Datei ist zu groß (${formatBytes(n)}, erlaubt sind ${formatBytes(max)}).`,
  textSize: (n: number, max: number) => `Der Text ist zu lang (${formatBytes(n)}, erlaubt sind ${formatBytes(max)}).`,
  zipInvalid: () => 'Die Datei ist beschädigt oder kein gültiges Office-Dokument.',
  zipEntries: (n: number, max: number) => `Die Datei besteht aus zu vielen Teilen (${num(n)}, erlaubt sind ${num(max)}).`,
  zipTotal: (n: number, max: number) => `Die Datei ist entpackt zu groß (${formatBytes(n)}, erlaubt sind ${formatBytes(max)}).`,
  zipEntry: (name: string, n: number, max: number) => `Ein Teil der Datei ist entpackt zu groß (${name}: ${formatBytes(n)}, erlaubt sind ${formatBytes(max)}).`,
  zipRatio: (name: string, ratio: number) => `Die Datei ist ungewöhnlich stark gepackt (${name}: ${num(Math.round(ratio))} : 1). Sie wird aus Sicherheitsgründen nicht geöffnet.`,
  zipMismatch: (name: string) => `Die Datei ist beschädigt: der Teil ${name} ist größer als angegeben.`,
  xmlDtd: (name: string) => `Die Datei enthält eine DTD oder Entitäten (${name}). Das kommt in Office-Dateien nicht vor; sie wird aus Sicherheitsgründen nicht geöffnet.`,
  xmlDepth: (name: string, max: number) => `Die Datei ist zu tief verschachtelt (${name}: mehr als ${num(max)} Ebenen).`,
  htmlNodes: (n: number, max: number) => `Der Inhalt hat zu viele Elemente (${num(n)}, erlaubt sind ${num(max)}).`,
  imageSize: (w: number, h: number) => `Das Bild ist zu groß (${num(w)} × ${num(h)} Pixel) und wurde nicht übernommen.`,
  svgInvalid: () => 'Die SVG-Grafik ist ungültig oder zu groß und wurde nicht übernommen.',
  slides: (n: number, max: number) => `Die Präsentation hat zu viele Folien (${num(n)}, erlaubt sind ${num(max)}).`,
  sheets: (n: number, max: number) => `Die Arbeitsmappe hat zu viele Blätter (${num(n)}, erlaubt sind ${num(max)}).`,
  cells: (n: number, max: number) => `Die Tabelle hat zu viele Zellen (${num(n)}, erlaubt sind ${num(max)}).`,
  time: (ms: number) => `Der Import hat zu lange gedauert (mehr als ${num(Math.round(ms / 1000))} Sekunden) und wurde abgebrochen.`,
  format: (what: string) => `Die Datei passt nicht zum Format ${what}.`,
}

/** Throws when `bytes` is above the file limit. */
export function checkFileSize(bytes: number, limits: ImportLimits = DEFAULT_LIMITS): void {
  if (bytes > limits.maxFileBytes) throw new ImportLimitError('file_size', LIMIT_MESSAGES.fileSize(bytes, limits.maxFileBytes))
}

/** Throws when a text import is above the text limit. */
export function checkTextSize(bytes: number, limits: ImportLimits = DEFAULT_LIMITS): void {
  if (bytes > limits.maxTextBytes) throw new ImportLimitError('text_size', LIMIT_MESSAGES.textSize(bytes, limits.maxTextBytes))
}

const now = () => (typeof performance !== 'undefined' ? performance.now() : Date.now())

/** A wall-time budget. Long loops call check(); it throws once the time is up. */
export class Deadline {
  readonly ms: number
  private readonly end: number
  private n = 0
  constructor(ms: number = DEFAULT_LIMITS.timeBudgetMs) {
    this.ms = ms
    this.end = now() + ms
  }
  get expired(): boolean {
    return now() > this.end
  }
  /** Cheap: looks at the clock every 1024 calls. */
  check(): void {
    if ((++this.n & 1023) === 0 && this.expired) throw new ImportLimitError('time', LIMIT_MESSAGES.time(this.ms))
  }
  /** Looks at the clock now. */
  checkNow(): void {
    if (this.expired) throw new ImportLimitError('time', LIMIT_MESSAGES.time(this.ms))
  }
}

/**
 * Runs an async import with a wall-time budget. The promise is rejected
 * with an ImportLimitError('time') when the budget runs out; `onTimeout`
 * may stop the work (for example terminate a worker).
 */
export function withTimeBudget<T>(work: Promise<T> | (() => Promise<T>), ms: number = DEFAULT_LIMITS.timeBudgetMs, onTimeout?: () => void): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    let done = false
    const timer = setTimeout(() => {
      if (done) return
      done = true
      try {
        onTimeout?.()
      } finally {
        reject(new ImportLimitError('time', LIMIT_MESSAGES.time(ms)))
      }
    }, ms)
    let p: Promise<T>
    try {
      p = typeof work === 'function' ? work() : work
    } catch (e) {
      clearTimeout(timer)
      reject(e)
      return
    }
    p.then(
      (v) => {
        if (done) return
        done = true
        clearTimeout(timer)
        resolve(v)
      },
      (e) => {
        if (done) return
        done = true
        clearTimeout(timer)
        reject(e)
      },
    )
  })
}

/** Gives the event loop a turn (so a time budget timer can fire between steps). */
export function yieldToLoop(): Promise<void> {
  return new Promise((r) => setTimeout(r, 0))
}

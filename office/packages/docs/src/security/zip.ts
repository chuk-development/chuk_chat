/*
 * Zip bomb and XML checks for docx, xlsx, pptx, odt and ods, before any
 * library (mammoth, ExcelJS, SheetJS, pptxtojson, pandoc) sees the file.
 *
 * 1. The central directory is read by hand: entry count, declared sizes,
 *    compression ratio.
 * 2. Every entry is inflated once as a stream with a hard cap (the declared
 *    size, at most the entry limit) and stopped as soon as it is larger. A
 *    zip that lies about its sizes is stopped after the cap, not after
 *    gigabytes.
 * 3. XML parts are scanned on the fly: no DOCTYPE or ENTITY (no DTD, no
 *    XXE, no billion laughs) and a nesting limit.
 *
 * This file is kept identical in office/packages/{docs,sheets,slides}/src/security/
 * (test/security-parity checks it). Change all three copies together.
 */
import type JSZipType from 'jszip'

import { DEFAULT_LIMITS, ImportLimitError, LIMIT_MESSAGES, type Deadline, type ImportLimits } from './limits'

type JSZipCtor = typeof JSZipType

export interface ZipEntryInfo {
  name: string
  compressedSize: number
  uncompressedSize: number
  method: number
}

const u16 = (b: Uint8Array, i: number) => b[i] | (b[i + 1] << 8)
const u32 = (b: Uint8Array, i: number) => (b[i] | (b[i + 1] << 8) | (b[i + 2] << 16)) + b[i + 3] * 0x1000000
const u64 = (b: Uint8Array, i: number) => u32(b, i) + u32(b, i + 4) * 0x100000000

function invalid(): ImportLimitError {
  return new ImportLimitError('zip_invalid', LIMIT_MESSAGES.zipInvalid())
}

/** True when the bytes start like a zip (local file header or an empty archive). */
export function looksLikeZip(b: Uint8Array): boolean {
  return b.length >= 4 && b[0] === 0x50 && b[1] === 0x4b && (b[2] === 3 || b[2] === 5 || b[2] === 7) && (b[3] === 4 || b[3] === 6 || b[3] === 8)
}

/** Entries from the central directory. Throws ImportLimitError on a broken or oversized directory. */
export function readZipDirectory(b: Uint8Array, limits: ImportLimits = DEFAULT_LIMITS): ZipEntryInfo[] {
  if (b.length > limits.maxFileBytes) throw new ImportLimitError('file_size', LIMIT_MESSAGES.fileSize(b.length, limits.maxFileBytes))
  if (b.length < 22) throw invalid()
  let eocd = -1
  for (let i = b.length - 22; i >= Math.max(0, b.length - 22 - 0xffff); i--) {
    if (b[i] === 0x50 && b[i + 1] === 0x4b && b[i + 2] === 5 && b[i + 3] === 6) {
      eocd = i
      break
    }
  }
  if (eocd < 0) throw invalid()
  let count = u16(b, eocd + 10)
  let cdSize = u32(b, eocd + 12)
  let cdOffset = u32(b, eocd + 16)
  if (count === 0xffff || cdSize === 0xffffffff || cdOffset === 0xffffffff) {
    const loc = eocd - 20
    if (loc < 0 || u32(b, loc) !== 0x07064b50) throw invalid()
    const z64 = u64(b, loc + 8)
    if (z64 + 56 > b.length || u32(b, z64) !== 0x06064b50) throw invalid()
    count = u64(b, z64 + 32)
    cdSize = u64(b, z64 + 40)
    cdOffset = u64(b, z64 + 48)
  }
  if (count > limits.zipMaxEntries) throw new ImportLimitError('zip_entries', LIMIT_MESSAGES.zipEntries(count, limits.zipMaxEntries))
  // Data in front of the archive (self-extracting files) moves every offset.
  if (cdOffset + cdSize > eocd || u32(b, cdOffset) !== 0x02014b50) {
    const shifted = eocd - cdSize
    if (shifted >= 0 && u32(b, shifted) === 0x02014b50) cdOffset = shifted
    else if (count > 0) throw invalid()
  }
  const out: ZipEntryInfo[] = []
  let p = cdOffset
  let total = 0
  while (p + 46 <= b.length && u32(b, p) === 0x02014b50) {
    if (out.length >= limits.zipMaxEntries) throw new ImportLimitError('zip_entries', LIMIT_MESSAGES.zipEntries(out.length + 1, limits.zipMaxEntries))
    const method = u16(b, p + 10)
    let comp = u32(b, p + 20)
    let size = u32(b, p + 24)
    const nameLen = u16(b, p + 28)
    const extraLen = u16(b, p + 30)
    const commentLen = u16(b, p + 32)
    if (p + 46 + nameLen + extraLen > b.length) throw invalid()
    const name = new TextDecoder().decode(b.subarray(p + 46, p + 46 + nameLen))
    if (size === 0xffffffff || comp === 0xffffffff) {
      // Zip64 extra field: the 64-bit values in the order of the fields that are 0xffffffff.
      let e = p + 46 + nameLen
      const end = e + extraLen
      while (e + 4 <= end) {
        const id = u16(b, e)
        const len = u16(b, e + 2)
        if (id === 1) {
          let f = e + 4
          if (size === 0xffffffff && f + 8 <= e + 4 + len) {
            size = u64(b, f)
            f += 8
          }
          if (comp === 0xffffffff && f + 8 <= e + 4 + len) comp = u64(b, f)
          break
        }
        e += 4 + len
      }
    }
    out.push({ name, compressedSize: comp, uncompressedSize: size, method })
    if (!name.endsWith('/')) {
      if (size > limits.zipMaxEntryBytes) throw new ImportLimitError('zip_entry', LIMIT_MESSAGES.zipEntry(name, size, limits.zipMaxEntryBytes))
      total += size
      if (total > limits.zipMaxTotalBytes) throw new ImportLimitError('zip_total', LIMIT_MESSAGES.zipTotal(total, limits.zipMaxTotalBytes))
      if (size > limits.zipRatioMinBytes && size / Math.max(1, comp) > limits.zipMaxRatio) throw new ImportLimitError('zip_ratio', LIMIT_MESSAGES.zipRatio(name, size / Math.max(1, comp)))
    }
    p += 46 + nameLen + extraLen + commentLen
  }
  if (out.length < Math.min(count, limits.zipMaxEntries) && count < 0xffff) throw invalid()
  return out
}

const XML_PART = /\.(xml|rels|vml|xhtml|svg)$/i

/**
 * Streaming XML scanner on bytes: refuses DOCTYPE / ENTITY / ATTLIST /
 * ELEMENT declarations and counts element nesting. Linear, no allocation per byte.
 */
export class XmlGuard {
  private st = 0 // 0 text, 1 '<', 2 in tag, 3 close tag, 4 PI, 5 '<!', 6 comment, 7 CDATA
  private q = 0
  private prev = 0
  private p1 = 0
  private p2 = 0
  private bang = ''
  private first = true
  depth = 0
  maxSeen = 0
  /** Elements named `countName` seen so far. */
  count = 0
  private naming = false
  private tag = ''
  constructor(
    private readonly name: string,
    private readonly maxDepth: number,
    private readonly countName?: string,
  ) {}

  push(b: Uint8Array): void {
    if (this.first && b.length) {
      this.first = false
      // UTF-16 XML would hide the markers from a byte scan; office files are UTF-8.
      if ((b[0] === 0xff && b[1] === 0xfe) || (b[0] === 0xfe && b[1] === 0xff) || (b[0] === 0x3c && b[1] === 0) || (b[0] === 0 && b[1] === 0x3c)) {
        throw new ImportLimitError('xml_dtd', LIMIT_MESSAGES.xmlDtd(this.name))
      }
    }
    for (let i = 0; i < b.length; i++) {
      const c = b[i]
      switch (this.st) {
        case 0:
          if (c === 0x3c) this.st = 1
          break
        case 1:
          if (c === 0x2f) this.st = 3
          else if (c === 0x3f) this.st = 4
          else if (c === 0x21) {
            this.st = 5
            this.bang = ''
          } else if ((c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || c === 0x5f || c === 0x3a || c >= 0x80) {
            this.depth++
            if (this.depth > this.maxSeen) this.maxSeen = this.depth
            if (this.depth > this.maxDepth) throw new ImportLimitError('xml_depth', LIMIT_MESSAGES.xmlDepth(this.name, this.maxDepth))
            this.st = 2
            this.q = 0
            this.prev = c
            if (this.countName) {
              this.naming = true
              this.tag = String.fromCharCode(c)
            }
          } else this.st = 0
          break
        case 2:
          if (this.naming) {
            if (c === 0x20 || c === 0x09 || c === 0x0a || c === 0x0d || c === 0x3e || c === 0x2f) {
              this.naming = false
              if (this.tag === this.countName) this.count++
            } else if (this.tag.length < 40) this.tag += String.fromCharCode(c)
          }
          if (this.q) {
            if (c === this.q) {
              this.q = 0
              this.prev = c
            }
          } else if (c === 0x22 || c === 0x27) this.q = c
          else if (c === 0x3e) {
            if (this.prev === 0x2f) this.depth--
            this.st = 0
          } else if (c !== 0x20 && c !== 0x09 && c !== 0x0a && c !== 0x0d) this.prev = c
          break
        case 3:
          if (c === 0x3e) {
            this.depth = Math.max(0, this.depth - 1)
            this.st = 0
          }
          break
        case 4:
          if (c === 0x3e && this.p1 === 0x3f) this.st = 0
          break
        case 5: {
          this.bang += String.fromCharCode(c)
          const s = this.bang
          if (s === '--') this.st = 6
          else if (s === '[CDATA[') this.st = 7
          else if (!'--'.startsWith(s) && !'[CDATA['.startsWith(s)) throw new ImportLimitError('xml_dtd', LIMIT_MESSAGES.xmlDtd(this.name))
          break
        }
        case 6:
          if (c === 0x3e && this.p1 === 0x2d && this.p2 === 0x2d) this.st = 0
          break
        case 7:
          if (c === 0x3e && this.p1 === 0x5d && this.p2 === 0x5d) this.st = 0
          break
      }
      this.p2 = this.p1
      this.p1 = c
    }
  }
}

/** Scans one XML string (no zip). Throws like the zip check. */
export function checkXmlText(xml: string, name = 'XML', limits: ImportLimits = DEFAULT_LIMITS): void {
  new XmlGuard(name, limits.xmlMaxDepth).push(new TextEncoder().encode(xml))
}

interface StreamLike {
  on(ev: 'data', fn: (chunk: Uint8Array) => void): StreamLike
  on(ev: 'error', fn: (e: Error) => void): StreamLike
  on(ev: 'end', fn: () => void): StreamLike
  resume(): StreamLike
  pause(): StreamLike
}

function inflateEntry(file: JSZipType.JSZipObject, name: string, cap: number, declared: number, guard: XmlGuard | null): Promise<number> {
  // JSZip streams in chunks; each chunk is checked before the next one is made.
  return new Promise<number>((resolve, reject) => {
    let n = 0
    let stopped = false
    const s = (file as unknown as { internalStream(t: 'uint8array'): StreamLike }).internalStream('uint8array')
    const stop = (e: Error) => {
      if (stopped) return
      stopped = true
      try {
        s.pause()
      } catch {
        /* already ended */
      }
      reject(e)
    }
    s.on('data', (chunk: Uint8Array) => {
      if (stopped) return
      n += chunk.length
      if (n > cap) {
        stop(n > declared ? new ImportLimitError('zip_mismatch', LIMIT_MESSAGES.zipMismatch(name)) : new ImportLimitError('zip_entry', LIMIT_MESSAGES.zipEntry(name, n, cap)))
        return
      }
      if (guard) {
        try {
          guard.push(chunk)
        } catch (e) {
          stop(e as Error)
        }
      }
    })
    s.on('error', (e: Error) => stop(e instanceof ImportLimitError ? e : n > declared ? new ImportLimitError('zip_mismatch', LIMIT_MESSAGES.zipMismatch(name)) : invalid()))
    s.on('end', () => {
      if (stopped) return
      stopped = true
      resolve(n)
    })
    s.resume()
  })
}

export interface ZipCheckOptions {
  deadline?: Deadline
  /** Count elements with this qualified name in the entries that match (e.g. cells `c` in xl/worksheets/*.xml). */
  countElements?: { entry: RegExp; name: string }
}

export interface ZipCheckResult {
  entries: ZipEntryInfo[]
  /** Element counts per entry (only with `countElements`). */
  counts: Map<string, number>
  /** The archive, loaded (central directory only; entries inflate on use). */
  zip: JSZipType
  totalBytes: number
}

/**
 * Full check of an office zip. Returns the loaded JSZip so the caller does
 * not have to parse it again. Throws ImportLimitError with a German message.
 */
export async function checkOfficeZip(data: ArrayBuffer | Uint8Array, JSZip: JSZipCtor, limits: ImportLimits = DEFAULT_LIMITS, opts: ZipCheckOptions | Deadline = {}): Promise<ZipCheckResult> {
  const o: ZipCheckOptions = 'checkNow' in opts ? { deadline: opts as Deadline } : (opts as ZipCheckOptions)
  const deadline = o.deadline
  const counts = new Map<string, number>()
  const bytes = data instanceof Uint8Array ? data : new Uint8Array(data)
  if (!looksLikeZip(bytes)) throw invalid()
  const entries = readZipDirectory(bytes, limits)
  let zip: JSZipType
  try {
    zip = await JSZip.loadAsync(bytes)
  } catch {
    throw invalid()
  }
  const declared = new Map(entries.map((e) => [e.name, e.uncompressedSize]))
  let total = 0
  for (const [name, file] of Object.entries(zip.files)) {
    if (file.dir) continue
    deadline?.checkNow()
    const dec = declared.get(name) ?? 0
    const cap = Math.min(dec, limits.zipMaxEntryBytes, limits.zipMaxTotalBytes - total)
    const counting = o.countElements && o.countElements.entry.test(name) ? o.countElements.name : undefined
    const guard = XML_PART.test(name) || name === '[Content_Types].xml' ? new XmlGuard(name, limits.xmlMaxDepth, counting) : null
    const n = await inflateEntry(file, name, Math.max(0, cap), dec, guard)
    if (counting && guard) counts.set(name, guard.count)
    total += n
    if (total > limits.zipMaxTotalBytes) throw new ImportLimitError('zip_total', LIMIT_MESSAGES.zipTotal(total, limits.zipMaxTotalBytes))
  }
  return { entries, counts, zip, totalBytes: total }
}

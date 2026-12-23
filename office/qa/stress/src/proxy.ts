/*
 * A TCP proxy between one client and the server, to cut the network of that
 * client alone:
 *   pass   normal
 *   pause  a partition like a dead link: bytes (and FIN) are held in both
 *          directions and delivered when the link heals, as TCP would after
 *          retransmits. New connections hang until then.
 *   cut    every connection is reset at once; new ones are reset too.
 */
import net from 'node:net'

export type LinkMode = 'pass' | 'pause' | 'cut'

interface Pair {
  a: net.Socket // client side
  b: net.Socket // server side
  held: { to: 'a' | 'b'; data: Buffer | null }[] // null = end
}

export class Proxy {
  private srv: net.Server
  private pairs = new Set<Pair>()
  mode: LinkMode = 'pass'
  /** One-way delay added to every chunk (ms), keeps the order. */
  delayMs = 0
  port = 0
  bytes = 0

  constructor(private target: () => number) {
    this.srv = net.createServer((a) => this.accept(a))
  }

  async listen(): Promise<number> {
    await new Promise<void>((r) => this.srv.listen(0, '127.0.0.1', () => r()))
    this.port = (this.srv.address() as net.AddressInfo).port
    return this.port
  }

  get url() {
    return `http://127.0.0.1:${this.port}`
  }

  private accept(a: net.Socket) {
    if (this.mode === 'cut') {
      a.resetAndDestroy()
      return
    }
    const b = net.connect(this.target(), '127.0.0.1')
    const p: Pair = { a, b, held: [] }
    this.pairs.add(p)
    const fwd = (to: 'a' | 'b', data: Buffer | null) => {
      if (this.mode === 'pause' || p.held.length) {
        p.held.push({ to, data })
        return
      }
      const s = to === 'a' ? p.a : p.b
      const go = () => {
        if (s.destroyed) return
        if (data) {
          this.bytes += data.length
          s.write(data)
        } else s.end()
      }
      if (this.delayMs > 0) setTimeout(go, this.delayMs)
      else go()
    }
    a.on('data', (d) => fwd('b', d))
    b.on('data', (d) => fwd('a', d))
    a.on('end', () => fwd('b', null))
    b.on('end', () => fwd('a', null))
    const kill = () => {
      this.pairs.delete(p)
      a.destroy()
      b.destroy()
    }
    a.on('error', kill)
    b.on('error', kill)
    a.on('close', () => {
      if (!p.held.length) kill()
    })
    b.on('close', () => {
      if (!p.held.length) kill()
    })
  }

  set(mode: LinkMode) {
    this.mode = mode
    if (mode === 'cut') {
      for (const p of this.pairs) {
        p.a.resetAndDestroy()
        p.b.destroy()
      }
      this.pairs.clear()
    } else if (mode === 'pass') {
      for (const p of [...this.pairs]) {
        const held = p.held.splice(0)
        for (const h of held) {
          const s = h.to === 'a' ? p.a : p.b
          if (s.destroyed) continue
          if (h.data) s.write(h.data)
          else s.end()
        }
        if (p.a.destroyed || p.b.destroyed) {
          this.pairs.delete(p)
          p.a.destroy()
          p.b.destroy()
        }
      }
    }
  }

  async close() {
    this.set('cut')
    await new Promise<void>((r) => this.srv.close(() => r()))
  }
}

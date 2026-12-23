/*
 * The protocol 3 parts of the sync adapter against a real office server
 * (started from office/server with tsx, own data folder): offline-first
 * creation, share readiness, runtime config, link records with role and
 * expiry, comment links, keys with member fields.
 */
import { spawn, type ChildProcess } from 'node:child_process'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import net from 'node:net'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'

import { getAccessTokenOrNull, onAccessToken, setAccessToken } from './auth'
import { canComment, canWrite, linkRoleOf, parseShareFragment, recordFragment, toStoredKeys } from './crypto'
import {
  createDocument,
  createShareLink,
  ensureRegistered,
  listShareLinks,
  openDocument,
  registerPendingDocuments,
  revokeShareLink,
  setSyncConfig,
  shareReadiness,
  SHARE_READINESS_TEXT,
} from './sync'

const here = path.dirname(fileURLToPath(import.meta.url))
const serverDir = path.resolve(here, '../../../server')
let proc: ChildProcess
let url = ''

const freePort = () =>
  new Promise<number>((resolve, reject) => {
    const s = net.createServer()
    s.once('error', reject)
    s.listen(0, '127.0.0.1', () => {
      const p = (s.address() as net.AddressInfo).port
      s.close(() => resolve(p))
    })
  })

const waitFor = async (cond: () => boolean, ms = 10000, what = 'condition') => {
  const t0 = Date.now()
  while (!cond()) {
    if (Date.now() - t0 > ms) throw new Error(`timeout: ${what}`)
    await new Promise((r) => setTimeout(r, 20))
  }
}

beforeAll(async () => {
  // jsdom + Node's own WebSocket mix two Event classes; use the `ws` client (browser-like API) of the server package
  ;(globalThis as { WebSocket: unknown }).WebSocket = createRequire(path.join(serverDir, 'package.json'))('ws')
  const port = await freePort()
  const data = path.resolve(here, `../../../../_scratch/office/sync/data/app-protocol3-${process.pid}-${Date.now()}`)
  fs.mkdirSync(data, { recursive: true })
  proc = spawn(path.join(serverDir, 'node_modules/.bin/tsx'), ['src/main.ts'], {
    cwd: serverDir,
    env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', DATA_DIR: data, LOG_LEVEL: 'warn' },
    stdio: 'ignore',
  })
  url = `http://127.0.0.1:${port}`
  const until = Date.now() + 30000
  for (;;) {
    try {
      if ((await fetch(`${url}/health`)).ok) break
    } catch {
      /* not up yet */
    }
    if (Date.now() > until) throw new Error('server did not start')
    await new Promise((r) => setTimeout(r, 150))
  }
}, 60000)
afterAll(() => {
  proc?.kill('SIGTERM')
})

const user = { id: 'anna', name: 'Anna', color: '#e11d48' }

describe('keys with member fields (crypto adapter)', () => {
  it('toStoredKeys keeps member key, role and link; canWrite / canComment follow the role', () => {
    const k = toStoredKeys({ docKey: 'a'.repeat(43), verifyKey: 'b'.repeat(43), memberKey: 'c'.repeat(43), role: 'comment', link: 'linkid12.x' })
    expect(k).toMatchObject({ memberKey: 'c'.repeat(43), role: 'comment', link: 'linkid12.x' })
    expect(canWrite(k)).toBe(false)
    expect(canComment(k)).toBe(true)
    expect(linkRoleOf(k)).toBe('commenter')
    expect(canWrite({ ...k, role: 'edit' })).toBe(true)
    expect(canComment({ docKey: 'a', verifyKey: 'b' })).toBe(false)
  })
})

describe('offline-first creation and readiness', () => {
  it('new documents need no server; they register when one is configured', async () => {
    setSyncConfig({ syncUrl: 'ws://127.0.0.1:9' })
    const t0 = Date.now()
    const { docId, keys } = await createDocument({ app: 'sheets', title: 'Kasse', ownerName: 'Anna' })
    expect(Date.now() - t0).toBeLessThan(3000)
    expect(keys.role).toBe('owner')
    expect(keys.memberKey).toBeTruthy()
    await waitFor(() => shareReadiness(docId) === 'local', 5000, 'local')
    await expect(ensureRegistered(docId)).rejects.toMatchObject({ code: 'offline', message: SHARE_READINESS_TEXT.local })
    // work on it offline
    const o = await openDocument({ docId, keys, user })
    o.doc.getMap('cells:s1').set('A1', { v: 42 })
    expect(o.status()).not.toBe('synced')
    // the host sends the sync URL: open documents move, the registration goes out
    setSyncConfig({ syncUrl: url })
    await waitFor(() => o.status() === 'synced' && o.pending() === 0, 15000, 'synced')
    expect(shareReadiness(docId)).toBe('ready')
    expect(o.role()).toBe('owner')
    expect(o.members().map((m) => m.role)).toEqual(['owner'])
    o.destroy()
    expect(await registerPendingDocuments()).toEqual({})
  }, 40000)
})

describe('share links with records', () => {
  it('a viewer link with expiry, a comment link; list and revoke one', async () => {
    setSyncConfig({ syncUrl: url })
    const { docId, keys } = await createDocument({ app: 'docs', title: 'Plan', ownerName: 'Anna' })
    const o = await openDocument({ docId, keys, user })
    await o.whenSynced()
    const doc = { id: docId, keys, app: 'docs' as const }
    const view = await createShareLink({ doc, role: 'viewer', expiresAt: Date.now() + 3600_000 })
    expect(view.recordId).toBeTruthy()
    const frag = parseShareFragment(view.url.slice(view.url.indexOf('#')))
    expect(frag.kind).toBe('keys')
    if (frag.kind !== 'keys') return
    expect(frag.app).toBe('docs')
    expect(frag.keys.link).toBeTruthy()
    expect(frag.keys.signKey).toBeUndefined()
    expect(frag.keys.memberKey).toBeUndefined()
    const com = await createShareLink({ doc, role: 'commenter', user })
    const cf = parseShareFragment(com.url.slice(com.url.indexOf('#')))
    expect(cf.kind === 'keys' && cf.keys.role).toBe('comment')
    expect(o.members().map((m) => m.role).sort()).toEqual(['comment', 'owner'])
    // the link holder opens it
    const viewer = await openDocument({ docId, keys: frag.keys, user: { id: 'v', name: 'Vera', color: '#000' }, offline: false })
    await viewer.whenSynced()
    expect(viewer.readOnly).toBe(true)
    const list = await listShareLinks(doc)
    expect(list.links.map((l) => l.role).sort()).toEqual(['comment', 'view'])
    // revoke only the comment link
    await revokeShareLink({ doc, link: com })
    await waitFor(() => o.members().length === 1, 5000, 'comment key gone')
    expect((await listShareLinks(doc)).links.find((l) => l.id === com.recordId)?.revoked).toBe(true)
    // like the older links: keys first, the app last, the record fields between
    expect(recordFragment(frag.keys, 'docs')).toMatch(/^#k=[\w-]+&v=[\w-]+&l=[\w-]+\.[\w-]+&a=docs$/)
    expect(view.url).toMatch(/#k=[\w-]+&v=[\w-]+(&[\w.=-]+)*&a=docs$/)
    expect(com.url).toMatch(/#k=[\w-]+&v=[\w-]+&m=[\w-]+&r=comment&l=[\w.-]+&a=docs$/)
    viewer.destroy()
    o.destroy()
  }, 40000)
})

describe('access token for the sync layer', () => {
  it('auth tells listeners about a new token', () => {
    const seen: (string | null)[] = []
    const off = onAccessToken((t) => seen.push(t))
    setAccessToken('t1')
    setAccessToken('t1')
    setAccessToken(null)
    off()
    expect(seen).toEqual(['t1', null])
    expect(getAccessTokenOrNull()).toBeNull()
  })
})

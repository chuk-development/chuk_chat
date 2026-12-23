// History integrity: a hostile server (or a hostile member) tries to drop,
// reorder, replay, replace, fork, roll back or rewrite history. The clients
// must notice every time, and must not raise false alarms in normal use.
import fs from 'node:fs';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import {
  ZERO32,
  aadFor,
  encrypt,
  importDocKey,
  sha256,
  sign,
  snapshotMessageV2,
} from '@office/crypto';
import { MemoryStore, createDocument, stateDigest, type OpenedDocument } from '../../src/index';
import type { LogEntry } from '../../src/protocol';
import { client, freshDataDir, rawClient, sleep, tamper, testServer, waitFor } from '../helpers';
import type { RunningServer } from '@office/server';

let servers: RunningServer[] = [];
let opened: OpenedDocument[] = [];
afterEach(async () => {
  await Promise.all(opened.map((o) => o.close()));
  opened = [];
  await Promise.all(servers.map((s) => s.close().catch(() => {})));
  servers = [];
});
const track = <T extends OpenedDocument>(o: T) => (opened.push(o), o);
const text = (o: OpenedDocument) => o.doc.getText('t').toString();
const kinds = (o: OpenedDocument) => o.integrity().events.map((e) => e.kind);
const violations = (o: OpenedDocument) => o.integrity().events.filter((e) => e.severity === 'violation').map((e) => e.kind);
const edit = async (o: OpenedDocument, s: string) => {
  const t = o.doc.getText('t');
  t.insert(t.length, s);
  await o.whenSynced();
};

async function pair(name: string, bOpts: Record<string, unknown> = {}) {
  const srv = await testServer(name);
  servers.push(srv);
  const { docId, keys } = await createDocument(srv.url);
  const t = tamper();
  const a = track(await client(srv, docId, keys, { sendDelay: 0 }));
  const b = track(await client(srv, docId, keys, { WebSocket: t.WebSocket, sendDelay: 0, ...bOpts }));
  await Promise.all([a.whenSynced(), b.whenSynced()]);
  return { srv, docId, keys, t, a, b };
}

function copyDataDir(srv: RunningServer, name: string): string {
  srv.store.checkpoint();
  const to = freshDataDir(name);
  fs.cpSync(srv.config.dataDir, to, { recursive: true });
  return to;
}

describe('a hostile server is caught', () => {
  it('drop: a missing entry in the live stream stops the client (gap)', async () => {
    const { t, a, b } = await pair('drop');
    let dropped = false;
    t.onServer = (m) => {
      if (m.t === 'updates' && !dropped) {
        dropped = true;
        return null;
      }
    };
    await edit(a, 'one ');
    await edit(a, 'two ');
    await waitFor(() => b.integrity().halted, 5000, 'halt');
    expect(violations(b)).toContain('gap');
    expect(text(b)).toBe('');
    expect(b.status()).toBe('offline');
  });

  it('drop and renumber: the next entry was written on a history the client never saw (chain_break)', async () => {
    const { t, a, b, srv, docId } = await pair('renumber');
    await edit(a, 'base ');
    await waitFor(() => text(b) === 'base ');
    const target = srv.store.getDoc(docId)!.head_seq + 1;
    let shift = 0;
    t.onServer = (m) => {
      if (m.t !== 'updates') return;
      const out: LogEntry[] = [];
      for (const e of m.entries) {
        if (!shift && e.seq === target) {
          shift = 1;
          continue;
        }
        out.push({ ...e, seq: e.seq - shift });
      }
      return out.length ? { t: 'updates', entries: out } : null;
    };
    await edit(a, 'censored ');
    await edit(a, 'after ');
    await waitFor(() => b.integrity().halted, 5000, 'halt');
    expect(violations(b)).toContain('chain_break');
    expect(text(b)).toBe('base ');
  });

  it('reorder: swapped entries (with or without new numbers) are refused', async () => {
    for (const renumber of [false, true]) {
      const { t, a, b, srv, docId } = await pair('reorder' + renumber);
      await edit(a, 'x');
      await waitFor(() => text(b) === 'x');
      const target = srv.store.getDoc(docId)!.head_seq + 1;
      let held: LogEntry | null = null;
      t.onServer = (m) => {
        if (m.t !== 'updates') return;
        const out: LogEntry[] = [];
        for (const e of m.entries) {
          if (!held && e.seq === target) {
            held = e;
            continue;
          }
          if (held && e.seq === target + 1) {
            if (renumber) out.push({ ...e, seq: target }, { ...held, seq: target + 1 });
            else out.push(e, held);
            continue;
          }
          out.push(e);
        }
        return out.length ? { t: 'updates', entries: out } : null;
      };
      await edit(a, '1');
      await edit(a, '2');
      await waitFor(() => b.integrity().halted, 5000, 'halt');
      expect(violations(b).some((k) => k === 'gap' || k === 'chain_break' || k === 'reorder')).toBe(true);
      expect(text(b)).toBe('x');
    }
  });

  it('replay: an earlier entry sent again under a new number is refused', async () => {
    const { t, a, b } = await pair('replay');
    let first: LogEntry | null = null;
    let replayed = false;
    t.onServer = (m) => {
      if (m.t !== 'updates') return;
      if (!first) {
        first = m.entries[0];
        return;
      }
      if (!replayed) {
        replayed = true;
        return { t: 'updates', entries: [{ ...first, seq: m.entries[0].seq }, ...m.entries.map((e) => ({ ...e, seq: e.seq + 1 }))] };
      }
    };
    await edit(a, 'a');
    await edit(a, 'b');
    await waitFor(() => b.integrity().halted, 5000, 'halt');
    expect(violations(b)).toContain('replay');
  });

  it('replace: changed content is dropped and the chain no longer matches the writer', async () => {
    const { t, a, b, docId, keys } = await pair('replace');
    const evil = new Y.Doc();
    evil.getText('t').insert(0, 'EVIL ');
    const evilCt = await encrypt(await importDocKey(keys.docKey), Y.encodeStateAsUpdate(evil), aadFor('update', docId));
    let replaced = false;
    t.onServer = (m) => {
      if (m.t === 'updates' && !replaced) {
        replaced = true;
        return { t: 'updates', entries: m.entries.map((e) => ({ ...e, body: evilCt })) };
      }
    };
    await edit(a, 'real1 ');
    await edit(a, 'real2 ');
    await waitFor(() => b.integrity().halted, 5000, 'halt');
    expect(kinds(b)).toContain('forged_entry');
    expect(violations(b)).toContain('chain_break');
    expect(text(b)).not.toContain('EVIL');
  });

  it('the head the server claims after a resync must be what it sent (head_mismatch)', async () => {
    const { t, a, b } = await pair('head');
    await edit(a, 'a ');
    await waitFor(() => text(b) === 'a ');
    b.provider.disconnect();
    await edit(a, 'b ');
    await edit(a, 'hidden ');
    // the server hides the last entry but reports the true head
    t.onServer = (m) => {
      if (m.t === 'updates') return { t: 'updates', entries: m.entries.slice(0, -1) };
    };
    b.provider.connect();
    await waitFor(() => b.integrity().halted, 5000, 'halt');
    expect(violations(b)).toContain('head_mismatch');
  });

  it('censorship with a lying head is caught as soon as the writer writes again', async () => {
    const { t, a, b, srv, docId } = await pair('censor');
    await edit(a, 'a ');
    await waitFor(() => text(b) === 'a ');
    b.provider.disconnect();
    await edit(a, 'b ');
    await edit(a, 'censored ');
    const hidden = srv.store.getDoc(docId)!.head_seq;
    const atHidden = srv.store.chainAt(srv.liveDoc(docId)!, hidden - 1)!;
    t.onServer = (m) => {
      if (m.t === 'welcome') return { ...m, headSeq: hidden - 1 };
      if (m.t === 'updates') {
        const out = m.entries.filter((e) => e.seq !== hidden);
        return out.length ? { t: 'updates', entries: out } : null;
      }
      if (m.t === 'syncDone' && m.headSeq === hidden) return { ...m, headSeq: hidden - 1, headHash: atHidden };
    };
    b.provider.connect();
    await waitFor(() => text(b) === 'a b ', 5000, 'resync without the hidden entry');
    expect(b.integrity().ok).toBe(true); // looks fine for now
    await edit(a, 'next ');
    await waitFor(() => b.integrity().halted, 5000, 'halt');
    expect(violations(b).some((k) => k === 'chain_break' || k === 'gap')).toBe(true);
    expect(text(b)).not.toContain('censored');
  });

  it('a rewritten history on resync is refused (drop in the middle, renumbered)', async () => {
    const { t, a, b, srv, docId } = await pair('rewrite');
    await edit(a, 'a ');
    await waitFor(() => text(b) === 'a ');
    b.provider.disconnect();
    const target = srv.store.getDoc(docId)!.head_seq + 2;
    for (const s of ['1 ', '2 ', '3 ']) await edit(a, s);
    t.onServer = (m) => {
      if (m.t !== 'updates') return;
      const out = m.entries.filter((e) => e.seq !== target).map((e) => (e.seq > target ? { ...e, seq: e.seq - 1 } : e));
      return { t: 'updates', entries: out };
    };
    b.provider.connect();
    await waitFor(() => b.integrity().halted, 5000, 'halt');
    expect(violations(b)).toContain('chain_break');
  });

  it('fork: two groups see two histories; signed checkpoints in presence reveal it, and the fork cannot be joined later', async () => {
    const srv = await testServer('fork');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a0 = track(await client(srv, docId, keys));
    await a0.whenSynced();
    await edit(a0, 'shared ');
    await a0.close();
    // the hostile server keeps a second copy of the document and serves it to B
    const srv2 = await testServer('fork2', { dataDir: copyDataDir(srv, 'fork-copy') });
    servers.push(srv2);
    const ta = tamper();
    const tb = tamper();
    const a = track(await client(srv, docId, keys, { WebSocket: ta.WebSocket }));
    const bStore = new MemoryStore();
    const b = track(await client(srv2, docId, keys, { WebSocket: tb.WebSocket, store: bStore }));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    // presence still flows between both groups (a server that also cut presence would hide everyone)
    ta.sent = (m) => m.t === 'awareness' && tb.inject({ t: 'awareness', ct: m.ct });
    tb.sent = (m) => m.t === 'awareness' && ta.inject({ t: 'awareness', ct: m.ct });
    await edit(a, 'A-only ');
    await edit(b, 'B-only ');
    await waitFor(() => violations(a).includes('fork') && violations(b).includes('fork'), 10000, 'fork seen on both sides').catch((e) => {
      process.stderr.write('\nDBG ' + JSON.stringify([kinds(a), kinds(b), a.provider.seq, b.provider.seq, [...a.awareness.getStates().values()].map((x) => x.__chain), [...b.awareness.getStates().values()].map((x) => x.__chain)]));
      throw e;
    });

    // B later comes to the "real" server with its local copy: the server's chain at its position differs
    await b.close();
    const ta2 = tamper();
    const b2 = track(await client(srv, docId, keys, { WebSocket: ta2.WebSocket, store: bStore }));
    await waitFor(() => b2.integrity().halted, 5000, 'halt');
    expect(violations(b2)).toContain('fork');
  });

  it('rollback: a server restored from an old copy is reported, and the client pushes its newer state back', async () => {
    const srv = await testServer('rollback');
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys));
    await a.whenSynced();
    await edit(a, 'one ');
    const backup = copyDataDir(srv, 'rollback-backup');
    await edit(a, 'two ');
    await edit(a, 'three');
    const { port } = srv;
    await srv.close();
    const srv2 = await testServer('rollback2', { port, dataDir: backup });
    servers.push(srv2);
    await waitFor(() => a.status() === 'synced', 15000, 'reconnect');
    expect(kinds(a)).toContain('rollback');
    expect(a.integrity().halted).toBe(false);
    const c = track(await client(srv2, docId, keys));
    await c.whenSynced();
    await waitFor(() => text(c) === 'one two three');
  });

  it('context manipulation: an entry of another document injected into the log is not applied', async () => {
    const srv = await testServer('context');
    servers.push(srv);
    const x = await createDocument(srv.url);
    const y = await createDocument(srv.url);
    const ax = track(await client(srv, x.docId, x.keys));
    const ay = track(await client(srv, y.docId, y.keys));
    await Promise.all([ax.whenSynced(), ay.whenSynced()]);
    await edit(ax, 'from X ');
    await edit(ay, 'from Y ');
    const e = [...srv.store.entriesAfter(x.docId, 0)][0];
    srv.store.appendUpdate(srv.liveDoc(y.docId)!, srv.liveDoc(y.docId)!.head_seq, e.body, e.sig, await sha256(e.body));
    const c = track(await client(srv, y.docId, y.keys));
    await c.whenSynced();
    expect(text(c)).toBe('from Y ');
    expect(kinds(c)).toContain('forged_entry');
  });

  it('a version dropped or held back from the list is noticed (version_chain)', async () => {
    const { t, a, b, srv, docId, keys } = await pair('versions');
    await edit(a, 'v1 ');
    const v1 = await a.versions.create('eins');
    await edit(a, 'v2 ');
    const v2 = await a.versions.create('zwei');
    await edit(a, 'v3 ');
    const v3 = await a.versions.create('drei');
    await waitFor(() => b.provider.seq === a.provider.seq);
    expect((await b.versions.list()).map((v) => v.id)).toEqual([v3.id, v2.id, v1.id]);
    expect(b.integrity().ok).toBe(true);
    t.onServer = (m) => (m.t === 'versionList' ? { ...m, versions: m.versions.filter((v) => v.id !== v2.id) } : undefined);
    await b.versions.list().catch(() => {});
    expect(violations(b)).toContain('version_chain');

    // a fresh client: the newest version is held back
    const tc = tamper();
    const c = track(await client(srv, docId, keys, { WebSocket: tc.WebSocket }));
    await c.whenSynced();
    tc.onServer = (m) => (m.t === 'versionList' ? { ...m, versions: m.versions.filter((v) => v.id !== v3.id) } : undefined);
    await c.versions.list().catch(() => {});
    expect(violations(c)).toContain('version_chain');
  });

  it('chain proof: a client that was offline across compactions links its chain through the headers', async () => {
    const srv = await testServer('proof');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys, { compactEvery: 5, sendDelay: 0 }));
    const tb = tamper();
    const tc = tamper();
    const b = track(await client(srv, docId, keys, { WebSocket: tb.WebSocket }));
    const c = track(await client(srv, docId, keys, { WebSocket: tc.WebSocket }));
    await Promise.all([a.whenSynced(), b.whenSynced(), c.whenSynced()]);
    await edit(a, '0 ');
    await waitFor(() => text(b) === '0 ' && text(c) === '0 ');
    b.provider.disconnect();
    c.provider.disconnect();
    for (let i = 1; i < 13; i++) await edit(a, `${i} `);
    await waitFor(() => srv.store.getDoc(docId)!.snap_seq >= 10, 5000, 'snapshots');
    const proofs: number[] = [];
    tb.onServer = (m) => {
      if (m.t === 'chainProof') proofs.push(m.headers.length);
    };
    b.provider.connect();
    await b.whenSynced();
    expect(proofs.length).toBe(1);
    expect(text(b)).toBe(text(a));
    expect(b.integrity().events).toEqual([]);
    expect(b.integrity().head).toBe(a.integrity().head);
    // the same, but the server leaves out one header
    tc.onServer = (m) => (m.t === 'chainProof' ? { ...m, headers: m.headers.filter((_, i) => i !== 2) } : undefined);
    c.provider.connect();
    await waitFor(() => c.integrity().halted, 5000, 'halt');
    expect(violations(c)).toContain('gap');
  });

  it("warn mode reports but keeps syncing", async () => {
    const { t, a, b } = await pair('warn', { integrity: 'warn' });
    let dropped = false;
    t.onServer = (m) => {
      if (m.t === 'updates' && !dropped) {
        dropped = true;
        return null;
      }
    };
    await edit(a, 'one ');
    await edit(a, 'two ');
    await waitFor(() => kinds(b).includes('gap'));
    expect(b.integrity().halted).toBe(false);
    // the client keeps following the chain (the censored change itself cannot be applied: 'two' depends on 'one')
    await edit(a, 'three ');
    await waitFor(() => b.provider.seq === a.provider.seq);
    expect(b.status()).toBe('synced');
  });
});

describe('a hostile member is caught (history rewriting by compaction)', () => {
  async function setup(name: string) {
    const srv = await testServer(name);
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const a = track(await client(srv, docId, keys, { compactEvery: 0 }));
    const b = track(await client(srv, docId, keys, { compactEvery: 0 }));
    await Promise.all([a.whenSynced(), b.whenSynced()]);
    await edit(a, 'Vertrag: Zahlung in 30 Tagen. ');
    await edit(b, 'KLAUSEL: Kuendigung jederzeit. ');
    await waitFor(() => text(a) === text(b));
    const raw = await rawClient(srv.url, docId, keys.docKey);
    // the member's tampered state: the clause deleted, no new operation ids
    const bad = new Y.Doc();
    Y.applyUpdate(bad, Y.encodeStateAsUpdate(a.doc));
    const tt = bad.getText('t');
    const at = tt.toString().indexOf('KLAUSEL');
    tt.delete(at, 'KLAUSEL: Kuendigung jederzeit. '.length);
    const key = await importDocKey(keys.docKey);
    return { srv, docId, keys, a, b, raw, bad, key };
  }

  async function upload(o: Awaited<ReturnType<typeof setup>>, state: Uint8Array, digest: Uint8Array) {
    const { raw, docId, keys, key } = o;
    const ct = await encrypt(key, state, aadFor('snapshot', docId));
    const { seq, hash } = raw.head;
    const sig = sign(keys.signKey, snapshotMessageV2(docId, 0, seq, hash, ZERO32, digest, await sha256(ct)));
    raw.send({ t: 'snapshot', req: 77, uptoSeq: seq, chainHash: hash, versionHead: ZERO32, digest, ct, sig });
    await waitFor(() => raw.messages.some((m) => (m.t === 'ack' || m.t === 'error') && m.req === 77));
    expect(raw.messages.find((m) => m.t === 'ack' && m.req === 77)).toBeTruthy(); // the server cannot tell
  }

  it('a snapshot that drops content is caught by every member who saw the history', async () => {
    const o = await setup('squash');
    await upload(o, Y.encodeStateAsUpdate(o.bad), stateDigest(o.bad));
    await waitFor(() => violations(o.a).includes('squash') && violations(o.b).includes('squash'), 5000, 'squash seen');
    o.raw.close();
  });

  it('a snapshot whose content does not match its signed digest is caught by a new member', async () => {
    const o = await setup('digest');
    // signs the true digest (so online members see nothing), uploads the tampered content
    await upload(o, Y.encodeStateAsUpdate(o.bad), stateDigest(o.a.doc));
    await sleep(300);
    expect(violations(o.a)).toEqual([]);
    const c = track(await client(o.srv, o.docId, o.keys));
    await waitFor(() => violations(c).includes('snapshot_digest'), 5000, 'digest mismatch');
    expect(text(c)).toBe('');
    o.raw.close();
  });

  it('honest compaction raises no alarm (digest equal for the same content built in another order)', async () => {
    const o = await setup('honest');
    o.raw.close();
    expect(await o.a.provider.compact()).toBe(true);
    await waitFor(() => o.b.provider.stats.snapshotsVerified === 1, 5000, 'verified');
    expect(o.a.integrity().events).toEqual([]);
    expect(o.b.integrity().events).toEqual([]);
  });
});

describe('no false alarms', () => {
  it('three members edit, compact, make versions, go offline and back: no integrity events, same head', async () => {
    const srv = await testServer('noalarm');
    servers.push(srv);
    const { docId, keys } = await createDocument(srv.url);
    const view = { docKey: keys.docKey, verifyKey: keys.verifyKey };
    const cs = [
      track(await client(srv, docId, keys, { compactEvery: 10, sendDelay: 0 })),
      track(await client(srv, docId, keys, { compactEvery: 10, sendDelay: 0 })),
      track(await client(srv, docId, keys, { compactEvery: 10, sendDelay: 0 })),
    ];
    const viewer = track(await client(srv, docId, view));
    await Promise.all([...cs, viewer].map((c) => c.whenSynced()));
    for (let round = 0; round < 3; round++) {
      await Promise.all(
        cs.map(async (c, i) => {
          for (let k = 0; k < 12; k++) {
            const t = c.doc.getText('t');
            t.insert(Math.floor(Math.random() * (t.length + 1)), `${i}${k} `);
            if (k % 4 === 0) c.doc.getMap('m').set(`k${i}`, k);
            await sleep(2);
          }
        }),
      );
      if (round === 1) {
        cs[2].provider.disconnect();
        await cs[0].versions.create(`Runde ${round}`);
        cs[2].doc.getText('t').insert(0, 'offline ');
        await sleep(100);
        cs[2].provider.connect();
      }
      await Promise.all([...cs, viewer].map((c) => c.whenSynced()));
    }
    await waitFor(() => new Set([...cs, viewer].map((c) => c.integrity().head)).size === 1, 10000, 'same head');
    await sleep(3500); // checkpoints travel through presence
    for (const c of [...cs, viewer]) expect(c.integrity().events).toEqual([]);
    expect(new Set([...cs, viewer].map((c) => text(c))).size).toBe(1);
    expect(srv.store.getDoc(docId)!.snap_seq).toBeGreaterThan(0);
    expect(cs.reduce((n, c) => n + c.provider.stats.checkpointsVerified, 0)).toBeGreaterThan(0);
    const late = track(await client(srv, docId, view));
    await late.whenSynced();
    expect(late.integrity().events).toEqual([]);
    expect(late.integrity().fingerprint).toBe(cs[0].integrity().fingerprint);
    expect((await late.versions.list()).length).toBe(1);
  });
});

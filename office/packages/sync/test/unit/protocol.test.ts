import { describe, expect, it } from 'vitest';
import {
  decodeClient,
  decodeServer,
  encodeClient,
  encodeServer,
  fragment,
  isFragment,
  Reader,
  Reassembler,
  Writer,
  type ClientMsg,
  type ServerMsg,
} from '../../src/protocol';

const b = (...x: number[]) => new Uint8Array(x);

describe('protocol codec', () => {
  it('round trips varints at the edges', () => {
    for (const v of [0, 1, 127, 128, 16383, 16384, 2 ** 31, 2 ** 32 + 5, Number.MAX_SAFE_INTEGER]) {
      const r = new Reader(new Writer().uint(v).done());
      expect(r.uint()).toBe(v);
      r.end();
    }
    expect(() => new Writer().uint(-1)).toThrow();
  });

  it('round trips every client message', () => {
    const msgs: ClientMsg[] = [
      { t: 'hello', proto: 3, docId: 'abcdefghijklmnop', readToken: b(1, 2, 3), sinceSeq: 42, sinceHash: b(7), auth: b(2, 9) },
      { t: 'update', req: 7, baseSeq: 3, baseHash: b(8), ct: b(9, 9), sig: new Uint8Array(64).fill(1), signer: new Uint8Array(32).fill(3) },
      { t: 'awareness', ct: b(5) },
      { t: 'snapshot', req: 8, uptoSeq: 100, chainHash: b(4), versionHead: b(5), digest: b(6), ct: b(1), sig: b(2), signer: b() },
      { t: 'versionCreate', req: 9, baseSeq: 2, baseHash: b(3), record: b(4), meta: b(1), state: b(2, 3), sig: b(4), blobs: ['a', 'b'], signer: b(5) },
      { t: 'versionList', req: 10 },
      { t: 'versionGet', req: 11, id: 'v1' },
      { t: 'metaSet', req: 12, rev: 3, ct: b(1), sig: b(2), signer: b() },
      { t: 'roster', req: 14, baseSeq: 1, baseHash: b(1), body: b(2), sig: b(3), signer: b(4) },
      { t: 'headersGet', req: 15, from: 2, to: 9 },
      {
        t: 'rotate',
        req: 13,
        newEpoch: 1,
        startSeq: 9,
        prevHead: b(1),
        newVerifyKey: b(2),
        newReadHash: b(3),
        keyHistory: b(4),
        sigOld: b(5),
        sigNew: b(6),
        versionHead: b(7),
        digest: b(8),
        snapshot: b(9),
        snapshotSig: b(10),
        metaRev: 2,
        metaCt: b(11),
        metaSig: b(12),
        authSigner: b(13),
        authSig: b(14),
      },
    ];
    for (const m of msgs) expect(decodeClient(encodeClient(m))).toEqual(m);
  });

  it('round trips every server message', () => {
    const msgs: ServerMsg[] = [
      {
        t: 'welcome',
        proto: 3,
        headSeq: 5,
        snapSeq: 2,
        maxMessage: 1000,
        maxDoc: 5000,
        docBytes: 77,
        maxEntry: 900,
        maxSnapshot: 4000,
        fragSize: 512,
        epoch: 1,
        epochSeq: 2,
        headHash: b(1),
        sinceHash: b(),
        versionHead: b(2),
        policy: 'strict',
        access: 'member:edit',
      },
      { t: 'snapshotData', epoch: 1, uptoSeq: 2, chainHash: b(4), versionHead: b(5), digest: b(6), ct: b(1, 2), sig: b(3), signer: b(8) },
      {
        t: 'updates',
        entries: [
          { seq: 3, kind: 0, baseSeq: 2, baseHash: b(9), body: b(1), sig: b(2), signer: b() },
          { seq: 4, kind: 1, baseSeq: 2, baseHash: b(8), body: b(3), sig: b(4), signer: b(7) },
        ],
      },
      { t: 'syncDone', headSeq: 4, headHash: b(7) },
      { t: 'ack', req: 1, seq: 9 },
      { t: 'awareness', ct: b(1) },
      { t: 'peerJoined' },
      { t: 'versionCreated', req: 2, id: 'x', seq: 7, createdAt: 1700000000000 },
      {
        t: 'versionList',
        req: 3,
        versions: [{ id: 'a', createdAt: 1, size: 2, seq: 5, epoch: 0, baseSeq: 4, baseHash: b(1), record: b(2), meta: b(3), sig: b(4), signer: b() }],
      },
      { t: 'versionData', req: 4, id: 'a', createdAt: 1, size: 2, seq: 5, epoch: 0, baseSeq: 4, baseHash: b(1), record: b(2), meta: b(1), sig: b(3), signer: b(1), state: b(2) },
      { t: 'epoch', epoch: 1, startSeq: 9, prevHead: b(1), verifyKey: b(2), prevVerifyKey: b(3), readHash: b(4), keyHistory: b(5), sigOld: b(6), sigNew: b(7), authSigner: b(8), authSig: b(9) },
      { t: 'chainProof', headers: [{ seq: 1, kind: 0, baseSeq: 0, baseHash: b(1), bodyHash: b(2), sig: b(3), signer: b() }] },
      { t: 'snapshotNotice', epoch: 0, uptoSeq: 3, chainHash: b(1), versionHead: b(2), digest: b(3), ctHash: b(4), sig: b(5), signer: b() },
      { t: 'meta', rev: 2, epoch: 0, ct: b(1), sig: b(2), signer: b(6) },
      { t: 'rosters', entries: [{ seq: 1, epoch: 0, baseSeq: 0, baseHash: b(1), body: b(2), sig: b(3), signer: b(4) }] },
      { t: 'headers', req: 5, headers: [{ seq: 2, kind: 2, baseSeq: 1, baseHash: b(1), bodyHash: b(2), sig: b(3), signer: b(4) }] },
      { t: 'error', req: 0, code: 'rate_limited', message: 'slow down' },
    ];
    for (const m of msgs) expect(decodeServer(encodeServer(m))).toEqual(m);
  });

  it('decodes an older HELLO without the auth field (so the server can answer bad_proto)', () => {
    const old = new Writer().u8(0x01).uint(2).str('abcdefghijklmnop').bytes(b(1)).uint(0).bytes(b()).done();
    expect(decodeClient(old)).toMatchObject({ t: 'hello', proto: 2, auth: b() });
  });

  it('rejects truncated, trailing and unknown frames', () => {
    const f = encodeClient({ t: 'update', req: 7, baseSeq: 3, baseHash: b(1), ct: b(9, 9), sig: b(1), signer: b() });
    expect(() => decodeClient(f.subarray(0, f.length - 1))).toThrow();
    expect(() => decodeClient(new Uint8Array([...f, 0]))).toThrow();
    expect(() => decodeClient(b(0x7e))).toThrow();
    expect(() => decodeClient(b())).toThrow();
    expect(() => decodeClient(b(0x02, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff))).toThrow();
  });

  it('fragments large frames and puts them back together', () => {
    const big = new Uint8Array(100_000).map((_, i) => i % 251);
    const parts = fragment(big, 5, 30_000);
    expect(parts.length).toBe(4);
    expect(parts.every((p) => isFragment(p))).toBe(true);
    const r = new Reassembler(1_000_000);
    const outs = parts.map((p) => r.push(p));
    expect(outs.slice(0, 3)).toEqual([null, null, null]);
    expect(outs[3]).toEqual(big);
    // small frames are not fragmented
    expect(fragment(b(1, 2, 3), 1, 10)).toEqual([b(1, 2, 3)]);
    // out of order, wrong id and too large are refused
    const r2 = new Reassembler(1_000_000);
    r2.push(parts[0]);
    expect(() => r2.push(parts[2])).toThrow(/order/);
    const r3 = new Reassembler(50_000);
    r3.push(parts[0]);
    expect(() => r3.push(parts[1])).toThrow(/too large/);
    const other = fragment(big, 6, 30_000);
    const r4 = new Reassembler(1_000_000);
    r4.push(parts[0]);
    expect(() => r4.push(other[1])).toThrow();
  });
});

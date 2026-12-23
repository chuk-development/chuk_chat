import { describe, expect, it } from 'vitest';
import { decodeClient, decodeServer, encodeClient, encodeServer, Reader, Writer, type ClientMsg, type ServerMsg } from '../../src/protocol';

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
      { t: 'hello', proto: 1, docId: 'abcdefghijklmnop', readToken: b(1, 2, 3), sinceSeq: 42 },
      { t: 'update', req: 7, baseSeq: 3, ct: b(9, 9), sig: new Uint8Array(64).fill(1) },
      { t: 'awareness', ct: b(5) },
      { t: 'snapshot', req: 8, uptoSeq: 100, ct: b(1), sig: b(2) },
      { t: 'versionCreate', req: 9, meta: b(1), state: b(2, 3), sig: b(4) },
      { t: 'versionList', req: 10 },
      { t: 'versionGet', req: 11, id: 'v1' },
    ];
    for (const m of msgs) expect(decodeClient(encodeClient(m))).toEqual(m);
  });

  it('round trips every server message', () => {
    const msgs: ServerMsg[] = [
      { t: 'welcome', headSeq: 5, snapSeq: 2, maxMessage: 1000, maxDoc: 5000, docBytes: 77 },
      { t: 'snapshotData', uptoSeq: 2, ct: b(1, 2), sig: b(3) },
      { t: 'updates', entries: [{ seq: 3, baseSeq: 2, ct: b(1), sig: b(2) }, { seq: 4, baseSeq: 2, ct: b(3), sig: b(4) }] },
      { t: 'syncDone', headSeq: 4 },
      { t: 'ack', req: 1, seq: 9 },
      { t: 'awareness', ct: b(1) },
      { t: 'peerJoined' },
      { t: 'versionCreated', req: 2, id: 'x', createdAt: 1700000000000 },
      { t: 'versionList', req: 3, versions: [{ id: 'a', createdAt: 1, size: 2, meta: b(3) }] },
      { t: 'versionData', req: 4, id: 'a', meta: b(1), state: b(2), sig: b(3) },
      { t: 'error', req: 0, code: 'rate_limited', message: 'slow down' },
    ];
    for (const m of msgs) expect(decodeServer(encodeServer(m))).toEqual(m);
  });

  it('rejects truncated, trailing and unknown frames', () => {
    const f = encodeClient({ t: 'update', req: 7, baseSeq: 3, ct: b(9, 9), sig: b(1) });
    expect(() => decodeClient(f.subarray(0, f.length - 1))).toThrow();
    expect(() => decodeClient(new Uint8Array([...f, 0]))).toThrow();
    expect(() => decodeClient(b(0x7f))).toThrow();
    expect(() => decodeClient(b())).toThrow();
    expect(() => decodeClient(b(0x02, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff))).toThrow();
  });
});

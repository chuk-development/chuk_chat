/**
 * Concurrency: two clients make random changes at the same time (updates
 * are held back and exchanged later). Both must end with the same document
 * and the same computed values, and formulas must still point at the
 * cells their author meant.
 */
import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { setup } from './helpers';
import { decodeRefs, findRefs } from '../src/model/formula';
import { splitKey } from '../src/model/workbook';

/** Two clients whose updates wait in a queue until flush(). */
function clients() {
  const A = setup(new Y.Doc());
  const B = setup(new Y.Doc());
  // Both created the first sheet offline (same deterministic ids); sync fully.
  Y.applyUpdate(B.doc, Y.encodeStateAsUpdate(A.doc), 'net');
  Y.applyUpdate(A.doc, Y.encodeStateAsUpdate(B.doc), 'net');
  const qa: Uint8Array[] = [], qb: Uint8Array[] = [];
  A.doc.on('update', (u: Uint8Array, o: unknown) => { if (o !== 'net') qa.push(u); });
  B.doc.on('update', (u: Uint8Array, o: unknown) => { if (o !== 'net') qb.push(u); });
  const flush = () => {
    while (qa.length || qb.length) {
      for (const u of qa.splice(0)) Y.applyUpdate(B.doc, u, 'net');
      for (const u of qb.splice(0)) Y.applyUpdate(A.doc, u, 'net');
    }
  };
  return { A, B, flush };
}

function snapshot(c: ReturnType<typeof setup>) {
  const sid = c.sid();
  const o = c.wb.order(sid);
  const cells: Record<string, string> = {};
  for (const key of c.wb.cells(sid).keys()) {
    const [r, k] = splitKey(key);
    const ri = o.rowIdx.get(r), ci = o.colIdx.get(k);
    if (ri === undefined || ci === undefined) continue;
    cells[`${ri}:${ci}`] = c.engine.formatted(sid, ri, ci) + ' | ' + c.ops.editText(sid, ri, ci);
  }
  return { rows: o.rowIds.length, cols: o.colIds.length, cells };
}

function rng(seed: number) {
  let s = seed >>> 0;
  return () => { s = (s * 1664525 + 1013904223) >>> 0; return s / 2 ** 32; };
}

describe('concurrent editing', () => {
  it('different cells never conflict', () => {
    const { A, B, flush } = clients();
    A.set('A1', 'von A');
    B.set('B1', 'von B');
    A.set('C3', '=B1&"!"');
    flush();
    for (const c of [A, B]) {
      expect(c.shown('A1')).toBe('von A');
      expect(c.shown('B1')).toBe('von B');
      expect(c.shown('C3')).toBe('von B!');
    }
  });
  it('value and format of the same cell both survive', () => {
    const { A, B, flush } = clients();
    A.set('A1', '1234,5');
    flush();
    A.set('A1', '99');
    B.ops.applyStyle(B.sid(), { r0: 0, c0: 0, r1: 0, c1: 0 }, { numFmt: '#,##0.00 "€"', font: { b: true } }, 'b');
    flush();
    expect(A.shown('A1')).toBe('99,00 €');
    expect(B.shown('A1')).toBe('99,00 €');
  });
  it('a formula typed during a concurrent row insert keeps its target', () => {
    const { A, B, flush } = clients();
    for (let i = 1; i <= 10; i++) A.set(`A${i}`, String(i * 100));
    flush();
    // B refers to A10 (1000) while A inserts 2 rows above row 5.
    B.set('B1', '=A10+1');
    A.ops.insertRows(A.sid(), 4, 2, 'a');
    flush();
    for (const c of [A, B]) {
      expect(c.text('B1')).toBe('=A12+1');
      expect(c.shown('B1')).toBe('1001');
    }
  });
  it('concurrent grid growth adds the same rows once', () => {
    const { A, B, flush } = clients();
    A.ops.growGrid(A.sid(), 2000, 0, 'a');
    B.ops.growGrid(B.sid(), 2000, 0, 'b');
    A.set('A1500', 'a');
    B.set('B1500', 'b');
    flush();
    expect(A.wb.rowCount(A.sid())).toBe(2000);
    expect(A.shown('B1500')).toBe('b');
    expect(B.shown('A1500')).toBe('a');
  });
  it('random concurrent operations converge and formulas stay right', () => {
    for (let seed = 1; seed <= 12; seed++) {
      const rand = rng(seed);
      const { A, B, flush } = clients();
      // a column of numbers with a total below
      for (let i = 1; i <= 20; i++) A.set(`A${i}`, String(i));
      A.set('C1', '=SUMME(A1:A20)');
      A.set('D1', '=A5*2');
      flush();
      for (let round = 0; round < 6; round++) {
        for (const c of [A, B]) {
          const n = 1 + Math.floor(rand() * 4);
          for (let k = 0; k < n; k++) {
            const op = rand();
            const sid = c.sid();
            const rows = c.wb.rowCount(sid);
            if (op < 0.4) {
              const r = Math.floor(rand() * 25);
              c.ops.setCellInput(sid, r, 0, String(Math.floor(rand() * 100)), 'u');
            } else if (op < 0.6) {
              c.ops.insertRows(sid, 1 + Math.floor(rand() * 20), 1 + Math.floor(rand() * 2), 'u');
            } else if (op < 0.75) {
              // delete a row that is not the formula row
              const r = 2 + Math.floor(rand() * Math.min(rows - 3, 20));
              const formulaRow = c.wb.order(sid).rowIdx.get(splitKey([...c.wb.cells(sid).keys()].find((key) => { const v = c.wb.cells(sid).get(key); return typeof v === 'object' && 'f' in v; }) ?? 'x:y')[0]);
              if (r !== formulaRow) c.ops.deleteRows(sid, r, 1, 'u');
            } else if (op < 0.85) {
              c.ops.insertCols(sid, 1, 1, 'u');
            } else if (op < 0.95) {
              c.ops.applyStyle(sid, { r0: 0, c0: 0, r1: 3, c1: 0 }, { font: { b: rand() > 0.5 } }, 'u');
            } else {
              c.ops.setCells(sid, 30 + Math.floor(rand() * 5), 1, [[rand() > 0.5 ? 'x' : 'y', Math.floor(rand() * 9)]], 'u', 'en');
            }
          }
        }
        if (rand() > 0.5) flush();
      }
      flush();
      const sa = snapshot(A), sb = snapshot(B);
      expect(sa).toEqual(sb);
      // The SUM formula still adds exactly the cells between its range ends.
      const sid = A.sid();
      for (const [key, v] of A.wb.cells(sid)) {
        if (typeof v !== 'object' || !('f' in v)) continue;
        const en = decodeRefs(v.f, A.wb.idContext(sid));
        if (!en.startsWith('=SUM(')) continue;
        const ref = findRefs(en, 'en')[0];
        if (!ref) continue;
        let sum = 0;
        for (let r = ref.r0.idx; r <= ref.r1.idx; r++) { const x = A.engine.raw(sid, r, ref.c0.idx); if (typeof x === 'number') sum += x; }
        const [rid, cid] = splitKey(key);
        const o = A.wb.order(sid);
        expect(A.engine.raw(sid, o.rowIdx.get(rid)!, o.colIdx.get(cid)!)).toBe(sum);
        expect(B.engine.raw(sid, o.rowIdx.get(rid)!, o.colIdx.get(cid)!)).toBe(sum);
      }
    }
  });
});

import { describe, expect, it } from 'vitest';
import { setup } from './helpers';

describe('dynamic arrays (spill)', () => {
  it('SEQUENCE spills into empty cells and follows its input', () => {
    const s = setup();
    s.set('A1', '3');
    s.set('C1', '=SEQUENZ(A1)');
    expect([s.shown('C1'), s.shown('C2'), s.shown('C3'), s.shown('C4')]).toEqual(['1', '2', '3', '']);
    expect(s.raw('C3')).toBe(3);
    s.set('A1', '5');
    expect(s.shown('C5')).toBe('5');
    s.set('A1', '2');
    expect([s.shown('C2'), s.shown('C3')]).toEqual(['2', '']);
  });
  it('a value in the way shows #ÜBERLAUF!, removing it spills again', () => {
    const s = setup();
    s.set('C3', 'x');
    s.set('C1', '=SEQUENZ(4)');
    expect(s.shown('C1')).toBe('#ÜBERLAUF!');
    s.set('C3', '');
    expect([s.shown('C1'), s.shown('C4')]).toEqual(['1', '4']);
    s.set('C2', 'block');
    expect(s.shown('C1')).toBe('#ÜBERLAUF!');
    expect(s.shown('C2')).toBe('block');
  });
  it('formulas read spilled cells', () => {
    const s = setup();
    ['30', '10', '20'].forEach((v, i) => s.set('A' + (i + 1), v));
    s.set('B1', '=SORTIEREN(A1:A3)');
    s.set('D1', '=B2*10');
    s.set('D2', '=SUMME(B1:B3)');
    expect([s.shown('B1'), s.shown('B2'), s.shown('B3')]).toEqual(['10', '20', '30']);
    expect(s.shown('D1')).toBe('200');
    expect(s.shown('D2')).toBe('60');
  });
  it('2D arrays, FILTER, UNIQUE, array operations', () => {
    const s = setup();
    ['a', 'b', 'a', 'c'].forEach((v, i) => s.set('A' + (i + 1), v));
    ['1', '2', '3', '4'].forEach((v, i) => s.set('B' + (i + 1), v));
    s.set('D1', '=EINDEUTIG(A1:A4)');
    expect([s.shown('D1'), s.shown('D2'), s.shown('D3'), s.shown('D4')]).toEqual(['a', 'b', 'c', '']);
    s.set('F1', '=FILTER(A1:B4;B1:B4>2)');
    expect([s.shown('F1'), s.shown('G1'), s.shown('F2'), s.shown('G2')]).toEqual(['a', '3', 'c', '4']);
    s.set('I1', '=B1:B3*2');
    expect([s.shown('I1'), s.shown('I3')]).toEqual(['2', '6']);
    s.set('K1', '=SEQUENZ(2;3)');
    expect([s.shown('K1'), s.shown('M1'), s.shown('M2')]).toEqual(['1', '3', '6']);
  });
  it('spill moves with row inserts and is removed when the anchor is cleared', () => {
    const s = setup();
    s.set('B2', '=SEQUENZ(3)');
    s.ops.insertRows(s.sid(), 0, 1, 'user');
    expect([s.shown('B3'), s.shown('B5')]).toEqual(['1', '3']);
    s.set('B3', '');
    expect(s.shown('B4')).toBe('');
    expect(s.engine.spillList(s.sid())).toEqual([]);
  });
  it('XLOOKUP with a 1-cell result does not spill; TRANSPOSE spills sideways', () => {
    const s = setup();
    [['A1', 'x'], ['B1', '1'], ['C1', '2'], ['A2', 'y'], ['B2', '3'], ['C2', '4']].forEach(([a, v]) => s.set(a, v));
    s.set('E1', '=XVERWEIS("y";A1:A2;B1:B2)');
    expect(s.shown('E1')).toBe('3');
    // IronCalc 0.9 returns #WERT! for an XLOOKUP that returns a whole row (documented limit).
    s.set('E3', '=XVERWEIS("y";A1:A2;B1:C2)');
    expect(s.shown('E3')).toBe('#WERT!');
    s.set('E5', '=MTRANS(B1:B2)');
    expect([s.shown('E5'), s.shown('F5')]).toEqual(['1', '3']);
  });
  it('evaluateFormula calculates sub-expressions', () => {
    const s = setup();
    s.set('A1', '4');
    expect(s.engine.evaluateFormula(s.sid(), '=A1*2').shown).toBe('8');
    expect(s.engine.evaluateFormula(s.sid(), 'SUM(A1:A3)').raw).toBe(4);
  });
});

import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { Awareness } from 'y-protocols/awareness';
import { setup } from './helpers';
import { Workbook, styleId, cleanStyle } from '../src/model/workbook';
import { SheetsController } from '../src/ui/controller';
import { seriesFor } from '../src/model/ops';
import { encodeRefs, decodeRefs } from '../src/model/formula';

const R = (r0: number, c0: number, r1 = r0, c1 = c0) => ({ r0, c0, r1, c1 });

describe('workbook structure', () => {
  it('creates one sheet with deterministic ids; concurrent init merges', () => {
    const a = new Y.Doc(), b = new Y.Doc();
    new Workbook(a).ensureInit();
    new Workbook(b).ensureInit();
    Y.applyUpdate(a, Y.encodeStateAsUpdate(b));
    const wb = new Workbook(a);
    expect(wb.sheetIds()).toEqual(['s1']);
    expect(wb.rowCount('s1')).toBe(1000);
    expect(wb.colCount('s1')).toBe(26);
  });
  it('interns styles by content', () => {
    expect(styleId(cleanStyle({ font: { b: true }, fill: '#fff' }))).toBe(styleId(cleanStyle({ fill: '#fff', font: { b: true, i: false } })));
    const s = setup();
    s.ops.applyStyle(s.sid(), R(0, 0, 9, 0), { font: { b: true } }, 'u');
    expect(s.wb.styles.size).toBe(1);
  });
  it('encodes references as ids and decodes them at the current positions', () => {
    const s = setup();
    const ctx = s.wb.idContext(s.sid());
    const enc = encodeRefs('=SUM(A1:B3)+$C$4+A:A+2:3', ctx);
    expect(enc).not.toContain('A1');
    expect(decodeRefs(enc, ctx)).toBe('=SUM(A1:B3)+$C$4+A:A+2:3');
  });
});

describe('editing operations', () => {
  it('row insert moves formulas, delete shrinks ranges like Excel', () => {
    const s = setup();
    for (let i = 1; i <= 5; i++) s.set(`A${i}`, String(i));
    s.set('A6', '=SUMME(A1:A5)');
    s.ops.insertRows(s.sid(), 2, 2, 'u');
    expect(s.text('A8')).toBe('=SUMME(A1:A7)');
    expect(s.shown('A8')).toBe('15');
    s.ops.deleteRows(s.sid(), 6, 1, 'u'); // last row of the range (old A5)
    expect(s.text('A7')).toBe('=SUMME(A1:A6)');
    expect(s.shown('A7')).toBe('10');
    s.ops.deleteRows(s.sid(), 0, 1, 'u'); // first row
    expect(s.text('A6')).toBe('=SUMME(A1:A5)');
    expect(s.shown('A6')).toBe('9');
  });
  it('column insert and delete', () => {
    const s = setup();
    s.set('A1', '2'); s.set('B1', '3'); s.set('C1', '=A1*B1');
    s.ops.insertCols(s.sid(), 1, 1, 'u');
    expect(s.text('D1')).toBe('=A1*C1');
    expect(s.shown('D1')).toBe('6');
    s.ops.deleteCols(s.sid(), 0, 1, 'u');
    expect(s.text('C1')).toBe('=#BEZUG!*B1');
  });
  it('merges, unmerges and keeps merges through row deletes', () => {
    const s = setup();
    s.set('A1', 'Titel'); s.set('B1', 'weg');
    s.ops.merge(s.sid(), R(0, 0, 1, 2), 'u');
    expect(s.shown('B1')).toBe('');
    expect(s.ops.mergedAreas(s.sid())).toEqual([R(0, 0, 1, 2)]);
    s.ops.deleteRows(s.sid(), 1, 1, 'u');
    expect(s.ops.mergedAreas(s.sid())).toEqual([R(0, 0, 0, 2)]);
    s.ops.unmerge(s.sid(), R(0, 0), 'u');
    expect(s.ops.mergedAreas(s.sid())).toEqual([]);
  });
  it('sheets: add, rename (formulas follow), move, delete', () => {
    const s = setup();
    const k = s.ops.addSheet('Kosten', 'u');
    s.ops.setCellInput(k, 0, 0, '42', 'u');
    s.set('A1', '=Kosten!A1*2');
    expect(s.shown('A1')).toBe('84');
    expect(s.ops.renameSheet(k, 'Ausgaben 2027', 'u')).toBe(true);
    expect(s.text('A1')).toBe("='Ausgaben 2027'!A1*2");
    expect(s.shown('A1')).toBe('84');
    expect(s.ops.renameSheet(k, 'Tabelle1', 'u')).toBe(false);
    s.ops.moveSheet(k, 0, 'u');
    expect(s.wb.sheetIds()[0]).toBe(k);
    s.ops.deleteSheet(k, 'u');
    expect(s.wb.sheetIds()).toEqual(['s1']);
    expect(s.shown('A1')).toBe('#BEZUG!');
  });
  it('fill: number series, text counters, months, dates, formulas', () => {
    expect(seriesFor([1, 3])!(4)).toBe(9);
    expect(seriesFor(['Posten 1'])!(2)).toBe('Posten 3');
    expect(seriesFor(['Jan', 'Feb'])!(13)).toBe('Feb');
    expect(seriesFor(['Montag'])!(1)).toBe('Dienstag');
    expect(seriesFor([5])).toBeNull();
    const s = setup();
    s.set('A1', '24.12.2026');
    s.ops.fill(s.sid(), R(0, 0), R(0, 0, 3, 0), 'u');
    expect(s.shown('A4')).toBe('27.12.2026');
    s.set('B1', '1'); s.set('B2', '2'); s.set('C1', '=B1*10');
    s.ops.fill(s.sid(), R(0, 1, 1, 1), R(0, 1, 4, 1), 'u');
    s.ops.fill(s.sid(), R(0, 2), R(0, 2, 4, 2), 'u');
    expect(s.shown('B5')).toBe('5');
    expect(s.text('C5')).toBe('=B5*10');
    expect(s.shown('C5')).toBe('50');
    // upwards
    s.set('D5', '10'); s.set('D6', '20');
    s.ops.fill(s.sid(), R(4, 3, 5, 3), R(2, 3, 5, 3), 'u');
    expect(s.shown('D3')).toBe('-10');
  });
  it('copy and paste shift relative references; cut moves', () => {
    const s = setup();
    s.set('A1', '1'); s.set('B1', '=A1+1'); s.set('A2', '5');
    const clip = s.ops.copy(s.sid(), R(0, 1));
    s.ops.paste(s.sid(), 1, 1, clip, 'u');
    expect(s.text('B2')).toBe('=A2+1');
    expect(s.shown('B2')).toBe('6');
    const cut = s.ops.copy(s.sid(), R(1, 0), true);
    s.ops.paste(s.sid(), 5, 5, cut, 'u');
    expect(s.shown('A2')).toBe('');
    expect(s.shown('F6')).toBe('5');
    // paste into a bigger target repeats the clip
    s.ops.paste(s.sid(), 10, 0, s.ops.copy(s.sid(), R(0, 0)), 'u', { target: R(10, 0, 12, 1) });
    expect(s.shown('B13')).toBe('1');
  });
  it('sort keeps the header and moves formulas with their rows', () => {
    const s = setup();
    s.ops.setCells(s.sid(), 0, 0, [['Name', 'Wert', 'Doppelt'], ['b', 2, '=B2*2'], ['c', 3, '=B3*2'], ['a', 1, '=B4*2'], [null, null, null]], 'u', 'en');
    s.ops.sort(s.sid(), R(0, 0, 3, 2), [{ col: 0, asc: true }], true, 'u');
    expect([s.shown('A2'), s.shown('A3'), s.shown('A4')]).toEqual(['a', 'b', 'c']);
    expect(s.text('C2')).toBe('=B2*2');
    expect(s.shown('C2')).toBe('2');
    s.ops.sort(s.sid(), R(0, 0, 3, 2), [{ col: 1, asc: false }], true, 'u');
    expect(s.shown('A2')).toBe('c');
    expect(s.shown('A1')).toBe('Name');
  });
  it('filter hides rows by value and by condition', () => {
    const s = setup();
    s.ops.setCells(s.sid(), 0, 0, [['Stadt', 'Umsatz'], ['Kiel', 10], ['Bonn', 50], ['Kiel', 30]], 'u', 'en');
    s.ops.setFilter(s.sid(), R(0, 0, 3, 1), 'u');
    s.ops.setFilterCriteria(s.sid(), 0, { hidden: ['Bonn'] }, 'u');
    expect([...s.ops.filteredRows(s.sid())]).toEqual([2]);
    s.ops.setFilterCriteria(s.sid(), 1, { op: 'gt', value: 20 }, 'u');
    expect([...s.ops.filteredRows(s.sid())].sort()).toEqual([1, 2]);
    expect(s.ops.filterValues(s.sid(), 0)).toEqual(['Bonn', 'Kiel']);
  });
  it('find and replace', () => {
    const s = setup();
    s.set('A1', 'Apfel'); s.set('A2', 'apfelsaft'); s.set('A3', '=LÄNGE("Apfel")');
    expect(s.ops.find('apfel').length).toBe(2);
    expect(s.ops.find('apfel', { matchCase: true }).length).toBe(1);
    expect(s.ops.replace('Apfel', 'Birne', 'u', { matchCase: true })).toBe(2);
    expect(s.shown('A1')).toBe('Birne');
    expect(s.text('A3')).toBe('=LÄNGE("Birne")');
  });
  it('conditional formats and data validation', async () => {
    const s = setup();
    s.ops.setCells(s.sid(), 0, 0, [[1], [5], [10]], 'u', 'en');
    s.ops.addConditionalFormat(s.sid(), R(0, 0, 2, 0), { kind: 'scale', min: '#ff0000', max: '#00ff00' } as never, 'u');
    s.ops.addConditionalFormat(s.sid(), R(0, 0, 2, 0), { kind: 'cellIs', op: 'gt', a: 4, style: { font: { b: true } } } as never, 'u');
    const { CfEvaluator } = await import('../src/ui/cf');
    const cf = new CfEvaluator(s.wb, s.engine);
    expect(cf.effect(s.sid(), 0, 0)?.fill).toBe('#ff0000');
    expect(cf.effect(s.sid(), 2, 0)?.fill).toBe('#00ff00');
    expect(cf.effect(s.sid(), 1, 0)?.bold).toBe(true);
    expect(cf.effect(s.sid(), 0, 0)?.bold).toBeUndefined();
    s.ops.addValidation(s.sid(), R(0, 1, 5, 1), { kind: 'list', items: ['Ja', 'Nein'], strict: true }, 'u');
    expect(s.ops.checkValidation(s.sid(), 2, 1, 'Ja')).toBeNull();
    expect(s.ops.checkValidation(s.sid(), 2, 1, 'Vielleicht')).toContain('Ungültiger Wert');
    s.ops.addValidation(s.sid(), R(0, 2, 5, 2), { kind: 'number', min: 0, max: 100, strict: true }, 'u');
    expect(s.ops.checkValidation(s.sid(), 0, 2, '150')).toContain('höchstens');
  });
  it('named ranges', () => {
    const s = setup();
    s.ops.setCells(s.sid(), 0, 0, [[1], [2], [3]], 'u', 'en');
    expect(s.ops.defineName('Werte', 'A1:A3', s.sid(), 'u')).toBe(true);
    s.set('B1', '=SUMME(Werte)');
    expect(s.shown('B1')).toBe('6');
    s.ops.insertRows(s.sid(), 1, 1, 'u');
    s.set('A2', '10');
    expect(s.shown('B1')).toBe('16');
  });
  it('hides, sizes and freezes', () => {
    const s = setup();
    s.ops.hide(s.sid(), 'row', 2, 3, true, 'u');
    s.ops.setSize(s.sid(), 'col', 0, 0, 150, 'u');
    s.ops.freeze(s.sid(), 1, 2, 'u');
    expect(s.wb.hiddenRows(s.sid()).size).toBe(2);
    expect(s.wb.colWidth(s.sid(), 0)).toBe(150);
    expect(s.wb.meta(s.sid()).get('frozenCols')).toBe(2);
  });
  it('grows the grid to 100k rows x 1k columns', () => {
    const s = setup();
    s.ops.growGrid(s.sid(), 100_000, 1_000, 'u');
    expect(s.wb.rowCount(s.sid())).toBe(100_000);
    expect(s.wb.colCount(s.sid())).toBe(1_000);
    s.set('ALL100000', '7');
    expect(s.shown('ALL100000')).toBe('7');
  });
});

describe('controller: undo per user, commands, status', () => {
  const make = (doc: Y.Doc, name: string) => new SheetsController(doc, new Awareness(doc), { id: name, name, color: '#000000' });
  it('undo only removes the own changes', () => {
    const a = new Y.Doc(), b = new Y.Doc();
    a.on('update', (u: Uint8Array, o: unknown) => { if (o !== 'n') Y.applyUpdate(b, u, 'n'); });
    b.on('update', (u: Uint8Array, o: unknown) => { if (o !== 'n') Y.applyUpdate(a, u, 'n'); });
    const ca = make(a, 'anna'), cb = make(b, 'jonas');
    ca.run('setCell', { row: 0, col: 0, text: 'Anna' });
    cb.run('setCell', { row: 0, col: 1, text: 'Jonas' });
    ca.run('undo');
    expect(cb.engine.formatted(cb.sid, 0, 0)).toBe('');
    expect(cb.engine.formatted(cb.sid, 0, 1)).toBe('Jonas');
    ca.run('redo');
    expect(cb.engine.formatted(cb.sid, 0, 0)).toBe('Anna');
    // an AI tool call is one undo step for the user who ran it
    return ca.toolset.execute('sheet_set_cells', { range: 'C1', values: [[1, 2, 3], [4, 5, 6]] }).then(() => {
      expect(ca.engine.formatted(ca.sid, 1, 4)).toBe('6');
      ca.run('undo');
      expect(ca.engine.formatted(ca.sid, 1, 4)).toBe('');
      expect(ca.engine.formatted(ca.sid, 0, 0)).toBe('Anna');
    });
  });
  it('runs ribbon commands and reports state and status', () => {
    const c = make(new Y.Doc(), 'anna');
    c.run('setCell', { row: 0, col: 0, text: '10' });
    c.run('setCell', { row: 1, col: 0, text: '20' });
    c.run('select', { range: 'A1:A2' });
    c.run('bold');
    c.run('formatCurrency');
    expect(c.getState()).toMatchObject({ bold: true, numberFormat: '#,##0.00 "€"', selection: 'A1:A2' });
    expect(c.getStatus()).toMatchObject({ sum: 30, count: 2, average: 15, mode: 'Bereit' });
    expect(String(c.getStatus().text)).toBe('Mittelwert: 15 € · Anzahl: 2 · Summe: 30 €');
    expect(() => c.run('gibtsNicht')).toThrow('Unbekannter Befehl');
    c.run('select', { range: 'A3' });
    c.run('autoSum');
    expect(c.edit?.text).toBe('=SUMME(A1:A2)');
    c.commitEdit('none');
    expect(c.engine.formatted(c.sid, 2, 0)).toBe('30');
  });
  it('read-only view refuses changes', () => {
    const c = new SheetsController(new Y.Doc(), new Awareness(new Y.Doc()), { id: 'v', name: 'v', color: '#000' }, true);
    expect(() => c.run('bold')).toThrow('Nur Lesen');
    c.beginEdit('enter', 'x');
    expect(c.edit).toBeNull();
  });
});

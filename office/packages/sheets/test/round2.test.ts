import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { pair, setup } from './helpers';
import { normalizeUrl, splitText } from '../src/model/ops';

const ANNA = { id: 'anna', name: 'Anna Berg', color: '#0f766e' };
const JONAS = { id: 'jonas', name: 'Jonas Keller', color: '#c2410c' };

describe('comments', () => {
  it('thread with replies, mentions, resolve and reopen', () => {
    const s = setup();
    const id = s.ops.addComment(s.sid(), 2, 1, ANNA, 'Stimmt die Zahl, @Jonas Keller?', 'u', { known: ['Jonas Keller'] });
    s.ops.replyComment(id, JONAS, 'Ja, geprüft.', 'u');
    let t = s.ops.listComments()[0];
    expect(t.quote).toBe('Tabelle1!B3');
    expect(t.mentions).toEqual(['Jonas Keller']);
    expect(t.replies.map((r) => r.text)).toEqual(['Ja, geprüft.']);
    s.ops.setCommentResolved(id, true, 'Anna Berg', 'u');
    expect(s.ops.listComments()[0].resolved).toBe(true);
    s.ops.replyComment(id, JONAS, 'Noch eine Frage', 'u');
    t = s.ops.listComments()[0];
    expect(t.resolved).toBe(false);
    expect(t.replies).toHaveLength(2);
    s.ops.deleteComment(id, 'u');
    expect(s.ops.listComments()).toEqual([]);
    expect(s.wb.replies(s.sid()).size).toBe(0);
  });

  it('anchors follow row inserts and sorts, die with deleted rows', () => {
    const s = setup();
    ['30', '10', '20'].forEach((v, i) => s.set('A' + (i + 1), v));
    s.ops.addComment(s.sid(), 0, 0, ANNA, 'an der 30', 'u');
    s.ops.insertRows(s.sid(), 0, 2, 'u');
    expect(s.ops.listComments()[0].quote).toBe('Tabelle1!A3');
    s.ops.sort(s.sid(), { r0: 2, c0: 0, r1: 4, c1: 0 }, [{ col: 0, asc: true }], false, 'u');
    expect(s.shown('A5')).toBe('30');
    expect(s.ops.listComments()[0].quote).toBe('Tabelle1!A5');
    s.ops.deleteRows(s.sid(), 4, 1, 'u');
    expect(s.ops.listComments()).toEqual([]);
  });

  it('concurrent: comment added while another user inserts rows above lands on the same cell', () => {
    const { a, b } = pair();
    const A = setup(a);
    const B = setup(b);
    A.set('A5', 'Ziel');
    // offline: both act on the same state
    const ua: Uint8Array[] = [], ub: Uint8Array[] = [];
    const da = new Y.Doc(), db = new Y.Doc();
    Y.applyUpdate(da, Y.encodeStateAsUpdate(a));
    Y.applyUpdate(db, Y.encodeStateAsUpdate(b));
    const X = setup(da), Z = setup(db);
    da.on('update', (u: Uint8Array) => ua.push(u));
    db.on('update', (u: Uint8Array) => ub.push(u));
    X.ops.insertRows(X.sid(), 0, 3, 'x');
    Z.ops.addComment(Z.sid(), 4, 0, JONAS, 'Bitte prüfen', 'z');
    Z.ops.replyComment(Z.ops.listComments()[0].id, JONAS, 'erste Antwort', 'z');
    ua.forEach((u) => Y.applyUpdate(db, u));
    ub.forEach((u) => Y.applyUpdate(da, u));
    for (const S of [X, Z]) {
      const t = S.ops.listComments()[0];
      expect(t.quote).toBe('Tabelle1!A8');
      expect(S.shown('A8')).toBe('Ziel');
      expect(t.replies).toHaveLength(1);
    }
    void B;
  });

  it('concurrent replies and resolve never lose each other', () => {
    const da = new Y.Doc();
    const A = setup(da);
    const id = A.ops.addComment(A.sid(), 0, 0, ANNA, 'Frage', 'u');
    const db = new Y.Doc();
    Y.applyUpdate(db, Y.encodeStateAsUpdate(da));
    const B = setup(db);
    const sa = Y.encodeStateVector(da), sb = Y.encodeStateVector(db);
    A.ops.replyComment(id, ANNA, 'von Anna', 'u');
    B.ops.replyComment(id, JONAS, 'von Jonas', 'u');
    B.ops.setCommentResolved(id, true, 'Jonas', 'u');
    Y.applyUpdate(db, Y.encodeStateAsUpdate(da, sb));
    Y.applyUpdate(da, Y.encodeStateAsUpdate(db, sa));
    for (const S of [A, B]) {
      const t = S.ops.listComments()[0];
      expect(t.replies.map((r) => r.text).sort()).toEqual(['von Anna', 'von Jonas']);
    }
    expect(A.ops.listComments()[0].resolved).toBe(B.ops.listComments()[0].resolved);
  });

  it('concurrent sort and comment: the comment stays on a valid cell of the sheet', () => {
    const da = new Y.Doc();
    const A = setup(da);
    ['3', '1', '2'].forEach((v, i) => A.set('A' + (i + 1), v));
    const db = new Y.Doc();
    Y.applyUpdate(db, Y.encodeStateAsUpdate(da));
    const B = setup(db);
    const sa = Y.encodeStateVector(da), sb = Y.encodeStateVector(db);
    const id = A.ops.addComment(A.sid(), 0, 0, ANNA, 'an der 3', 'u');
    A.ops.sort(A.sid(), { r0: 0, c0: 0, r1: 2, c1: 0 }, [{ col: 0, asc: true }], false, 'u');
    expect(A.ops.listComments()[0].quote).toBe('Tabelle1!A3');
    B.ops.insertRows(B.sid(), 0, 1, 'u');
    Y.applyUpdate(db, Y.encodeStateAsUpdate(da, sb));
    Y.applyUpdate(da, Y.encodeStateAsUpdate(db, sa));
    for (const S of [A, B]) {
      const t = S.ops.listComments().find((c) => c.id === id)!;
      expect(t.quote).toBe('Tabelle1!A4');
      expect(S.shown('A4')).toBe('3');
    }
  });

  it('cut and paste moves a comment, a note and a link', () => {
    const s = setup();
    s.set('B2', 'x');
    s.ops.addComment(s.sid(), 1, 1, ANNA, 'Kommentar', 'u');
    s.ops.setNote(s.sid(), 1, 1, 'Notiz', ANNA, 'u');
    s.ops.setLink(s.sid(), { r0: 1, c0: 1, r1: 1, c1: 1 }, 'example.org', 'u');
    const clip = s.ops.copy(s.sid(), { r0: 1, c0: 1, r1: 1, c1: 1 }, true);
    s.ops.paste(s.sid(), 5, 3, clip, 'u');
    expect(s.ops.listComments()[0].quote).toBe('Tabelle1!D6');
    expect(s.ops.noteAt(s.sid(), 5, 3)?.text).toBe('Notiz');
    expect(s.ops.linkAt(s.sid(), 5, 3)).toBe('https://example.org');
    expect(s.ops.noteAt(s.sid(), 1, 1)).toBeUndefined();
  });
});

describe('cut + paste moves references', () => {
  it('formulas that point at the cut cells follow them', () => {
    const s = setup();
    s.set('A1', '5'); s.set('A2', '7');
    s.set('C1', '=A1*2'); s.set('C2', '=SUMME(A1:A2)'); s.set('C3', '=A1+A3');
    const clip = s.ops.copy(s.sid(), { r0: 0, c0: 0, r1: 1, c1: 0 }, true);
    s.ops.paste(s.sid(), 4, 4, clip, 'u');
    expect(s.text('C1')).toBe('=E5*2');
    expect(s.text('C2')).toBe('=SUMME(E5:E6)');
    expect(s.text('C3')).toBe('=E5+A3');
    expect(s.shown('C2')).toBe('12');
    expect(s.shown('A1')).toBe('');
  });
  it('formulas on other sheets and named ranges follow too, copy does not move', () => {
    const s = setup();
    s.set('A1', '3');
    const other = s.ops.addSheet('Zwei', 'u');
    s.ops.setCellInput(other, 0, 0, '=Tabelle1!A1+1', 'u');
    s.ops.defineName('Basis', 'Tabelle1!$A$1', s.sid(), 'u');
    s.set('B1', '=Basis*10');
    const copy = s.ops.copy(s.sid(), { r0: 0, c0: 0, r1: 0, c1: 0 });
    s.ops.paste(s.sid(), 9, 0, copy, 'u');
    expect(s.ops.editText(other, 0, 0)).toBe('=Tabelle1!A1+1');
    const cut = s.ops.copy(s.sid(), { r0: 0, c0: 0, r1: 0, c1: 0 }, true);
    s.ops.paste(s.sid(), 2, 2, cut, 'u');
    expect(s.ops.editText(other, 0, 0)).toBe('=Tabelle1!C3+1');
    expect(s.engine.formatted(other, 0, 0)).toBe('4');
    expect(s.shown('B1')).toBe('30');
  });
});

describe('notes, links', () => {
  it('notes per cell, removed with empty text', () => {
    const s = setup();
    s.ops.setNote(s.sid(), 0, 0, 'Hinweis', ANNA, 'u');
    expect(s.ops.noteAt(s.sid(), 0, 0)?.author).toBe('Anna Berg');
    s.ops.setNote(s.sid(), 0, 0, '', ANNA, 'u');
    expect(s.ops.noteAt(s.sid(), 0, 0)).toBeUndefined();
  });
  it('links accept only safe targets', () => {
    expect(normalizeUrl('javascript:alert(1)')).toBeNull();
    expect(normalizeUrl('www.chuk.chat')).toBe('https://www.chuk.chat');
    expect(normalizeUrl('a@b.de')).toBe('mailto:a@b.de');
    expect(normalizeUrl('#Blatt!A1')).toBe('#Blatt!A1');
    const s = setup();
    s.ops.setLink(s.sid(), { r0: 0, c0: 0, r1: 0, c1: 0 }, 'https://chuk.chat', 'u', 'Chuk');
    expect(s.shown('A1')).toBe('Chuk');
    expect(() => s.ops.setLink(s.sid(), { r0: 0, c0: 0, r1: 0, c1: 0 }, 'javascript:x', 'u')).toThrow(/Ungültige Adresse/);
  });
});

describe('pivot tables', () => {
  function data() {
    const s = setup();
    s.ops.setCells(s.sid(), 0, 0, [
      ['Region', 'Produkt', 'Umsatz'],
      ['Nord', 'A', 100], ['Süd', 'A', 50], ['Nord', 'B', 30], ['Süd', 'B', 20], ['Nord', 'A', 10],
    ], 'u', 'en');
    return s;
  }
  it('rows, columns, sum, totals; recalculated when the source changes', () => {
    const s = data();
    const id = s.ops.addPivot(s.sid(), { sourceSid: s.sid(), range: { r0: 0, c0: 0, r1: 5, c1: 2 }, at: { row: 0, col: 5 }, rows: [0], cols: [1], values: [{ col: 2, agg: 'sum' }] }, 'u');
    expect([s.shown('F1'), s.shown('G1'), s.shown('H1'), s.shown('I1')]).toEqual(['Region', 'A', 'B', 'Gesamtergebnis']);
    expect([s.shown('F2'), s.shown('G2'), s.shown('H2'), s.shown('I2')]).toEqual(['Nord', '110', '30', '140']);
    expect([s.shown('F3'), s.shown('G3'), s.shown('I3')]).toEqual(['Süd', '50', '70']);
    expect([s.shown('F4'), s.shown('I4')]).toEqual(['Gesamtergebnis', '210']);
    s.set('C2', '200');
    expect(s.shown('I4')).toBe('310');
    // a formula reads the pivot output
    s.set('K1', '=I4*2');
    expect(s.shown('K1')).toBe('620');
    expect(s.ops.pivotAt(s.sid(), 1, 6)?.id).toBe(id);
  });
  it('count and average, filter hides a region; blocked by a value', () => {
    const s = data();
    const id = s.ops.addPivot(s.sid(), { sourceSid: s.sid(), range: { r0: 0, c0: 0, r1: 5, c1: 2 }, at: { row: 8, col: 0 }, rows: [1], cols: [], values: [{ col: 2, agg: 'count' }, { col: 2, agg: 'average' }], filters: [{ col: 0, hidden: ['Süd'] }] }, 'u');
    expect([s.shown('A9'), s.shown('B9'), s.shown('C9')]).toEqual(['Produkt', 'Anzahl von Umsatz', 'Mittelwert von Umsatz']);
    expect([s.shown('A10'), s.shown('B10'), s.shown('C10')]).toEqual(['A', '2', '55']);
    expect([s.shown('A11'), s.shown('B11'), s.shown('C11')]).toEqual(['B', '1', '30']);
    s.set('B11', 'im Weg');
    expect(s.shown('A9')).toBe('#ÜBERLAUF!');
    s.set('B11', '');
    expect(s.shown('A10')).toBe('A');
    s.ops.deletePivot(s.sid(), id, 'u');
    expect(s.shown('A10')).toBe('');
  });
});

describe('protection (client-side)', () => {
  it('a protected range allows only its editors; unlocked cells stay open on a protected sheet', () => {
    const s = setup();
    s.ops.addProtection(s.sid(), { r0: 0, c0: 0, r1: 1, c1: 1 }, { owner: 'anna', ownerName: 'Anna', editors: ['jonas'], editorNames: { jonas: 'Jonas' } }, 'u');
    expect(s.ops.canEditCell(s.sid(), 0, 0, 'anna').ok).toBe(true);
    expect(s.ops.canEditCell(s.sid(), 0, 0, 'jonas').ok).toBe(true);
    const r = s.ops.canEditCell(s.sid(), 1, 1, 'mia');
    expect(r.ok).toBe(false);
    expect(s.ops.editorsText(r.rule!)).toBe('Anna, Jonas');
    expect(s.ops.canEditCell(s.sid(), 5, 5, 'mia').ok).toBe(true);
    s.ops.addProtection(s.sid(), null, { owner: 'anna', ownerName: 'Anna', editors: [] }, 'u');
    s.ops.applyStyle(s.sid(), { r0: 9, c0: 0, r1: 9, c1: 0 }, { protection: { locked: false } }, 'u');
    expect(s.ops.canEditCell(s.sid(), 5, 5, 'mia').ok).toBe(false);
    expect(s.ops.canEditCell(s.sid(), 9, 0, 'mia').ok).toBe(true);
  });
});

describe('data tools', () => {
  it('remove duplicates keeps the first row of each key', () => {
    const s = setup();
    s.ops.setCells(s.sid(), 0, 0, [['Name', 'Ort'], ['Anna', 'Kiel'], ['Jonas', 'Bonn'], ['anna', 'Kiel'], ['Anna', 'Ulm'], ['Jonas', 'Bonn']], 'u', 'en');
    const r = s.ops.removeDuplicates(s.sid(), { r0: 0, c0: 0, r1: 5, c1: 1 }, [], true, 'u');
    expect(r).toEqual({ removed: 2, kept: 3 });
    expect([s.shown('A2'), s.shown('A3'), s.shown('A4'), s.shown('A5'), s.shown('B4')]).toEqual(['Anna', 'Jonas', 'Anna', '', 'Ulm']);
    const r2 = s.ops.removeDuplicates(s.sid(), { r0: 0, c0: 0, r1: 3, c1: 1 }, [0], true, 'u');
    expect(r2.removed).toBe(1);
  });
  it('text to columns with separators and quotes', () => {
    expect(splitText('a;"b;c";d', ';', false, true)).toEqual(['a', 'b;c', 'd']);
    expect(splitText('a  b', ' ', true, true)).toEqual(['a', 'b']);
    const s = setup();
    s.set('A1', 'Berg;Anna;1.234,5');
    s.set('A2', 'Keller;Jonas;7');
    expect(s.ops.textToColumns(s.sid(), { r0: 0, c0: 0, r1: 1, c1: 0 }, ';', 'u')).toBe(3);
    expect([s.shown('A1'), s.shown('B1'), s.raw('C1'), s.shown('B2')]).toEqual(['Berg', 'Anna', 1234.5, 'Jonas']);
  });
  it('fill series: linear, growth, months, stop value', () => {
    const s = setup();
    s.set('A1', '1');
    s.ops.fillSeries(s.sid(), { r0: 0, c0: 0, r1: 4, c1: 0 }, { step: 2 }, 'u');
    expect(s.raw('A5')).toBe(9);
    s.set('B1', '3');
    s.ops.fillSeries(s.sid(), { r0: 0, c0: 1, r1: 3, c1: 1 }, { type: 'growth', step: 2 }, 'u');
    expect(s.raw('B4')).toBe(24);
    s.set('C1', '31.01.2027');
    s.ops.fillSeries(s.sid(), { r0: 0, c0: 2, r1: 2, c1: 2 }, { type: 'date', unit: 'month', step: 1 }, 'u');
    expect(s.shown('C2')).toBe('03.03.2027');
    s.set('D1', '10');
    expect(s.ops.fillSeries(s.sid(), { r0: 0, c0: 3, r1: 9, c1: 3 }, { step: 10, stop: 35 }, 'u')).toBe(2);
  });
  it('groups nest and collapse; delete adjusts', () => {
    const s = setup();
    s.ops.group(s.sid(), 'row', 1, 5, 'u');
    const inner = s.ops.group(s.sid(), 'row', 2, 3, 'u');
    const g = s.ops.groupList(s.sid(), 'row');
    expect(g.map((x) => [x.r0, x.r1, x.level])).toEqual([[1, 5, 1], [2, 3, 2]]);
    s.ops.setGroupCollapsed(s.sid(), inner, true, 'u');
    expect([...s.ops.collapsedLines(s.sid(), 'row')]).toEqual([2, 3]);
    s.ops.deleteRows(s.sid(), 2, 2, 'u');
    expect(s.ops.groupList(s.sid(), 'row').map((x) => [x.r0, x.r1])).toEqual([[1, 3]]);
  });
  it('banding: header and alternating fills', () => {
    const s = setup();
    s.ops.addBanding(s.sid(), { r0: 0, c0: 0, r1: 4, c1: 2 }, { header: '#111111', odd: '#ffffff', even: '#eeeeee' }, 'u');
    expect([0, 1, 2, 3].map((r) => s.ops.bandFill(s.sid(), r, 1))).toEqual(['#111111', '#ffffff', '#eeeeee', '#ffffff']);
    expect(s.ops.bandFill(s.sid(), 6, 1)).toBeUndefined();
  });
  it('validation kinds: whole, date, text length, checkbox, custom (marks)', () => {
    const s = setup();
    const r = (a: number) => ({ r0: a, c0: 0, r1: a, c1: 0 });
    s.ops.addValidation(s.sid(), r(0), { kind: 'whole', min: 1, max: 10, strict: true }, 'u');
    expect(s.ops.checkValidation(s.sid(), 0, 0, '2,5')).toBe('Bitte eine ganze Zahl eingeben.');
    expect(s.ops.checkValidation(s.sid(), 0, 0, '11')).toBe('Die Zahl darf höchstens 10 sein.');
    expect(s.ops.checkValidation(s.sid(), 0, 0, '7')).toBeNull();
    s.ops.addValidation(s.sid(), r(1), { kind: 'date', op: 'ge', min: 46388, strict: true }, 'u');
    expect(s.ops.checkValidation(s.sid(), 1, 0, '31.12.2026')).toBe('Der Wert muss mindestens 01.01.2027 sein.');
    s.ops.addValidation(s.sid(), r(2), { kind: 'textLength', op: 'le', min: 3, strict: true }, 'u');
    expect(s.ops.checkValidation(s.sid(), 2, 0, 'abcd')).toBe('Die Textlänge muss höchstens 3 sein.');
    s.ops.insertCheckboxes(s.sid(), { r0: 3, c0: 0, r1: 4, c1: 0 }, 'u');
    expect(s.raw('A4')).toBe(false);
    s.ops.toggleCheckbox(s.sid(), 3, 0, 'u');
    expect(s.raw('A4')).toBe(true);
    s.set('B6', '5');
    s.ops.addValidation(s.sid(), { r0: 5, c0: 1, r1: 6, c1: 1 }, { kind: 'custom', formula: '=B6>3', strict: false }, 'u');
    s.set('B7', '1');
    expect(s.ops.isInvalid(s.sid(), 5, 1)).toBe(false);
    expect(s.ops.isInvalid(s.sid(), 6, 1)).toBe(true);
  });
  it('duplicate sheet copies formulas, formats and rules; hide sheet keeps one visible', () => {
    const s = setup();
    s.set('A1', '2'); s.set('B1', '=A1*3');
    s.ops.applyStyle(s.sid(), { r0: 0, c0: 1, r1: 0, c1: 1 }, { font: { b: true } }, 'u');
    const n = s.ops.duplicateSheet(s.sid(), 'u');
    expect(s.wb.sheetName(n)).toBe('Tabelle1 (Kopie)');
    expect(s.engine.formatted(n, 0, 1)).toBe('6');
    expect(s.wb.getStyle(n, 0, 1).font?.b).toBe(true);
    expect(s.ops.setSheetHidden(n, true, 'u')).toBe(true);
    expect(s.ops.setSheetHidden(s.sid(), true, 'u')).toBe(false);
  });
});

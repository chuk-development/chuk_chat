/** Round 2: the app's command ids on the controller (Node, no worker). */
import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { Awareness } from 'y-protocols/awareness';
import { SheetsController } from '../src/ui/controller';
import { printLayout, printHtml } from '../src/ui/print';
import type { BlobStore } from '../src/model/types';

const ANNA = { id: 'anna', name: 'Anna Berg', color: '#0f766e' };
const JONAS = { id: 'jonas', name: 'Jonas Keller', color: '#c2410c' };

function make(opts: { doc?: Y.Doc; user?: typeof ANNA; readOnly?: boolean; commentOnly?: boolean; blobs?: BlobStore } = {}) {
  const doc = opts.doc ?? new Y.Doc();
  const ctl = new SheetsController(doc, new Awareness(doc), opts.user ?? ANNA, !!opts.readOnly || !!opts.commentOnly, { worker: false, commentOnly: opts.commentOnly, blobs: opts.blobs });
  const put = (rows: (string | number | null)[][]) => ctl.ops.setCells(ctl.sid, 0, 0, rows, ctl.origin, 'en');
  const shown = (a1: string) => { ctl.run('select', { range: a1 }); return ctl.engine.formatted(ctl.sid, ctl.sel.active.row, ctl.sel.active.col); };
  return { ctl, doc, put, shown, st: () => ctl.getState() };
}

describe('app command ids', () => {
  it('view: zoom, gridlines, headings, formula bar, show formulas, page view', () => {
    const { ctl, st } = make();
    ctl.run('view.zoom', { value: 150 });
    expect(st().zoom).toBe(150);
    expect(ctl.layout().cols.size(0)).toBe(150);
    ctl.run('view.zoomOut');
    expect(st().zoom).toBe(125);
    ctl.run('view.zoom100');
    ctl.run('view.gridlines');
    expect(st().gridlines).toBe(false);
    ctl.run('view.headings', { value: false });
    expect([st().headings, ctl.headerWidth(), ctl.headH()]).toEqual([false, 0, 0]);
    ctl.run('view.formulaBar');
    expect(st().formulaBar).toBe(false);
    ctl.run('formula.showFormulas');
    expect(st().showFormulas).toBe(true);
    ctl.run('view.mode', { value: 'page' });
    expect(st().viewMode).toBe('page');
    ctl.run('view.freeze', { value: 'topRow' });
    expect(st().frozenRows).toBe(1);
    ctl.run('view.split', { value: 'none' });
    expect(st().frozenRows).toBe(0);
  });

  it('dialogs open for commands without arguments', () => {
    const { ctl } = make();
    for (const [cmd, kind] of [['insert.function', 'function'], ['formula.math', 'function'], ['cells.format', 'formatCells'], ['formula.nameManager', 'names'], ['style.conditional', 'cf'], ['data.validation', 'validation'], ['insert.pivot', 'pivot'], ['data.sort', 'sort'], ['data.textToColumns', 'textToColumns'], ['data.removeDuplicates', 'removeDuplicates'], ['review.protectRange', 'protect'], ['insert.link', 'link'], ['insert.symbol', 'symbol'], ['page.setup', 'print'], ['insert.sparkline', 'sparkline'], ['style.cell', 'cellStyles']] as const) {
      ctl.run(cmd);
      expect(ctl.getState().dialog).toBe(kind);
      ctl.run('closeDialog');
    }
    ctl.run('formula.financial');
    expect(ctl.dialog).toEqual({ kind: 'function', category: 4 });
  });

  it('insert.function starts a German formula; formula category with a name inserts it', () => {
    const { ctl } = make();
    ctl.run('insert.function', { name: 'VLOOKUP' });
    expect(ctl.edit?.text).toBe('=SVERWEIS(');
    ctl.cancelEdit();
    ctl.run('formula.lookup', { name: 'XLOOKUP' });
    expect(ctl.edit?.text).toBe('=XVERWEIS(');
  });

  it('data tools with arguments: sort keys, text to columns, duplicates, validation, groups', () => {
    const { ctl, put, shown } = make();
    put([['Name', 'Wert'], ['b', 2], ['a', 1], ['b', 2], ['c;x', 3]]);
    ctl.run('select', { range: 'A1:B5' });
    ctl.run('data.sort', { keys: [{ col: 'A', asc: false }], header: true });
    expect([shown('A2'), shown('A5')]).toEqual(['c;x', 'a']);
    ctl.run('select', { range: 'A1:B5' });
    ctl.run('data.removeDuplicates', { cols: ['A', 'B'], header: true });
    expect(shown('A5')).toBe('');
    ctl.run('select', { range: 'A2' });
    ctl.run('data.textToColumns', { sep: ';' });
    expect([shown('A2'), shown('B2')]).toEqual(['c', 'x']);
    ctl.run('select', { range: 'D1:D3' });
    ctl.run('data.validation', { kind: 'whole', min: 1, max: 5 });
    expect(ctl.ops.checkValidation(ctl.sid, 0, 3, '9')).toBe('Die Zahl darf höchstens 5 sein.');
    ctl.run('select', { range: 'A2:A4' });
    ctl.run('data.group');
    expect(ctl.ops.groupList(ctl.sid, 'row')).toHaveLength(1);
    ctl.run('toggleGroup', { id: ctl.ops.groupList(ctl.sid, 'row')[0].id, collapsed: true });
    expect(ctl.layout().rows.size(2)).toBe(0);
    ctl.run('data.ungroup');
    expect(ctl.ops.groupList(ctl.sid, 'row')).toHaveLength(0);
  });

  it('insert: checkbox, dropdown chips, link, note, comment, sparkline, chart with combo and axis titles, pivot', () => {
    const { ctl, put, shown } = make();
    put([['Monat', 'Umsatz', 'Kosten'], ['Jan', 10, 7], ['Feb', 12, 8], ['Mär', 9, 9]]);
    ctl.run('select', { range: 'E1:E2' });
    ctl.run('insert.checkbox');
    ctl.run('select', { range: 'E1' });
    ctl.run('toggleCheckbox');
    expect(ctl.engine.raw(ctl.sid, 0, 4)).toBe(true);
    ctl.run('select', { range: 'F1:F3' });
    ctl.run('insert.dropdown', { items: ['Offen', 'Fertig'] });
    expect(ctl.ops.validationAt(ctl.sid, 1, 5)?.display).toBe('chip');
    ctl.run('select', { range: 'G1' });
    ctl.run('insert.link', { url: 'chuk.chat', text: 'Chuk' });
    expect([shown('G1'), ctl.getState().link]).toEqual(['Chuk', 'https://chuk.chat']);
    ctl.run('insert.note', { text: 'Hinweis' });
    expect(ctl.getState().note).toBe('Hinweis');
    ctl.run('insert.comment', { text: 'Bitte prüfen' });
    expect(ctl.getState().cellComments).toBe(1);
    ctl.run('select', { range: 'H2' });
    ctl.run('insert.sparkline', { range: 'B2:B4', type: 'column' });
    expect(ctl.ops.sparklineAt(ctl.sid, 1, 7)?.type).toBe('column');
    ctl.run('select', { range: 'A1:C4' });
    ctl.run('insert.chart', { type: 'combo', axisTitles: { x: 'Monat', y: 'Euro' }, secondary: [1] });
    const ch = [...ctl.wb.charts(ctl.sid).values()][0];
    expect([ch.type, ch.axisTitles?.y, ch.secondary]).toEqual(['combo', 'Euro', [1]]);
    ctl.run('insert.pivot', { source: 'A1:C4', target: 'J1', rows: ['A'], values: [{ col: 'B', agg: 'sum' }] });
    expect(shown('K5')).toBe('31');
    ctl.run('select', { range: 'K2' });
    expect(ctl.getState().pivot).toBeTruthy();
  });

  it('format: cell styles, alternating colours, format painter, paste formats and transpose', () => {
    const { ctl, put, shown } = make();
    put([['a', 'b'], [1, 2], [3, 4]]);
    ctl.run('select', { range: 'A1' });
    ctl.run('style.cell', { name: 'Gut' });
    expect(ctl.wb.getStyle(ctl.sid, 0, 0).fill).toBe('#C6EFCE');
    ctl.run('format.alternatingColors');
    expect(ctl.ops.bandFill(ctl.sid, 2, 1)).toBe('#F0FDF4');
    ctl.run('select', { range: 'A1:B2' });
    ctl.run('copy');
    ctl.run('select', { range: 'D1' });
    ctl.run('pasteTranspose');
    expect([shown('D1'), shown('E1'), shown('D2')]).toEqual(['a', '1', 'b']);
    ctl.run('select', { range: 'G1' });
    ctl.run('pasteFormats');
    expect(ctl.wb.getStyle(ctl.sid, 0, 6).fill).toBe('#C6EFCE');
    ctl.run('select', { range: 'A1' });
    ctl.run('format.painter');
    expect(ctl.getState().painter).toBe(true);
  });

  it('page layout state and print layout', () => {
    const { ctl, put, st } = make();
    put(Array.from({ length: 120 }, (_, i) => [i, 'Zeile ' + i, i * 2, null, null, null, null, null, null, i]));
    ctl.run('page.orientation', { value: 'landscape' });
    ctl.run('page.size', { value: 'A4' });
    ctl.run('page.margins', { value: 'narrow' });
    ctl.run('page.gridlines');
    ctl.run('page.headings', { value: true });
    expect([st().orientation, st().margins, st().printGridlines, st().printHeadings]).toEqual(['landscape', 'narrow', true, true]);
    let L = printLayout(ctl, ctl.sid)!;
    expect(L.pages.length).toBeGreaterThan(2);
    ctl.run('page.fit', { value: 'page' });
    L = printLayout(ctl, ctl.sid)!;
    expect(L.pages.length).toBe(1);
    expect(L.scale).toBeLessThan(1);
    ctl.run('select', { range: 'A1:C10' });
    ctl.run('page.printArea');
    ctl.run('page.fit', { value: 'none' });
    L = printLayout(ctl, ctl.sid)!;
    expect([L.area.r1, L.area.c1, L.pages.length]).toEqual([9, 2, 1]);
    ctl.run('page.printTitles', { rows: '1' });
    expect(printHtml(ctl, ctl.sid)).toContain('Seite 1 von 1');
  });

  it('protection: ranges and sheets stop others; the owner and editors may edit; workbook structure', () => {
    const doc = new Y.Doc();
    const a = make({ doc });
    a.put([['x']]);
    a.ctl.run('select', { range: 'A1:B2' });
    a.ctl.run('review.protectRange', { editors: [], description: 'Kopf' });
    const b = make({ doc, user: JONAS });
    b.ctl.run('select', { range: 'A1' });
    expect(() => b.ctl.run('bold')).toThrow(/Geschützter Bereich \(Kopf\). Bearbeiten dürfen: Anna Berg/);
    b.ctl.beginEdit('enter', '1');
    expect(b.ctl.edit).toBeNull();
    expect(() => b.ctl.pasteData('1\t2')).toThrow(/Geschützter Bereich/);
    b.ctl.fillTo({ r0: 0, c0: 0, r1: 3, c1: 0 });
    expect(b.ctl.ops.editText(b.ctl.sid, 3, 0)).toBe('');
    expect(b.ctl.getState().protectedBy).toContain('Anna Berg');
    b.ctl.run('select', { range: 'D4' });
    b.ctl.run('bold');
    a.ctl.run('review.protectSheet', { editors: ['jonas'], editorNames: { jonas: 'Jonas Keller' } });
    b.ctl.run('bold');
    expect(() => b.ctl.run('review.protectSheet')).toThrow(/Nur Anna Berg/);
    a.ctl.run('review.protectWorkbook');
    expect(() => b.ctl.run('addSheet')).toThrow(/Struktur der Arbeitsmappe ist geschützt/);
    a.ctl.run('addSheet');
  });

  it('comment-only (mode suggest) and view mode', () => {
    const doc = new Y.Doc();
    make({ doc }).put([['a']]);
    const c = make({ doc, user: JONAS, commentOnly: true });
    expect(c.st().mode).toBe('comment');
    c.ctl.run('select', { range: 'A1' });
    c.ctl.run('insert.comment', { text: 'Darf ich kommentieren?' });
    const id = c.ctl.ops.listComments()[0].id;
    c.ctl.run('replyComment', { id, text: 'Ja.' });
    c.ctl.run('resolveComment', { id });
    expect(() => c.ctl.run('setCell', { row: 0, col: 0, text: 'x' })).toThrow(/Nur Kommentieren/);
    expect(() => c.ctl.run('bold')).toThrow(/Nur Kommentieren/);
    const v = make({ doc, user: { id: 'mia', name: 'Mia', color: '#000' }, readOnly: true });
    expect(v.st().canComment).toBe(false);
    expect(() => v.ctl.run('insert.comment', { text: 'x' })).toThrow(/Nur Lesen/);
  });

  it('comments API (the app pane shape): add on an anchor, reply, resolve, remove, subscribe, follows row inserts', () => {
    const { ctl } = make();
    const api = ctl.api.comments!;
    let calls = 0;
    const off = api.subscribe(() => calls++);
    const id = api.add('Tabelle1!B3', 'Frage', ANNA);
    api.reply(id, 'Antwort', JONAS);
    expect(api.list()[0]).toMatchObject({ anchor: 'Tabelle1!B3', text: 'Frage', resolved: false, replies: [{ text: 'Antwort', author: { name: 'Jonas Keller' } }] });
    ctl.ops.insertRows(ctl.sid, 0, 1, ctl.origin);
    expect(api.list()[0].anchor).toBe('Tabelle1!B4');
    api.setResolved(id, true);
    expect(api.list()[0].resolved).toBe(true);
    api.focus!(id);
    expect([ctl.sel.active.row, ctl.sel.active.col, ctl.activeComment]).toEqual([3, 1, id]);
    api.remove(id);
    expect(api.list()).toEqual([]);
    expect(calls).toBeGreaterThan(3);
    off();
  });

  it('review.next/prevComment walk the open threads', () => {
    const { ctl } = make();
    ctl.run('select', { range: 'B2' }); ctl.run('insert.comment', { text: 'eins' });
    ctl.run('select', { range: 'D9' }); ctl.run('insert.comment', { text: 'zwei' });
    ctl.run('select', { range: 'A1' });
    ctl.run('review.nextComment');
    expect(ctl.getState().activeCell).toBe('B2');
    ctl.run('review.nextComment');
    expect(ctl.getState().activeCell).toBe('D9');
    ctl.run('review.prevComment');
    expect(ctl.getState().activeCell).toBe('B2');
  });

  it('moves the app stopgap comments (map officeComments) into the package model', () => {
    const doc = new Y.Doc();
    const { ctl } = make({ doc });
    doc.getMap('officeComments').set('t1', { id: 't1', anchor: 'Tabelle1!C5', author: JONAS, text: 'alt', createdAt: 1, resolved: true, replies: [{ id: 'r', author: ANNA, text: 're', createdAt: 2 }] });
    expect(ctl.migrateShellComments()).toBe(1);
    const t = ctl.ops.listComments()[0];
    expect([t.quote, t.text, t.resolved, t.replies[0].text]).toEqual(['Tabelle1!C5', 'alt', true, 're']);
    expect(doc.getMap('officeComments').size).toBe(0);
  });

  it('images go to the blob store when there is one, else data URLs', async () => {
    const stored = new Map<string, Uint8Array>();
    const blobs: BlobStore = {
      put: async (b) => { const ref = 'blob' + stored.size; stored.set(ref, b as Uint8Array); return ref; },
      url: async (r) => 'blob:' + r, get: async (r) => stored.get(r)!,
    };
    const a = make({ blobs });
    const id = await a.ctl.insertImage({ data: new Uint8Array([1, 2, 3]), mime: 'image/png', w: 50, h: 40 });
    expect(a.ctl.wb.images(a.ctl.sid).get(id)?.src).toBe('blob0');
    const b = make();
    const id2 = await b.ctl.insertImage({ data: new Uint8Array([1, 2, 3]), mime: 'image/png', w: 50, h: 40 });
    expect(b.ctl.wb.images(b.ctl.sid).get(id2)?.src).toBe('data:image/png;base64,AQID');
  });

  it('sheets: duplicate, hide, unhide; trace arrows; recalculation; cut + paste moves references', () => {
    const { ctl, put, shown } = make();
    put([[1, '=A1*2']]);
    ctl.run('sheet.duplicate');
    expect(ctl.getState().sheetName).toBe('Tabelle1 (Kopie)');
    ctl.run('sheet.hide');
    expect(ctl.visibleSheets()).toHaveLength(1);
    ctl.run('sheet.unhide', { sid: ctl.wb.sheetIds()[1] });
    ctl.run('setActiveSheet', { sid: ctl.wb.sheetIds()[0] });
    ctl.run('select', { range: 'B1' });
    ctl.run('formula.tracePrecedents');
    expect(ctl.traces).toHaveLength(1);
    ctl.run('formula.removeArrows');
    ctl.run('formula.calculateNow');
    ctl.run('select', { range: 'A1' });
    ctl.run('cut');
    ctl.run('select', { range: 'D4' });
    ctl.run('paste');
    expect(ctl.ops.editText(ctl.sid, 0, 1)).toBe('=D4*2');
    expect(shown('B1')).toBe('2');
  });
});

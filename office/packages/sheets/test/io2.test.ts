import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { setup } from './helpers';
import { collectWorkbookData, loadWorkbookData } from '../src/io/data';
import { exportXlsx, importXlsx, noteToThread, threadToNote } from '../src/io/xlsx';
import { decodeCsv, detectSeparator, importCsv } from '../src/io/csv-ods';
import { exportOds } from '../src/io/csv-ods';

const ab = (b: Uint8Array) => b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
// 1x1 green PNG
const PNG = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='), (c) => c.charCodeAt(0));

const ANNA = { id: 'anna', name: 'Anna Berg', color: '#0f766e' };

function round2Book() {
  const s = setup();
  const sid = s.sid();
  s.ops.setCells(sid, 0, 0, [['Region', 'Umsatz'], ['Nord', 100], ['Süd', 50], ['Nord', 30]], 'u', 'en');
  s.ops.setNote(sid, 0, 0, 'Spalte A sind Regionen.', ANNA, 'u');
  const id = s.ops.addComment(sid, 1, 1, ANNA, 'Stimmt das?', 'u');
  s.ops.replyComment(id, { id: 'jonas', name: 'Jonas Keller', color: '#c2410c' }, 'Ja.', 'u');
  s.ops.setLink(sid, { r0: 5, c0: 0, r1: 5, c1: 0 }, 'https://chuk.chat', 'u', 'Chuk');
  s.ops.addImage(sid, { src: 'data:image/png;base64,' + btoa(String.fromCharCode(...PNG)), mime: 'image/png', w: 40, h: 30, at: { row: 7, col: 3 } }, 'u');
  s.set('D1', '=EINDEUTIG(A2:A4)');
  s.ops.addPivot(sid, { sourceSid: sid, range: { r0: 0, c0: 0, r1: 3, c1: 1 }, at: { row: 0, col: 6 }, rows: [0], cols: [], values: [{ col: 1, agg: 'sum' }] }, 'u');
  s.ops.addValidation(sid, { r0: 10, c0: 0, r1: 12, c0b: 0, c1: 0 } as never, { kind: 'whole', op: 'between', min: 1, max: 9, strict: true, errorText: 'Nur 1 bis 9' }, 'u');
  s.ops.addValidation(sid, { r0: 10, c0: 1, r1: 12, c1: 1 }, { kind: 'date', op: 'ge', min: 46388, strict: false }, 'u');
  s.ops.addValidation(sid, { r0: 10, c0: 2, r1: 12, c1: 2 }, { kind: 'textLength', op: 'le', min: 5, strict: true }, 'u');
  s.ops.addValidation(sid, { r0: 10, c0: 3, r1: 12, c1: 3 }, { kind: 'custom', formula: '=D11>0', strict: true }, 'u');
  s.ops.addProtection(sid, null, { owner: 'anna', ownerName: 'Anna', editors: [] }, 'u');
  s.ops.applyStyle(sid, { r0: 14, c0: 0, r1: 14, c1: 0 }, { protection: { locked: false } }, 'u');
  return s;
}

describe('xlsx round 2 fidelity', () => {
  it('threads written as notes come back as threads', () => {
    const t = { author: 'Anna Berg', text: 'Frage:\nzweite Zeile', resolved: true, replies: [{ author: 'Jonas', text: 'Antwort' }] };
    expect(noteToThread(threadToNote(t))).toEqual(t);
    expect(noteToThread('Nur eine Notiz')).toBeNull();
  });

  it('notes, comments, links, images, spill, pivot values, validation, protection survive xlsx', async () => {
    const s = round2Book();
    const data = collectWorkbookData(s.wb, s.engine, s.ops);
    const bytes = await exportXlsx(data);
    const back = await importXlsx(ab(bytes));
    const sh = back.sheets[0];
    expect(sh.notes).toEqual([{ row: 0, col: 0, text: 'Spalte A sind Regionen.' }]);
    expect(sh.comments?.[0]).toMatchObject({ row: 1, col: 1, author: 'Anna Berg', text: 'Stimmt das?', replies: [{ author: 'Jonas Keller', text: 'Ja.' }] });
    expect(sh.links).toEqual([{ row: 5, col: 0, url: 'https://chuk.chat' }]);
    expect(sh.images?.[0]).toMatchObject({ at: { row: 7, col: 3 }, w: 40, h: 30, mime: 'image/png' });
    expect(sh.protectedSheet).toBe(true);
    expect(sh.cells.find((c) => c.row === 14 && c.col === 0)?.style?.protection).toEqual({ locked: false });
    // pivot output is plain values in the file
    expect(sh.cells.find((c) => c.row === 1 && c.col === 6)?.v).toBe('Nord');
    expect(sh.cells.find((c) => c.row === 1 && c.col === 7)?.v).toBe(130);
    // spill: anchor formula, children are not stored (the spill makes them again)
    expect(sh.cells.find((c) => c.row === 0 && c.col === 3)?.v).toMatchObject({ f: '=UNIQUE(A2:A4)' });
    expect(sh.cells.find((c) => c.row === 1 && c.col === 3)?.v).toBeUndefined();
    const kinds = sh.validations.map((v) => [v.kind, v.op, v.min, v.max, v.strict]);
    expect(kinds).toContainEqual(['whole', 'between', 1, 9, true]);
    expect(kinds).toContainEqual(['date', 'ge', 46388, undefined, false]);
    expect(kinds).toContainEqual(['textLength', 'le', 5, undefined, true]);
    expect(sh.validations.find((v) => v.kind === 'custom')?.formula).toBe('=D11>0');
    expect(sh.validations.find((v) => v.kind === 'whole')?.errorText).toBe('Nur 1 bis 9');
    // load it into a fresh workbook
    const t = setup();
    loadWorkbookData(t.wb, back, 'import', { user: { id: 'mia', name: 'Mia' } });
    t.setActive(t.wb.sheetIds()[0]);
    expect(t.shown('D2')).toBe('Süd');
    expect(t.ops.listComments()[0].replies[0].text).toBe('Ja.');
    expect(t.ops.linkAt(t.sid(), 5, 0)).toBe('https://chuk.chat');
    expect([...t.wb.images(t.sid()).values()][0].src.startsWith('data:image/png;base64,')).toBe(true);
    expect([...t.wb.protection(t.sid()).values()][0].owner).toBe('mia');
  });

  it('LibreOffice opens our export with pictures, notes and array formulas', async () => {
    const s = round2Book();
    // LibreOffice 24.2 has no UNIQUE: check an array operation it knows.
    s.set('D1', '=B2:B4*2');
    const bytes = await exportXlsx(collectWorkbookData(s.wb, s.engine, s.ops));
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'sheets-r2-'));
    fs.writeFileSync(path.join(dir, 'r2.xlsx'), bytes);
    try {
      execFileSync('soffice', ['--headless', '--norestore', `-env:UserInstallation=file://${dir}/profile`, '--convert-to', 'csv:Text - txt - csv (StarCalc):59,34,76,1', '--outdir', dir, path.join(dir, 'r2.xlsx')], { timeout: 90_000, stdio: 'ignore' });
    } catch { return; } // LibreOffice not usable here
    const csv = fs.readFileSync(path.join(dir, 'r2.csv'), 'utf8');
    const rows = csv.trim().split(/\r?\n/).map((l) => l.split(';'));
    expect(rows[0][3]).toBe('200');
    expect(rows[2][3]).toBe('60');
    expect(rows[1][7]).toBe('130');
  }, 120_000);
});

describe('csv encoding and separators', () => {
  it('decodes UTF-8 (with and without BOM) and Windows-1252', () => {
    const utf = new TextEncoder().encode('Größe;Maß\n');
    expect(decodeCsv(utf)).toEqual({ text: 'Größe;Maß\n', encoding: 'utf-8' });
    expect(decodeCsv(Uint8Array.from([0xef, 0xbb, 0xbf, ...utf])).text).toBe('Größe;Maß\n');
    const win = Uint8Array.from([0x47, 0x72, 0xf6, 0xdf, 0x65, 0x3b, 0x4d, 0x61, 0xdf, 0x3b, 0x80]);
    expect(decodeCsv(win)).toEqual({ text: 'Größe;Maß;€', encoding: 'windows-1252' });
    const u16 = new Uint8Array([0xff, 0xfe, ...[...'a;b'].flatMap((c) => [c.charCodeAt(0), 0])]);
    expect(decodeCsv(u16).text).toBe('a;b');
  });
  it('detects ; , tab and | and ignores separators inside quotes', () => {
    expect(detectSeparator('a;b;c\n1;2;3\n')).toBe(';');
    expect(detectSeparator('name,ort\n"Berg, Anna",Kiel\n"Keller, J",Bonn\n')).toBe(',');
    expect(detectSeparator('a\tb\n1\t2\n')).toBe('\t');
    expect(detectSeparator('a|b|c\n1|2|3\n')).toBe('|');
    expect(detectSeparator('"x;y",1,2\n"z;w",3,4\n')).toBe(',');
  });
  it('imports a Windows-1252 semicolon file with German numbers and a comma file with English numbers', () => {
    const s = setup();
    const parse = (t: string, lang: 'de' | 'en') => s.engine.parseInput(t, lang);
    const win = Uint8Array.from([...'Stra'].map((c) => c.charCodeAt(0)).concat([0xdf, 0x65, 0x3b, 0x42, 0x65, 0x74, 0x72, 0x61, 0x67, 0x0a, 0x4b, 0xf6, 0x6c, 0x6e, 0x3b, 0x31, 0x2e, 0x32, 0x33, 0x34, 0x2c, 0x35]));
    const a = importCsv(win, parse);
    expect(a.sheets[0].cells.map((c) => c.v)).toEqual(['Straße', 'Betrag', 'Köln', 1234.5]);
    const b = importCsv(new TextEncoder().encode('Name,Wert\n"Berg, Anna",1234.5\n'), parse);
    expect(b.sheets[0].cells.map((c) => c.v)).toEqual(['Name', 'Wert', 'Berg, Anna', 1234.5]);
  });
  it('ods export still works with the new fields', async () => {
    const s = round2Book();
    const bytes = await exportOds(collectWorkbookData(s.wb, s.engine, s.ops));
    expect(bytes.byteLength).toBeGreaterThan(1000);
  });
});

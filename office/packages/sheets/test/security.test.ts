/*
 * Hostile files for Sheets (SEC-12, SEC-16, formula injection, DDE).
 * Small fixtures: test/fixtures/malicious/ (make.mjs builds them); big ones
 * are built here at run time.
 */
import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import JSZip from 'jszip';
import { importXlsx, exportXlsx } from '../src/io/xlsx';
import { importCsv, importOds, toCsv, guardCsvField, parseCsv } from '../src/io/csv-ods';
import { guardWorkbookData, isDangerousFormula } from '../src/io/guard';
import { emptySheet, type WorkbookData } from '../src/io/data';
import { runImport } from '../src/io/importRunner';
import { parseHtmlTable } from '../src/ui/clipboard';
import { DEFAULT_LIMITS, ImportLimitError } from '../src/security';
import * as Y from 'yjs';
import { Awareness } from 'y-protocols/awareness';
import { SheetsController } from '../src/ui/controller';
import { setup } from './helpers';

function makeSheets() {
  const doc = new Y.Doc();
  const ctl = new SheetsController(doc, new Awareness(doc), { id: 'anna', name: 'Anna', color: '#0f766e' }, false, { worker: false });
  return { ctl, ops: ctl.ops, sid: ctl.sid, engine: ctl.engine };
}

const MAL = new URL('./fixtures/malicious/', import.meta.url);
const buf = (n: string) => { const b = fs.readFileSync(new URL(n, MAL)); return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer; };
const BASE = (() => { const b = fs.readFileSync(new URL('./fixtures/budget_openpyxl.xlsx', import.meta.url)); return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer; })();

async function limitError(p: Promise<unknown>): Promise<ImportLimitError> {
  try { await p; } catch (e) {
    expect(e).toBeInstanceOf(ImportLimitError);
    expect((e as Error).message.length).toBeGreaterThan(10);
    return e as ImportLimitError;
  }
  throw new Error('expected an ImportLimitError');
}

/** The template xlsx with sheet1's data replaced by `rows` rows of two cells. */
async function bigXlsx(rows: number, extraSheets = 0): Promise<ArrayBuffer> {
  const z = await JSZip.loadAsync(BASE);
  const x = await z.file('xl/worksheets/sheet1.xml')!.async('string');
  const parts: string[] = [];
  for (let r = 1; r <= rows; r++) parts.push(`<row r="${r}"><c r="A${r}"><v>${r}</v></c><c r="B${r}" t="inlineStr"><is><t>Zeile ${r}</t></is></c></row>`);
  z.file('xl/worksheets/sheet1.xml', x.replace(/<sheetData>[\s\S]*<\/sheetData>|<sheetData\/>/, `<sheetData>${parts.join('')}</sheetData>`).replace(/<dimension[^>]*\/>/, ''));
  for (let i = 0; i < extraSheets; i++) z.file(`xl/worksheets/extra${i}.xml`, '<worksheet/>');
  const out = await z.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
  return out.buffer.slice(out.byteOffset, out.byteOffset + out.byteLength) as ArrayBuffer;
}

describe('xlsx import of hostile files', { timeout: 180_000 }, () => {
  it('DTD in a sheet or in the shared strings: refused at once', async () => {
    expect((await limitError(importXlsx(buf('billion-laughs.xlsx')))).code).toBe('xml_dtd');
    expect((await limitError(importXlsx(buf('billion-laughs-sst.xlsx')))).code).toBe('xml_dtd');
  });

  it('malformed zip and a text file named .xlsx', async () => {
    expect((await limitError(importXlsx(buf('malformed.xlsx')))).code).toBe('zip_invalid');
    expect((await limitError(importXlsx(buf('not-a-zip.xlsx')))).code).toBe('zip_invalid');
    expect((await limitError(importOds(buf('not-a-zip.xlsx')))).code).toBe('format');
  });

  it('links: only http(s)/mailto/tel survive; DDE and external formulas become text; long values are cut', async () => {
    const d = await importXlsx(buf('javascript-link.xlsx'));
    const s = d.sheets[0];
    expect(s.links!.map((l) => l.url)).toEqual(['https://chuk.chat/gut']);
    const at = (row: number, col: number) => s.cells.find((c) => c.row === row && c.col === col)?.v;
    expect(typeof at(0, 1)).toBe('string');
    expect(String(at(0, 1))).toMatch(/^=cmd\|/);
    expect(typeof at(1, 1)).toBe('string');
    expect(typeof at(2, 1)).toBe('string');
    expect(at(3, 1)).toMatchObject({ f: expect.stringMatching(/SUM/) });
    expect(String(at(0, 2)).length).toBe(DEFAULT_LIMITS.stringMaxLength);
    expect(typeof at(1, 2)).toBe('string');
    expect((d.warnings ?? []).join(' ')).toMatch(/DDE/);
    // The SVG "png" with script is either dropped or rewritten.
    for (const im of s.images ?? []) expect(Buffer.from(im.src.split(',')[1] ?? '', 'base64').toString()).not.toMatch(/script|onload/i);
  });

  it('100k rows import within the limits and the budget', async () => {
    const data = await bigXlsx(100_000);
    const t0 = Date.now();
    const d = await importXlsx(data);
    expect(d.sheets[0].cells.length).toBe(200_000);
    expect(Date.now() - t0).toBeLessThan(DEFAULT_LIMITS.timeBudgetMs);
  }, 180_000);

  it('too many cells is refused before ExcelJS parses (counted in the zip check)', async () => {
    const data = await bigXlsx(2000);
    const e = await limitError(importXlsx(data, { limits: { ...DEFAULT_LIMITS, cellsMax: 1000 } }));
    expect(e.code).toBe('cells');
  });

  it('too many sheets is refused', async () => {
    const data = await bigXlsx(1, 250);
    expect((await limitError(importXlsx(data))).code).toBe('sheets');
  });

  it('zip bomb: refused by the ratio limit', async () => {
    const z = await JSZip.loadAsync(BASE);
    z.file('xl/media/zeros.bin', new Uint8Array(8 * 1024 * 1024));
    const b = await z.generateAsync({ type: 'uint8array', compression: 'DEFLATE', compressionOptions: { level: 9 } });
    expect((await limitError(importXlsx(b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer))).code).toBe('zip_ratio');
  });

  it('time budget: runImport stops (main thread path)', async () => {
    const data = await bigXlsx(20_000);
    const e = await limitError(runImport(data, 'xlsx', { worker: false, limits: { timeBudgetMs: 50 } }));
    expect(e.code).toBe('time');
  }, 60_000);
});

describe('CSV', () => {
  const s = setup();
  const parse = (t: string, lang: 'de' | 'en') => s.engine.parseInput(t, lang);

  it('DDE payloads on import are text, normal formulas stay formulas', () => {
    const d = importCsv(buf('dde.csv'), parse);
    const v = (r: number) => d.sheets[0].cells.find((c) => c.row === r && c.col === 1)?.v;
    expect(v(1)).toBe("=cmd|' /C calc'!A0");
    expect(typeof v(2)).toBe('string');
    expect(typeof v(3)).toBe('string');
    expect(v(5)).toMatchObject({ f: expect.any(String) });
    expect(d.warnings?.join(' ')).toMatch(/DDE/);
  });

  it('isDangerousFormula', () => {
    expect(isDangerousFormula("cmd|' /C calc'!A0")).toBe(true);
    expect(isDangerousFormula('=DDE("cmd";"/c calc";"x")')).toBe(true);
    expect(isDangerousFormula('=webservice("x")')).toBe(true);
    expect(isDangerousFormula('=SUMME(A1:A3)')).toBe(false);
    expect(isDangerousFormula('=VERKETTEN("a|b";"c")')).toBe(false);
  });

  it('export: text cells starting with = + - @ get an apostrophe; numbers stay; the guard can be turned off', () => {
    expect(guardCsvField('=1+1')).toBe("'=1+1");
    expect(guardCsvField('@SUM(A1)')).toBe("'@SUM(A1)");
    expect(guardCsvField('\t=1')).toBe("'\t=1");
    expect(guardCsvField('Text')).toBe('Text');
    const grid = [["=cmd|' /C calc'!A0", '-5', '+49 30']];
    const isText = (_r: number, c: number) => c !== 1;
    const out = toCsv(grid, ';', { isText });
    expect(parseCsv(out, ';')[0]).toEqual(["'=cmd|' /C calc'!A0", '-5', "'+49 30"]);
    expect(parseCsv(toCsv(grid, ';', { formulaGuard: false }), ';')[0]).toEqual(grid[0]);
  });

  it('controller export uses the guard (and the option)', async () => {
    const t = makeSheets();
    t.ops.setCellInput(t.ctl.sid, 0, 0, "'=HYPERLINK(\"http://evil\")", 'user', 'de');
    t.ops.setCellInput(t.ctl.sid, 0, 1, '-5', 'user', 'de');
    const on = await (await t.ctl.exportFile('csv')).text();
    expect(on).toContain("'=HYPERLINK");
    expect(on).toContain(';-5');
    const off = await (await t.ctl.exportFile('csv', { csvFormulaGuard: false })).text();
    expect(off).not.toContain("'=HYPERLINK");
  });

  it('text size and cell limits', () => {
    expect(() => importCsv('a;b\n'.repeat(100), parse, 'x', { limits: { ...DEFAULT_LIMITS, cellsMax: 50 } })).toThrow(ImportLimitError);
    expect(() => importCsv('x'.repeat(2000), parse, 'x', { limits: { ...DEFAULT_LIMITS, maxTextBytes: 1000 } })).toThrow(ImportLimitError);
  });
});

describe('guardWorkbookData', () => {
  it('drops cells outside the area, bad links and decode-bomb images', () => {
    const s = emptySheet('T');
    s.cells.push({ row: 0, col: 0, v: 1 }, { row: 10_000_000, col: 0, v: 2 }, { row: 0, col: 99_999, v: 3 });
    s.links = [{ row: 0, col: 0, url: 'javascript:alert(1)' }, { row: 0, col: 0, url: ' https://ok.de ' }];
    const huge = new Uint8Array(64); huge.set([0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]); new DataView(huge.buffer).setUint32(16, 30000); new DataView(huge.buffer).setUint32(20, 30000);
    s.images = [
      { at: { row: 0, col: 0 }, w: 10, h: 10, mime: 'image/png', src: 'data:image/png;base64,' + Buffer.from(huge).toString('base64') },
      { at: { row: 0, col: 0 }, w: 10, h: 10, mime: 'text/html', src: 'data:text/html,<script>1</script>' },
      { at: { row: 0, col: 0 }, w: 10, h: 10, mime: 'image/svg+xml', src: 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg"><script>1</script><rect/></svg>') },
    ];
    const d: WorkbookData = guardWorkbookData({ sheets: [s], names: [] });
    expect(d.sheets[0].cells.length).toBe(1);
    expect(d.sheets[0].links).toEqual([{ row: 0, col: 0, url: 'https://ok.de' }]);
    expect(d.sheets[0].images!.length).toBe(1);
    expect(Buffer.from(d.sheets[0].images![0].src.split(',')[1], 'base64').toString()).not.toContain('script');
    expect(d.warnings!.length).toBeGreaterThan(1);
  });

  it('too many sheets or cells throws', () => {
    expect(() => guardWorkbookData({ sheets: Array.from({ length: 3 }, () => emptySheet('x')), names: [] }, { limits: { ...DEFAULT_LIMITS, sheetsMax: 2 } })).toThrow(ImportLimitError);
  });
});

describe('xlsx export, print, paste', () => {
  it('a javascript: link from the Y.Doc does not reach the xlsx', async () => {
    const s = emptySheet('T');
    s.cells.push({ row: 0, col: 0, v: 'a' }, { row: 1, col: 0, v: 'b' });
    s.links = [{ row: 0, col: 0, url: 'javascript:alert(1)' }, { row: 1, col: 0, url: 'https://chuk.chat' }];
    const bytes = await exportXlsx({ sheets: [s], names: [] });
    const z = await JSZip.loadAsync(bytes);
    const all = (await Promise.all(Object.values(z.files).map((f) => f.async('string')))).join('\n');
    expect(all).not.toMatch(/javascript:/);
    expect(all).toContain('https://chuk.chat');
  });

  it('print HTML: hostile style values do not break out of the attribute', async () => {
    const t = makeSheets();
    t.ops.setCellInput(t.ctl.sid, 0, 0, 'x', 'user', 'de');
    t.ops.applyStyle(t.ctl.sid, { r0: 0, c0: 0, r1: 0, c1: 0 }, { font: { color: 'red" onmouseover="window.__pwned=1', name: 'A";}</style><script>x</script>' }, fill: 'url(https://evil.example)' }, 'user');
    const html = await (await t.ctl.exportFile('html')).text();
    expect(html).not.toMatch(/onmouseover|<script>x|evil\.example/);
  });

  it('pasted HTML tables cannot ask for a billion blank cells', () => {
    const t0 = Date.now();
    const r = parseHtmlTable('<table><tr><td colspan="999999999" rowspan="999999999">x</td></tr></table>');
    expect(r).not.toBeNull();
    expect(Date.now() - t0).toBeLessThan(10_000);
  });
});

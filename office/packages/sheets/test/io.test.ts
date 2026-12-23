import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import { setup } from './helpers';
import { seedBudget } from '../src/demo-data';
import { collectWorkbookData, loadWorkbookData } from '../src/io/data';
import { exportXlsx, importXlsx } from '../src/io/xlsx';
import { exportOds, importCsv, importOds, parseCsv, toCsv, odfToA1 } from '../src/io/csv-ods';
import { parseChartXml } from '../src/io/charts-xml';
import { parseHtmlTable, parseTsv, toTsv } from '../src/ui/clipboard';

const ab = (b: Uint8Array | Buffer) => b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
const fixture = (f: string) => ab(fs.readFileSync(new URL('./fixtures/' + f, import.meta.url)));

function rich() {
  const s = setup();
  seedBudget(s.ops, s.sid(), 'seed');
  const sid = s.sid();
  s.ops.merge(sid, { r0: 15, c0: 0, r1: 15, c1: 3 }, 'u');
  s.set('A16', 'Zusammenfassung');
  s.ops.applyStyle(sid, { r0: 15, c0: 0, r1: 15, c1: 0 }, { fill: '#DCFCE7', font: { b: true, i: true, color: '#DC2626', sz: 14 }, align: { h: 'center', wrap: true } }, 'u');
  s.ops.setBorders(sid, { r0: 0, c0: 0, r1: 13, c1: 4 }, 'outer', { style: 'medium', color: '#000000' }, 'u');
  s.ops.freeze(sid, 1, 1, 'u');
  s.ops.setSize(sid, 'col', 0, 0, 140, 'u');
  s.ops.setSize(sid, 'row', 15, 15, 40, 'u');
  s.ops.hide(sid, 'col', 6, 6, true, 'u');
  s.ops.addConditionalFormat(sid, { r0: 1, c0: 4, r1: 12, c1: 4 }, { kind: 'scale', min: '#F8696B', mid: '#FFEB84', max: '#63BE7B' } as never, 'u');
  s.ops.addConditionalFormat(sid, { r0: 1, c0: 3, r1: 12, c1: 3 }, { kind: 'cellIs', op: 'gt', a: 7000, style: { font: { b: true }, fill: '#FEF3C7' } } as never, 'u');
  s.ops.addValidation(sid, { r0: 20, c0: 1, r1: 25, c1: 1 }, { kind: 'list', items: ['Hoch', 'Mittel', 'Niedrig'], strict: true }, 'u');
  s.ops.setFilter(sid, { r0: 0, c0: 0, r1: 12, c1: 4 }, 'u');
  s.ops.addChart(sid, { type: 'column', title: 'Umsatz', range: { r0: 0, c0: 0, r1: 12, c1: 2 }, at: { row: 1, col: 7 }, w: 480, h: 288 }, 'u');
  s.ops.addChart(sid, { type: 'pie', range: { r0: 0, c0: 0, r1: 12, c1: 1 }, at: { row: 16, col: 7 }, w: 400, h: 260 }, 'u');
  s.ops.defineName('Umsatz', 'B2:B13', sid, 'u');
  s.set('A18', '=SUMME(Umsatz)');
  s.set('A19', '=Kosten!C5*2');
  s.set('A20', '24.12.2026');
  s.set('A21', '=XVERWEIS("Mai";A2:A13;B2:B13)');
  s.ops.setSheetColor(sid, '#16A34A', 'u');
  return s;
}

describe('xlsx round trip (ExcelJS + own chart parts)', () => {
  it('keeps values, formulas, formats, merges, sizes, rules, charts, names', async () => {
    const a = rich();
    const bytes = await exportXlsx(collectWorkbookData(a.wb, a.engine, a.ops));
    const data = await importXlsx(ab(bytes));
    const b = setup();
    loadWorkbookData(b.wb, data, 'import');
    const sa = a.sid(), sb = b.wb.sheetIds()[0];
    b.setActive(sb);
    expect(b.wb.sheetIds().map((x) => b.wb.sheetName(x))).toEqual(['Budget 2027', 'Kosten', 'Diagramme']);
    for (const cell of ['B14', 'D14', 'E14', 'A18', 'A19', 'A20', 'A21', 'E5']) expect(b.shown(cell), cell).toBe(a.shown(cell));
    expect(b.text('B14')).toBe('=SUMME(B2:B13)');
    expect(b.text('A21')).toBe('=XVERWEIS("Mai";A2:A13;B2:B13)');
    expect(b.wb.getStyle(sb, 15, 0)).toMatchObject({ fill: '#DCFCE7', font: { b: true, i: true, color: '#DC2626', sz: 14 }, align: { h: 'center', wrap: true } });
    expect(b.wb.getStyle(sb, 0, 0).border?.t?.style).toBe('medium');
    expect(b.ops.mergedAreas(sb)).toEqual(a.ops.mergedAreas(sa));
    expect(b.wb.meta(sb).get('frozenRows')).toBe(1);
    expect(b.wb.meta(sb).get('frozenCols')).toBe(1);
    expect(b.wb.meta(sb).get('color')).toBe('#16A34A');
    expect(b.wb.colWidth(sb, 0)).toBeGreaterThanOrEqual(138);
    expect(b.wb.colWidth(sb, 0)).toBeLessThanOrEqual(142);
    expect(b.wb.rowHeight(sb, 15)).toBe(40);
    expect(b.wb.hiddenCols(sb).size).toBe(1);
    const cf = [...b.wb.cf(sb).values()].map((r) => r.kind).sort();
    expect(cf).toEqual(['cellIs', 'scale']);
    expect([...b.wb.validation(sb).values()][0]).toMatchObject({ kind: 'list', items: ['Hoch', 'Mittel', 'Niedrig'], strict: true });
    expect(b.ops.filterRange(sb)).toEqual({ r0: 0, c0: 0, r1: 12, c1: 4 });
    const charts = [...b.wb.charts(sb).values()];
    expect(charts.map((c) => [c.type, c.title]).sort()).toEqual([['column', 'Umsatz'], ['pie', undefined]]);
    expect([...b.wb.names.keys()]).toEqual(['Umsatz']);
  });
});

describe('fixture import', () => {
  for (const f of ['budget_openpyxl.xlsx', 'budget_libreoffice.xlsx']) {
    it(f, async () => {
      const s = setup();
      loadWorkbookData(s.wb, await importXlsx(fixture(f)), 'import');
      s.setActive(s.wb.sheetIds()[0]);
      expect(s.shown('B14')).toBe('412.300 €');
      expect(s.shown('E14')).toBe('18,5 %');
      expect(s.shown('Kosten!C8')).toBe('6,22 %');
      expect(s.shown('Kosten!C9')).toBe('24.12.2026');
      expect(s.shown('Kosten!C10')).toBe('#DIV/0!');
      expect(s.shown('Kosten!C11')).toBe('412300');
      expect(s.shown('Kosten!C12')).toBe('Miete & Strom');
      expect(s.shown('Kosten!C13')).toBe('WAHR');
      const dia = s.wb.sheetIdByName('Diagramme')!;
      expect([...s.wb.charts(dia).values()].map((c) => c.type)).toEqual(['column', 'line']);
      const k = s.wb.sheetIdByName('Kosten')!;
      expect(s.ops.mergedAreas(k)).toEqual([{ r0: 0, c0: 0, r1: 0, c1: 2 }]);
      expect(s.ops.validationAt(k, 3, 1)?.items).toEqual(['Hoch', 'Mittel', 'Niedrig']);
    });
  }
  it('budget_libreoffice.ods (SheetJS)', async () => {
    const s = setup();
    loadWorkbookData(s.wb, await importOds(fixture('budget_libreoffice.ods')), 'import');
    s.setActive(s.wb.sheetIds()[0]);
    expect(s.shown('B14')).toBe('412.300 €');
    expect(s.shown('E14')).toBe('18,5 %');
    expect(s.shown('Kosten!C8')).toBe('6,22 %');
    expect(s.shown('Kosten!C11')).toBe('412300');
  });
});

describe('ods and csv', () => {
  it('ods round trip keeps values and formulas', async () => {
    const a = rich();
    const data = await importOds(ab(await exportOds(collectWorkbookData(a.wb, a.engine, a.ops))));
    const b = setup();
    loadWorkbookData(b.wb, data, 'import');
    b.setActive(b.wb.sheetIds()[0]);
    // SheetJS writes number formats without quoted text ("€"), so compare values.
    for (const cell of ['B14', 'D14', 'E14', 'A18', 'A19', 'A2']) expect(b.raw(cell), cell).toEqual(a.raw(cell));
    expect(b.text('D2')).toBe('=B2-C2');
  });
  it('csv parse/write with German separators and quotes', () => {
    expect(parseCsv('a;"b;c";"d ""e"""\r\n1,5;2\n')).toEqual([['a', 'b;c', 'd "e"'], ['1,5', '2']]);
    expect(toCsv([['a;b', '1,5'], ['x"y', '']])).toBe('"a;b";1,5\r\n"x""y";\r\n');
    const s = setup();
    const d = importCsv('Name;Betrag\nMiete;1.200,50 €\nSumme;=SUMME(B2:B2)', (t, l) => s.engine.parseInput(t, l));
    loadWorkbookData(s.wb, d, 'import');
    s.setActive(s.wb.sheetIds()[0]);
    expect(s.shown('B2')).toBe('1.200,50 €');
    expect(s.shown('B3')).toBe('1200,5');
    const en = importCsv('a,b\n1.5,2', (t, l) => s.engine.parseInput(t, l));
    expect(en.sheets[0].cells.find((c) => c.row === 1 && c.col === 0)?.v).toBe(1.5);
  });
  it('ODF references become A1', () => {
    expect(odfToA1("=C7*12/['Budget 2027'.C14]")).toBe("=C7*12/'Budget 2027'!C14");
    expect(odfToA1('=SUM([.A1:.B2])')).toBe('=SUM(A1:B2)');
  });
});

describe('clipboard and chart parsing', () => {
  it('TSV and HTML tables (Excel, Google Sheets)', () => {
    expect(parseTsv('a\tb\n"x\ty"\t2\n')).toEqual([['a', 'b'], ['x\ty', '2']]);
    expect(toTsv([['a', 'b\tc']])).toBe('a\t"b\tc"');
    const excel = '<style>.xl65{font-weight:700;background:#FFFF00}</style><table><tr><td class=xl65>Kopf</td><td colspan=2>Breit</td></tr><tr><td>1</td><td>2&nbsp;€</td><td>3</td></tr></table>';
    const p = parseHtmlTable(excel)!;
    expect(p.grid).toEqual([['Kopf', 'Breit', ''], ['1', '2 €', '3']]);
    expect(p.styles[0][0]).toMatchObject({ font: { b: true }, fill: '#FFFF00' });
    const google = '<google-sheets-html-origin><table><tbody><tr><td style="font-weight:bold;color:#ff0000">A</td></tr></tbody></table>';
    expect(parseHtmlTable(google)!.styles[0][0]).toMatchObject({ font: { b: true, color: '#FF0000' } });
  });
  it('reads chart type, title and data range from DrawingML', () => {
    const x = '<c:chartSpace><c:chart><c:title><c:tx><c:rich><a:p><a:r><a:t>Umsatz</a:t></a:r></a:p></c:rich></c:tx></c:title><c:plotArea><c:lineChart><c:ser><c:tx><c:strRef><c:f>Tab!$B$1</c:f></c:strRef></c:tx><c:cat><c:strRef><c:f>Tab!$A$2:$A$5</c:f></c:strRef></c:cat><c:val><c:numRef><c:f>Tab!$B$2:$B$5</c:f></c:numRef></c:val></c:ser></c:lineChart></c:plotArea></c:chart></c:chartSpace>';
    expect(parseChartXml(x, 'Tab')).toMatchObject({ type: 'line', title: 'Umsatz', range: { r0: 0, c0: 0, r1: 4, c1: 1 } });
  });
});

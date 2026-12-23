import { beforeEach, describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { setup } from './helpers';
import { seedBudget } from '../src/demo-data';
import { AiOrigin, SHEET_TOOLS } from '../src/ai/toolset';

let s: ReturnType<typeof setup>;
const origins: unknown[] = [];

beforeEach(() => {
  s = setup();
  seedBudget(s.ops, s.sid(), 'seed');
  origins.length = 0;
  s.doc.on('afterTransaction', (tr: Y.Transaction) => { if (tr.origin instanceof AiOrigin) origins.push(tr.origin); });
});

const run = (name: string, args: unknown) => s.ai.execute(name, args);

describe('Sheets AI toolset', () => {
  it('lists its tools with JSON schemas', () => {
    expect(s.ai.app).toBe('sheets');
    expect(SHEET_TOOLS.map((t) => t.name).slice(0, 14)).toEqual([
      'sheet_overview', 'sheet_read_range', 'sheet_set_cells', 'sheet_format', 'sheet_insert_rows', 'sheet_insert_cols',
      'sheet_delete_rows', 'sheet_delete_cols', 'sheet_sort', 'sheet_filter', 'sheet_add_sheet', 'sheet_create_chart',
      'sheet_explain_formula', 'sheet_check',
    ]);
    for (const t of SHEET_TOOLS) expect((t.parameters as { type: string }).type).toBe('object');
  });

  it('readView and sheet_overview: sheets, used ranges, header rows', async () => {
    const view = s.ai.readView();
    expect(view).toContain('Sheet "Budget 2027" (active): used range A1:E14; header row 1: A=Monat, B=Umsatz, C=Kosten, D=Gewinn, E=Marge');
    expect(view).toContain('Sheet "Kosten"');
    expect((await run('sheet_overview', {})).result).toBe(view);
    expect(s.ai.readView({ range: 'A14:B14' })).toContain('| 14 | Summe | 412.300 € {=SUM(B2:B13)} |');
  });

  it('sheet_read_range shows values and English formulas', async () => {
    const r = await run('sheet_read_range', { range: 'Budget 2027!D13:E14' });
    expect(r.ok).toBe(true);
    expect(r.result).toContain('| 13 | 8.100 € {=B13-C13} | 20,6 % {=D13/B13} |');
    expect((await run('sheet_read_range', { range: 'Nirgendwo!A1' })).ok).toBe(false);
  });

  it('sheet_set_cells writes values and formulas in one AI transaction', async () => {
    const r = await run('sheet_set_cells', { range: 'F1', values: [['Marge (KI)'], ['=D2/B2'], [12.5], [null]], _toolCall: 'call-7' });
    expect(r.ok).toBe(true);
    expect(s.shown('F2')).toBe('0,151408451');
    expect(s.shown('F3')).toBe('12,5');
    expect(r.result).toContain('{=D2/B2}');
    expect(origins).toHaveLength(1);
    expect(origins[0]).toMatchObject({ kind: 'ai', toolCall: 'call-7' });
    expect((await run('sheet_set_cells', { range: 'A1', values: 'nope' })).ok).toBe(false);
  });

  it('sheet_format applies number formats, fonts, fills and borders', async () => {
    await run('sheet_format', { range: 'F2:F3', style: { numberFormat: 'percent', bold: true, fillColor: '#dcfce7', align: 'right', borders: 'outer' } });
    s.set('F2', '=D2/B2');
    expect(s.shown('F2')).toBe('15,1 %');
    const st = s.wb.getStyle(s.sid(), 1, 5);
    expect(st).toMatchObject({ font: { b: true }, fill: '#dcfce7', align: { h: 'right' } });
    expect(st.border?.t?.style).toBe('thin');
    expect(origins).toHaveLength(1);
  });

  it('sheet_insert_rows / sheet_insert_cols / sheet_delete_rows / sheet_delete_cols', async () => {
    await run('sheet_insert_rows', { before: 2, count: 2 });
    expect(s.shown('A4')).toBe('Jan');
    expect(s.text('B16')).toBe('=SUMME(B4:B15)');
    await run('sheet_delete_rows', { from: 2, count: 2 });
    expect(s.shown('A2')).toBe('Jan');
    await run('sheet_insert_cols', { before: 'B', count: 1 });
    expect(s.shown('C1')).toBe('Umsatz');
    await run('sheet_delete_cols', { from: 'B' });
    expect(s.shown('B1')).toBe('Umsatz');
    expect(s.shown('B14')).toBe('412.300 €');
    expect(origins).toHaveLength(4);
  });

  it('sheet_sort sorts with header', async () => {
    const r = await run('sheet_sort', { range: 'A1:E13', by: [{ column: 'B', order: 'desc' }] });
    expect(r.ok).toBe(true);
    expect(s.shown('A2')).toBe('Dez');
    expect(s.shown('A1')).toBe('Monat');
    expect(s.text('D2')).toBe('=B2-C2');
    expect(s.shown('B14')).toBe('412.300 €');
  });

  it('sheet_filter sets the filter, hides values and turns off', async () => {
    const r = await run('sheet_filter', { range: 'A1:E13', column: 'A', hide_values: ['Jan', 'Feb'] });
    expect(r.result).toContain('Hidden rows: 2, 3');
    const r2 = await run('sheet_filter', { range: 'A1:E13', column: 'B', condition: { op: 'gt', value: 38000 } });
    expect(r2.result).toContain('Hidden rows: 2, 3, 4');
    await run('sheet_filter', { range: null });
    expect(s.ops.filterRange(s.sid())).toBeNull();
  });

  it('sheet_add_sheet and sheet_create_chart', async () => {
    expect((await run('sheet_add_sheet', { name: 'Analyse' })).result).toBe('Added sheet "Analyse".');
    const r = await run('sheet_create_chart', { type: 'line', range: 'A1:C13', title: 'Verlauf', anchor: 'H2' });
    expect(r.result).toContain('Created line chart');
    const charts = [...s.wb.charts(s.sid()).values()];
    expect(charts).toHaveLength(1);
    expect(charts[0]).toMatchObject({ type: 'line', title: 'Verlauf' });
    expect((await run('sheet_create_chart', { type: 'radar', range: 'A1:B2' })).ok).toBe(false);
  });

  it('sheet_explain_formula lists functions, inputs and dependents', async () => {
    const r = await run('sheet_explain_formula', { cell: 'D14' });
    expect(r.result).toContain('Formula: =SUM(D2:D13)');
    expect(r.result).toContain('(German: =SUMME(D2:D13))');
    expect(r.result).toContain('- SUM(');
    expect(r.result).toContain('D2=4.300 €');
    expect(r.result).toContain('Used by: E14');
    const v = await run('sheet_explain_formula', { cell: 'B2' });
    expect(v.result).toContain('holds a value');
    expect(v.result).toContain('Used by: D2, E2, B14');
  });

  it('sheet_check finds #DIV/0!, #REF!, #NAME? and circular references', async () => {
    expect((await run('sheet_check', {})).result).toBe('No errors found.');
    await run('sheet_set_cells', { range: 'G1', values: [['=1/0'], ['=G3+1'], ['=G2+1'], ['=FOO(1)']] });
    s.set('H1', '=A1');
    s.ops.deleteCols(s.sid(), 0, 1, 'u');
    const r = (await run('sheet_check', {})).result;
    expect(r).toContain('#DIV/0!');
    expect(r).toContain('circular reference');
    expect(r).toContain('#NAME?');
    expect(r).toContain('#REF!');
  });

  it('unknown tools and bad arguments return ok:false', async () => {
    expect((await run('sheet_fly', {})).ok).toBe(false);
    expect((await run('sheet_insert_rows', { sheet: 'Gibtsnicht', before: 1 })).ok).toBe(false);
  });
});

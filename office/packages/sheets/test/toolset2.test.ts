import { describe, expect, it } from 'vitest';
import { setup } from './helpers';

function data() {
  const s = setup();
  s.ops.setCells(s.sid(), 0, 0, [['Region', 'Monat', 'Umsatz'], ['Nord', 'Jan', 100], ['Süd', 'Jan', 80], ['Nord', 'Feb', 120], ['Süd', 'Feb', 60]], 'u', 'en');
  return s;
}

describe('round 2 AI tools', () => {
  it('lists the new tools, read-only flags set', () => {
    const s = setup();
    const names = s.ai.tools.map((t) => t.name);
    for (const n of ['sheet_create_pivot', 'sheet_add_comment', 'sheet_conditional_format', 'sheet_validate', 'sheet_fill_series', 'sheet_render']) expect(names).toContain(n);
    expect((s.ai.tools.find((t) => t.name === 'sheet_render') as { readOnly?: boolean }).readOnly).toBe(true);
  });
  it('sheet_create_pivot by header names into a new sheet', async () => {
    const s = data();
    const r = await s.ai.execute('sheet_create_pivot', { source: 'A1:C5', rows: ['Region'], columns: ['Monat'], values: [{ field: 'Umsatz', agg: 'sum' }] });
    expect(r.ok).toBe(true);
    expect(r.result).toContain('Pivot table at Pivot!A1:D4');
    expect(r.result).toContain('| 2 | Nord | 120 | 100 | 220 |');
    const bad = await s.ai.execute('sheet_create_pivot', { source: 'A1:C5', values: [{ field: 'Preis' }] });
    expect(bad.ok).toBe(false);
    expect(bad.result).toContain('Unknown field "Preis"');
  });
  it('sheet_add_comment adds a thread and a reply, as the AI', async () => {
    const s = data();
    const r = await s.ai.execute('sheet_add_comment', { cell: 'C3', text: 'Ausreißer? @Anna' });
    expect(r.ok).toBe(true);
    const id = s.ops.listComments()[0].id;
    await s.ai.execute('sheet_add_comment', { thread_id: id, text: 'Geprüft.' });
    const t = s.ops.listComments()[0];
    expect([t.quote, t.author, t.replies.length, t.mentions[0]]).toEqual(['Tabelle1!C3', 'KI-Assistent', 1, 'Anna']);
  });
  it('sheet_conditional_format and sheet_validate', async () => {
    const s = data();
    expect((await s.ai.execute('sheet_conditional_format', { range: 'C2:C5', rule: { kind: 'cellIs', op: 'gt', a: 90, fill: '#C6EFCE' } })).ok).toBe(true);
    expect(s.wb.cf(s.sid()).size).toBe(1);
    expect((await s.ai.execute('sheet_validate', { range: 'A2:A5', kind: 'list', items: ['Nord', 'Süd'], chips: true })).ok).toBe(true);
    expect(s.ops.validationAt(s.sid(), 1, 0)?.display).toBe('chip');
    expect((await s.ai.execute('sheet_validate', { range: 'D2:D5', kind: 'date', op: 'ge', min: '01.01.2027' })).ok).toBe(true);
    expect(s.ops.checkValidation(s.sid(), 1, 3, '31.12.2026')).toContain('mindestens 01.01.2027');
    const chk = await s.ai.execute('sheet_check', {});
    expect(chk.result).toContain('No errors');
    s.ops.addValidation(s.sid(), { r0: 1, c0: 2, r1: 4, c1: 2 }, { kind: 'number', max: 90, strict: false }, 'u');
    expect((await s.ai.execute('sheet_check', {})).result).toContain('breaks its data validation');
  });
  it('sheet_fill_series and sheet_render without canvas', async () => {
    const s = setup();
    const r = await s.ai.execute('sheet_fill_series', { range: 'A1:A5', start: 10, step: 5 });
    expect(r.ok).toBe(true);
    expect(s.raw('A5')).toBe(30);
    const img = await s.ai.execute('sheet_render', { range: 'A1:A5' });
    expect(img.ok).toBe(true);
    expect(img.result).toContain('No image');
  });
  it('sheet_explain_formula gives German help, sub-expression values and hints', async () => {
    const s = data();
    s.set('E1', '=SVERWEIS("Süd";A2:C5;3)');
    s.set('E2', '=WENNFEHLER(C2/F1;0)');
    const r = await s.ai.execute('sheet_explain_formula', { cell: 'E1' });
    expect(r.result).toContain('German help: SVERWEIS(Suchkriterium; Matrix; Spaltenindex; [Bereich_Verweis])');
    expect(r.result).toContain('approximate match');
    const r2 = await s.ai.execute('sheet_explain_formula', { cell: 'E2' });
    expect(r2.result).toContain('Step by step');
    expect(r2.result).toContain('IFERROR(C2/F1,0) = 0');
    expect(r2.result).toContain('Division by F1');
  });
  it('protected ranges stop AI writes', async () => {
    const s = setup();
    const ai2 = (await import('../src/ai/toolset')).createSheetsToolset({ wb: s.wb, engine: s.engine, ops: s.ops, activeSheet: () => s.sid(), guard: () => 'Geschützter Bereich. Bearbeiten dürfen: Anna.' });
    const r = await ai2.execute('sheet_set_cells', { range: 'A1', values: [[1]] });
    expect(r.ok).toBe(false);
    expect(r.result).toContain('Geschützter Bereich');
  });
});

// Round 2 review screenshots (headless system Chrome) → _scratch/office/sheets/round2/
// Dev server must run: npx vite --port 5182
import { chromium } from '@playwright/test';
const OUT = new URL('../../../../_scratch/office/sheets/round2/', import.meta.url).pathname;
const only = process.argv[2];
const browser = await chromium.launch({ channel: 'chrome', headless: true });
const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
const page = await ctx.newPage();
const errors = [];
page.on('pageerror', (e) => { errors.push(e.message); console.log('pageerror', e.message); });
page.on('console', (m) => { if (m.type() === 'error') console.log('console', m.text()); });
const ready = async (q) => {
  await page.goto('http://localhost:5182/' + q);
  await page.waitForFunction(() => !!window.__sheets?.a);
  await page.evaluate(() => window.__sheets.a.engine.idle());
  await page.waitForTimeout(400);
};
const run = (c, a) => page.evaluate(([c, a]) => { try { window.__sheets.a.run(c, a); } catch (e) { return e.message; } }, [c, a]);
const idle = () => page.evaluate(() => window.__sheets.a.engine.idle()).then(() => page.waitForTimeout(250));
const shot = async (name) => { await page.screenshot({ path: OUT + name + '.png' }); console.log('shot', name); };
const want = (n) => !only || only.split(',').includes(n);

await ready('?single&seed=budget');

if (want('spill')) {
  await page.evaluate(() => {
    const c = window.__sheets.a, sid = c.sid, o = c.origin;
    c.ops.setCells(sid, 0, 6, [['Monate > 33.000 €'], ['=FILTER(A2:B13,B2:B13>33000)'], [null], [null], [null], [null], [null], [null], [null]], o, 'en');
    c.ops.setCells(sid, 0, 9, [['Sortiert'], ['=SORT(B2:B13,1,-1)']], o, 'en');
    c.ops.setCells(sid, 0, 11, [['Folge'], ['=SEQUENCE(5)']], o, 'en');
    c.ops.applyStyle(sid, { r0: 0, c0: 6, r1: 0, c1: 11 }, { font: { b: true } }, o);
    c.ops.applyStyle(sid, { r0: 1, c0: 7, r1: 12, c1: 7 }, { numFmt: '#,##0 "€"' }, o);
    c.ops.applyStyle(sid, { r0: 1, c0: 9, r1: 12, c1: 9 }, { numFmt: '#,##0 "€"' }, o);
  });
  await idle();
  await run('select', { range: 'H4' });
  await idle();
  await shot('01_spill_filter_sort');
}

if (want('comments')) {
  await page.evaluate(() => {
    const c = window.__sheets.a, sid = c.sid, o = c.origin;
    const id = c.ops.addComment(sid, 6, 1, { id: 'jonas', name: 'Jonas Keller', color: '#c2410c' }, 'Ist der Juli-Umsatz richtig? @Anna Berg', o, { known: ['Anna Berg'] });
    c.ops.replyComment(id, c.user, 'Ja, Sommerpause eingerechnet.', o);
    c.ops.setNote(sid, 2, 2, 'Inklusive Miete und Strom.', c.user, o);
  });
  await run('setActiveComment', { id: (await page.evaluate(() => window.__sheets.a.ops.listComments()[0].id)) });
  await idle();
  await shot('02_comment_thread');
  await run('closeCard');
  await run('select', { range: 'C3' });
  await run('insert.note');
  await idle();
  await shot('03_note');
  await run('closeCard');
  await run('select', { range: 'D5' });
  await run('insert.comment');
  await idle();
  await page.keyboard.type('Bitte prüfen, @J');
  await page.waitForTimeout(200);
  await shot('04_comment_draft_mention');
  await page.keyboard.press('Escape');
}

if (want('dialogs')) {
  for (const [cmd, args, name] of [
    ['formula.financial', undefined, '05_function_financial'],
    ['cells.format', undefined, '06_format_cells'],
    ['style.conditional', undefined, '07_cf_manager'],
    ['data.validation', undefined, '08_validation'],
    ['insert.pivot', undefined, '09_pivot_dialog'],
    ['data.sort', undefined, '10_sort'],
    ['data.removeDuplicates', undefined, '11_remove_duplicates'],
    ['review.protectRange', undefined, '12_protect'],
    ['page.setup', undefined, '13_page_setup'],
    ['formula.nameManager', undefined, '14_names'],
    ['style.cell', undefined, '15_cell_styles'],
    ['insert.link', undefined, '16_link'],
  ]) {
    await run('select', { range: cmd === 'data.sort' || cmd === 'data.removeDuplicates' ? 'B3' : 'B2:B13' });
    await run(cmd, args);
    await idle();
    await shot(name);
    await run('closeDialog');
  }
}

if (want('pivot')) {
  await run('select', { range: 'A1:C13' });
  await run('insert.pivot', { source: "'Budget 2027'!A1:C13", target: "'Budget 2027'!N1", rows: ['A'], values: [{ col: 'B', agg: 'sum' }, { col: 'C', agg: 'average' }] });
  await idle();
  await run('select', { range: 'N3' });
  await page.evaluate(() => { const c = window.__sheets.a; c.scrollRequest = { x: 900, y: 0 }; c.emit(); });
  await idle();
  await shot('17_pivot_output');
  await page.evaluate(() => { const c = window.__sheets.a; c.scrollRequest = { x: 0, y: 0 }; c.emit(); });
}

if (want('cells')) {
  await page.evaluate(() => {
    const c = window.__sheets.a, sid = c.sid, o = c.origin;
    c.ops.setCells(sid, 15, 0, [['Aufgabe', 'Erledigt', 'Status', 'Verlauf', 'Link'], ['Angebot', null, 'Offen', null, null], ['Rechnung', null, 'In Arbeit', null, null], ['Mahnung', null, 'Fertig', null, null]], o, 'en');
    c.ops.insertCheckboxes(sid, { r0: 16, c0: 1, r1: 18, c1: 1 }, o);
    c.ops.toggleCheckbox(sid, 17, 1, o);
    c.ops.addValidation(sid, { r0: 16, c0: 2, r1: 18, c1: 2 }, { kind: 'list', items: ['Offen', 'In Arbeit', 'Fertig'], display: 'chip', strict: true }, o);
    c.ops.setSparkline(sid, 16, 3, { type: 'line', sourceSid: sid, range: { r0: 1, c0: 1, r1: 12, c1: 1 } }, o);
    c.ops.setSparkline(sid, 17, 3, { type: 'column', sourceSid: sid, range: { r0: 1, c0: 3, r1: 12, c1: 3 } }, o);
    c.ops.setLink(sid, { r0: 16, c0: 4, r1: 16, c1: 4 }, 'https://chuk.chat', o, 'chuk.chat');
    c.ops.applyStyle(sid, { r0: 15, c0: 0, r1: 15, c1: 4 }, { font: { b: true } }, o);
    c.ops.setSize(sid, 'col', 3, 3, 140, o);
  });
  await run('select', { range: 'B18' });
  await idle();
  await shot('18_checkbox_chips_sparklines_links');
}

if (want('view')) {
  await page.evaluate(() => { const c = window.__sheets.a; c.ops.group(c.sid, 'row', 1, 6, c.origin); c.ops.group(c.sid, 'row', 2, 3, c.origin); c.layoutCache?.clear?.(); c.emit(); });
  await run('format.alternatingColors');
  await run('select', { range: 'E14' });
  await run('formula.tracePrecedents');
  await idle();
  await shot('19_groups_banding_trace');
  await run('formula.removeArrows');
  await run('view.zoom', { value: 150 });
  await run('view.gridlines', { value: false });
  await idle();
  await shot('20_zoom150_no_gridlines');
  await run('view.zoom', { value: 100 });
  await run('view.gridlines', { value: true });
  await run('page.orientation', { value: 'portrait' });
  await run('view.mode', { value: 'page' });
  await run('view.zoom', { value: 50 });
  await idle();
  await shot('21_page_layout_view');
  await run('view.mode', { value: 'normal' });
  await run('view.zoom', { value: 100 });
  await run('formula.showFormulas');
  await idle();
  await shot('22_show_formulas');
  await run('formula.showFormulas');
}

if (want('charts')) {
  await page.evaluate(() => {
    const c = window.__sheets.a, sid = c.sid, o = c.origin;
    const id = c.ops.addChart(sid, { type: 'combo', title: 'Umsatz und Marge', range: { r0: 0, c0: 0, r1: 12, c1: 2 }, at: { row: 20, col: 6 }, w: 560, h: 320 }, o);
    c.ops.updateChart(sid, id, { seriesTypes: ['column', 'line'], axisTitles: { x: 'Monat', y: 'Euro' } }, o);
    const id2 = c.ops.addChart(sid, { type: 'area', title: 'Kosten (Fläche)', range: { r0: 0, c0: 0, r1: 12, c1: 2 }, at: { row: 20, col: 12 }, w: 420, h: 320 }, o);
    c.ops.updateChart(sid, id2, { stacked: true }, o);
    const svg = 'data:image/svg+xml;base64,' + btoa('<svg xmlns="http://www.w3.org/2000/svg" width="200" height="120"><rect width="200" height="120" rx="8" fill="#dcfce7"/><circle cx="60" cy="60" r="34" fill="#16a34a"/><text x="110" y="66" font-family="sans-serif" font-size="18" fill="#14532d">Logo</text></svg>');
    c.ops.addImage(sid, { src: svg, mime: 'image/svg+xml', w: 200, h: 120, at: { row: 20, col: 1 } }, o);
    c.ops.addImage(sid, { src: '', mime: 'image/svg+xml', shape: 'arrow', w: 120, h: 60, at: { row: 27, col: 1 } }, o);
  });
  await page.evaluate(() => { const c = window.__sheets.a; c.scrollRequest = { x: 0, y: 420 }; c.emit(); });
  await idle();
  await page.waitForTimeout(400);
  await shot('23_combo_area_chart_image_shape');
  const id = await page.evaluate(() => [...window.__sheets.a.wb.charts(window.__sheets.a.sid).values()].find((x) => x.type === 'combo').id);
  await run('editChart', { id });
  await idle();
  await shot('24_chart_editor');
  await run('closeDialog');
  await page.evaluate(() => { const c = window.__sheets.a; c.scrollRequest = { x: 0, y: 0 }; c.emit(); });
}

if (want('protect')) {
  await page.evaluate(() => {
    const c = window.__sheets.a;
    c.ops.addProtection(c.sid, { r0: 1, c0: 1, r1: 12, c1: 2 }, { owner: 'jonas', ownerName: 'Jonas Keller', editors: [], description: 'Planzahlen' }, c.origin);
  });
  await run('select', { range: 'B4' });
  await page.locator('[data-grid-input]').focus();
  await page.keyboard.type('1');
  await idle();
  await shot('25_protected_range');
}

if (want('dark')) {
  await page.evaluate(() => document.documentElement.classList.add('dark'));
  await page.waitForTimeout(300);
  await shot('26_dark');
  await page.evaluate(() => document.documentElement.classList.remove('dark'));
}

if (want('mobile')) {
  const m = await browser.newContext({ viewport: { width: 412, height: 860 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const mp = await m.newPage();
  mp.on('pageerror', (e) => console.log('pageerror mobile', e.message));
  await mp.goto('http://localhost:5182/?single&seed=budget');
  await mp.waitForFunction(() => !!window.__sheets?.a);
  await mp.evaluate(() => window.__sheets.a.engine.idle());
  await mp.waitForTimeout(400);
  const box = await mp.locator('[data-grid]').boundingBox();
  await mp.touchscreen.tap(box.x + 120, box.y + 24 + 24 * 3 + 12);
  await mp.waitForTimeout(300);
  await mp.screenshot({ path: OUT + '27_mobile_handles.png' });
  console.log('shot 27_mobile_handles');
  await mp.evaluate(() => window.__sheets.a.setZoom(1.4));
  await mp.waitForTimeout(300);
  await mp.screenshot({ path: OUT + '28_mobile_zoom.png' });
  console.log('shot 28_mobile_zoom');
  await m.close();
}

console.log(errors.length ? 'ERRORS: ' + errors.join(' | ') : 'no page errors');
await browser.close();

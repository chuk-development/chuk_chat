/** Sample data like the mockup ("Budget 2027"), used by the demo and tests. */
import type { SheetOps } from './model/ops';

export const MONTHS = ['Jan', 'Feb', 'Mär', 'Apr', 'Mai', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dez'];
export const REVENUE = [28400, 30200, 31800, 33500, 34500, 35100, 33900, 32600, 36200, 37800, 38900, 39400];
export const COSTS = [24100, 25000, 26300, 27400, 28150, 28700, 27900, 26800, 29100, 30200, 31000, 31300];

export function seedBudget(ops: SheetOps, sid: string, origin: unknown): void {
  const wb = ops.wb;
  wb.doc.transact(() => {
    wb.meta(sid).set('name', 'Budget 2027');
    const rows: (string | number)[][] = [['Monat', 'Umsatz', 'Kosten', 'Gewinn', 'Marge']];
    MONTHS.forEach((m, i) => rows.push([m, REVENUE[i], COSTS[i], `=B${i + 2}-C${i + 2}`, `=D${i + 2}/B${i + 2}`]));
    rows.push(['Summe', '=SUM(B2:B13)', '=SUM(C2:C13)', '=SUM(D2:D13)', '=D14/B14']);
    ops.setCells(sid, 0, 0, rows, origin, 'en');
    ops.applyStyle(sid, { r0: 0, c0: 0, r1: 0, c1: 4 }, { font: { b: true } }, origin);
    ops.applyStyle(sid, { r0: 13, c0: 0, r1: 13, c1: 4 }, { font: { b: true } }, origin);
    ops.applyStyle(sid, { r0: 1, c0: 1, r1: 13, c1: 3 }, { numFmt: '#,##0 "€"' }, origin);
    ops.applyStyle(sid, { r0: 1, c0: 4, r1: 13, c1: 4 }, { numFmt: '0.0 %' }, origin);
    const k = ops.addSheet('Kosten', origin);
    ops.setCells(k, 0, 0, [['Posten', 'Priorität', 'Betrag'], ['Miete', 'Hoch', 1200.5], ['Strom', 'Mittel', 180.25], ['Internet', 'Niedrig', 49.99], ['Summe', null, '=SUM(C2:C4)']], origin, 'en');
    ops.applyStyle(k, { r0: 0, c0: 0, r1: 0, c1: 2 }, { font: { b: true } }, origin);
    ops.applyStyle(k, { r0: 1, c0: 2, r1: 4, c1: 2 }, { numFmt: '#,##0.00 "€"' }, origin);
    ops.addSheet('Diagramme', origin);
  }, origin);
}

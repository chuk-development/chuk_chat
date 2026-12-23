import * as Y from 'yjs';
import { Workbook } from '../src/model/workbook';
import { CalcEngine } from '../src/engine/engine';
import { SheetOps } from '../src/model/ops';
import { createSheetsToolset } from '../src/ai/toolset';
import { parseRange } from '../src/model/a1';

export function setup(doc = new Y.Doc()) {
  const wb = new Workbook(doc);
  wb.ensureInit('init');
  const engine = new CalcEngine(wb);
  const ops = new SheetOps(wb, engine);
  let active = wb.sheetIds()[0];
  const ai = createSheetsToolset({ wb, engine, ops, activeSheet: () => active });
  const sid = () => active;
  const at = (a1: string) => { const p = parseRange(a1)!; return { row: p.r0, col: p.c0, sid: p.sheet ? wb.sheetIdByName(p.sheet)! : active }; };
  const set = (a1: string, text: string, lang: 'de' | 'en' = 'de') => { const p = at(a1); ops.setCellInput(p.sid, p.row, p.col, text, 'user', lang); };
  const shown = (a1: string) => { const p = at(a1); return engine.formatted(p.sid, p.row, p.col); };
  const raw = (a1: string) => { const p = at(a1); return engine.raw(p.sid, p.row, p.col); };
  const text = (a1: string) => { const p = at(a1); return ops.editText(p.sid, p.row, p.col); };
  return { doc, wb, engine, ops, ai, sid, set, shown, raw, text, setActive: (s: string) => { active = s; } };
}

/** Two docs synced through update events (like two clients). */
export function pair() {
  const a = new Y.Doc(), b = new Y.Doc();
  a.on('update', (u: Uint8Array, o: unknown) => { if (o !== 'net') Y.applyUpdate(b, u, 'net'); });
  b.on('update', (u: Uint8Array, o: unknown) => { if (o !== 'net') Y.applyUpdate(a, u, 'net'); });
  return { a, b };
}

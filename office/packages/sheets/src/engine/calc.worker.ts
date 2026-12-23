/**
 * Calculation worker: a replica of the Y.Doc plus IronCalc with formulas.
 * The UI thread sends Yjs updates; the worker answers with the formula
 * results that changed. Recalculation never blocks the UI.
 */
import * as Y from 'yjs';
import init from '@ironcalc/wasm';
import { Workbook } from '../model/workbook';
import { CalcEngine } from './engine';

type In = { type: 'init'; wasm: string; state: Uint8Array; seq: number } | { type: 'update'; update: Uint8Array; seq: number } | { type: 'recalc'; seq: number };

let doc: Y.Doc | null = null;
let engine: CalcEngine | null = null;
let ready: Promise<void> | null = null;
const queue: Uint8Array[] = [];
let lastSeq = 0;
let scheduled = false;

function flush() {
  scheduled = false;
  if (!doc || !engine) return;
  if (queue.length) {
    const merged = queue.length === 1 ? queue[0] : Y.mergeUpdates(queue);
    queue.length = 0;
    Y.applyUpdate(doc, merged, 'main');
  }
  const changes = engine.collectResults();
  const v = engine.collectVirtual();
  postMessage({ type: 'results', seq: lastSeq, changes, evalMs: engine.lastEvalMs, virtual: v.changes, spills: v.spills, pivots: v.pivots });
}

self.onmessage = async (e: MessageEvent<In>) => {
  const m = e.data;
  if (m.type === 'init') {
    ready = (async () => {
      await init({ module_or_path: m.wasm });
      doc = new Y.Doc();
      Y.applyUpdate(doc, m.state, 'main');
      const wb = new Workbook(doc);
      engine = new CalcEngine(wb, { mode: 'calc-sci' });
    })();
    await ready;
    lastSeq = Math.max(lastSeq, m.seq);
    flush();
    return;
  }
  if (m.type === 'recalc') {
    await ready;
    lastSeq = Math.max(lastSeq, m.seq);
    engine?.recalculate();
    flush();
    return;
  }
  queue.push(m.update);
  lastSeq = Math.max(lastSeq, m.seq);
  await ready;
  if (!scheduled) { scheduled = true; setTimeout(flush, 0); }
};

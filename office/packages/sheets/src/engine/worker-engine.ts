/**
 * DisplayEngine: the UI thread's engine when a Worker is available. Values
 * and formats are shown at once; formula results come from the worker.
 */
import * as Y from 'yjs';
import wasmUrl from '@ironcalc/wasm/wasm_bg.wasm?url';
import { CalcEngine, type ResultChange, type SpillInfo, type VirtualChange } from './engine';
import type { Workbook } from '../model/workbook';

export class DisplayEngine extends CalcEngine {
  private worker: Worker;
  private seq = 0;
  private doneSeq = -1;
  private waiters: { seq: number; resolve: () => void }[] = [];
  private pending: Uint8Array[] = [];
  private flushQueued = false;
  /** Time of the last recalculation in the worker (ms). */
  workerEvalMs = 0;

  constructor(wb: Workbook) {
    super(wb, { mode: 'display' });
    this.worker = new Worker(new URL('./calc.worker.ts', import.meta.url), { type: 'module' });
    this.worker.onmessage = (e: MessageEvent<{ type: 'results'; seq: number; changes: ResultChange[]; evalMs: number; virtual: VirtualChange[]; spills: [string, SpillInfo[]][]; pivots: [string, { id: string; r0: number; c0: number; r1: number; c1: number; blocked: boolean }[]][] }>) => {
      const m = e.data;
      this.workerEvalMs = m.evalMs;
      this.applyResults(m.changes);
      this.applyVirtual(m.virtual ?? [], m.spills, m.pivots);
      this.doneSeq = Math.max(this.doneSeq, m.seq);
      this.waiters = this.waiters.filter((w) => { if (w.seq <= this.doneSeq) { w.resolve(); return false; } return true; });
    };
    this.worker.onerror = (e) => {
      // Without the worker no formula results arrive; say so and release waiters.
      console.error('Rechen-Worker fehlgeschlagen', e.message);
      this.doneSeq = Infinity;
      for (const w of this.waiters) w.resolve();
      this.waiters = [];
    };
    this.worker.postMessage({ type: 'init', wasm: new URL(wasmUrl, location.href).href, state: Y.encodeStateAsUpdate(wb.doc), seq: this.seq });
    wb.doc.on('update', this.onUpdate);
  }

  private onUpdate = (u: Uint8Array) => {
    this.pending.push(u);
    if (this.flushQueued) return;
    this.flushQueued = true;
    queueMicrotask(() => {
      this.flushQueued = false;
      const update = this.pending.length === 1 ? this.pending[0] : Y.mergeUpdates(this.pending);
      this.pending = [];
      this.worker.postMessage({ type: 'update', update, seq: ++this.seq });
    });
  };

  override idle(): Promise<void> {
    const target = this.seq + (this.pending.length ? 1 : 0);
    if (this.doneSeq >= target) return Promise.resolve();
    return new Promise((resolve) => this.waiters.push({ seq: target, resolve }));
  }

  /** Full recalculation in the worker. */
  override recalculate(): void {
    this.rebuild();
    this.worker.postMessage({ type: 'recalc', seq: ++this.seq });
  }

  override destroy(): void {
    this.wb.doc.off('update', this.onUpdate);
    this.worker.terminate();
    super.destroy();
  }
}

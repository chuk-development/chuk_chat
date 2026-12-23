/*
 * One entry for file imports into Sheets: limits, a wall-time budget, and
 * xlsx/ods parsing in a Web Worker when there is one (terminated when the
 * budget runs out). Without a worker (tests, Node, old WebViews) the same
 * code runs here with the budget checked between steps.
 */
import { ImportLimitError, LIMIT_MESSAGES, limitsWith, withTimeBudget, Deadline, type ImportLimits, type LimitCode } from '../security/limits';
import type { ParsedInput } from '../engine/engine';
import type { WorkbookData } from './data';

export interface RunImportOptions {
  limits?: Partial<ImportLimits>;
  /** false: never use a worker (default: use one when the page has Worker). */
  worker?: boolean;
  /** CSV only: typed-input parser of the engine. */
  parse?: (t: string, lang: 'de' | 'en') => ParsedInput;
  /** CSV only: sheet name. */
  name?: string;
}

let seq = 0;

function canUseWorker(opts: RunImportOptions): boolean {
  return opts.worker !== false && typeof Worker !== 'undefined' && typeof window !== 'undefined';
}

/** Time the worker may take to load its parser code (not the file's budget). */
const LOAD_TIMEOUT_MS = 120_000;

type Reply = { id: number; ok: boolean; loaded?: boolean; data?: WorkbookData; name?: string; code?: string; message?: string };

function inWorker(data: ArrayBuffer, format: string, limits: ImportLimits): Promise<WorkbookData> {
  let worker: Worker;
  try {
    worker = new Worker(new URL('./import.worker.ts', import.meta.url), { type: 'module' });
  } catch {
    return Promise.reject(Object.assign(new Error('no worker'), { workerFailed: true }));
  }
  const ask = (msg: Record<string, unknown>, transfer?: Transferable[]) => new Promise<Reply>((resolve, reject) => {
    const id = ++seq;
    worker.onmessage = (ev: MessageEvent<Reply>) => { if (ev.data.id === id) resolve(ev.data); };
    worker.onerror = (e) => { e.preventDefault?.(); reject(Object.assign(new Error('no worker'), { workerFailed: true })); };
    worker.postMessage({ ...msg, id }, transfer ?? []);
  });
  const fail = (r: Reply) => (r.name === 'ImportLimitError' ? new ImportLimitError(r.code as LimitCode, r.message ?? '') : new Error(r.message ?? 'Import fehlgeschlagen'));
  return (async () => {
    try {
      // 1. Parser code: may be slow on a cold page, does not depend on the file.
      const loaded = await withTimeBudget(ask({ kind: 'load', format }), LOAD_TIMEOUT_MS).catch(() => null);
      if (!loaded?.ok) throw Object.assign(new Error('no worker'), { workerFailed: true });
      // 2. The file, with the budget; on timeout the worker is terminated.
      const copy = data.slice(0);
      const r = await withTimeBudget(ask({ kind: 'parse', data: copy, format, limits }, [copy]), limits.timeBudgetMs, () => worker.terminate());
      if (!r.ok) throw fail(r);
      return r.data!;
    } finally {
      worker.terminate();
    }
  })();
}

/** Imports xlsx, xlsm, ods or csv/tsv/txt into plain workbook data. Throws ImportLimitError with a German message. */
export async function runImport(data: ArrayBuffer, format: string, opts: RunImportOptions = {}): Promise<WorkbookData> {
  const f = format.toLowerCase().replace(/^\./, '');
  const L = limitsWith(opts.limits);
  if (data.byteLength > L.maxFileBytes) throw new ImportLimitError('file_size', LIMIT_MESSAGES.fileSize(data.byteLength, L.maxFileBytes));
  const zipped = f === 'xlsx' || f === 'xlsm' || f === 'ods';
  if (zipped && canUseWorker(opts)) {
    try {
      return await inWorker(data, f === 'ods' ? 'ods' : 'xlsx', L);
    } catch (e) {
      // Only a worker that could not start falls back; a limit or a parse error is the answer.
      if (!(e as { workerFailed?: boolean }).workerFailed && (e as Error).message !== 'no worker') throw e;
    }
  }
  const deadline = new Deadline(L.timeBudgetMs);
  return withTimeBudget(async () => {
    if (f === 'xlsx' || f === 'xlsm') return (await import('./xlsx')).importXlsx(data, { limits: L, deadline });
    if (f === 'ods') return (await import('./csv-ods')).importOds(data, { limits: L, deadline });
    if (f === 'csv' || f === 'tsv' || f === 'txt') {
      if (!opts.parse) throw new Error('CSV braucht den Eingabe-Parser der Engine.');
      return (await import('./csv-ods')).importCsv(data, opts.parse, opts.name, { limits: L, deadline });
    }
    throw new Error(`Format nicht unterstützt: ${format}`);
  }, L.timeBudgetMs);
}

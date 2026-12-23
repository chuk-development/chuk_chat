/*
 * Parses xlsx and ods off the UI thread. Two steps: "load" loads the parser
 * code (its time does not count against the file's budget), then "parse".
 * The page terminates the worker when the budget runs out, so a hostile
 * file cannot freeze the tab.
 */
import type { ImportLimits } from '../security/limits';

type Req = { id: number; kind: 'load'; format: string } | { id: number; kind: 'parse'; data: ArrayBuffer; format: string; limits: ImportLimits };

const post = (m: unknown) => (self as unknown as Worker).postMessage(m);

self.onmessage = async (ev: MessageEvent<Req>) => {
  const req = ev.data;
  try {
    if (req.kind === 'load') {
      if (req.format === 'ods') await import('./csv-ods');
      else await (await import('./xlsx')).loadLibs();
      post({ id: req.id, ok: true, loaded: true });
      return;
    }
    const wd = req.format === 'ods'
      ? await (await import('./csv-ods')).importOds(req.data, { limits: req.limits })
      : await (await import('./xlsx')).importXlsx(req.data, { limits: req.limits });
    post({ id: req.id, ok: true, data: wd });
  } catch (e) {
    const err = e as { name?: string; code?: string; message?: string };
    post({ id: req.id, ok: false, name: err?.name, code: err?.code, message: String(err?.message ?? e) });
  }
};

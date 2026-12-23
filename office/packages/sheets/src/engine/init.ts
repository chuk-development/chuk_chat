/** Loads the IronCalc WASM module once (browser: fetch; Node/tests: initSync). */
import init from '@ironcalc/wasm';
import wasmUrl from '@ironcalc/wasm/wasm_bg.wasm?url';

let ready: Promise<void> | null = null;

export function initEngine(url: string = wasmUrl): Promise<void> {
  ready ??= init({ module_or_path: url }).then(() => undefined);
  return ready;
}

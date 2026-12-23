import fs from 'node:fs';
import { initSync } from '@ironcalc/wasm';

initSync({ module: fs.readFileSync(new URL('../node_modules/@ironcalc/wasm/wasm_bg.wasm', import.meta.url)) });

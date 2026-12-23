// Builds src/engine/functions.json: every function IronCalc knows, with the
// German name (from the IronCalc engine itself) and the argument list and
// description (from @ironcalc/workbook, MIT OR Apache-2.0).
import fs from 'node:fs';
import vm from 'node:vm';
import { createRequire } from 'node:module';
import { initSync, Model } from '@ironcalc/wasm';

const require = createRequire(import.meta.url);
const wasmPath = new URL('../node_modules/@ironcalc/wasm/wasm_bg.wasm', import.meta.url);
initSync({ module: fs.readFileSync(wasmPath) });

const src = fs.readFileSync(new URL('../node_modules/@ironcalc/workbook/dist/ironcalc.js', import.meta.url), 'utf8');
const start = src.indexOf('var kt = {');
if (start < 0) throw new Error('function table not found in @ironcalc/workbook');
let depth = 0, end = -1;
for (let j = start + 9; j < src.length; j++) {
  const c = src[j];
  if (c === '{') depth++;
  else if (c === '}') { depth--; if (depth === 0) { end = j; break; } }
}
const table = vm.runInNewContext('(' + src.slice(start + 9, end + 1) + ')');

const model = new Model('x', 'en', 'UTC', 'en');
const out = [];
for (const [key, info] of Object.entries(table)) {
  const en = key.toUpperCase();
  model.setLocale('en'); model.setLanguage('en');
  model.setUserInput(0, 1, 1, `=${en}()`);
  model.setLocale('de'); model.setLanguage('de');
  const content = model.getCellContent(0, 1, 1);
  const m = /^=([^(]+)\(/.exec(content);
  const de = m ? m[1] : en;
  const firstSentence = (info.description.match(/^.*?[.!?](\s|$)/)?.[0] ?? info.description).trim();
  out.push({ en, de, cat: info.category, args: info.args.map((a) => [a[0], a[1]]), desc: firstSentence });
}
out.sort((a, b) => a.en.localeCompare(b.en));
fs.writeFileSync(new URL('../src/engine/functions.json', import.meta.url), JSON.stringify(out));
console.log(`${out.length} functions, ${out.filter((f) => f.de !== f.en).length} with a German name`);

import fs from 'node:fs'
import { resolve } from 'node:path'
import { initSync } from '@ironcalc/wasm'

initSync({ module: fs.readFileSync(resolve(__dirname, '../../../packages/sheets/node_modules/@ironcalc/wasm/wasm_bg.wasm')) })

/**
 * Formula text tools: a small lexer that knows both English (canonical,
 * like xlsx) and German notation, translation between the two, finding and
 * shifting references, and the id encoding that makes stored formulas
 * survive concurrent row and column inserts.
 */
import fnList from '../engine/functions.json';
import { colIndex, colName, MAX_COLS, MAX_ROWS, quoteSheet } from './a1';

export type Lang = 'en' | 'de';

export interface FunctionInfo {
  en: string;
  de: string;
  cat: number;
  args: [string, string][];
  desc: string;
}

export const FUNCTIONS: FunctionInfo[] = fnList as FunctionInfo[];
const EN_TO_DE = new Map<string, string>();
const DE_TO_EN = new Map<string, string>();
for (const f of FUNCTIONS) {
  EN_TO_DE.set(f.en, f.de);
  if (!DE_TO_EN.has(f.de)) DE_TO_EN.set(f.de, f.en);
}
// Excel writes newer functions with a prefix in files.
const XLFN_PREFIX = /^_xlfn\.(_xlws\.)?/i;

export function functionInfo(name: string, lang: Lang): FunctionInfo | undefined {
  const up = name.toUpperCase().replace(XLFN_PREFIX, '');
  const en = lang === 'de' ? DE_TO_EN.get(up) ?? up : up;
  return FUNCTIONS.find((f) => f.en === en);
}

const ERRORS_EN = ['#NULL!', '#DIV/0!', '#VALUE!', '#REF!', '#NAME?', '#NUM!', '#N/A', '#SPILL!', '#CALC!', '#CIRC!', '#ERROR!', '#N/IMPL!'];
const ERRORS_DE = ['#NULL!', '#DIV/0!', '#WERT!', '#BEZUG!', '#NAME?', '#ZAHL!', '#NV', '#ÜBERLAUF!', '#CALC!', '#CIRC!', '#ERROR!', '#N/IMPL!'];
const ERR_EN_TO_DE = new Map(ERRORS_EN.map((e, i) => [e, ERRORS_DE[i]]));
const ERR_DE_TO_EN = new Map(ERRORS_DE.map((e, i) => [e, ERRORS_EN[i]]));
export const ERROR_VALUES = new Set([...ERRORS_EN, ...ERRORS_DE]);

const BOOL_EN_TO_DE: Record<string, string> = { TRUE: 'WAHR', FALSE: 'FALSCH' };
const BOOL_DE_TO_EN: Record<string, string> = { WAHR: 'TRUE', FALSCH: 'FALSE' };

export type TokKind =
  | 'ws' | 'str' | 'sheet' | 'num' | 'err' | 'func' | 'name' | 'bool'
  | 'cell' | 'col' | 'row' | 'op' | 'sep' | 'lparen' | 'rparen' | 'lbrace' | 'rbrace' | 'colon' | 'enc' | 'other';

export interface Tok { kind: TokKind; text: string; start: number; end: number }

const WORD_START = /[A-Za-z_\\$\u00C0-\u024F]/;
const WORD_CHAR = /[A-Za-z0-9_.$\u00C0-\u024F]/;
const CELL_RE = /^\$?([A-Za-z]{1,3})\$?(\d+)$/;
const COL_RE = /^\$?([A-Za-z]{1,3})$/;

function isCellWord(w: string): boolean {
  const m = CELL_RE.exec(w);
  if (!m) return false;
  return colIndex(m[1]) < MAX_COLS && parseInt(m[2], 10) >= 1 && parseInt(m[2], 10) <= MAX_ROWS;
}

/** Splits a formula (with or without the leading "=") into tokens. */
export function lex(f: string, lang: Lang): Tok[] {
  const dec = lang === 'de' ? ',' : '.';
  const sep = lang === 'de' ? ';' : ',';
  const toks: Tok[] = [];
  let i = 0;
  const n = f.length;
  const push = (kind: TokKind, start: number, end: number) => toks.push({ kind, text: f.slice(start, end), start, end });
  while (i < n) {
    const c = f[i];
    const s = i;
    if (c === ' ' || c === '\n' || c === '\t' || c === '\r') {
      while (i < n && /\s/.test(f[i])) i++;
      push('ws', s, i);
    } else if (c === '"') {
      i++;
      while (i < n) {
        if (f[i] === '"') { if (f[i + 1] === '"') { i += 2; continue; } i++; break; }
        i++;
      }
      push('str', s, i);
    } else if (c === "'") {
      i++;
      while (i < n) {
        if (f[i] === "'") { if (f[i + 1] === "'") { i += 2; continue; } i++; break; }
        i++;
      }
      if (f[i] === '!') { i++; push('sheet', s, i); } else push('other', s, i);
    } else if (c === '\u27E6') {
      const e = f.indexOf('\u27E7', i);
      i = e < 0 ? n : e + 1;
      push('enc', s, i);
    } else if (/[0-9]/.test(c) || (c === dec && /[0-9]/.test(f[i + 1] ?? ''))) {
      while (i < n && /[0-9]/.test(f[i])) i++;
      if (f[i] === dec && /[0-9]/.test(f[i + 1] ?? '')) { i++; while (i < n && /[0-9]/.test(f[i])) i++; }
      else if (f[i] === dec && !/[A-Za-z]/.test(f[i + 1] ?? '')) i++;
      if ((f[i] === 'e' || f[i] === 'E') && /[0-9+-]/.test(f[i + 1] ?? '')) {
        const save = i;
        i++;
        if (f[i] === '+' || f[i] === '-') i++;
        if (/[0-9]/.test(f[i] ?? '')) { while (i < n && /[0-9]/.test(f[i])) i++; } else i = save;
      }
      // A cell like "1A" does not exist; a following word char means a name like "1st".
      push('num', s, i);
    } else if (c === '#') {
      const errs = lang === 'de' ? ERRORS_DE : ERRORS_EN;
      const up = f.slice(i).toUpperCase();
      const hit = errs.find((e) => up.startsWith(e)) ?? ERRORS_EN.find((e) => up.startsWith(e));
      if (hit) { i += hit.length; push('err', s, i); } else { i++; push('op', s, i); }
    } else if (WORD_START.test(c)) {
      while (i < n && WORD_CHAR.test(f[i])) i++;
      // A lone "$" is not a word.
      if (f[s] === '$' && i === s + 1) { push('other', s, i); continue; }
      if (f[i] === '!') { i++; push('sheet', s, i); continue; }
      const w = f.slice(s, i);
      let j = i;
      while (j < n && f[j] === ' ') j++;
      if (f[i] === '(') push('func', s, i);
      else if (isCellWord(w)) push('cell', s, i);
      else if (COL_RE.test(w) && f[j] === ':' ) push('col', s, i);
      else if (COL_RE.test(w) && toks.length && lastNonWs(toks)?.kind === 'colon' && lastNonWs(toks, 1)?.kind === 'col') push('col', s, i);
      else if (/^(TRUE|FALSE|WAHR|FALSCH)$/i.test(w)) push('bool', s, i);
      else push('name', s, i);
    } else if (c === sep) { i++; push('sep', s, i); }
    else if (c === '(') { i++; push('lparen', s, i); }
    else if (c === ')') { i++; push('rparen', s, i); }
    else if (c === '{') { i++; push('lbrace', s, i); }
    else if (c === '}') { i++; push('rbrace', s, i); }
    else if (c === ':') { i++; push('colon', s, i); }
    else if (c === '<' || c === '>') {
      i++;
      if (f[i] === '=' || (c === '<' && f[i] === '>')) i++;
      push('op', s, i);
    } else if ('+-*/^&=%@'.includes(c)) { i++; push('op', s, i); }
    else { i++; push('other', s, i); }
  }
  // Row ranges like 3:5 are lexed as numbers; mark them.
  for (let k = 0; k < toks.length; k++) {
    const t = toks[k];
    if (t.kind === 'num' && /^\d+$/.test(t.text) && toks[k + 1]?.kind === 'colon' && toks[k + 2]?.kind === 'num' && /^\d+$/.test(toks[k + 2].text)) {
      const prev = toks[k - 1];
      if (!prev || prev.kind !== 'num') {
        t.kind = 'row';
        toks[k + 2].kind = 'row';
      }
    }
  }
  return toks;
}

function lastNonWs(toks: Tok[], skip = 0): Tok | undefined {
  let k = toks.length - 1;
  let left = skip;
  while (k >= 0) {
    if (toks[k].kind !== 'ws') { if (left === 0) return toks[k]; left--; }
    k--;
  }
  return undefined;
}

const DATE_LETTERS_DE = /[TJMhs]/;
const DATE_LETTERS_EN = /[dymhs]/i;

/** Splits a format code into parts outside and inside quotes/brackets (only outside parts are converted). */
function mapCode(code: string, fn: (plain: string) => string): string {
  let out = '', plain = '';
  for (let i = 0; i < code.length; i++) {
    const c = code[i];
    if (c === '"' || c === '[') {
      out += fn(plain); plain = '';
      const end = code.indexOf(c === '"' ? '"' : ']', i + 1);
      const j = end < 0 ? code.length - 1 : end;
      out += code.slice(i, j + 1);
      i = j;
    } else if (c === '\\') { out += fn(plain) + code.slice(i, i + 2); plain = ''; i++; }
    else plain += c;
  }
  return out + fn(plain);
}

/**
 * Number/date format codes inside TEXT() are localized in German Excel
 * ("TT.MM.JJJJ", "#.##0,00"); files and IronCalc use English codes.
 */
export function formatCodeToEn(code: string): string {
  const outside = mapCode(code, (p) => p.replace(/"/g, ''));
  const isDate = DATE_LETTERS_DE.test(outside.replace(/[€$£%#0,.\s-]/g, ''));
  return mapCode(code, (p) => {
    let x = p.replace(/T/g, 'd').replace(/J/g, 'y');
    if (isDate) x = x.replace(/M/g, 'm');
    else x = x.replace(/[.,]/g, (c) => (c === '.' ? ',' : '.'));
    return x;
  });
}

export function formatCodeToDe(code: string): string {
  const outside = mapCode(code, () => '');
  void outside;
  const plainAll = mapCode(code, (p) => p);
  const letters = plainAll.replace(/"[^"]*"|\[[^\]]*\]/g, '');
  const isDate = DATE_LETTERS_EN.test(letters.replace(/[€$£%#0,.\s-]/g, '').replace(/E[+-]/gi, ''));
  const hasTime = /[hs]/i.test(letters);
  return mapCode(code, (p) => {
    let x = p;
    if (isDate) {
      x = x.replace(/d/gi, 'T').replace(/y/gi, 'J');
      if (!hasTime) x = x.replace(/m/g, 'M');
    } else x = x.replace(/[.,]/g, (c) => (c === '.' ? ',' : '.'));
    return x;
  });
}

/**
 * Translates a formula between English (canonical) and German notation.
 * engine: the German text for IronCalc (format codes inside TEXT stay English).
 */
export function translate(f: string, from: Lang, to: Lang, engine = false): string {
  if (from === to) return f;
  const toks = lex(f, from);
  let out = '';
  const stack: { text: boolean; arg: number }[] = [];
  let pendingText = false;
  for (const t of toks) {
    if (t.kind === 'lparen') { stack.push({ text: pendingText, arg: 0 }); pendingText = false; }
    else if (t.kind === 'rparen') stack.pop();
    else if (t.kind === 'sep' && stack.length) stack[stack.length - 1].arg++;
    if (t.kind === 'func') pendingText = /^(_xlfn\.)?TEXT$/i.test(t.text);
    else if (t.kind !== 'ws' && t.kind !== 'lparen') pendingText = false;
    if (t.kind === 'str' && !engine && stack.length && stack[stack.length - 1].text && stack[stack.length - 1].arg === 1) {
      const inner = t.text.slice(1, -1).replace(/""/g, '"');
      const conv = to === 'en' ? formatCodeToEn(inner) : formatCodeToDe(inner);
      out += '"' + conv.replace(/"/g, '""') + '"';
      continue;
    }
    switch (t.kind) {
      case 'func': {
        const up = t.text.toUpperCase();
        if (to === 'de') {
          const bare = up.replace(XLFN_PREFIX, '');
          out += EN_TO_DE.get(bare) ?? t.text;
        } else {
          out += DE_TO_EN.get(up) ?? t.text;
        }
        break;
      }
      case 'sep': out += to === 'de' ? ';' : ','; break;
      case 'num': out += to === 'de' ? t.text.replace('.', ',') : t.text.replace(',', '.'); break;
      case 'bool': {
        const up = t.text.toUpperCase();
        out += to === 'de' ? BOOL_EN_TO_DE[up] ?? up : BOOL_DE_TO_EN[up] ?? up;
        break;
      }
      case 'err': {
        const up = t.text.toUpperCase();
        out += (to === 'de' ? ERR_EN_TO_DE.get(up) : ERR_DE_TO_EN.get(up)) ?? t.text;
        break;
      }
      case 'other':
        // In German, "," is the decimal sign; a stray English "," cannot appear.
        out += t.text;
        break;
      default: out += t.text;
    }
  }
  return out;
}

export interface RefPart { idx: number; abs: boolean }
export interface FormulaRef {
  /** Sheet name as written (unquoted), undefined = own sheet. */
  sheet?: string;
  kind: 'cell' | 'range' | 'cols' | 'rows';
  r0: RefPart; c0: RefPart; r1: RefPart; c1: RefPart;
  /** Character span in the formula text, sheet prefix included. */
  start: number;
  end: number;
}

function sheetFromTok(t: Tok): string {
  let s = t.text.slice(0, -1);
  if (s.startsWith("'")) s = s.slice(1, -1).replace(/''/g, "'");
  return s;
}

function cellParts(text: string): { r: RefPart; c: RefPart } {
  const m = /^(\$?)([A-Za-z]{1,3})(\$?)(\d+)$/.exec(text)!;
  return { c: { idx: colIndex(m[2]), abs: m[1] === '$' }, r: { idx: parseInt(m[4], 10) - 1, abs: m[3] === '$' } };
}

/** Finds all cell, range, column and row references in a formula. */
export function findRefs(f: string, lang: Lang): FormulaRef[] {
  const toks = lex(f, lang).filter((t) => t.kind !== 'ws');
  const refs: FormulaRef[] = [];
  for (let k = 0; k < toks.length; k++) {
    let t = toks[k];
    let sheet: string | undefined;
    let start = t.start;
    if (t.kind === 'sheet') {
      sheet = sheetFromTok(t);
      t = toks[++k];
      if (!t) break;
    }
    if (t.kind === 'cell') {
      const a = cellParts(t.text);
      if (toks[k + 1]?.kind === 'colon' && toks[k + 2]?.kind === 'cell') {
        const b = cellParts(toks[k + 2].text);
        refs.push({ sheet, kind: 'range', r0: a.r, c0: a.c, r1: b.r, c1: b.c, start, end: toks[k + 2].end });
        k += 2;
      } else {
        refs.push({ sheet, kind: 'cell', r0: a.r, c0: a.c, r1: a.r, c1: a.c, start, end: t.end });
      }
    } else if (t.kind === 'col' && toks[k + 1]?.kind === 'colon' && toks[k + 2]?.kind === 'col') {
      const pa = /^(\$?)([A-Za-z]+)$/.exec(t.text)!;
      const pb = /^(\$?)([A-Za-z]+)$/.exec(toks[k + 2].text)!;
      refs.push({
        sheet, kind: 'cols',
        c0: { idx: colIndex(pa[2]), abs: pa[1] === '$' }, c1: { idx: colIndex(pb[2]), abs: pb[1] === '$' },
        r0: { idx: 0, abs: true }, r1: { idx: MAX_ROWS - 1, abs: true }, start, end: toks[k + 2].end,
      });
      k += 2;
    } else if (t.kind === 'row' && toks[k + 1]?.kind === 'colon' && toks[k + 2]?.kind === 'row') {
      refs.push({
        sheet, kind: 'rows',
        r0: { idx: parseInt(t.text, 10) - 1, abs: false }, r1: { idx: parseInt(toks[k + 2].text, 10) - 1, abs: false },
        c0: { idx: 0, abs: true }, c1: { idx: MAX_COLS - 1, abs: true }, start, end: toks[k + 2].end,
      });
      k += 2;
    } else {
      start = -1;
    }
    void start;
  }
  // Refs in text spans: recompute start including sheet prefix.
  return refs;
}

function partA1Col(p: RefPart): string { return (p.abs ? '$' : '') + colName(p.idx); }
function partA1Row(p: RefPart): string { return (p.abs ? '$' : '') + (p.idx + 1); }

export function refToA1(r: Omit<FormulaRef, 'start' | 'end'>): string {
  const pre = r.sheet !== undefined ? quoteSheet(r.sheet) + '!' : '';
  switch (r.kind) {
    case 'cell': return pre + partA1Col(r.c0) + partA1Row(r.r0);
    case 'range': return pre + partA1Col(r.c0) + partA1Row(r.r0) + ':' + partA1Col(r.c1) + partA1Row(r.r1);
    case 'cols': return pre + partA1Col(r.c0) + ':' + partA1Col(r.c1);
    case 'rows': return pre + (r.r0.idx + 1) + ':' + (r.r1.idx + 1);
  }
}

function replaceRefs(f: string, lang: Lang, fn: (r: FormulaRef) => string): string {
  const refs = findRefs(f, lang);
  let out = '';
  let pos = 0;
  for (const r of refs) {
    out += f.slice(pos, r.start) + fn(r);
    pos = r.end;
  }
  return out + f.slice(pos);
}

/**
 * Shifts relative references by (dr, dc), as copy, paste and the fill
 * handle do. A reference that leaves the grid becomes #REF!.
 */
export function shiftFormula(f: string, lang: Lang, dr: number, dc: number): string {
  if (dr === 0 && dc === 0) return f;
  const refErr = lang === 'de' ? '#BEZUG!' : '#REF!';
  return replaceRefs(f, lang, (r) => {
    const mv = (p: RefPart, d: number, max: number): RefPart | null => {
      if (p.abs) return p;
      const idx = p.idx + d;
      return idx < 0 || idx >= max ? null : { idx, abs: false };
    };
    const n = { ...r };
    if (r.kind !== 'cols') {
      const a = mv(r.r0, dr, MAX_ROWS), b = mv(r.r1, dr, MAX_ROWS);
      if (!a || !b) return refErr;
      n.r0 = a; n.r1 = b;
    }
    if (r.kind !== 'rows') {
      const a = mv(r.c0, dc, MAX_COLS), b = mv(r.c1, dc, MAX_COLS);
      if (!a || !b) return refErr;
      n.c0 = a; n.c1 = b;
    }
    return refToA1(n);
  });
}

/** Maps between positions and stable row/column/sheet ids. */
export interface IdContext {
  /** Sheet id of the cell that holds the formula. */
  sheetId: string;
  sheetIdByName(name: string): string | undefined;
  sheetNameById(id: string): string | undefined;
  rowId(sheetId: string, idx: number): string | undefined;
  colId(sheetId: string, idx: number): string | undefined;
  rowIndex(sheetId: string, id: string): number | undefined;
  colIndex(sheetId: string, id: string): number | undefined;
}

const OPEN = '\u27E6';
const CLOSE = '\u27E7';

function encPart(p: RefPart, id: string | undefined): string {
  return (p.abs ? '$' : '') + (id ?? '#' + p.idx);
}

/**
 * Replaces A1 references (English formula) with id markers. Stored
 * formulas then follow their cells when rows or columns move.
 */
export function encodeRefs(f: string, ctx: IdContext): string {
  return replaceRefs(f, 'en', (r) => {
    let sid = ctx.sheetId;
    let pre = '';
    if (r.sheet !== undefined) {
      const id = ctx.sheetIdByName(r.sheet);
      if (!id) return refToA1(r); // unknown sheet: keep text, the engine shows #REF!
      sid = id;
      pre = id + '!';
    }
    const rowPart = (p: RefPart) => encPart(p, r.kind === 'cols' ? undefined : ctx.rowId(sid, p.idx));
    const colPart = (p: RefPart) => encPart(p, r.kind === 'rows' ? undefined : ctx.colId(sid, p.idx));
    const a = OPEN + pre + colPart(r.c0) + ',' + rowPart(r.r0) + CLOSE;
    if (r.kind === 'cell') return a;
    return a + ':' + OPEN + colPart(r.c1) + ',' + rowPart(r.r1) + CLOSE;
  });
}

interface DecPart { abs: boolean; idx: number | undefined; literal: boolean }

function decPart(s: string, resolve: (id: string) => number | undefined): DecPart {
  const abs = s.startsWith('$');
  const body = abs ? s.slice(1) : s;
  if (body.startsWith('#')) return { abs, idx: parseInt(body.slice(1), 10), literal: true };
  return { abs, idx: resolve(body), literal: false };
}

/** Turns id markers back into English A1 text at the current positions. */
export function decodeRefs(enc: string, ctx: IdContext): string {
  if (!enc.includes(OPEN)) return enc;
  const toks = lex(enc, 'en');
  let out = '';
  for (let k = 0; k < toks.length; k++) {
    const t = toks[k];
    if (t.kind !== 'enc') { out += t.text; continue; }
    const second = toks[k + 1]?.kind === 'colon' && toks[k + 2]?.kind === 'enc' ? toks[k + 2] : undefined;
    const parse = (body: string, sidDefault: string) => {
      let sid = sidDefault;
      let explicit = false;
      const bang = body.indexOf('!');
      if (bang >= 0) { sid = body.slice(0, bang); body = body.slice(bang + 1); explicit = true; }
      const [cp, rp] = body.split(',');
      return {
        sid, explicit,
        c: decPart(cp, (id) => ctx.colIndex(sid, id)),
        r: decPart(rp, (id) => ctx.rowIndex(sid, id)),
      };
    };
    const a = parse(t.text.slice(1, -1), ctx.sheetId);
    const sheetName = a.explicit ? ctx.sheetNameById(a.sid) : undefined;
    if (a.explicit && sheetName === undefined) {
      out += '#REF!';
      if (second) k += 2;
      continue;
    }
    const pre = sheetName !== undefined ? quoteSheet(sheetName) + '!' : '';
    if (!second) {
      if (a.c.idx === undefined || a.r.idx === undefined) { out += '#REF!'; continue; }
      out += pre + (a.c.abs ? '$' : '') + colName(a.c.idx) + (a.r.abs ? '$' : '') + (a.r.idx + 1);
      continue;
    }
    const b = parse(second.text.slice(1, -1), a.sid);
    k += 2;
    if (a.r.literal && b.r.literal && a.r.idx === 0 && b.r.idx === MAX_ROWS - 1) {
      if (a.c.idx === undefined || b.c.idx === undefined) { out += '#REF!'; continue; }
      out += pre + (a.c.abs ? '$' : '') + colName(a.c.idx) + ':' + (b.c.abs ? '$' : '') + colName(b.c.idx);
      continue;
    }
    if (a.c.literal && b.c.literal && a.c.idx === 0 && b.c.idx === MAX_COLS - 1) {
      if (a.r.idx === undefined || b.r.idx === undefined) { out += '#REF!'; continue; }
      out += pre + (a.r.idx + 1) + ':' + (b.r.idx + 1);
      continue;
    }
    if (a.c.idx === undefined || a.r.idx === undefined || b.c.idx === undefined || b.r.idx === undefined) { out += '#REF!'; continue; }
    out += pre + (a.c.abs ? '$' : '') + colName(a.c.idx) + (a.r.abs ? '$' : '') + (a.r.idx + 1) + ':'
      + (b.c.abs ? '$' : '') + colName(b.c.idx) + (b.r.abs ? '$' : '') + (b.r.idx + 1);
  }
  return out;
}

/** Ids a stored formula refers to (for rewriting when rows are deleted). */
export interface EncRef { sid?: string; col: string; row: string; start: number; end: number }

export function encodedRefs(enc: string): EncRef[] {
  const out: EncRef[] = [];
  const re = /\u27E6([^\u27E7]*)\u27E7/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(enc))) {
    let body = m[1];
    let sid: string | undefined;
    const bang = body.indexOf('!');
    if (bang >= 0) { sid = body.slice(0, bang); body = body.slice(bang + 1); }
    const [col, row] = body.split(',');
    out.push({ sid, col, row, start: m.index, end: m.index + m[0].length });
  }
  return out;
}

/** Names of the functions used in a formula (English). */
export function functionsUsed(f: string, lang: Lang): string[] {
  return lex(f, lang).filter((t) => t.kind === 'func').map((t) => {
    const up = t.text.toUpperCase().replace(XLFN_PREFIX, '');
    return lang === 'de' ? DE_TO_EN.get(up) ?? up : up;
  });
}

/** Functions Excel stores with the _xlfn. prefix. */
const XLFN_FUNCS = new Set([
  'XLOOKUP', 'XMATCH', 'IFS', 'SWITCH', 'CONCAT', 'TEXTJOIN', 'MAXIFS', 'MINIFS', 'IFNA', 'FILTER', 'SORT', 'SORTBY', 'UNIQUE',
  'SEQUENCE', 'LET', 'RANDARRAY', 'XOR', 'DAYS', 'ISOWEEKNUM', 'FORECAST.LINEAR', 'STDEV.S', 'STDEV.P', 'VAR.S', 'VAR.P',
  'CEILING.MATH', 'FLOOR.MATH', 'NORM.DIST', 'NORM.INV', 'NORM.S.DIST', 'NORM.S.INV', 'T.TEST', 'T.DIST', 'T.INV', 'T.INV.2T',
  'CHISQ.DIST', 'CHISQ.TEST', 'F.DIST', 'F.TEST', 'BINOM.DIST', 'POISSON.DIST', 'EXPON.DIST', 'GAMMA.DIST', 'LOGNORM.DIST',
  'MODE.SNGL', 'MODE.MULT', 'PERCENTILE.INC', 'PERCENTILE.EXC', 'QUARTILE.INC', 'QUARTILE.EXC', 'RANK.EQ', 'RANK.AVG',
  'ARRAYTOTEXT', 'VALUETOTEXT', 'TEXTBEFORE', 'TEXTAFTER', 'TEXTSPLIT', 'VSTACK', 'HSTACK', 'TOCOL', 'TOROW', 'TAKE', 'DROP',
  'CHOOSECOLS', 'CHOOSEROWS', 'EXPAND', 'WRAPROWS', 'WRAPCOLS', 'BITAND', 'BITOR', 'BITXOR', 'BITLSHIFT', 'BITRSHIFT',
  'IMAGE', 'LAMBDA', 'MAP', 'REDUCE', 'SCAN', 'BYROW', 'BYCOL', 'MAKEARRAY', 'ISOMITTED', 'GAMMA', 'GAUSS', 'PHI', 'SHEET', 'SHEETS',
  'FORMULATEXT', 'ISFORMULA', 'NUMBERVALUE', 'UNICHAR', 'UNICODE', 'ACOT', 'ACOTH', 'COT', 'COTH', 'CSC', 'CSCH', 'SEC', 'SECH',
  'ARABIC', 'BASE', 'DECIMAL', 'COMBINA', 'PERMUTATIONA', 'PDURATION', 'RRI', 'ENCODEURL', 'FILTERXML', 'WEBSERVICE',
]);

/** English formula as written into an xlsx file (with _xlfn. prefixes). */
export function toFileFormula(enFormula: string): string {
  const body = enFormula.startsWith('=') ? enFormula.slice(1) : enFormula;
  const toks = lex(body, 'en');
  return toks.map((t) => (t.kind === 'func' && XLFN_FUNCS.has(t.text.toUpperCase()) ? '_xlfn.' + t.text.toUpperCase() : t.text)).join('');
}

/** Formula from a file (no "=", maybe _xlfn.) to canonical English. */
export function fromFileFormula(fileFormula: string): string {
  const toks = lex(fileFormula, 'en');
  return '=' + toks.map((t) => (t.kind === 'func' ? t.text.replace(XLFN_PREFIX, '') : t.text)).join('');
}

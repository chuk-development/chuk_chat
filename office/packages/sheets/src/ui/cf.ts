/** Conditional formatting: what a rule does to one cell. */
import type { CalcEngine } from '../engine/engine';
import type { RangePos } from '../model/a1';
import type { CellStyle, CfRule } from '../model/types';
import { splitKey, type Workbook } from '../model/workbook';

export interface CfEffect { fill?: string; color?: string; bold?: boolean; bar?: { color: string; frac: number } }

function hexToRgb(h: string): [number, number, number] {
  const n = parseInt(h.replace('#', ''), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}
function mix(a: string, b: string, t: number): string {
  const x = hexToRgb(a), y = hexToRgb(b);
  const c = x.map((v, i) => Math.round(v + (y[i] - v) * t));
  return '#' + c.map((v) => v.toString(16).padStart(2, '0')).join('');
}

interface Prepared { rule: CfRule; range: RangePos; min: number; max: number; mid: number }

/** Caches rule ranges and min/max per engine version. */
export class CfEvaluator {
  private cache = new Map<string, { version: number; list: Prepared[] }>();
  constructor(private wb: Workbook, private engine: CalcEngine) {}

  private prepared(sid: string): Prepared[] {
    const hit = this.cache.get(sid);
    if (hit && hit.version === this.engine.version) return hit.list;
    const list: Prepared[] = [];
    const rules = [...this.wb.cf(sid).values()].sort((a, b) => a.priority - b.priority);
    const o = this.wb.order(sid);
    for (const rule of rules) {
      const range = this.wb.fromIdRange(sid, rule.range);
      if (!range) continue;
      let min = Infinity, max = -Infinity, mid = 0;
      if (rule.kind === 'scale' || rule.kind === 'dataBar') {
        const nums: number[] = [];
        for (const key of this.wb.cells(sid).keys()) {
          const [r, c] = splitKey(key);
          const ri = o.rowIdx.get(r), ci = o.colIdx.get(c);
          if (ri === undefined || ci === undefined || ri < range.r0 || ri > range.r1 || ci < range.c0 || ci > range.c1) continue;
          const v = this.engine.raw(sid, ri, ci);
          if (typeof v === 'number') nums.push(v);
        }
        if (nums.length) {
          min = Math.min(...nums); max = Math.max(...nums);
          const s = [...nums].sort((a, b) => a - b);
          mid = s.length % 2 ? s[(s.length - 1) / 2] : (s[s.length / 2 - 1] + s[s.length / 2]) / 2;
        }
      }
      list.push({ rule, range, min, max, mid });
    }
    this.cache.set(sid, { version: this.engine.version, list });
    return list;
  }

  /** True when the sheet has rules (to skip work while drawing). */
  has(sid: string): boolean { return this.wb.cf(sid).size > 0; }

  effect(sid: string, row: number, col: number): CfEffect | null {
    const list = this.prepared(sid);
    if (!list.length) return null;
    let out: CfEffect | null = null;
    for (const p of list) {
      const r = p.range;
      if (row < r.r0 || row > r.r1 || col < r.c0 || col > r.c1) continue;
      const rule = p.rule;
      const v = this.engine.raw(sid, row, col);
      if (rule.kind === 'scale') {
        if (typeof v !== 'number' || !isFinite(p.min)) continue;
        let fill: string;
        if (rule.mid) {
          fill = v <= p.mid ? mix(rule.min, rule.mid, p.mid === p.min ? 1 : (v - p.min) / (p.mid - p.min)) : mix(rule.mid, rule.max, p.max === p.mid ? 1 : (v - p.mid) / (p.max - p.mid));
        } else fill = mix(rule.min, rule.max, p.max === p.min ? 1 : (v - p.min) / (p.max - p.min));
        out = { ...(out as CfEffect | null), fill: (out as CfEffect | null)?.fill ?? fill };
      } else if (rule.kind === 'dataBar') {
        if (typeof v !== 'number' || !isFinite(p.min)) continue;
        const lo = Math.min(0, p.min);
        const frac = p.max === lo ? 1 : (v - lo) / (p.max - lo);
        out = { ...(out as CfEffect | null), bar: { color: rule.color, frac: Math.max(0, Math.min(1, frac)) } };
      } else if (rule.kind === 'cellIs') {
        if (typeof v !== 'number') continue;
        const a = rule.a, b = rule.b ?? rule.a;
        const ok = rule.op === 'gt' ? v > a : rule.op === 'lt' ? v < a : rule.op === 'ge' ? v >= a : rule.op === 'le' ? v <= a
          : rule.op === 'eq' ? v === a : rule.op === 'ne' ? v !== a : rule.op === 'between' ? v >= Math.min(a, b) && v <= Math.max(a, b)
            : v < Math.min(a, b) || v > Math.max(a, b);
        if (ok) out = applyStyle(out, rule.style);
      } else if (rule.kind === 'text') {
        const t = this.engine.formatted(sid, row, col).toLowerCase();
        const q = rule.value.toLowerCase();
        const ok = rule.op === 'contains' ? t.includes(q) : rule.op === 'notContains' ? !t.includes(q) : rule.op === 'begins' ? t.startsWith(q) : t.endsWith(q);
        if (ok) out = applyStyle(out, rule.style);
      }
    }
    return out;
  }
}

function applyStyle(out: CfEffect | null, s: CellStyle): CfEffect {
  return { ...out, fill: out?.fill ?? s.fill, color: out?.color ?? s.font?.color, bold: out?.bold ?? s.font?.b };
}

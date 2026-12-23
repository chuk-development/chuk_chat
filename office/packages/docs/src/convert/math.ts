/**
 * LaTeX (the editor's equation format) -> Typst math and -> plain Unicode
 * (docx linear math). Covers the common school and office cases: fractions,
 * roots, powers, indices, Greek letters, operators, relations, arrows, sums,
 * integrals, \text and simple fonts. Unknown commands become text.
 */

const GREEK = 'alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega'.split(' ')
const GREEK_UP = 'Gamma Delta Theta Lambda Xi Pi Sigma Upsilon Phi Psi Omega'.split(' ')
const GREEK_UNI: Record<string, string> = {
  alpha: 'α', beta: 'β', gamma: 'γ', delta: 'δ', epsilon: 'ε', varepsilon: 'ε', zeta: 'ζ', eta: 'η', theta: 'θ', iota: 'ι', kappa: 'κ', lambda: 'λ', mu: 'μ', nu: 'ν', xi: 'ξ', omicron: 'ο', pi: 'π', rho: 'ρ', sigma: 'σ', tau: 'τ', upsilon: 'υ', phi: 'φ', varphi: 'φ', chi: 'χ', psi: 'ψ', omega: 'ω',
  Gamma: 'Γ', Delta: 'Δ', Theta: 'Θ', Lambda: 'Λ', Xi: 'Ξ', Pi: 'Π', Sigma: 'Σ', Upsilon: 'Υ', Phi: 'Φ', Psi: 'Ψ', Omega: 'Ω',
}

/** command -> [typst, unicode] */
const SYMBOLS: Record<string, [string, string]> = {
  cdot: ['dot.op', '·'],
  times: ['times', '×'],
  div: ['div', '÷'],
  pm: ['plus.minus', '±'],
  mp: ['minus.plus', '∓'],
  le: ['<=', '≤'],
  leq: ['<=', '≤'],
  ge: ['>=', '≥'],
  geq: ['>=', '≥'],
  neq: ['!=', '≠'],
  ne: ['!=', '≠'],
  approx: ['approx', '≈'],
  equiv: ['equiv', '≡'],
  sim: ['tilde.op', '∼'],
  propto: ['prop', '∝'],
  infty: ['infinity', '∞'],
  sum: ['sum', '∑'],
  prod: ['product', '∏'],
  int: ['integral', '∫'],
  oint: ['integral.cont', '∮'],
  partial: ['diff', '∂'],
  nabla: ['nabla', '∇'],
  to: ['->', '→'],
  rightarrow: ['->', '→'],
  leftarrow: ['<-', '←'],
  Rightarrow: ['=>', '⇒'],
  Leftarrow: ['arrow.l.double', '⇐'],
  leftrightarrow: ['<->', '↔'],
  Leftrightarrow: ['<=>', '⇔'],
  in: ['in', '∈'],
  notin: ['in.not', '∉'],
  subset: ['subset', '⊂'],
  subseteq: ['subset.eq', '⊆'],
  cup: ['union', '∪'],
  cap: ['sect', '∩'],
  forall: ['forall', '∀'],
  exists: ['exists', '∃'],
  emptyset: ['emptyset', '∅'],
  ldots: ['dots', '…'],
  dots: ['dots', '…'],
  cdots: ['dots.c', '⋯'],
  degree: ['degree', '°'],
  circ: ['compose', '∘'],
  angle: ['angle', '∠'],
  perp: ['perp', '⊥'],
  parallel: ['parallel', '∥'],
  neg: ['not', '¬'],
  land: ['and', '∧'],
  lor: ['or', '∨'],
  quad: ['quad', ' '],
  qquad: ['wide', '  '],
}

const FUNCS = new Set(['sin', 'cos', 'tan', 'cot', 'sec', 'csc', 'arcsin', 'arccos', 'arctan', 'sinh', 'cosh', 'tanh', 'log', 'ln', 'lg', 'exp', 'lim', 'max', 'min', 'sup', 'inf', 'det', 'gcd', 'mod'])

type Tok = { t: 'cmd'; v: string } | { t: 'ch'; v: string } | { t: 'open' } | { t: 'close' } | { t: 'sup' } | { t: 'sub' } | { t: 'optopen' } | { t: 'optclose' }

function tokenize(s: string): Tok[] {
  const out: Tok[] = []
  for (let i = 0; i < s.length; i++) {
    const c = s[i]
    if (c === '\\') {
      const m = /^\\([A-Za-z]+|.)/.exec(s.slice(i))
      if (m) {
        out.push({ t: 'cmd', v: m[1] })
        i += m[0].length - 1
        continue
      }
    }
    if (c === '{') out.push({ t: 'open' })
    else if (c === '}') out.push({ t: 'close' })
    else if (c === '^') out.push({ t: 'sup' })
    else if (c === '_') out.push({ t: 'sub' })
    else out.push({ t: 'ch', v: c })
  }
  return out
}

interface Out {
  typst: string
  text: string
}

class Parser {
  i = 0
  constructor(private toks: Tok[]) {}
  peek() {
    return this.toks[this.i]
  }
  /** One argument: a group or a single token. */
  arg(): Out {
    const t = this.toks[this.i]
    if (!t) return { typst: '', text: '' }
    if (t.t === 'open') {
      this.i++
      const r = this.seq('close')
      this.i++
      return r
    }
    return this.atom()
  }
  /** Optional [n] argument (raw characters). */
  opt(): string | null {
    const t = this.toks[this.i]
    if (t?.t !== 'ch' || t.v !== '[') return null
    let s = ''
    this.i++
    while (this.i < this.toks.length) {
      const x = this.toks[this.i++]
      if (x.t === 'ch' && x.v === ']') break
      if (x.t === 'ch') s += x.v
    }
    return s
  }
  atom(): Out {
    const t = this.toks[this.i++]
    if (!t) return { typst: '', text: '' }
    if (t.t === 'ch') {
      const c = t.v
      if (c === ' ') return { typst: ' ', text: ' ' }
      if (/[A-Za-z]/.test(c)) return { typst: ` ${c} `, text: c }
      if (/[0-9.,]/.test(c)) return { typst: c, text: c }
      if ('+-=<>()[]|!/:;\''.includes(c)) return { typst: c === '/' ? ' slash ' : c === ':' ? ' colon ' : c === ';' ? ' semi ' : c === '\'' ? "'" : ` ${c} `, text: c }
      return { typst: ` "${c.replace(/"/g, '\\"')}" `, text: c }
    }
    if (t.t === 'cmd') return this.command(t.v)
    if (t.t === 'open') {
      const r = this.seq('close')
      this.i++
      return { typst: `(${r.typst})`, text: r.text }
    }
    return { typst: '', text: '' }
  }
  command(name: string): Out {
    if (name === 'frac' || name === 'dfrac' || name === 'tfrac') {
      const a = this.arg()
      const b = this.arg()
      return { typst: ` frac(${a.typst}, ${b.typst}) `, text: `(${a.text})/(${b.text})` }
    }
    if (name === 'sqrt') {
      const n = this.opt()
      const a = this.arg()
      return n ? { typst: ` root(${n}, ${a.typst}) `, text: `${n}√(${a.text})` } : { typst: ` sqrt(${a.typst}) `, text: `√(${a.text})` }
    }
    if (name === 'text' || name === 'mathrm' || name === 'textrm' || name === 'operatorname') {
      const raw = this.rawGroup()
      return name === 'mathrm' || name === 'operatorname' ? { typst: ` upright("${raw}") `, text: raw } : { typst: ` "${raw.replace(/"/g, '\\"')}" `, text: raw }
    }
    if (name === 'mathbf' || name === 'boldsymbol') {
      const a = this.arg()
      return { typst: ` bold(${a.typst}) `, text: a.text }
    }
    if (name === 'mathit') {
      const a = this.arg()
      return { typst: ` italic(${a.typst}) `, text: a.text }
    }
    if (name === 'vec') {
      const a = this.arg()
      return { typst: ` arrow(${a.typst}) `, text: `${a.text}⃗` }
    }
    if (name === 'bar' || name === 'overline') {
      const a = this.arg()
      return { typst: ` overline(${a.typst}) `, text: `${a.text}̄` }
    }
    if (name === 'hat') {
      const a = this.arg()
      return { typst: ` hat(${a.typst}) `, text: `${a.text}̂` }
    }
    if (name === 'left' || name === 'right') {
      const d = this.toks[this.i++]
      const v = d?.t === 'ch' ? d.v : d?.t === 'cmd' ? (d.v === '{' ? '{' : d.v === '}' ? '}' : d.v === '|' ? '‖' : '') : ''
      if (v === '.') return { typst: '', text: '' }
      const ty = v === '{' ? ' { ' : v === '}' ? ' } ' : v === '(' || v === ')' || v === '[' || v === ']' || v === '|' ? ` ${v} ` : ''
      return { typst: ty, text: v }
    }
    if (name === ',' || name === ';' || name === ':' || name === '!' || name === ' ') return { typst: ' thin ', text: ' ' }
    if (name === '{' || name === '}') return { typst: ` \\${name} `, text: name }
    if (name === '\\') return { typst: ' \\ ', text: '\n' }
    if (name === '%' || name === '$' || name === '&' || name === '#' || name === '_') return { typst: ` "${name}" `, text: name }
    if (GREEK.includes(name) || GREEK_UP.includes(name) || name === 'varepsilon' || name === 'varphi') {
      const ty = name === 'varepsilon' ? 'epsilon.alt' : name === 'varphi' ? 'phi.alt' : name
      return { typst: ` ${ty} `, text: GREEK_UNI[name] ?? name }
    }
    if (SYMBOLS[name]) return { typst: ` ${SYMBOLS[name][0]} `, text: SYMBOLS[name][1] }
    if (FUNCS.has(name)) return { typst: ` ${name} `, text: name }
    return { typst: ` "${name}" `, text: name }
  }
  rawGroup(): string {
    const t = this.toks[this.i]
    if (t?.t !== 'open') {
      const a = this.atom()
      return a.text
    }
    this.i++
    let depth = 1
    let s = ''
    while (this.i < this.toks.length && depth > 0) {
      const x = this.toks[this.i++]
      if (x.t === 'open') depth++
      else if (x.t === 'close') {
        depth--
        if (!depth) break
      } else if (x.t === 'ch') s += x.v
      else if (x.t === 'cmd') s += x.v.length === 1 ? x.v : '\\' + x.v
    }
    return s
  }
  seq(until?: 'close'): Out {
    let typst = ''
    let text = ''
    while (this.i < this.toks.length) {
      const t = this.toks[this.i]
      if (until && t.t === until) break
      if (t.t === 'sup' || t.t === 'sub') {
        this.i++
        const a = this.arg()
        typst += `${t.t === 'sup' ? '^' : '_'}(${a.typst.trim()})`
        text += t.t === 'sup' ? (a.text.length === 1 ? `^${a.text}` : `^(${a.text})`) : a.text.length === 1 ? `_${a.text}` : `_(${a.text})`
        continue
      }
      const a = this.atom()
      typst += a.typst
      text += a.text
    }
    return { typst, text }
  }
}

function convert(latex: string): Out {
  const p = new Parser(tokenize(latex.trim()))
  const r = p.seq()
  const typst = r.typst
    .replace(/\s+/g, ' ')
    .replace(/ \^/g, '^')
    .replace(/ _/g, '_')
    .replace(/\( /g, '(')
    .replace(/ \)/g, ')')
    .replace(/ ,/g, ',')
    .trim()
  return { typst, text: r.text.replace(/\s+/g, ' ').trim() }
}

/** Typst math markup (without the dollar signs). */
export function latexToTypst(latex: string): string {
  const t = convert(latex).typst
  return t || '""'
}

/** Linear Unicode text, e.g. for docx (Word shows it in a math run). */
export function latexToText(latex: string): string {
  return convert(latex).text
}

import { describe, expect, it } from 'vitest';
import { setup } from './helpers';
import { translate, shiftFormula, findRefs } from '../src/model/formula';

/** Data used by the cases (German input, like a user types it). */
function sheet() {
  const s = setup();
  const data: [string, string][] = [
    ['A1', '10'], ['A2', '20'], ['A3', '30'], ['A4', '40'], ['A5', '50'],
    ['B1', 'Apfel'], ['B2', 'Birne'], ['B3', 'Kirsche'], ['B4', 'Apfel'], ['B5', 'Birne'],
    ['C1', '0,5'], ['C2', '-2,25'], ['C3', '1.234,5'], ['C4', '3'], ['C5', '4'],
    ['D1', '24.12.2026'], ['D2', '01.01.2027'],
    ['E1', 'Hallo Welt'], ['E2', '  Text mit Leerzeichen  '], ['E3', 'WAHR'],
  ];
  for (const [a, v] of data) s.set(a, v);
  return s;
}

// [German formula, expected shown value (German formatting)]
const CASES: [string, string][] = [
  // arithmetic and operators
  ['=1+2', '3'], ['=10-4*2', '2'], ['=(10-4)*2', '12'], ['=2^10', '1024'], ['=7/2', '3,5'], ['=-A1', '-10'],
  ['=A1&"x"', '10x'], ['="a"&"b"', 'ab'], ['=1=1', 'WAHR'], ['=1<>1', 'FALSCH'], ['=A1>=10', 'WAHR'], ['=50%', '0,5'],
  ['=0,1+0,2', '0,3'], ['=1/3*3', '1'], ['=1E3', '1000'],
  // math
  ['=SUMME(A1:A5)', '150'], ['=SUMME(A1;A2;5)', '35'], ['=SUMME(A:A)', '150'], ['=MITTELWERT(A1:A5)', '30'], ['=MIN(A1:A5)', '10'],
  ['=MAX(A1:A5)', '50'], ['=ANZAHL(A1:B5)', '5'], ['=ANZAHL2(A1:B5)', '10'], ['=ANZAHLLEEREZELLEN(F1:F3)', '3'],
  ['=PRODUKT(A1:A3)', '6000'], ['=RUNDEN(2,345;2)', '2,35'], ['=ABRUNDEN(2,999;1)', '2,9'], ['=AUFRUNDEN(2,001;0)', '3'],
  ['=GANZZAHL(-2,5)', '-3'], ['=KÜRZEN(-2,7)', '-2'], ['=REST(10;3)', '1'], ['=ABS(C2)', '2,25'], ['=WURZEL(16)', '4'],
  ['=POTENZ(2;8)', '256'], ['=PI()', '3,141592654'], ['=EXP(0)', '1'], ['=LN(1)', '0'], ['=LOG10(1000)', '3'],
  ['=SUMMEWENN(B1:B5;"Apfel";A1:A5)', '50'], ['=SUMMEWENNS(A1:A5;B1:B5;"Birne";A1:A5;">20")', '50'],
  ['=ZÄHLENWENN(B1:B5;"Apfel")', '2'], ['=ZÄHLENWENNS(A1:A5;">15";A1:A5;"<45")', '3'], ['=MITTELWERTWENN(B1:B5;"Birne";A1:A5)', '35'],
  ['=SUMMENPRODUKT(A1:A3;C4:C5;C4:C5)', '#WERT!'], ['=SUMMENPRODUKT(A1:A2;C4:C5)', '110'], ['=VORZEICHEN(-5)', '-1'],
  ['=GERADE(3)', '4'], ['=UNGERADE(2)', '3'], ['=FAKULTÄT(5)', '120'], ['=GGT(12;18)', '6'], ['=KGV(4;6)', '12'],
  ['=RUNDEN(1234,5678;-2)', '1200'], ['=MEDIAN(A1:A5)', '30'], ['=STABW.S(A1:A5)', '15,811388301'], ['=KGRÖSSTE(A1:A5;2)', '40'],
  ['=KKLEINSTE(A1:A5;2)', '20'], ['=RANG.GLEICH(A2;A1:A5)', '4'], ['=SIN(0)', '0'], ['=COS(0)', '1'],
  // logic
  ['=WENN(A1>5;"groß";"klein")', 'groß'], ['=WENN(A1>50;"groß";"klein")', 'klein'], ['=UND(A1>5;A2>5)', 'WAHR'],
  ['=ODER(A1>50;A2>50)', 'FALSCH'], ['=NICHT(WAHR)', 'FALSCH'], ['=WENNFEHLER(1/0;"Fehler")', 'Fehler'],
  ['=WENNS(A1>40;"a";A1>5;"b")', 'b'], ['=XODER(WAHR;FALSCH)', 'WAHR'], ['=WENNNV(SVERWEIS(99;A1:B5;2;FALSCH);"keins")', 'keins'],
  // lookup
  ['=SVERWEIS(30;A1:B5;2;FALSCH)', 'Kirsche'], ['=WVERWEIS(20;A1:A5;1;FALSCH)', '#NV'], ['=INDEX(B1:B5;3)', 'Kirsche'],
  ['=VERGLEICH(40;A1:A5;0)', '4'], ['=XVERWEIS("Kirsche";B1:B5;A1:A5)', '30'], ['=WAHL(2;"a";"b";"c")', 'b'],
  ['=ZEILE(A3)', '3'], ['=SPALTE(C1)', '3'], ['=ZEILEN(A1:A5)', '5'], ['=SPALTEN(A1:C1)', '3'], ['=INDIREKT("A2")', '20'],
  ['=BEREICH.VERSCHIEBEN(A1;2;0)', '30'], ['=SVERWEIS(99;A1:B5;2;FALSCH)', '#NV'],
  // text
  ['=LÄNGE(E1)', '10'], ['=LINKS(E1;5)', 'Hallo'], ['=RECHTS(E1;4)', 'Welt'], ['=TEIL(E1;7;2)', 'We'], ['=GROSS(E1)', 'HALLO WELT'],
  ['=KLEIN(E1)', 'hallo welt'], ['=GLÄTTEN(E2)', 'Text mit Leerzeichen'], ['=VERKETTEN("a";"b";"c")', 'abc'],
  ['=TEXTVERKETTEN("-";WAHR;"a";"b")', 'a-b'], ['=WECHSELN(E1;"Welt";"Du")', 'Hallo Du'], ['=FINDEN("W";E1)', '7'],
  ['=SUCHEN("welt";E1)', '7'], ['=WIEDERHOLEN("ab";3)', 'ababab'], ['=GROSS2("hallo welt")', 'Hallo Welt'], ['=IDENTISCH("a";"A")', 'FALSCH'],
  ['=WERT("12")', '12'], ['=ZEICHEN(65)', 'A'], ['=CODE("A")', '65'], ['=ERSETZEN(E1;1;5;"Hi")', 'Hi Welt'],
  // dates
  ['=DATUM(2026;12;24)', '24.12.2026'], ['=JAHR(D1)', '2026'], ['=MONAT(D1)', '12'], ['=TAG(D1)', '24'], ['=D2-D1', '8'],
  ['=WOCHENTAG(D1;2)', '4'], ['=EDATUM(D1;1)', '46411'], ['=MONATSENDE(D1;0)', '46387'], ['=TAGE(D2;D1)', '8'],
  ['=NETTOARBEITSTAGE(D1;D2)', '7'], ['=ISOKALENDERWOCHE(D1)', '52'], ['=JAHR(DATUM(2026;1;1)+365)', '2027'],
  // info and errors
  ['=ISTZAHL(A1)', 'WAHR'], ['=ISTTEXT(B1)', 'WAHR'], ['=ISTLEER(F9)', 'WAHR'], ['=ISTFEHLER(1/0)', 'WAHR'], ['=1/0', '#DIV/0!'],
  ['=WURZEL(-1)', '#ZAHL!'], ['=UNBEKANNT(1)', '#NAME?'], ['="a"+1', '#WERT!'],
  // financial and statistics
  ['=RMZ(5%/12;60;10000)', '-188,71 €'], ['=ZW(5%;10;-100)', '1.257,79 €'], ['=BW(5%;10;-100)', '772,173492918'],
  ['=KORREL(A1:A5;C1:C5)', '0,003512027'], ['=VAR.S(A1:A5)', '250'], ['=TREND(A1:A3;C4:C6)', '17,692307692'],
];

describe('formulas (IronCalc, German notation)', () => {
  const s = sheet();
  it.each(CASES.map((c, i) => [i, ...c]))('#%i %s → %s', (i, f, expected) => {
    // a fresh cell per case: formats a formula picks stay in its cell (Excel)
    s.set(`H${(i as number) + 1}`, f as string);
    expect(s.shown(`H${(i as number) + 1}`)).toBe(expected);
  });
  it('has at least 100 cases', () => { expect(CASES.length).toBeGreaterThanOrEqual(100); });
});

describe('German number formats', () => {
  const s = setup();
  const cases: [string, string, string][] = [
    ['1234,56', '1234,56', 'general'], ['1.234,56 €', '1.234,56 €', 'currency'], ['12,5 %', '12,50 %', 'percent'],
    ['24.12.2026', '24.12.2026', 'date'], ['-3,5', '-3,5', 'negative'], ['1,5E-7', '1,50E-07', 'scientific'],
    ['5 €', '5 €', 'whole euro'], ['WAHR', 'WAHR', 'boolean'],
  ];
  it.each(cases.map((c, i) => [i, ...c]))('#%i %s shows %s (%s)', (i, input, out) => {
    s.set(`B${(i as number) + 1}`, input as string);
    expect(s.shown(`B${(i as number) + 1}`)).toBe(out);
  });
  it('formats with codes like Excel', () => {
    s.set('A1', '1234567,891');
    const fmt = (f: string) => { s.ops.applyStyle(s.sid(), { r0: 0, c0: 0, r1: 0, c1: 0 }, { numFmt: f }, 'u'); return s.shown('A1'); };
    expect(fmt('#,##0.00 "€"')).toBe('1.234.567,89 €');
    expect(fmt('0.0 %')).toBe('123456789,1 %');
    expect(fmt('#,##0')).toBe('1.234.568');
    expect(fmt('0.00E+00')).toBe('1,23E+06');
    s.set('A1', '-5');
    expect(fmt('#,##0.00\\ "€";[Red]\\-#,##0.00\\ "€"')).toBe('-5,00 €');
  });
  it('keeps full precision in raw values', () => {
    s.set('A1', '=1/3');
    expect(s.raw('A1')).toBeCloseTo(1 / 3, 13);
    s.set('A1', '=123456789012345');
    expect(s.raw('A1')).toBe(123456789012345);
  });
});

describe('errors and circular references', () => {
  it('detects a circular reference', () => {
    const s = setup();
    s.set('A1', '=B1+1');
    s.set('B1', '=A1+1');
    expect(s.shown('A1')).toBe('#CIRC!');
    expect(s.raw('B1')).toBe('#CIRC!');
  });
  it('shows #REF! when the referenced row is deleted', () => {
    const s = setup();
    s.set('A1', '5');
    s.set('B2', '=A1*2');
    s.ops.deleteRows(s.sid(), 0, 1, 'u');
    expect(s.shown('B1')).toBe('#BEZUG!');
    expect(s.text('B1')).toBe('=#BEZUG!*2');
  });
});

describe('recalculation', () => {
  it('recomputes dependents after a change and only evaluates once per transaction', () => {
    const s = setup();
    s.set('A1', '1');
    s.set('A2', '=A1*2');
    s.set('A3', '=A2+A1');
    const v0 = s.engine.version;
    s.set('A1', '5');
    expect(s.engine.version).toBe(v0 + 1);
    expect(s.shown('A3')).toBe('15');
    s.doc.transact(() => { s.ops.setCells(s.sid(), 0, 0, [[1], [2], [3]], 'u', 'en'); s.ops.setCells(s.sid(), 0, 1, [[4]], 'u', 'en'); }, 'u');
    expect(s.engine.version).toBe(v0 + 2);
  });
});

describe('formula text tools', () => {
  it('translates between English and German', () => {
    const pairs: [string, string][] = [
      ['=SUM(A1,B2:C3)*1.5', '=SUMME(A1;B2:C3)*1,5'],
      ['=IF(AND(A1>1,TRUE),"a,b",VLOOKUP(1,A:B,2,FALSE))', '=WENN(UND(A1>1;WAHR);"a,b";SVERWEIS(1;A:B;2;FALSCH))'],
      ["=SUM('My Sheet'!A1:B2)", "=SUMME('My Sheet'!A1:B2)"],
      ['=IFERROR(1/0,#N/A)', '=WENNFEHLER(1/0;#NV)'],
      ['=COUNTIFS(A1:A9,">2",B1:B9,"<>x")', '=ZÄHLENWENNS(A1:A9;">2";B1:B9;"<>x")'],
    ];
    for (const [en, de] of pairs) {
      expect(translate(en, 'en', 'de')).toBe(de);
      expect(translate(de, 'de', 'en')).toBe(en);
    }
  });
  it('shifts relative references', () => {
    expect(shiftFormula('=A1+$B$2+C$3+$D4', 'en', 2, 1)).toBe('=B3+$B$2+D$3+$D6');
    expect(shiftFormula('=SUM(A1:A3)', 'en', -1, 0)).toBe('=SUM(#REF!)');
    expect(shiftFormula('=SUM(A:A)+3:3', 'en', 1, 1)).toBe('=SUM(B:B)+4:4');
  });
  it('finds references with sheet names', () => {
    const refs = findRefs("=SUMME('Kosten 2027'!B2:B9;A1)", 'de');
    expect(refs.map((r) => [r.sheet, r.kind])).toEqual([['Kosten 2027', 'range'], [undefined, 'cell']]);
  });
});

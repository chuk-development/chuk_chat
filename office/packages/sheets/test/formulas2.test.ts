/** Round 2: 100+ more formula cases (German notation) incl. dynamic arrays (spill). */
import { describe, expect, it } from 'vitest';
import { setup } from './helpers';
import { FUNCTIONS } from '../src/model/formula';
import { FUNCTIONS_DE, germanHelp } from '../src/engine/functions-de';

function sheet() {
  const s = setup();
  const data: [string, string][] = [
    ['A1', '10'], ['A2', '20'], ['A3', '30'], ['A4', '40'], ['A5', '50'],
    ['B1', 'Apfel'], ['B2', 'Birne'], ['B3', 'Kirsche'], ['B4', 'Apfel'], ['B5', 'Birne'],
    ['C1', '3'], ['C2', '1'], ['C3', '2'], ['C4', '5'], ['C5', '4'],
    ['D1', '15.03.2027'], ['D2', '01.01.2027'], ['D3', '14:30'],
    ['E1', 'Max Mustermann'], ['E2', 'a,b,c'], ['E3', 'Straße 12'],
    ['F1', '1'], ['F2', '0'], ['F3', ''],
  ];
  for (const [a, v] of data) s.set(a, v);
  return s;
}

// [German formula, expected shown value]
const SCALAR: [string, string][] = [
  // math and rounding
  ['=SUMME(A1:A5)/ANZAHL(A1:A5)', '30'], ['=SUMMENPRODUKT(A1:A5;C1:C5)', '510'], ['=QUADRATESUMME(C1:C3)', '14'],
  ['=VRUNDEN(17;5)', '15'], ['=OBERGRENZE(4,2;0,5)', '4,5'], ['=UNTERGRENZE(4,7;0,5)', '4,5'], ['=RUNDEN(-2,5;0)', '-3'],
  ['=KÜRZEN(3,14159;2)', '3,14'], ['=QUOTIENT(17;5)', '3'], ['=REST(-7;3)', '2'], ['=POTENZ(10;-2)', '0,01'],
  ['=WURZEL(2)^2', '2'], ['=LOG(8;2)', '3'], ['=GRAD(PI())', '180'], ['=BOGENMASS(180)', '3,141592654'],
  ['=KOMBINATIONEN(5;2)', '10'], ['=VARIATIONEN(5;2)', '20'], ['=RÖMISCH(2027)', 'MMXXVII'], ['=ARABISCH("XIV")', '14'],
  ['=BASIS(255;16)', 'FF'], ['=DEZIMAL("FF";16)', '255'], ['=TEILERGEBNIS(9;A1:A5)', '150'], ['=TEILERGEBNIS(1;A1:A3)', '20'],
  ['=PRODUKT(C1:C5)', '120'], ['=SUMMEWENN(C1:C5;">2")', '12'], ['=ZÄHLENWENN(B1:B5;"*e")', '3'],
  // statistics
  ['=MAXWENNS(A1:A5;B1:B5;"Apfel")', '40'], ['=MINWENNS(A1:A5;B1:B5;"Birne")', '20'], ['=MITTELWERTWENNS(A1:A5;C1:C5;">=3")', '33,333333333'],
  ['=STABW.N(C1:C5)', '1,414213562'], ['=VAR.P(C1:C5)', '2'], ['=MODALWERT.EINF(1;2;2;3)', '2'], ['=QUARTILE.INKL(A1:A5;1)', '20'],
  ['=QUANTIL.INKL(A1:A5;0,5)', '30'], ['=RANG.GLEICH(C3;C1:C5;1)', '2'], ['=GESTUTZTMITTEL(A1:A5;0,4)', '30'], ['=STEIGUNG(A1:A5;C1:C5)', '6'],
  ['=ACHSENABSCHNITT(A1:A5;C1:C5)', '12'], ['=BESTIMMTHEITSMASS(A1:A5;C1:C5)', '0,36'], ['=ANZAHL2(B1:B5;F3)', '5'], ['=MEDIAN(C1:C4)', '2,5'],
  ['=KGRÖSSTE(C1:C5;1)+KKLEINSTE(C1:C5;1)', '6'], ['=MITTELABW(C1:C5)', '1,2'],
  // logic and information
  ['=WENN(UND(A1>5;ODER(A2<0;A3=30));"ja";"nein")', 'ja'], ['=ERSTERWERT(C2;1;"eins";2;"zwei";"sonst")', 'eins'],
  ['=WENNS(C1=1;"a";C1=3;"c")', 'c'], ['=NICHT(ISTLEER(A1))', 'WAHR'], ['=ISTGERADE(C3)', 'WAHR'], ['=ISTUNGERADE(C3)', 'FALSCH'],
  ['=ISTFORMEL(A1)', 'FALSCH'], ['=ISTNV(SVERWEIS("x";B1:B5;1;FALSCH))', 'WAHR'], ['=ISTTEXT(E1)', 'WAHR'], ['=N(WAHR)', '1'],
  ['=TYP("a")', '2'], ['=FEHLER.TYP(#NV)', '7'], ['=WENNFEHLER(WURZEL(-4);"negativ")', 'negativ'], ['=LET(x;5;y;x*2;x+y)', '15'],
  // lookup
  ['=INDEX(A1:C5;2;3)', '1'], ['=VERGLEICH("Kirsche";B1:B5;0)', '3'], ['=XVERWEIS(30;A1:A5;B1:B5)', 'Kirsche'],
  ['=XVERWEIS(35;A1:A5;B1:B5;"keins")', 'keins'], ['=XVERWEIS(35;A1:A5;B1:B5;;-1)', 'Kirsche'], ['=XMATCH(40;A1:A5)', '4'],
  ['=WAHL(C2;"x";"y")', 'x'], ['=VERWEIS(25;A1:A5;B1:B5)', 'Birne'], ['=SVERWEIS(25;A1:B5;2;WAHR)', 'Birne'],
  ['=ADRESSE(2;3)', '$C$2'], ['=ADRESSE(2;3;4)', 'C2'], ['=INDIREKT("B"&C3)', 'Birne'], ['=SPALTEN(A1:E1)*ZEILEN(A1:A3)', '15'],
  ['=SUMME(BEREICH.VERSCHIEBEN(A1;1;0;3;1))', '90'], ['=FORMELTEXT(A1)', '#NV'],
  // text
  ['=TEXT(1234,5;"#.##0,00 €")', '1.234,50 €'], ['=TEXT(D1;"TT.MM.JJJJ")', '15.03.2027'], ['=TEXTVOR(E1;" ")', 'Max'], ['=TEXTNACH(E1;" ")', 'Mustermann'],
  ['=TEXTVERKETTEN(", ";WAHR;B1:B3)', 'Apfel, Birne, Kirsche'], ['=TEXTKETTE(B1;"-";B2)', 'Apfel-Birne'], ['=LÄNGE(E3)', '9'],
  ['=GROSS2(KLEIN("HALLO WELT"))', 'Hallo Welt'], ['=WECHSELN("a-b-c";"-";"+";2)', 'a-b+c'], ['=TEXT(0,256;"0,0 %")', '25,6 %'],
  ['=WERT("1.234,5")', '1234,5'], ['=ZAHLENWERT("1,234.5";".";",")', '1234,5'], ['=SÄUBERN("a"&ZEICHEN(7)&"b")', 'ab'], ['=UNICODE("€")', '8364'],
  ['=WIEDERHOLEN("-";5)', '-----'], ['=IDENTISCH(B1;"Apfel")', 'WAHR'], ['=FINDEN("ß";E3)', '5'], ['=TEIL(E1;5;4)', 'Must'],
  // dates and times
  ['=JAHR(D1)', '2027'], ['=MONAT(D1)', '3'], ['=TAG(EDATUM(D1;1))', '15'], ['=TAG(MONATSENDE(D1;0))', '31'], ['=WOCHENTAG(D1;2)', '1'],
  ['=KALENDERWOCHE(D1;21)', '11'], ['=STUNDE(D3)', '14'], ['=MINUTE(D3)', '30'], ['=TAGE(D1;D2)', '73'], ['=DATEDIF(D2;D1;"m")', '2'],
  ['=NETTOARBEITSTAGE(D2;D1)', '52'], ['=TEXT(ARBEITSTAG(D2;5);"TT.MM.JJJJ")', '08.01.2027'], ['=BRTEILJAHRE(D2;D1;1)', '0,2'],
  ['=TEXT(DATUM(2027;2;30);"TT.MM.JJJJ")', '02.03.2027'], ['=ZEIT(25;0;0)', '0,041666667'], ['=TEXT(ZEITWERT("18:45");"hh:mm")', '18:45'],
  // finance
  ['=RUNDEN(ZINS(12;-100;1000);4)', '0,0292'], ['=RUNDEN(ZZR(1%;-100;1000);2)', '10,59'], ['=RUNDEN(NBW(10%;-1000;500;700);2)', '30,05'],
  ['=RUNDEN(IKV({-1000;600;600});4)', '0,1307'], ['=LIA(10000;1000;9)', '1.000,00 €'], ['=RUNDEN(EFFEKTIV(5%;12);5)', '0,05116'],
  ['=RUNDEN(KAPZ(5%;1;10;-1000);2)', '79,5'], ['=RUNDEN(ZINSZ(5%;1;10;-1000);2)', '50'],
];

// Dynamic arrays: [formula in H1, expected shown values of H1, H2, … (and I1… for 2D: [row][col])]
const SPILL: [string, string[][]][] = [
  ['=SEQUENZ(4)', [['1'], ['2'], ['3'], ['4']]],
  ['=SEQUENZ(2;3;10;5)', [['10', '15', '20'], ['25', '30', '35']]],
  ['=SORTIEREN(C1:C5)', [['1'], ['2'], ['3'], ['4'], ['5']]],
  ['=SORTIEREN(C1:C5;1;-1)', [['5'], ['4'], ['3'], ['2'], ['1']]],
  ['=SORTIERENNACH(B1:B5;C1:C5;1)', [['Birne'], ['Kirsche'], ['Apfel'], ['Birne'], ['Apfel']]],
  ['=EINDEUTIG(B1:B5)', [['Apfel'], ['Birne'], ['Kirsche']]],
  ['=FILTER(A1:A5;C1:C5>2)', [['10'], ['40'], ['50']]],
  ['=FILTER(B1:B5;A1:A5>100;"keine")', [['keine']]],
  ['=MTRANS(A1:A3)', [['10', '20', '30']]],
  ['=A1:A3*2', [['20'], ['40'], ['60']]],
  ['=A1:A3+C1:C3', [['13'], ['21'], ['32']]],
  ['=TEXTTRENNEN(E2;",")', [['a', 'b', 'c']]],
  ['=ZEILEN(EINDEUTIG(B1:B5))', [['3']]],
  ['=SUMME(FILTER(A1:A5;B1:B5="Apfel"))', [['50']]],
  ['=INDEX(SORTIEREN(A1:A5;1;-1);1)', [['50']]],
];

describe('formulas round 2 (German notation)', () => {
  const s = sheet();
  it.each(SCALAR.map((c, i) => [i, ...c]))('#%i %s → %s', (i, f, expected) => {
    s.set(`J${(i as number) + 1}`, f as string);
    expect(s.shown(`J${(i as number) + 1}`)).toBe(expected);
  });
  it('has at least 100 scalar cases plus spill cases', () => {
    expect(SCALAR.length).toBeGreaterThanOrEqual(100);
    expect(SCALAR.length + SPILL.length).toBeGreaterThanOrEqual(115);
  });
});

describe('dynamic arrays (spill) cases', () => {
  it.each(SPILL.map((c, i) => [i, c[0], c[1]] as const))('#%i %s', (_i, f, grid) => {
    const s = sheet();
    s.set('H1', f);
    const cols = ['H', 'I', 'J', 'K'];
    grid.forEach((line, r) => line.forEach((v, c) => expect(s.shown(`${cols[c]}${r + 1}`)).toBe(v)));
    // nothing more below or to the right
    expect(s.shown(`H${grid.length + 1}`)).toBe('');
  });
  it('a spill blocked by a value shows #ÜBERLAUF! and the spill area follows its anchor on edits', () => {
    const s = sheet();
    s.set('H3', 'x');
    s.set('H1', '=SEQUENZ(5)');
    expect(s.shown('H1')).toBe('#ÜBERLAUF!');
    s.set('H3', '');
    expect(s.shown('H5')).toBe('5');
    s.set('H1', '=SEQUENZ(2)');
    expect([s.shown('H2'), s.shown('H3')]).toEqual(['2', '']);
    s.set('H1', '');
    expect(s.shown('H2')).toBe('');
  });
  it('two spills next to each other, one depends on the other', () => {
    const s = sheet();
    s.set('H1', '=SEQUENZ(3)');
    s.set('I1', '=H1:H3*10');
    expect([s.shown('I1'), s.shown('I3')]).toEqual(['10', '30']);
    s.set('H1', '=SEQUENZ(3;1;5)');
    expect(s.shown('I3')).toBe('70');
  });
  it('spill on another sheet reads this sheet', () => {
    const s = sheet();
    const o = s.ops.addSheet('Zwei', 'u');
    s.ops.setCellInput(o, 0, 0, '=SORTIEREN(Tabelle1!A1:A3;1;-1)', 'u');
    expect(s.engine.formatted(o, 2, 0)).toBe('10');
  });
});

describe('TEXT() format codes: German in the cell, English in storage', () => {
  it('translates codes both ways and keeps them English for IronCalc', async () => {
    const { translate, formatCodeToEn, formatCodeToDe } = await import('../src/model/formula');
    expect(formatCodeToEn('TT.MM.JJJJ')).toBe('dd.mm.yyyy');
    expect(formatCodeToEn('#.##0,00 €')).toBe('#,##0.00 €');
    expect(formatCodeToEn('TTTT, T. MMMM JJJJ')).toBe('dddd, d. mmmm yyyy');
    expect(formatCodeToEn('hh:mm')).toBe('hh:mm');
    expect(formatCodeToDe('dd.mm.yyyy')).toBe('TT.MM.JJJJ');
    expect(formatCodeToDe('#,##0.00 "Stk."')).toBe('#.##0,00 "Stk."');
    expect(translate('=TEXT(A1;"TT.MM.JJJJ")', 'de', 'en')).toBe('=TEXT(A1,"dd.mm.yyyy")');
    expect(translate('=TEXT(A1,"dd.mm.yyyy")', 'en', 'de')).toBe('=TEXT(A1;"TT.MM.JJJJ")');
    expect(translate('=TEXT(A1,"dd.mm.yyyy")', 'en', 'de', true)).toBe('=TEXT(A1;"dd.mm.yyyy")');
    expect(translate('=VERKETTEN("TT.MM";1)', 'de', 'en')).toBe('=CONCATENATE("TT.MM",1)');
    const s = sheet();
    s.set('H1', '=TEXT(D1;"TT.MM.JJJJ")');
    expect(s.text('H1')).toBe('=TEXT(D1;"TT.MM.JJJJ")');
    expect(s.ops.formulaText(s.sid(), (s.wb.getCell(s.sid(), 0, 7) as { f: string }).f, 'en')).toBe('=TEXT(D1,"dd.mm.yyyy")');
  });
});

describe('German function help', () => {
  it('covers at least 300 functions, all of them known to IronCalc', () => {
    const keys = Object.keys(FUNCTIONS_DE);
    expect(keys.length).toBeGreaterThanOrEqual(300);
    const known = new Set(FUNCTIONS.map((f) => f.en));
    expect(keys.filter((k) => !known.has(k))).toEqual([]);
    for (const k of keys) expect(FUNCTIONS_DE[k][0].length).toBeGreaterThan(10);
  });
  it('has German argument names', () => {
    expect(germanHelp('VLOOKUP')?.args).toEqual(['Suchkriterium', 'Matrix', 'Spaltenindex', '[Bereich_Verweis]']);
    expect(germanHelp('SUM')?.desc).toContain('Addiert');
    expect(germanHelp('BESSELJ')).toBeNull();
  });
});

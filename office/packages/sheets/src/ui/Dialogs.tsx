/**
 * The package dialogs (the app's ribbon opens them through commands):
 * insert function, format cells, name manager, conditional formatting,
 * data validation, pivot table, sort, text to columns, remove duplicates,
 * protection, link, symbol, chart editor, page setup, sparkline, cell styles.
 */
import { ArrowDown, ArrowUp, Plus, Trash2, X } from 'lucide-react';
import { useMemo, useState, type ReactNode } from 'react';
import { cellA1, colName, normRange, parseRange, quoteSheet, rangeA1 } from '../model/a1';
import { decodeRefs, FUNCTIONS, functionInfo } from '../model/formula';
import { CELL_STYLES, splitText, type StylePatch } from '../model/ops';
import { AGG_LABEL } from '../model/pivot';
import type { BorderSide, CellStyle, CfRule, ChartSpec, ChartType, CompareOp, PivotAgg, PrintSetup, ValidationKind } from '../model/types';
import { CATEGORY_DE, germanHelp } from '../engine/functions-de';
import type { SheetsController } from './controller';
import { printLayout } from './print';
import { CHIP_COLORS } from './render';
import { Button, CheckRow, IconButton, Input, cn } from './primitives';

// ---- building blocks -----------------------------------------------------------

function Shell({ ctl, title, children, footer, width = 520 }: { ctl: SheetsController; title: string; children: ReactNode; footer?: ReactNode; width?: number }) {
  const close = () => ctl.run('closeDialog');
  return (
    <div className="absolute inset-0 z-50 flex items-start justify-center bg-black/20 p-4 pt-12" onMouseDown={(e) => { if (e.target === e.currentTarget) close(); }} data-dialog-backdrop="">
      <div
        role="dialog"
        aria-modal="true"
        aria-label={title}
        className="flex max-h-[calc(100%-2rem)] w-full flex-col rounded-xl border bg-popover text-popover-foreground shadow-sm"
        style={{ maxWidth: width }}
        onKeyDown={(e) => { e.stopPropagation(); if (e.key === 'Escape') close(); }}
        data-dialog={title}
      >
        <div className="flex h-12 shrink-0 items-center gap-2 border-b px-4">
          <div className="text-[14px] font-semibold">{title}</div>
          <IconButton icon={X} label="Schließen" size={28} className="ml-auto" onClick={close} />
        </div>
        <div className="min-h-0 flex-1 overflow-y-auto px-4 py-3 text-[13px]">{children}</div>
        {footer && <div className="flex shrink-0 items-center justify-end gap-2 border-t px-4 py-3">{footer}</div>}
      </div>
    </div>
  );
}

function Field({ label, children, className }: { label: string; children: ReactNode; className?: string }) {
  return (
    <label className={cn('flex flex-col gap-1', className)}>
      <span className="text-xs font-medium text-muted-foreground">{label}</span>
      {children}
    </label>
  );
}

function Select({ value, onChange, options, label, className }: { value: string; onChange: (v: string) => void; options: [string, string][]; label: string; className?: string }) {
  return (
    <select aria-label={label} value={value} onChange={(e) => onChange(e.target.value)} className={cn('h-8 w-full rounded-md border bg-background px-2 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring/50', className)}>
      {options.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
    </select>
  );
}

const SWATCHES = ['#FFFFFF', '#F4F4F5', '#FEE2E2', '#FFEDD5', '#FEF9C3', '#DCFCE7', '#DBEAFE', '#E0E7FF', '#FCE7F3', '#000000', '#52525B', '#DC2626', '#EA580C', '#CA8A04', '#16A34A', '#2563EB', '#7C3AED', '#DB2777'];

function Swatches({ value, onChange, label, allowNone = true }: { value: string | null | undefined; onChange: (c: string | null) => void; label: string; allowNone?: boolean }) {
  return (
    <div className="flex flex-wrap items-center gap-1" role="radiogroup" aria-label={label}>
      {allowNone && (
        <button type="button" role="radio" aria-checked={!value} aria-label="Keine Farbe" onClick={() => onChange(null)} className={cn('flex size-6 items-center justify-center rounded-sm border bg-background', !value && 'ring-2 ring-type')}>
          <X style={{ width: 12, height: 12 }} strokeWidth={1.75} />
        </button>
      )}
      {SWATCHES.map((c) => (
        <button key={c} type="button" role="radio" aria-checked={value?.toUpperCase() === c} aria-label={`Farbe ${c}`} onClick={() => onChange(c)} className={cn('size-6 rounded-sm border', value?.toUpperCase() === c && 'ring-2 ring-type')} style={{ background: c }} />
      ))}
    </div>
  );
}

function Tabs<T extends string>({ value, onChange, tabs }: { value: T; onChange: (v: T) => void; tabs: [T, string][] }) {
  return (
    <div className="mb-3 flex gap-1 border-b" role="tablist">
      {tabs.map(([v, l]) => (
        <button key={v} type="button" role="tab" aria-selected={value === v} onClick={() => onChange(v)} className={cn('-mb-px h-8 border-b-2 px-2.5 text-[13px]', value === v ? 'border-type font-medium text-foreground' : 'border-transparent text-muted-foreground hover:text-foreground')}>{l}</button>
      ))}
    </div>
  );
}

const safe = (ctl: SheetsController, fn: () => void, close = true) => {
  try { fn(); if (close) ctl.run('closeDialog'); } catch (e) { ctl.flash((e as Error).message, 'error'); }
  ctl.emit();
};

// ---- insert function ---------------------------------------------------------------

export function FunctionDialog({ ctl, category }: { ctl: SheetsController; category?: number }) {
  const [q, setQ] = useState('');
  const [cat, setCat] = useState(String(category ?? 0));
  const list = useMemo(() => FUNCTIONS.filter((f) => (cat === '0' ? f.cat !== 11 : f.cat === Number(cat)) && (!q || f.de.includes(q.toUpperCase()) || f.en.includes(q.toUpperCase()) || (germanHelp(f.en)?.desc ?? f.desc).toLowerCase().includes(q.toLowerCase())))
    .sort((a, b) => Number(!!germanHelp(b.en)) - Number(!!germanHelp(a.en)) || a.de.localeCompare(b.de)), [q, cat]);
  const [sel, setSel] = useState<string | null>(null);
  const cur = functionInfo(sel ?? list[0]?.en ?? '', 'en');
  const de = cur ? germanHelp(cur.en) : null;
  return (
    <Shell ctl={ctl} title={category ? `Funktion einfügen: ${CATEGORY_DE[category]}` : 'Funktion einfügen'} width={640}
      footer={<><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" disabled={!cur || ctl.readOnly} onClick={() => safe(ctl, () => ctl.insertFunction(cur!.en), false)} data-insert-function="">Einfügen</Button></>}>
      <div className="mb-3 grid grid-cols-[1fr_220px] gap-2">
        <Input autoFocus aria-label="Funktion suchen" placeholder="Suchen, z. B. SVERWEIS oder Summe" value={q} onChange={(e) => setQ(e.target.value)} />
        <Select label="Kategorie" value={cat} onChange={setCat} options={[['0', 'Alle'], ...Object.entries(CATEGORY_DE).filter(([k]) => k !== '11').map(([k, v]) => [k, v] as [string, string]), ['11', 'Kompatibilität']]} />
      </div>
      <div className="grid h-[300px] grid-cols-[200px_1fr] gap-3">
        <div className="overflow-y-auto rounded-md border p-1" role="listbox" aria-label="Funktionen" data-function-list="">
          {list.map((f) => (
            <button key={f.en} type="button" role="option" aria-selected={cur?.en === f.en} onClick={() => setSel(f.en)} onDoubleClick={() => safe(ctl, () => ctl.insertFunction(f.en), false)} className={cn('flex h-7 w-full items-center rounded-sm px-2 text-left font-mono text-xs', cur?.en === f.en ? 'bg-accent font-medium' : 'hover:bg-accent')}>{f.de}</button>
          ))}
          {!list.length && <div className="p-2 text-muted-foreground">Keine Funktion gefunden.</div>}
        </div>
        {cur && (
          <div className="flex flex-col gap-2 overflow-y-auto" data-function-help="">
            <div className="font-mono text-[13px] font-medium">{cur.de}({de ? de.args.join('; ') : cur.args.map((a) => a[0]).join('; ')})</div>
            <div>{de?.desc ?? cur.desc}</div>
            <div className="text-xs text-muted-foreground">{CATEGORY_DE[cur.cat]} · in Dateien: {cur.en}</div>
            {de && de.args.length > 0 && (
              <ul className="mt-1 flex flex-col gap-0.5 text-xs">
                {de.args.map((a) => <li key={a} className="font-mono">{a.startsWith('[') ? `${a} (optional)` : a}</li>)}
              </ul>
            )}
          </div>
        )}
      </div>
    </Shell>
  );
}

// ---- format cells -------------------------------------------------------------------

const NUM_CATS: [string, string][] = [['general', 'Standard'], ['number', 'Zahl'], ['currency', 'Währung'], ['date', 'Datum'], ['time', 'Uhrzeit'], ['percent', 'Prozent'], ['scientific', 'Wissenschaft'], ['text', 'Text'], ['custom', 'Benutzerdefiniert']];
const DATE_CODES = ['dd.mm.yyyy', 'd. mmmm yyyy', 'dddd, d. mmmm yyyy', 'dd.mm.yy', 'mmm yy', 'mmmm yyyy', 'yyyy-mm-dd', 'dd.mm.yyyy hh:mm'];
const TIME_CODES = ['hh:mm', 'hh:mm:ss', '[h]:mm', 'h:mm AM/PM'];
const CUSTOM_CODES = ['0', '0.00', '#,##0', '#,##0.00', '#,##0.00 "€";[Red]-#,##0.00 "€"', '0 %', '0.00 %', '0.00E+00', '@', '#,##0 "Stk."', '"Kunde "@', '[Blue]#,##0;[Red]-#,##0;0'];

function numberCode(cat: string, dec: number, sep: boolean, red: boolean, sym: string): string {
  const d = dec > 0 ? '.' + '0'.repeat(dec) : '';
  const base = (sep ? '#,##0' : '0') + d;
  if (cat === 'number') return red ? `${base};[Red]-${base}` : base;
  if (cat === 'currency') { const c = sym ? `${base} "${sym}"` : base; return red ? `${c};[Red]-${c}` : c; }
  if (cat === 'percent') return `0${d} %`;
  if (cat === 'scientific') return `0${d}E+00`;
  if (cat === 'text') return '@';
  return 'general';
}

function guessCat(code: string): string {
  if (!code || code === 'general') return 'general';
  if (code === '@') return 'text';
  if (/E\+/.test(code)) return 'scientific';
  if (/%/.test(code)) return 'percent';
  if (/[€$£]/.test(code)) return 'currency';
  if (/[dy]/i.test(code.replace(/"[^"]*"/g, ''))) return 'date';
  if (/h+:m/i.test(code)) return 'time';
  if (/^[#,0.;[\]Red\-]+$/.test(code)) return 'number';
  return 'custom';
}

export function FormatCellsDialog({ ctl, tab: tab0 }: { ctl: SheetsController; tab?: 'number' | 'align' | 'font' | 'border' | 'fill' | 'protect' }) {
  const st = ctl.wb.getStyle(ctl.sid, ctl.sel.active.row, ctl.sel.active.col);
  const raw = ctl.engine.raw(ctl.sid, ctl.sel.active.row, ctl.sel.active.col);
  const sample = typeof raw === 'number' ? raw : -1234.5678;
  const [tab, setTab] = useState(tab0 ?? 'number');
  const code0 = st.numFmt ?? 'general';
  const [cat, setCat] = useState(guessCat(code0));
  const decM = /0\.(0+)/.exec(code0);
  const [dec, setDec] = useState(decM ? decM[1].length : cat === 'general' ? 2 : 0);
  const [sep, setSep] = useState(code0.includes('#,##'));
  const [red, setRed] = useState(code0.includes('[Red]'));
  const [sym, setSym] = useState(code0.includes('$') ? '$' : code0.includes('£') ? '£' : '€');
  const [custom, setCustom] = useState(code0);
  const [dateCode, setDateCode] = useState(DATE_CODES.includes(code0) ? code0 : 'dd.mm.yyyy');
  const [timeCode, setTimeCode] = useState(TIME_CODES.includes(code0) ? code0 : 'hh:mm');
  const [h, setH] = useState<string>(st.align?.h ?? '');
  const [v, setV] = useState<string>(st.align?.v ?? '');
  const [wrap, setWrap] = useState(!!st.align?.wrap);
  const [indent, setIndent] = useState(st.align?.indent ?? 0);
  const [rotate, setRotate] = useState(st.rotate ?? 0);
  const [font, setFont] = useState(st.font?.name ?? '');
  const [size, setSize] = useState(st.font?.sz ?? 11);
  const [b, setB] = useState(!!st.font?.b), [i, setI] = useState(!!st.font?.i), [u, setU] = useState(!!st.font?.u), [sk, setSk] = useState(!!st.font?.s);
  const [color, setColor] = useState<string | null>(st.font?.color ?? null);
  const [fill, setFill] = useState<string | null>(st.fill ?? null);
  const [border, setBorder] = useState<string>('');
  const [bStyle, setBStyle] = useState<BorderSide['style']>('thin');
  const [bColor, setBColor] = useState<string | null>('#000000');
  const [locked, setLocked] = useState(st.protection?.locked !== false);
  const [hidden, setHidden] = useState(!!st.protection?.hidden);
  const code = cat === 'custom' ? custom : cat === 'date' ? dateCode : cat === 'time' ? timeCode : numberCode(cat, dec, sep, red, sym);
  const preview = ctl.engine.formatSample(cat === 'date' || cat === 'time' ? (typeof raw === 'number' ? raw : 46380.5) : sample, code);
  const apply = () => safe(ctl, () => {
    const patch: StylePatch = {
      numFmt: code === 'general' ? null : code,
      align: { h: (h || undefined) as 'left', v: (v || undefined) as 'top', wrap, indent },
      font: { b, i, u, s: sk, sz: size, name: font || undefined, color: color ?? undefined },
      fill,
      rotate: rotate || null,
      protection: locked && !hidden ? null : { ...(locked ? {} : { locked: false }), ...(hidden ? { hidden: true } : {}) },
    };
    ctl.doc.transact(() => {
      ctl.run('setStyle', { patch });
      if (border) ctl.run('borders', { kind: border, style: bStyle, color: bColor ?? '#000000' });
    }, ctl.origin);
  });
  return (
    <Shell ctl={ctl} title="Zellen formatieren" width={620} footer={<><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" onClick={apply} data-format-ok="">OK</Button></>}>
      <Tabs value={tab} onChange={setTab} tabs={[['number', 'Zahl'], ['align', 'Ausrichtung'], ['font', 'Schrift'], ['border', 'Rahmen'], ['fill', 'Ausfüllen'], ['protect', 'Schutz']]} />
      {tab === 'number' && (
        <div className="grid grid-cols-[160px_1fr] gap-4">
          <div className="flex flex-col rounded-md border p-1" role="listbox" aria-label="Kategorie">
            {NUM_CATS.map(([k, l]) => <button key={k} type="button" role="option" aria-selected={cat === k} onClick={() => setCat(k)} className={cn('flex h-7 items-center rounded-sm px-2 text-left', cat === k ? 'bg-accent font-medium' : 'hover:bg-accent')}>{l}</button>)}
          </div>
          <div className="flex flex-col gap-3">
            <Field label="Beispiel"><div className="flex h-8 items-center rounded-md border bg-muted px-2 font-mono text-[13px] tabular-nums" data-format-preview="">{preview}</div></Field>
            {['number', 'currency', 'percent', 'scientific'].includes(cat) && (
              <Field label="Dezimalstellen"><Input type="number" min={0} max={10} value={dec} onChange={(e) => setDec(Math.max(0, Math.min(10, Number(e.target.value))))} aria-label="Dezimalstellen" /></Field>
            )}
            {cat === 'number' && <CheckRow checked={sep} onChange={setSep}>1000er-Trennzeichen (.) verwenden</CheckRow>}
            {cat === 'currency' && <Field label="Symbol"><Select label="Symbol" value={sym} onChange={setSym} options={[['€', '€ Euro'], ['$', '$ Dollar'], ['£', '£ Pfund'], ['CHF', 'CHF Franken'], ['', 'Ohne']]} /></Field>}
            {(cat === 'number' || cat === 'currency') && <CheckRow checked={red} onChange={setRed}>Negative Zahlen rot</CheckRow>}
            {cat === 'date' && <Field label="Typ"><Select label="Datumsformat" value={dateCode} onChange={setDateCode} options={DATE_CODES.map((c) => [c, `${ctl.engine.formatSample(46380, c)}   (${c})`])} /></Field>}
            {cat === 'time' && <Field label="Typ"><Select label="Zeitformat" value={timeCode} onChange={setTimeCode} options={TIME_CODES.map((c) => [c, `${ctl.engine.formatSample(0.6875, c)}   (${c})`])} /></Field>}
            {cat === 'custom' && (
              <>
                <Field label="Formatcode (Excel)"><Input aria-label="Formatcode" className="font-mono" value={custom} onChange={(e) => setCustom(e.target.value)} data-format-code="" /></Field>
                <div className="flex flex-wrap gap-1">{CUSTOM_CODES.map((c) => <button key={c} type="button" onClick={() => setCustom(c)} className="h-6 rounded-sm border px-1.5 font-mono text-[11px] hover:bg-accent">{c}</button>)}</div>
                <div className="text-xs text-muted-foreground">0 = Ziffer, # = Ziffer ohne führende Null, . und , wie in Excel (Dezimal und Tausender), "Text" in Anführungszeichen, [Red] für Farbe, Abschnitte mit ; für positiv;negativ;null;Text.</div>
              </>
            )}
          </div>
        </div>
      )}
      {tab === 'align' && (
        <div className="grid grid-cols-2 gap-3">
          <Field label="Horizontal"><Select label="Horizontal" value={h} onChange={setH} options={[['', 'Standard'], ['left', 'Links'], ['center', 'Zentriert'], ['right', 'Rechts']]} /></Field>
          <Field label="Vertikal"><Select label="Vertikal" value={v} onChange={setV} options={[['', 'Unten'], ['top', 'Oben'], ['middle', 'Mitte'], ['bottom', 'Unten']]} /></Field>
          <Field label="Einzug"><Input type="number" min={0} max={15} value={indent} onChange={(e) => setIndent(Number(e.target.value))} aria-label="Einzug" /></Field>
          <Field label="Drehung (Grad)"><Input type="number" min={-90} max={90} value={rotate} onChange={(e) => setRotate(Math.max(-90, Math.min(90, Number(e.target.value))))} aria-label="Drehung" /></Field>
          <CheckRow checked={wrap} onChange={setWrap}>Zeilenumbruch</CheckRow>
        </div>
      )}
      {tab === 'font' && (
        <div className="grid grid-cols-2 gap-3">
          <Field label="Schriftart"><Select label="Schriftart" value={font} onChange={setFont} options={[['', 'Geist (Standard)'], ['Arial', 'Arial'], ['Calibri', 'Calibri'], ['Times New Roman', 'Times New Roman'], ['Georgia', 'Georgia'], ['Courier New', 'Courier New'], ['Verdana', 'Verdana']]} /></Field>
          <Field label="Größe (pt)"><Input type="number" min={6} max={72} value={size} onChange={(e) => setSize(Number(e.target.value))} aria-label="Schriftgröße" /></Field>
          <div className="col-span-2 grid grid-cols-4">
            <CheckRow checked={b} onChange={setB}>Fett</CheckRow><CheckRow checked={i} onChange={setI}>Kursiv</CheckRow><CheckRow checked={u} onChange={setU}>Unterstrichen</CheckRow><CheckRow checked={sk} onChange={setSk}>Durchgestrichen</CheckRow>
          </div>
          <Field label="Farbe" className="col-span-2"><Swatches label="Schriftfarbe" value={color} onChange={setColor} /></Field>
        </div>
      )}
      {tab === 'border' && (
        <div className="flex flex-col gap-3">
          <Field label="Voreinstellung"><Select label="Rahmen" value={border} onChange={setBorder} options={[['', 'Unverändert'], ['none', 'Keine'], ['outer', 'Außen'], ['all', 'Alle'], ['inner', 'Innen'], ['top', 'Oben'], ['bottom', 'Unten'], ['left', 'Links'], ['right', 'Rechts']]} /></Field>
          <Field label="Linie"><Select label="Linienart" value={bStyle} onChange={(x) => setBStyle(x as BorderSide['style'])} options={[['thin', 'Dünn'], ['medium', 'Mittel'], ['thick', 'Dick'], ['dashed', 'Gestrichelt'], ['dotted', 'Gepunktet'], ['double', 'Doppelt']]} /></Field>
          <Field label="Farbe"><Swatches label="Rahmenfarbe" value={bColor} onChange={setBColor} allowNone={false} /></Field>
        </div>
      )}
      {tab === 'fill' && <Field label="Hintergrundfarbe"><Swatches label="Füllfarbe" value={fill} onChange={setFill} /></Field>}
      {tab === 'protect' && (
        <div className="flex flex-col gap-2">
          <CheckRow checked={locked} onChange={setLocked}>Gesperrt</CheckRow>
          <CheckRow checked={hidden} onChange={setHidden}>Formel ausblenden</CheckRow>
          <div className="text-xs text-muted-foreground">Gilt erst, wenn das Blatt geschützt ist (Überprüfen, Blatt schützen). Entsperrte Zellen bleiben dann für alle bearbeitbar.</div>
        </div>
      )}
    </Shell>
  );
}

// ---- name manager -------------------------------------------------------------------

export function NameManager({ ctl }: { ctl: SheetsController }) {
  const names = [...ctl.wb.names.entries()].sort((a, b) => a[0].localeCompare(b[0], 'de'));
  const [name, setName] = useState('');
  const [ref, setRef] = useState(() => `${ctl.wb.sheetName(ctl.sid)}!${rangeA1(ctl.range)}`);
  const first = ctl.wb.sheetIds()[0];
  return (
    <Shell ctl={ctl} title="Namens-Manager" width={580} footer={<Button onClick={() => ctl.run('closeDialog')}>Schließen</Button>}>
      <table className="w-full text-left" data-names="">
        <thead><tr className="text-xs text-muted-foreground"><th className="py-1 font-medium">Name</th><th className="font-medium">Bezieht sich auf</th><th /></tr></thead>
        <tbody>
          {names.map(([n, d]) => (
            <tr key={n} className="border-t">
              <td className="py-1.5 font-medium">{n}</td>
              <td className="font-mono text-xs">{ctl.ops.formulaText(first, d.ref, 'de')}</td>
              <td className="w-8 text-right">{!ctl.readOnly && <IconButton icon={Trash2} label={`${n} löschen`} size={26} onClick={() => safe(ctl, () => ctl.run('deleteName', { name: n }), false)} />}</td>
            </tr>
          ))}
          {!names.length && <tr><td colSpan={3} className="py-3 text-muted-foreground">Noch keine Namen.</td></tr>}
        </tbody>
      </table>
      {!ctl.readOnly && (
        <div className="mt-3 grid grid-cols-[1fr_1.4fr_auto] items-end gap-2 border-t pt-3">
          <Field label="Neuer Name"><Input aria-label="Name" value={name} onChange={(e) => setName(e.target.value)} placeholder="Umsatz" /></Field>
          <Field label="Bezug"><Input aria-label="Bezug" className="font-mono" value={ref} onChange={(e) => setRef(e.target.value)} /></Field>
          <Button variant="primary" disabled={!name.trim()} onClick={() => safe(ctl, () => { ctl.run('defineName', { name: name.trim(), ref }); setName(''); }, false)}><Plus style={{ width: 15, height: 15 }} strokeWidth={1.75} />Hinzufügen</Button>
        </div>
      )}
    </Shell>
  );
}

// ---- conditional formatting manager ------------------------------------------------

const CF_PRESETS: [string, CellStyle][] = [['Hellrot, dunkelroter Text', { fill: '#FFC7CE', font: { color: '#9C0006' } }], ['Gelb, dunkelgelber Text', { fill: '#FFEB9C', font: { color: '#9C5700' } }], ['Grün, dunkelgrüner Text', { fill: '#C6EFCE', font: { color: '#006100' } }], ['Roter Text', { font: { color: '#DC2626' } }], ['Fett', { font: { b: true } }]];

function cfText(r: CfRule): string {
  switch (r.kind) {
    case 'scale': return r.mid ? 'Farbskala (3 Farben)' : 'Farbskala (2 Farben)';
    case 'dataBar': return 'Datenbalken';
    case 'cellIs': return `Zellwert ${({ gt: '>', lt: '<', ge: '≥', le: '≤', eq: '=', ne: '≠', between: 'zwischen', notBetween: 'nicht zwischen' })[r.op]} ${String(r.a).replace('.', ',')}${r.b !== undefined ? ' und ' + String(r.b).replace('.', ',') : ''}`;
    case 'text': return `Text ${({ contains: 'enthält', notContains: 'enthält nicht', begins: 'beginnt mit', ends: 'endet mit' })[r.op]} „${r.value}“`;
  }
}

export function CfManager({ ctl }: { ctl: SheetsController }) {
  const rules = [...ctl.wb.cf(ctl.sid).values()].sort((a, b) => a.priority - b.priority);
  const [kind, setKind] = useState('cellIs');
  const [op, setOp] = useState('gt');
  const [a, setA] = useState('0'), [b2, setB2] = useState('');
  const [text, setText] = useState('');
  const [preset, setPreset] = useState('0');
  const [range, setRange] = useState(rangeA1(ctl.range));
  const [barColor, setBarColor] = useState<string | null>('#2563EB');
  const move = (id: string, d: number) => safe(ctl, () => {
    const i = rules.findIndex((r) => r.id === id), j = i + d;
    if (j < 0 || j >= rules.length) return;
    ctl.doc.transact(() => {
      const cf = ctl.wb.cf(ctl.sid);
      cf.set(rules[i].id, { ...rules[i], priority: rules[j].priority });
      cf.set(rules[j].id, { ...rules[j], priority: rules[i].priority });
    }, ctl.origin);
  }, false);
  const add = () => safe(ctl, () => {
    const num = (s: string) => Number(s.replace(/\./g, '').replace(',', '.'));
    const style = CF_PRESETS[Number(preset)][1];
    let rule: Record<string, unknown>;
    if (kind === 'cellIs') rule = { kind, op, a: num(a), ...(op === 'between' || op === 'notBetween' ? { b: num(b2) } : {}), style };
    else if (kind === 'text') rule = { kind, op, value: text, style };
    else if (kind === 'scale2') rule = { kind: 'scale', min: '#FFFFFF', max: '#63BE7B' };
    else if (kind === 'scale3') rule = { kind: 'scale', min: '#F8696B', mid: '#FFEB84', max: '#63BE7B' };
    else rule = { kind: 'dataBar', color: barColor ?? '#2563EB' };
    ctl.run('style.conditional', { rule, range });
  }, false);
  return (
    <Shell ctl={ctl} title="Bedingte Formatierung verwalten" width={620} footer={<Button onClick={() => ctl.run('closeDialog')}>Schließen</Button>}>
      <div className="mb-1 text-xs font-medium text-muted-foreground">Regeln auf diesem Blatt (oben = Vorrang)</div>
      <div className="mb-4 rounded-md border" data-cf-list="">
        {rules.map((r, i) => {
          const p = ctl.wb.fromIdRange(ctl.sid, r.range);
          return (
            <div key={r.id} className={cn('flex h-10 items-center gap-2 px-2', i > 0 && 'border-t')}>
              <span className="flex shrink-0 gap-px">
                {(r.kind === 'scale' ? [r.min, ...(r.mid ? [r.mid] : []), r.max] : [r.kind === 'dataBar' ? r.color : r.style.fill ?? '#ffffff']).map((c, k) => <span key={k} className="size-4 rounded-[3px] border" style={{ background: c }} />)}
              </span>
              <span className="flex-1 truncate">{cfText(r)}</span>
              <span className="font-mono text-xs text-muted-foreground">{p ? rangeA1(p) : '#BEZUG!'}</span>
              <IconButton icon={ArrowUp} label="Höher" size={26} disabled={!i || ctl.readOnly} onClick={() => move(r.id, -1)} />
              <IconButton icon={ArrowDown} label="Tiefer" size={26} disabled={i === rules.length - 1 || ctl.readOnly} onClick={() => move(r.id, 1)} />
              <IconButton icon={Trash2} label="Regel löschen" size={26} disabled={ctl.readOnly} onClick={() => safe(ctl, () => ctl.run('deleteConditionalFormat', { id: r.id }), false)} />
            </div>
          );
        })}
        {!rules.length && <div className="p-3 text-muted-foreground">Keine Regeln.</div>}
      </div>
      {!ctl.readOnly && (
        <div className="grid grid-cols-2 gap-3 border-t pt-3">
          <div className="col-span-2 text-xs font-medium text-muted-foreground">Neue Regel</div>
          <Field label="Bereich"><Input aria-label="Bereich" className="font-mono" value={range} onChange={(e) => setRange(e.target.value)} /></Field>
          <Field label="Regeltyp"><Select label="Regeltyp" value={kind} onChange={setKind} options={[['cellIs', 'Zellwert'], ['text', 'Text'], ['scale2', 'Farbskala (2 Farben)'], ['scale3', 'Farbskala (3 Farben)'], ['bar', 'Datenbalken']]} /></Field>
          {kind === 'cellIs' && (
            <>
              <Field label="Bedingung"><Select label="Bedingung" value={op} onChange={setOp} options={[['gt', 'größer als'], ['lt', 'kleiner als'], ['ge', 'größer oder gleich'], ['le', 'kleiner oder gleich'], ['eq', 'gleich'], ['ne', 'ungleich'], ['between', 'zwischen'], ['notBetween', 'nicht zwischen']]} /></Field>
              <div className="flex gap-2"><Field label="Wert" className="flex-1"><Input aria-label="Wert" value={a} onChange={(e) => setA(e.target.value)} /></Field>{(op === 'between' || op === 'notBetween') && <Field label="und" className="flex-1"><Input aria-label="Zweiter Wert" value={b2} onChange={(e) => setB2(e.target.value)} /></Field>}</div>
            </>
          )}
          {kind === 'text' && (
            <>
              <Field label="Bedingung"><Select label="Bedingung" value={op} onChange={setOp} options={[['contains', 'enthält'], ['notContains', 'enthält nicht'], ['begins', 'beginnt mit'], ['ends', 'endet mit']]} /></Field>
              <Field label="Text"><Input aria-label="Text" value={text} onChange={(e) => setText(e.target.value)} /></Field>
            </>
          )}
          {(kind === 'cellIs' || kind === 'text') && <Field label="Format" className="col-span-2"><Select label="Format" value={preset} onChange={setPreset} options={CF_PRESETS.map(([l], i) => [String(i), l])} /></Field>}
          {kind === 'bar' && <Field label="Farbe" className="col-span-2"><Swatches label="Balkenfarbe" value={barColor} onChange={setBarColor} allowNone={false} /></Field>}
          <div className="col-span-2 flex justify-end"><Button variant="primary" onClick={add} data-cf-add=""><Plus style={{ width: 15, height: 15 }} strokeWidth={1.75} />Regel hinzufügen</Button></div>
        </div>
      )}
    </Shell>
  );
}

// ---- data validation ------------------------------------------------------------------

export function ValidationDialog({ ctl, preset }: { ctl: SheetsController; preset?: { kind?: ValidationKind; display?: 'chip' | 'arrow' | 'plain' } }) {
  const cur = ctl.ops.validationAt(ctl.sid, ctl.sel.active.row, ctl.sel.active.col);
  const [kind, setKind] = useState<string>(preset?.kind ?? cur?.kind ?? 'list');
  const [items, setItems] = useState((cur?.items ?? []).join('\n'));
  const [src, setSrc] = useState(() => { const s = cur?.source; if (!s) return ''; const p = ctl.wb.fromIdRange(s.sheet, s.range); return p ? `${ctl.wb.sheetName(s.sheet)}!${rangeA1(p)}` : ''; });
  const [display, setDisplay] = useState<string>(preset?.display ?? cur?.display ?? 'chip');
  const [op, setOp] = useState<string>(cur?.op ?? 'between');
  const [min, setMin] = useState(cur?.min !== undefined ? String(cur.min).replace('.', ',') : '');
  const [max, setMax] = useState(cur?.max !== undefined ? String(cur.max).replace('.', ',') : '');
  const [formula, setFormula] = useState(cur?.formula ?? '');
  const [strict, setStrict] = useState(cur?.strict ?? true);
  const [msg, setMsg] = useState(cur?.errorText ?? '');
  const list = items.split(/\n|;/).map((x) => x.trim()).filter(Boolean);
  const save = () => safe(ctl, () => {
    const num = (s: string) => { if (!s.trim()) return undefined; const p = ctl.engine.parseInput(s, 'de'); return typeof p.value === 'number' ? p.value : undefined; };
    if (kind === 'checkbox') { ctl.run('insert.checkbox'); return; }
    const args: Record<string, unknown> = { kind, strict, errorText: msg || undefined };
    if (kind === 'list') {
      if (src.trim()) {
        const p = parseRange(src.trim());
        if (!p) throw new Error('Ungültiger Bereich für die Liste.');
        const s = p.sheet ? ctl.wb.sheetIdByName(p.sheet) : ctl.sid;
        if (!s) throw new Error('Blatt nicht gefunden.');
        args.source = { sheet: s, range: ctl.wb.toIdRange(s, normRange(p)) };
      } else {
        if (!list.length) throw new Error('Bitte mindestens einen Eintrag angeben.');
        args.items = list;
        if (display === 'chip') args.colors = Object.fromEntries(list.map((x, i) => [x, CHIP_COLORS[i % CHIP_COLORS.length]]));
      }
      args.display = display;
    } else if (kind === 'custom') args.formula = formula.startsWith('=') ? formula : '=' + formula;
    else { args.op = op; args.min = num(min); args.max = num(max); }
    ctl.run('data.validation', args);
  });
  return (
    <Shell ctl={ctl} title="Datenüberprüfung" width={520} footer={<>{cur && <Button onClick={() => safe(ctl, () => ctl.run('data.validation', { kind: 'none' }))}>Regel entfernen</Button>}<span className="flex-1" /><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" onClick={save} data-validation-ok="">Speichern</Button></>}>
      <div className="flex flex-col gap-3">
        <div className="text-xs text-muted-foreground">Für {rangeA1(ctl.range)}</div>
        <Field label="Zulassen"><Select label="Zulassen" value={kind} onChange={setKind} options={[['list', 'Liste (Auswahl)'], ['checkbox', 'Kontrollkästchen'], ['number', 'Dezimalzahl'], ['whole', 'Ganze Zahl'], ['date', 'Datum'], ['textLength', 'Textlänge'], ['custom', 'Benutzerdefiniert (Formel)']]} /></Field>
        {kind === 'list' && (
          <>
            <Field label="Einträge (einer pro Zeile)"><textarea aria-label="Einträge" rows={4} value={items} onChange={(e) => setItems(e.target.value)} className="rounded-md border bg-background px-2 py-1.5 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring/50" data-validation-items="" /></Field>
            <Field label="Oder aus Bereich"><Input aria-label="Quelle" className="font-mono" placeholder="Listen!A1:A10" value={src} onChange={(e) => setSrc(e.target.value)} /></Field>
            <Field label="Darstellung"><Select label="Darstellung" value={display} onChange={setDisplay} options={[['chip', 'Chips (farbig)'], ['arrow', 'Pfeil'], ['plain', 'Nur Text']]} /></Field>
            {display === 'chip' && list.length > 0 && <div className="flex flex-wrap gap-1">{list.map((x, i) => <span key={x} className="rounded-full px-2.5 py-0.5 text-xs" style={{ background: CHIP_COLORS[i % CHIP_COLORS.length] }}>{x}</span>)}</div>}
          </>
        )}
        {['number', 'whole', 'date', 'textLength'].includes(kind) && (
          <div className="grid grid-cols-3 gap-2">
            <Field label="Daten"><Select label="Vergleich" value={op} onChange={setOp} options={[['between', 'zwischen'], ['notBetween', 'nicht zwischen'], ['eq', 'gleich'], ['ne', 'ungleich'], ['gt', 'größer als'], ['lt', 'kleiner als'], ['ge', 'größer oder gleich'], ['le', 'kleiner oder gleich']]} /></Field>
            <Field label={op === 'between' || op === 'notBetween' ? 'Minimum' : 'Wert'}><Input aria-label="Minimum" value={min} onChange={(e) => setMin(e.target.value)} placeholder={kind === 'date' ? '01.01.2027' : '0'} /></Field>
            {(op === 'between' || op === 'notBetween') && <Field label="Maximum"><Input aria-label="Maximum" value={max} onChange={(e) => setMax(e.target.value)} placeholder={kind === 'date' ? '31.12.2027' : '100'} /></Field>}
          </div>
        )}
        {kind === 'custom' && <Field label="Formel (muss WAHR ergeben, Bezüge wie für die erste Zelle)"><Input aria-label="Formel" className="font-mono" value={formula} onChange={(e) => setFormula(e.target.value)} placeholder="=B2>0" /></Field>}
        {kind !== 'checkbox' && (
          <>
            <Field label="Bei ungültigen Daten"><Select label="Bei ungültigen Daten" value={strict ? 'stop' : 'warn'} onChange={(v) => setStrict(v === 'stop')} options={[['stop', 'Eingabe ablehnen'], ['warn', 'Warnung anzeigen (rote Ecke)']]} /></Field>
            <Field label="Eigene Fehlermeldung (optional)"><Input aria-label="Fehlermeldung" value={msg} onChange={(e) => setMsg(e.target.value)} /></Field>
          </>
        )}
      </div>
    </Shell>
  );
}

// ---- pivot table -------------------------------------------------------------------------

export function PivotDialog({ ctl, id }: { ctl: SheetsController; id?: string }) {
  const editing = id ? ctl.wb.pivots(ctl.sid).get(id) : undefined;
  const [src, setSrc] = useState(() => {
    if (editing) { const p = ctl.wb.fromIdRange(editing.source.sheet, editing.source.range); return p ? `${quoteSheet(ctl.wb.sheetName(editing.source.sheet))}!${rangeA1(p)}` : ''; }
    const r = ctl.range;
    const region = r.r1 > r.r0 && r.c1 > r.c0 ? r : ctl.currentRegion(true);
    return `${quoteSheet(ctl.wb.sheetName(ctl.sid))}!${rangeA1(region)}`;
  });
  const [target, setTarget] = useState('new');
  const p = parseRange(src);
  const ssid = p?.sheet ? ctl.wb.sheetIdByName(p.sheet) : ctl.sid;
  const headers = p && ssid ? Array.from({ length: p.c1 - p.c0 + 1 }, (_, i) => ({ col: p.c0 + i, id: ctl.wb.order(ssid).colIds[p.c0 + i], name: ctl.engine.formatted(ssid, p.r0, p.c0 + i) || `Spalte ${colName(p.c0 + i)}` })) : [];
  const idOf = (c: number) => headers.find((h) => h.col === c)?.id ?? '';
  const colOf = (cid: string) => headers.find((h) => h.id === cid)?.col ?? -1;
  const [role, setRole] = useState<Record<number, string>>(() => {
    const r: Record<number, string> = {};
    if (editing) { editing.rows.forEach((c) => (r[colOf(c)] = 'row')); editing.cols.forEach((c) => (r[colOf(c)] = 'col')); editing.values.forEach((v) => (r[colOf(v.col)] = 'value')); editing.filters.forEach((f) => (r[colOf(f.col)] = 'filter')); }
    return r;
  });
  const [agg, setAgg] = useState<Record<number, PivotAgg>>(() => Object.fromEntries((editing?.values ?? []).map((v) => [colOf(v.col), v.agg])));
  const [hidden, setHidden] = useState<Record<number, string>>(() => Object.fromEntries((editing?.filters ?? []).map((f) => [colOf(f.col), f.hidden.join('; ')])));
  const pick = (k: string) => headers.filter((h) => role[h.col] === k).map((h) => h.col);
  const save = () => safe(ctl, () => {
    if (!p || !ssid) throw new Error('Ungültige Quelle.');
    const values = pick('value').map((c) => ({ col: c, agg: agg[c] ?? (typeof ctl.engine.raw(ssid, p.r0 + 1, c) === 'number' ? 'sum' : 'count') }));
    if (!values.length) throw new Error('Bitte mindestens ein Feld als Wert wählen.');
    const filters = pick('filter').map((c) => ({ col: c, hidden: (hidden[c] ?? '').split(';').map((x) => x.trim()).filter(Boolean) }));
    if (editing) {
      ctl.ops.updatePivot(ctl.sid, editing.id, { source: { sheet: ssid, range: ctl.wb.toIdRange(ssid, normRange(p)) }, rows: pick('row').map(idOf), cols: pick('col').map(idOf), values: values.map((v) => ({ col: idOf(v.col), agg: v.agg })), filters: filters.map((f) => ({ col: idOf(f.col), hidden: f.hidden })) }, ctl.origin);
    } else ctl.run('insert.pivot', { source: src, target, rows: pick('row'), cols: pick('col'), values, filters });
  });
  return (
    <Shell ctl={ctl} title={editing ? 'PivotTable bearbeiten' : 'PivotTable erstellen'} width={600} footer={<>{editing && <Button onClick={() => safe(ctl, () => ctl.ops.deletePivot(ctl.sid, editing.id, ctl.origin))}>Löschen</Button>}<span className="flex-1" /><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" onClick={save} data-pivot-ok="">{editing ? 'Übernehmen' : 'Erstellen'}</Button></>}>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Quelle (mit Kopfzeile)"><Input aria-label="Quelle" className="font-mono" value={src} onChange={(e) => setSrc(e.target.value)} /></Field>
        {!editing && <Field label="Ziel"><Select label="Ziel" value={target === 'new' ? 'new' : 'cell'} onChange={(v) => setTarget(v === 'new' ? 'new' : `${quoteSheet(ctl.wb.sheetName(ctl.sid))}!${cellA1(ctl.sel.active.row, ctl.sel.active.col)}`)} options={[['new', 'Neues Blatt'], ['cell', `Hier (${cellA1(ctl.sel.active.row, ctl.sel.active.col)})`]]} /></Field>}
      </div>
      <div className="mt-3 rounded-md border" data-pivot-fields="">
        <div className="grid grid-cols-[1fr_150px_150px] gap-2 border-b px-2 py-1.5 text-xs font-medium text-muted-foreground"><span>Feld</span><span>Bereich</span><span>Berechnung / Filter</span></div>
        {headers.map((h) => (
          <div key={h.col} className="grid grid-cols-[1fr_150px_150px] items-center gap-2 px-2 py-1">
            <span className="truncate">{h.name}</span>
            <Select label={`Bereich für ${h.name}`} value={role[h.col] ?? ''} onChange={(v) => setRole({ ...role, [h.col]: v })} options={[['', 'Nicht verwendet'], ['row', 'Zeilen'], ['col', 'Spalten'], ['value', 'Werte'], ['filter', 'Filter']]} />
            {role[h.col] === 'value' ? <Select label={`Berechnung für ${h.name}`} value={agg[h.col] ?? 'sum'} onChange={(v) => setAgg({ ...agg, [h.col]: v as PivotAgg })} options={(Object.keys(AGG_LABEL) as PivotAgg[]).map((k) => [k, AGG_LABEL[k].replace(' von', '')])} />
              : role[h.col] === 'filter' ? <Input aria-label={`Ausblenden für ${h.name}`} placeholder="Ausblenden: a; b" value={hidden[h.col] ?? ''} onChange={(e) => setHidden({ ...hidden, [h.col]: e.target.value })} /> : <span />}
          </div>
        ))}
        {!headers.length && <div className="p-3 text-muted-foreground">Bitte eine gültige Quelle angeben.</div>}
      </div>
      <div className="mt-2 text-xs text-muted-foreground">Die PivotTable rechnet bei jeder Änderung der Quelle neu.</div>
    </Shell>
  );
}

// ---- sort, text to columns, remove duplicates -------------------------------------------------

export function SortDialog({ ctl }: { ctl: SheetsController }) {
  const region = ctl.sel.ranges.length === 1 && (ctl.range.r1 > ctl.range.r0 || ctl.range.c1 > ctl.range.c0) ? ctl.range : ctl.currentRegion();
  const [header, setHeader] = useState(() => typeof ctl.wb.getCell(ctl.sid, region.r0, region.c0) === 'string');
  const [keys, setKeys] = useState([{ col: ctl.sel.active.col, asc: true }]);
  const cols = Array.from({ length: region.c1 - region.c0 + 1 }, (_, i) => region.c0 + i);
  const nameOf = (c: number) => (header ? ctl.engine.formatted(ctl.sid, region.r0, c) || `Spalte ${colName(c)}` : `Spalte ${colName(c)}`);
  return (
    <Shell ctl={ctl} title="Sortieren" footer={<><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" onClick={() => safe(ctl, () => ctl.run('data.sort', { range: rangeA1(region), keys, header }))} data-sort-ok="">Sortieren</Button></>}>
      <div className="mb-2 text-xs text-muted-foreground">Bereich {rangeA1(region)}</div>
      <CheckRow checked={header} onChange={setHeader}>Daten haben Überschriften</CheckRow>
      <div className="mt-2 flex flex-col gap-2">
        {keys.map((k, i) => (
          <div key={i} className="grid grid-cols-[80px_1fr_160px_auto] items-center gap-2">
            <span className="text-xs text-muted-foreground">{i ? 'Dann nach' : 'Sortieren nach'}</span>
            <Select label={`Spalte ${i + 1}`} value={String(k.col)} onChange={(v) => setKeys(keys.map((x, j) => (j === i ? { ...x, col: Number(v) } : x)))} options={cols.map((c) => [String(c), nameOf(c)])} />
            <Select label={`Reihenfolge ${i + 1}`} value={k.asc ? 'asc' : 'desc'} onChange={(v) => setKeys(keys.map((x, j) => (j === i ? { ...x, asc: v === 'asc' } : x)))} options={[['asc', 'A bis Z, aufsteigend'], ['desc', 'Z bis A, absteigend']]} />
            <IconButton icon={Trash2} label="Ebene löschen" size={28} disabled={keys.length === 1} onClick={() => setKeys(keys.filter((_, j) => j !== i))} />
          </div>
        ))}
      </div>
      <Button className="mt-2" onClick={() => setKeys([...keys, { col: cols.find((c) => !keys.some((k) => k.col === c)) ?? cols[0], asc: true }])}><Plus style={{ width: 15, height: 15 }} strokeWidth={1.75} />Ebene hinzufügen</Button>
    </Shell>
  );
}

export function TextToColumnsDialog({ ctl }: { ctl: SheetsController }) {
  const r = ctl.ops.clipToUsed(ctl.sid, ctl.range);
  const sample = Array.from({ length: Math.min(5, r.r1 - r.r0 + 1) }, (_, i) => ctl.engine.formatted(ctl.sid, r.r0 + i, r.c0));
  const guess = sample.join('').includes(';') ? ';' : sample.join('').includes('\t') ? '\t' : sample.join('').includes(',') ? ',' : ' ';
  const [sep, setSep] = useState(guess);
  const [other, setOther] = useState('');
  const real = sep === 'other' ? other : sep;
  return (
    <Shell ctl={ctl} title="Text in Spalten" footer={<><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" disabled={!real} onClick={() => safe(ctl, () => ctl.run('data.textToColumns', { sep: real }))} data-ttc-ok="">Aufteilen</Button></>}>
      <div className="mb-2 text-xs text-muted-foreground">Spalte {colName(r.c0)}, Zeilen {r.r0 + 1} bis {r.r1 + 1}. Die Spalten rechts daneben werden überschrieben.</div>
      <Field label="Trennzeichen"><Select label="Trennzeichen" value={sep} onChange={setSep} options={[[';', 'Semikolon'], [',', 'Komma'], ['\t', 'Tabulator'], [' ', 'Leerzeichen'], ['other', 'Anderes']]} /></Field>
      {sep === 'other' && <Field label="Zeichen" className="mt-2"><Input aria-label="Eigenes Trennzeichen" value={other} onChange={(e) => setOther(e.target.value)} maxLength={3} /></Field>}
      <div className="mt-3 text-xs font-medium text-muted-foreground">Vorschau</div>
      <table className="mt-1 w-full table-fixed border text-xs" data-ttc-preview="">
        <tbody>{sample.map((t, i) => <tr key={i} className="border-t">{(real ? splitText(t, real, real === ' ', true) : [t]).slice(0, 8).map((x, j) => <td key={j} className="truncate border-l px-1.5 py-1">{x}</td>)}</tr>)}</tbody>
      </table>
    </Shell>
  );
}

export function RemoveDuplicatesDialog({ ctl }: { ctl: SheetsController }) {
  const region = ctl.sel.ranges.length === 1 && (ctl.range.r1 > ctl.range.r0 || ctl.range.c1 > ctl.range.c0) ? ctl.range : ctl.currentRegion();
  const [header, setHeader] = useState(() => typeof ctl.wb.getCell(ctl.sid, region.r0, region.c0) === 'string');
  const cols = Array.from({ length: region.c1 - region.c0 + 1 }, (_, i) => region.c0 + i);
  const [on, setOn] = useState<Set<number>>(new Set(cols));
  return (
    <Shell ctl={ctl} title="Duplikate entfernen" footer={<><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" disabled={!on.size} onClick={() => safe(ctl, () => { ctl.selectRange(region); ctl.run('data.removeDuplicates', { cols: [...on], header }); })} data-dup-ok="">Duplikate entfernen</Button></>}>
      <div className="mb-2 text-xs text-muted-foreground">Bereich {rangeA1(region)}. Zeilen mit gleichen Werten in den gewählten Spalten werden entfernt; die erste bleibt.</div>
      <CheckRow checked={header} onChange={setHeader}>Daten haben Überschriften</CheckRow>
      <div className="mt-2 grid grid-cols-2">
        {cols.map((c) => <CheckRow key={c} checked={on.has(c)} onChange={(v) => { const n = new Set(on); if (v) n.add(c); else n.delete(c); setOn(n); }}>{header ? ctl.engine.formatted(ctl.sid, region.r0, c) || `Spalte ${colName(c)}` : `Spalte ${colName(c)}`}</CheckRow>)}
      </div>
    </Shell>
  );
}

// ---- protection --------------------------------------------------------------------------

export function ProtectDialog({ ctl, whole }: { ctl: SheetsController; whole?: boolean }) {
  const [sheet, setSheet] = useState(!!whole);
  const [range, setRange] = useState(rangeA1(ctl.range));
  const [desc, setDesc] = useState('');
  const [warn, setWarn] = useState(false);
  const people = ctl.knownPeople().filter((p) => p.id !== ctl.user.id);
  const [editors, setEditors] = useState<Set<string>>(new Set());
  const rules = [...ctl.wb.protection(ctl.sid).values()];
  const save = () => safe(ctl, () => {
    const editorNames = Object.fromEntries(people.filter((p) => editors.has(p.id)).map((p) => [p.id, p.name]));
    const args = { editors: [...editors], editorNames, description: desc || undefined, warnOnly: warn };
    if (sheet) ctl.run('review.protectSheet', { ...args, value: true });
    else ctl.run('review.protectRange', { ...args, range });
  });
  return (
    <Shell ctl={ctl} title="Bereiche und Blätter schützen" width={560} footer={<><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" onClick={save} data-protect-ok="">Schützen</Button></>}>
      {rules.length > 0 && (
        <div className="mb-3 rounded-md border" data-protect-list="">
          {rules.map((p, i) => {
            const q = p.range ? ctl.wb.fromIdRange(ctl.sid, p.range) : null;
            return (
              <div key={p.id} className={cn('flex items-center gap-2 px-2 py-1.5', i > 0 && 'border-t')}>
                <div className="min-w-0 flex-1">
                  <div className="truncate font-medium">{p.range ? (q ? rangeA1(q) : '#BEZUG!') : 'Ganzes Blatt'}{p.description ? ` · ${p.description}` : ''}{p.warnOnly ? ' · nur Warnung' : ''}</div>
                  <div className="truncate text-xs text-muted-foreground">Bearbeiten dürfen: {ctl.ops.editorsText(p)}</div>
                </div>
                {p.owner === ctl.user.id && <IconButton icon={Trash2} label="Schutz aufheben" size={26} onClick={() => safe(ctl, () => ctl.run('review.unprotect', { id: p.id }), false)} />}
              </div>
            );
          })}
        </div>
      )}
      <div className="flex flex-col gap-3">
        <Field label="Schützen"><Select label="Schützen" value={sheet ? 'sheet' : 'range'} onChange={(v) => setSheet(v === 'sheet')} options={[['range', 'Bereich'], ['sheet', `Ganzes Blatt (${ctl.wb.sheetName(ctl.sid)})`]]} /></Field>
        {!sheet && <Field label="Bereich"><Input aria-label="Bereich" className="font-mono" value={range} onChange={(e) => setRange(e.target.value)} /></Field>}
        <Field label="Beschreibung (optional)"><Input aria-label="Beschreibung" value={desc} onChange={(e) => setDesc(e.target.value)} placeholder="Zum Beispiel: Planzahlen" /></Field>
        <div>
          <div className="mb-1 text-xs font-medium text-muted-foreground">Bearbeiten dürfen</div>
          <CheckRow checked onChange={() => {}}>{ctl.user.name} (Sie)</CheckRow>
          {people.map((p) => <CheckRow key={p.id} checked={editors.has(p.id)} onChange={(v) => { const n = new Set(editors); if (v) n.add(p.id); else n.delete(p.id); setEditors(n); }}>{p.name}</CheckRow>)}
          {!people.length && <div className="text-xs text-muted-foreground">Andere Personen erscheinen hier, sobald sie das Dokument geöffnet oder kommentiert haben.</div>}
        </div>
        <CheckRow checked={warn} onChange={setWarn}>Nur eine Warnung anzeigen (alle dürfen weiter bearbeiten)</CheckRow>
        <div className="text-xs text-muted-foreground">Der Schutz gilt in jeder Chuk-Office-App, die das Dokument öffnet. Er verhindert Versehen, ist aber keine Verschlüsselung: wer bearbeiten darf, hat technisch Zugriff auf alle Daten.</div>
      </div>
    </Shell>
  );
}

// ---- link, symbol ---------------------------------------------------------------------------

export function LinkDialog({ ctl }: { ctl: SheetsController }) {
  const { row, col } = ctl.sel.active;
  const [url, setUrl] = useState(ctl.ops.linkAt(ctl.sid, row, col) ?? '');
  const [text, setText] = useState(ctl.engine.formatted(ctl.sid, row, col));
  return (
    <Shell ctl={ctl} title="Link einfügen" width={460} footer={<>{ctl.ops.linkAt(ctl.sid, row, col) && <Button onClick={() => safe(ctl, () => ctl.run('removeLink'))}>Link entfernen</Button>}<span className="flex-1" /><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" disabled={!url.trim()} onClick={() => safe(ctl, () => ctl.run('insert.link', { url, text }))} data-link-ok="">Übernehmen</Button></>}>
      <div className="flex flex-col gap-3">
        <Field label="Text"><Input aria-label="Text" value={text} onChange={(e) => setText(e.target.value)} /></Field>
        <Field label="Adresse"><Input autoFocus aria-label="Adresse" value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://… , name@firma.de oder #Blatt!A1" onKeyDown={(e) => { if (e.key === 'Enter' && url.trim()) safe(ctl, () => ctl.run('insert.link', { url, text })); }} /></Field>
        <div className="flex flex-wrap gap-1">{ctl.wb.sheetIds().map((s) => <button key={s} type="button" onClick={() => setUrl(`#${ctl.wb.sheetName(s)}!A1`)} className="h-6 rounded-sm border px-2 text-xs hover:bg-accent">{ctl.wb.sheetName(s)}</button>)}</div>
        <div className="text-xs text-muted-foreground">Öffnen mit Strg+Klick auf die Zelle.</div>
      </div>
    </Shell>
  );
}

const SYMBOLS = '€ £ $ ¥ ¢ © ® ™ § ¶ ° ± × ÷ ≈ ≠ ≤ ≥ ∞ √ ∑ π µ Ω α β γ δ λ σ ½ ¼ ¾ ² ³ ‰ ← → ↑ ↓ ↔ • … – — « » „ “ ‚ ‘ ✓ ✗ ★ ☆'.split(' ');

export function SymbolDialog({ ctl }: { ctl: SheetsController }) {
  return (
    <Shell ctl={ctl} title="Symbol einfügen" width={420} footer={<Button onClick={() => ctl.run('closeDialog')}>Schließen</Button>}>
      <div className="grid grid-cols-10 gap-1" data-symbols="">
        {SYMBOLS.map((c) => <button key={c} type="button" aria-label={`Symbol ${c}`} onClick={() => safe(ctl, () => ctl.run('insert.symbol', { char: c }))} className="flex h-8 items-center justify-center rounded-sm border text-[15px] hover:bg-accent">{c}</button>)}
      </div>
    </Shell>
  );
}

// ---- chart editor -------------------------------------------------------------------------------

export function ChartDialog({ ctl, id }: { ctl: SheetsController; id: string }) {
  const spec = ctl.wb.charts(ctl.sid).get(id);
  const [type, setType] = useState<ChartType>(spec?.type ?? 'column');
  const [title, setTitle] = useState(spec?.title ?? '');
  const [xt, setXt] = useState(spec?.axisTitles?.x ?? ''), [yt, setYt] = useState(spec?.axisTitles?.y ?? ''), [y2t, setY2t] = useState(spec?.axisTitles?.y2 ?? '');
  const [stacked, setStacked] = useState(!!spec?.stacked);
  const [legend, setLegend] = useState<string>(spec?.legend ?? 'bottom');
  const dsid = spec?.dataSheet ?? ctl.sid;
  const dr = spec ? ctl.wb.fromIdRange(dsid, spec.range) : null;
  const [range, setRange] = useState(dr ? rangeA1(dr) : '');
  const series = dr ? Array.from({ length: dr.c1 - dr.c0 }, (_, i) => ctl.engine.formatted(dsid, dr.r0, dr.c0 + 1 + i) || `Reihe ${i + 1}`) : [];
  const [kinds, setKinds] = useState<('column' | 'line' | 'area')[]>(() => series.map((_, i) => spec?.seriesTypes?.[i] ?? (i ? 'line' : 'column')));
  const [sec, setSec] = useState<Set<number>>(new Set(spec?.secondary ?? []));
  if (!spec) return null;
  const save = () => safe(ctl, () => {
    const p = parseRange(range);
    if (!p) throw new Error('Ungültiger Datenbereich.');
    const patch: Partial<ChartSpec> = JSON.parse(JSON.stringify({
      type, title: title || undefined, axisTitles: xt || yt || y2t ? { x: xt || undefined, y: yt || undefined, y2: y2t || undefined } : undefined,
      stacked, legend, seriesTypes: type === 'combo' ? kinds : undefined, secondary: sec.size ? [...sec] : undefined, range: ctl.wb.toIdRange(dsid, normRange(p)),
    }));
    if (!patch.axisTitles) patch.axisTitles = undefined;
    ctl.run('updateChart', { id, patch: { ...patch, axisTitles: patch.axisTitles, secondary: sec.size ? [...sec] : undefined, seriesTypes: type === 'combo' ? kinds : undefined } });
  });
  const round = type === 'pie' || type === 'doughnut';
  return (
    <Shell ctl={ctl} title="Diagramm bearbeiten" width={560} footer={<><Button onClick={() => safe(ctl, () => { ctl.selectedChart = id; ctl.run('deleteChart'); })}>Löschen</Button><span className="flex-1" /><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" onClick={save} data-chart-ok="">Übernehmen</Button></>}>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Diagrammtyp"><Select label="Diagrammtyp" value={type} onChange={(v) => setType(v as ChartType)} options={[['column', 'Säulen'], ['bar', 'Balken'], ['line', 'Linie'], ['area', 'Fläche'], ['combo', 'Kombination'], ['pie', 'Kreis'], ['doughnut', 'Ring'], ['scatter', 'Punkte (XY)']]} /></Field>
        <Field label="Datenbereich"><Input aria-label="Datenbereich" className="font-mono" value={range} onChange={(e) => setRange(e.target.value)} /></Field>
        <Field label="Titel" className="col-span-2"><Input aria-label="Titel" value={title} onChange={(e) => setTitle(e.target.value)} /></Field>
        {!round && <><Field label="Titel x-Achse"><Input aria-label="Titel x-Achse" value={xt} onChange={(e) => setXt(e.target.value)} /></Field><Field label="Titel y-Achse"><Input aria-label="Titel y-Achse" value={yt} onChange={(e) => setYt(e.target.value)} /></Field></>}
        {!round && sec.size > 0 && <Field label="Titel rechte Achse"><Input aria-label="Titel rechte Achse" value={y2t} onChange={(e) => setY2t(e.target.value)} /></Field>}
        <Field label="Legende"><Select label="Legende" value={legend} onChange={setLegend} options={[['bottom', 'Unten'], ['right', 'Rechts'], ['top', 'Oben'], ['none', 'Keine']]} /></Field>
        {!round && type !== 'scatter' && <CheckRow checked={stacked} onChange={setStacked}>Gestapelt</CheckRow>}
      </div>
      {!round && type !== 'scatter' && type !== 'bar' && series.length > 0 && (
        <div className="mt-3 rounded-md border" data-chart-series="">
          <div className="grid grid-cols-[1fr_140px_120px] gap-2 border-b px-2 py-1.5 text-xs font-medium text-muted-foreground"><span>Reihe</span><span>{type === 'combo' ? 'Typ' : ''}</span><span>Rechte Achse</span></div>
          {series.map((n, i) => (
            <div key={i} className="grid grid-cols-[1fr_140px_120px] items-center gap-2 px-2 py-1">
              <span className="truncate">{n}</span>
              {type === 'combo' ? <Select label={`Typ ${n}`} value={kinds[i] ?? 'line'} onChange={(v) => setKinds(kinds.map((k, j) => (j === i ? (v as 'line') : k)))} options={[['column', 'Säulen'], ['line', 'Linie'], ['area', 'Fläche']]} /> : <span />}
              <CheckRow checked={sec.has(i)} onChange={(v) => { const s2 = new Set(sec); if (v) s2.add(i); else s2.delete(i); setSec(s2); }}>rechts</CheckRow>
            </div>
          ))}
        </div>
      )}
    </Shell>
  );
}

// ---- page setup, sparkline, cell styles --------------------------------------------------------

export function PrintDialog({ ctl }: { ctl: SheetsController }) {
  const set = ctl.ops.printSetup(ctl.sid);
  const upd = (patch: Partial<PrintSetup> & { areaRange?: null | ReturnType<typeof normRange>; titleRange?: null | ReturnType<typeof normRange> }) => safe(ctl, () => ctl.ops.setPrint(ctl.sid, patch, ctl.origin), false);
  const L = printLayout(ctl, ctl.sid);
  const areaP = set.area ? ctl.wb.fromIdRange(ctl.sid, set.area) : null;
  const [titles, setTitles] = useState(() => { const o = ctl.wb.order(ctl.sid); const t = set.titleRows; if (!t) return ''; const a = o.rowIdx.get(t.r0), b = o.rowIdx.get(t.r1); return a !== undefined && b !== undefined ? `${a + 1}:${b + 1}` : ''; });
  return (
    <Shell ctl={ctl} title="Seite einrichten" width={520} footer={<><Button onClick={() => ctl.run('closeDialog')}>Schließen</Button><Button variant="primary" onClick={() => safe(ctl, () => ctl.run('file.print'))} data-print="">Drucken</Button></>}>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Papierformat"><Select label="Papierformat" value={set.size ?? 'A4'} onChange={(v) => upd({ size: v as 'A4' })} options={[['A4', 'A4'], ['A3', 'A3'], ['A5', 'A5'], ['Letter', 'Letter'], ['Legal', 'Legal']]} /></Field>
        <Field label="Ausrichtung"><Select label="Ausrichtung" value={set.orientation ?? 'portrait'} onChange={(v) => upd({ orientation: v as 'portrait' })} options={[['portrait', 'Hochformat'], ['landscape', 'Querformat']]} /></Field>
        <Field label="Seitenränder"><Select label="Seitenränder" value={set.margins ?? 'normal'} onChange={(v) => upd({ margins: v as 'normal' })} options={[['normal', 'Normal (1,9 cm)'], ['wide', 'Breit (2,5 cm)'], ['narrow', 'Schmal (0,6 cm)']]} /></Field>
        <Field label="Skalierung"><Select label="Skalierung" value={set.fit ?? 'none'} onChange={(v) => upd({ fit: v as 'none' })} options={[['none', 'Tatsächliche Größe'], ['width', 'Alle Spalten auf eine Seite'], ['page', 'Blatt auf eine Seite']]} /></Field>
        <Field label="Druckbereich"><div className="flex gap-1"><Input aria-label="Druckbereich" readOnly className="font-mono" value={areaP ? rangeA1(areaP) : 'Alles mit Inhalt'} /><Button onClick={() => upd({ areaRange: ctl.range })}>Auswahl</Button>{areaP && <Button onClick={() => upd({ areaRange: null })}>Aufheben</Button>}</div></Field>
        <Field label="Wiederholungszeilen"><Input aria-label="Wiederholungszeilen" className="font-mono" placeholder="1:1" value={titles} onChange={(e) => setTitles(e.target.value)} onBlur={() => { const p = titles.trim() ? parseRange(titles.includes(':') ? titles : `${titles}:${titles}`) : null; upd({ titleRange: p ? { r0: p.r0, c0: 0, r1: p.r1, c1: 0 } : null }); }} /></Field>
        <CheckRow checked={!!set.gridlines} onChange={(v) => upd({ gridlines: v })}>Gitternetzlinien drucken</CheckRow>
        <CheckRow checked={!!set.headings} onChange={(v) => upd({ headings: v })}>Zeilen- und Spaltenköpfe drucken</CheckRow>
      </div>
      <div className="mt-3 text-xs text-muted-foreground" data-print-pages="">{L ? `${L.pages.length} Seite${L.pages.length === 1 ? '' : 'n'}` : 'Nichts zu drucken'}{L && L.scale < 1 ? `, verkleinert auf ${Math.round(L.scale * 100)} %` : ''}. Seitenumbrüche zeigt Ansicht, Seitenlayout.</div>
    </Shell>
  );
}

export function SparklineDialog({ ctl }: { ctl: SheetsController }) {
  const r = ctl.range;
  const multi = r.r1 > r.r0 || r.c1 > r.c0;
  const [data, setData] = useState(multi ? rangeA1(r) : '');
  const [cell, setCell] = useState(multi ? cellA1(r.r0, r.c1 + 1) : cellA1(r.r0, r.c0));
  const [type, setType] = useState('line');
  const [color, setColor] = useState<string | null>('#16A34A');
  return (
    <Shell ctl={ctl} title="Sparkline einfügen" width={460} footer={<><Button onClick={() => ctl.run('closeDialog')}>Abbrechen</Button><Button variant="primary" disabled={!data.trim()} onClick={() => safe(ctl, () => ctl.run('insert.sparkline', { range: data, cell, type, color: color ?? undefined }))} data-spark-ok="">Einfügen</Button></>}>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Typ"><Select label="Typ" value={type} onChange={setType} options={[['line', 'Linie'], ['column', 'Säule'], ['winloss', 'Gewinn/Verlust']]} /></Field>
        <Field label="Zelle"><Input aria-label="Zelle" className="font-mono" value={cell} onChange={(e) => setCell(e.target.value)} /></Field>
        <Field label="Datenbereich" className="col-span-2"><Input aria-label="Datenbereich" className="font-mono" value={data} onChange={(e) => setData(e.target.value)} placeholder="B2:M2" /></Field>
        <Field label="Farbe" className="col-span-2"><Swatches label="Farbe" value={color} onChange={setColor} allowNone={false} /></Field>
      </div>
    </Shell>
  );
}

export function CellStylesDialog({ ctl }: { ctl: SheetsController }) {
  return (
    <Shell ctl={ctl} title="Zellenformatvorlagen" width={560} footer={<Button onClick={() => ctl.run('closeDialog')}>Schließen</Button>}>
      <div className="grid grid-cols-3 gap-2" data-cell-styles="">
        {Object.entries(CELL_STYLES).map(([name, st]) => (
          <button key={name} type="button" onClick={() => safe(ctl, () => ctl.run('style.cell', { name }))}
            className="flex h-10 items-center rounded-md border px-3 text-left text-[13px] hover:ring-2 hover:ring-ring/50"
            style={{ background: st.fill ?? 'var(--background)', color: st.font?.color, fontWeight: st.font?.b ? 600 : 400, fontSize: st.font?.sz ? Math.min(18, (st.font.sz * 4) / 3) : undefined, borderBottom: st.border?.b ? `${st.border.b.style === 'thick' ? 3 : st.border.b.style === 'double' ? 3 : 2}px ${st.border.b.style === 'double' ? 'double' : 'solid'} ${st.border.b.color}` : undefined }}>
            {name}
          </button>
        ))}
      </div>
    </Shell>
  );
}

/** The open dialog of the editor. */
export function DialogHost({ ctl }: { ctl: SheetsController }) {
  const d = ctl.dialog;
  if (!d) return null;
  switch (d.kind) {
    case 'function': return <FunctionDialog key={'f' + (d.category ?? 0)} ctl={ctl} category={d.category} />;
    case 'formatCells': return <FormatCellsDialog ctl={ctl} tab={d.tab} />;
    case 'names': return <NameManager ctl={ctl} />;
    case 'cf': return <CfManager ctl={ctl} />;
    case 'validation': return <ValidationDialog ctl={ctl} preset={d.preset as never} />;
    case 'pivot': return <PivotDialog ctl={ctl} id={d.id} />;
    case 'sort': return <SortDialog ctl={ctl} />;
    case 'textToColumns': return <TextToColumnsDialog ctl={ctl} />;
    case 'removeDuplicates': return <RemoveDuplicatesDialog ctl={ctl} />;
    case 'protect': return <ProtectDialog ctl={ctl} whole={d.whole} />;
    case 'link': return <LinkDialog ctl={ctl} />;
    case 'symbol': return <SymbolDialog ctl={ctl} />;
    case 'chart': return <ChartDialog ctl={ctl} id={d.id} />;
    case 'print': return <PrintDialog ctl={ctl} />;
    case 'sparkline': return <SparklineDialog ctl={ctl} />;
    case 'cellStyles': return <CellStylesDialog ctl={ctl} />;
    default: return null;
  }
}

export type { CompareOp };
void decodeRefs;

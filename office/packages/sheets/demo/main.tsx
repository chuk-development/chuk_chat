import './index.css';
import { StrictMode, useEffect, useMemo, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import * as Y from 'yjs';
import { Awareness, applyAwarenessUpdate, encodeAwarenessUpdate } from 'y-protocols/awareness';
import {
  AlignCenter, AlignLeft, AlignRight, BarChart3, Bold, ChartLine, ChartPie, ChartScatter, Download, Euro, Filter, Italic,
  Merge, PaintBucket, Percent, Redo2, Rows3, Columns3, Search, Snowflake, SquareDashed, Undo2, Upload, Wand2, ListChecks, Palette, Sparkles,
} from 'lucide-react';
import { SheetsEditor, initEngine, type SheetsController, type EditorApi, type OfficeUser } from '../src';
import { IconButton, Button } from '../src/ui/primitives';
import { seedBudget } from '../src/demo-data';

const params = new URLSearchParams(location.search);
const PERF = params.has('perf');
const SINGLE = PERF || params.has('single');
const SEED = params.get('seed') ?? (PERF ? 'perf' : 'budget');

const ANNA: OfficeUser = { id: 'anna', name: 'Anna Berg', color: '#0f766e' };
const JONAS: OfficeUser = { id: 'jonas', name: 'Jonas Keller', color: '#c2410c' };

/** Two docs that sync every update to each other (no server). */
function linkedDocs() {
  const a = new Y.Doc(), b = new Y.Doc();
  a.on('update', (u: Uint8Array, origin: unknown) => { if (origin !== 'link') Y.applyUpdate(b, u, 'link'); });
  b.on('update', (u: Uint8Array, origin: unknown) => { if (origin !== 'link') Y.applyUpdate(a, u, 'link'); });
  const aa = new Awareness(a), ab = new Awareness(b);
  aa.on('update', ({ added, updated, removed }: { added: number[]; updated: number[]; removed: number[] }, origin: unknown) => {
    if (origin === 'link') return;
    applyAwarenessUpdate(ab, encodeAwarenessUpdate(aa, [...added, ...updated, ...removed]), 'link');
  });
  ab.on('update', ({ added, updated, removed }: { added: number[]; updated: number[]; removed: number[] }, origin: unknown) => {
    if (origin === 'link') return;
    applyAwarenessUpdate(aa, encodeAwarenessUpdate(ab, [...added, ...updated, ...removed]), 'link');
  });
  aa.setLocalStateField('user', ANNA);
  ab.setLocalStateField('user', JONAS);
  return { a, b, aa, ab };
}

declare global {
  interface Window { __sheets: { a?: SheetsController; b?: SheetsController; docA: Y.Doc; docB: Y.Doc; apiA?: EditorApi; apiB?: EditorApi }; __sheetsDrawMs?: number[] }
}

function seedPerf(ctl: SheetsController) {
  const sid = ctl.sid;
  const t0 = performance.now();
  ctl.doc.transact(() => {
    ctl.ops.growGrid(sid, 100_000, 1_000, ctl.origin);
    const rows: (number | string)[][] = [];
    for (let r = 0; r < 10_000; r++) {
      const line: (number | string)[] = [];
      for (let c = 0; c < 9; c++) line.push(r * 10 + c);
      line.push(`=SUM(A${r + 1}:I${r + 1})`);
      rows.push(line);
    }
    ctl.ops.setCells(sid, 0, 0, rows, ctl.origin, 'en');
  }, ctl.origin);
  (window as unknown as { __perfSeedMs: number }).__perfSeedMs = performance.now() - t0;
}

function Toolbar({ api, ctl }: { api: EditorApi | null; ctl: SheetsController | null }) {
  const fileRef = useRef<HTMLInputElement>(null);
  const run = (c: string, a?: unknown) => { try { api?.run(c, a); } catch (e) { ctl?.flash((e as Error).message, 'error'); } };
  const download = async (fmt: string) => {
    if (!api) return;
    const blob = await api.exportFile(fmt);
    const url = URL.createObjectURL(blob);
    const el = document.createElement('a');
    el.href = url;
    el.download = `Tabelle.${fmt}`;
    el.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  };
  const aiDemo = async () => {
    if (!api) return;
    await api.ai.execute('sheet_set_cells', { range: 'F1', values: [['Marge (KI)'], ...Array.from({ length: 12 }, (_, i) => [`=D${i + 2}/B${i + 2}`]), ['=D14/B14']] });
    await api.ai.execute('sheet_format', { range: 'F1:F14', style: { numberFormat: 'percent' } });
    await api.ai.execute('sheet_format', { range: 'F1', style: { bold: true } });
  };
  const B = (p: { icon: typeof Bold; label: string; onClick: () => void }) => <IconButton icon={p.icon} label={p.label} size={30} onClick={p.onClick} onMouseDown={(e) => e.preventDefault()} />;
  return (
    <div className="flex h-11 shrink-0 items-center gap-0.5 border-b px-2" data-demo-toolbar="">
      <B icon={Undo2} label="Rückgängig" onClick={() => run('undo')} />
      <B icon={Redo2} label="Wiederholen" onClick={() => run('redo')} />
      <div className="mx-1 h-5 w-px bg-border" />
      <B icon={Bold} label="Fett" onClick={() => run('bold')} />
      <B icon={Italic} label="Kursiv" onClick={() => run('italic')} />
      <B icon={Palette} label="Schriftfarbe rot" onClick={() => run('fontColor', { color: '#dc2626' })} />
      <B icon={PaintBucket} label="Füllfarbe" onClick={() => run('fillColor', { color: '#dcfce7' })} />
      <B icon={SquareDashed} label="Alle Rahmen" onClick={() => run('borders', { kind: 'all' })} />
      <B icon={AlignLeft} label="Links" onClick={() => run('align', { h: 'left' })} />
      <B icon={AlignCenter} label="Zentriert" onClick={() => run('align', { h: 'center' })} />
      <B icon={AlignRight} label="Rechts" onClick={() => run('align', { h: 'right' })} />
      <B icon={Merge} label="Verbinden und zentrieren" onClick={() => run('mergeCenter')} />
      <div className="mx-1 h-5 w-px bg-border" />
      <B icon={Euro} label="Währung" onClick={() => run('formatCurrency')} />
      <B icon={Percent} label="Prozent" onClick={() => run('formatPercent')} />
      <div className="mx-1 h-5 w-px bg-border" />
      <B icon={Rows3} label="Zeile einfügen" onClick={() => run('insertRowsAbove')} />
      <B icon={Columns3} label="Spalte einfügen" onClick={() => run('insertColsLeft')} />
      <B icon={Snowflake} label="Erste Zeile fixieren" onClick={() => run('freezeFirstRow')} />
      <B icon={Filter} label="Filter" onClick={() => run('toggleFilter')} />
      <B icon={Wand2} label="Farbskala" onClick={() => run('conditionalFormat')} />
      <B icon={ListChecks} label="Dropdown-Liste" onClick={() => run('dataValidation', { kind: 'list', items: ['Hoch', 'Mittel', 'Niedrig'] })} />
      <div className="mx-1 h-5 w-px bg-border" />
      <B icon={BarChart3} label="Säulendiagramm" onClick={() => run('insertChart', { type: 'column', title: 'Umsatz und Kosten' })} />
      <B icon={ChartLine} label="Liniendiagramm" onClick={() => run('insertChart', { type: 'line' })} />
      <B icon={ChartPie} label="Kreisdiagramm" onClick={() => run('insertChart', { type: 'pie' })} />
      <B icon={ChartScatter} label="Punktdiagramm" onClick={() => run('insertChart', { type: 'scatter' })} />
      <B icon={Search} label="Suchen" onClick={() => run('find')} />
      <B icon={Sparkles} label="KI-Test: Marge-Spalte" onClick={() => void aiDemo()} />
      <div className="ml-auto flex items-center gap-1.5">
        <input ref={fileRef} type="file" accept=".xlsx,.ods,.csv" className="hidden" data-import-input=""
          onChange={async (e) => {
            const f = e.target.files?.[0];
            if (!f || !api) return;
            try { await api.importFile(await f.arrayBuffer(), f.name.split('.').pop() ?? 'xlsx'); } catch (err) { ctl?.flash((err as Error).message, 'error'); }
            e.target.value = '';
          }} />
        <Button onClick={() => fileRef.current?.click()}><Upload style={{ width: 15, height: 15 }} strokeWidth={1.75} />Importieren</Button>
        <Button onClick={() => void download('xlsx')}><Download style={{ width: 15, height: 15 }} strokeWidth={1.75} />xlsx</Button>
        <Button onClick={() => void download('ods')}>ods</Button>
        <Button onClick={() => void download('csv')}>csv</Button>
      </div>
    </div>
  );
}

function Pane({ user, doc, awareness, onCtl, label }: { user: OfficeUser; doc: Y.Doc; awareness: Awareness; onCtl: (c: SheetsController, api: EditorApi) => void; label: string }) {
  const [focused, setFocused] = useState(false);
  return (
    <div className="flex min-w-0 flex-1 flex-col" onFocusCapture={() => setFocused(true)} onBlurCapture={() => setFocused(false)} data-pane={user.id}>
      <div className="flex h-8 shrink-0 items-center gap-2 border-b px-3 text-xs">
        <span className="flex size-5 items-center justify-center rounded-full text-[10px] font-medium text-white" style={{ background: user.color }}>{user.name.split(' ').map((p) => p[0]).join('')}</span>
        <span className="font-medium">{user.name}</span>
        <span className="text-muted-foreground">{label}</span>
        {focused && <span className="ml-auto text-muted-foreground">aktiv</span>}
      </div>
      <SheetsEditor doc={doc} awareness={awareness} user={user} onController={(c) => onCtl(c, c.api)} />
    </div>
  );
}

function App() {
  const docs = useMemo(() => linkedDocs(), []);
  const [ctlA, setCtlA] = useState<SheetsController | null>(null);
  const [ctlB, setCtlB] = useState<SheetsController | null>(null);
  const [active, setActive] = useState<'a' | 'b'>('a');
  const seeded = useRef(false);
  window.__sheets = { docA: docs.a, docB: docs.b, a: ctlA ?? undefined, b: ctlB ?? undefined, apiA: ctlA?.api, apiB: ctlB?.api };
  useEffect(() => {
    if (!ctlA || seeded.current) return;
    seeded.current = true;
    if (SEED === 'budget') seedBudget(ctlA.ops, ctlA.sid, ctlA.origin);
    if (SEED === 'perf') seedPerf(ctlA);
    ctlA.undo.clear();
  }, [ctlA]);
  const cur = active === 'a' ? ctlA : ctlB;
  return (
    <div className="flex h-full flex-col">
      <div className="flex h-12 shrink-0 items-center gap-2 border-b px-3">
        <span className="flex size-7 items-center justify-center rounded-[6px] bg-type text-white" style={{ ['--type' as string]: '#16a34a' }}>
          <Rows3 style={{ width: 16, height: 16 }} strokeWidth={1.75} />
        </span>
        <span className="text-[13px] font-medium">Tabellen-Demo</span>
        <span className="text-xs text-muted-foreground">Zwei verbundene Y.Docs · {SINGLE ? 'Einzelansicht' : 'Anna links, Jonas rechts'}</span>
        <div className="ml-auto flex items-center gap-1 text-xs">
          Werkzeugleiste für
          <Button size="xs" variant={active === 'a' ? 'primary' : 'outline'} onClick={() => setActive('a')}>Anna</Button>
          {!SINGLE && <Button size="xs" variant={active === 'b' ? 'primary' : 'outline'} onClick={() => setActive('b')}>Jonas</Button>}
        </div>
      </div>
      <Toolbar api={cur?.api ?? null} ctl={cur} />
      <div className="flex min-h-0 flex-1">
        <Pane user={ANNA} doc={docs.a} awareness={docs.aa} label="Dokument A" onCtl={(c) => setCtlA(c)} />
        {!SINGLE && <div className="w-px bg-border" />}
        {!SINGLE && <Pane user={JONAS} doc={docs.b} awareness={docs.ab} label="Dokument B" onCtl={(c) => setCtlB(c)} />}
      </div>
    </div>
  );
}

/**
 * Peer mode (?peer=anna|jonas): one editor per page. Playwright runs two
 * browser contexts and relays Yjs and awareness updates between them.
 */
function PeerApp() {
  const who = params.get('peer') === 'jonas' ? JONAS : ANNA;
  const [ready, setReady] = useState<{ doc: Y.Doc; aw: Awareness } | null>(null);
  const [ctl, setCtl] = useState<SheetsController | null>(null);
  useEffect(() => {
    const w = window as unknown as Record<string, unknown>;
    w.__start = (initial?: number[]) => {
      const doc = new Y.Doc();
      if (initial) Y.applyUpdate(doc, new Uint8Array(initial), 'relay');
      const aw = new Awareness(doc);
      aw.setLocalStateField('user', who);
      doc.on('update', (u: Uint8Array, origin: unknown) => { if (origin !== 'relay') (w.__sendUpdate as ((x: number[]) => void) | undefined)?.([...u]); });
      aw.on('update', ({ added, updated, removed }: { added: number[]; updated: number[]; removed: number[] }, origin: unknown) => {
        if (origin === 'relay') return;
        (w.__sendAwareness as ((x: number[]) => void) | undefined)?.([...encodeAwarenessUpdate(aw, [...added, ...updated, ...removed])]);
      });
      w.__applyUpdate = (u: number[]) => Y.applyUpdate(doc, new Uint8Array(u), 'relay');
      w.__applyAwareness = (u: number[]) => applyAwarenessUpdate(aw, new Uint8Array(u), 'relay');
      w.__state = () => [...Y.encodeStateAsUpdate(doc)];
      w.__awState = () => [...encodeAwarenessUpdate(aw, [...aw.getStates().keys()])];
      setReady({ doc, aw });
    };
  }, [who]);
  useEffect(() => {
    if (ctl && params.get('seed') === 'budget') { seedBudget(ctl.ops, ctl.sid, ctl.origin); ctl.undo.clear(); }
    window.__sheets = { docA: ready?.doc as Y.Doc, docB: ready?.doc as Y.Doc, a: ctl ?? undefined, apiA: ctl?.api };
  }, [ctl, ready]);
  if (!ready) return <div data-peer-waiting="">Warte auf Start …</div>;
  return (
    <div className="flex h-full flex-col">
      <Toolbar api={ctl?.api ?? null} ctl={ctl} />
      <Pane user={who} doc={ready.doc} awareness={ready.aw} label="Peer" onCtl={(c) => setCtl(c)} />
    </div>
  );
}

await initEngine();
const root = createRoot(document.getElementById('root')!);
if (params.has('peer')) root.render(<PeerApp />);
else root.render(PERF ? <App /> : <StrictMode><App /></StrictMode>);

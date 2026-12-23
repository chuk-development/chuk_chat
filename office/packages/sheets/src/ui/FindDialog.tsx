/** Find and replace (Strg+F / Strg+H). */
import { ChevronDown, ChevronUp, X } from 'lucide-react';
import { useEffect, useMemo, useRef, useState } from 'react';
import type { SheetsController } from './controller';
import { Button, CheckRow, IconButton, Input } from './primitives';

export function FindDialog({ ctl }: { ctl: SheetsController }) {
  const [q, setQ] = useState('');
  const [rep, setRep] = useState('');
  const [matchCase, setMatchCase] = useState(false);
  const [whole, setWhole] = useState(false);
  const [allSheets, setAllSheets] = useState(false);
  const [idx, setIdx] = useState(-1);
  const ref = useRef<HTMLInputElement>(null);
  const mode = ctl.findOpen;
  useEffect(() => { ref.current?.focus(); ref.current?.select(); }, [mode]);
  const hits = useMemo(() => ctl.ops.find(q, { sheet: allSheets ? undefined : ctl.sid, matchCase, whole }),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [q, matchCase, whole, allSheets, ctl.sid, ctl.engine.version]);
  if (!mode) return null;
  const go = (d: number) => {
    if (!hits.length) { ctl.flash('Keine Treffer.'); return; }
    const n = ((idx + d) % hits.length + hits.length) % hits.length;
    setIdx(n);
    const h = hits[n];
    if (h.sid !== ctl.sid) ctl.setActiveSheet(h.sid);
    ctl.selectCell(h.row, h.col);
    ctl.ensureVisible(h.row, h.col);
    ctl.emit();
  };
  const close = () => { ctl.run('closeFind'); ctl.focusRequest++; ctl.emit(); };
  return (
    <div className="absolute top-12 right-4 z-40 w-[340px] rounded-xl border bg-popover p-3 text-popover-foreground shadow-sm" data-find-dialog="" onKeyDown={(e) => { if (e.key === 'Escape') close(); }}>
      <div className="mb-2 flex items-center justify-between">
        <div className="text-[13px] font-semibold">{mode === 'replace' ? 'Suchen und ersetzen' : 'Suchen'}</div>
        <IconButton icon={X} label="Schließen" size={24} onClick={close} />
      </div>
      <div className="flex items-center gap-1">
        <Input ref={ref} aria-label="Suchen nach" placeholder="Suchen nach" value={q} onChange={(e) => { setQ(e.target.value); setIdx(-1); }} onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); go(e.shiftKey ? -1 : 1); } }} />
        <IconButton icon={ChevronUp} label="Vorheriger Treffer" size={32} onClick={() => go(-1)} />
        <IconButton icon={ChevronDown} label="Nächster Treffer" size={32} onClick={() => go(1)} />
      </div>
      <div className="mt-1 text-xs text-muted-foreground tabular-nums" data-find-count="">
        {q ? (hits.length ? `${idx >= 0 ? idx + 1 : 0} von ${hits.length}` : 'Keine Treffer') : '\u00a0'}
      </div>
      {mode === 'replace' && (
        <Input aria-label="Ersetzen durch" placeholder="Ersetzen durch" className="mt-1" value={rep} onChange={(e) => setRep(e.target.value)} />
      )}
      <div className="mt-2 grid grid-cols-1">
        <CheckRow checked={matchCase} onChange={setMatchCase}>Groß-/Kleinschreibung beachten</CheckRow>
        <CheckRow checked={whole} onChange={setWhole}>Gesamten Zellinhalt vergleichen</CheckRow>
        <CheckRow checked={allSheets} onChange={setAllSheets}>Alle Blätter</CheckRow>
      </div>
      <div className="mt-3 flex justify-end gap-2">
        {mode === 'find' && <Button onClick={() => ctl.run('replace')}>Ersetzen …</Button>}
        {mode === 'replace' && (
          <>
            <Button disabled={ctl.readOnly || idx < 0} onClick={() => { const h = hits[idx]; if (!h) return; const why = ctl.protectionProblem(h.sid, { r0: h.row, c0: h.col, r1: h.row, c1: h.col }); if (why) { ctl.flash(why, 'error'); return; } ctl.ops.replace(q, rep, ctl.origin, { matchCase, whole, only: h }); go(0); }}>Ersetzen</Button>
            <Button variant="primary" disabled={ctl.readOnly || !q} onClick={() => { const blocked = hits.find((h) => ctl.protectionProblem(h.sid, { r0: h.row, c0: h.col, r1: h.row, c1: h.col })); if (blocked) { ctl.flash(ctl.protectionProblem(blocked.sid, { r0: blocked.row, c0: blocked.col, r1: blocked.row, c1: blocked.col })!, 'error'); return; } const n = ctl.ops.replace(q, rep, ctl.origin, { matchCase, whole, sheet: allSheets ? undefined : ctl.sid }); ctl.flash(`${n} Zelle${n === 1 ? '' : 'n'} ersetzt.`); }}>Alle ersetzen</Button>
          </>
        )}
        {mode === 'find' && <Button variant="primary" onClick={() => go(1)}>Weitersuchen</Button>}
      </div>
    </div>
  );
}

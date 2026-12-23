/** Context menu, filter menu and validation dropdown. */
import { useEffect, useMemo, useState } from 'react';
import {
  ArrowDownAZ, ArrowUpAZ, ClipboardPaste, Copy, Eraser, EyeOff, Eye, Filter, FilterX, Merge, Scissors, Trash2,
  BetweenHorizontalStart, BetweenVerticalStart, Snowflake, MessageSquarePlus, StickyNote, Link, Settings2,
} from 'lucide-react';
import type { SheetsController } from './controller';
import { Button, CheckRow, Input, MenuItem, MenuSeparator, Popover } from './primitives';

function useCloseOnOutside(ctl: SheetsController) {
  useEffect(() => {
    const t0 = performance.now();
    // Ignore the mousedown that opened the menu (it is still bubbling).
    const close = (e?: Event) => { if (e && e.timeStamp <= t0) return; ctl.menu = null; ctl.emit(); };
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') close(); };
    window.addEventListener('mousedown', close as (e: Event) => void);
    window.addEventListener('keydown', onKey);
    return () => { window.removeEventListener('mousedown', close); window.removeEventListener('keydown', onKey); };
  }, [ctl]);
}

export function ContextMenu({ ctl, x, y, target, size }: { ctl: SheetsController; x: number; y: number; target: 'cell' | 'row' | 'col'; size: { w: number; h: number } }) {
  useCloseOnOutside(ctl);
  const run = (c: string, a?: unknown) => {
    ctl.menu = null;
    try { ctl.run(c, a); } catch (e) { ctl.flash((e as Error).message, 'error'); }
    ctl.focusRequest++;
    ctl.emit();
  };
  const ro = ctl.readOnly;
  const r = ctl.range;
  const nr = r.r1 - r.r0 + 1, nc = r.c1 - r.c0 + 1;
  const left = Math.min(x, size.w - 250), top = Math.min(y, size.h - 560);
  const pasteSystem = async () => {
    ctl.menu = null;
    if (ctl.clip) { run('paste'); return; }
    try {
      const text = await navigator.clipboard.readText();
      ctl.pasteData(text);
    } catch { ctl.flash('Einfügen über das Menü braucht die Zwischenablage-Freigabe. Nutze Strg+V.', 'error'); }
  };
  return (
    <Popover x={Math.max(4, left)} y={Math.max(4, top)} width={240}>
      <MenuItem icon={Scissors} onClick={() => run('cut')} shortcut="Strg+X" disabled={ro}>Ausschneiden</MenuItem>
      <MenuItem icon={Copy} onClick={() => run('copy')} shortcut="Strg+C">Kopieren</MenuItem>
      <MenuItem icon={ClipboardPaste} onClick={pasteSystem} shortcut="Strg+V" disabled={ro}>Einfügen</MenuItem>
      <MenuItem icon={ClipboardPaste} onClick={() => run('pasteValues')} disabled={ro || !ctl.clip}>Nur Werte einfügen</MenuItem>
      <MenuItem icon={ClipboardPaste} onClick={() => run('pasteFormats')} disabled={ro || !ctl.clip}>Nur Formate einfügen</MenuItem>
      <MenuItem icon={ClipboardPaste} onClick={() => run('pasteTranspose')} disabled={ro || !ctl.clip}>Transponiert einfügen</MenuItem>
      <MenuSeparator />
      {target === 'cell' && <MenuItem icon={MessageSquarePlus} onClick={() => run('insert.comment')} shortcut="Strg+Alt+M" disabled={!ctl.canComment()}>Kommentar</MenuItem>}
      {target === 'cell' && <MenuItem icon={StickyNote} onClick={() => run('insert.note')} shortcut="Umschalt+F2" disabled={ro}>{ctl.ops.noteAt(ctl.sid, r.r0, r.c0) ? 'Notiz bearbeiten' : 'Notiz einfügen'}</MenuItem>}
      {target === 'cell' && <MenuItem icon={Link} onClick={() => run('insert.link')} shortcut="Strg+K" disabled={ro}>Link</MenuItem>}
      {target === 'cell' && <MenuItem icon={Settings2} onClick={() => run('cells.format')} disabled={ro}>Zellen formatieren …</MenuItem>}
      <MenuSeparator />
      {target !== 'col' && <MenuItem icon={BetweenHorizontalStart} onClick={() => run('insertRowsAbove')} disabled={ro}>{nr > 1 ? `${nr} Zeilen oberhalb einfügen` : 'Zeile oberhalb einfügen'}</MenuItem>}
      {target !== 'col' && <MenuItem icon={BetweenHorizontalStart} onClick={() => run('insertRowsBelow')} disabled={ro}>{nr > 1 ? `${nr} Zeilen unterhalb einfügen` : 'Zeile unterhalb einfügen'}</MenuItem>}
      {target !== 'row' && <MenuItem icon={BetweenVerticalStart} onClick={() => run('insertColsLeft')} disabled={ro}>{nc > 1 ? `${nc} Spalten links einfügen` : 'Spalte links einfügen'}</MenuItem>}
      {target !== 'row' && <MenuItem icon={BetweenVerticalStart} onClick={() => run('insertColsRight')} disabled={ro}>{nc > 1 ? `${nc} Spalten rechts einfügen` : 'Spalte rechts einfügen'}</MenuItem>}
      {target !== 'col' && <MenuItem icon={Trash2} onClick={() => run('deleteRows')} disabled={ro}>{nr > 1 ? `Zeilen ${r.r0 + 1}–${r.r1 + 1} löschen` : 'Zeile löschen'}</MenuItem>}
      {target !== 'row' && <MenuItem icon={Trash2} onClick={() => run('deleteCols')} disabled={ro}>{nc > 1 ? `${nc} Spalten löschen` : 'Spalte löschen'}</MenuItem>}
      {target === 'row' && <MenuItem icon={EyeOff} onClick={() => run('hideRows')} disabled={ro}>Zeilen ausblenden</MenuItem>}
      {target === 'row' && <MenuItem icon={Eye} onClick={() => run('unhideRows')} disabled={ro}>Zeilen einblenden</MenuItem>}
      {target === 'col' && <MenuItem icon={EyeOff} onClick={() => run('hideCols')} disabled={ro}>Spalten ausblenden</MenuItem>}
      {target === 'col' && <MenuItem icon={Eye} onClick={() => run('unhideCols')} disabled={ro}>Spalten einblenden</MenuItem>}
      <MenuSeparator />
      <MenuItem icon={Eraser} onClick={() => run('clear')} shortcut="Entf" disabled={ro}>Inhalte löschen</MenuItem>
      {target === 'cell' && <MenuItem icon={ArrowDownAZ} onClick={() => run('sortAsc')} disabled={ro}>Aufsteigend sortieren</MenuItem>}
      {target === 'cell' && <MenuItem icon={ArrowUpAZ} onClick={() => run('sortDesc')} disabled={ro}>Absteigend sortieren</MenuItem>}
      {target === 'cell' && <MenuItem icon={Filter} onClick={() => run('toggleFilter')} disabled={ro}>{ctl.ops.filterRange(ctl.sid) ? 'Filter entfernen' : 'Filter'}</MenuItem>}
      {target === 'cell' && (nr > 1 || nc > 1 || ctl.mergeAt(r.r0, r.c0)) && <MenuItem icon={Merge} onClick={() => run('toggleMerge')} disabled={ro}>{ctl.mergeAt(r.r0, r.c0) ? 'Verbund aufheben' : 'Zellen verbinden'}</MenuItem>}
      {target === 'cell' && <MenuItem icon={Snowflake} onClick={() => run(ctl.frozen().rows || ctl.frozen().cols ? 'unfreeze' : 'freezeAtSelection')} disabled={ro}>{ctl.frozen().rows || ctl.frozen().cols ? 'Fixierung aufheben' : 'Bis hier fixieren'}</MenuItem>}
    </Popover>
  );
}

export function FilterMenu({ ctl, x, y, col }: { ctl: SheetsController; x: number; y: number; col: number }) {
  useCloseOnOutside(ctl);
  const values = useMemo(() => ctl.ops.filterValues(ctl.sid, col), [ctl, col]);
  const colId = ctl.wb.order(ctl.sid).colIds[col];
  const current = (ctl.wb.filter(ctl.sid).get('c:' + colId) as { hidden?: string[] } | undefined)?.hidden ?? [];
  const [hidden, setHidden] = useState<Set<string>>(new Set(current));
  const [q, setQ] = useState('');
  const shown = values.filter((v) => v.toLowerCase().includes(q.toLowerCase()));
  const all = shown.every((v) => !hidden.has(v));
  const close = () => { ctl.menu = null; ctl.focusRequest++; ctl.emit(); };
  const sort = (asc: boolean) => {
    const range = ctl.ops.filterRange(ctl.sid)!;
    const why = ctl.readOnly ? 'Nur Lesen: Änderungen sind nicht erlaubt.' : ctl.protectionProblem(ctl.sid, range);
    if (why) ctl.flash(why, 'error'); else ctl.ops.sort(ctl.sid, range, [{ col, asc }], true, ctl.origin);
    close();
  };
  return (
    <Popover x={x} y={y} width={232} className="p-2">
      <div data-filter-menu="">
        <MenuItem icon={ArrowDownAZ} onClick={() => sort(true)}>Aufsteigend sortieren</MenuItem>
        <MenuItem icon={ArrowUpAZ} onClick={() => sort(false)}>Absteigend sortieren</MenuItem>
        <MenuItem icon={FilterX} onClick={() => { ctl.ops.setFilterCriteria(ctl.sid, col, null, ctl.origin); close(); }} disabled={!current.length}>Filter löschen</MenuItem>
        <MenuSeparator />
        <Input placeholder="Suchen" value={q} onChange={(e) => setQ(e.target.value)} className="mb-1" />
        <div className="max-h-48 overflow-auto">
          <CheckRow checked={all} onChange={(v) => { const n = new Set(hidden); for (const s of shown) { if (v) n.delete(s); else n.add(s); } setHidden(n); }}>(Alle auswählen)</CheckRow>
          {shown.map((v) => (
            <CheckRow key={v} checked={!hidden.has(v)} onChange={(on) => { const n = new Set(hidden); if (on) n.delete(v); else n.add(v); setHidden(n); }}>{v || '(Leer)'}</CheckRow>
          ))}
        </div>
        <div className="mt-2 flex justify-end gap-2">
          <Button onClick={close}>Abbrechen</Button>
          <Button variant="primary" onClick={() => { ctl.ops.setFilterCriteria(ctl.sid, col, hidden.size ? { hidden: [...hidden] } : null, ctl.origin); close(); }}>OK</Button>
        </div>
      </div>
    </Popover>
  );
}

export function ValidationMenu({ ctl, x, y, row, col }: { ctl: SheetsController; x: number; y: number; row: number; col: number }) {
  useCloseOnOutside(ctl);
  const rule = ctl.ops.validationAt(ctl.sid, row, col);
  if (!rule) return null;
  const items = ctl.ops.validationItems(ctl.sid, rule);
  const cur = ctl.engine.formatted(ctl.sid, row, col);
  return (
    <Popover x={x} y={y + 2} width={Math.max(160, 120)}>
      <div data-validation-menu="" role="listbox">
        {items.map((it) => (
          <button
            key={it}
            type="button"
            role="option"
            aria-selected={it === cur}
            onMouseDown={(e) => e.preventDefault()}
            onClick={() => {
              ctl.menu = null;
              const why = ctl.readOnly ? 'Nur Lesen: Änderungen sind nicht erlaubt.' : ctl.protectionProblem(ctl.sid, { r0: row, c0: col, r1: row, c1: col });
              if (why) ctl.flash(why, 'error'); else ctl.ops.setCellInput(ctl.sid, row, col, it, ctl.origin);
              ctl.focusRequest++; ctl.emit();
            }}
            className={'flex h-7 w-full items-center rounded-sm px-2 text-left text-[13px] hover:bg-accent' + (it === cur ? ' bg-accent font-medium' : '')}
          >
            {it}
          </button>
        ))}
      </div>
    </Popover>
  );
}

/** Sheet tab bar (add, rename, delete, reorder, color) and the selection summary. */
import { ChevronLeft, ChevronRight, Pencil, Plus, Trash2, X } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import type { SheetsController } from './controller';
import { cn, IconButton, MenuItem, MenuSeparator, Popover } from './primitives';

const SWATCHES = ['#16a34a', '#2563eb', '#ea580c', '#dc2626', '#ca8a04', '#0891b2', '#71717a'];

export function SheetTabs({ ctl }: { ctl: SheetsController }) {
  const sids = ctl.wb.sheetIds();
  const [renaming, setRenaming] = useState<string | null>(null);
  const [draft, setDraft] = useState('');
  const [dragSid, setDragSid] = useState<string | null>(null);
  const [menu, setMenu] = useState<{ sid: string; x: number; y: number } | null>(null);
  const barRef = useRef<HTMLDivElement>(null);
  const stats = ctl.stats();

  useEffect(() => {
    if (!menu) return;
    const close = () => setMenu(null);
    window.addEventListener('mousedown', close);
    return () => window.removeEventListener('mousedown', close);
  }, [menu]);

  const safe = (c: string, a?: unknown) => { try { ctl.run(c, a); } catch (e) { ctl.flash((e as Error).message, 'error'); } };

  const commitRename = () => {
    if (renaming && draft.trim() && draft !== ctl.wb.sheetName(renaming)) safe('renameSheet', { sid: renaming, name: draft });
    setRenaming(null);
    ctl.focusRequest++;
    ctl.emit();
  };

  return (
    <div ref={barRef} className="relative flex h-8 shrink-0 items-stretch border-t bg-background pr-3 pl-1" data-sheet-tabs="">
      <div className="flex items-center">
        <IconButton icon={Plus} label="Neues Blatt" size={24} disabled={ctl.readOnly} onClick={() => safe('addSheet')} />
      </div>
      <div className="ml-1 flex min-w-0 items-stretch overflow-x-auto" role="tablist">
        {sids.map((sid, i) => {
          const active = sid === ctl.sid;
          const color = ctl.wb.meta(sid).get('color') as string | undefined;
          return (
            <div
              key={sid}
              role="tab"
              aria-selected={active}
              data-sheet-tab={ctl.wb.sheetName(sid)}
              draggable={!ctl.readOnly && renaming !== sid}
              onDragStart={(e) => { setDragSid(sid); e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', sid); }}
              onDragOver={(e) => { if (dragSid) e.preventDefault(); }}
              onDrop={(e) => { e.preventDefault(); if (dragSid && dragSid !== sid) safe('moveSheet', { sid: dragSid, to: i }); setDragSid(null); }}
              onDragEnd={() => setDragSid(null)}
              onMouseDown={(e) => { if (e.button === 0 && renaming !== sid) { if (ctl.edit?.text.startsWith('=')) e.preventDefault(); ctl.setActiveSheet(sid); } }}
              onDoubleClick={() => { if (!ctl.readOnly) { setRenaming(sid); setDraft(ctl.wb.sheetName(sid)); } }}
              onContextMenu={(e) => { e.preventDefault(); const b = barRef.current!.getBoundingClientRect(); setMenu({ sid, x: e.clientX - b.left, y: -8 }); }}
              className={cn(
                'relative flex cursor-pointer items-center px-3 text-xs whitespace-nowrap select-none',
                active ? '-mt-px border-x bg-background font-medium text-foreground' : 'text-muted-foreground hover:text-foreground',
              )}
            >
              {renaming === sid ? (
                <input
                  autoFocus
                  aria-label="Blattname"
                  className="h-6 w-28 rounded-sm border bg-background px-1.5 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
                  value={draft}
                  onChange={(e) => setDraft(e.target.value)}
                  onBlur={commitRename}
                  onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); commitRename(); } if (e.key === 'Escape') { e.preventDefault(); setRenaming(null); ctl.focusRequest++; ctl.emit(); } }}
                />
              ) : ctl.wb.sheetName(sid)}
              {(active || color) && <span className="absolute inset-x-0 bottom-0 h-0.5" style={{ background: active && !color ? 'var(--type)' : color }} />}
            </div>
          );
        })}
      </div>
      <div className="ml-auto flex items-center pl-4 text-xs whitespace-nowrap text-muted-foreground tabular-nums" data-selection-summary="">
        {stats.text as string}
      </div>
      {ctl.message && (
        <div className={cn('absolute bottom-10 left-1/2 z-40 flex -translate-x-1/2 items-center gap-2 rounded-md border bg-popover px-3 py-2 text-[13px] shadow-sm', ctl.message.kind === 'error' && 'border-destructive/40 text-destructive')} role="status" data-toast="">
          {ctl.message.text}
          <button type="button" aria-label="Schließen" className="flex size-5 items-center justify-center rounded-sm hover:bg-accent" onClick={() => { ctl.message = null; ctl.emit(); }}>
            <X style={{ width: 14, height: 14 }} strokeWidth={1.75} />
          </button>
        </div>
      )}
      {menu && (
        <div className="absolute" style={{ left: menu.x, bottom: 36 }}>
          <Popover x={0} y={-8} width={220} className="-translate-y-full">
            <MenuItem icon={Pencil} onClick={() => { setRenaming(menu.sid); setDraft(ctl.wb.sheetName(menu.sid)); setMenu(null); }} disabled={ctl.readOnly}>Umbenennen</MenuItem>
            <MenuItem icon={ChevronLeft} onClick={() => { safe('moveSheet', { sid: menu.sid, to: Math.max(0, sids.indexOf(menu.sid) - 1) }); setMenu(null); }} disabled={ctl.readOnly || sids.indexOf(menu.sid) === 0}>Nach links</MenuItem>
            <MenuItem icon={ChevronRight} onClick={() => { safe('moveSheet', { sid: menu.sid, to: sids.indexOf(menu.sid) + 1 }); setMenu(null); }} disabled={ctl.readOnly || sids.indexOf(menu.sid) === sids.length - 1}>Nach rechts</MenuItem>
            <MenuSeparator />
            <div className="px-2 py-1 text-[11px] text-muted-foreground">Registerfarbe</div>
            <div className="flex items-center gap-1 px-2 pb-1.5">
              {SWATCHES.map((c) => (
                <button key={c} type="button" aria-label={`Farbe ${c}`} onMouseDown={(e) => e.preventDefault()} onClick={() => { safe('setSheetColor', { sid: menu.sid, color: c }); setMenu(null); }} className="size-5 rounded-sm border" style={{ background: c }} />
              ))}
              <button type="button" aria-label="Keine Farbe" onMouseDown={(e) => e.preventDefault()} onClick={() => { safe('setSheetColor', { sid: menu.sid, color: null }); setMenu(null); }} className="flex size-5 items-center justify-center rounded-sm border">
                <X style={{ width: 12, height: 12 }} strokeWidth={1.75} />
              </button>
            </div>
            <MenuSeparator />
            <MenuItem icon={Trash2} danger onClick={() => { safe('deleteSheet', { sid: menu.sid }); setMenu(null); }} disabled={ctl.readOnly || sids.length <= 1}>Löschen</MenuItem>
          </Popover>
        </div>
      )}
    </div>
  );
}

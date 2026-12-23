/** Formula bar: name box, cancel/enter buttons, fx, formula input. */
import { Check, X } from 'lucide-react';
import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { cellA1, rangeA1 } from '../model/a1';
import type { SheetsController } from './controller';
import { CompletionPopup } from './Completion';
import { FormulaText } from './FormulaText';
import { IconButton } from './primitives';

export function FormulaBar({ ctl }: { ctl: SheetsController }) {
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const edit = ctl.edit;
  const a = ctl.sel.active;
  const r = ctl.range;
  const multi = ctl.sel.ranges.length === 1 && (r.r1 > r.r0 || r.c1 > r.c0);
  const nameText = edit ? cellA1(edit.row, edit.col) : multi && !ctl.mergeAt(r.r0, r.c0) ? rangeA1(r) : cellA1(a.row, a.col);
  const [nameDraft, setNameDraft] = useState<string | null>(null);
  const own = edit ? edit.text : ctl.ops.editText(ctl.sid, a.row, a.col);
  // A spill child shows the anchor's formula in grey (Excel).
  const sp = !edit && !own ? ctl.engine.spillAt(ctl.sid, a.row, a.col) : null;
  const ghost = sp && (sp.row !== a.row || sp.col !== a.col) ? ctl.ops.editText(ctl.sid, sp.row, sp.col) : '';
  const shown = own;
  const barFocused = edit?.source === 'bar';

  useLayoutEffect(() => {
    const el = inputRef.current;
    if (!el || !edit || document.activeElement !== el) return;
    if (el.selectionStart !== edit.caret) el.setSelectionRange(edit.caret, edit.caret);
  });

  useEffect(() => { setNameDraft(null); }, [ctl.sid]);

  const onKeyDown = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.nativeEvent.isComposing) return;
    const comp = ctl.completion;
    if (comp?.kind === 'list') {
      if (e.key === 'ArrowDown') { e.preventDefault(); ctl.completionMove(1); return; }
      if (e.key === 'ArrowUp') { e.preventDefault(); ctl.completionMove(-1); return; }
      if (e.key === 'Tab' || e.key === 'Enter') { e.preventDefault(); ctl.acceptCompletion(); return; }
    }
    if (e.key === 'Enter' && e.altKey) {
      e.preventDefault();
      const el = e.currentTarget;
      const t = ctl.edit?.text ?? '';
      ctl.setEditText(t.slice(0, el.selectionStart) + '\n' + t.slice(el.selectionEnd), el.selectionStart + 1, 'bar');
      return;
    }
    if (e.key === 'Enter') { e.preventDefault(); ctl.commitEdit('down', { all: e.ctrlKey }); return; }
    if (e.key === 'Tab') { e.preventDefault(); ctl.commitEdit(e.shiftKey ? 'left' : 'right'); return; }
    if (e.key === 'Escape') { e.preventDefault(); ctl.cancelEdit(); return; }
  };

  return (
    <div className="relative z-20 flex h-9 shrink-0 items-center gap-1 border-b bg-background px-2" data-formula-bar="">
      <input
        aria-label="Namenfeld"
        data-name-box=""
        className="h-7 w-[88px] shrink-0 rounded-sm border bg-background px-2 font-mono text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
        value={nameDraft ?? nameText}
        onFocus={(e) => { setNameDraft(nameText); requestAnimationFrame(() => e.target.select()); }}
        onChange={(e) => setNameDraft(e.target.value)}
        onBlur={() => setNameDraft(null)}
        onKeyDown={(e) => {
          if (e.key === 'Enter') {
            e.preventDefault();
            const v = (nameDraft ?? '').trim();
            const named = ctl.wb.names.get(v);
            try {
              if (named) ctl.run('select', { range: ctl.ops.formulaText(ctl.sid, named.ref, 'en').replace(/^=/, '') });
              else ctl.run('select', { range: v });
            } catch { ctl.flash('Bezug nicht gefunden.', 'error'); }
            setNameDraft(null);
            ctl.focusRequest++;
            ctl.emit();
          } else if (e.key === 'Escape') { e.preventDefault(); setNameDraft(null); ctl.focusRequest++; ctl.emit(); }
        }}
      />
      <div className="mx-1 h-5 w-px bg-border" />
      <IconButton icon={X} label="Abbrechen" size={28} disabled={!edit} onMouseDown={(e) => e.preventDefault()} onClick={() => ctl.cancelEdit()} />
      <IconButton icon={Check} label="Eingeben" size={28} disabled={!edit} onMouseDown={(e) => e.preventDefault()} onClick={() => ctl.commitEdit('none')} />
      <button type="button" aria-label="Funktion einfügen" title="Funktion einfügen (Umschalt+F3)" disabled={ctl.readOnly} onMouseDown={(e) => e.preventDefault()} onClick={() => { try { ctl.run('insert.function'); } catch (err) { ctl.flash((err as Error).message, 'error'); } }} className="flex h-7 w-7 items-center justify-center rounded-sm font-mono text-[13px] text-muted-foreground italic hover:bg-accent disabled:opacity-50" data-fx="">fx</button>
      <div className={'relative h-7 min-w-0 flex-1 rounded-sm border' + (barFocused ? ' ring-2 ring-ring/50' : '')}>
        <div aria-hidden className="pointer-events-none absolute inset-0 overflow-hidden px-2 font-mono text-xs leading-[26px] whitespace-pre text-foreground">
          {ghost ? <span className="text-muted-foreground" data-spill-formula="">{ghost}</span> : <FormulaText text={shown} />}
        </div>
        <textarea
          ref={inputRef}
          aria-label="Bearbeitungsleiste"
          data-formula-input=""
          rows={1}
          spellCheck={false}
          readOnly={ctl.readOnly}
          value={shown}
          onFocus={(e) => {
            if (ctl.readOnly) return;
            if (!ctl.edit) ctl.beginEdit('edit', undefined, 'bar');
            else if (ctl.edit.source !== 'bar') { ctl.edit = { ...ctl.edit, source: 'bar', mode: 'edit' }; ctl.emit(); }
            const el = e.currentTarget;
            requestAnimationFrame(() => ctl.setEditCaret(el.selectionStart));
          }}
          onChange={(e) => ctl.setEditText(e.target.value, e.target.selectionStart, 'bar')}
          onSelect={(e) => { if (ctl.edit && document.activeElement === e.currentTarget && e.currentTarget.selectionStart !== ctl.edit.caret) ctl.setEditCaret(e.currentTarget.selectionStart); }}
          onKeyDown={onKeyDown}
          className="absolute inset-0 resize-none overflow-hidden bg-transparent px-2 font-mono text-xs leading-[26px] whitespace-pre text-transparent outline-none"
          style={{ caretColor: 'var(--foreground)' }}
        />
        {barFocused && ctl.completion && <CompletionPopup ctl={ctl} />}
      </div>
    </div>
  );
}

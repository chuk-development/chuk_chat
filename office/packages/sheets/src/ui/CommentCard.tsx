/**
 * The card next to a cell: comment threads (replies, resolve, @mentions),
 * a new comment (draft), or an Excel-style note. Pinned cards (sticky)
 * stay until closed; hover cards close when the mouse leaves the cell.
 */
import { Check, Trash2, X } from 'lucide-react';
import { useEffect, useMemo, useRef, useState } from 'react';
import type { SheetsController } from './controller';
import type { AxisLayout } from './layout';
import { Button, IconButton, cn } from './primitives';

interface Geo { rows: AxisLayout; cols: AxisLayout; X: (c: number) => number; Y: (r: number) => number }

const initials = (n: string) => n.split(/\s+/).filter(Boolean).slice(0, 2).map((p) => p[0]!.toUpperCase()).join('');

export function when(t: number, now = Date.now()): string {
  const s = Math.round((now - t) / 1000);
  if (s < 60) return 'gerade eben';
  if (s < 3600) return `vor ${Math.round(s / 60)} Min.`;
  if (s < 86400) return `vor ${Math.round(s / 3600)} Std.`;
  return new Date(t).toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit', year: 'numeric' });
}

function Avatar({ name, color }: { name: string; color: string }) {
  return <span className="flex size-6 shrink-0 items-center justify-center rounded-full text-[10px] font-medium text-white" style={{ background: color }}>{initials(name)}</span>;
}

/** Text with @mentions in the accent colour. */
function Rich({ text, known }: { text: string; known: string[] }) {
  const parts: (string | { m: string })[] = [];
  const sorted = [...known].sort((a, b) => b.length - a.length);
  let i = 0, buf = '';
  while (i < text.length) {
    if (text[i] === '@') {
      const rest = text.slice(i + 1);
      const name = sorted.find((n) => rest.toLowerCase().startsWith(n.toLowerCase())) ?? /^[\p{L}\p{N}_.-]+/u.exec(rest)?.[0];
      if (name) { if (buf) parts.push(buf); buf = ''; parts.push({ m: '@' + rest.slice(0, name.length) }); i += name.length + 1; continue; }
    }
    buf += text[i++];
  }
  if (buf) parts.push(buf);
  return <span className="whitespace-pre-wrap break-words">{parts.map((p, k) => (typeof p === 'string' ? p : <span key={k} className="font-medium text-type">{p.m}</span>))}</span>;
}

/** Textarea with @mention suggestions. */
function MentionBox({ ctl, value, onChange, onSubmit, placeholder, autoFocus, label }: { ctl: SheetsController; value: string; onChange: (v: string) => void; onSubmit: () => void; placeholder: string; autoFocus?: boolean; label: string }) {
  const ref = useRef<HTMLTextAreaElement>(null);
  const people = useMemo(() => ctl.knownPeople(), [ctl]);
  const m = /@([\p{L}\p{N}_.-]*)$/u.exec(value.slice(0, ref.current?.selectionStart ?? value.length));
  const list = m ? people.filter((p) => p.name.toLowerCase().startsWith(m[1].toLowerCase()) && p.id !== ctl.user.id).slice(0, 5) : [];
  useEffect(() => { if (autoFocus) ref.current?.focus(); }, [autoFocus]);
  const pick = (name: string) => {
    const at = value.slice(0, ref.current?.selectionStart ?? value.length).lastIndexOf('@');
    onChange(value.slice(0, at) + '@' + name + ' ' + value.slice(ref.current?.selectionStart ?? value.length));
    ref.current?.focus();
  };
  return (
    <div className="relative">
      <textarea
        ref={ref}
        aria-label={label}
        rows={2}
        value={value}
        placeholder={placeholder}
        onChange={(e) => onChange(e.target.value)}
        onKeyDown={(e) => {
          e.stopPropagation();
          if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) { e.preventDefault(); onSubmit(); }
          if (e.key === 'Escape') { e.preventDefault(); ctl.card = null; ctl.focusRequest++; ctl.emit(); }
          if (e.key === 'Tab' && list.length) { e.preventDefault(); pick(list[0].name); }
        }}
        className="block w-full resize-none rounded-md border bg-background px-2 py-1.5 text-[13px] outline-none placeholder:text-muted-foreground focus-visible:ring-2 focus-visible:ring-ring/50"
        data-comment-input=""
      />
      {list.length > 0 && (
        <div className="absolute top-full left-0 z-10 mt-1 w-56 rounded-md border bg-popover p-1 shadow-sm" role="listbox" data-mention-list="">
          {list.map((p) => (
            <button key={p.id} type="button" role="option" aria-selected={false} onMouseDown={(e) => e.preventDefault()} onClick={() => pick(p.name)} className="flex h-8 w-full items-center gap-2 rounded-sm px-2 text-left text-[13px] hover:bg-accent">
              <Avatar name={p.name} color={p.color} />{p.name}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

export function CommentCard({ ctl, geo, size }: { ctl: SheetsController; geo: Geo; size: { w: number; h: number } }) {
  const card = ctl.card!;
  const [text, setText] = useState('');
  const [noteText, setNoteText] = useState(() => ctl.ops.noteAt(ctl.sid, card.row, card.col)?.text ?? '');
  useEffect(() => { setText(''); setNoteText(ctl.ops.noteAt(ctl.sid, card.row, card.col)?.text ?? ''); }, [ctl, card.row, card.col, card.kind]);
  const known = ctl.knownPeople().map((p) => p.name);
  const W = 320;
  let x = geo.X(card.col + 1) + 8;
  if (x + W > size.w - 8) x = Math.max(8, geo.X(card.col) - W - 8);
  const y = Math.max(8, Math.min(geo.Y(card.row) - 4, size.h - 260));
  const close = () => { ctl.card = null; ctl.focusRequest++; ctl.emit(); };
  const safe = (fn: () => void) => { try { fn(); } catch (e) { ctl.flash((e as Error).message, 'error'); } ctl.emit(); };
  const pin = () => { if (!card.sticky) { ctl.card = { ...card, sticky: true }; ctl.emit(); } };
  const threads = card.kind === 'thread' ? ctl.ops.commentsAt(ctl.sid, card.row, card.col).filter((t) => !t.resolved || t.id === card.id) : [];
  const shell = (body: React.ReactNode, label: string) => (
    <div
      role="dialog"
      aria-label={label}
      className="absolute z-30 rounded-xl border bg-popover p-3 text-popover-foreground shadow-sm"
      style={{ left: x, top: y, width: W }}
      onMouseDown={(e) => { e.stopPropagation(); pin(); }}
      onMouseEnter={pin}
      onMouseMove={(e) => e.stopPropagation()}
      data-comment-card={card.kind}
    >
      {body}
    </div>
  );
  if (card.kind === 'note') {
    const note = ctl.ops.noteAt(ctl.sid, card.row, card.col);
    const editable = !ctl.readOnly;
    return shell(
      <>
        <div className="mb-2 flex items-center gap-2">
          <span className="text-[13px] font-semibold">Notiz</span>
          {note && <span className="text-xs text-muted-foreground">{note.author}</span>}
          <IconButton icon={X} label="Schließen" size={24} className="ml-auto" onClick={close} />
        </div>
        {editable ? (
          <textarea
            aria-label="Notiz"
            rows={4}
            value={noteText}
            onChange={(e) => setNoteText(e.target.value)}
            onKeyDown={(e) => { e.stopPropagation(); if (e.key === 'Escape') close(); }}
            className="block w-full resize-none rounded-md border bg-[#FFFDE7] px-2 py-1.5 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
            data-note-input=""
          />
        ) : <div className="rounded-md bg-[#FFFDE7] px-2 py-1.5 text-[13px] whitespace-pre-wrap">{note?.text}</div>}
        {editable && (
          <div className="mt-2 flex justify-end gap-2">
            {note && <Button onClick={() => safe(() => { ctl.run('deleteNote'); close(); })}>Löschen</Button>}
            <Button variant="primary" onClick={() => safe(() => { ctl.ops.setNote(ctl.sid, card.row, card.col, noteText, ctl.user, ctl.origin); close(); })}>Speichern</Button>
          </div>
        )}
      </>,
      'Notiz',
    );
  }
  if (card.kind === 'draft') {
    return shell(
      <>
        <div className="mb-2 flex items-center gap-2">
          <Avatar name={ctl.user.name} color={ctl.user.color} />
          <span className="text-[13px] font-medium">{ctl.user.name}</span>
        </div>
        <MentionBox ctl={ctl} value={text} onChange={setText} autoFocus label="Neuer Kommentar" placeholder="Kommentar, @ für eine Person" onSubmit={() => { if (text.trim()) safe(() => { ctl.ops.addComment(ctl.sid, card.row, card.col, ctl.user, text, ctl.origin, { known }); close(); }); }} />
        <div className="mt-2 flex justify-end gap-2">
          <Button onClick={close}>Abbrechen</Button>
          <Button variant="primary" disabled={!text.trim()} onClick={() => safe(() => { const id = ctl.ops.addComment(ctl.sid, card.row, card.col, ctl.user, text, ctl.origin, { known }); ctl.activeComment = id; close(); })} data-comment-submit="">Kommentieren</Button>
        </div>
      </>,
      'Neuer Kommentar',
    );
  }
  if (!threads.length) return null;
  return shell(
    <div className="flex max-h-[420px] flex-col gap-3 overflow-y-auto">
      {threads.map((t) => (
        <div key={t.id} className={cn('flex flex-col gap-2', t.resolved && 'opacity-60')} data-thread={t.id}>
          <div className="flex items-start gap-2">
            <Avatar name={t.author} color={t.color} />
            <div className="min-w-0 flex-1">
              <div className="truncate text-[13px] leading-4 font-medium">{t.author}</div>
              <div className="text-xs leading-4 text-muted-foreground">{when(t.createdAt)}</div>
            </div>
            <div className="flex shrink-0 items-center">
              {ctl.canComment() && !t.resolved && <IconButton icon={Check} label="Als erledigt markieren" size={24} onClick={() => safe(() => { ctl.ops.setCommentResolved(t.id, true, ctl.user.name, ctl.origin); close(); })} />}
              {ctl.canComment() && (t.authorId === ctl.user.id || !ctl.readOnly) && <IconButton icon={Trash2} label="Kommentar löschen" size={24} onClick={() => safe(() => { ctl.ops.deleteComment(t.id, ctl.origin); close(); })} />}
              {t === threads[0] && <IconButton icon={X} label="Schließen" size={24} onClick={close} />}
            </div>
          </div>
          <div className="-mt-1 ml-8 text-[13px]"><Rich text={t.text} known={known} /></div>
          {t.replies.map((r) => (
            <div key={r.id} className="ml-8 flex items-start gap-2" data-reply={r.id}>
              <Avatar name={r.author} color={r.color} />
              <div className="min-w-0 flex-1">
                <div className="flex items-baseline gap-2"><span className="truncate text-[13px] font-medium">{r.author}</span><span className="shrink-0 text-xs text-muted-foreground">{when(r.createdAt)}</span></div>
                <div className="text-[13px]"><Rich text={r.text} known={known} /></div>
              </div>
            </div>
          ))}
          {t.resolved && <div className="ml-8 text-xs text-muted-foreground">Erledigt{t.resolvedBy ? ` von ${t.resolvedBy}` : ''}</div>}
          {ctl.canComment() && (
            <div className="ml-8">
              <MentionBox ctl={ctl} value={text} onChange={(v) => { setText(v); pin(); }} label="Antworten" placeholder="Antworten, @ für eine Person" onSubmit={() => { if (text.trim()) safe(() => { ctl.ops.replyComment(t.id, ctl.user, text, ctl.origin, known); setText(''); }); }} />
              {text.trim() && (
                <div className="mt-2 flex justify-end gap-2">
                  <Button onClick={() => setText('')}>Abbrechen</Button>
                  <Button variant="primary" onClick={() => safe(() => { ctl.ops.replyComment(t.id, ctl.user, text, ctl.origin, known); setText(''); })} data-reply-submit="">Antworten</Button>
                </div>
              )}
            </div>
          )}
        </div>
      ))}
    </div>,
    'Kommentar',
  );
}

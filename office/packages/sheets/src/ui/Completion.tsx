/** Function list and signature help under the cell editor or formula bar. */
import type { SheetsController } from './controller';
import { cn } from './primitives';

const CATEGORIES: Record<number, string> = {
  1: 'Datenbank', 2: 'Datum und Uhrzeit', 3: 'Technisch', 4: 'Finanzmathematik', 5: 'Information', 6: 'Logik',
  7: 'Nachschlagen und Verweisen', 8: 'Mathematik und Trigonometrie', 9: 'Statistik', 10: 'Text', 11: 'Web',
};

export function CompletionPopup({ ctl, className }: { ctl: SheetsController; className?: string }) {
  const c = ctl.completion;
  if (!c) return null;
  if (c.kind === 'list') {
    const sel = c.items[c.index];
    return (
      <div className={cn('absolute top-full left-0 z-30 mt-1 flex rounded-md border bg-popover text-popover-foreground shadow-sm', className)} data-completion="" onMouseDown={(e) => e.preventDefault()}>
        <div className="w-56 p-1" role="listbox">
          {c.items.map((f, i) => (
            <div
              key={f.en}
              role="option"
              aria-selected={i === c.index}
              className={cn('flex h-7 cursor-pointer items-center rounded-sm px-2 font-mono text-xs', i === c.index && 'bg-accent')}
              onMouseDown={(e) => { e.preventDefault(); ctl.acceptCompletion(i); }}
            >
              {f.de}
            </div>
          ))}
        </div>
        {sel && (
          <div className="w-64 border-l p-3 text-xs">
            <div className="font-mono font-medium">{sel.de}({sel.args.map((a) => a[0]).join('; ')})</div>
            <div className="mt-1 text-muted-foreground">{CATEGORIES[sel.cat] ?? ''}</div>
            <div className="mt-2 leading-snug text-muted-foreground" lang="en">{sel.desc}</div>
          </div>
        )}
      </div>
    );
  }
  const f = c.fn;
  return (
    <div className={cn('absolute top-full left-0 z-30 mt-1 max-w-md rounded-md border bg-popover px-2.5 py-1.5 font-mono text-xs whitespace-nowrap text-popover-foreground shadow-sm', className)} data-signature="">
      {f.de}(
      {f.args.map((a, i) => (
        <span key={a[0]}>
          {i > 0 && '; '}
          <span className={i + 1 === c.arg ? 'font-semibold text-foreground underline underline-offset-2' : 'text-muted-foreground'}>{a[0]}</span>
        </span>
      ))}
      )
    </div>
  );
}

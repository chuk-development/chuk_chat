/** The Sheets editor component (contract: office/ARCHITECTURE.md, EditorProps). */
import { useEffect, useState, useSyncExternalStore } from 'react';
import type { EditorProps } from '../model/types';
import { SheetsController } from './controller';
import { FindDialog } from './FindDialog';
import { FormulaBar } from './FormulaBar';
import { Grid } from './Grid';
import { SheetTabs } from './SheetTabs';
import { DialogHost } from './Dialogs';
import { cn } from './primitives';
import { useRef } from 'react';

export interface SheetsEditorProps extends EditorProps {
  className?: string;
  /** Called with the controller (tests, demo, app shell internals). */
  onController?: (ctl: SheetsController) => void;
}

export function SheetsEditor(props: SheetsEditorProps) {
  const { doc, awareness, user, readOnly, mode, onReady, onController, className, blobs } = props;
  const [ctl, setCtl] = useState<SheetsController | null>(null);
  useEffect(() => {
    // Sheets has no suggestion mode (like Google Sheets): "suggest" = comment only.
    const c = new SheetsController(doc, awareness, user, !!readOnly || mode === 'view' || mode === 'suggest', { commentOnly: !readOnly && mode === 'suggest', blobs });
    setCtl(c);
    onController?.(c);
    onReady?.(c.api);
    return () => c.destroy();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [doc, awareness]);
  useEffect(() => {
    if (ctl) {
      ctl.commentOnly = !readOnly && mode === 'suggest';
      ctl.readOnly = !!readOnly || mode === 'view' || mode === 'suggest';
      ctl.blobs = blobs;
      ctl.emit();
    }
  }, [ctl, readOnly, mode, blobs]);
  if (!ctl) return <div className={cn('flex min-w-0 flex-1 flex-col bg-canvas', className)} />;
  return <EditorBody ctl={ctl} className={className} />;
}

function EditorBody({ ctl, className }: { ctl: SheetsController; className?: string }) {
  useSyncExternalStore(ctl.subscribe, ctl.getVersion);
  const fileRef = useRef<HTMLInputElement>(null);
  const onFile = useRef<((f: File) => void) | null>(null);
  useEffect(() => {
    ctl.pickFile = (accept, cb) => {
      const el = fileRef.current;
      if (!el) return;
      el.accept = accept;
      onFile.current = cb;
      el.value = '';
      el.click();
    };
    return () => { ctl.pickFile = null; };
  }, [ctl]);
  // On-screen keyboard (Android WebView): keep the edited cell above it.
  useEffect(() => {
    const vv = typeof window !== 'undefined' ? window.visualViewport : null;
    if (!vv) return;
    const onResize = () => {
      if (!ctl.edit) return;
      const grid = document.querySelector('[data-sheets-editor] [data-grid]')?.getBoundingClientRect();
      if (!grid) return;
      const visibleH = Math.max(120, Math.min(grid.height, vv.height + vv.offsetTop - grid.top));
      const keep = ctl.viewport;
      ctl.viewport = { w: keep.w, h: visibleH };
      ctl.ensureVisible(ctl.edit.row, ctl.edit.col);
      ctl.viewport = keep;
      ctl.emit();
    };
    vv.addEventListener('resize', onResize);
    return () => vv.removeEventListener('resize', onResize);
  }, [ctl]);
  return (
    <div
      className={cn('relative flex min-h-0 min-w-0 flex-1 flex-col bg-canvas', className)}
      style={{ ['--type' as string]: '#16a34a' }}
      data-sheets-editor=""
      data-user={ctl.user.name}
    >
      {ctl.formulaBarVisible && <FormulaBar ctl={ctl} />}
      <Grid ctl={ctl} />
      <SheetTabs ctl={ctl} />
      <FindDialog ctl={ctl} />
      <DialogHost ctl={ctl} />
      <input ref={fileRef} type="file" className="hidden" aria-hidden tabIndex={-1} data-file-input="" onChange={(e) => { const f = e.target.files?.[0]; if (f) onFile.current?.(f); }} />
    </div>
  );
}

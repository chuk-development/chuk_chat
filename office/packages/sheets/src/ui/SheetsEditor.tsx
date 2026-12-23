/** The Sheets editor component (contract: office/ARCHITECTURE.md, EditorProps). */
import { useEffect, useState, useSyncExternalStore } from 'react';
import type { EditorProps } from '../model/types';
import { SheetsController } from './controller';
import { FindDialog } from './FindDialog';
import { FormulaBar } from './FormulaBar';
import { Grid } from './Grid';
import { SheetTabs } from './SheetTabs';
import { cn } from './primitives';

export interface SheetsEditorProps extends EditorProps {
  className?: string;
  /** Called with the controller (tests, demo, app shell internals). */
  onController?: (ctl: SheetsController) => void;
}

export function SheetsEditor(props: SheetsEditorProps) {
  const { doc, awareness, user, readOnly, mode, onReady, onController, className } = props;
  const [ctl, setCtl] = useState<SheetsController | null>(null);
  useEffect(() => {
    const c = new SheetsController(doc, awareness, user, !!readOnly || mode === 'view');
    setCtl(c);
    onController?.(c);
    onReady?.(c.api);
    return () => c.destroy();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [doc, awareness]);
  useEffect(() => {
    if (ctl) { ctl.readOnly = !!readOnly || mode === 'view'; ctl.emit(); }
  }, [ctl, readOnly, mode]);
  if (!ctl) return <div className={cn('flex min-w-0 flex-1 flex-col bg-canvas', className)} />;
  return <EditorBody ctl={ctl} className={className} />;
}

function EditorBody({ ctl, className }: { ctl: SheetsController; className?: string }) {
  useSyncExternalStore(ctl.subscribe, ctl.getVersion);
  return (
    <div
      className={cn('relative flex min-h-0 min-w-0 flex-1 flex-col bg-canvas', className)}
      style={{ ['--type' as string]: '#16a34a' }}
      data-sheets-editor=""
      data-user={ctl.user.name}
    >
      <FormulaBar ctl={ctl} />
      <Grid ctl={ctl} />
      <SheetTabs ctl={ctl} />
      <FindDialog ctl={ctl} />
    </div>
  );
}

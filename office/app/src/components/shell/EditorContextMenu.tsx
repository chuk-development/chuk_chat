import type { ReactNode } from 'react'

import { findCommand } from '@/commands/maps'
import { shortcutLabel } from '@/commands/shortcuts'
import { ContextMenu, ContextMenuContent, ContextMenuItem, ContextMenuSeparator, ContextMenuShortcut, ContextMenuTrigger } from '@/components/ui/context-menu'
import type { AppId } from '@/integration/types'
import { useTr } from '@/lib/i18n'

type Entry = [string, unknown?] | '-'

/** Right-click actions per app (command ids from the maps). */
export const CONTEXT_MENUS: Record<AppId, Entry[]> = {
  docs: [['clipboard.cut'], ['clipboard.copy'], ['clipboard.paste'], '-', ['insert.comment'], ['insert.link'], '-', ['format.clear'], ['style.apply', { value: 'heading1' }], ['paragraph.bulletList'], '-', ['ai.edit']],
  sheets: [['clipboard.cut'], ['clipboard.copy'], ['clipboard.paste'], '-', ['row.insert'], ['column.insert'], ['row.delete'], ['column.delete'], '-', ['data.sortAsc'], ['data.filter'], ['insert.comment'], '-', ['ai.edit']],
  slides: [['clipboard.cut'], ['clipboard.copy'], ['clipboard.paste'], '-', ['slide.new'], ['slide.duplicate'], ['slide.delete'], '-', ['insert.comment'], ['slide.layout', { value: 'titleContent' }], '-', ['ai.edit']],
}

const LABEL_OVERRIDE: Record<string, string> = {
  'style.apply': 'Als Überschrift 1',
  'slide.layout': 'Layout: Titel und Inhalt',
  'paragraph.bulletList': 'Aufzählung',
}

export function EditorContextMenu({ app, exec, enabled, children }: { app: AppId; exec: (cmd: string, args?: unknown) => void; enabled: (cmd: string) => boolean; children: ReactNode }) {
  const tr = useTr()
  return (
    <ContextMenu>
      <ContextMenuTrigger asChild>{children}</ContextMenuTrigger>
      <ContextMenuContent className="w-60" data-context-menu="">
        {CONTEXT_MENUS[app].map((e, i) => {
          if (e === '-') return <ContextMenuSeparator key={i} />
          const [cmd, args] = e
          const def = findCommand(app, cmd)!
          const Icon = def.icon
          return (
            <ContextMenuItem key={i} className="gap-2.5 text-[13px]" disabled={!enabled(cmd)} onSelect={() => exec(cmd, args)} data-cmd={cmd}>
              {Icon && <Icon className="size-4" strokeWidth={1.75} />}
              {tr(LABEL_OVERRIDE[cmd] ?? def.label)}
              {def.shortcut && <ContextMenuShortcut>{shortcutLabel(def.shortcut)}</ContextMenuShortcut>}
            </ContextMenuItem>
          )
        })}
      </ContextMenuContent>
    </ContextMenu>
  )
}

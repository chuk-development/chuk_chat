/* Renders the command maps as Markdown (COMMANDS.md, for the editor packages). */
import { APP_ORDER, APPS } from '@/lib/apps'

import { EDITOR_COMMANDS, INITIAL_STATE, SHARED_COMMANDS, SHELL_COMMANDS, VIEW_MODES, type CommandDef } from './maps'

function row(c: CommandDef) {
  const state = c.state ? `\`${c.state}\`` : ''
  const args = c.args ? `\`${c.args.replace(/\|/g, "\\|")}\`` : ''
  return `| \`${c.id}\` | ${c.label} | ${c.kind} | ${state} | ${args} | ${c.shortcut ?? ''} |`
}

const HEAD = '| Command | Label | Kind | State key | Args | Shortcut |\n|---|---|---|---|---|---|'

export function renderCommandsMarkdown(): string {
  const out: string[] = []
  out.push('# Chuk Office: command maps')
  out.push('')
  out.push('Generated from `src/commands/maps.ts` (`UPDATE=1 npx vitest run src/commands/markdown.test.ts`). Do not edit by hand.')
  out.push('')
  out.push('The shell calls `EditorApi.run(id, args)` with these ids and reads `EditorApi.getState()[stateKey]`:')
  out.push('`toggle` = boolean (pressed), `value` = the current value, compared with `args.value`. Unknown id: the editor throws.')
  out.push('Shared commands are part of every editor map.')
  out.push('')
  out.push('## Shared (all editors)')
  out.push('')
  out.push(HEAD)
  for (const c of Object.values(SHARED_COMMANDS)) out.push(row(c))
  for (const app of APP_ORDER) {
    out.push('')
    out.push(`## ${APPS[app].label} (\`@office/${app}\`), app-specific`)
    out.push('')
    out.push(HEAD)
    for (const c of Object.values(EDITOR_COMMANDS[app])) if (!SHARED_COMMANDS[c.id]) out.push(row(c))
    out.push('')
    out.push(`View modes (\`view.mode\`): ${VIEW_MODES[app].map((m) => `\`${m.value}\``).join(', ')}.`)
    out.push('')
    out.push(`Initial state of the placeholder: \`${JSON.stringify(INITIAL_STATE[app])}\``)
  }
  out.push('')
  out.push('## Shell (never sent to an editor)')
  out.push('')
  out.push(HEAD)
  for (const c of Object.values(SHELL_COMMANDS)) out.push(row(c))
  out.push('')
  out.push('## Extra state keys the shell reads')
  out.push('')
  out.push('| Key | App | Use |')
  out.push('|---|---|---|')
  out.push('| `canUndo`, `canRedo` | all | enable the quick-access undo/redo buttons |')
  out.push('| `zoom` | all | status bar zoom (percent) |')
  out.push('| `viewMode` | all | status bar view buttons |')
  out.push('| `selectionText` | docs | anchor quote for a new comment |')
  out.push('| `selection` | sheets | anchor (cell reference) for a new comment |')
  out.push('| `slide` | slides | anchor (slide number) for a new comment |')
  out.push('')
  out.push('## Status keys (`EditorApi.getStatus()`)')
  out.push('')
  out.push('- docs: `page`, `pages`, `words`, `language`')
  out.push('- sheets: `mode` ("Bereit"), `sum`, `average`, `count` (selection), `language`')
  out.push('- slides: `slide`, `slides`, `language`')
  out.push('')
  return out.join('\n')
}

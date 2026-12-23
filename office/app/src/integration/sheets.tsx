/*
 * Adapter for @office/sheets. PLACEHOLDER: the static mockup canvas plus a
 * placeholder EditorApi built from the command map (src/commands/maps.ts).
 *
 * Integration: uncomment the alias in vite.config.ts, then
 *   import { SheetsEditor as Real } from '@office/sheets'
 *   export const SheetsEditor: EditorComponent = (p) => <Real {...p} />
 * The shell extras (template, title, importInfo) only feed the placeholder.
 * Only this file imports '@office/sheets'.
 */
import { placeholderEditor, type EditorComponent } from './placeholders/makeEditor'
import { SheetsPlaceholder } from './placeholders/SheetsPlaceholder'

export const SheetsEditor: EditorComponent = placeholderEditor('sheets', SheetsPlaceholder)

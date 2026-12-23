/*
 * Adapter for @office/docs. PLACEHOLDER: the static mockup canvas plus a
 * placeholder EditorApi built from the command map (src/commands/maps.ts).
 *
 * Integration: uncomment the alias in vite.config.ts, then
 *   import { DocsEditor as Real } from '@office/docs'
 *   export const DocsEditor: EditorComponent = (p) => <Real {...p} />
 * The shell extras (template, title, importInfo) only feed the placeholder.
 * Only this file imports '@office/docs'.
 */
import { placeholderEditor, type EditorComponent } from './placeholders/makeEditor'
import { DocsPlaceholder } from './placeholders/DocsPlaceholder'

export const DocsEditor: EditorComponent = placeholderEditor('docs', DocsPlaceholder)

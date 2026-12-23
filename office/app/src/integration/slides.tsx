/*
 * Adapter for @office/slides. PLACEHOLDER: the static mockup canvas plus a
 * placeholder EditorApi built from the command map (src/commands/maps.ts).
 *
 * Integration: uncomment the alias in vite.config.ts, then
 *   import { SlidesEditor as Real } from '@office/slides'
 *   export const SlidesEditor: EditorComponent = (p) => <Real {...p} />
 * The shell extras (template, title, importInfo) only feed the placeholder.
 * Only this file imports '@office/slides'.
 */
import { placeholderEditor, type EditorComponent } from './placeholders/makeEditor'
import { SlidesPlaceholder } from './placeholders/SlidesPlaceholder'

export const SlidesEditor: EditorComponent = placeholderEditor('slides', SlidesPlaceholder)

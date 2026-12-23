/* Registry: app id -> editor adapter. */
import { DocsEditor } from './docs'
import type { EditorComponent } from './placeholders/makeEditor'
import { SheetsEditor } from './sheets'
import { SlidesEditor } from './slides'
import type { AppId } from './types'

export type { EditorComponent, ShellExtras } from './placeholders/makeEditor'

export const EDITORS: Record<AppId, EditorComponent> = {
  docs: DocsEditor,
  sheets: SheetsEditor,
  slides: SlidesEditor,
}

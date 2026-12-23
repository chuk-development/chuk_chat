import { EditorContent, useEditor, type Editor } from '@tiptap/react'
import type { Node as PMNode } from '@tiptap/pm/model'
import { GitCompare, X } from 'lucide-react'
import { createDocsExtensions } from '../extensions'
import type { CompareStats } from '../collab/compare'

/** Read-only redline of an older version against the current document. */
export function CompareView({ doc, stats, label, onClose }: { doc: PMNode; stats: CompareStats; label: string; schemaEditor: Editor; onClose: () => void }) {
  const editor = useEditor(
    {
      extensions: createDocsExtensions(),
      content: doc.toJSON(),
      editable: false,
      shouldRerenderOnTransaction: false,
      editorProps: { attributes: { class: 'od-doc', lang: 'de-DE', 'aria-label': 'Vergleich' } },
    },
    [doc],
  )
  return (
    <div className="od-compare" data-testid="compare-view">
      <div className="od-compare-bar">
        <GitCompare size={16} strokeWidth={1.75} />
        <span className="od-compare-title">Vergleich: {label} mit der aktuellen Fassung</span>
        <span className="od-compare-stat od-chip-ins">
          {stats.insertions} {stats.insertions === 1 ? 'Einfügung' : 'Einfügungen'}
        </span>
        <span className="od-compare-stat od-chip-del">
          {stats.deletions} {stats.deletions === 1 ? 'Löschung' : 'Löschungen'}
        </span>
        <button type="button" className="od-btn" style={{ marginLeft: 'auto' }} onClick={onClose} data-testid="compare-close">
          <X size={14} strokeWidth={1.75} />
          Schließen
        </button>
      </div>
      <div className="od-scroll">
        <div className="od-compare-sheet od-page-editor">
          <EditorContent editor={editor} />
        </div>
      </div>
    </div>
  )
}

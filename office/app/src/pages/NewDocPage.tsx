import { useEffect, useRef } from 'react'
import { useNavigate, useParams, useSearchParams } from 'react-router'

import type { AppId } from '@/integration/types'
import { createDoc, loadIndex } from '@/stores/documents'

/** /new/docs?template=docs-offer&folder=f1 creates a document and opens it. */
export function NewDocPage() {
  const { app } = useParams()
  const [q] = useSearchParams()
  const navigate = useNavigate()
  const started = useRef(false)
  useEffect(() => {
    if (started.current) return
    started.current = true
    const a = (['docs', 'sheets', 'slides'].includes(app ?? '') ? app : 'docs') as AppId
    void (async () => {
      await loadIndex()
      const d = await createDoc({ app: a, template: q.get('template') ?? undefined, folderId: q.get('folder') })
      navigate(`/d/${d.id}`, { replace: true })
    })()
  }, [app, q, navigate])
  return <div className="h-full bg-background" />
}

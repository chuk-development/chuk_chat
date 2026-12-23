import { ArrowUp, FileText, Image as ImageIcon, Paperclip, Square, X } from 'lucide-react'
import { forwardRef, useImperativeHandle, useRef, useState, type KeyboardEvent } from 'react'

import type { Attachment } from '../agent/loop'
import { IconButton } from './common'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from './components/ui/select'
import type { ModelOption } from './useAgentChat'

const MAX_IMAGE_BYTES = 5 * 1024 * 1024
const MAX_TEXT_CHARS = 200_000

function readFile(file: File): Promise<Attachment> {
  return new Promise((resolve, reject) => {
    const r = new FileReader()
    r.onerror = () => reject(new Error(`„${file.name}“ konnte nicht gelesen werden.`))
    if (file.type.startsWith('image/')) {
      if (file.size > MAX_IMAGE_BYTES) return reject(new Error(`„${file.name}“ ist größer als 5 MB.`))
      r.onload = () => resolve({ kind: 'image', name: file.name, dataUrl: String(r.result) })
      r.readAsDataURL(file)
    } else {
      r.onload = () => {
        const text = String(r.result)
        if (text.length > MAX_TEXT_CHARS) reject(new Error(`„${file.name}“ ist zu lang (max. 200 000 Zeichen).`))
        else resolve({ kind: 'text', name: file.name, text })
      }
      r.readAsText(file)
    }
  })
}

export interface ComposerHandle {
  focus(): void
}

export interface ComposerProps {
  running: boolean
  models: ModelOption[]
  modelId: string
  onModelChange(id: string): void
  onSend(text: string, attachments: Attachment[]): void
  onStop(): void
}

/** Composer from the mockup: textarea, attach, model select, send/stop. */
export const Composer = forwardRef<ComposerHandle, ComposerProps>(function Composer(
  { running, models, modelId, onModelChange, onSend, onStop },
  ref,
) {
  const [text, setText] = useState('')
  const [files, setFiles] = useState<Attachment[]>([])
  const [error, setError] = useState<string>()
  const area = useRef<HTMLTextAreaElement>(null)
  const input = useRef<HTMLInputElement>(null)
  useImperativeHandle(ref, () => ({ focus: () => area.current?.focus() }))

  const canSend = !running && (text.trim() !== '' || files.length > 0)
  const submit = () => {
    if (!canSend) return
    onSend(text, files)
    setText('')
    setFiles([])
    setError(undefined)
  }
  const onKeyDown = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing) {
      e.preventDefault()
      submit()
    }
  }
  const pick = async (list: FileList | null) => {
    if (!list) return
    setError(undefined)
    for (const f of Array.from(list)) {
      try {
        const a = await readFile(f)
        setFiles((fs) => [...fs, a])
      } catch (e) {
        setError((e as Error).message)
      }
    }
    if (input.current) input.current.value = ''
  }

  return (
    <div className="shrink-0 p-3">
      <div className="rounded-xl border bg-background shadow-xs focus-within:border-ring dark:bg-input/30">
        {files.length > 0 && (
          <div className="flex flex-wrap gap-1.5 px-2.5 pt-2.5" data-testid="ai-attachments">
            {files.map((f, i) => (
              <span key={i} className="inline-flex h-6 max-w-full items-center gap-1 rounded-md border bg-muted pr-0.5 pl-1.5 text-xs">
                <span className="flex size-3.5 items-center justify-center">
                  {f.kind === 'image' ? <ImageIcon className="size-3.5" strokeWidth={1.75} /> : <FileText className="size-3.5" strokeWidth={1.75} />}
                </span>
                <span className="truncate">{f.name}</span>
                <IconButton icon={X} label="Anhang entfernen" size={20} iconSize={12} onClick={() => setFiles((fs) => fs.filter((_, j) => j !== i))} />
              </span>
            ))}
          </div>
        )}
        <textarea
          ref={area}
          rows={2}
          value={text}
          onChange={(e) => setText(e.target.value)}
          onKeyDown={onKeyDown}
          placeholder="Frag die KI oder beschreibe eine Änderung …"
          aria-label="Nachricht an die KI"
          className="block max-h-40 w-full resize-none bg-transparent px-3 pt-2.5 text-[13px] leading-5 outline-none placeholder:text-muted-foreground"
        />
        <div className="flex items-center gap-1 px-1.5 pt-1 pb-1.5">
          <IconButton icon={Paperclip} label="Datei anhängen" size={28} tooltipSide="top" onClick={() => input.current?.click()} />
          <input
            ref={input}
            type="file"
            multiple
            hidden
            accept="image/*,.txt,.md,.csv,.json,.tsv"
            data-testid="ai-file-input"
            onChange={(e) => void pick(e.target.files)}
          />
          <Select value={modelId} onValueChange={onModelChange}>
            <SelectTrigger
              size="sm"
              aria-label="Modell"
              className="gap-1 border-0 px-2 text-xs shadow-none hover:bg-accent data-[size=sm]:h-7 dark:bg-transparent [&_svg]:size-3.5"
            >
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {models.map((m) => (
                <SelectItem key={m.id} value={m.id} className="text-xs">
                  {m.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          {running ? (
            <button
              type="button"
              aria-label="Stoppen"
              data-icon-button=""
              onClick={onStop}
              className="ml-auto inline-flex size-7 items-center justify-center rounded-md bg-primary text-primary-foreground hover:bg-primary/90"
            >
              <Square className="size-3 fill-current" strokeWidth={2} />
            </button>
          ) : (
            <button
              type="button"
              aria-label="Senden"
              data-icon-button=""
              onClick={submit}
              aria-disabled={!canSend}
              className="ml-auto inline-flex size-7 items-center justify-center rounded-md bg-primary text-primary-foreground hover:bg-primary/90"
            >
              <ArrowUp className="size-4" strokeWidth={2} />
            </button>
          )}
        </div>
      </div>
      {error && <p className="px-1 pt-1.5 text-xs text-destructive">{error}</p>}
    </div>
  )
})

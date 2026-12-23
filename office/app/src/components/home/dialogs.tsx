import { useEffect, useState } from 'react'

import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'

export function RenameDialog({ open, initial, onOpenChange, onSave, title = 'Umbenennen' }: { open: boolean; initial: string; onOpenChange: (o: boolean) => void; onSave: (v: string) => void; title?: string }) {
  const [v, setV] = useState(initial)
  useEffect(() => {
    if (open) setV(initial)
  }, [open, initial])
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="gap-4 rounded-xl p-6 sm:max-w-[420px]" data-dialog="rename">
        <DialogHeader>
          <DialogTitle className="text-base">{title}</DialogTitle>
          <DialogDescription className="sr-only">Neuen Namen eingeben</DialogDescription>
        </DialogHeader>
        <form
          onSubmit={(e) => {
            e.preventDefault()
            if (v.trim()) onSave(v.trim())
          }}
          className="flex flex-col gap-4"
        >
          <Input autoFocus value={v} onChange={(e) => setV(e.target.value)} aria-label="Name" onFocus={(e) => e.currentTarget.select()} className="h-9 text-[13px] md:text-[13px]" />
          <DialogFooter className="gap-2">
            <Button type="button" variant="outline" className="h-9 text-[13px]" onClick={() => onOpenChange(false)}>
              Abbrechen
            </Button>
            <Button type="submit" className="h-9 text-[13px]" disabled={!v.trim()}>
              Speichern
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}

export function ConfirmDialog({ open, onOpenChange, title, text, confirm, onConfirm, destructive }: { open: boolean; onOpenChange: (o: boolean) => void; title: string; text: string; confirm: string; onConfirm: () => void; destructive?: boolean }) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="gap-4 rounded-xl p-6 sm:max-w-[420px]" data-dialog="confirm">
        <DialogHeader>
          <DialogTitle className="text-base">{title}</DialogTitle>
          <DialogDescription className="text-[13px] leading-5">{text}</DialogDescription>
        </DialogHeader>
        <DialogFooter className="gap-2">
          <Button variant="outline" className="h-9 text-[13px]" onClick={() => onOpenChange(false)}>
            Abbrechen
          </Button>
          <Button variant={destructive ? 'destructive' : 'default'} className="h-9 text-[13px]" onClick={onConfirm}>
            {confirm}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

import { Copy, Eye, Lock } from 'lucide-react'

import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { Separator } from '@/components/ui/separator'
import { Switch } from '@/components/ui/switch'

import { IconButton, PersonAvatar } from './common'

function AccessSelect({ value, options, width = 150 }: { value: string; options: string[]; width?: number }) {
  return (
    <Select defaultValue={value}>
      <SelectTrigger size="sm" className="text-[13px] shadow-none" style={{ width }}>
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {options.map((o) => (
          <SelectItem key={o} value={o} className="text-[13px]">
            {o}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}

const LEVELS = ['Kann lesen', 'Kann kommentieren', 'Kann bearbeiten']

export function ShareDialog({ open, onOpenChange, docName }: { open: boolean; onOpenChange: (o: boolean) => void; docName: string }) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent onOpenAutoFocus={(e) => e.preventDefault()} className="gap-5 rounded-xl p-6 shadow-sm sm:max-w-[480px]">
        <DialogHeader className="gap-1.5">
          <DialogTitle className="text-base font-semibold">„{docName}“ teilen</DialogTitle>
          <DialogDescription className="text-[13px] leading-5">
            Nur Personen mit dem Link und dem Schlüssel können das Dokument öffnen. Unser Server sieht den Inhalt nie.
          </DialogDescription>
        </DialogHeader>

        <div className="flex gap-2">
          <Input placeholder="Namen oder E-Mail hinzufügen" className="h-9 text-[13px] md:text-[13px]" />
          <Button variant="default" className="h-9 px-4 text-[13px]">
            Einladen
          </Button>
        </div>

        <div className="flex flex-col gap-2">
          <div className="text-xs text-muted-foreground">Personen mit Zugriff</div>
          <div className="flex items-center gap-3">
            <PersonAvatar initials="DU" size={32} />
            <div className="flex min-w-0 flex-1 flex-col">
              <span className="text-[13px] leading-5 font-medium">Du</span>
              <span className="truncate text-xs text-muted-foreground">du@beispiel.de</span>
            </div>
            <span className="pr-1 text-[13px] text-muted-foreground">Besitzer</span>
          </div>
          <div className="flex items-center gap-3">
            <PersonAvatar initials="AB" size={32} />
            <div className="flex min-w-0 flex-1 flex-col">
              <span className="text-[13px] leading-5 font-medium">Anna Berg</span>
              <span className="truncate text-xs text-muted-foreground">anna.berg@muster.de</span>
            </div>
            <AccessSelect value="Kann bearbeiten" options={LEVELS} />
          </div>
        </div>

        <Separator />

        <div className="flex flex-col gap-3">
          <div className="text-[13px] font-medium">Link</div>
          <div className="flex gap-2">
            <Input readOnly value="docs.chuk.chat/d/8f3k2q#k=••••••" className="h-9 font-mono text-xs md:text-xs" />
            <Button variant="outline" className="h-9 gap-1.5 px-3 text-[13px]">
              <Copy className="size-4" strokeWidth={1.75} />
              Kopieren
            </Button>
          </div>
          <div className="flex items-center justify-between">
            <span className="text-[13px]">Jeder mit dem Link</span>
            <AccessSelect value="Kann lesen" options={LEVELS} />
          </div>
          <div className="flex items-start justify-between gap-4 pt-1">
            <div className="flex flex-col gap-0.5">
              <span className="text-[13px] font-medium">Passwort verlangen</span>
              <span className="text-xs text-muted-foreground">Der Schlüssel wird mit dem Passwort geschützt.</span>
            </div>
            <Switch defaultChecked aria-label="Passwort verlangen" className="mt-0.5" />
          </div>
          <div className="relative">
            <Input type="password" defaultValue="geheim-2027" aria-label="Passwort" className="h-9 pr-10 text-[13px] md:text-[13px]" />
            <div className="absolute inset-y-0 right-1 flex items-center">
              <IconButton icon={Eye} label="Passwort anzeigen" size={28} />
            </div>
          </div>
          <div className="flex items-center justify-between pt-1">
            <span className="text-[13px] font-medium">Ablaufdatum</span>
            <Switch aria-label="Ablaufdatum" />
          </div>
        </div>

        <div className="flex items-center justify-between pt-1">
          <span className="flex items-center gap-1.5 text-xs text-muted-foreground">
            <Lock className="size-3.5" strokeWidth={1.75} />
            Ende-zu-Ende verschlüsselt
          </span>
          <Button className="h-9 px-4 text-[13px]" onClick={() => onOpenChange(false)}>
            Fertig
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  )
}

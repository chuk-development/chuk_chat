import { Copy, Eye, EyeOff, KeyRound, Link2, Lock, Plus, Trash2 } from 'lucide-react'
import { useState } from 'react'
import { toast } from 'sonner'

import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'
import { Select, SelectContent, SelectItem, SelectSeparator, SelectTrigger, SelectValue } from '@/components/ui/select'
import { Separator } from '@/components/ui/separator'
import { Switch } from '@/components/ui/switch'
import { canWrite, keyFragment, linkOrigin, maskLink, newSlot, passwordFragment, randomId, type LinkRole, type ShareLinkInfo } from '@/integration/crypto'
import { createPasswordLink, deletePasswordLink } from '@/integration/sync'
import { cn } from '@/lib/utils'
import { me, setLinks, setMembers, useIndex, type DocEntry } from '@/stores/documents'

import { IconButton, PersonAvatar, Tip } from './common'

export const ROLE_LABELS: Record<LinkRole, string> = {
  viewer: 'Kann lesen',
  commenter: 'Kann kommentieren',
  editor: 'Kann bearbeiten',
}
const ROLES: LinkRole[] = ['viewer', 'commenter', 'editor']

function RoleSelect({ value, onChange, width = 168, label, allowRemove, onRemove }: { value: LinkRole; onChange: (r: LinkRole) => void; width?: number; label: string; allowRemove?: boolean; onRemove?: () => void }) {
  return (
    <Select
      value={value}
      onValueChange={(v) => {
        if (v === '__remove') onRemove?.()
        else onChange(v as LinkRole)
      }}
    >
      <SelectTrigger size="sm" aria-label={label} className="shrink-0 text-[13px] shadow-none" style={{ width }}>
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {ROLES.map((r) => (
          <SelectItem key={r} value={r} className="text-[13px]" disabled={r === 'commenter'}>
            {ROLE_LABELS[r]}
            {r === 'commenter' && <span className="ml-2 text-xs text-muted-foreground">Folgt</span>}
          </SelectItem>
        ))}
        {allowRemove && (
          <>
            <SelectSeparator />
            <SelectItem value="__remove" className="text-[13px] text-destructive">
              Zugriff entfernen
            </SelectItem>
          </>
        )}
      </SelectContent>
    </Select>
  )
}

async function copy(text: string, what = 'Link kopiert') {
  try {
    await navigator.clipboard.writeText(text)
    toast.success(what)
  } catch {
    toast.error('Kopieren nicht möglich. Bitte den Link markieren und kopieren.')
  }
}

export function ShareDialog({ docId, open, onOpenChange, onRevokeAll }: { docId: string | null; open: boolean; onOpenChange: (o: boolean) => void; onRevokeAll?: () => Promise<void> }) {
  const doc = useIndex((s) => s.docs.find((d) => d.id === docId))
  return (
    <Dialog open={open && !!doc} onOpenChange={onOpenChange}>
      {doc && (
        <DialogContent onOpenAutoFocus={(e) => e.preventDefault()} className="max-h-[calc(100dvh-32px)] gap-5 overflow-y-auto rounded-xl p-6 shadow-sm sm:max-w-[520px]" data-dialog="share">
          <ShareBody doc={doc} onDone={() => onOpenChange(false)} onRevokeAll={onRevokeAll} />
        </DialogContent>
      )}
    </Dialog>
  )
}

function ShareBody({ doc, onDone, onRevokeAll }: { doc: DocEntry; onDone: () => void; onRevokeAll?: () => Promise<void> }) {
  const [confirmRevoke, setConfirmRevoke] = useState(false)
  const owner = doc.owner.id === me().id
  const canShare = canWrite(doc.keys)
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  const [creating, setCreating] = useState(doc.links.length === 0 && canShare)
  const [linkRole, setLinkRole] = useState<LinkRole>('viewer')
  const [pwOn, setPwOn] = useState(false)
  const [pw, setPw] = useState('')
  const [showPw, setShowPw] = useState(false)

  const changeRole = (id: string, role: LinkRole) => setMembers(doc.id, doc.members.map((m) => (m.person.id === id ? { ...m, role } : m)))
  const removeMember = async (id: string) => {
    await setMembers(doc.id, doc.members.filter((m) => m.person.id !== id))
  }

  const createLink = async () => {
    if (pwOn && pw.length < 6) {
      setError('Das Passwort braucht mindestens 6 Zeichen.')
      return
    }
    setError(null)
    setBusy(true)
    try {
      const role: 'viewer' | 'editor' = linkRole === 'editor' ? 'editor' : 'viewer'
      let url: string
      let slot: string | undefined
      if (pwOn) {
        slot = newSlot()
        await createPasswordLink({ docId: doc.id, keys: doc.keys, password: pw, slot, edit: role === 'editor' })
        url = `${linkOrigin()}/d/${doc.id}${passwordFragment(slot, doc.app)}`
      } else {
        url = `${linkOrigin()}/d/${doc.id}${keyFragment(doc.keys, role, doc.app)}`
      }
      const link: ShareLinkInfo = { id: randomId(6), role, url, passwordProtected: pwOn, ...(slot ? { slot } : {}), expiresAt: null, createdAt: Date.now() }
      await setLinks(doc.id, [...doc.links, link])
      setCreating(false)
      setPw('')
      setPwOn(false)
      setShowPw(false)
      setLinkRole('viewer')
      await copy(link.url, 'Link erstellt und kopiert')
    } catch (e) {
      setError(e instanceof TypeError ? 'Keine Verbindung zum Server. Passwort-Links brauchen eine Verbindung.' : e instanceof Error ? e.message : String(e))
    } finally {
      setBusy(false)
    }
  }

  const revoke = async (l: ShareLinkInfo) => {
    if (l.passwordProtected && l.slot) {
      try {
        await deletePasswordLink({ docId: doc.id, keys: doc.keys, slot: l.slot })
      } catch (e) {
        toast.error('Widerruf fehlgeschlagen', { description: e instanceof Error ? e.message : String(e) })
        return
      }
    }
    const rest = doc.links.filter((x) => x.id !== l.id)
    await setLinks(doc.id, rest)
    if (rest.length === 0) setCreating(true)
    if (l.passwordProtected) toast('Link widerrufen', { description: 'Das Passwort öffnet das Dokument nicht mehr.' })
    else toast('Link aus der Liste entfernt', { description: 'Der Schlüssel steckt im Link selbst. Wer ihn schon hat, kommt weiter hinein: dafür „Alle Links widerrufen“.' })
  }

  return (
    <>
      <DialogHeader className="gap-1.5">
        <DialogTitle className="text-base font-semibold">„{doc.title}“ teilen</DialogTitle>
        <DialogDescription className="text-[13px] leading-5">Nur Personen mit dem Link und dem Schlüssel können das Dokument öffnen. Unser Server sieht den Inhalt nie.</DialogDescription>
      </DialogHeader>

      {canShare && (
        <div className="flex flex-col gap-1.5">
          <Tip label="Einladen mit Konto: Folgt. Teile bis dahin einen Link.">
            <form noValidate className="flex gap-2" onSubmit={(e) => e.preventDefault()} aria-disabled="true" data-unavailable="">
              <Input placeholder="Namen oder E-Mail hinzufügen" aria-label="E-Mail-Adresse" type="email" disabled className="h-9 min-w-0 flex-1 text-[13px] md:text-[13px]" />
              <Button type="submit" className="h-9 px-4 text-[13px]" disabled>
                Einladen
              </Button>
            </form>
          </Tip>
          <p className="text-xs text-muted-foreground">Einladen mit Konto folgt. Bis dahin: Link erstellen und weitergeben.</p>
        </div>
      )}

      <div className="flex flex-col gap-2.5">
        <div className="text-xs text-muted-foreground">Personen mit Zugriff</div>
        <ul className="flex flex-col gap-2.5" aria-label="Personen mit Zugriff">
          <li className="flex items-center gap-3">
            <PersonAvatar name={doc.owner.name} color={doc.owner.color} size={32} />
            <div className="flex min-w-0 flex-1 flex-col">
              <span className="text-[13px] leading-5 font-medium">{owner ? 'Du' : doc.owner.name}</span>
              <span className="truncate text-xs text-muted-foreground">{doc.owner.email ?? (owner ? 'Dieses Konto' : '')}</span>
            </div>
            <span className="pr-1 text-[13px] text-muted-foreground">{owner || doc.owner.id !== 'unknown' ? 'Besitzer' : ''}</span>
          </li>
          {doc.members.map((m) => {
            const isMe = m.person.id === me().id
            return (
              <li key={m.person.id} className="flex items-center gap-3" data-member={m.person.email ?? m.person.id}>
                <PersonAvatar name={m.person.name} color={m.person.color} size={32} />
                <div className="flex min-w-0 flex-1 flex-col">
                  <span className="text-[13px] leading-5 font-medium">{isMe ? 'Du' : m.person.name}</span>
                  <span className="truncate text-xs text-muted-foreground">{m.person.email}</span>
                </div>
                {owner ? (
                  <RoleSelect value={m.role === 'owner' ? 'editor' : m.role} onChange={(r) => changeRole(m.person.id, r)} label={`Rolle von ${m.person.name}`} allowRemove onRemove={() => removeMember(m.person.id)} />
                ) : (
                  <span className="pr-1 text-[13px] text-muted-foreground">{m.role === 'owner' ? 'Besitzer' : ROLE_LABELS[m.role]}</span>
                )}
              </li>
            )
          })}
        </ul>
      </div>

      <Separator />

      <div className="flex flex-col gap-3">
        <div className="flex items-center justify-between">
          <div className="text-[13px] font-medium">Links</div>
          {canShare && !creating && (
            <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-[13px]" onClick={() => setCreating(true)}>
              <Plus className="size-4" strokeWidth={1.75} />
              Neuer Link
            </Button>
          )}
        </div>

        {doc.links.length > 0 && (
          <ul className="flex flex-col gap-2" aria-label="Aktive Links">
            {doc.links.map((l) => (
              <li key={l.id} className="flex flex-col gap-2 rounded-lg border p-3" data-link={l.id}>
                <div className="flex gap-2">
                  <Input readOnly value={maskLink(l.url)} aria-label="Link" className="h-9 min-w-0 flex-1 font-mono text-xs md:text-xs" />
                  <Button variant="outline" className="h-9 gap-1.5 px-3 text-[13px]" onClick={() => copy(l.url)}>
                    <Copy className="size-4" strokeWidth={1.75} />
                    Kopieren
                  </Button>
                </div>
                <div className="flex items-center gap-3 text-xs text-muted-foreground">
                  <span className="flex items-center gap-1.5 text-foreground">
                    <Link2 className="size-3.5" strokeWidth={1.75} />
                    Jeder mit dem Link: {ROLE_LABELS[l.role]}
                  </span>
                  {l.passwordProtected && (
                    <span className="flex items-center gap-1">
                      <KeyRound className="size-3.5" strokeWidth={1.75} />
                      Passwort
                    </span>
                  )}
                  {canShare && (
                    <Button variant="ghost" size="sm" className="ml-auto h-7 gap-1.5 px-2 text-xs text-destructive hover:text-destructive" onClick={() => revoke(l)}>
                      <Trash2 className="size-3.5" strokeWidth={1.75} />
                      {l.passwordProtected ? 'Widerrufen' : 'Entfernen'}
                    </Button>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}

        {canShare && creating && (
          <div className="flex flex-col gap-3" data-link-form="">
            <div className="flex items-center justify-between gap-3">
              <span className="text-[13px]">Jeder mit dem Link</span>
              <RoleSelect value={linkRole} onChange={setLinkRole} label="Rolle für Link" />
            </div>
            <div className="flex items-start justify-between gap-4 pt-1">
              <div className="flex flex-col gap-0.5">
                <span className="text-[13px] font-medium">Passwort verlangen</span>
                <span className="text-xs text-muted-foreground">Der Schlüssel wird mit dem Passwort geschützt.</span>
              </div>
              <Switch checked={pwOn} onCheckedChange={setPwOn} aria-label="Passwort verlangen" className="mt-0.5" />
            </div>
            {pwOn && (
              <div className="relative">
                <Input
                  type={showPw ? 'text' : 'password'}
                  value={pw}
                  onChange={(e) => setPw(e.target.value)}
                  aria-label="Passwort"
                  placeholder="Mindestens 6 Zeichen"
                  autoComplete="new-password"
                  className="h-9 pr-10 text-[13px] md:text-[13px]"
                />
                <div className="absolute inset-y-0 right-1 flex items-center">
                  <IconButton icon={showPw ? EyeOff : Eye} label={showPw ? 'Passwort verbergen' : 'Passwort anzeigen'} size={28} onClick={() => setShowPw((s) => !s)} />
                </div>
              </div>
            )}
            <Tip label="Ablaufdatum: Folgt">
              <div className="flex items-center justify-between gap-4 pt-1 opacity-50" data-unavailable="">
                <span className="text-[13px] font-medium">Ablaufdatum</span>
                <Switch checked={false} disabled aria-label="Ablaufdatum" />
              </div>
            </Tip>
            {error && (
              <p role="alert" className="text-xs text-destructive">
                {error}
              </p>
            )}
            <div className="flex justify-end gap-2">
              {doc.links.length > 0 && (
                <Button variant="ghost" className="h-9 px-3 text-[13px]" onClick={() => setCreating(false)}>
                  Abbrechen
                </Button>
              )}
              <Button variant="outline" className="h-9 gap-1.5 px-3 text-[13px]" onClick={createLink} disabled={busy}>
                <Link2 className="size-4" strokeWidth={1.75} />
                Link erstellen
              </Button>
            </div>
          </div>
        )}
        {!canShare && <p className="text-xs text-muted-foreground">Mit einem Lese-Link kannst du keine neuen Links erstellen.</p>}
      </div>

      {canShare && onRevokeAll && doc.links.length > 0 && (
        <div className="flex flex-col gap-2 rounded-lg border p-3" data-revoke-all="">
          {confirmRevoke ? (
            <>
              <p className="text-xs leading-5">Das Dokument bekommt neue Schlüssel. Alle bisherigen Links und Passwort-Links öffnen es danach nicht mehr. Wer weiter Zugriff haben soll, braucht einen neuen Link.</p>
              <div className="flex justify-end gap-2">
                <Button variant="ghost" className="h-8 px-3 text-[13px]" onClick={() => setConfirmRevoke(false)}>
                  Abbrechen
                </Button>
                <Button
                  variant="destructive"
                  className="h-8 px-3 text-[13px]"
                  disabled={busy}
                  onClick={async () => {
                    setBusy(true)
                    try {
                      await onRevokeAll()
                      setConfirmRevoke(false)
                      setCreating(true)
                      toast.success('Alle Links widerrufen', { description: 'Das Dokument hat neue Schlüssel.' })
                    } catch (e) {
                      toast.error('Widerruf fehlgeschlagen', { description: e instanceof Error ? e.message : String(e) })
                    } finally {
                      setBusy(false)
                    }
                  }}
                >
                  Schlüssel erneuern
                </Button>
              </div>
            </>
          ) : (
            <div className="flex items-center justify-between gap-3">
              <span className="text-xs text-muted-foreground">Ein Link ist in falsche Hände geraten?</span>
              <Button variant="outline" className="h-8 px-3 text-[13px]" onClick={() => setConfirmRevoke(true)}>
                Alle Links widerrufen
              </Button>
            </div>
          )}
        </div>
      )}

      <div className={cn('flex items-center justify-between pt-1')}>
        <span className="flex items-center gap-1.5 text-xs text-muted-foreground">
          <Lock className="size-3.5" strokeWidth={1.75} />
          Ende-zu-Ende verschlüsselt
        </span>
        <Button
          className="h-9 px-4 text-[13px]"
          onClick={onDone}
        >
          Fertig
        </Button>
      </div>
    </>
  )
}

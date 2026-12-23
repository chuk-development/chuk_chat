import { CalendarClock, Copy, Eye, EyeOff, KeyRound, Link2, Lock, Plus, Trash2 } from 'lucide-react'
import { useState } from 'react'
import { toast } from 'sonner'

import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'
import { Select, SelectContent, SelectItem, SelectSeparator, SelectTrigger, SelectValue } from '@/components/ui/select'
import { Separator } from '@/components/ui/separator'
import { Switch } from '@/components/ui/switch'
import { createShareLink, maskLink, revokeRecipient, revokeShareLink, wrapKeyForRecipient, type LinkRole } from '@/integration/crypto'
import { cn } from '@/lib/utils'
import { me, setLinks, setMembers, useIndex, type DocEntry, type Member } from '@/stores/documents'

import { IconButton, PersonAvatar } from './common'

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
          <SelectItem key={r} value={r} className="text-[13px]">
            {ROLE_LABELS[r]}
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

const COLORS = ['#0f766e', '#57534e', '#9f1239', '#1e40af', '#854d0e', '#3f6212', '#6b21a8']

function personFromEmail(email: string) {
  const local = email.split('@')[0]
  const name = local
    .split(/[._-]+/)
    .filter(Boolean)
    .map((p) => p[0].toUpperCase() + p.slice(1))
    .join(' ')
  let h = 0
  for (const c of email) h = (h * 31 + c.charCodeAt(0)) >>> 0
  return { id: `p-${h.toString(36)}`, name: name || email, email, color: COLORS[h % COLORS.length] }
}

async function copy(text: string, what = 'Link kopiert') {
  try {
    await navigator.clipboard.writeText(text)
    toast.success(what)
  } catch {
    toast.error('Kopieren nicht möglich. Bitte den Link markieren und kopieren.')
  }
}

export function ShareDialog({ docId, open, onOpenChange }: { docId: string | null; open: boolean; onOpenChange: (o: boolean) => void }) {
  const doc = useIndex((s) => s.docs.find((d) => d.id === docId))
  return (
    <Dialog open={open && !!doc} onOpenChange={onOpenChange}>
      {doc && (
        <DialogContent onOpenAutoFocus={(e) => e.preventDefault()} className="max-h-[calc(100dvh-32px)] gap-5 overflow-y-auto rounded-xl p-6 shadow-sm sm:max-w-[520px]" data-dialog="share">
          <ShareBody doc={doc} onDone={() => onOpenChange(false)} />
        </DialogContent>
      )}
    </Dialog>
  )
}

function ShareBody({ doc, onDone }: { doc: DocEntry; onDone: () => void }) {
  const owner = doc.owner.id === me().id
  const [email, setEmail] = useState('')
  const [inviteRole, setInviteRole] = useState<LinkRole>('editor')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  const [creating, setCreating] = useState(doc.links.length === 0)
  const [linkRole, setLinkRole] = useState<LinkRole>('viewer')
  const [pwOn, setPwOn] = useState(false)
  const [pw, setPw] = useState('')
  const [showPw, setShowPw] = useState(false)
  const [expOn, setExpOn] = useState(false)
  const [exp, setExp] = useState(() => new Date(Date.now() + 14 * 86400000).toISOString().slice(0, 10))

  const invite = async () => {
    const e = email.trim().toLowerCase()
    setError(null)
    if (!e) return
    if (doc.members.some((m) => m.person.email === e)) {
      setError('Diese Person hat schon Zugriff.')
      return
    }
    setBusy(true)
    try {
      await wrapKeyForRecipient({ docId: doc.id, keys: doc.keys, email: e, role: inviteRole })
      const next: Member[] = [...doc.members, { person: personFromEmail(e), role: inviteRole }]
      await setMembers(doc.id, next)
      setEmail('')
      toast.success(`${e} eingeladen`, { description: 'Der Schlüssel wurde für diese Person verschlüsselt.' })
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err))
    } finally {
      setBusy(false)
    }
  }

  const changeRole = (id: string, role: LinkRole) => setMembers(doc.id, doc.members.map((m) => (m.person.id === id ? { ...m, role } : m)))
  const removeMember = async (id: string) => {
    await revokeRecipient(doc.id, id)
    await setMembers(doc.id, doc.members.filter((m) => m.person.id !== id))
    toast('Zugriff entfernt', { description: 'Der Dokumentschlüssel wird erneuert.' })
  }

  const createLink = async () => {
    if (pwOn && pw.length < 6) {
      setError('Das Passwort braucht mindestens 6 Zeichen.')
      return
    }
    setError(null)
    const link = await createShareLink({
      docId: doc.id,
      keys: doc.keys,
      role: linkRole,
      password: pwOn ? pw : undefined,
      expiresAt: expOn ? new Date(exp + 'T23:59:59').getTime() : null,
    })
    await setLinks(doc.id, [...doc.links, link])
    setCreating(false)
    setPw('')
    setPwOn(false)
    setShowPw(false)
    setExpOn(false)
    setLinkRole('viewer')
    await copy(link.url, 'Link erstellt und kopiert')
  }

  const revoke = async (id: string) => {
    await revokeShareLink(doc.id, id)
    const rest = doc.links.filter((l) => l.id !== id)
    await setLinks(doc.id, rest)
    if (rest.length === 0) setCreating(true)
    toast('Link widerrufen', { description: 'Wer nur diesen Link hat, kommt nicht mehr hinein.' })
  }

  return (
    <>
      <DialogHeader className="gap-1.5">
        <DialogTitle className="text-base font-semibold">„{doc.title}“ teilen</DialogTitle>
        <DialogDescription className="text-[13px] leading-5">Nur Personen mit dem Link und dem Schlüssel können das Dokument öffnen. Unser Server sieht den Inhalt nie.</DialogDescription>
      </DialogHeader>

      {owner && (
        <div className="flex flex-col gap-1.5">
          <form
            noValidate
            className="flex gap-2"
            onSubmit={(e) => {
              e.preventDefault()
              void invite()
            }}
          >
            <Input
              placeholder="Namen oder E-Mail hinzufügen"
              aria-label="E-Mail-Adresse"
              type="email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              aria-invalid={!!error && !!email}
              className="h-9 min-w-0 flex-1 text-[13px] md:text-[13px]"
            />
            <RoleSelect value={inviteRole} onChange={setInviteRole} width={150} label="Rolle für Einladung" />
            <Button type="submit" className="h-9 px-4 text-[13px]" disabled={busy || !email.trim()}>
              Einladen
            </Button>
          </form>
          {error && (
            <p role="alert" className="text-xs text-destructive">
              {error}
            </p>
          )}
        </div>
      )}

      <div className="flex flex-col gap-2.5">
        <div className="text-xs text-muted-foreground">Personen mit Zugriff</div>
        <ul className="flex flex-col gap-2.5" aria-label="Personen mit Zugriff">
          <li className="flex items-center gap-3">
            <PersonAvatar name={owner ? 'Du' : doc.owner.name} color={doc.owner.color} size={32} />
            <div className="flex min-w-0 flex-1 flex-col">
              <span className="text-[13px] leading-5 font-medium">{owner ? 'Du' : doc.owner.name}</span>
              <span className="truncate text-xs text-muted-foreground">{doc.owner.email ?? (owner ? 'Dieses Konto' : '')}</span>
            </div>
            <span className="pr-1 text-[13px] text-muted-foreground">Besitzer</span>
          </li>
          {doc.members.map((m) => {
            const isMe = m.person.id === me().id
            return (
              <li key={m.person.id} className="flex items-center gap-3" data-member={m.person.email ?? m.person.id}>
                <PersonAvatar name={isMe ? 'Du' : m.person.name} color={m.person.color} size={32} />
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
          {owner && !creating && (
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
                  {l.expiresAt && (
                    <span className="flex items-center gap-1">
                      <CalendarClock className="size-3.5" strokeWidth={1.75} />
                      bis {new Date(l.expiresAt).toLocaleDateString('de-DE')}
                    </span>
                  )}
                  {owner && (
                    <Button variant="ghost" size="sm" className="ml-auto h-7 gap-1.5 px-2 text-xs text-destructive hover:text-destructive" onClick={() => revoke(l.id)}>
                      <Trash2 className="size-3.5" strokeWidth={1.75} />
                      Widerrufen
                    </Button>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}

        {owner && creating && (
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
            <div className="flex items-center justify-between gap-4 pt-1">
              <span className="text-[13px] font-medium">Ablaufdatum</span>
              <Switch checked={expOn} onCheckedChange={setExpOn} aria-label="Ablaufdatum" />
            </div>
            {expOn && <Input type="date" value={exp} min={new Date().toISOString().slice(0, 10)} onChange={(e) => setExp(e.target.value)} aria-label="Ablaufdatum wählen" className="h-9 text-[13px] md:text-[13px]" />}
            <div className="flex justify-end gap-2">
              {doc.links.length > 0 && (
                <Button variant="ghost" className="h-9 px-3 text-[13px]" onClick={() => setCreating(false)}>
                  Abbrechen
                </Button>
              )}
              <Button variant="outline" className="h-9 gap-1.5 px-3 text-[13px]" onClick={createLink}>
                <Link2 className="size-4" strokeWidth={1.75} />
                Link erstellen
              </Button>
            </div>
          </div>
        )}
        {!owner && doc.links.length === 0 && <p className="text-xs text-muted-foreground">Nur der Besitzer kann Links erstellen.</p>}
      </div>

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
